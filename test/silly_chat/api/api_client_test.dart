import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_example/silly-chat/api/api.dart';

import 'api_test_support.dart';

void main() {
  test(
    'nonstream result has one terminal event and releases the request',
    () async {
      final adapter = FakeAdapter((_) => jsonBody(deepResponse()));
      final client = fakeClient(adapter);
      addTearDown(client.close);
      final handle = client.generate(request(stream: false));
      final events = handle.events.toList();
      final result = await handle.result;
      expect(result.state, RequestState.completed);
      expect(result.text, 'OK');
      expect((await events).whereType<ChatFinished>(), hasLength(1));
      expect(client.activeRequestCount, 0);
      expect(
        adapter.requests.single.uri.toString(),
        'https://api.deepseek.com/chat/completions',
      );
      expect(adapter.requests.single.connectTimeout, config().connectTimeout);
    },
  );

  test('OpenAI uses Responses with the same result contract', () async {
    final adapter = FakeAdapter((_) => jsonBody(openResponse()));
    final client = fakeClient(
      adapter,
      connection: config(ApiAdapterType.openaiResponses),
    );
    addTearDown(client.close);
    final result = await client.generate(request(stream: false)).result;
    expect(result.text, 'Hello');
    expect(result.usage!.cachedInputTokens, 4);
    expect(adapter.requests.single.path, 'https://api.openai.com/v1/responses');
    expect(adapter.requests.single.data['store'], false);
  });

  test(
    'SSE ends at terminal marker without waiting for server socket close',
    () async {
      final source = StreamController<Uint8List>();
      addTearDown(source.close);
      final adapter = FakeAdapter((_) => liveBody(source));
      final client = fakeClient(adapter);
      addTearDown(client.close);
      final handle = client.generate(request());
      source.add(
        wire(
          sse(deepChunk(text: 'hello')) +
              sse(
                deepChunk(
                  finish: 'stop',
                  usage: {
                    'prompt_tokens': 2,
                    'completion_tokens': 1,
                    'total_tokens': 3,
                  },
                ),
              ) +
              'data: [DONE]\n\n',
        ),
      );
      final result = await handle.result.timeout(const Duration(seconds: 2));
      expect(result.state, RequestState.completed);
      expect(result.text, 'hello');
      expect(result.usage!.totalTokens, 3);
      expect(client.activeRequestCount, 0);
    },
  );

  test(
    'unexpected EOF preserves partial text and is never successful',
    () async {
      final client = fakeClient(
        FakeAdapter((_) => sseBody(sse(deepChunk(text: 'partial')))),
      );
      addTearDown(client.close);
      final handle = client.generate(request());
      final events = handle.events.toList();
      final result = await handle.result;
      expect(result.state, RequestState.failed);
      expect(result.error!.type, ApiErrorType.protocol);
      expect(result.text, 'partial');
      expect((await events).whereType<ChatFinished>(), hasLength(1));
      expect(client.activeRequestCount, 0);
    },
  );

  test(
    'OpenAI EOF preserves output deltas and partial call arguments',
    () async {
      final client = fakeClient(
        FakeAdapter(
          (_) => sseBody(
            sse({
                  'type': 'response.output_text.delta',
                  'output_index': 0,
                  'content_index': 0,
                  'delta': 'partial',
                }) +
                sse({
                  'type': 'response.output_item.added',
                  'output_index': 1,
                  'item': {
                    'type': 'function_call',
                    'call_id': 'c1',
                    'name': 'weather',
                    'arguments': '',
                  },
                }) +
                sse({
                  'type': 'response.function_call_arguments.delta',
                  'output_index': 1,
                  'delta': '{',
                }),
          ),
        ),
        connection: config(ApiAdapterType.openaiResponses),
      );
      addTearDown(client.close);
      final result = await client.generate(request()).result;
      expect(result.state, RequestState.failed);
      expect(result.text, 'partial');
      expect(
        result.message.parts.whereType<ToolCallPart>().single.arguments,
        '{',
      );
      expect(result.toolCalls, isEmpty);
    },
  );

  test(
    'HTTP errors retain status, provider code, retry hint and redact key',
    () async {
      final adapter = FakeAdapter(
        (_) => jsonBody(
          {
            'error': {
              'code': 'rate_limit_exceeded',
              'message': 'retry test-secret-key',
            },
          },
          status: 429,
          headers: {
            'x-request-id': ['request-42'],
            'retry-after': ['3'],
          },
        ),
      );
      final client = fakeClient(adapter);
      addTearDown(client.close);
      final result = await client.generate(request()).result;
      expect(result.state, RequestState.failed);
      expect(result.error!.type, ApiErrorType.rateLimit);
      expect(result.error!.statusCode, 429);
      expect(result.requestId, 'request-42');
      expect(result.error!.retryAfter, const Duration(seconds: 3));
      expect(result.error!.message, 'retry [REDACTED]');
      expect(result.error!.toString(), isNot(contains('test-secret-key')));
      expect(adapter.requests, hasLength(1)); // No automatic generation retry.
    },
  );

  test('non-JSON HTTP errors keep their HTTP classification', () async {
    final client = fakeClient(
      FakeAdapter(
        (_) => ResponseBody.fromString('<html>bad gateway</html>', 502),
      ),
    );
    addTearDown(client.close);
    final result = await client.generate(request()).result;
    expect(result.error!.type, ApiErrorType.server);
    expect(result.error!.statusCode, 502);
  });

  test('capability validation fails before making a request', () async {
    final adapter = FakeAdapter((_) => jsonBody(deepResponse()));
    final client = fakeClient(adapter);
    addTearDown(client.close);
    final result =
        await client
            .generate(
              request(
                messages: [
                  ChatMessage(
                    role: ChatRole.user,
                    parts: [
                      const ImagePart.url('https://example.com/image.png'),
                    ],
                  ),
                ],
                modelOverride: ModelDescriptor(
                  id: 'deepseek-flash',
                  supportsImages: false,
                ),
              ),
            )
            .result;
    expect(result.error!.type, ApiErrorType.unsupported);
    expect(adapter.requests, isEmpty);
  });

  test('immediate repeated cancellation performs no network request', () async {
    final adapter = FakeAdapter((_) => jsonBody(deepResponse()));
    final client = fakeClient(adapter);
    addTearDown(client.close);
    final handle = client.generate(request());
    handle.cancel();
    handle.cancel();
    final result = await handle.result;
    expect(result.state, RequestState.cancelled);
    expect(adapter.requests, isEmpty);
    expect(client.activeRequestCount, 0);
  });

  test(
    'cancelling one active request does not cancel another on the pool',
    () async {
      final source = StreamController<Uint8List>();
      addTearDown(source.close);
      var count = 0;
      final adapter = FakeAdapter(
        (_) =>
            ++count == 1
                ? liveBody(source)
                : sseBody(
                  sse(deepChunk(text: 'second', finish: 'stop')) +
                      'data: [DONE]\n\n',
                ),
      );
      final client = fakeClient(adapter);
      addTearDown(client.close);
      final first = client.generate(request());
      final received = Completer<void>();
      final events = <ChatEvent>[];
      first.events.listen((event) {
        events.add(event);
        if (event is TextDelta) received.complete();
      });
      source.add(wire(sse(deepChunk(text: 'partial'))));
      await received.future;
      final second = client.generate(request());
      first.cancel();
      final results = await Future.wait([first.result, second.result]);
      expect(results[0].state, RequestState.cancelled);
      expect(results[0].text, 'partial');
      expect(results[1].state, RequestState.completed);
      expect(results[1].text, 'second');
      await Future<void>.delayed(Duration.zero);
      expect(events.whereType<ChatFinished>(), hasLength(1));
      expect(client.activeRequestCount, 0);
    },
  );

  test(
    'cancelling the last event subscription cancels the HTTP request',
    () async {
      final source = StreamController<Uint8List>();
      addTearDown(source.close);
      final client = fakeClient(FakeAdapter((_) => liveBody(source)));
      addTearDown(client.close);
      final handle = client.generate(request());
      final received = Completer<void>();
      final subscription = handle.events.listen((event) {
        if (event is TextDelta) received.complete();
      });
      source.add(wire(sse(deepChunk(text: 'partial'))));
      await received.future;
      await subscription.cancel();
      expect((await handle.result).state, RequestState.cancelled);
    },
  );

  test(
    'inactivity before the first SSE byte times out and releases state',
    () async {
      final source = StreamController<Uint8List>();
      addTearDown(source.close);
      final client = fakeClient(
        FakeAdapter((_) => liveBody(source)),
        connection: config(
          ApiAdapterType.deepseek,
          const Duration(milliseconds: 40),
        ),
      );
      addTearDown(client.close);
      final result = await client.generate(request()).result;
      expect(result.error!.type, ApiErrorType.timeout);
      expect(client.activeRequestCount, 0);
    },
  );

  test(
    'malformed SSE JSON and embedded provider errors are explicit failures',
    () async {
      final malformed = fakeClient(
        FakeAdapter((_) => sseBody('data: {bad}\n\n')),
      );
      addTearDown(malformed.close);
      expect(
        (await malformed.generate(request()).result).error!.type,
        ApiErrorType.protocol,
      );
      final embedded = fakeClient(
        FakeAdapter(
          (_) => sseBody(
            sse({
              'error': {'code': 'insufficient_quota', 'message': 'No balance'},
            }),
          ),
        ),
      );
      addTearDown(embedded.close);
      expect(
        (await embedded.generate(request()).result).error!.type,
        ApiErrorType.quota,
      );
    },
  );

  test(
    'live model metadata and per-request overrides take precedence',
    () async {
      final client = fakeClient(
        FakeAdapter(
          (_) => jsonBody({
            'data': [
              {
                'id': 'deepseek-flash',
                'name': 'Live',
                'context_window': 2000000,
                'max_output_tokens': 10000,
                'input_modalities': ['text'],
                'effort': {
                  'supported_levels': ['low', 'high'],
                },
              },
              {'id': 'custom-model'},
            ],
          }),
        ),
      );
      addTearDown(client.close);
      final models = await client.listModels();
      expect(models.first.contextWindow, 2000000);
      expect(models.first.supportsImages, false);
      expect(models.first.supportsTools, isNull);
      expect(models.first.reasoningEfforts, ['none', 'low', 'high']);
      expect(models.last.supportsImages, isNull);
      expect(models.last.contextWindow, isNull);
      expect(
        client
            .model(
              'deepseek-flash',
              override: ModelDescriptor(
                id: 'deepseek-flash',
                supportsImages: true,
              ),
            )
            .supportsImages,
        true,
      );
    },
  );

  test(
    'balance is typed, and unsupported balance queries do not send HTTP',
    () async {
      final client = fakeClient(
        FakeAdapter(
          (_) => jsonBody({
            'is_available': true,
            'balance_infos': [
              {
                'currency': 'CNY',
                'total_balance': '1.10',
                'granted_balance': '0.10',
                'topped_up_balance': '1.00',
              },
            ],
          }),
        ),
      );
      addTearDown(client.close);
      final balance = await client.fetchBalance();
      expect(balance.entries.single.total, '1.10');
      final adapter = FakeAdapter((_) => jsonBody({}));
      final openai = fakeClient(
        adapter,
        connection: config(ApiAdapterType.openaiResponses),
      );
      addTearDown(openai.close);
      await expectLater(
        openai.fetchBalance(),
        throwsA(
          isA<ApiException>().having(
            (e) => e.type,
            'type',
            ApiErrorType.unsupported,
          ),
        ),
      );
      expect(adapter.requests, isEmpty);
    },
  );

  test(
    'connection test accepts a valid response and honours pre-cancellation',
    () async {
      final adapter = FakeAdapter(
        (_) => jsonBody(deepResponse(text: 'different response')),
      );
      final client = fakeClient(adapter);
      addTearDown(client.close);
      final check = await client.testConnection(model: 'deepseek-flash');
      expect(check.succeeded, true);
      expect(adapter.requests.single.data['thinking'], {'type': 'disabled'});
      final cancellation = ApiCancellation()..cancel();
      final cancelled = await client.testConnection(
        model: 'deepseek-flash',
        cancellation: cancellation,
      );
      expect(cancelled.result.state, RequestState.cancelled);
      expect(adapter.requests, hasLength(1));
    },
  );

  test(
    'close waits for active generation and auxiliary cancellation',
    () async {
      final listening = [Completer<void>(), Completer<void>()];
      final sources = [
        for (final ready in listening)
          StreamController<Uint8List>(onListen: ready.complete),
      ];
      for (final source in sources) {
        addTearDown(source.close);
      }
      var count = 0;
      final adapter = FakeAdapter((_) => liveBody(sources[count++]));
      final client = fakeClient(adapter);
      final handle = client.generate(request());
      // Attach the error expectation before closing the pool.
      final models = expectLater(
        client.listModels(),
        throwsA(
          isA<ApiException>().having(
            (e) => e.type,
            'type',
            ApiErrorType.cancelled,
          ),
        ),
      );
      await Future.wait(listening.map((ready) => ready.future));
      await client.close();
      await models;
      expect((await handle.result).state, RequestState.cancelled);
      expect(client.activeRequestCount, 0);
      expect(adapter.closed, true);
      expect(() => client.generate(request()), throwsA(isA<ApiException>()));
      await client.close();
    },
  );

  test(
    'manager reuses identical snapshots and retires changed connections',
    () async {
      final adapters = <FakeAdapter>[];
      final manager = ConnectionManager(
        configs: [config()],
        dioFactory: (_) {
          final adapter = FakeAdapter((_) => jsonBody(deepResponse()));
          adapters.add(adapter);
          return Dio()..httpClientAdapter = adapter;
        },
      );
      addTearDown(manager.close);
      final first = manager.client('deepseek');
      await manager.register(config());
      expect(identical(manager.client('deepseek'), first), true);
      await manager.register(
        ApiConfig(
          id: 'deepseek',
          adapterType: ApiAdapterType.deepseek,
          apiKey: 'new-key',
          baseUrl: 'https://api.deepseek.com',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(first.isClosed, true);
      expect(adapters.first.closed, true);
      expect(identical(manager.client('deepseek'), first), false);
      await manager.remove('deepseek');
      expect(() => manager.client('deepseek'), throwsA(isA<ApiException>()));
    },
  );
}
