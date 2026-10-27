import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/models/preset.dart';
import 'package:flutter_example/silly-chat/models/lorebook.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/lorebook_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/conversation_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_group_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/preset_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/settings_notifier.dart';
import 'package:flutter_example/silly-chat/pages/preset/preset_editor_page.dart';
import 'package:flutter_example/silly-chat/pages/settings/settings_page.dart';
import 'package:flutter_example/silly-chat/pages/home/home_page.dart';
import 'package:flutter_example/silly-chat/repositories/preset_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _PresetRepository extends PresetRepository {
  _PresetRepository(super.store);
  bool failSave = false;

  @override
  Future<void> save(Preset preset) async {
    if (failSave) throw const FileSystemException('保存失败');
    await super.save(preset);
  }
}

void main() {
  late Directory directory;
  late ProviderContainer container;
  late _PresetRepository repository;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-chat-preset-ui-');
    repository = _PresetRepository(JsonFileStore(directory));
    container = ProviderContainer(
      overrides: [
        dataDirectoryProvider.overrideWith((ref) async => directory),
        cacheDirectoryProvider.overrideWith(
          (ref) async => Directory('${directory.path}/cache'),
        ),
        presetRepositoryProvider.overrideWith((ref) async => repository),
      ],
      retry: (_, __) => null,
    );
    await container.read(presetsProvider.future);
    await container.read(settingsProvider.future);
    await container.read(lorebooksProvider.future);
    await container.read(conversationsProvider.future);
  });
  tearDown(() async {
    container.dispose();
    await directory.delete(recursive: true);
  });

  Finder key(String value) => find.byKey(ValueKey(value));
  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      if (done()) {
        // 只等待路由过渡；返回设置页后可能继续异步加载其他配置。
        await tester.pump(const Duration(milliseconds: 300));
        return;
      }
    }
    fail('预设操作未完成');
  }

  Future<void> launch(
    WidgetTester tester,
    Widget page, {
    Size size = const Size(360, 780),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: page),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('slot editor rejects duplicate keys and saves a distinct slot', (
    tester,
  ) async {
    await launch(
      tester,
      const PresetEditorPage(kind: PresetKind.assistant),
      size: const Size(1000, 900),
    );
    await tester.tap(key('add-lorebook-slot'));
    await tester.pumpAndSettle();
    await tester.enterText(key('entry-name'), '自定义世界书位置');
    await tester.enterText(key('entry-slot-key'), 'before_character');
    await tester.tap(key('save-entry'));
    await tester.pumpAndSettle();
    expect(find.text('插槽键已存在'), findsOneWidget);
    expect(key('entry-content'), findsNothing);
    await tester.enterText(key('entry-slot-key'), 'custom');
    await tester.tap(key('save-entry'));
    await tester.pumpAndSettle();
    expect(find.text('世界书插槽 · custom'), findsOneWidget);
    await tester.tap(key('save-preset'));
    await waitFor(
      tester,
      () => container
          .read(presetsProvider)
          .requireValue
          .items
          .first
          .entries
          .whereType<LorebookSlotPromptEntry>()
          .any((e) => e.slotKey == 'custom'),
    );
    final saved = await tester.runAsync(
      () => repository.get(PresetKind.assistant),
    );
    expect(
      saved!.entries.whereType<LorebookSlotPromptEntry>().last.slotKey,
      'custom',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'preview shows injected content, activation sources and skipped entries',
    (tester) async {
      final character =
          (await tester.runAsync(() async {
            final character = await container
                .read(charactersProvider.notifier)
                .createAssistant('甲');
            final books = container.read(lorebooksProvider.notifier);
            final book = await books.create('世界');
            await books.createEntry(book.id, '规则', content: '世界内容');
            await books.createEntry(
              book.id,
              '失效位置',
              content: '不应插入',
              position: SlotPosition('missing'),
            );
            await container
                .read(settingsProvider.notifier)
                .setGlobalLorebookIds([book.id]);
            await container.read(charactersProvider.notifier).setLorebookIds(
              character.id,
              [book.id],
            );
            return character;
          }))!;
      await launch(
        tester,
        PresetEditorPage(kind: PresetKind.assistant, characterId: character.id),
        size: const Size(1000, 900),
      );
      await tester.tap(find.byTooltip('预览消息'));
      await tester.pumpAndSettle();
      expect(find.text('世界内容'), findsOneWidget);
      expect(find.textContaining('全局激活、角色绑定'), findsOneWidget);
      expect(find.text('规则：始终激活'), findsOneWidget);
      expect(find.textContaining('预设缺少或停用了插槽 missing'), findsOneWidget);
      expect(find.text('不应插入'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'group preset previews its own background and a member with empty history',
    (tester) async {
      await tester.runAsync(() async {
        final role = await container
            .read(charactersProvider.notifier)
            .createRoleplay('旅人', prompt: '角色的设定');
        await container
            .read(chatGroupsProvider.notifier)
            .create('旅行团', memberCharacterIds: [role.id], prompt: '山间规则');
      });
      await launch(
        tester,
        const PresetEditorPage(kind: PresetKind.group),
        size: const Size(1000, 1000),
      );
      await tester.tap(find.byTooltip('预览消息'));
      await waitFor(
        tester,
        () => find.textContaining('山间规则').evaluate().isNotEmpty,
      );
      expect(find.textContaining('旅行团。'), findsOneWidget);
      expect(find.textContaining('角色的设定'), findsOneWidget);
      expect(find.textContaining('未知占位符'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'phone editor edits, reorders, toggles and saves a durable preset',
    (tester) async {
      await launch(tester, const SettingsPage());
      expect(find.text('预设管理'), findsNothing);
      await tester.tap(key('edit-preset-assistant'));
      await tester.pumpAndSettle();
      expect(key('preset-name'), findsNothing);
      await tester.tap(key('add-prompt-entry'));
      await tester.pumpAndSettle();
      await tester.enterText(key('entry-name'), '后置提醒');
      await tester.enterText(key('entry-content'), '你好 {{char}} {{typo}}');
      await tester.tap(key('save-entry'));
      await tester.pumpAndSettle();
      expect(find.textContaining('未知占位符将保留原文：typo'), findsOneWidget);
      final list = tester.widget<ReorderableListView>(
        find.byType(ReorderableListView),
      );
      // 验证拖拽结束时的真实列表回调及其保存结果，避免依赖手势时序。
      list.onReorder(Preset.builtIn(PresetKind.assistant).entries.length, 0);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        key('history'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(
        find.descendant(of: key('history'), matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('本次请求不包含聊天历史'),
        -180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('本次请求不包含聊天历史'), findsOneWidget);
      await tester.tap(key('save-preset'));
      await waitFor(
        tester,
        () => find.byType(PresetEditorPage).evaluate().isEmpty,
      );
      expect(find.byType(SettingsPage), findsOneWidget);
      final saved =
          (await tester.runAsync(
            () async => (await container.read(
              presetRepositoryProvider.future,
            )).get(PresetKind.assistant),
          ))!;
      expect(saved.entries.map((e) => e.name), [
        '后置提醒',
        '文件引用规则',
        '世界书·角色前',
        '角色定义',
        '世界书·角色后',
        '用户角色',
        '聊天历史',
      ]);
      expect(saved.entries.last.enabled, isFalse);
      expect(
        (saved.entries.first as TextPromptEntry).content,
        '你好 {{char}} {{typo}}',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'preview uses the current conversation and preserves history placeholders',
    (tester) async {
      final conversationId =
          (await tester.runAsync(() async {
            final character = await container
                .read(charactersProvider.notifier)
                .createAssistant('小助理');
            final conversation = await container
                .read(conversationsProvider.notifier)
                .createDirect('当前会话', characterId: character.id);
            final subscription = container.listen(
              chatProvider(conversation.id),
              (_, __) {},
            );
            addTearDown(subscription.close);
            await container
                .read(chatProvider(conversation.id).notifier)
                .send('历史 {{char}}');
            return conversation.id;
          }))!;
      final preset = Preset.builtIn(PresetKind.assistant).copyWith(
        entries: const [
          TextPromptEntry(
            id: 'text',
            name: '提醒',
            content: '{{char}} {{unknown}}',
          ),
          HistoryPromptEntry(id: 'h', name: '历史'),
        ],
      );
      await tester.runAsync(
        () => container.read(presetsProvider.notifier).save(preset),
      );
      await launch(
        tester,
        PresetEditorPage(
          kind: PresetKind.assistant,
          conversationId: conversationId,
        ),
        size: const Size(1000, 800),
      );
      await tester.tap(find.byTooltip('预览消息'));
      await tester.pumpAndSettle();
      expect(find.text('小助理 {{unknown}}'), findsOneWidget);
      expect(find.text('历史 {{char}}'), findsOneWidget);
      expect(find.text('1 · system'), findsOneWidget);
      expect(find.text('2 · user'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'phone editor scrolls expanded help when the keyboard reduces the viewport',
    (tester) async {
      await launch(tester, const PresetEditorPage(kind: PresetKind.assistant));
      await tester.tap(find.text('占位符说明'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        key('add-prompt-entry'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(key('add-prompt-entry'));
      await tester.pumpAndSettle();
      expect(key('add-prompt-entry').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reset replaces saved content and the draft for only the edited builtin',
    (tester) async {
      final assistant = Preset.builtIn(PresetKind.assistant).copyWith(
        entries: const [
          TextPromptEntry(id: 'a', name: '助手修改', content: '助手自定义'),
        ],
      );
      final roleplay = Preset.builtIn(PresetKind.roleplay).copyWith(
        entries: const [
          TextPromptEntry(id: 'r', name: '角色修改', content: '角色自定义'),
        ],
      );
      await tester.runAsync(() async {
        final notifier = container.read(presetsProvider.notifier);
        await notifier.save(assistant);
        await notifier.save(roleplay);
      });
      await launch(tester, const SettingsPage());
      await tester.tap(key('edit-preset-roleplay'));
      await tester.pumpAndSettle();
      expect(find.text('角色修改'), findsOneWidget);
      await tester.tap(key('add-prompt-entry'));
      await tester.pumpAndSettle();
      await tester.enterText(key('entry-name'), '未保存条目');
      await tester.tap(key('save-entry'));
      await tester.pumpAndSettle();
      await tester.tap(key('reset-preset'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('未保存条目'), findsOneWidget);
      await tester.tap(key('reset-preset'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重置'));
      await waitFor(tester, () => find.text('角色定义').evaluate().isNotEmpty);
      expect(find.text('未保存条目'), findsNothing);
      expect(find.text('角色修改'), findsNothing);
      final saved =
          (await tester.runAsync(
            () async => (await container.read(
              presetRepositoryProvider.future,
            )).get(PresetKind.roleplay),
          ))!;
      expect(saved.toJson(), Preset.builtIn(PresetKind.roleplay).toJson());
      expect(
        container.read(presetsProvider).requireValue.items.first.toJson(),
        assistant.toJson(),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的修改？'), findsNothing);
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'drawer has no preset block and settings opens the builtin editor',
    (tester) async {
      await tester.runAsync(() => container.read(charactersProvider.future));
      await launch(tester, const HomePage());
      await tester.tap(find.byTooltip('打开导航菜单'));
      await tester.pumpAndSettle();
      expect(key('open-presets'), findsNothing);
      expect(find.text('预设'), findsNothing);
      await tester.tap(key('open-settings'));
      await tester.pumpAndSettle();
      await tester.tap(key('edit-preset-assistant'));
      await tester.pumpAndSettle();
      expect(find.byType(PresetEditorPage), findsOneWidget);
      expect(find.text('内置助手预设'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed reset retains the draft and can be retried', (
    tester,
  ) async {
    await launch(tester, const PresetEditorPage(kind: PresetKind.assistant));
    await tester.tap(key('add-prompt-entry'));
    await tester.pumpAndSettle();
    await tester.enterText(key('entry-name'), '保留草稿');
    await tester.tap(key('save-entry'));
    await tester.pumpAndSettle();
    repository.failSave = true;
    await tester.tap(key('reset-preset'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重置'));
    await waitFor(
      tester,
      () => find.textContaining('重置失败').evaluate().isNotEmpty,
    );
    expect(find.text('保留草稿'), findsOneWidget);
    repository.failSave = false;
    await tester.tap(key('reset-preset'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重置'));
    await waitFor(tester, () => find.text('保留草稿').evaluate().isEmpty);
    expect(find.textContaining('重置失败'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('corrupt builtin can be recovered from its settings editor', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await (await container.read(jsonFileStoreProvider.future)).write(
        'presets',
        'builtin_assistant',
        {'id': 'builtin_assistant', 'name': '坏预设'},
        schemaVersion: 99,
      );
      await container.read(presetsProvider.notifier).reload();
    });
    await launch(tester, const SettingsPage());
    await tester.tap(key('edit-preset-assistant'));
    await tester.pumpAndSettle();
    expect(find.textContaining('预设读取失败'), findsOneWidget);
    await tester.tap(key('reset-preset'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重置'));
    await waitFor(tester, () => find.text('角色定义').evaluate().isNotEmpty);
    expect(find.textContaining('预设读取失败'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
