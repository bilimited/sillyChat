import '../api_config.dart';
import '../api_error.dart';
import '../chat_message.dart';
import '../chat_request.dart';
import 'chat_completions_decoder.dart';
import 'provider_adapter.dart';

/// MiniMax OpenAI 兼容 Chat Completions。
///
/// 与通用兼容实现的差别：显式发送 `thinking` / `reasoning_effort` 和
/// `reasoning_split`，使用 `max_completion_tokens`；工具调用轮次需要回传
/// `reasoning_content` 以保持推理链。仅支持图片输入，视频留待后续。
class MinimaxAdapter extends ProviderAdapter {
  @override
  ApiAdapterType get adapterType => ApiAdapterType.minimax;
  @override
  String get generationPath => '/chat/completions';

  @override
  Map<String, dynamic> encode(ChatRequest request, String model) {
    if (request.tools.any((tool) => tool.strict)) {
      throw const ApiException(
        ApiErrorType.unsupported,
        'MiniMax 不支持 strict 工具模式。',
      );
    }
    final choice = request.toolChoice;
    if (choice != null &&
        choice.mode != ToolChoiceMode.auto &&
        choice.mode != ToolChoiceMode.none) {
      throw const ApiException(
        ApiErrorType.unsupported,
        'MiniMax 仅支持 auto 或 none 工具选择策略。',
      );
    }
    // 默认即 auto；none 时直接不下发工具定义，不依赖服务端是否接受该取值。
    final useTools =
        request.tools.isNotEmpty && choice?.mode != ToolChoiceMode.none;
    final messages = <Map<String, dynamic>>[];
    for (final message in request.messages) {
      if (message.role == ChatRole.developer) {
        throw const ApiException(
          ApiErrorType.unsupported,
          'MiniMax 不支持 developer 角色，请由调用方提供 system 消息。',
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
                'MiniMax 的图像输入请使用 user 消息。',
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
        // 工具轮次必须带回完整助手响应，否则推理链会断。
        if (calls.isNotEmpty && reasoning.isNotEmpty)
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
      // 思考内容始终与正文分离；M4 与 M3.1-Flash 不允许设为 false。
      'reasoning_split': true,
      if (request.reasoningEffort != null) ...{
        'thinking': {
          'type': request.reasoningEffort == 'none' ? 'disabled' : 'adaptive',
        },
        if (request.reasoningEffort != 'none')
          'reasoning_effort': request.reasoningEffort,
      },
      if (useTools)
        'tools': [
          for (final tool in request.tools)
            {
              'type': 'function',
              'function': {
                'name': tool.name,
                'description': tool.description,
                'parameters': tool.parameters,
              },
            },
        ],
    };
  }

  @override
  ResponseDecoder createDecoder() =>
      ChatCompletionsDecoder(adapterType: adapterType);

  /// 余额接口挂在站点根路径（`/account/query_balance`），不在基础地址的 /v1 下。
  @override
  Uri? balanceUri(ApiConfig config) {
    final base = Uri.parse(config.effectiveBaseUrl);
    final path = base.path.replaceFirst(RegExp(r'/+v\d+$'), '');
    return base.replace(path: '$path/account/query_balance');
  }

  /// 返回 `available_amount`、`cash_balance`、`voucher_balance`、
  /// `credit_balance`、`owed_amount`。该接口未列入官方文档，仅按官方 CLI
  /// 使用的字段解析；字段缺失时由 `formatAmount` 归零。
  @override
  AccountBalance decodeBalance(Map<String, dynamic> json) {
    final total = parseAmount(json['available_amount']);
    final granted =
        (parseAmount(json['voucher_balance']) ?? 0) +
        (parseAmount(json['credit_balance']) ?? 0);
    return AccountBalance(
      available: (total ?? 0) > 0,
      entries: [
        BalanceEntry(
          currency: 'CNY',
          total: formatAmount(json['available_amount']),
          granted: granted.toStringAsFixed(2),
          toppedUp: formatAmount(json['cash_balance']),
        ),
      ],
    );
  }
}
