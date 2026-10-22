import '../api_config.dart';
import '../api_error.dart';
import '../chat_message.dart';
import '../chat_request.dart';
import '../chat_response.dart';
import '../sse_decoder.dart';
import 'provider_adapter.dart';

class OpenAiAdapter extends ProviderAdapter {
  @override
  ApiAdapterType get adapterType => ApiAdapterType.openaiResponses;
  @override
  String get generationPath => '/responses';

  @override
  Map<String, dynamic> encode(ChatRequest request, String model) {
    final input = <Map<String, dynamic>>[];
    for (final message in request.messages) {
      var content = <Map<String, dynamic>>[];
      void flush() {
        if (content.isEmpty) return;
        input.add({
          'type': 'message',
          'role': message.role.name,
          'content': content,
        });
        content = [];
      }

      for (final part in message.parts) {
        switch (part) {
          case TextPart():
            // EasyInputMessage accepts input_text for assistant history, too.
            // output_text would require a full output message (ID/status/etc.).
            content.add({'type': 'input_text', 'text': part.text});
          case ImagePart():
            if (message.role != ChatRole.user) {
              throw const ApiException(
                ApiErrorType.unsupported,
                'OpenAI 图像输入请使用 user 消息。',
              );
            }
            content.add({
              'type': 'input_image',
              'image_url': part.url,
              'detail': 'auto',
            });
          case RefusalPart():
            content.add({'type': 'input_text', 'text': part.text});
          case ReasoningPart():
            flush();
            final data = part.replay?.data;
            if (data == null || data['type'] != 'reasoning') {
              throw const ApiException(
                ApiErrorType.unsupported,
                'OpenAI 推理历史需要原始 reasoning 回传数据。',
              );
            }
            input.add(Map<String, dynamic>.from(data));
          case ToolCallPart():
            flush();
            input.add({
              'type': 'function_call',
              'call_id': part.id,
              'name': part.name,
              'arguments': part.arguments,
            });
          case ToolResultPart():
            flush();
            input.add({
              'type': 'function_call_output',
              'call_id': part.callId,
              'output': part.output,
            });
        }
      }
      flush();
    }
    return {
      'model': model,
      'input': input,
      'stream': request.stream,
      'store': false,
      'include': ['reasoning.encrypted_content'],
      if (request.maxOutputTokens != null)
        'max_output_tokens': request.maxOutputTokens,
      if (request.reasoningEffort != null)
        'reasoning': {'effort': request.reasoningEffort},
      if (request.tools.isNotEmpty)
        'tools': [
          for (final tool in request.tools)
            {
              'type': 'function',
              'name': tool.name,
              'description': tool.description,
              'parameters': tool.parameters,
              'strict': tool.strict,
            },
        ],
      if (request.toolChoice != null)
        'tool_choice':
            request.toolChoice!.mode == ToolChoiceMode.function
                ? {'type': 'function', 'name': request.toolChoice!.functionName}
                : request.toolChoice!.mode.name,
    };
  }

  @override
  ResponseDecoder createDecoder() => _OpenAiDecoder();
}

class _OutputItem {
  String type = '';
  String callId = '';
  String name = '';
  final arguments = StringBuffer();
  final text = <int, StringBuffer>{};
  final refusals = <int, StringBuffer>{};
  final summaries = <int, StringBuffer>{};
  Map<String, dynamic>? finalItem;

  List<ChatPart> get parts {
    if (finalItem != null) return _decodeItem(finalItem!);
    if (type == 'function_call')
      return [
        ToolCallPart(
          id: callId,
          name: name,
          arguments: arguments.toString(),
          isComplete: false,
        ),
      ];
    if (type == 'reasoning')
      return [
        ReasoningPart(
          (summaries.keys.toList()..sort())
              .map((index) => summaries[index].toString())
              .join(),
        ),
      ];
    return [
      for (final index
          in ({...text.keys, ...refusals.keys}.toList()..sort())) ...[
        if (text[index] != null) TextPart(text[index].toString()),
        if (refusals[index] != null) RefusalPart(refusals[index].toString()),
      ],
    ];
  }
}

List<ChatPart> _decodeItem(Map<String, dynamic> item) {
  switch (item['type']) {
    case 'message':
      if (item['role'] != 'assistant')
        throw const FormatException('Expected assistant output');
      return [
        for (final part in item['content'] as List)
          switch (part['type']) {
            'output_text' => TextPart(part['text'] as String),
            'refusal' => RefusalPart(part['refusal'] as String),
            _ => throw const FormatException('Unsupported response content'),
          },
      ];
    case 'reasoning':
      return [
        ReasoningPart(
          (item['summary'] as List? ?? [])
              .map((summary) => summary['text'] as String)
              .join(),
          replay: ProviderPayload(ApiAdapterType.openaiResponses, {
            'type': 'reasoning',
            if (item['id'] != null) 'id': item['id'],
            'summary': item['summary'] ?? [],
            if (item['encrypted_content'] != null)
              'encrypted_content': item['encrypted_content'],
          }),
        ),
      ];
    case 'function_call':
      final complete = item['status'] == null || item['status'] == 'completed';
      final id = item['call_id'] as String;
      final name = item['name'] as String;
      final arguments = item['arguments'] as String;
      if (complete) {
        if (id.isEmpty || name.isEmpty)
          throw const FormatException('Invalid tool call');
        validateToolArguments(arguments);
      }
      return [
        ToolCallPart(
          id: id,
          name: name,
          arguments: arguments,
          isComplete: complete,
        ),
      ];
    default:
      throw const ApiException(ApiErrorType.unsupported, '响应包含本阶段未支持的输出类型。');
  }
}

class _OpenAiDecoder extends ResponseDecoder {
  final _items = <int, _OutputItem>{};

  @override
  ChatMessage get message => ChatMessage(
    role: ChatRole.assistant,
    parts: [
      for (final index in (_items.keys.toList()..sort()))
        ..._items[index]!.parts,
    ],
  );

  @override
  List<ChatEvent> add(SseEvent event) {
    if (done) return [];
    final json = decodeObject(event.data);
    final type = json['type'] as String? ?? event.event;
    if (type == 'error') throw providerError(json);
    if (['response.created', 'response.in_progress'].contains(type)) {
      final response = json['response'] as Map;
      responseId ??= response['id'] as String?;
      model ??= response['model'] as String?;
      return [];
    }
    if ([
      'response.completed',
      'response.incomplete',
      'response.failed',
    ].contains(type)) {
      return decodeResponse(json['response'] as Map<String, dynamic>);
    }
    if (type == 'response.output_item.added' ||
        type == 'response.output_item.done') {
      final item = json['item'] as Map<String, dynamic>;
      // Validate before installing final data, so partial snapshots stay readable.
      if (type.endsWith('.done')) _decodeItem(item);
      final output = _items.putIfAbsent(
        json['output_index'] as int,
        _OutputItem.new,
      );
      output.type = item['type'] as String;
      if (type.endsWith('.done')) {
        output.finalItem = item;
      } else if (output.type == 'function_call') {
        output.callId = item['call_id'] as String? ?? '';
        output.name = item['name'] as String? ?? '';
        output.arguments.write(item['arguments'] as String? ?? '');
        return [
          ToolCallDelta(
            index: json['output_index'] as int,
            id: output.callId,
            name: output.name,
          ),
        ];
      }
      return [];
    }
    if ([
      'response.output_text.delta',
      'response.refusal.delta',
      'response.reasoning_summary_text.delta',
      'response.function_call_arguments.delta',
    ].contains(type)) {
      final index = json['output_index'] as int;
      final output = _items.putIfAbsent(index, _OutputItem.new);
      final delta = json['delta'] as String;
      switch (type) {
        case 'response.output_text.delta':
          output.type = 'message';
          final contentIndex = json['content_index'] as int;
          output.text.putIfAbsent(contentIndex, StringBuffer.new).write(delta);
          return [
            TextDelta(delta, outputIndex: index, contentIndex: contentIndex),
          ];
        case 'response.refusal.delta':
          output.type = 'message';
          output.refusals
              .putIfAbsent(json['content_index'] as int, StringBuffer.new)
              .write(delta);
          return [RefusalDelta(delta, outputIndex: index)];
        case 'response.reasoning_summary_text.delta':
          output.type = 'reasoning';
          output.summaries
              .putIfAbsent(json['summary_index'] as int, StringBuffer.new)
              .write(delta);
          return [ReasoningDelta(delta, outputIndex: index)];
        case 'response.function_call_arguments.delta':
          output.type = 'function_call';
          output.arguments.write(delta);
          return [ToolCallDelta(index: index, arguments: delta)];
      }
    }
    // Lifecycle and done events duplicate information already carried by deltas
    // or output_item.done. Unknown events do not imply completion.
    return [];
  }

  @override
  List<ChatEvent> decodeResponse(Map<String, dynamic> json) {
    if (json['error'] != null && json['status'] == null) {
      throw providerError(json['error'] as Map<String, dynamic>);
    }
    responseId = json['id'] as String? ?? responseId;
    model = json['model'] as String? ?? model;
    final rawUsage = json['usage'] as Map?;
    if (rawUsage != null) {
      usage = TokenUsage(
        inputTokens: rawUsage['input_tokens'] as int?,
        outputTokens: rawUsage['output_tokens'] as int?,
        totalTokens: rawUsage['total_tokens'] as int?,
        cachedInputTokens:
            (rawUsage['input_tokens_details'] as Map?)?['cached_tokens']
                as int?,
        reasoningTokens:
            (rawUsage['output_tokens_details'] as Map?)?['reasoning_tokens']
                as int?,
      );
    }
    final status = json['status'] as String;
    final output = json['output'] as List?;
    if (output != null && (output.isNotEmpty || status == 'completed')) {
      // Decode all first; malformed terminal payloads must not destroy deltas.
      for (final item in output) {
        _decodeItem(item as Map<String, dynamic>);
      }
      _items.clear();
      for (var index = 0; index < output.length; index++) {
        _items[index] =
            _OutputItem()..finalItem = output[index] as Map<String, dynamic>;
      }
    }
    if (status == 'failed')
      throw providerError(json['error'] as Map<String, dynamic>? ?? {});
    if (status != 'completed' && status != 'incomplete')
      throw const FormatException('Response is not terminal');
    if (output == null) throw const FormatException('Missing response output');
    final reason = (json['incomplete_details'] as Map?)?['reason'] as String?;
    rawFinishReason = reason ?? status;
    finishReason =
        status == 'incomplete'
            ? switch (reason) {
              'max_output_tokens' => FinishReason.length,
              'content_filter' => FinishReason.contentFilter,
              _ => FinishReason.other,
            }
            : message.parts.any((part) => part is ToolCallPart)
            ? FinishReason.toolCalls
            : message.parts.any((part) => part is RefusalPart)
            ? FinishReason.refusal
            : FinishReason.stop;
    final ids = <String>{};
    for (final call in message.parts.whereType<ToolCallPart>()) {
      if (!ids.add(call.id))
        throw const FormatException('Duplicate tool call ID');
    }
    done = true;
    return [if (usage != null) UsageReceived(usage!)];
  }
}
