import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/lorebook.dart';
import 'package:flutter_example/silly-chat/models/preset.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/lorebook_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/preset_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/settings_notifier.dart';
import 'package:flutter_example/silly-chat/pages/character/character_editor_page.dart';
import 'package:flutter_example/silly-chat/pages/home/home_page.dart';
import 'package:flutter_example/silly-chat/pages/lorebook/lorebook_editor_page.dart';
import 'package:flutter_example/silly-chat/pages/lorebook/lorebook_list_page.dart';
import 'package:flutter_example/silly-chat/repositories/character_repository.dart';
import 'package:flutter_example/silly-chat/repositories/lorebook_repository.dart';
import 'package:flutter_example/silly-chat/repositories/settings_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Repository extends LorebookRepository {
  _Repository(super.store);
  bool failSave = false;

  @override
  Future<void> save(Lorebook book) async {
    if (failSave) throw const FileSystemException('test write failure');
    await super.save(book);
  }
}

void main() {
  late Directory directory;
  late ProviderContainer container;
  late _Repository repository;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-lorebook-ui-');
    repository = _Repository(JsonFileStore(directory));
    container = ProviderContainer(
      overrides: [
        dataDirectoryProvider.overrideWith((ref) async => directory),
        cacheDirectoryProvider.overrideWith(
          (ref) async => Directory('${directory.path}/cache'),
        ),
        lorebookRepositoryProvider.overrideWith((ref) async => repository),
      ],
      retry: (_, __) => null,
    );
    await container.read(lorebooksProvider.future);
    await container.read(settingsProvider.future);
    await container.read(charactersProvider.future);
    await container.read(conversationsProvider.future);
    await container.read(presetsProvider.future);
  });

  tearDown(() async {
    container.dispose();
    await directory.delete(recursive: true);
  });

  Finder key(String value) => find.byKey(ValueKey(value));

  Future<void> launch(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(
            builder:
                (context) => Scaffold(
                  body: TextButton(
                    onPressed:
                        () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(builder: (_) => page),
                        ),
                    child: const Text('打开'),
                  ),
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      if (done()) {
        await tester.pumpAndSettle();
        return;
      }
    }
    fail('文件操作未完成');
  }

  Future<void> enter(WidgetTester tester, String field, String text) async {
    await tester.ensureVisible(key(field));
    await tester.enterText(key(field), text);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'drawer creates a book with depth entry, toggles global activation and deletes',
    (tester) async {
      await launch(tester, const HomePage());
      await tester.tap(find.byTooltip('打开导航菜单'));
      await tester.pumpAndSettle();
      await tester.tap(key('open-lorebooks'));
      await tester.pumpAndSettle();
      expect(find.byType(LorebookListPage), findsOneWidget);
      await tester.tap(key('create-lorebook'));
      await tester.pumpAndSettle();
      await tester.tap(key('save-lorebook'));
      await tester.pumpAndSettle();
      expect(find.text('请输入世界书名称'), findsOneWidget);
      await enter(tester, 'lorebook-name', '雾林');
      await tester.tap(key('add-lore-entry'));
      await tester.pumpAndSettle();
      await enter(tester, 'lore-entry-name', '背景');
      await enter(tester, 'lore-entry-content', '雾林终年有雾。');
      await tester.ensureVisible(key('lore-entry-role'));
      await tester.tap(key('lore-entry-role'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('用户（user）').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('lore-entry-position'));
      await tester.tap(key('lore-entry-position'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('按历史深度插入').last);
      await tester.pumpAndSettle();
      await enter(tester, 'lore-entry-depth', '-1');
      await tester.tap(key('apply-lore-entry'));
      await tester.pumpAndSettle();
      expect(find.text('请输入非负整数'), findsOneWidget);
      await enter(tester, 'lore-entry-depth', '1');
      await tester.tap(key('apply-lore-entry'));
      await tester.pumpAndSettle();
      expect(container.read(lorebooksProvider).requireValue.items, isEmpty);
      await tester.tap(key('save-lorebook'));
      await waitFor(
        tester,
        () => container.read(lorebooksProvider).requireValue.items.isNotEmpty,
      );
      final book = container.read(lorebooksProvider).requireValue.items.single;
      expect(book.entries.single.role, PromptRole.user);
      expect((book.entries.single.position as HistoryDepthPosition).depth, 1);
      await tester.tap(key('global-lorebook-${book.id}'));
      await waitFor(
        tester,
        () => container
            .read(settingsProvider)
            .requireValue
            .globalLorebookIds
            .contains(book.id),
      );
      final settings = await tester.runAsync(
        () async =>
            (await container.read(settingsRepositoryProvider.future)).load(),
      );
      expect(settings!.globalLorebookIds, [book.id]);
      await tester.tap(find.byTooltip('删除世界书'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await waitFor(
        tester,
        () => container.read(lorebooksProvider).requireValue.items.isEmpty,
      );
      expect(find.text('全局激活的世界书不可用'), findsOneWidget);
      expect(container.read(settingsProvider).requireValue.globalLorebookIds, [
        book.id,
      ]);
      await tester.tap(find.byTooltip('移除全局引用'));
      await waitFor(
        tester,
        () =>
            container
                .read(settingsProvider)
                .requireValue
                .globalLorebookIds
                .isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'book draft reorders and edits entries, retains failed save and retries',
    (tester) async {
      final book = Lorebook(
        id: 'book',
        name: '原书',
        entries: [
          LorebookEntry(
            id: 'a',
            name: '甲',
            content: '甲内容',
            position: SlotPosition('before_character'),
          ),
          LorebookEntry(
            id: 'b',
            name: '乙',
            content: '乙内容',
            position: SlotPosition('after_character'),
          ),
        ],
      );
      await tester.runAsync(
        () => container.read(lorebooksProvider.notifier).save(book),
      );
      await launch(tester, LorebookEditorPage(lorebook: book));
      await tester.tap(key('lore-entry-menu-b'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('上移'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: key('lore-entry-b'),
          matching: find.byType(Checkbox),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(key('lore-entry-a'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('lore-entry-position'));
      await tester.tap(key('lore-entry-position'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('自定义预设插槽').last);
      await tester.pumpAndSettle();
      await enter(tester, 'lore-entry-slot', '');
      await tester.tap(key('apply-lore-entry'));
      await tester.pumpAndSettle();
      expect(find.text('请输入插槽键'), findsOneWidget);
      await enter(tester, 'lore-entry-slot', 'custom');
      await tester.tap(key('apply-lore-entry'));
      await tester.pumpAndSettle();
      repository.failSave = true;
      await tester.tap(key('save-lorebook'));
      await waitFor(
        tester,
        () => find.text('保存失败，修改已保留，请重试。').evaluate().isNotEmpty,
      );
      expect(
        container
            .read(lorebooksProvider)
            .requireValue
            .items
            .single
            .entries
            .first
            .id,
        'a',
      );
      repository.failSave = false;
      await tester.tap(key('save-lorebook'));
      await waitFor(
        tester,
        () => find.byType(LorebookEditorPage).evaluate().isEmpty,
      );
      final saved = await tester.runAsync(() => repository.get(book.id));
      expect(saved!.entries.map((entry) => entry.id), ['b', 'a']);
      expect(saved.entries.first.enabled, isFalse);
      expect((saved.entries.last.position as SlotPosition).slotKey, 'custom');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('leaving a new book confirms discard and creates no file', (
    tester,
  ) async {
    await launch(tester, const LorebookEditorPage());
    await enter(tester, 'lorebook-name', '草稿');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的修改？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.text('草稿'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃修改'));
    await tester.pumpAndSettle();
    expect(find.byType(LorebookEditorPage), findsNothing);
    expect((await tester.runAsync(repository.list))!.items, isEmpty);
  });

  for (final kind in CharacterKind.values) {
    testWidgets('${kind.name} binds a worldbook only when character is saved', (
      tester,
    ) async {
      await tester.runAsync(
        () => container
            .read(lorebooksProvider.notifier)
            .save(Lorebook(id: 'book', name: '设定')),
      );
      await launch(tester, CharacterEditorPage(kind: kind));
      await enter(tester, 'character-name', '人物');
      await tester.ensureVisible(key('add-character-lorebook'));
      await tester.tap(key('add-character-lorebook'));
      await tester.pumpAndSettle();
      await tester.tap(key('pick-lorebook-book'));
      await tester.tap(key('confirm-lorebook-selection'));
      await tester.pumpAndSettle();
      expect(key('character-lorebook-book'), findsOneWidget);
      expect(
        container
            .read(charactersProvider)
            .requireValue
            .items
            .where((c) => !c.isUser),
        isEmpty,
      );
      await tester.tap(key('save-character'));
      await waitFor(
        tester,
        () =>
            container
                .read(charactersProvider)
                .requireValue
                .items
                .where((c) => !c.isUser)
                .isNotEmpty,
      );
      final saved =
          container
              .read(charactersProvider)
              .requireValue
              .items
              .where((c) => !c.isUser)
              .single;
      final persisted = await tester.runAsync(
        () async => (await container.read(
          characterRepositoryProvider.future,
        )).get(saved.id),
      );
      expect(persisted!.lorebookIds, ['book']);
      expect(persisted.kind, kind);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'character retains missing references, cancels selection and confirms binding discard',
    (tester) async {
      final character = AssistantCharacter(
        id: 'c',
        name: '助手',
        lorebookIds: ['missing'],
      );
      await tester.runAsync(() async {
        await container.read(charactersProvider.notifier).save(character);
        await container
            .read(lorebooksProvider.notifier)
            .save(Lorebook(id: 'book', name: '世界'));
      });
      await launch(
        tester,
        CharacterEditorPage(kind: character.kind, character: character),
      );
      await tester.ensureVisible(key('character-lorebook-missing'));
      expect(find.text('世界书不可用'), findsOneWidget);
      await tester.tap(key('add-character-lorebook'));
      await tester.pumpAndSettle();
      await tester.tap(key('pick-lorebook-book'));
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(key('character-lorebook-book'), findsNothing);
      await tester.tap(find.byTooltip('移除绑定'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的修改？'), findsOneWidget);
      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      expect(
        container
            .read(charactersProvider)
            .requireValue
            .items
            .where((c) => !c.isUser)
            .single
            .lorebookIds,
        ['missing'],
      );
      expect(tester.takeException(), isNull);
    },
  );
}
