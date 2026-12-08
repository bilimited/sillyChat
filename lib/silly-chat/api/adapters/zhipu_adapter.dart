import '../api_config.dart';
import '../api_error.dart';
import '../chat_message.dart';
import '../chat_request.dart';
import 'chat_completions_decoder.dart';
import 'provider_adapter.dart';

/// 智谱 GLM Chat Completions。
///
/// 与通用兼容实现的差别：显式发送 `thinking` / `reasoning_effort`，使用
/// `max_tokens`，服务端只接受 auto 工具选择，且不需要回传历史推理内容。
class ZhipuAdapter extends ProviderAdapter {
  @override
  ApiAdapterType get adapterType => ApiAdapterType.zhipu;
  @override
  String get generationPath => '/chat/completions';

  @override
  Map<String, dynamic> encode(ChatRequest request, String model) {
    if (request.tools.any((tool) => tool.strict)) {
      throw const ApiException(
        ApiErrorType.unsupported,
        '智谱标准端点不支持 strict 工具模式。',
      );
    }
    final choice = request.toolChoice;
    if (choice != null && choice.mode != ToolChoiceMode.auto) {
      throw const ApiException(
        ApiErrorType.unsupported,
        '智谱仅支持 auto 工具选择策略，请关闭强制选择。',
      );
    }
    final messages = <Map<String, dynamic>>[];
    for (final message in request.messages) {
      if (message.role == ChatRole.developer) {
        throw const ApiException(
          ApiErrorType.unsupported,
          '智谱 Chat Completions 不支持 developer 角色，请由调用方提供 system 消息。',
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
                '智谱的图像输入请使用 user 消息。',
              );
            }
            content.add({
              'type': 'image_url',
              'image_url': {'url': part.url},
            });
          // 智谱不回传历史推理内容，工具块由下方字段承载。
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
      });
    }
    return {
      'model': model,
      'messages': messages,
      'stream': request.stream,
      if (request.maxOutputTokens != null)
        'max_tokens': request.maxOutputTokens,
      if (request.reasoningEffort != null) ...{
        'thinking': {
          'type': request.reasoningEffort == 'none' ? 'disabled' : 'enabled',
        },
        if (request.reasoningEffort != 'none')
          'reasoning_effort': request.reasoningEffort,
      },
      if (request.tools.isNotEmpty)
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
      if (choice != null) 'tool_choice': 'auto',
    };
  }

  @override
  ResponseDecoder createDecoder() =>
      ChatCompletionsDecoder(adapterType: adapterType);

  /// 旧版资源接口，未列入现行官方 API 参考，但对普通 API Key 有效；
  /// 套餐（Coding Plan）用户的余额通常为 0，实际额度走套餐积分接口。
  @override
  Uri? balanceUri(ApiConfig config) =>
      Uri.parse('${config.effectiveBaseUrl}/users/me/balance');

  /// 返回 `balanceInfo{balance, giftBalance, voucherBalance}`，单位为元。
  @override
  AccountBalance decodeBalance(Map<String, dynamic> json) {
    final info = json['balanceInfo'];
    if (info is! Map<String, dynamic>) throw const FormatException('余额数据缺失');
    final cash = parseAmount(info['balance']) ?? 0;
    final gift = parseAmount(info['giftBalance']) ?? 0;
    final voucher = parseAmount(info['voucherBalance']) ?? 0;
    final total = cash + gift + voucher;
    return AccountBalance(
      available: total > 0,
      entries: [
        BalanceEntry(
          currency: 'CNY',
          total: total.toStringAsFixed(2),
          granted: (gift + voucher).toStringAsFixed(2),
          toppedUp: cash.toStringAsFixed(2),
        ),
      ],
    );
  }
}
