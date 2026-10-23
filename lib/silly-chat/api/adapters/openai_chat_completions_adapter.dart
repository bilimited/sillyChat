import '../api_config.dart';
import '../api_error.dart';
import '../chat_message.dart';
import '../chat_request.dart';
import 'provider_adapter.dart';
import 'chat_completions_decoder.dart';

/// 通用 Chat Completions，不发送 DeepSeek thinking/reasoning_content 参数。
class OpenAiChatCompletionsAdapter extends ProviderAdapter {
  @override
  ApiAdapterType get adapterType => ApiAdapterType.openaiChatCompletions;
  @override
  String get generationPath => '/chat/completions';

  @override
  Map<String, dynamic> encode(ChatRequest request, String model) {
    if (request.messages.any(
      (message) => message.parts.any((part) => part is ReasoningPart),
    )) {
      throw const ApiException(ApiErrorType.unsupported, '通用兼容接口不支持推理历史回传。');
    }
    return {
      'model': model,
      'stream': request.stream,
      if (request.stream) 'stream_options': {'include_usage': true},
      'messages': [
        for (final message in request.messages)
          if (message.role == ChatRole.tool)
            for (final result in message.parts.cast<ToolResultPart>())
              {
                'role': 'tool',
                'tool_call_id': result.callId,
                'content': result.output,
              }
          else
            {
              'role': message.role.name,
              'content':
                  message.parts.any((part) => part is ImagePart)
                      ? [
                        for (final part in message.parts)
                          if (part is TextPart)
                            {'type': 'text', 'text': part.text}
                          else if (part is ImagePart)
                            {
                              'type': 'image_url',
                              'image_url': {'url': part.url},
                            },
                      ]
                      : message.parts
                          .map(
                            (part) => switch (part) {
                              TextPart(:final text) ||
                              RefusalPart(:final text) => text,
                              ReasoningPart() =>
                                throw const ApiException(
                                  ApiErrorType.unsupported,
                                  '通用兼容接口不支持推理历史回传。',
                                ),
                              _ => '',
                            },
                          )
                          .join(),
              if (message.parts.any((part) => part is ToolCallPart))
                'tool_calls': [
                  for (final call in message.parts.whereType<ToolCallPart>())
                    {
                      'id': call.id,
                      'type': 'function',
                      'function': {
                        'name': call.name,
                        'arguments': call.arguments,
                      },
                    },
                ],
            },
      ],
      if (request.maxOutputTokens != null)
        'max_completion_tokens': request.maxOutputTokens,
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
}
