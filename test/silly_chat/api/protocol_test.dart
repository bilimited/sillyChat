import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_example/silly-chat/api/api.dart';
import 'package:flutter_example/silly-chat/api/adapters/deepseek_adapter.dart';
import 'package:flutter_example/silly-chat/api/adapters/openai_adapter.dart';
import 'package:flutter_example/silly-chat/api/sse_decoder.dart';

import 'api_test_support.dart';

void main() {
  test(
    'SSE handles byte-split UTF-8, CRLF, multiline, heartbeat and tail',
    () async {
      final bytes = utf8.encode(
        '\uFEFF: heartbeat\r\nevent: update\r\ndata:你好\r\ndata: world\r\n\r\n: ping\n\ndata: [DONE]',
      );
      final events =
          await decodeSse(
            Stream.fromIterable(bytes.map((byte) => [byte])),
          ).toList();
      expect(events.map((event) => event.data), ['你好\nworld', '[DONE]']);
      expect(events.first.event, 'update');
      expect(events.last.event, 'message');
    },
  );

  test(
    'context round-trips ordered parts and freezes nested protocol data',
    () {
      final raw = {
        'type': 'reasoning',
        'summary': [
          {'text': 'summary'},
        ],
        'encrypted_content': 'encrypted',
      };
      final parts = <ChatPart>[
        const TextPart('before'),
        ImagePart.bytes([1, 2, 3], mimeType: 'image/png'),
        ReasoningPart(
          'summary',
          replay: ProviderPayload(ApiAdapterType.openaiResponses, raw),
        ),
        const ToolCallPart(id: 'call-1', name: 'weather', arguments: '{}'),
      ];
      final message = ChatMessage(role: ChatRole.assistant, parts: parts);
      parts.clear();
      (raw['summary'] as List).clear();
      final copy = ChatMessage.fromJson(
        jsonDecode(jsonEncode(message.toJson())) as Map<String, dynamic>,
      );
      expect(copy.parts.length, 4);
      expect(
        (copy.parts[2] as ReasoningPart).replay!.data['summary'],
        hasLength(1),
      );
      expect(() => message.parts.clear(), throwsUnsupportedError);
      expect(
        () => (copy.parts[2] as ReasoningPart).replay!.data['summary'].clear(),
        throwsUnsupportedError,
      );
    },
  );

  test(
    'DeepSeek encoding keeps adjacent messages and maps image/tool history',
    () {
      final adapter = DeepSeekAdapter();
      final req = ChatRequest(
        messages: [
          ChatMessage.text(ChatRole.system, 'first'),
          ChatMessage.text(ChatRole.system, 'second'),
          ChatMessage(
            role: ChatRole.user,
            parts: [
              const TextPart('look'),
              const ImagePart.url('https://example.com/a.png'),
            ],
          ),
          ChatMessage(
            role: ChatRole.assistant,
            parts: [
              ReasoningPart(
                'thinking',
                replay: ProviderPayload(ApiAdapterType.deepseek, {
                  'reasoning_content': 'thinking',
                }),
              ),
              const TextPart('checking'),
              const ToolCallPart(id: 'c1', name: 'weather', arguments: '{}'),
            ],
          ),
          ChatMessage(
            role: ChatRole.tool,
            parts: [const ToolResultPart('c1', 'sunny')],
          ),
        ],
        tools: [
          ToolDefinition(name: 'weather', parameters: {'type': 'object'}),
        ],
        maxOutputTokens: 1024,
        reasoningEffort: 'high',
      );
      adapter.validate(req, testModel('deepseek-flash'));
      final body = adapter.encode(req, 'deepseek-flash');
      final messages = body['messages'] as List;
      expect(messages.length, 5);
      expect(messages[0]['content'], 'first');
      expect(messages[1]['content'], 'second');
      expect(messages[2]['content'][1]['image_url'], {
        'url': 'https://example.com/a.png',
      });
      expect(messages[3]['reasoning_content'], 'thinking');
      expect(messages[4]['tool_call_id'], 'c1');
      expect(body['max_tokens'], 1024);
      expect(body['thinking'], {'type': 'enabled'});
      for (final key in [
        'temperature',
        'top_k',
        'top_p',
        'presence_penalty',
        'frequency_penalty',
      ]) {
        expect(body.containsKey(key), false);
      }
    },
  );

  test('OpenAI encodes stateless ordered reasoning, calls and results', () {
    final adapter = OpenAiAdapter();
    final req = ChatRequest(
      messages: [
        ChatMessage.text(ChatRole.developer, 'instructions'),
        ChatMessage(
          role: ChatRole.assistant,
          parts: [
            ReasoningPart(
              '',
              replay: ProviderPayload(ApiAdapterType.openaiResponses, {
                'type': 'reasoning',
                'summary': [],
                'encrypted_content': 'secret',
              }),
            ),
            const TextPart('checking'),
            const ToolCallPart(id: 'c1', name: 'weather', arguments: '{}'),
            const TextPart('after'),
          ],
        ),
        ChatMessage(
          role: ChatRole.tool,
          parts: [const ToolResultPart('c1', 'sunny')],
        ),
      ],
      tools: [
        ToolDefinition(name: 'weather', parameters: {'type': 'object'}),
      ],
      maxOutputTokens: 100,
    );
    adapter.validate(req, testModel('gpt-4.1'));
    final body = adapter.encode(req, 'gpt-4.1');
    final input = body['input'] as List;
    expect(input.map((item) => item['type']), [
      'message',
      'reasoning',
      'message',
      'function_call',
      'message',
      'function_call_output',
    ]);
    expect(input[1]['encrypted_content'], 'secret');
    expect(input[2]['content'][0]['type'], 'input_text');
    expect(input[3]['call_id'], 'c1');
    expect(body['store'], false);
    expect(body['max_output_tokens'], 100);
    expect(body.containsKey('thinking'), false);
    expect(body.containsKey('temperature'), false);
    expect(body['tools'][0]['strict'], false);
  });

  test(
    'validation rejects unsupported capabilities, replay and orphan tools',
    () {
      final adapter = DeepSeekAdapter();
      final model = testModel('deepseek-v4-pro');
      expect(
        () => adapter.validate(
          request(
            messages: [
              ChatMessage(
                role: ChatRole.user,
                parts: [const ImagePart.url('https://example.com/a.png')],
              ),
            ],
          ),
          model,
        ),
        throwsA(
          isA<ApiException>().having(
            (error) => error.type,
            'type',
            ApiErrorType.unsupported,
          ),
        ),
      );
      expect(
        () => adapter.validate(
          request(
            messages: [
              ChatMessage(
                role: ChatRole.assistant,
                parts: [
                  ReasoningPart(
                    'summary',
                    replay: ProviderPayload(ApiAdapterType.openaiResponses, {
                      'type': 'reasoning',
                    }),
                  ),
                ],
              ),
            ],
          ),
          model,
        ),
        throwsA(isA<ApiException>()),
      );
      expect(
        () => adapter.validate(
          request(
            messages: [
              ChatMessage(
                role: ChatRole.tool,
                parts: [const ToolResultPart('missing', 'x')],
              ),
            ],
          ),
          model,
        ),
        throwsA(isA<ApiException>()),
      );
      expect(
        () => adapter.validate(
          ChatRequest(
            messages: [ChatMessage.text(ChatRole.user, 'x')],
            reasoningEffort: 'ultra',
          ),
          model,
        ),
        throwsA(isA<ApiException>()),
      );
      expect(
        () => adapter.encode(
          ChatRequest(messages: [ChatMessage.text(ChatRole.developer, 'x')]),
          model.id,
        ),
        throwsA(isA<ApiException>()),
      );
    },
  );

  test(
    'DeepSeek stream preserves simultaneous text/reasoning and final usage',
    () {
      final decoder = DeepSeekAdapter().createDecoder();
      final events = decoder.add(
        SseEvent(jsonEncode(deepChunk(text: 'answer', reasoning: 'thinking'))),
      );
      expect(events.whereType<TextDelta>().single.text, 'answer');
      expect(events.whereType<ReasoningDelta>().single.text, 'thinking');
      decoder.add(
        SseEvent(
          jsonEncode(
            deepChunk(
              finish: 'stop',
              usage: {
                'prompt_tokens': 20,
                'completion_tokens': 5,
                'total_tokens': 25,
                'prompt_cache_hit_tokens': 10,
              },
            ),
          ),
        ),
      );
      expect(decoder.done, false);
      decoder.add(const SseEvent('[DONE]'));
      expect(decoder.done, true);
      expect(decoder.usage!.cachedInputTokens, 10);
      expect(decoder.message.text, 'answer');
      expect(
        decoder.message.parts.whereType<ReasoningPart>().single.text,
        'thinking',
      );
    },
  );

  test(
    'DeepSeek interleaves tool fragments and keeps truncated calls unusable',
    () {
      final decoder = DeepSeekAdapter().createDecoder();
      void add(Map<String, dynamic> json) =>
          decoder.add(SseEvent(jsonEncode(json)));
      add(
        deepChunk(
          calls: [
            {
              'index': 1,
              'id': 'c2',
              'function': {'name': 'weather', 'arguments': '{"city":'},
            },
            {
              'index': 0,
              'id': 'c1',
              'function': {'name': 'time', 'arguments': '{}'},
            },
          ],
        ),
      );
      expect(
        decoder.message.parts.whereType<ToolCallPart>().every(
          (part) => !part.isComplete,
        ),
        true,
      );
      add(
        deepChunk(
          calls: [
            {
              'index': 1,
              'function': {'arguments': '"Paris"}'},
            },
          ],
          finish: 'tool_calls',
        ),
      );
      decoder.add(const SseEvent('[DONE]'));
      final calls = decoder.message.parts.whereType<ToolCallPart>().toList();
      expect(calls.map((call) => call.id), ['c1', 'c2']);
      expect(calls[1].arguments, '{"city":"Paris"}');
      expect(calls.every((call) => call.isComplete), true);
      final truncated = DeepSeekAdapter().createDecoder();
      truncated.add(
        SseEvent(
          jsonEncode(
            deepChunk(
              calls: [
                {
                  'index': 0,
                  'id': 'c',
                  'function': {'name': 'time', 'arguments': '{'},
                },
              ],
              finish: 'length',
            ),
          ),
        ),
      );
      truncated.add(const SseEvent('[DONE]'));
      expect(
        truncated.message.parts.whereType<ToolCallPart>().single.isComplete,
        false,
      );
    },
  );

  test('OpenAI stream matches final output without duplicating deltas', () {
    final decoder = OpenAiAdapter().createDecoder();
    void add(Map<String, dynamic> json) =>
        decoder.add(SseEvent(jsonEncode(json)));
    add({
      'type': 'response.output_item.added',
      'output_index': 0,
      'item': {
        'type': 'function_call',
        'call_id': 'c1',
        'name': 'weather',
        'arguments': '',
      },
    });
    add({
      'type': 'response.function_call_arguments.delta',
      'output_index': 0,
      'delta': '{"city":',
    });
    add({
      'type': 'response.function_call_arguments.delta',
      'output_index': 0,
      'delta': '"Paris"}',
    });
    final item = {
      'type': 'function_call',
      'status': 'completed',
      'call_id': 'c1',
      'name': 'weather',
      'arguments': '{"city":"Paris"}',
    };
    add({'type': 'response.output_item.done', 'output_index': 0, 'item': item});
    add({
      'type': 'response.completed',
      'response': openResponse(output: [item]),
    });
    expect(
      decoder.message.parts.whereType<ToolCallPart>().single.arguments,
      '{"city":"Paris"}',
    );
    expect(decoder.finishReason, FinishReason.toolCalls);
    expect(decoder.usage!.totalTokens, 12);
    expect(decoder.done, true);
  });

  test(
    'OpenAI preserves encrypted reasoning and incomplete/refusal semantics',
    () {
      final decoder = OpenAiAdapter().createDecoder();
      decoder.decodeResponse(
        openResponse(
          output: [
            {
              'type': 'reasoning',
              'id': 'r1',
              'summary': [
                {'type': 'summary_text', 'text': 'summary'},
              ],
              'encrypted_content': 'encrypted',
            },
            {
              'type': 'message',
              'role': 'assistant',
              'content': [
                {'type': 'refusal', 'refusal': 'cannot comply'},
              ],
            },
          ],
        ),
      );
      expect(decoder.finishReason, FinishReason.refusal);
      expect(
        decoder.message.parts
            .whereType<ReasoningPart>()
            .single
            .replay!
            .data['encrypted_content'],
        'encrypted',
      );
      final incomplete = OpenAiAdapter().createDecoder();
      incomplete.decodeResponse(
        openResponse(status: 'incomplete', reason: 'max_output_tokens'),
      );
      expect(incomplete.finishReason, FinishReason.length);
      expect(incomplete.message.text, 'Hello');
    },
  );
}
