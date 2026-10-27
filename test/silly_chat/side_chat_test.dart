import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_example/silly-chat/api/api.dart' as api;
import 'package:flutter_example/silly-chat/models/app_settings.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message_history_graph.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_connection.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_context.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_images.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_reply_state.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/provider_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/settings_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/side_chat_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/attachment_repository.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/storage/credential_store.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api/api_test_support.dart';
import 'attachment_test_support.dart';
import 'settings_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ProviderContainer container;
  late FakeAdapter adapter;
  late api.ConnectionManager connections;
  late FutureOr<ResponseBody> Function(RequestOptions) respond;
  late ConversationRepository repository;
  final sourceCharacter = RoleplayCharacter(
    id: 'role',
    name: '月白',
    prompt: '扮演旅人，使用古风语言',
  );

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 400; i++) {
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('operation did not finish');
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-side-chat-');
    final store = JsonFileStore(directory);
    await CharacterRepository(store).save(sourceCharacter);
    repository = ConversationRepository(
      store,
      cacheStore: JsonFileStore(Directory('${directory.path}/cache')),
    );
    respond =
        (_) => sseBody(
          sse(deepChunk(text: '独立回答', finish: 'stop')) + 'data: [DONE]\n\n',
        );
    adapter = FakeAdapter((request) => respond(request));
    connections = api.ConnectionManager(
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
    await container.read(charactersProvider.future);
    await container
        .read(providersProvider.notifier)
        .setKey('builtin_deepseek', 'test-key');
    await container
        .read(settingsProvider.notifier)
        .setModel(
          ModelPurpose.chat,
          ModelRef(providerId: 'builtin_deepseek', modelId: 'deepseek-flash'),
        );
  });

  tearDown(() async {
    final sides = container.read(sideChatsProvider).keys.toList();
    for (final source in sides) {
      await container.read(sideChatsProvider.notifier).close(source);
    }
    await connections.close();
    container.dispose();
    await directory.delete(recursive: true);
  });

  Future<String> sourceChat({bool roleplay = true}) async {
    final source = await container
        .read(conversationsProvider.notifier)
        .createDirect('来源', characterId: roleplay ? sourceCharacter.id : null);
    final chat = container.read(chatProvider(source.id).notifier);
    await chat.send('我们在山中旅行');
    await chat.addCharacterMessage(source.characterId, '前方有一座村庄');
    return source.id;
  }

  test(
    'built-in assistant is stable, empty, protected and the direct-chat fallback',
    () async {
      final characters = CharacterRepository(JsonFileStore(directory));
      expect(await characters.get(builtInAssistant.id), same(builtInAssistant));
      expect(builtInAssistant.prompt, isEmpty);
      expect(() => characters.delete(builtInAssistant.id), throwsStateError);
      await expectLater(
        container.read(charactersProvider.notifier).delete(builtInAssistant.id),
        throwsStateError,
      );
      await expectLater(
        container
            .read(charactersProvider.notifier)
            .save(builtInAssistant.copyWith(prompt: 'changed')),
        throwsStateError,
      );
      final source = await container
          .read(conversationsProvider.notifier)
          .createDirect('默认');
      expect(source.characterId, builtInAssistant.id);
      expect(
        await File(
          '${directory.path}/characters/${builtInAssistant.id}.json',
        ).exists(),
        isFalse,
      );
      await container.read(chatProvider(source.id).notifier).sendAndReply('你好');
      await until(() => !container.read(chatReplyProvider(source.id)).running);
      expect((await repository.get(source.id))!.messages.last.content, '独立回答');
    },
  );

  test(
    'hidden messages round-trip, reach context and stay out of summaries and history graphs',
    () async {
      final source = await container
          .read(conversationsProvider.notifier)
          .createDirect('上下文');
      final chat = container.read(chatProvider(source.id).notifier);
      final subscription = container.listen(
        chatProvider(source.id),
        (_, __) {},
      );
      addTearDown(subscription.close);
      final hidden = await chat.addHiddenMessage('额外背景资料');
      final sent = await chat.send('可见问题');
      final saved = (await repository.get(source.id))!;
      expect(saved.messages.first.hidden, isTrue);
      expect(saved.visibleMessages.single.id, sent.message.id);
      final summary = ConversationSummary.fromConversation(saved);
      expect(summary.messageCount, 1);
      expect(summary.firstUserMessage, '可见问题');
      final graph = MessageHistoryGraph(saved.history);
      expect(graph.rows.map((row) => row.message?.id), [null, sent.message.id]);
      expect(
        buildChatContext(
          conversation: saved,
          characters: {builtInAssistant.id: builtInAssistant},
        ).map((message) => message.text),
        contains('额外背景资料'),
      );
      await expectLater(chat.moveTo(hidden.id), throwsStateError);
      await chat.moveTo(null);
      expect(
        (await container.read(chatProvider(source.id).future))!.messages,
        isEmpty,
      );
    },
  );

  test(
    'side chat freezes attributed reference context and never saves its conversation',
    () async {
      final source = await sourceChat();
      final sessions = container.read(sideChatsProvider.notifier);
      final side = await sessions.open(source);
      expect(await sessions.open(source), side);
      final chat = container.read(chatProvider(side).notifier);
      final initial = (await container.read(chatProvider(side).future))!;
      expect(initial.targetCharacterId, builtInAssistant.id);
      expect(initial.visibleMessages, isEmpty);
      final reference = initial.messages.single;
      expect(reference.hidden, isTrue);
      expect(reference.content, contains('月白｜character:role'));
      expect(reference.content, contains(sourceCharacter.prompt));
      expect(reference.content, contains('前方有一座村庄'));
      await container.read(chatProvider(source).notifier).send('打开后新增的消息');
      expect(
        (await container.read(
          chatProvider(side).future,
        ))!.messages.single.content,
        isNot(contains('打开后新增的消息')),
      );
      await chat.sendAndReply('解释一下路线');
      await until(() => !container.read(chatReplyProvider(side)).running);
      final result = (await container.read(chatProvider(side).future))!;
      expect(result.visibleMessages.map((m) => m.content), ['解释一下路线', '独立回答']);
      expect(await repository.get(side), isNull);
      expect((await repository.listSummaries()).items.map((s) => s.id), [
        source,
      ]);
      final requestMessages =
          (adapter.requests.single.data as Map)['messages'] as List;
      final inherited =
          requestMessages.firstWhere(
                (m) => (m['content'] ?? '').toString().contains(
                  '<reference_context>',
                ),
              )
              as Map;
      expect(inherited['role'], 'user');
      await expectLater(chat.moveTo(null), throwsStateError);
      await expectLater(
        chat.editMessage(result.visibleMessages.first.id, '修改'),
        throwsStateError,
      );
      expect(() => chat.generateReply(), throwsStateError);
      await expectLater(sessions.open(side), throwsStateError);
      await expectLater(sessions.open('missing'), throwsStateError);
      expect(container.read(sideChatsProvider), {source: side});
      await sessions.close(source);
      await container.pump();
      expect(container.read(sideChatsProvider), isEmpty);
      expect(container.exists(chatProvider(side)), isFalse);
      final reopened = await sessions.open(source);
      expect(reopened, isNot(side));
      expect(
        (await container.read(chatProvider(reopened).future))!.visibleMessages,
        isEmpty,
      );
    },
  );

  test(
    'side assistant can change before the first visible message without changing reference history',
    () async {
      final source = await sourceChat();
      final assistant = AssistantCharacter(
        id: 'writer',
        name: '写作助手',
        prompt: '分析故事结构',
      );
      await container.read(charactersProvider.notifier).save(assistant);
      final side = await container
          .read(sideChatsProvider.notifier)
          .open(source);
      final chat = container.read(chatProvider(side).notifier);
      final reference =
          (await container.read(chatProvider(side).future))!.history;
      await expectLater(
        chat.selectSideChatAssistant(sourceCharacter.id),
        throwsStateError,
      );
      await expectLater(
        chat.selectSideChatAssistant('missing'),
        throwsStateError,
      );
      await chat.selectSideChatAssistant(assistant.id);
      var current = (await container.read(chatProvider(side).future))!;
      expect(current.targetCharacterId, assistant.id);
      expect(current.history, same(reference));
      await chat.selectSideChatAssistant(builtInAssistant.id);
      await chat.selectSideChatAssistant(assistant.id);
      await chat.sendAndReply('解释一下路线');
      await until(() => !container.read(chatReplyProvider(side)).running);
      final messages =
          (adapter.requests.single.data as Map)['messages'] as List;
      expect(
        messages.map((m) => m['content']).join(),
        contains(assistant.prompt),
      );
      current = (await container.read(chatProvider(side).future))!;
      expect(current.visibleMessages.last.sender.toJson(), {
        'type': 'character',
        'characterId': assistant.id,
      });
      await expectLater(
        chat.selectSideChatAssistant(builtInAssistant.id),
        throwsStateError,
      );
      expect(await repository.get(side), isNull);
    },
  );

  test(
    'closing a parallel side reply cancels it without stopping the main reply',
    () async {
      final source = await sourceChat(roleplay: false);
      final side = await container
          .read(sideChatsProvider.notifier)
          .open(source);
      final streams = <StreamController<Uint8List>>[];
      respond = (_) {
        final stream = StreamController<Uint8List>();
        streams.add(stream);
        return liveBody(stream);
      };
      final sourceSubscription = container.listen(
        chatProvider(source),
        (_, __) {},
      );
      addTearDown(sourceSubscription.close);
      await container.read(chatProvider(side).notifier).sendAndReply('侧边问题');
      await until(() => streams.length == 1);
      await container.read(chatProvider(source).notifier).sendAndReply('主聊天问题');
      await until(() => streams.length == 2);
      expect(container.read(chatReplyProvider(source)).running, isTrue);
      expect(container.read(chatReplyProvider(side)).running, isTrue);
      await container.read(sideChatsProvider.notifier).close(source);
      expect(container.read(chatReplyProvider(source)).running, isTrue);
      streams.last.add(
        wire(
          sse(deepChunk(text: '主聊天完成', finish: 'stop')) + 'data: [DONE]\n\n',
        ),
      );
      await until(() => !container.read(chatReplyProvider(source)).running);
      expect((await repository.get(source))!.messages.last.content, '主聊天完成');
      expect(await repository.get(side), isNull);
      for (final stream in streams) {
        unawaited(stream.close());
      }
    },
  );

  test(
    'inherited and uploaded side images remain in memory and are released on close',
    () async {
      final source = await sourceChat();
      final image = await testImage();
      final chat = container.read(chatProvider(source).notifier);
      await chat.send('原图', images: [image]);
      final side = await container
          .read(sideChatsProvider.notifier)
          .open(source);
      final snapshot = (await container.read(chatProvider(side).future))!;
      final inherited = snapshot.messages.single.attachmentIds.single;
      expect(inherited, isNot(image.reference));
      final images = container.read(chatImagesProvider);
      expect((await images.read(inherited)).bytes, image.bytes);
      final upload = await testImage();
      await container
          .read(chatProvider(side).notifier)
          .send('临时图', images: [upload]);
      expect((await images.read(upload.reference)).bytes, upload.bytes);
      final attachments = await container.read(
        attachmentRepositoryProvider.future,
      );
      await expectLater(
        attachments.read(upload.attachment.purpose, upload.reference),
        throwsA(anything),
      );
      await container.read(sideChatsProvider.notifier).close(source);
      await expectLater(images.read(inherited), throwsA(anything));
      await expectLater(images.read(upload.reference), throwsA(anything));
      expect((await images.read(image.reference)).bytes, image.bytes);
    },
  );

  test(
    'deleting the source closes its side chat and rejects roleplay targets',
    () async {
      final source = await sourceChat();
      final sessions = container.read(sideChatsProvider.notifier);
      await expectLater(
        sessions.open(source, assistantId: sourceCharacter.id),
        throwsStateError,
      );
      expect(container.read(sideChatsProvider), isEmpty);
      final side = await sessions.open(source);
      await container.read(conversationsProvider.notifier).delete(source);
      expect(container.read(sideChatsProvider), isEmpty);
      expect(await repository.get(source), isNull);
      expect(await repository.get(side), isNull);
    },
  );
}
