import 'package:flutter_example/silly-chat/models/chat_group.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_group_notifier.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_example/silly-chat/api/chat_message.dart' as api;
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/message_history.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_context.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/widgets/message_presentation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

final _time = DateTime.utc(2026, 10, 21);
final _characters = <String, Character>{
  'a': AssistantCharacter(id: 'a', name: '同名', prompt: '助手设定'),
  'b': RoleplayCharacter(id: 'b', name: '同名', prompt: '角色设定'),
};

Message _message(String id, MessageSender sender, {String? content}) =>
    Message(id: id, sender: sender, createdAt: _time, content: content ?? id);

GroupConversation _group({List<Message> messages = const []}) =>
    GroupConversation(
      id: 'group',
      name: '群聊',
      createdAt: _time,
      updatedAt: _time,
      groupId: 'group-definition',
      messages: messages,
    );

class _DelayedRepository extends ConversationRepository {
  _DelayedRepository(super.store, {required super.cacheStore});
  Completer<void>? writing;
  Completer<void>? release;

  @override
  Future<void> save(Conversation entity) async {
    writing?.complete();
    if (release != null) await release!.future;
    return super.save(entity);
  }
}

void main() {
  test(
    'messages and both conversation types round-trip and freeze collections',
    () {
      final attachments = ['image'];
      final message = Message(
        id: 'm',
        sender: const CharacterSender('a'),
        content: '新文',
        createdAt: _time,
        attachmentIds: attachments,
      );
      attachments.clear();
      expect(message.content, '新文');
      expect(() => message.attachmentIds.clear(), throwsUnsupportedError);
      final messages = [message, _message('u', const UserSender())];
      for (final conversation in <Conversation>[
        DirectConversation(
          id: 'direct',
          name: '普通',
          characterId: 'a',
          createdAt: _time,
          updatedAt: _time,
          messages: messages,
        ),
        _group(messages: messages),
      ]) {
        final restored = Conversation.fromJson(
          jsonDecode(jsonEncode(conversation.toJson())),
        );
        expect(restored.runtimeType, conversation.runtimeType);
        expect(restored.toJson(), conversation.toJson());
        expect(() => restored.messages.clear(), throwsUnsupportedError);
        expect(() => restored.characterIds.clear(), throwsUnsupportedError);
        expect(restored.toJson().containsKey('style'), isFalse);
        expect(message.toJson()['parts'], [
          {'type': 'text', 'text': '新文'},
          {'type': 'image', 'attachmentId': 'image'},
        ]);
        expect(message.toJson().containsKey('content'), isFalse);
        expect(message.toJson().containsKey('role'), isFalse);
      }
      final group = _group(messages: messages);
      messages.clear();
      expect(group.messages, hasLength(2));
      final longMessage = _message(
        'long',
        const UserSender(),
        content: '😀' * 200,
      );
      final summary = ConversationSummary.fromConversation(
        _group(messages: [longMessage]),
      );
      expect(summary.lastMessage, '😀' * 160);
      expect(longMessage.content, '😀' * 200);
      expect(group.copyWith().mode, ConversationMode.group);
    },
  );

  test('invalid trees, duplicate IDs and unknown identities are rejected', () {
    final message = _message('m', const UserSender());
    expect(
      () => MessageHistory(nodes: [message], cursorNodeId: 'missing'),
      throwsFormatException,
    );
    expect(
      () => MessageHistory(nodes: [message.copyWith(parentId: 'missing')]),
      throwsFormatException,
    );
    expect(
      () => MessageHistory(nodes: [message.copyWith(parentId: message.id)]),
      throwsFormatException,
    );
    expect(() => _group(messages: [message, message]), throwsFormatException);
    expect(
      () => ChatGroup(id: 'g', name: '群', memberCharacterIds: ['a', 'a']),
      throwsFormatException,
    );
    expect(
      () => MessageSender.fromJson({'type': 'unknown'}),
      throwsFormatException,
    );
    expect(
      () => Conversation.fromJson({..._group().toJson(), 'mode': 'unknown'}),
      throwsFormatException,
    );
  });

  test(
    'layout follows character kind and local identity, including missing refs',
    () {
      MessagePresentation display(
        MessageSender sender, [
        Character? character,
      ]) => MessagePresentation.resolve(sender: sender, character: character);
      expect(
        display(const CharacterSender('a'), _characters['a']).bodyStyle,
        MessageBodyStyle.plain,
      );
      expect(
        display(const CharacterSender('b'), _characters['b']).bodyStyle,
        MessageBodyStyle.bubble,
      );
      expect(display(const CharacterSender('a')).name, '角色已删除');
      final missing = display(const CharacterSender('a'), _characters['b']);
      expect(missing.name, '角色已删除');
      expect(missing.character, isNull);
      expect(missing.bodyStyle, MessageBodyStyle.bubble);
      expect(display(const UserSender()).side, MessageSide.outgoing);
      expect(
        display(const UserSender('other-user')).side,
        MessageSide.outgoing,
      );
      expect(display(const CharacterSender('b')).side, MessageSide.incoming);
      final roleAsUser = MessagePresentation.resolve(
        sender: const CharacterSender('b'),
        character: _characters['b'],
        localSender: const CharacterSender('b'),
        bodyStyle: MessageBodyStyle.plain,
      );
      expect(roleAsUser.side, MessageSide.outgoing);
      expect(roleAsUser.bodyStyle, MessageBodyStyle.plain);
      expect(
        sameMessageSender(const CharacterSender('b'), const UserSender('b')),
        isFalse,
      );
    },
  );

  test(
    'context uses selected versions, target perspective and only retry prefix',
    () {
      final a = _message('a-msg', const CharacterSender('a'), content: '选中回答');
      final group = _group(
        messages: [
          _message('用户问题', const UserSender()),
          a,
          _message('b-msg', const CharacterSender('b')),
          _message('后续', const UserSender()),
        ],
      );
      final forA = buildChatContext(
        group: ChatGroup(
          id: 'group-definition',
          name: '群',
          memberCharacterIds: ['a', 'b', 'gone'],
        ),
        conversation: group,
        characters: _characters,
        replyCharacterId: 'a',
      );
      expect(forA.map((m) => m.role), [
        api.ChatRole.system,
        api.ChatRole.system,
        api.ChatRole.system,
        api.ChatRole.user,
        api.ChatRole.assistant,
        api.ChatRole.user,
        api.ChatRole.user,
        api.ChatRole.system,
      ]);
      expect(forA[4].text, '选中回答');
      expect(forA[5].text, startsWith('[同名·2]\n'));
      final forB = buildChatContext(
        group: ChatGroup(
          id: 'group-definition',
          name: '群',
          memberCharacterIds: ['a', 'b', 'gone'],
        ),
        conversation: group,
        characters: _characters,
        replyCharacterId: 'b',
      );
      expect(forB[4].role, api.ChatRole.user);
      expect(forB[4].text, '[同名·1]\n选中回答');
      expect(forB[5].role, api.ChatRole.assistant);
      expect(forB[5].text, 'b-msg');
      final retry = buildChatContext(
        group: ChatGroup(
          id: 'group-definition',
          name: '群',
          memberCharacterIds: ['a', 'b', 'gone'],
        ),
        conversation: group,
        characters: _characters,
        regenerateMessageId: 'b-msg',
      );
      expect(retry, hasLength(6));
      expect(retry[4].text, contains('选中回答'));
      expect(retry[1].text, contains('角色设定'));
      expect(
        buildChatContext(
          group: ChatGroup(
            id: 'group-definition',
            name: '群',
            memberCharacterIds: ['a', 'b', 'gone'],
          ),
          conversation: group,
          characters: _characters,
        ).map((m) => m.toJson()),
        forB.map((m) => m.toJson()),
      );
      expect(
        () => buildChatContext(
          group: ChatGroup(
            id: 'group-definition',
            name: '群',
            memberCharacterIds: ['a', 'b', 'gone'],
          ),
          conversation: group,
          characters: {},
          replyCharacterId: 'a',
        ),
        throwsStateError,
      );
      expect(
        () => buildChatContext(
          group: ChatGroup(
            id: 'group-definition',
            name: '群',
            memberCharacterIds: ['a', 'b', 'gone'],
          ),
          conversation: group,
          characters: _characters,
          replyCharacterId: 'outside',
        ),
        throwsStateError,
      );
      expect(
        () => buildChatContext(
          group: ChatGroup(
            id: 'group-definition',
            name: '群',
            memberCharacterIds: ['a', 'b', 'gone'],
          ),
          conversation: group,
          characters: _characters,
          regenerateMessageId: '用户问题',
        ),
        throwsStateError,
      );
      expect(
        () => buildChatContext(
          group: ChatGroup(
            id: 'group-definition',
            name: '群',
            memberCharacterIds: ['a', 'b', 'gone'],
          ),
          conversation: group,
          characters: _characters,
          regenerateMessageId: 'b-msg',
          replyCharacterId: 'a',
        ),
        throwsArgumentError,
      );
      final direct = DirectConversation(
        id: 'd',
        name: '普通',
        characterId: 'a',
        createdAt: _time,
        updatedAt: _time,
        messages: [a, _message('用户问题', const UserSender())],
      );
      final context = buildChatContext(
        group: ChatGroup(
          id: 'group-definition',
          name: '群',
          memberCharacterIds: ['a', 'b', 'gone'],
        ),
        conversation: direct,
        characters: _characters,
      );
      final reply = context.singleWhere(
        (m) => m.role == api.ChatRole.assistant,
      );
      expect(reply.text, '选中回答');
      expect(context.last.text, '用户问题');
    },
  );

  group('conversation persistence and per-id state', () {
    late Directory directory;
    late JsonFileStore store;
    late ProviderContainer container;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('silly-chat-messages-');
      store = JsonFileStore(directory);
      for (final character in _characters.values) {
        await CharacterRepository(store).save(character);
      }
      container = ProviderContainer(
        overrides: [
          dataDirectoryProvider.overrideWith((ref) async => directory),
          cacheDirectoryProvider.overrideWith(
            (ref) async => Directory('${directory.path}/cache'),
          ),
        ],
        retry: (_, __) => null,
      );
    });

    tearDown(() async {
      container.dispose();
      await directory.delete(recursive: true);
    });

    test(
      'queued changes preserve branches, summaries and independent sessions',
      () async {
        final catalog = container.read(conversationsProvider.notifier);
        final direct = await catalog.createDirect('普通', characterId: 'a');
        final group = await catalog.createGroup(
          '群聊',
          groupId: await _createGroupDefinition(container),
        );
        final sub = container.listen(chatProvider(direct.id), (_, __) {});
        final groupSub = container.listen(chatProvider(group.id), (_, __) {});
        addTearDown(sub.close);
        addTearDown(groupSub.close);
        final chat = container.read(chatProvider(direct.id).notifier);
        final groupChat = container.read(chatProvider(group.id).notifier);
        final sent = await chat.send('原文');
        expect(sent.replyCharacterId, 'a');
        expect((await groupChat.send('群聊消息')).replyCharacterId, isNull);
        final replies = await Future.wait([
          chat.addCharacterMessage('a', '回答'),
          chat.send('后续').then((result) => result.message),
        ]);
        await expectLater(
          chat.editMessage(sent.message.id, '不能编辑旧消息'),
          throwsStateError,
        );
        await chat.moveTo(replies.first.id);
        var snapshot = (await container.read(chatProvider(direct.id).future))!;
        expect(snapshot.messages.map((m) => m.content), ['原文', '回答']);
        expect(snapshot.history.nodes, hasLength(3));
        final fork = await chat.send('另一条路径');
        snapshot = (await container.read(chatProvider(direct.id).future))!;
        expect(snapshot.messages.last.id, fork.message.id);
        expect(snapshot.history.nodes, hasLength(4));
        await chat.moveTo(replies.last.id);
        snapshot =
            (await ConversationRepository(
              JsonFileStore(directory),
              cacheStore: JsonFileStore(Directory('${directory.path}/cache')),
            ).get(direct.id))!;
        expect(snapshot.messages.first.content, '原文');
        expect(snapshot.messages.last.content, '后续');
        expect(snapshot.messages.first.createdAt, sent.message.createdAt);
        expect(
          (await container.read(
            chatProvider(group.id).future,
          ))!.messages.single.content,
          '群聊消息',
        );
        final summaries = await container.read(conversationsProvider.future);
        expect(
          summaries.items
              .where((item) => item.id == direct.id)
              .single
              .messageCount,
          3,
        );
        expect(
          summaries.items
              .where((item) => item.id == direct.id)
              .single
              .lastMessage,
          '后续',
        );
        await chat.moveTo(null);
        expect(
          (await container.read(chatProvider(direct.id).future))!.messages,
          isEmpty,
        );
        expect(
          (await container.read(chatProvider(direct.id).future))!.history.nodes,
          hasLength(4),
        );
        await catalog.delete(direct.id);
        expect(await container.read(chatProvider(direct.id).future), isNull);
        expect(
          (await container.read(conversationsProvider.future)).items.single.id,
          group.id,
        );
        await expectLater(chat.send('已删除'), throwsStateError);
      },
    );

    test(
      'failed writes leave disk and shared state intact and queue can retry',
      () async {
        final direct = await container
            .read(conversationsProvider.notifier)
            .createDirect('普通', characterId: 'a');
        final sub = container.listen(chatProvider(direct.id), (_, __) {});
        addTearDown(sub.close);
        final chat = container.read(chatProvider(direct.id).notifier);
        final blocked = Directory(
          p.join(directory.path, 'conversations', '${direct.id}.json.tmp'),
        );
        await blocked.create();
        await expectLater(chat.send('失败'), throwsA(isA<FileSystemException>()));
        expect(
          (await container.read(chatProvider(direct.id).future))!.messages,
          isEmpty,
        );
        expect(
          (await ConversationRepository(
            store,
            cacheStore: JsonFileStore(Directory('${directory.path}/cache')),
          ).get(direct.id))!.messages,
          isEmpty,
        );
        await blocked.delete();
        await chat.send('成功');
        await expectLater(chat.moveTo('missing'), throwsFormatException);
        await expectLater(chat.send('  '), throwsArgumentError);
        await chat.rename('重试后');
        expect(
          (await ConversationRepository(
            store,
            cacheStore: JsonFileStore(Directory('${directory.path}/cache')),
          ).get(direct.id))!.name,
          '重试后',
        );
      },
    );

    test(
      'member changes and deleted character refs preserve history without impersonation',
      () async {
        final group = await container
            .read(conversationsProvider.notifier)
            .createGroup(
              '群聊',
              groupId: await _createGroupDefinition(container),
            );
        final sub = container.listen(chatProvider(group.id), (_, __) {});
        addTearDown(sub.close);
        final chat = container.read(chatProvider(group.id).notifier);
        await chat.addCharacterMessage('b', '以前的发言');
        await container
            .read(chatGroupsProvider.notifier)
            .save(
              ChatGroup(
                id: group.groupId,
                name: '群',
                memberCharacterIds: ['a'],
              ),
            );
        await expectLater(
          chat.addCharacterMessage('b', '非成员'),
          throwsStateError,
        );
        await expectLater(
          container
              .read(chatGroupsProvider.notifier)
              .save(
                ChatGroup(
                  id: group.groupId,
                  name: '群',
                  memberCharacterIds: ['missing'],
                ),
              ),
          throwsStateError,
        );
        await CharacterRepository(store).delete('b');
        final snapshot = (await container.read(chatProvider(group.id).future))!;
        expect(snapshot.messages.single.content, '以前的发言');
        final context = buildChatContext(
          conversation: snapshot,
          group: ChatGroup(
            id: group.groupId,
            name: '群',
            memberCharacterIds: ['a'],
          ),
          characters: {'a': _characters['a']!},
          replyCharacterId: 'a',
        );
        expect(context.map((m) => m.text), contains(startsWith('[角色已删除]\n')));
        await CharacterRepository(store).delete('a');
        await expectLater(
          chat.addCharacterMessage('a', '已删除'),
          throwsStateError,
        );
        await chat.send('仍可保存用户消息');
        expect(
          (await ConversationRepository(
            store,
            cacheStore: JsonFileStore(Directory('${directory.path}/cache')),
          ).get(group.id))!.messages,
          hasLength(2),
        );
      },
    );

    test(
      'bad entities and v1 are reported separately and retained verbatim',
      () async {
        final repo = ConversationRepository(
          store,
          cacheStore: JsonFileStore(Directory('${directory.path}/cache')),
        );
        await repo.save(_group());
        await store.write('conversations', 'v1', {'id': 'v1', 'name': '旧骨架'});
        await store.write('conversations', 'future', {
          'id': 'future',
        }, schemaVersion: 99);
        await store.write('conversations', 'mode', {
          ..._group().toJson(),
          'id': 'mode',
          'mode': 'unknown',
        }, schemaVersion: 2);
        await store.write(
          'conversations',
          'mismatch',
          _group().toJson(),
          schemaVersion: 2,
        );
        final broken = File(
          p.join(directory.path, 'conversations', 'broken.json'),
        );
        await broken.writeAsString('{');
        final v1 = File(p.join(directory.path, 'conversations', 'v1.json'));
        final original = await v1.readAsString();
        final summaries = await repo.listSummaries(rebuild: true);
        expect(summaries.items.single.id, 'group');
        expect(
          summaries.issues.map((issue) => issue.id),
          unorderedEquals(['v1', 'future', 'mode', 'mismatch', 'broken']),
        );
        expect(await v1.readAsString(), original);
        expect(await broken.readAsString(), '{');
        await expectLater(
          container.read(chatProvider('broken').future),
          throwsFormatException,
        );
        final sub = container.listen(chatProvider('broken'), (_, __) {});
        addTearDown(sub.close);
        final chat = container.read(chatProvider('broken').notifier);
        await expectLater(chat.create(_group()), throwsFormatException);
        expect(await broken.readAsString(), '{');
        await repo.save(
          GroupConversation(
            id: 'broken',
            name: '修复文件',
            createdAt: _time,
            updatedAt: _time,
            groupId: 'group-definition',
          ),
        );
        await chat.reload();
        expect(
          (await container.read(chatProvider('broken').future))!.name,
          '修复文件',
        );
        // 显式删除损坏文件不会被旧加载结果恢复。
        await chat.delete();
        expect(await broken.exists(), isFalse);
      },
    );

    test(
      'in-flight save survives leaving page then inactive session is released',
      () async {
        final repo = _DelayedRepository(
          store,
          cacheStore: JsonFileStore(Directory('${directory.path}/cache')),
        );
        await repo.save(_group());
        final local = ProviderContainer(
          overrides: [
            conversationRepositoryProvider.overrideWith((ref) async => repo),
            dataDirectoryProvider.overrideWith((ref) async => directory),
            cacheDirectoryProvider.overrideWith(
              (ref) async => Directory('${directory.path}/cache'),
            ),
          ],
          retry: (_, __) => null,
        );
        addTearDown(local.dispose);
        final provider = chatProvider('group');
        final sub = local.listen(provider, (_, __) {});
        await local.read(provider.future);
        repo.writing = Completer<void>();
        repo.release = Completer<void>();
        final saving = local.read(provider.notifier).send('离开页面仍落盘');
        await repo.writing!.future;
        sub.close();
        await local.pump();
        expect(local.exists(provider), isTrue);
        repo.release!.complete();
        await saving;
        await local.pump();
        expect(local.exists(provider), isFalse);
        expect((await repo.get('group'))!.messages.single.content, '离开页面仍落盘');
      },
    );
  });
}

Future<String> _createGroupDefinition(ProviderContainer container) async =>
    (await container
        .read(chatGroupsProvider.notifier)
        .create('群', memberCharacterIds: ['a', 'b'])).id;
