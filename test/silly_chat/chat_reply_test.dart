import 'dart:async';
import 'dart:io';
import 'package:flutter_example/silly-chat/models/app_settings.dart';
import 'package:flutter_example/silly-chat/notifiers/settings_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/provider_notifier.dart';
import 'package:flutter_example/silly-chat/storage/credential_store.dart';
import 'settings_test_support.dart';
import 'package:flutter_example/silly-chat/models/preset.dart';
import 'package:flutter_example/silly-chat/notifiers/preset_notifier.dart';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_example/silly-chat/api/api.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_connection.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_context.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_reply_state.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api/api_test_support.dart';

class _Repository extends ConversationRepository {
  _Repository(super.store, {required super.cacheStore});
  bool failSave = false;

  @override
  Future<void> save(Conversation entity) async {
    if (failSave) throw const FileSystemException('save failed');
    return super.save(entity);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ProviderContainer container;
  late ConnectionManager connections;
  late FakeAdapter adapter;
  late _Repository repository;
  late String id;
  late ProviderSubscription<AsyncValue<Conversation?>> chatSubscription;
  final character = const AssistantCharacter(
    id: 'assistant',
    name: '助手',
    prompt: '角色提示词',
  );

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 300; i++) {
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('reply did not finish');
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-chat-reply-');
    final store = JsonFileStore(directory);
    repository = _Repository(
      store,
      cacheStore: JsonFileStore(Directory('${directory.path}/cache')),
    );
    await CharacterRepository(store).save(character);
    adapter = FakeAdapter(
      (_) => sseBody(
        sse(deepChunk(text: '自动回复', finish: 'stop')) + 'data: [DONE]\n\n',
      ),
    );
    connections = ConnectionManager(
      configs: [config()],
      dioFactory: (_) => Dio()..httpClientAdapter = adapter,
    );
    container = ProviderContainer(
      overrides: [
        dataDirectoryProvider.overrideWith((ref) async => directory),
        cacheDirectoryProvider.overrideWith(
          (ref) async => Directory('${directory.path}/cache'),
        ),
        credentialStoreProvider.overrideWithValue(MemoryCredentials()),
        conversationRepositoryProvider.overrideWith((ref) async => repository),
        chatConnectionsProvider.overrideWithValue(connections),
      ],
      retry: (_, __) => null,
    );
    await container
        .read(providersProvider.notifier)
        .setKey('builtin_deepseek', 'test-secret-key');
    await container
        .read(settingsProvider.notifier)
        .setModel(
          ModelPurpose.chat,
          ModelRef(providerId: 'builtin_deepseek', modelId: 'deepseek-flash'),
        );
    id =
        (await container
            .read(conversationsProvider.notifier)
            .createDirect('对话', characterId: character.id)).id;
    chatSubscription = container.listen(chatProvider(id), (_, __) {});
    container.listen(chatReplyProvider(id), (_, __) {});
    await container.read(chatProvider(id).future);
  });

  tearDown(() async {
    await connections.close();
    await until(() => !container.read(chatReplyProvider(id)).running);
    container.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'send bridges prompt and selected history to API and persists a complete reply',
    () async {
      final chat = container.read(chatProvider(id).notifier);
      final old = await chat.send('原问题');
      await chat.editMessage(old.message.id, '选中问题');
      await chat.addCharacterMessage(character.id, '历史回复');
      await chat.sendAndReply('新问题');
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final request = adapter.requests.single.data as Map;
      expect((request['messages'] as List).map((m) => m['content']), [
        '角色提示词',
        '选中问题',
        '历史回复',
        '新问题',
      ]);
      expect((request['messages'] as List).map((m) => m['role']), [
        'system',
        'user',
        'assistant',
        'user',
      ]);
      final saved = (await repository.get(id))!;
      expect(saved.messages, hasLength(4));
      expect(saved.messages.last.content, '自动回复');
      expect(
        saved.messages.last.activeVersion.state,
        MessageVersionState.complete,
      );
      expect(
        (saved.messages.last.sender as CharacterSender).characterId,
        character.id,
      );
    },
  );

  test(
    'regeneration uses only prefix context and appends a version without touching later messages',
    () async {
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('第一个问题');
      final target = await chat.addCharacterMessage(character.id, '原回答');
      final later = (await chat.send('后续问题')).message;
      await chat.generateReply(regenerateMessageId: target.id);
      final saved = (await repository.get(id))!;
      expect(saved.messages, hasLength(3));
      expect(saved.messages[1].id, target.id);
      expect(saved.messages[1].versions.map((v) => v.content), ['原回答', '自动回复']);
      expect(saved.messages[1].content, '自动回复');
      expect(saved.messages.last.id, later.id);
      expect(
        ((adapter.requests.single.data as Map)['messages'] as List).map(
          (m) => m['content'],
        ),
        ['角色提示词', '第一个问题'],
      );
    },
  );

  test(
    'failed request retries the reply without creating another user message',
    () async {
      adapter = FakeAdapter(
        (_) =>
            adapter.requests.length == 1
                ? jsonBody({
                  'error': {'message': 'temporarily unavailable'},
                }, status: 503)
                : sseBody(
                  sse(deepChunk(text: '重试成功', finish: 'stop')) +
                      'data: [DONE]\n\n',
                ),
      );
      final chat = container.read(chatProvider(id).notifier);
      await chat.sendAndReply('问题只发一次');
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect(container.read(chatReplyProvider(id)).error, isNotNull);
      expect((await repository.get(id))!.messages, hasLength(1));
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, isNull);
      final messages = (await repository.get(id))!.messages;
      expect(messages.where((m) => m.sender is UserSender), hasLength(1));
      expect(messages.last.content, '重试成功');
    },
  );

  test(
    'stream stays alive without page listeners, checkpoints, rejects mutation and stops independently',
    () async {
      final source = StreamController<Uint8List>();
      addTearDown(source.close);
      adapter = FakeAdapter((_) => liveBody(source));
      await connections.register(
        config(ApiAdapterType.deepseek, const Duration(seconds: 10)),
      );
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('问题');
      final page = container.listen(chatProvider(id), (_, __) {});
      final generation = chat.generateReply();
      await until(() => adapter.requests.isNotEmpty);
      page.close();
      chatSubscription.close();
      await container.pump();
      await Future<void>.delayed(const Duration(milliseconds: 2050));
      source.add(wire(sse(deepChunk(text: '部分正文'))));
      await until(
        () => container.read(chatProvider(id)).value?.messages.length == 2,
      );
      await until(() => !container.read(chatProvider(id)).isLoading);
      await expectLater(
        chat.editMessage(
          container.read(chatProvider(id)).value!.messages.first.id,
          '不应修改',
        ),
        throwsStateError,
      );
      // 同一会话重复生成不会发送第二个请求。
      await chat.generateReply();
      expect(adapter.requests, hasLength(1));
      Conversation? checkpoint;
      for (var i = 0; i < 100; i++) {
        checkpoint = await repository.get(id);
        if (checkpoint!.messages.length == 2) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(checkpoint!.messages.last.content, '部分正文');
      expect(
        checkpoint.messages.last.activeVersion.state,
        MessageVersionState.incomplete,
      );
      chat.stopReply();
      await generation;
      expect(container.read(chatReplyProvider(id)).error, isNotNull);
      final saved = (await repository.get(id))!;
      expect(saved.messages.last.content, '部分正文');
      expect(
        buildChatContext(
          conversation: saved,
          characters: {character.id: character},
        ).map((m) => m.text),
        ['角色提示词', '问题'],
      );
      final partialId = saved.messages.last.id;
      adapter = FakeAdapter(
        (_) => sseBody(
          sse(deepChunk(text: '完整重试', finish: 'stop')) + 'data: [DONE]\n\n',
        ),
      );
      // 旧客户端复用其 adapter，显式更新连接，模拟用户换配置后重试。
      await container
          .read(providersProvider.notifier)
          .setKey('builtin_deepseek', 'new-test-key');
      // 终态后无页面订阅即释放，重新进入必须从 provider 取得新的 Notifier。
      await container.pump();
      expect(container.exists(chatProvider(id)), isFalse);
      await container
          .read(chatProvider(id).notifier)
          .generateReply(regenerateMessageId: partialId);
      final retried = (await repository.get(id))!.messages.last;
      expect(retried.versions, hasLength(2));
      expect(retried.content, '完整重试');
    },
  );

  test(
    'final save failure is visible and retains the draft for retry as a new version',
    () async {
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('问题');
      repository.failSave = true;
      await chat.generateReply();
      final reply = container.read(chatReplyProvider(id));
      expect(reply.error, contains('保存失败'));
      expect((await repository.get(id))!.messages, hasLength(1));
      final draft = container.read(chatProvider(id)).value!.messages.last;
      expect(draft.content, '自动回复');
      expect(draft.activeVersion.state, MessageVersionState.incomplete);
      repository.failSave = false;
      await chat.generateReply(regenerateMessageId: reply.retryMessageId);
      final saved = (await repository.get(id))!;
      expect(saved.messages, hasLength(2));
      expect(saved.messages.last.versions, hasLength(2));
      expect(
        saved.messages.last.activeVersion.state,
        MessageVersionState.complete,
      );
    },
  );

  test(
    'writable builtin is expanded once and stays fixed while a stream is running',
    () async {
      final presets = container.read(presetsProvider.notifier);
      final preset = await presets.resolve(CharacterKind.assistant);
      await presets.save(
        preset.copyWith(
          entries: const [
            TextPromptEntry(id: 'first', name: '一', content: '开头 {{char}}'),
            HistoryPromptEntry(id: 'history', name: '历史'),
            TextPromptEntry(
              id: 'last',
              name: '末',
              role: PromptRole.user,
              content: '结尾 {{prompt}}',
            ),
          ],
        ),
      );
      final source = StreamController<Uint8List>();
      addTearDown(source.close);
      adapter = FakeAdapter((_) => liveBody(source));
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('问题 {{char}}');
      final generation = chat.generateReply();
      await until(() => adapter.requests.isNotEmpty);
      await presets.save(
        preset.copyWith(
          entries: const [
            TextPromptEntry(id: 'changed', name: '改', content: '修改后的预设'),
          ],
        ),
      );
      source.add(
        wire(sse(deepChunk(text: '回复', finish: 'stop')) + 'data: [DONE]\n\n'),
      );
      await generation;
      final request = adapter.requests.single.data as Map;
      expect((request['messages'] as List).map((m) => m['content']), [
        '开头 助手',
        '问题 {{char}}',
        '结尾 角色提示词',
      ]);
      expect(container.read(chatReplyProvider(id)).error, isNull);
      expect(
        (await presets.resolve(CharacterKind.assistant)).entries.single.id,
        'changed',
      );
    },
  );

  test(
    'corrupt builtin reports a resettable error without making a request',
    () async {
      await (await container.read(jsonFileStoreProvider.future)).write(
        'presets',
        'builtin_assistant',
        {'id': 'builtin_assistant', 'name': '坏'},
        schemaVersion: 99,
      );
      await container.read(presetsProvider.notifier).reload();
      final chat = container.read(chatProvider(id).notifier);
      await chat.send('保留问题');
      await chat.generateReply();
      expect(container.read(chatReplyProvider(id)).error, contains('请在设置中重置'));
      expect(adapter.requests, isEmpty);
      expect((await repository.get(id))!.messages.single.content, '保留问题');
    },
  );

  test(
    'missing configuration preserves the sent user message and reports a separate reply error',
    () async {
      await container
          .read(providersProvider.notifier)
          .clearKey('builtin_deepseek');
      final chat = container.read(chatProvider(id).notifier);
      await chat.sendAndReply('仍应保存');
      await until(() => !container.read(chatReplyProvider(id)).running);
      expect((await repository.get(id))!.messages.single.content, '仍应保存');
      expect(container.read(chatReplyProvider(id)).error, contains('API Key'));
      expect(adapter.requests, isEmpty);
    },
  );
}
