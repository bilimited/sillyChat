import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/data_transfer.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/preset.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_group_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/preset_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/side_chat_notifier.dart';
import 'package:flutter_example/silly-chat/pages/settings/settings_page.dart';
import 'package:flutter_example/silly-chat/pages/home/home_page.dart';
import 'package:flutter_example/silly-chat/pages/chat/chat_page.dart';
import 'package:flutter_example/silly-chat/widgets/conversation_history.dart';
import 'package:flutter_example/silly-chat/repositories/data_transfer_repository.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/repositories/settings_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';

class _FailingStore extends JsonFileStore {
  _FailingStore(super.directory);
  bool failSettings = false;
  String? failConversationDelete;

  @override
  Future<void> write(
    String collection,
    String id,
    Map<String, dynamic> data, {
    int schemaVersion = 1,
  }) {
    if (collection == 'settings' && failSettings) {
      throw const FileSystemException('settings failure');
    }
    return super.write(collection, id, data, schemaVersion: schemaVersion);
  }

  @override
  Future<void> delete(String collection, String id) {
    if (collection == 'conversations' && id == failConversationDelete) {
      throw const FileSystemException('delete failure');
    }
    return super.delete(collection, id);
  }
}

Future<void> _settleIo(
  WidgetTester tester, {
  bool Function()? completed,
}) async {
  for (var i = 0; i < 300; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if ((completed?.call() ?? true) &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        find.byType(LinearProgressIndicator).evaluate().isEmpty) {
      await tester.pumpAndSettle();
      return;
    }
  }
  fail('文件操作未完成');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late _FailingStore store;
  late ProviderContainer container;
  ProviderContainer open() => ProviderContainer(
    overrides: [
      dataDirectoryProvider.overrideWith((ref) async => directory),
      jsonFileStoreProvider.overrideWith((ref) async => store),
      cacheDirectoryProvider.overrideWith(
        (ref) async => Directory('${directory.path}/cache'),
      ),
    ],
    retry: (_, __) => null,
  );

  Future<RoleplayCharacter> addUser(String name) => container
      .read(charactersProvider.notifier)
      .createRoleplay(name, usage: CharacterUsage.user);
  RoleplayCharacter current() =>
      container.read(activeUserCharacterProvider).requireValue;
  Set<String> visible() =>
      container
          .read(visibleConversationsProvider)
          .requireValue
          .items
          .map((c) => c.id)
          .toSet();

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-multi-user-');
    store = _FailingStore(directory);
    container = open();
    await container.read(charactersProvider.future);
  });
  tearDown(() async {
    container.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'identities stay separate from AI roles and selection survives restart',
    () async {
      final first = current();
      final second = await addUser('旅行者');
      final notifier = container.read(charactersProvider.notifier);
      await expectLater(
        notifier.selectUser(builtInAssistant.id),
        throwsStateError,
      );
      await notifier.selectUser(second.id);
      expect(current().id, second.id);
      expect(
        container.read(userCharactersProvider).requireValue.items,
        hasLength(2),
      );
      expect(
        container.read(roleplayCharactersProvider).requireValue.items,
        isEmpty,
      );
      expect(
        container
            .read(assistantCharactersProvider)
            .requireValue
            .items
            .single
            .id,
        builtInAssistant.id,
      );
      container.dispose();
      container = open();
      await container.read(charactersProvider.future);
      expect(current().id, second.id);
      expect(
        container
            .read(userCharactersProvider)
            .requireValue
            .items
            .map((c) => c.id),
        contains(first.id),
      );
    },
  );

  test(
    'direct and group history filter by owner; send and context use the bound identity',
    () async {
      final first = current();
      final chats = container.read(conversationsProvider.notifier);
      final direct = await chats.createDirect('first');
      final group = await container
          .read(chatGroupsProvider.notifier)
          .create('shared group', memberCharacterIds: [builtInAssistant.id]);
      final groupChat = await chats.createGroup(group.name, groupId: group.id);
      final second = await addUser('第二身份');
      await container.read(charactersProvider.notifier).selectUser(second.id);
      expect(visible(), isEmpty);
      final other = await chats.createDirect('second');
      expect(visible(), {other.id});
      expect(
        container.read(groupConversationsProvider(group.id)).requireValue.items,
        isEmpty,
      );

      // 模拟切换前发起的操作：全局身份改变后，旧会话仍使用原绑定。
      final firstState = container.listen(chatProvider(direct.id), (_, __) {});
      addTearDown(firstState.close);
      await container.read(chatProvider(direct.id).notifier).send('原身份的消息');
      final saved = (await container.read(chatProvider(direct.id).future))!;
      expect((saved.messages.single.sender as UserSender).userId, first.id);
      await container
          .read(presetsProvider.notifier)
          .save(
            Preset.builtIn(PresetKind.assistant).copyWith(
              entries: const [
                TextPromptEntry(
                  id: 'identity',
                  name: '身份',
                  content: '{{user}}',
                ),
                HistoryPromptEntry(id: 'history', name: '历史'),
              ],
            ),
          );
      final inspectionSubscription = container.listen(
        chatContextInspectionProvider(saved),
        (_, __) {},
      );
      addTearDown(inspectionSubscription.close);
      final inspection = await container.read(
        chatContextInspectionProvider(saved).future,
      );
      expect(inspection.messages.first.text, first.name);

      final sideId = await container
          .read(sideChatsProvider.notifier)
          .open(direct.id);
      final side = (await container.read(chatProvider(sideId).future))!;
      expect(side.userCharacterId, first.id);
      await container.read(chatProvider(sideId).notifier).send('侧边消息');
      final sideSaved = (await container.read(chatProvider(sideId).future))!;
      expect((sideSaved.messages.last.sender as UserSender).userId, first.id);

      await container.read(charactersProvider.notifier).selectUser(first.id);
      expect(visible(), {direct.id, groupChat.id});
      expect(
        container
            .read(groupConversationsProvider(group.id))
            .requireValue
            .items
            .single
            .id,
        groupChat.id,
      );
      expect(
        container.read(conversationsProvider).requireValue.items,
        hasLength(3),
      );
    },
  );

  test(
    'legacy ownership is persisted before switching, including empty chats',
    () async {
      final first = current();
      final now = DateTime.now();
      for (final id in ['legacy', 'empty']) {
        final json =
            DirectConversation(
                id: id,
                name: id,
                userCharacterId: first.id,
                characterId: builtInAssistant.id,
                createdAt: now,
                updatedAt: now,
                messages:
                    id == 'legacy'
                        ? [
                          Message(
                            id: 'm',
                            sender: UserSender(first.id),
                            content: 'old',
                            createdAt: now,
                          ),
                        ]
                        : [],
              ).toJson()
              ..remove('userCharacterId');
        if (id == 'legacy') {
          (json['nodes'] as Map)['m']['sender'] = const UserSender().toJson();
        }
        await store.write('conversations', id, json, schemaVersion: 11);
      }
      final second = await addUser('new');
      await container.read(charactersProvider.notifier).selectUser(second.id);
      await container.read(conversationsProvider.future);
      expect(visible(), isEmpty);
      for (final id in ['legacy', 'empty']) {
        final migrated =
            (await store.read('conversations', id, supportedVersions: {13}))!;
        expect(migrated['userCharacterId'], first.id);
        if (id == 'legacy')
          expect(migrated['nodes']['m']['sender']['userId'], first.id);
      }
      container.dispose();
      container = open();
      await container.read(charactersProvider.future);
      await container.read(conversationsProvider.future);
      expect(visible(), isEmpty);
      await container.read(charactersProvider.notifier).selectUser(first.id);
      expect(visible(), {'legacy', 'empty'});
    },
  );

  test(
    'conflicting legacy identities and invalid new ownership preserve the original file',
    () async {
      final first = current();
      final second = await addUser('other');
      final now = DateTime.now();
      final valid = DirectConversation(
        id: 'conflict',
        name: 'conflict',
        userCharacterId: first.id,
        characterId: builtInAssistant.id,
        createdAt: now,
        updatedAt: now,
        messages: [
          Message(
            id: 'm1',
            sender: UserSender(first.id),
            content: 'first',
            createdAt: now,
          ),
          Message(
            id: 'm2',
            sender: UserSender(first.id),
            content: 'second',
            createdAt: now,
          ),
        ],
      );
      final json = valid.toJson()..remove('userCharacterId');
      json['nodes']['m2']['sender']['userId'] = second.id;
      await store.write('conversations', valid.id, json, schemaVersion: 11);
      final file = File('${directory.path}/conversations/conflict.json');
      final before = await file.readAsString();
      final catalog = await container.read(conversationsProvider.future);
      expect(catalog.issues.single.id, 'conflict');
      expect(await file.readAsString(), before);
      expect(
        () => Conversation.fromJson({...json, 'userCharacterId': first.id}),
        throwsFormatException,
      );
    },
  );

  test(
    'deleting an identity removes only its chats and side chats, and keeps the last identity',
    () async {
      final first = current();
      final chats = container.read(conversationsProvider.notifier);
      final direct = await chats.createDirect('first');
      final group = await container
          .read(chatGroupsProvider.notifier)
          .create('group');
      await chats.createGroup('group chat', groupId: group.id);
      await container.read(sideChatsProvider.notifier).open(direct.id);
      final second = await addUser('second');
      final other = await chats.createDirect(
        'other',
        userCharacterId: second.id,
      );
      final creating = chats
          .createDirect('in-flight', userCharacterId: first.id)
          .then<DirectConversation?>(
            (value) => value,
            onError: (Object error) {
              if (error is! StateError) throw error;
              return null;
            },
          );
      await container.read(charactersProvider.notifier).delete(first.id);
      await creating;
      expect(current().id, second.id);
      expect(visible(), {other.id});
      expect(
        container
            .read(conversationsProvider)
            .requireValue
            .items
            .map((c) => c.id)
            .toSet(),
        {other.id},
      );
      expect(
        await File('${directory.path}/characters/${first.id}.json').exists(),
        isFalse,
      );
      expect(
        await File(
          '${directory.path}/conversations/${direct.id}.json',
        ).exists(),
        isFalse,
      );
      expect(container.read(sideChatsProvider), isEmpty);
      expect(
        container.read(chatGroupsProvider).requireValue.items.single.id,
        group.id,
      );
      await expectLater(
        container.read(charactersProvider.notifier).delete(second.id),
        throwsStateError,
      );
    },
  );

  test(
    'failed switching and deletion report failure without losing the identity',
    () async {
      final first = current();
      final second = await addUser('second');
      store.failSettings = true;
      await expectLater(
        container.read(charactersProvider.notifier).selectUser(second.id),
        throwsA(isA<FileSystemException>()),
      );
      expect(current().id, first.id);
      expect(
        (await SettingsRepository(store).load()).activeUserCharacterId,
        first.id,
      );
      store.failSettings = false;
      final chat = await container
          .read(conversationsProvider.notifier)
          .createDirect('keep');
      store.failConversationDelete = chat.id;
      await expectLater(
        container.read(charactersProvider.notifier).delete(first.id),
        throwsA(isA<FileSystemException>()),
      );
      expect(current().id, first.id);
      expect(
        await File('${directory.path}/characters/${first.id}.json').exists(),
        isTrue,
      );
      store.failConversationDelete = null;
      await container.read(charactersProvider.notifier).delete(first.id);
      expect(current().id, second.id);
    },
  );

  test(
    'import preserves ownership and rejects an AI role as the user identity',
    () async {
      final chats = container.read(conversationsProvider.notifier);
      final firstChat = await chats.createDirect('first');
      final second = await addUser('second');
      final secondChat = await chats.createDirect(
        'second',
        userCharacterId: second.id,
      );
      final categories = {DataCategory.characters, DataCategory.conversations};
      final source = DataTransferRepository(directory);
      final backup = await source.export(categories);
      final target =
          await Directory('${directory.path}/import-target').create();
      final importer = DataTransferRepository(target);
      expect(
        (await importer.import(
          backup,
          categories,
          deleteOriginal: false,
        )).warnings,
        isEmpty,
      );
      final imported = ConversationRepository(
        JsonFileStore(target),
        cacheStore: JsonFileStore(Directory('${target.path}/cache')),
      );
      expect(
        (await imported.get(firstChat.id))!.userCharacterId,
        firstChat.userCharacterId,
      );
      expect((await imported.get(secondChat.id))!.userCharacterId, second.id);
      await store.write('conversations', firstChat.id, {
        ...firstChat.toJson(),
        'userCharacterId': builtInAssistant.id,
      }, schemaVersion: 12);
      final invalid = await source.export(categories);
      await expectLater(
        importer.import(invalid, categories, deleteOriginal: true),
        throwsFormatException,
      );
      expect(
        (await imported.get(firstChat.id))!.userCharacterId,
        firstChat.userCharacterId,
      );
    },
  );

  testWidgets(
    'switching identity clears the open chat view while preserving its saved history',
    (tester) async {
      late DirectConversation chat;
      late RoleplayCharacter second;
      await tester.runAsync(() async {
        chat = await container
            .read(conversationsProvider.notifier)
            .createDirect('first');
        await container.read(chatProvider(chat.id).notifier).send('原身份的聊天记录');
        second = await addUser('second');
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: HomePage()),
        ),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('打开导航菜单'));
      await tester.pumpAndSettle();
      tester
          .widget<ConversationHistory>(
            find.byType(ConversationHistory, skipOffstage: false),
          )
          .onSelected(chat.id);
      await tester.pump();
      await _settleIo(tester);
      expect(
        find.textContaining('原身份的聊天记录', findRichText: true),
        findsOneWidget,
      );
      var switched = false;
      final switching = container
          .read(charactersProvider.notifier)
          .selectUser(second.id)
          .then((_) => switched = true);
      await _settleIo(tester, completed: () => switched);
      await switching;
      expect(find.textContaining('原身份的聊天记录', findRichText: true), findsNothing);
      expect(
        tester.widget<ChatPage>(find.byType(ChatPage)).conversationId,
        isNull,
      );
      expect(visible(), isEmpty);
      expect(
        await tester.runAsync(
          () =>
              File(
                '${directory.path}/conversations/${chat.id}.json',
              ).readAsString(),
        ),
        contains('原身份的聊天记录'),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'settings opens identity management, creates, selects and confirms deletion',
    (tester) async {
      Future<void> settleIo() async {
        await _settleIo(tester);
      }

      final first = current();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('switch-identity')));
      await tester.pumpAndSettle();
      final lastDelete = tester.widget<IconButton>(
        find.byKey(ValueKey('delete-identity-${first.id}')),
      );
      expect(lastDelete.onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('add-identity')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('character-name')),
        '测试身份',
      );
      await tester.tap(find.byKey(const ValueKey('save-character')));
      await settleIo();
      final second = container
          .read(userCharactersProvider)
          .requireValue
          .items
          .firstWhere((c) => c.id != first.id);
      await tester.tap(find.byKey(ValueKey('identity-${second.id}')));
      await settleIo();
      expect(current().id, second.id);
      expect(find.byKey(const ValueKey('switch-identity')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('switch-identity')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('delete-identity-${second.id}')));
      await tester.pumpAndSettle();
      expect(find.text('删除身份及会话'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(current().id, second.id);
      await tester.tap(find.byKey(ValueKey('delete-identity-${second.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除身份及会话'));
      await settleIo();
      expect(current().id, first.id);
      expect(find.byKey(ValueKey('identity-${second.id}')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
}
