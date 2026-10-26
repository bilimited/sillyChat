import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/models/comfy_workflow.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_settings_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_workflow_notifier.dart';
import 'package:flutter_example/silly-chat/pages/comfyui/comfy_settings_page.dart';
import 'package:flutter_example/silly-chat/pages/comfyui/comfy_workflow_editor_page.dart';
import 'package:flutter_example/silly-chat/repositories/comfy_workflow_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'comfy_test_support.dart';

class _Repository extends ComfyWorkflowRepository {
  _Repository(super.store, {super.builtins});
  bool failSave = false;
  @override
  Future<void> save(ComfyWorkflow entity) async {
    if (failSave) throw const FileSystemException('写入失败');
    await super.save(entity);
  }
}

void main() {
  late Directory directory;
  late ProviderContainer container;
  late _Repository repository;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-comfy-ui-');
    repository = _Repository(JsonFileStore(directory));
    container = ProviderContainer(
      overrides: [
        dataDirectoryProvider.overrideWith((ref) async => directory),
        comfyWorkflowRepositoryProvider.overrideWith((ref) async => repository),
      ],
    );
    await container.read(comfyWorkflowsProvider.future);
    await container.read(comfySettingsProvider.future);
  });
  tearDown(() async {
    container.dispose();
    await directory.delete(recursive: true);
  });

  Finder key(String value) => find.byKey(ValueKey(value));
  const workflowJson =
      '{"6":{"class_type":"CLIPTextEncode","inputs":{"text":"hello"}}}';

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

  Future<void> enter(WidgetTester tester, String field, String text) async {
    await tester.ensureVisible(key(field));
    await tester.enterText(key(field), text);
    await tester.pumpAndSettle();
  }

  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    final timer = Stopwatch()..start();
    while (timer.elapsed < const Duration(seconds: 10)) {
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

  testWidgets(
    'default workflow slots persist by type; builtins are read-only and stale selections remain explicit',
    (tester) async {
      final text = testComfyWorkflow();
      final edit = testComfyWorkflow(editing: true);
      final builtin = ComfyWorkflow.fromJson({
        ...text.toJson(),
        'id': ComfyWorkflow.defaultTextToImageId,
      });
      container.dispose();
      repository = _Repository(JsonFileStore(directory), builtins: [builtin]);
      container = ProviderContainer(
        overrides: [
          dataDirectoryProvider.overrideWith((ref) async => directory),
          comfyWorkflowRepositoryProvider.overrideWith(
            (ref) async => repository,
          ),
        ],
      );
      await tester.runAsync(() async {
        await repository.save(text);
        await repository.save(edit);
        await container.read(comfyWorkflowsProvider.future);
        await container.read(comfySettingsProvider.future);
      });
      await launch(tester, const ComfySettingsPage());
      for (final entry
          in {'textToImage': text.id, 'imageToImage': edit.id}.entries) {
        await tester.ensureVisible(key('comfy-default-${entry.key}'));
        tester
            .widget<DropdownButtonFormField<String>>(
              key('comfy-default-${entry.key}'),
            )
            .onChanged!(entry.value);
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(key('save-comfy-settings'));
      await tester.tap(key('save-comfy-settings'));
      await waitFor(
        tester,
        () =>
            container
                .read(comfySettingsProvider)
                .requireValue
                .textToImageWorkflowId ==
            text.id,
      );
      expect(
        container
            .read(comfySettingsProvider)
            .requireValue
            .imageToImageWorkflowId,
        edit.id,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('comfy-default-textToImage'));
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              key('comfy-default-textToImage'),
            )
            .initialValue,
        text.id,
      );
      await tester.scrollUntilVisible(
        key('comfy-workflow-${builtin.id}'),
        220,
        scrollable:
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
      );
      expect(
        find.descendant(
          of: key('comfy-workflow-${builtin.id}'),
          matching: find.byTooltip('删除工作流'),
        ),
        findsNothing,
      );
      expect(find.text('添加新版自带预设'), findsNothing);
      await tester.tap(key('comfy-workflow-${builtin.id}'));
      await tester.pumpAndSettle();
      expect(key('save-comfy-workflow'), findsNothing);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: key('comfy-workflow-name'),
                matching: find.byType(EditableText),
              ),
            )
            .readOnly,
        isTrue,
      );
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: key('comfy-workflow-bindings'),
                matching: find.byType(EditableText),
              ),
            )
            .readOnly,
        isTrue,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => container.read(comfyWorkflowsProvider.notifier).delete(text.id),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        key('comfy-default-textToImage'),
        -220,
        scrollable:
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
      );
      expect(find.text('当前预设不可用，请重新选择。'), findsOneWidget);
      expect(
        container
            .read(comfySettingsProvider)
            .requireValue
            .textToImageWorkflowId,
        text.id,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pixel slider is saved with settings and survives reopening without numeric entry',
    (tester) async {
      await launch(tester, const ComfySettingsPage());
      await tester.ensureVisible(key('comfy-max-pixels'));
      final slider = tester.widget<Slider>(key('comfy-max-pixels'));
      slider.onChanged!(18);
      await tester.pumpAndSettle();
      expect(find.textContaining('0.26 百万像素'), findsOneWidget);
      await tester.ensureVisible(key('save-comfy-settings'));
      await tester.tap(key('save-comfy-settings'));
      await waitFor(
        tester,
        () =>
            container.read(comfySettingsProvider).requireValue.maxImagePixels ==
            512 * 512,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('comfy-max-pixels'));
      expect(
        tester.widget<Slider>(key('comfy-max-pixels')).value,
        closeTo(18, 0.0001),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow screen saves URL, creates, edits and deletes a workflow',
    (tester) async {
      await launch(tester, const ComfySettingsPage());
      await enter(tester, 'comfy-base-url', 'http://localhost:8188/');
      await tester.ensureVisible(key('save-comfy-settings'));
      await tester.tap(key('save-comfy-settings'));
      await waitFor(
        tester,
        () =>
            container.read(comfySettingsProvider).requireValue.baseUrl ==
            'http://localhost:8188',
      );
      await tester.tap(key('create-comfy-workflow'));
      await tester.pumpAndSettle();
      await enter(tester, 'comfy-workflow-name', '风景');
      await enter(tester, 'comfy-workflow-json', workflowJson);
      await tester.tap(key('save-comfy-workflow'));
      await waitFor(
        tester,
        () => find.byType(ComfyWorkflowEditorPage).evaluate().isEmpty,
      );
      final workflow =
          container.read(comfyWorkflowsProvider).requireValue.items.single;
      await tester.ensureVisible(key('comfy-workflow-${workflow.id}'));
      await tester.tap(key('comfy-workflow-${workflow.id}'));
      await tester.pumpAndSettle();
      await enter(tester, 'comfy-workflow-name', '新名称');
      await tester.tap(key('comfy-workflow-type'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('图生图').last);
      await tester.pumpAndSettle();
      await tester.tap(key('save-comfy-workflow'));
      await waitFor(
        tester,
        () => find.byType(ComfyWorkflowEditorPage).evaluate().isEmpty,
      );
      expect(
        container.read(comfyWorkflowsProvider).requireValue.items.single.type,
        ComfyWorkflowType.imageToImage,
      );
      await tester.ensureVisible(find.byTooltip('删除工作流'));
      await tester.tap(find.byTooltip('删除工作流'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await waitFor(
        tester,
        () => container.read(comfyWorkflowsProvider).requireValue.items.isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('invalid JSON and failed save retain draft; retry succeeds', (
    tester,
  ) async {
    await launch(tester, const ComfyWorkflowEditorPage());
    await enter(tester, 'comfy-workflow-name', '草稿');
    await enter(tester, 'comfy-workflow-json', '[]');
    await tester.tap(key('save-comfy-workflow'));
    await tester.pumpAndSettle();
    expect(find.text('工作流 JSON 必须是对象'), findsOneWidget);
    expect(container.read(comfyWorkflowsProvider).requireValue.items, isEmpty);
    await enter(tester, 'comfy-workflow-json', workflowJson);
    repository.failSave = true;
    await tester.tap(key('save-comfy-workflow'));
    await waitFor(
      tester,
      () => find.text('保存失败，请重试。当前输入已保留。').evaluate().isNotEmpty,
    );
    expect(find.text('保存失败，请重试。当前输入已保留。'), findsOneWidget);
    expect(
      tester.widget<TextFormField>(key('comfy-workflow-json')).controller!.text,
      workflowJson,
    );
    repository.failSave = false;
    await tester.tap(key('save-comfy-workflow'));
    await waitFor(
      tester,
      () => find.byType(ComfyWorkflowEditorPage).evaluate().isEmpty,
    );
    expect(
      container.read(comfyWorkflowsProvider).requireValue.items.single.workflow,
      jsonDecode(workflowJson),
    );
  });

  testWidgets(
    'discarding a new workflow creates no file; URL draft also asks before leaving',
    (tester) async {
      await launch(tester, const ComfySettingsPage());
      await tester.tap(key('create-comfy-workflow'));
      await tester.pumpAndSettle();
      await enter(tester, 'comfy-workflow-name', '未保存');
      await tester.tap(find.byType(BackButton).last);
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的修改？'), findsOneWidget);
      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      expect(
        container.read(comfyWorkflowsProvider).requireValue.items,
        isEmpty,
      );
      expect(
        await tester.runAsync(
          () => repository.list().then((value) => value.items.isEmpty),
        ),
        isTrue,
      );
      await enter(tester, 'comfy-base-url', 'https://example.com/comfy');
      await tester.tap(find.byType(BackButton).last);
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的 ComfyUI 设置？'), findsOneWidget);
      await tester.tap(find.text('继续编辑'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(key('comfy-base-url')).controller!.text,
        'https://example.com/comfy',
      );
      expect(container.read(comfySettingsProvider).requireValue.baseUrl, '');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'binding editor rejects missing nodes and persists corrected dictionary',
    (tester) async {
      final preset = testComfyWorkflow();
      await launch(tester, const ComfyWorkflowEditorPage());
      await enter(tester, 'comfy-workflow-name', '可执行');
      await enter(tester, 'comfy-workflow-json', jsonEncode(preset.workflow));
      await enter(
        tester,
        'comfy-workflow-bindings',
        jsonEncode({
          ...preset.bindings,
          'prompt': {'nodeId': 'missing', 'input': 'prompt'},
        }),
      );
      await tester.tap(key('save-comfy-workflow'));
      await tester.pumpAndSettle();
      expect(find.text('绑定节点不存在：missing'), findsOneWidget);
      expect(
        container.read(comfyWorkflowsProvider).requireValue.items,
        isEmpty,
      );
      await enter(
        tester,
        'comfy-workflow-bindings',
        jsonEncode(preset.bindings),
      );
      await tester.tap(key('save-comfy-workflow'));
      await waitFor(
        tester,
        () => find.byType(ComfyWorkflowEditorPage).evaluate().isEmpty,
      );
      expect(
        container
            .read(comfyWorkflowsProvider)
            .requireValue
            .items
            .single
            .bindings,
        preset.bindings,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
