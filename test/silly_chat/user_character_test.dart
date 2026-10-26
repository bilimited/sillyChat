import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/app.dart';
import 'package:flutter_example/silly-chat/api/chat_message.dart' as api;
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/preset.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_context.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_group_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/lorebook_notifier.dart';
import 'package:flutter_example/silly-chat/pages/character/character_editor_page.dart';
import 'package:flutter_example/silly-chat/pages/character/user_character_list_page.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/preset_repository.dart';
import 'package:flutter_example/silly-chat/repositories/settings_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/widgets/message_presentation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FailingStore extends JsonFileStore {
  _FailingStore(super.directory);
  bool failSettings = false;
  String? failDelete;

  @override
  Future<void> write(
    String collection,
    String id,
    Map<String, dynamic> data, {
    int schemaVersion = 1,
  }) {
    if (failSettings && collection == 'settings')
      throw const FileSystemException('settings failed');
    return super.write(collection, id, data, schemaVersion: schemaVersion);
  }

  @override
  Future<void> delete(String collection, String id) {
    if (collection == 'characters' && id == failDelete)
      throw const FileSystemException('delete failed');
    return super.delete(collection, id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late _FailingStore store;
  late ProviderContainer container;

  ProviderContainer open() => ProviderContainer(
    overrides: [
      jsonFileStoreProvider.overrideWith((ref) async => store),
      dataDirectoryProvider.overrideWith((ref) async => directory),
      cacheDirectoryProvider.overrideWith(
        (ref) async => Directory('${directory.path}/cache'),
      ),
    ],
    retry: (_, __) => null,
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-chat-user-');
    store = _FailingStore(directory);
    container = open();
  });
  tearDown(() async {
    container.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'initial identity is shared, hidden from ordinary lists, and restored after restart',
    () async {
      await container.read(charactersProvider.future);
      final initial = container.read(activeUserCharacterProvider).requireValue;
      expect(initial.name, '我');
      expect(initial.isUser, isTrue);
      expect(
        container.read(roleplayCharactersProvider).requireValue.items,
        isEmpty,
      );
      expect(container.read(assistantCharactersProvider).requireValue.items, [
        builtInAssistant,
      ]);
      final notifier = container.read(charactersProvider.notifier);
      final other = await notifier.createRoleplay(
        '林舟',
        brief: '摄影师',
        avatarId: 'portrait',
        usage: CharacterUsage.user,
      );
      await notifier.useUserCharacter(other.id);
      await notifier.save(other.copyWith(name: '新名称'));
      expect(
        container.read(activeUserCharacterProvider).requireValue.name,
        '新名称',
      );
      container.dispose();
      container = open();
      await container.read(charactersProvider.future);
      final restored = container.read(activeUserCharacterProvider).requireValue;
      expect(restored.id, other.id);
      expect(restored.brief, '摄影师');
      expect(restored.avatarId, 'portrait');
      expect(
        container.read(userCharactersProvider).requireValue.items,
        hasLength(2),
      );
      expect((await CharacterRepository(store).get(other.id))!.isUser, isTrue);
    },
  );

  test(
    'old roleplay files keep ordinary usage and unknown usages are rejected',
    () async {
      final repo = CharacterRepository(store);
      final old = RoleplayCharacter(id: 'old', name: '旧角色');
      final json = old.toJson()..remove('usage');
      await store.write('characters', old.id, json, schemaVersion: 4);
      expect((await repo.get(old.id))!.isUser, isFalse);
      final original =
          await File('${directory.path}/characters/old.json').readAsString();
      await container.read(charactersProvider.future);
      expect(
        await File('${directory.path}/characters/old.json').readAsString(),
        original,
      );
      await store.write('characters', 'invalid', {
        ...json,
        'id': 'invalid',
        'usage': 'unknown',
      }, schemaVersion: 5);
      await expectLater(repo.get('invalid'), throwsFormatException);
      await container.read(charactersProvider.notifier).reload();
      expect(
        container.read(userCharactersProvider).requireValue.items,
        hasLength(1),
      );
      expect(
        container.read(charactersProvider).requireValue.issues.single.id,
        'invalid',
      );
    },
  );

  test(
    'concurrent deletes retain one identity and persist a valid replacement',
    () async {
      await container.read(charactersProvider.future);
      final notifier = container.read(charactersProvider.notifier);
      final first = container.read(activeUserCharacterProvider).requireValue;
      final second = await notifier.createRoleplay(
        '第二个',
        usage: CharacterUsage.user,
      );
      final deletion = notifier.delete(first.id);
      final lastDeletion = notifier.delete(second.id);
      await expectLater(lastDeletion, throwsStateError);
      await deletion;
      expect(
        container.read(userCharactersProvider).requireValue.items.single.id,
        second.id,
      );
      expect(
        (await SettingsRepository(store).load()).activeUserCharacterId,
        second.id,
      );
      expect(
        container.read(activeUserCharacterProvider).requireValue.id,
        second.id,
      );
    },
  );

  test(
    'failed selection or deletion never removes the only usable identity',
    () async {
      await container.read(charactersProvider.future);
      final notifier = container.read(charactersProvider.notifier);
      final first = container.read(activeUserCharacterProvider).requireValue;
      final second = await notifier.createRoleplay(
        '替代',
        usage: CharacterUsage.user,
      );
      store.failSettings = true;
      await expectLater(
        notifier.useUserCharacter(second.id),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        notifier.delete(first.id),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        container.read(activeUserCharacterProvider).requireValue.id,
        first.id,
      );
      expect(await CharacterRepository(store).get(first.id), isNotNull);
      store.failSettings = false;
      store.failDelete = first.id;
      await expectLater(
        notifier.delete(first.id),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        container.read(activeUserCharacterProvider).requireValue.id,
        second.id,
      );
      expect(
        container.read(userCharactersProvider).requireValue.items,
        hasLength(2),
      );
      expect(
        (await SettingsRepository(store).load()).activeUserCharacterId,
        second.id,
      );
    },
  );

  test(
    'failed initial settings save can be retried without duplicating identities',
    () async {
      store.failSettings = true;
      await expectLater(
        container.read(charactersProvider.future),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        (await CharacterRepository(store).list()).items.where((c) => c.isUser),
        hasLength(1),
      );
      store.failSettings = false;
      await container.read(charactersProvider.notifier).reload();
      expect(
        container.read(userCharactersProvider).requireValue.items,
        hasLength(1),
      );
      expect(
        container.read(activeUserCharacterProvider).requireValue.name,
        '我',
      );
    },
  );

  test(
    'new messages retain the identity used at send time and legacy messages stay anonymous',
    () async {
      final notifier = container.read(charactersProvider.notifier);
      final target = await notifier.createRoleplay('对方');
      final first = container.read(activeUserCharacterProvider).requireValue;
      final conversation = await container
          .read(conversationsProvider.notifier)
          .createDirect('聊天', characterId: target.id);
      final subscription = container.listen(
        chatProvider(conversation.id),
        (_, __) {},
      );
      addTearDown(subscription.close);
      final chat = container.read(chatProvider(conversation.id).notifier);
      final sent = (await chat.send('第一条')).message;
      final second = await notifier.createRoleplay(
        '第二个',
        usage: CharacterUsage.user,
      );
      await notifier.useUserCharacter(second.id);
      final later = (await chat.send('第二条')).message;
      expect((sent.sender as UserSender).userId, first.id);
      expect((later.sender as UserSender).userId, second.id);
      expect(
        MessagePresentation.resolve(sender: sent.sender, character: first).side,
        MessageSide.outgoing,
      );
      expect(
        MessagePresentation.resolve(sender: sent.sender, character: first).name,
        first.name,
      );
      expect(
        MessagePresentation.resolve(
          sender: later.sender,
          character: second,
        ).name,
        second.name,
      );
      await notifier.delete(first.id);
      expect(MessagePresentation.resolve(sender: sent.sender).name, '用户角色已删除');
      expect(
        MessagePresentation.resolve(
          sender: const UserSender(),
          character: second,
        ).name,
        '我',
      );
      await expectLater(
        container
            .read(conversationsProvider.notifier)
            .createDirect('无效', characterId: second.id),
        throwsStateError,
      );
      await expectLater(
        container
            .read(chatGroupsProvider.notifier)
            .create('无效群聊', memberCharacterIds: [second.id]),
        throwsStateError,
      );
    },
  );

  test(
    'presets alone control user variables, roles, order and disabling',
    () async {
      final user = RoleplayCharacter(
        id: 'user',
        name: '林舟',
        brief: '{{char}} 摄影师',
        usage: CharacterUsage.user,
      );
      final target = RoleplayCharacter(id: 'target', name: '对方');
      final conversation = DirectConversation(
        id: 'chat',
        name: '聊天',
        characterId: target.id,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      final preset = Preset(
        id: 'p',
        name: '自定义',
        entries: const [
          TextPromptEntry(id: 'first', name: '前置', content: '原有内容'),
          TextPromptEntry(
            id: 'user',
            name: '用户',
            role: PromptRole.user,
            content: '{{user}} / {{user_brief}}',
          ),
        ],
      );
      List<api.ChatMessage> context(Preset p) => buildChatContext(
        conversation: conversation,
        characters: {target.id: target},
        userCharacter: user,
        preset: p,
      );
      expect(context(preset).map((m) => m.text), ['原有内容', '林舟 / {{char}} 摄影师']);
      expect(context(preset).last.role, api.ChatRole.user);
      final disabled = preset.copyWith(
        entries: [
          preset.entries.first,
          (preset.entries.last as TextPromptEntry).copyWith(enabled: false),
        ],
      );
      expect(context(disabled).map((m) => m.text), ['原有内容']);
      final removed = preset.copyWith(entries: [preset.entries.first]);
      expect(context(removed).map((m) => m.text), ['原有内容']);
      final repository = PresetRepository(store);
      final custom =
          removed.copyWith().toJson()
            ..['id'] = Preset.builtIn(PresetKind.roleplay).id;
      await store.write(
        'presets',
        custom['id'] as String,
        custom,
        schemaVersion: 3,
      );
      expect(
        (await repository.get(PresetKind.roleplay)).entries.map((e) => e.id),
        ['first'],
      );
      expect(
        context(Preset.builtIn(PresetKind.roleplay)).map((m) => m.text),
        contains('用户名称：林舟\n用户简介：{{char}} 摄影师'),
      );
      expect(
        () => buildChatContext(
          conversation: conversation,
          characters: {target.id: user.copyWith()},
          userCharacter: user,
        ),
        throwsStateError,
      );
    },
  );

  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 30));
      if (done()) return;
    }
    fail('用户角色操作未完成');
  }

  testWidgets(
    'sidebar opens user management and editor exposes only user fields',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        await container.read(charactersProvider.future);
        await container.read(conversationsProvider.future);
        await container.read(lorebooksProvider.future);
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SillyChatApp(),
        ),
      );
      await waitFor(
        tester,
        () => find.byTooltip('打开导航菜单').evaluate().isNotEmpty,
      );
      await tester.tap(find.byTooltip('打开导航菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open-user-characters')));
      await tester.pumpAndSettle();
      expect(find.byType(UserCharacterListPage), findsOneWidget);
      final initial = container.read(activeUserCharacterProvider).requireValue;
      expect(
        tester
            .widget<IconButton>(
              find.byKey(ValueKey('delete-user-character-${initial.id}')),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(ValueKey('user-character-${initial.id}')));
      await tester.pumpAndSettle();
      expect(find.byType(CharacterEditorPage), findsOneWidget);
      expect(find.byKey(const ValueKey('character-name')), findsOneWidget);
      expect(find.byKey(const ValueKey('character-brief')), findsOneWidget);
      expect(find.byKey(const ValueKey('pick-avatar')), findsOneWidget);
      expect(find.byKey(const ValueKey('character-prompt')), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('character-name')),
        '林舟',
      );
      await tester.enterText(
        find.byKey(const ValueKey('character-brief')),
        '摄影师',
      );
      await tester.tap(find.byKey(const ValueKey('save-character')));
      await waitFor(
        tester,
        () => find.byType(CharacterEditorPage).evaluate().isEmpty,
      );
      expect(
        container.read(activeUserCharacterProvider).requireValue.name,
        '林舟',
      );
      expect(
        container.read(activeUserCharacterProvider).requireValue.brief,
        '摄影师',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create-user-character')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('character-name')),
        '旅人',
      );
      await tester.tap(find.byKey(const ValueKey('save-character')));
      await waitFor(
        tester,
        () => find.byType(CharacterEditorPage).evaluate().isEmpty,
      );
      await tester.pumpAndSettle();
      final other = container
          .read(userCharactersProvider)
          .requireValue
          .items
          .firstWhere((c) => c.name == '旅人');
      await tester.tap(find.byKey(ValueKey('use-user-character-${other.id}')));
      await waitFor(
        tester,
        () =>
            container.read(activeUserCharacterProvider).requireValue.id ==
                other.id &&
            tester
                    .widget<IconButton>(
                      find.byKey(ValueKey('delete-user-character-${other.id}')),
                    )
                    .onPressed !=
                null,
      );
      await tester.tap(
        find.byKey(ValueKey('delete-user-character-${other.id}')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '删除'));
      await waitFor(
        tester,
        () =>
            container.read(userCharactersProvider).requireValue.items.length ==
            1,
      );
      expect(
        container.read(activeUserCharacterProvider).requireValue.id,
        initial.id,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
