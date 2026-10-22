import '../api_config.dart';
import '../api_error.dart';
import '../chat_message.dart';
import '../chat_response.dart';
import '../sse_decoder.dart';
import 'provider_adapter.dart';

class _PendingCall {
  String id = '';
  String name = '';
  final arguments = StringBuffer();
  bool complete = false;
  ToolCallPart get part => ToolCallPart(
    id: id,
    name: name,
    arguments: arguments.toString(),
    isComplete: complete,
  );
}

class ChatCompletionsDecoder extends ResponseDecoder {
  ChatCompletionsDecoder({required this.adapterType});
  final ApiAdapterType adapterType;
  final _text = StringBuffer();
  final _refusal = StringBuffer();
  final _reasoning = StringBuffer();
  final _calls = <int, _PendingCall>{};

  @override
  ChatMessage get message => ChatMessage(
    role: ChatRole.assistant,
    parts: [
      if (_reasoning.isNotEmpty)
        ReasoningPart(
          _reasoning.toString(),
          replay: ProviderPayload(adapterType, {
            'reasoning_content': _reasoning.toString(),
          }),
        ),
      if (_text.isNotEmpty) TextPart(_text.toString()),
      if (_refusal.isNotEmpty) RefusalPart(_refusal.toString()),
      for (final index in (_calls.keys.toList()..sort())) _calls[index]!.part,
    ],
  );

  @override
  List<ChatEvent> add(SseEvent event) {
    if (done) return [];
    if (event.data == '[DONE]') {
      if (finishReason == null)
        throw const ApiException(
          ApiErrorType.protocol,
          '响应结束但缺少 finish_reason。',
        );
      done = true;
      return [];
    }
    return _read(decodeObject(event.data), streaming: true);
  }

  @override
  List<ChatEvent> decodeResponse(Map<String, dynamic> json) {
    final events = _read(json, streaming: false);
    if (finishReason == null)
      throw const ApiException(ApiErrorType.protocol, '响应缺少 finish_reason。');
    done = true;
    return events;
  }

  List<ChatEvent> _read(Map<String, dynamic> json, {required bool streaming}) {
    if (json['error'] != null)
      throw providerError(json['error'] as Map<String, dynamic>);
    responseId ??= json['id'] as String?;
    model ??= json['model'] as String?;
    final events = <ChatEvent>[];
    final rawUsage = json['usage'] as Map?;
    if (rawUsage != null) {
      usage = TokenUsage(
        inputTokens: rawUsage['prompt_tokens'] as int?,
        outputTokens: rawUsage['completion_tokens'] as int?,
        totalTokens: rawUsage['total_tokens'] as int?,
        cachedInputTokens:
            (rawUsage['prompt_tokens_details'] as Map?)?['cached_tokens']
                as int? ??
            rawUsage['prompt_cache_hit_tokens'] as int?,
        reasoningTokens:
            (rawUsage['completion_tokens_details'] as Map?)?['reasoning_tokens']
                as int?,
      );
      events.add(UsageReceived(usage!));
    }
    final choices = json['choices'] as List;
    if (choices.isEmpty && streaming) return events;
    if (choices.length != 1)
      throw const FormatException('Expected one completion choice');
    final choice = choices.single as Map<String, dynamic>;
    final delta = (choice[streaming ? 'delta' : 'message'] as Map?) ?? {};
    final text = delta['content'] as String? ?? '';
    final refusal = delta['refusal'] as String? ?? '';
    final reasoning = delta['reasoning_content'] as String? ?? '';
    final calls = delta['tool_calls'] as List? ?? [];
    if (finishReason != null &&
        (text.isNotEmpty ||
            refusal.isNotEmpty ||
            reasoning.isNotEmpty ||
            calls.isNotEmpty)) {
      throw const FormatException('Content after finish_reason');
    }
    if (reasoning.isNotEmpty) {
      _reasoning.write(reasoning);
      events.add(ReasoningDelta(reasoning));
    }
    if (text.isNotEmpty) {
      _text.write(text);
      events.add(TextDelta(text));
    }
    if (refusal.isNotEmpty) {
      _refusal.write(refusal);
      events.add(RefusalDelta(refusal));
    }
    for (var i = 0; i < calls.length; i++) {
      final call = calls[i] as Map;
      final index = streaming ? call['index'] as int : i;
      final pending = _calls.putIfAbsent(index, _PendingCall.new);
      if (call['id'] != null) pending.id = call['id'] as String;
      final function = call['function'] as Map? ?? {};
      if (function['name'] != null) pending.name += function['name'] as String;
      final arguments = function['arguments'] as String? ?? '';
      pending.arguments.write(arguments);
      events.add(
        ToolCallDelta(
          index: index,
          id: call['id'] as String?,
          name: function['name'] as String?,
          arguments: arguments,
        ),
      );
    }
    final reason = choice['finish_reason'] as String?;
    if (reason != null) {
      rawFinishReason = reason;
      finishReason = switch (reason) {
        'stop' => FinishReason.stop,
        'tool_calls' => FinishReason.toolCalls,
        'length' => FinishReason.length,
        'content_filter' => FinishReason.contentFilter,
        _ => FinishReason.other,
      };
      if (finishReason == FinishReason.toolCalls) {
        if (_calls.isEmpty) throw const FormatException('Missing tool calls');
        final ids = <String>{};
        for (final call in _calls.values) {
          if (call.id.isEmpty || call.name.isEmpty || !ids.add(call.id))
            throw const FormatException('Invalid tool call');
          validateToolArguments(call.arguments.toString());
        }
        for (final call in _calls.values) {
          call.complete = true;
        }
      }
    }
    return events;
  }
}
