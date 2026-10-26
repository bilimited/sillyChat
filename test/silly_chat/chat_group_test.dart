import 'dart:io';

import 'package:flutter_example/silly-chat/models/chat_group.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/api/chat_message.dart' as api;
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
  test(
    'group members prefer briefs and fall back to full character prompts',
    () {
      final characters = <String, Character>{
        'a': RoleplayCharacter(
          id: 'a',
          name: '旅人',
          brief: '  喜欢旅行  ',
          prompt: '不应出现在成员介绍中的完整人设',
        ),
        'b': RoleplayCharacter(id: 'b', name: '向导', prompt: '熟悉山路\n随身带着地图'),
        'c': RoleplayCharacter(
          id: 'c',
          name: '医生',
          brief: ' \n\t ',
          prompt: '  擅长急救  ',
        ),
        'd': AssistantCharacter(id: 'd', name: '助手', prompt: '负责规划行程'),
        'e': RoleplayCharacter(id: 'e', name: '路人'),
      };
      final group = ChatGroup(
        id: 'g',
        name: '旅行团',
        memberCharacterIds: ['a', 'b', 'c', 'd', 'e', 'missing'],
      );
      final time = DateTime.utc(2026);
      final conversation = GroupConversation(
        id: 'chat',
        name: '会话',
        groupId: group.id,
        createdAt: time,
        updatedAt: time,
      );
      final context = buildChatContext(
        conversation: conversation,
        group: group,
        characters: characters,
        replyCharacterId: 'a',
      );
      expect(
        context.first.text,
        endsWith(
          '群成员：\n'
          '旅人：喜欢旅行\n'
          '向导：熟悉山路\n随身带着地图\n'
          '医生：擅长急救\n'
          '助手：负责规划行程\n'
          '路人\n'
          '角色已删除',
        ),
      );
    },
  );

  test(
    'default group input uses names, leaves own replies untouched and omits identity ids',
    () {
      const a = '63159423-52ef-40c1-9a61-e7934c1486da';
      const b = '7130ec30-797b-44ed-9953-2a67ae326f14';
      const userId = 'bc222717-f078-4755-8448-82cbbe622377';
      const missing = '37f30b53-5f91-414f-88fb-dced718de391';
      const missingUser = 'b9656cb1-5470-407e-903e-ce44df6c4c09';
      final time = DateTime.utc(2026);
      final user = RoleplayCharacter(
        id: userId,
        name: '旅人',
        usage: CharacterUsage.user,
      );
      final characters = <String, Character>{
        a: RoleplayCharacter(
          id: a,
          name: '甲',
          relations: const [
            CharacterRelation(targetCharacterId: b, description: '朋友'),
          ],
        ),
        b: AssistantCharacter(id: b, name: '乙'),
        userId: user,
      };
      final group = ChatGroup(
        id: 'group',
        name: '旅行团',
        memberCharacterIds: [a, b, missing],
      );
      final conversation = GroupConversation(
        id: 'conversation',
        name: '会话',
        groupId: group.id,
        createdAt: time,
        updatedAt: time,
        messages: [
          Message(
            id: 'user',
            sender: UserSender(userId),
            content: '出发',
            createdAt: time,
          ),
          Message(
            id: 'other',
            sender: CharacterSender(b),
            content: '好的',
            createdAt: time,
          ),
          Message(
            id: 'own',
            sender: CharacterSender(a),
            content: '[章节]原始正文',
            createdAt: time,
          ),
          Message(
            id: 'missing',
            sender: CharacterSender(missing),
            content: '以前的发言',
            createdAt: time,
          ),
          Message(
            id: 'missing-user',
            sender: UserSender(missingUser),
            content: '旧人设发言',
            createdAt: time,
          ),
        ],
      );
      final snapshot = conversation.toJson();
      final context = buildChatContext(
        conversation: conversation,
        group: group,
        characters: characters,
        userCharacter: user,
        replyCharacterId: a,
      );
      final text = context.map((m) => m.text).join('\n');
      for (final id in [a, b, userId, missing, missingUser]) {
        expect(text, isNot(contains(id)));
      }
      expect(
        context.singleWhere((m) => m.role == api.ChatRole.assistant).text,
        '[章节]原始正文',
      );
      expect(
        context.where((m) => m.role == api.ChatRole.user).map((m) => m.text),
        ['[旅人]\n出发', '[乙]\n好的', '[角色已删除]\n以前的发言', '[用户角色已删除]\n旧人设发言'],
      );
      expect(text, contains('乙：朋友'));
      expect(context.last.text, contains('只输出本次发言正文'));
      expect(context.last.text, contains('不重复姓名或发言标记'));
      expect(conversation.toJson(), snapshot);
    },
  );

  test(
    'group aliases are consistent across templates, users, speaker changes and regeneration',
    () {
      final time = DateTime.utc(2026);
      final user = RoleplayCharacter(
        id: 'u',
        name: '小明',
        usage: CharacterUsage.user,
      );
      final characters = <String, Character>{
        'a': RoleplayCharacter(
          id: 'a',
          name: '小明',
          brief: '旅行者',
          relations: const [
            CharacterRelation(targetCharacterId: 'b', description: '朋友'),
          ],
        ),
        'b': AssistantCharacter(id: 'b', name: '小明', prompt: '规划行程'),
        'c': AssistantCharacter(id: 'c', name: '小明·1'),
      };
      final group = ChatGroup(
        id: 'g',
        name: '群',
        memberCharacterIds: ['a', 'b', 'c'],
      );
      final conversation = GroupConversation(
        id: 'chat',
        name: '会话',
        groupId: group.id,
        createdAt: time,
        updatedAt: time,
        messages: [
          Message(
            id: 'u-msg',
            sender: UserSender(user.id),
            content: '用户发言',
            createdAt: time,
          ),
          Message(
            id: 'a-msg',
            sender: const CharacterSender('a'),
            content: '甲的正文',
            createdAt: time,
          ),
          Message(
            id: 'b-msg',
            sender: const CharacterSender('b'),
            content: '乙的正文',
            createdAt: time,
          ),
        ],
      );
      List<api.ChatMessage> context(String target, {String? retry}) =>
          buildChatContext(
            conversation: conversation,
            group: group,
            characters: characters,
            userCharacter: user,
            replyCharacterId: target,
            regenerateMessageId: retry,
          );
      final forA = context('a');
      expect(forA.first.text, contains('群成员：\n小明·2：旅行者\n小明·3：规划行程\n小明·1'));
      expect(forA.map((m) => m.text), contains('小明·3：朋友'));
      expect(forA.map((m) => m.text), contains(startsWith('用户名称：小明·4\n')));
      expect(
        forA.singleWhere((m) => m.role == api.ChatRole.assistant).text,
        '甲的正文',
      );
      expect(forA.map((m) => m.text), contains('[小明·3]\n乙的正文'));
      expect(forA.map((m) => m.text), contains('[小明·4]\n用户发言'));
      expect(forA.last.text, contains('只以 小明·2'));
      final forB = context('b');
      expect(
        forB.singleWhere((m) => m.role == api.ChatRole.assistant).text,
        '乙的正文',
      );
      expect(forB.map((m) => m.text), contains('[小明·2]\n甲的正文'));
      expect(forB.last.text, contains('只以 小明·3'));
      final retry = context('b', retry: 'b-msg');
      expect(retry.first.text, forB.first.text);
      expect(retry.last.text, forB.last.text);
      expect(retry.map((m) => m.text), contains('[小明·2]\n甲的正文'));
      expect(retry.map((m) => m.text), isNot(contains('乙的正文')));
    },
  );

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
            supportedVersions: {11},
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
