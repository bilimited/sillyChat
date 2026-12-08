import '../api_config.dart';
import '../api_error.dart';
import '../chat_message.dart';
import '../chat_request.dart';
import '../model_descriptor.dart';
import 'provider_adapter.dart';
import 'chat_completions_decoder.dart';

class DeepSeekAdapter extends ProviderAdapter {
  @override
  ApiAdapterType get adapterType => ApiAdapterType.deepseek;
  @override
  String get generationPath => '/chat/completions';

  @override
  Map<String, dynamic> encode(ChatRequest request, String model) {
    if (request.tools.any((tool) => tool.strict)) {
      throw const ApiException(
        ApiErrorType.unsupported,
        '本阶段 DeepSeek 标准端点不支持 strict 工具模式。',
      );
    }
    if (request.reasoningEffort != 'none' &&
        [
          ToolChoiceMode.required,
          ToolChoiceMode.function,
        ].contains(request.toolChoice?.mode)) {
      throw const ApiException(
        ApiErrorType.unsupported,
        'DeepSeek 思考模式不支持强制工具选择，请关闭思考或使用 auto。',
      );
    }
    final messages = <Map<String, dynamic>>[];
    for (final message in request.messages) {
      if (message.role == ChatRole.developer) {
        throw const ApiException(
          ApiErrorType.unsupported,
          'DeepSeek Chat Completions 不支持 developer 角色，请由调用方提供 system 消息。',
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
      final content = <Map<String, dynamic>>[];
      for (final part in message.parts) {
        switch (part) {
          case TextPart():
            content.add({'type': 'text', 'text': part.text});
          case ImagePart():
            if (message.role != ChatRole.user) {
              throw const ApiException(
                ApiErrorType.unsupported,
                'DeepSeek 的图像输入请使用 user 消息。',
              );
            }
            content.add({
              'type': 'image_url',
              'image_url': {'url': part.url},
            });
          case RefusalPart():
            throw const ApiException(
              ApiErrorType.unsupported,
              'DeepSeek 不支持 OpenAI refusal 内容块。',
            );
          case ToolCallPart() || ToolResultPart() || ReasoningPart():
            break;
        }
      }
      final hasImages = message.parts.any((part) => part is ImagePart);
      messages.add({
        'role': message.role.name,
        'content':
            hasImages
                ? content
                : content.map((part) => part['text'] as String).join(),
        if (calls.isNotEmpty)
          'tool_calls': [
            for (final call in calls)
              {
                'id': call.id,
                'type': 'function',
                'function': {'name': call.name, 'arguments': call.arguments},
              },
          ],
        // The server requires historical reasoning when tools are supplied.
        if (request.tools.isNotEmpty && reasoning.isNotEmpty)
          'reasoning_content': reasoning.map((part) => part.text).join(),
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
      if (request.toolChoice != null)
        'tool_choice':
            request.toolChoice!.mode == ToolChoiceMode.function
                ? {
                  'type': 'function',
                  'function': {'name': request.toolChoice!.functionName},
                }
                : request.toolChoice!.mode.name,
    };
  }

  @override
  ResponseDecoder createDecoder() =>
      ChatCompletionsDecoder(adapterType: adapterType);

  @override
  List<ModelDescriptor> decodeModels(Map<String, dynamic> json) => [
    for (final value in json['data'] as List)
      _decodeModel(value as Map<String, dynamic>),
  ];

  ModelDescriptor _decodeModel(Map<String, dynamic> json) {
    final modalities = (json['input_modalities'] as List?)?.cast<String>();
    final efforts =
        ((json['effort'] as Map?)?['supported_levels'] as List?)
            ?.cast<String>();
    return ModelDescriptor(
      id: json['id'] as String,
      name: json['name'] as String?,
      supportsImages: modalities == null ? null : modalities.contains('image'),
      supportsReasoning: efforts == null ? null : efforts.isNotEmpty,
      contextWindow: json['context_window'] as int?,
      maxOutputTokens: json['max_output_tokens'] as int?,
      reasoningEfforts: efforts == null ? null : ['none', ...efforts],
    );
  }

  @override
  Uri? balanceUri(ApiConfig config) =>
      Uri.parse('${config.effectiveBaseUrl}/user/balance');

  @override
  AccountBalance decodeBalance(Map<String, dynamic> json) => AccountBalance(
    available: json['is_available'] as bool,
    entries: [
      for (final entry in json['balance_infos'] as List)
        BalanceEntry(
          currency: entry['currency'] as String,
          total: entry['total_balance'] as String,
          granted: entry['granted_balance'] as String,
          toppedUp: entry['topped_up_balance'] as String,
        ),
    ],
  );
}
