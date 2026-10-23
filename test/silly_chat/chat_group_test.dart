import 'dart:io';

import 'package:flutter_example/silly-chat/models/chat_group.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_context.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_group_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/chat_group_repository.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('context consumes a matching group snapshot including its prompt', () {
    final group = ChatGroup(
      id: 'g',
      name: '群',
      memberCharacterIds: ['a'],
      prompt: '群聊共同设定',
    );
    final conversation = GroupConversation(
      id: 'c',
      name: '会话',
      groupId: 'g',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    final characters = {'a': AssistantCharacter(id: 'a', name: '助手')};
    final context = buildChatContext(
      conversation: conversation,
      group: group,
      characters: characters,
      replyCharacterId: 'a',
    );
    expect(context.first.text, contains(group.prompt));
    expect(
      () => buildChatContext(
        conversation: conversation,
        group: group.copyWith(memberCharacterIds: []),
        characters: characters,
        replyCharacterId: 'a',
      ),
      throwsStateError,
    );
    expect(
      () => buildChatContext(
        conversation: conversation,
        characters: characters,
        replyCharacterId: 'a',
      ),
      throwsStateError,
    );
  });
  test('group definition freezes members and preserves identity on edit', () {
    final members = ['a', 'b'];
    final group = ChatGroup(
      id: 'group',
      name: '群聊',
      memberCharacterIds: members,
      prompt: '共同设定',
    );
    members.clear();
    expect(group.memberCharacterIds, ['a', 'b']);
    expect(() => group.memberCharacterIds.clear(), throwsUnsupportedError);
    expect(ChatGroup.fromJson(group.toJson()).toJson(), group.toJson());
    final edited = group.copyWith(
      name: '新群名',
      prompt: '',
      memberCharacterIds: [],
    );
    expect(edited.id, group.id);
    expect(edited.prompt, isEmpty);
    expect(edited.memberCharacterIds, isEmpty);
    expect(() => ChatGroup(id: 'g', name: ' '), throwsFormatException);
    expect(
      () => ChatGroup(id: 'g', name: '群', memberCharacterIds: ['a', 'a']),
      throwsFormatException,
    );
  });

  test(
    'groups own definitions while multiple sessions retain only group references',
    () async {
      final directory = await Directory.systemTemp.createTemp('silly-group-');
      final container = ProviderContainer(
        overrides: [
          dataDirectoryProvider.overrideWith((ref) async => directory),
          cacheDirectoryProvider.overrideWith(
            (ref) async => Directory('${directory.path}/cache'),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await directory.delete(recursive: true);
      });
      final store = await container.read(jsonFileStoreProvider.future);
      final characters = CharacterRepository(store);
      await characters.save(AssistantCharacter(id: 'a', name: '助手'));
      await characters.save(RoleplayCharacter(id: 'b', name: '角色'));
      final groups = container.read(chatGroupsProvider.notifier);
      final group = await groups.create(
        '群聊',
        memberCharacterIds: ['a', 'b'],
        prompt: '群聊提示词',
      );
      final conversations = container.read(conversationsProvider.notifier);
      final first = await conversations.createGroup('第一场', groupId: group.id);
      await conversations.createGroup('第二场', groupId: group.id);
      final other = await groups.create('另一个群');
      await conversations.createGroup('其他', groupId: other.id);
      final subscription = container.listen(
        groupConversationsProvider(group.id),
        (_, __) {},
      );
      addTearDown(subscription.close);
      expect(
        container.read(groupConversationsProvider(group.id)).requireValue.items,
        hasLength(2),
      );
      final raw =
          (await store.read(
            'conversations',
            first.id,
            supportedVersions: {9},
          ))!;
      expect(raw['groupId'], group.id);
      expect(raw.containsKey('memberCharacterIds'), isFalse);
      expect(raw.containsKey('prompt'), isFalse);
      expect((await store.read('groups', group.id))!['schemaVersion'], 1);
      await characters.delete('b');
      await groups.save(group.copyWith(name: '改名'));
      await expectLater(
        groups.changeEntity(
          group.id,
          (value) => value.copyWith(memberCharacterIds: ['missing']),
        ),
        throwsStateError,
      );
      expect(
        (await container.read(
          chatGroupsProvider.future,
        )).items.firstWhere((g) => g.id == group.id).name,
        '改名',
      );
      await groups.delete(group.id);
      final repository = await container.read(
        conversationRepositoryProvider.future,
      );
      expect(await repository.get(first.id), isNotNull);
      await expectLater(
        conversations.createGroup('无效', groupId: group.id),
        throwsStateError,
      );
      final groupRepo = ChatGroupRepository(store);
      await store.write('groups', 'future', {
        'id': 'future',
        'name': '未来',
      }, schemaVersion: 99);
      final collection = await groupRepo.list();
      expect(collection.items.single.id, other.id);
      expect(collection.issues.single.id, 'future');
      expect(
        await File('${directory.path}/groups/future.json').exists(),
        isTrue,
      );
    },
  );

  test(
    'legacy embedded-member group is reported without inventing a definition',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'silly-group-version-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = JsonFileStore(directory);
      await store.write('conversations', 'old', {
        'id': 'old',
        'name': '旧群聊',
        'mode': 'group',
        'memberCharacterIds': ['a'],
      }, schemaVersion: 8);
      final file = File('${directory.path}/conversations/old.json');
      final original = await file.readAsString();
      final repository = ConversationRepository(
        store,
        cacheStore: JsonFileStore(Directory('${directory.path}/cache')),
      );
      await expectLater(repository.get('old'), throwsFormatException);
      expect(await file.readAsString(), original);
      expect((await ChatGroupRepository(store).list()).items, isEmpty);
    },
  );
}
