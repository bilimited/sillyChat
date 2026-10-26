import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/app.dart';
import 'package:flutter_example/silly-chat/pages/workspace/workspace_page.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/lorebook_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FailingRepository extends CharacterRepository {
  _FailingRepository(super.store);
  bool failSave = false;

  @override
  Future<void> save(Character entity) {
    if (failSave) throw const FileSystemException('test write failure');
    return super.save(entity);
  }
}

void main() {
  late Directory directory;
  late _FailingRepository repository;
  late ProviderContainer container;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-chat-ui-');
    repository = _FailingRepository(JsonFileStore(directory));
    container = ProviderContainer(
      overrides: [
        dataDirectoryProvider.overrideWith((ref) async => directory),
        cacheDirectoryProvider.overrideWith(
          (ref) async => Directory('${directory.path}/cache'),
        ),
        characterRepositoryProvider.overrideWith((ref) async => repository),
      ],
      retry: (_, __) => null,
    );
  });

  tearDown(() async {
    container.dispose();
    await directory.delete(recursive: true);
  });

  Future<void> launch(
    WidgetTester tester, [
    List<Character> seed = const [],
  ]) async {
    await tester.runAsync(() async {
      for (final character in seed) {
        await repository.save(character);
      }
      await container.read(charactersProvider.future);
      await container.read(lorebooksProvider.future);
      await container.read(conversationsProvider.future);
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const SillyChatApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openCharacters(WidgetTester tester) async {
    await tester.tap(find.byTooltip('打开导航菜单'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('open-characters')));
    await tester.pumpAndSettle();
  }

  Future<void> pumpIoUntil(WidgetTester tester, bool Function() done) async {
    // 文件 IO 在真实事件循环完成，Riverpod 的界面通知还需要测试帧。
    final timeout = Stopwatch()..start();
    while (timeout.elapsed < const Duration(seconds: 10)) {
      await tester.pump();
      if (done()) {
        await tester.pumpAndSettle();
        return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    fail('保存未能完成');
  }

  Future<void> saveAndWait(
    WidgetTester tester,
    bool Function(List<Character>) predicate,
  ) async {
    await tester.tap(find.byKey(const ValueKey('save-character')));
    await pumpIoUntil(
      tester,
      () => predicate(
        container
            .read(charactersProvider)
            .requireValue
            .items
            .where((c) => !c.isUser && !c.isBuiltIn)
            .toList(),
      ),
    );
  }

  Future<void> reveal(WidgetTester tester, Finder field) async {
    if (field.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        field,
        220,
        scrollable:
            find
                .descendant(
                  of: find.byKey(const ValueKey('character-editor-form')),
                  matching: find.byType(Scrollable),
                )
                .first,
      );
    }
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, String key, String text) async {
    final field = find.byKey(ValueKey(key));
    await reveal(tester, field);
    await tester.enterText(field, text);
    await tester.pump();
  }

  testWidgets('drawer opens the shared workspace and returns to chat', (
    tester,
  ) async {
    await launch(tester);
    await tester.tap(find.byTooltip('打开导航菜单'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('open-workspace')));
    await pumpIoUntil(tester, () => find.text('在这里开始创作').evaluate().isNotEmpty);
    expect(find.byType(WorkspacePage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(WorkspacePage), findsNothing);
  });

  testWidgets('unified entry creates a role and opens an empty chat', (
    tester,
  ) async {
    await launch(tester);
    expect(find.text('与 内置助手 聊聊'), findsOneWidget);
    await openCharacters(tester);
    expect(find.widgetWithText(AppBar, '角色与助手'), findsOneWidget);
    expect(find.text('还没有角色'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('create-character')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '新建角色'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('save-character')));
    await tester.pumpAndSettle();
    expect(find.text('请输入名称'), findsOneWidget);
    await enter(tester, 'character-name', '林间');
    await enter(tester, 'character-brief', '住在雾林小镇的旅人');
    await enter(tester, 'character-prompt', '温和、好奇，喜欢讲旅途故事。');
    await saveAndWait(
      tester,
      (items) => items.any((item) => item.name == '林间'),
    );
    final character =
        container
                .read(charactersProvider)
                .requireValue
                .items
                .where((c) => !c.isUser && !c.isBuiltIn)
                .single
            as RoleplayCharacter;
    expect(character.brief, '住在雾林小镇的旅人');
    expect(character.toolPermissions.toolIds, isEmpty);
    expect(character.toolPermissions.allTools, isFalse);
    expect(find.widgetWithText(AppBar, '角色与助手'), findsOneWidget);
    expect(find.text('林间'), findsOneWidget);
    await tester.tap(find.byTooltip('与 林间 聊天'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '林间'), findsOneWidget);
    expect(find.text('与 林间 聊聊'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('assistant tab creates an assistant with no role-only fields', (
    tester,
  ) async {
    await launch(tester);
    await openCharacters(tester);
    await tester.tap(find.widgetWithText(Tab, '助手'));
    await tester.pumpAndSettle();
    expect(find.text('新建助手'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('create-character')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('character-brief')), findsNothing);
    expect(find.text('人物关系'), findsNothing);
    await enter(tester, 'character-name', '写作助手');
    await enter(tester, 'character-prompt', '帮助整理写作思路');
    await saveAndWait(
      tester,
      (items) => items.any((item) => item.name == '写作助手'),
    );
    final assistant =
        container
            .read(charactersProvider)
            .requireValue
            .items
            .where((c) => !c.isUser && !c.isBuiltIn)
            .single;
    expect(assistant, isA<AssistantCharacter>());
    expect(assistant.prompt, '帮助整理写作思路');
    expect(assistant.toolPermissions.allTools, isTrue);
    expect(assistant.toolPermissions.allowedDirectories, ['.']);
    final loaded = await tester.runAsync(() => repository.get(assistant.id));
    expect(loaded!.name, '写作助手');
    expect(find.text('写作助手'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'assistant grants validate paths, save and survive unrelated edits',
    (tester) async {
      await launch(tester, [AssistantCharacter(id: 'assistant', name: '写作助手')]);
      await openCharacters(tester);
      await tester.tap(find.widgetWithText(Tab, '助手'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('character-assistant')));
      await tester.pumpAndSettle();
      final allTools = find.byKey(const ValueKey('assistant-all-tools'));
      await reveal(tester, allTools);
      await tester.tap(allTools);
      await tester.pumpAndSettle();
      final readTool = find.byKey(const ValueKey('tool-workspace_read'));
      await reveal(tester, readTool);
      await tester.tap(readTool);
      await tester.pump();
      await enter(tester, 'assistant-allowed-directories', '../outside');
      await tester.tap(find.byKey(const ValueKey('save-character')));
      await tester.pumpAndSettle();
      expect(
        container
            .read(charactersProvider)
            .requireValue
            .items
            .where((c) => !c.isUser && !c.isBuiltIn)
            .single
            .toolPermissions
            .allTools,
        isTrue,
      );
      expect(find.byKey(const ValueKey('save-character')), findsOneWidget);
      await enter(tester, 'assistant-allowed-directories', '小说\n设定');
      await enter(tester, 'assistant-denied-directories', '小说/私密');
      await saveAndWait(
        tester,
        (items) => !items.single.toolPermissions.allTools,
      );
      final saved = (await tester.runAsync(() => repository.get('assistant')))!;
      expect(saved.toolPermissions.toolIds, ['workspace_read']);
      expect(saved.toolPermissions.allowedDirectories, ['小说', '设定']);
      expect(saved.toolPermissions.deniedDirectories, ['小说/私密']);
      await tester.tap(find.byKey(const ValueKey('character-assistant')));
      await tester.pumpAndSettle();
      await enter(tester, 'character-name', '更名后');
      await saveAndWait(tester, (items) => items.single.name == '更名后');
      expect(
        container
            .read(charactersProvider)
            .requireValue
            .items
            .where((c) => !c.isUser && !c.isBuiltIn)
            .single
            .toolPermissions
            .toJson(),
        saved.toolPermissions.toJson(),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'discarding an authorization-only change preserves persisted grants',
    (tester) async {
      await launch(tester, [AssistantCharacter(id: 'assistant', name: '助手')]);
      await openCharacters(tester);
      await tester.tap(find.widgetWithText(Tab, '助手'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('character-assistant')));
      await tester.pumpAndSettle();
      final allTools = find.byKey(const ValueKey('assistant-all-tools'));
      await reveal(tester, allTools);
      await tester.tap(allTools);
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的修改？'), findsOneWidget);
      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      expect(
        container
            .read(charactersProvider)
            .requireValue
            .items
            .where((c) => !c.isUser && !c.isBuiltIn)
            .single
            .toolPermissions
            .allTools,
        isTrue,
      );
    },
  );

  testWidgets('editing a role preserves its avatar and saves relationships', (
    tester,
  ) async {
    await launch(tester, [
      AssistantCharacter(id: 'assistant', name: '通用助手'),
      RoleplayCharacter(
        id: 'role',
        name: '月白',
        avatarId: 'existing-avatar',
        prompt: '原设定',
      ),
    ]);
    await openCharacters(tester);
    await tester.tap(find.byKey(const ValueKey('character-role')));
    await tester.pumpAndSettle();
    await enter(tester, 'character-name', '月白的新名字');
    expect(find.byKey(const ValueKey('assistant-all-tools')), findsNothing);
    await enter(tester, 'character-brief', '喜欢阅读');
    await reveal(tester, find.byKey(const ValueKey('add-relation')));
    await tester.tap(find.byKey(const ValueKey('add-relation')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('relation-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('通用助手').last);
    await tester.pumpAndSettle();
    await enter(tester, 'relation-description', '分享故事的朋友');
    await tester.tap(find.widgetWithText(FilledButton, '确定'));
    await tester.pumpAndSettle();
    await saveAndWait(
      tester,
      (items) => items.any((item) => item.name == '月白的新名字'),
    );
    final role =
        (await tester.runAsync(() => repository.get('role')))
            as RoleplayCharacter;
    expect(role.avatarId, 'existing-avatar');
    expect(role.brief, '喜欢阅读');
    expect(role.prompt, '原设定');
    expect(role.relations.single.targetCharacterId, 'assistant');
    expect(role.relations.single.description, '分享故事的朋友');
    expect(tester.takeException(), isNull);
  });

  testWidgets('discarding changes leaves persisted data unchanged', (
    tester,
  ) async {
    await launch(tester, [RoleplayCharacter(id: 'role', name: '原名字')]);
    await openCharacters(tester);
    await tester.tap(find.byKey(const ValueKey('character-role')));
    await tester.pumpAndSettle();
    await enter(tester, 'character-name', '未保存');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的修改？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('character-name')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃修改'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '角色与助手'), findsOneWidget);
    expect(
      container
          .read(charactersProvider)
          .requireValue
          .items
          .where((c) => !c.isUser && !c.isBuiltIn)
          .single
          .name,
      '原名字',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed saves retain the editor input and can be retried', (
    tester,
  ) async {
    await launch(tester);
    await openCharacters(tester);
    await tester.tap(find.byKey(const ValueKey('create-character')));
    await tester.pumpAndSettle();
    await enter(tester, 'character-name', '保存失败后重试');
    await enter(tester, 'character-prompt', '保留这段输入');
    repository.failSave = true;
    await tester.tap(find.byKey(const ValueKey('save-character')));
    await pumpIoUntil(
      tester,
      () => find.text('保存失败，修改已保留，请重试').evaluate().isNotEmpty,
    );
    expect(find.text('保存失败，修改已保留，请重试'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('character-name')),
      -200,
      scrollable:
          find
              .descendant(
                of: find.byKey(const ValueKey('character-editor-form')),
                matching: find.byType(Scrollable),
              )
              .first,
    );
    expect(
      tester
          .widget<TextFormField>(find.byKey(const ValueKey('character-name')))
          .controller!
          .text,
      '保存失败后重试',
    );
    expect(
      container
          .read(charactersProvider)
          .requireValue
          .items
          .where((c) => !c.isUser && !c.isBuiltIn),
      isEmpty,
    );
    repository.failSave = false;
    await saveAndWait(tester, (items) => items.length == 1);
    expect(
      container
          .read(charactersProvider)
          .requireValue
          .items
          .where((c) => !c.isUser && !c.isBuiltIn)
          .single
          .prompt,
      '保留这段输入',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'compact phone supports drawer, tabs and editor keyboard; desktop supports dark theme',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await launch(tester);
      await openCharacters(tester);
      await tester.drag(find.byType(TabBarView), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(find.text('新建助手'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('create-character')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('character-name')));
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      await enter(tester, 'character-prompt', '窄屏输入');
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      tester.view.physicalSize = const Size(1200, 850);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      expect(
        Theme.of(
          tester.element(find.byKey(const ValueKey('character-prompt'))),
        ).brightness,
        Brightness.dark,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
