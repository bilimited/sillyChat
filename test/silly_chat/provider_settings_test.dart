import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_example/silly-chat/api/api.dart';
import 'package:flutter_example/silly-chat/models/app_settings.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_connection.dart';
import 'package:flutter_example/silly-chat/notifiers/provider_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/settings_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/provider_repository.dart';
import 'package:flutter_example/silly-chat/storage/credential_store.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'api/api_test_support.dart';
import 'settings_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ProviderContainer container;
  late MemoryCredentials credentials;
  late ConnectionManager manager;
  late FakeAdapter adapter;

  ProviderContainer makeContainer() => ProviderContainer(
    overrides: [
      dataDirectoryProvider.overrideWith(
        (ref) async => Directory('${directory.path}/data'),
      ),
      cacheDirectoryProvider.overrideWith(
        (ref) async => Directory('${directory.path}/cache'),
      ),
      credentialStoreProvider.overrideWithValue(credentials),
      chatConnectionsProvider.overrideWithValue(manager),
    ],
    retry: (_, __) => null,
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-chat-provider-');
    credentials = MemoryCredentials();
    adapter = FakeAdapter(
      (_) => jsonBody({
        'data': [
          {'id': 'remote-model'},
        ],
      }),
    );
    manager = ConnectionManager(
      dioFactory: (_) => Dio()..httpClientAdapter = adapter,
    );
    container = makeContainer();
    await container.read(providersProvider.future);
    await container.read(settingsProvider.future);
  });
  tearDown(() async {
    await manager.close();
    container.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'builtins load without keys and cannot be edited, added or deleted through data access',
    () async {
      final repository = await container.read(
        providerRepositoryProvider.future,
      );
      final entries = container.read(providersProvider).requireValue.items;
      expect(entries.map((entry) => entry.id), [
        'builtin_deepseek',
        'builtin_openai',
      ]);
      expect(
        entries.every((entry) => !entry.hasKey && entry.profile.isBuiltin),
        true,
      );
      expect(adapter.requests, isEmpty);
      await expectLater(
        Future.sync(() => repository.delete('builtin_openai')),
        throwsStateError,
      );
      await expectLater(
        Future.sync(
          () => repository.save(entries.first.profile.copyWith(name: '覆盖')),
        ),
        throwsStateError,
      );
      await expectLater(
        container
            .read(providersProvider.notifier)
            .saveCustom(
              id: 'builtin_openai',
              name: '伪装',
              baseUrl: 'https://example.com/v1',
            ),
        throwsStateError,
      );
      expect((await repository.get('builtin_openai'))!.name, 'OpenAI');
    },
  );

  test(
    'custom definition, separate credentials and purpose selections survive a new container',
    () async {
      final notifier = container.read(providersProvider.notifier);
      final id = await notifier.saveCustom(
        name: '本地服务',
        baseUrl: 'https://example.com/v1',
        apiKey: 'private-key',
      );
      await notifier.addModel(id, 'custom-model');
      await container
          .read(settingsProvider.notifier)
          .setModel(
            ModelPurpose.chat,
            ModelRef(providerId: id, modelId: 'custom-model'),
          );
      final settings = container.read(settingsProvider).requireValue;
      expect(settings.modelFor(ModelPurpose.quick)!.providerId, id);
      await container
          .read(settingsProvider.notifier)
          .setNetwork(
            const ApiNetworkOptions(connectTimeout: Duration(seconds: 7)),
          );
      final file = File('${directory.path}/data/providers/$id.json');
      expect(await file.readAsString(), isNot(contains('private-key')));
      expect(credentials.values[id], 'private-key');
      container.dispose();
      container = makeContainer();
      final loaded = await container.read(providersProvider.future);
      expect(loaded.items.last.hasKey, true);
      expect(loaded.items.last.models.single.id, 'custom-model');
      expect(
        (await container.read(
          settingsProvider.future,
        )).defaultModel!.providerId,
        id,
      );
      final resolved = await resolveChatModel(
        container.read(bridgeRefProvider),
      );
      expect(resolved.client.config.baseUrl, 'https://example.com/v1');
      expect(resolved.model.id, 'custom-model');
      expect(resolved.client.config.connectTimeout, const Duration(seconds: 7));
    },
  );

  test(
    'credential failure is reported, partial definition remains readable and retry keeps its ID',
    () async {
      final notifier = container.read(providersProvider.notifier);
      credentials.failWrite = true;
      await expectLater(
        notifier.saveCustom(
          id: 'custom',
          name: '服务',
          baseUrl: 'https://example.com/v1',
          apiKey: 'secret',
        ),
        throwsStateError,
      );
      final entry = container.read(providersProvider).requireValue.items.last;
      expect(entry.id, 'custom');
      expect(entry.hasKey, false);
      credentials.failWrite = false;
      await notifier.saveCustom(
        id: 'custom',
        name: '服务',
        baseUrl: 'https://example.com/v1',
        apiKey: 'secret',
      );
      expect(
        container
            .read(providersProvider)
            .requireValue
            .items
            .where((entry) => entry.id == 'custom'),
        hasLength(1),
      );
      expect(
        container.read(providersProvider).requireValue.items.last.hasKey,
        true,
      );
    },
  );

  test(
    'manual model windows survive discovery, cache loss and reload',
    () async {
      final notifier = container.read(providersProvider.notifier);
      final id = await notifier.saveCustom(
        name: '兼容接口',
        baseUrl: 'https://example.com/v1',
        apiKey: 'key',
      );
      final repository = await container.read(
        providerRepositoryProvider.future,
      );
      await repository.saveModels((await repository.get(id))!, [
        ModelDescriptor(
          id: 'remote-model',
          contextWindow: 2000,
          supportsImages: true,
        ),
      ]);
      await notifier.reload();
      await notifier.setModelContextWindow(id, 'remote-model', 1000);
      var entry = container.read(providersProvider).requireValue.items.last;
      expect(entry.models.single.contextWindow, 1000);
      expect(entry.models.single.supportsImages, true);
      await notifier.setModelContextWindow(id, 'remote-model', null);
      expect(
        container
            .read(providersProvider)
            .requireValue
            .items
            .last
            .models
            .single
            .contextWindow,
        2000,
      );
      await notifier.setModelContextWindow(id, 'remote-model', 1000);
      await notifier.refreshModels(id, const ApiNetworkOptions());
      expect(
        container
            .read(providersProvider)
            .requireValue
            .items
            .last
            .models
            .single
            .contextWindow,
        1000,
      );
      await expectLater(
        notifier.setModelContextWindow(id, 'remote-model', 0),
        throwsFormatException,
      );
      await expectLater(
        notifier.setModelContextWindow('builtin_openai', 'gpt-4.1', 1),
        throwsStateError,
      );
      await (await container.read(
        cacheFileStoreProvider.future,
      )).delete('provider_models', id);
      container.dispose();
      container = makeContainer();
      entry = (await container.read(providersProvider.future)).items.last;
      expect(entry.models.single.contextWindow, 1000);
      final resolved = await container
          .read(providersProvider.notifier)
          .resolve(
            ModelRef(providerId: id, modelId: 'remote-model'),
            const ApiNetworkOptions(),
          );
      expect(resolved.model.contextWindow, 1000);
    },
  );

  test(
    'refresh merges known capabilities, isolates custom providers and retains cache on failure',
    () async {
      final notifier = container.read(providersProvider.notifier);
      await notifier.setKey('builtin_openai', 'openai-key');
      adapter = FakeAdapter(
        (_) => jsonBody({
          'data': [
            {'id': 'gpt-4.1'},
            {'id': 'new-model'},
          ],
        }),
      );
      await notifier.refreshModels('builtin_openai', const ApiNetworkOptions());
      var entry = container
          .read(providersProvider)
          .requireValue
          .items
          .firstWhere((entry) => entry.id == 'builtin_openai');
      expect(
        entry.models
            .firstWhere((model) => model.id == 'gpt-4.1')
            .supportsImages,
        true,
      );
      expect(
        entry.models
            .firstWhere((model) => model.id == 'new-model')
            .supportsImages,
        isNull,
      );
      expect(entry.refreshedAt, isNotNull);
      final custom = await notifier.saveCustom(
        name: '兼容接口',
        baseUrl: 'https://custom.example/v1',
        apiKey: 'custom-key',
      );
      await notifier.refreshModels(custom, const ApiNetworkOptions());
      entry = container.read(providersProvider).requireValue.items.last;
      expect(
        entry.models
            .firstWhere((model) => model.id == 'gpt-4.1')
            .supportsImages,
        isNull,
      );
      final before =
          await File(
            '${directory.path}/cache/provider_models/$custom.json',
          ).readAsString();
      // 新连接使用失败响应，失败不得覆盖成功缓存。
      adapter = FakeAdapter(
        (_) => jsonBody({
          'error': {'message': 'unavailable'},
        }, status: 503),
      );
      await notifier.setKey(custom, 'changed-key');
      await expectLater(
        notifier.refreshModels(custom, const ApiNetworkOptions()),
        throwsA(isA<ApiException>()),
      );
      expect(
        await File(
          '${directory.path}/cache/provider_models/$custom.json',
        ).readAsString(),
        before,
      );
    },
  );

  test(
    'deletion preserves missing purpose references and resolution never switches providers silently',
    () async {
      final notifier = container.read(providersProvider.notifier);
      final id = await notifier.saveCustom(
        name: '待删除',
        baseUrl: 'https://custom.example/v1',
        apiKey: 'key',
      );
      await container
          .read(settingsProvider.notifier)
          .setModel(ModelPurpose.chat, ModelRef(providerId: id, modelId: 'm'));
      await notifier.delete(id);
      expect(credentials.values.containsKey(id), false);
      expect(
        container.read(settingsProvider).requireValue.defaultModel!.providerId,
        id,
      );
      await expectLater(
        resolveChatModel(container.read(bridgeRefProvider)),
        throwsA(
          isA<ApiException>().having(
            (error) => error.message,
            'message',
            contains('已删除'),
          ),
        ),
      );
      expect(adapter.requests, isEmpty);
    },
  );

  test(
    'unknown versions and corrupt provider files are reported separately without modifying them',
    () async {
      final store = await container.read(jsonFileStoreProvider.future);
      await store.write('providers', 'old', {'id': 'old', 'name': '旧占位'});
      await store.write('providers', 'future', {
        'id': 'future',
      }, schemaVersion: 99);
      final original =
          await File(
            '${directory.path}/data/providers/old.json',
          ).readAsString();
      await container.read(providersProvider.notifier).reload();
      final result = container.read(providersProvider).requireValue;
      expect(result.items, hasLength(2));
      expect(
        result.issues.map((issue) => issue.id),
        unorderedEquals(['old', 'future']),
      );
      expect(
        await File('${directory.path}/data/providers/old.json').readAsString(),
        original,
      );
    },
  );

  test(
    'connection replacement lets an active request finish; clearing the key cancels it',
    () async {
      final notifier = container.read(providersProvider.notifier);
      await notifier.setKey('builtin_deepseek', 'first-key');
      final source = StreamController<Uint8List>();
      addTearDown(source.close);
      adapter = FakeAdapter((_) => liveBody(source));
      final first = await notifier.resolve(
        ModelRef(providerId: 'builtin_deepseek', modelId: 'deepseek-flash'),
        const ApiNetworkOptions(),
      );
      final handle = first.client.generate(request());
      final received = Completer<void>();
      handle.events.listen((event) {
        if (event is TextDelta && !received.isCompleted) received.complete();
      });
      source.add(wire(sse(deepChunk(text: '部分'))));
      await received.future;
      await notifier.setKey('builtin_deepseek', 'new-key');
      final second = await notifier.resolve(
        ModelRef(providerId: 'builtin_deepseek', modelId: 'deepseek-flash'),
        const ApiNetworkOptions(),
      );
      expect(identical(first.client, second.client), false);
      expect(first.client.isClosed, false);
      source.add(
        wire(sse(deepChunk(text: '完成', finish: 'stop')) + 'data: [DONE]\n\n'),
      );
      expect((await handle.result).state, RequestState.completed);
      await Future<void>.delayed(Duration.zero);
      expect(first.client.isClosed, true);
      final secondSource = StreamController<Uint8List>();
      addTearDown(secondSource.close);
      adapter = FakeAdapter((_) => liveBody(secondSource));
      await notifier.setKey('builtin_deepseek', 'third-key');
      final third = await notifier.resolve(
        ModelRef(providerId: 'builtin_deepseek', modelId: 'deepseek-flash'),
        const ApiNetworkOptions(),
      );
      final pending = third.client.generate(request());
      final ready = Completer<void>();
      pending.events.listen((event) {
        if (event is TextDelta && !ready.isCompleted) ready.complete();
      });
      secondSource.add(wire(sse(deepChunk(text: '待停止'))));
      await ready.future;
      await notifier.clearKey('builtin_deepseek');
      expect((await pending.result).state, RequestState.cancelled);
    },
  );

  test(
    'generic Chat Completions handles text, refusal and keeps capabilities unknown without DeepSeek parameters',
    () async {
      adapter = FakeAdapter(
        (_) =>
            adapter.requests.length == 1
                ? sseBody(
                  sse(deepChunk(text: '兼容回复', finish: 'stop')) +
                      'data: [DONE]\n\n',
                )
                : jsonBody({
                  'id': 'refusal',
                  'model': 'gpt-4.1',
                  'choices': [
                    {
                      'index': 0,
                      'message': {
                        'role': 'assistant',
                        'content': null,
                        'refusal': '无法协助',
                      },
                      'finish_reason': 'stop',
                    },
                  ],
                }),
      );
      final id = await container
          .read(providersProvider.notifier)
          .saveCustom(
            name: '兼容服务',
            baseUrl: 'https://custom.example/v1',
            apiKey: 'key',
          );
      final resolved = await container
          .read(providersProvider.notifier)
          .resolve(
            ModelRef(providerId: id, modelId: 'gpt-4.1'),
            const ApiNetworkOptions(),
          );
      expect(resolved.model.supportsImages, isNull);
      final result =
          await resolved.client
              .generate(
                ChatRequest(
                  model: 'gpt-4.1',
                  messages: [ChatMessage.text(ChatRole.user, 'hi')],
                ),
              )
              .result;
      expect(result.text, '兼容回复');
      expect(result.state, RequestState.completed);
      expect(
        adapter.requests.single.path,
        'https://custom.example/v1/chat/completions',
      );
      expect(adapter.requests.single.data['thinking'], isNull);
      expect(adapter.requests.single.data['reasoning_content'], isNull);
      final refusal =
          await resolved.client
              .generate(
                ChatRequest(
                  model: 'gpt-4.1',
                  stream: false,
                  messages: [ChatMessage.text(ChatRole.user, 'hello')],
                ),
              )
              .result;
      expect(refusal.state, RequestState.completed);
      expect(
        refusal.message.parts.whereType<RefusalPart>().single.text,
        '无法协助',
      );
    },
  );
}

final bridgeRefProvider = Provider<Ref>((ref) => ref);
