import '../api_config.dart';
import '../api_error.dart';
import '../chat_message.dart';
import '../chat_request.dart';
import '../model_descriptor.dart';
import 'provider_adapter.dart';
import 'chat_completions_decoder.dart';

/// Kimi（Moonshot）OpenAI 兼容 Chat Completions。
///
/// 与通用兼容实现的差别：K3 系列采样参数固定（temperature 1.0、top_p 0.95、
/// n 1、penalty 0），传其他值会被拒绝，因此完全不发送这些字段；思考常开且
/// 没有 `thinking` 字段，只用顶层 `reasoning_effort`（low/high/max）；输出
/// 上限使用 `max_completion_tokens`；保留式思考要求把历史 `reasoning_content`
/// 原样回传。仅支持图片输入，视频留待后续。
class KimiAdapter extends ProviderAdapter {
  @override
  ApiAdapterType get adapterType => ApiAdapterType.kimi;
  @override
  String get generationPath => '/chat/completions';

  @override
  Map<String, dynamic> encode(ChatRequest request, String model) {
    final choice = request.toolChoice;
    // 思考开启时指定函数会返回 400，K3 思考常开，因此提前拒绝。
    if (choice != null && choice.mode == ToolChoiceMode.function) {
      throw const ApiException(
        ApiErrorType.unsupported,
        'Kimi K3 思考常开，不支持指定函数的工具选择，请改用 auto 或 required。',
      );
    }
    final messages = <Map<String, dynamic>>[];
    for (final message in request.messages) {
      if (message.role == ChatRole.developer) {
        throw const ApiException(
          ApiErrorType.unsupported,
          'Kimi 不支持 developer 角色，请由调用方提供 system 消息。',
        );
      }
      if (message.role == ChatRole.tool) {
        for (final result in message.parts.cast<ToolResultPart>()) {
          messages.add({
            'role': 'tool',
            'tool_call_id': result.callId,
            'content': result.output,
          });
        }
        continue;
      }
      final calls = message.parts.whereType<ToolCallPart>().toList();
      final reasoning = message.parts.whereType<ReasoningPart>().toList();
      final hasImages = message.parts.any((part) => part is ImagePart);
      final text = StringBuffer();
      final content = <Map<String, dynamic>>[];
      for (final part in message.parts) {
        switch (part) {
          case TextPart():
            text.write(part.text);
            if (hasImages) content.add({'type': 'text', 'text': part.text});
          case RefusalPart():
            text.write(part.text);
            if (hasImages) content.add({'type': 'text', 'text': part.text});
          case ImagePart():
            if (message.role != ChatRole.user) {
              throw const ApiException(
                ApiErrorType.unsupported,
                'Kimi 的图像输入请使用 user 消息。',
              );
            }
            content.add({
              'type': 'image_url',
              'image_url': {'url': part.url},
            });
          case ReasoningPart() || ToolCallPart() || ToolResultPart():
            break;
        }
      }
      messages.add({
        'role': message.role.name,
        'content': hasImages ? content : text.toString(),
        if (calls.isNotEmpty)
          'tool_calls': [
            for (final call in calls)
              {
                'id': call.id,
                'type': 'function',
                'function': {'name': call.name, 'arguments': call.arguments},
              },
          ],
        // 保留式思考：多轮与工具轮次都要求原样回传推理内容。
        if (reasoning.isNotEmpty)
          'reasoning_content': reasoning.map((part) => part.text).join(),
      });
    }
    return {
      'model': model,
      'messages': messages,
      'stream': request.stream,
      if (request.stream) 'stream_options': {'include_usage': true},
      if (request.maxOutputTokens != null)
        'max_completion_tokens': request.maxOutputTokens,
      // K3 思考常开，只能调档，没有 thinking 字段。
      if (request.reasoningEffort != null)
        'reasoning_effort': request.reasoningEffort,
      if (request.tools.isNotEmpty)
        'tools': [
          for (final tool in request.tools)
            {
              'type': 'function',
              'function': {
                'name': tool.name,
                'description': tool.description,
                'parameters': tool.parameters,
                if (tool.strict) 'strict': true,
              },
            },
        ],
      if (choice != null && choice.mode != ToolChoiceMode.auto)
        'tool_choice': choice.mode.name,
    };
  }

  @override
  ResponseDecoder createDecoder() =>
      ChatCompletionsDecoder(adapterType: adapterType);

  @override
  Uri? balanceUri(ApiConfig config) =>
      Uri.parse('${config.effectiveBaseUrl}/users/me/balance');

  /// 官方返回 `data{available_balance, voucher_balance, cash_balance}`，
  /// 国内站单位为元，余额小于等于 0 时无法调用接口。
  @override
  AccountBalance decodeBalance(Map<String, dynamic> json) {
    final data = json['data'];
    if (data is! Map<String, dynamic>) throw const FormatException('余额数据缺失');
    final total = parseAmount(data['available_balance']);
    return AccountBalance(
      available: (total ?? 0) > 0,
      entries: [
        BalanceEntry(
          currency: 'CNY',
          total: formatAmount(data['available_balance']),
          granted: formatAmount(data['voucher_balance']),
          toppedUp: formatAmount(data['cash_balance']),
        ),
      ],
    );
  }

  @override
  List<ModelDescriptor> decodeModels(Map<String, dynamic> json) => [
    for (final value in json['data'] as List)
      _decodeModel(value as Map<String, dynamic>),
  ];

  ModelDescriptor _decodeModel(Map<String, dynamic> json) {
    final context = json['context_length'] as int?;
    return ModelDescriptor(
      id: json['id'] as String,
      supportsImages: json['supports_image_in'] as bool?,
      supportsReasoning: json['supports_reasoning'] as bool?,
      contextWindow: context != null && context > 0 ? context : null,
    );
  }
}
