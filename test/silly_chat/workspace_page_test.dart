import 'dart:io';
import 'attachment_test_support.dart';
import 'package:flutter_example/silly-chat/widgets/workspace_image.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/notifiers/workspace_notifier.dart';
import 'package:flutter_example/silly-chat/pages/workspace/workspace_editor_page.dart';
import 'package:flutter_example/silly-chat/pages/workspace/workspace_page.dart';
import 'package:flutter_example/silly-chat/repositories/workspace_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/storage/workspace_file_store.dart';
import 'package:flutter_example/silly-chat/storage/workspace_file_transfer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Transfer extends WorkspaceFileTransfer {
  Uint8List? downloaded;
  @override
  Future<({String name, Uint8List bytes})?> pick() async => (
    name: 'picture.bin',
    bytes: Uint8List.fromList([0, 255, 23]),
  );
  @override
  Future<bool> save(
    String name,
    Uint8List bytes, {
    required Directory dataDirectory,
  }) async {
    downloaded = bytes;
    return true;
  }
}

void main() {
  late Directory directory;
  late WorkspaceRepository repository;
  late ProviderContainer container;
  late _Transfer transfer;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-workspace-ui-');
    repository = WorkspaceRepository(WorkspaceFileStore(directory));
    transfer = _Transfer();
    container = ProviderContainer(
      overrides: [
        dataDirectoryProvider.overrideWith((ref) async => directory),
        workspaceRepositoryProvider.overrideWith((ref) async => repository),
        workspaceFileTransferProvider.overrideWithValue(transfer),
      ],
      retry: (_, __) => null,
    );
  });
  tearDown(() async {
    container.dispose();
    await directory.delete(recursive: true);
  });

  Future<void> settleIo(WidgetTester tester, bool Function() done) async {
    final stopwatch = Stopwatch()..start();
    while (stopwatch.elapsed < const Duration(seconds: 10)) {
      await tester.pump(const Duration(milliseconds: 20));
      if (done() && find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        await tester.pumpAndSettle();
        return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    fail('文件操作没有完成');
  }

  Future<void> launch(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: WorkspacePage()),
      ),
    );
    await settleIo(
      tester,
      () => container.read(workspaceDirectoryProvider('.')).hasValue,
    );
  }

  Future<void> openFile(WidgetTester tester, String name) async {
    await tester.tap(find.byKey(ValueKey(name)));
    await settleIo(
      tester,
      () =>
          find
              .byKey(const ValueKey('workspace-text-editor'))
              .evaluate()
              .isNotEmpty,
    );
  }

  testWidgets(
    'phone multiselect copies across directories and confirms batch deletion',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        await repository.saveText('a.md', 'A');
        await repository.saveText('b.md', 'B');
        await repository.createDirectory('目标');
      });
      await launch(tester);
      await tester.longPress(find.byKey(const ValueKey('a.md')));
      await tester.pumpAndSettle();
      expect(find.text('已选择 1 项'), findsOneWidget);
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('剪切'), findsOneWidget);
      expect(find.text('粘贴'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('b.md')));
      await tester.pumpAndSettle();
      expect(find.text('已选择 2 项'), findsOneWidget);
      expect(find.byType(WorkspaceEditorPage), findsNothing);
      await tester.tap(find.text('复制'));
      await settleIo(tester, () {
        final listing = container.read(workspaceDirectoryProvider('.'));
        return listing.hasValue && !listing.isLoading;
      });
      expect(container.read(workspaceProvider.notifier).clipboard!.paths, [
        'a.md',
        'b.md',
      ]);
      await tester.tap(find.byKey(const ValueKey('目标')));
      await settleIo(
        tester,
        () => container.read(workspaceDirectoryProvider('目标')).hasValue,
      );
      await tester.tap(find.text('粘贴'));
      await settleIo(
        tester,
        () =>
            container
                .read(workspaceDirectoryProvider('目标'))
                .asData
                ?.value
                .entries
                .length ==
            2,
      );
      expect(find.byKey(const ValueKey('目标/a.md')), findsOneWidget);
      await tester.tap(find.byTooltip('列表显示'));
      await tester.pumpAndSettle();
      await tester.longPress(find.byKey(const ValueKey('目标/a.md')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('目标/b.md')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('删除选中的 2 项？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('已选择 2 项'), findsOneWidget);
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await settleIo(
        tester,
        () =>
            container
                .read(workspaceDirectoryProvider('目标'))
                .asData
                ?.value
                .entries
                .isEmpty ==
            true,
      );
      expect(find.byTooltip('退出多选'), findsNothing);
      await tester.runAsync(() async {
        expect((await repository.readText('a.md')).text, 'A');
        expect((await repository.readText('b.md')).text, 'B');
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cut clipboard survives page recreation and moves only on paste',
    (tester) async {
      await tester.runAsync(() async {
        await repository.saveText('a.md', 'A');
        await repository.createDirectory('目标');
      });
      await launch(tester);
      await tester.longPress(find.byKey(const ValueKey('a.md')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('退出多选'));
      await tester.pumpAndSettle();
      expect(container.read(workspaceProvider.notifier).clipboard, isNull);
      await tester.longPress(find.byKey(const ValueKey('a.md')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('剪切'));
      await settleIo(tester, () {
        final listing = container.read(workspaceDirectoryProvider('.'));
        return listing.hasValue && !listing.isLoading;
      });
      await tester.runAsync(
        () async => expect((await repository.readText('a.md')).text, 'A'),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await launch(tester);
      expect(find.text('待剪切 1 项'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('目标')));
      await settleIo(
        tester,
        () => container.read(workspaceDirectoryProvider('目标')).hasValue,
      );
      await tester.tap(find.text('粘贴'));
      await settleIo(
        tester,
        () =>
            container
                .read(workspaceDirectoryProvider('目标'))
                .asData
                ?.value
                .entries
                .length ==
            1,
      );
      expect(container.read(workspaceProvider.notifier).clipboard, isNull);
      await tester.runAsync(() async {
        expect((await repository.readText('目标/a.md')).text, 'A');
        await expectLater(
          repository.readText('a.md'),
          throwsA(isA<FileSystemException>()),
        );
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'create, edit and preview Markdown; unsaved navigation is guarded on a phone',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await launch(tester);
      await tester.tap(find.text('新建文件'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '小说.md');
      await tester.tap(find.text('确定'));
      await settleIo(
        tester,
        () =>
            find
                .byKey(const ValueKey('workspace-text-editor'))
                .evaluate()
                .isNotEmpty,
      );
      await tester.enterText(
        find.byKey(const ValueKey('workspace-text-editor')),
        '# 第一章\n正文',
      );
      await tester.tap(find.byTooltip('预览 Markdown'));
      await tester.pumpAndSettle();
      expect(find.text('第一章'), findsOneWidget);
      await tester.tap(find.byTooltip('保存'));
      await settleIo(tester, () => find.text('已保存').evaluate().isNotEmpty);
      expect(
        (await tester.runAsync(() => repository.readText('小说.md')))!.text,
        '# 第一章\n正文',
      );
      await tester.tap(find.byTooltip('编辑'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('workspace-text-editor')),
        '未保存草稿',
      );
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的修改？'), findsOneWidget);
      await tester.tap(find.text('继续编辑'));
      await tester.pumpAndSettle();
      expect(find.text('未保存草稿'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('放弃修改'));
      await settleIo(
        tester,
        () =>
            find.byType(WorkspaceEditorPage).evaluate().isEmpty &&
            !container.read(workspaceDirectoryProvider('.')).isLoading,
      );
      expect(find.byType(WorkspaceEditorPage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'conflicting saves keep local drafts and external bytes; reload requires confirmation',
    (tester) async {
      await tester.runAsync(() => repository.saveText('story.md', '原文'));
      await launch(tester);
      await openFile(tester, 'story.md');
      await tester.enterText(
        find.byKey(const ValueKey('workspace-text-editor')),
        '本地草稿',
      );
      await tester.pump();
      await tester.runAsync(
        () => File(
          '${directory.path}/workspace/story.md',
        ).writeAsString('其他来源的新版本'),
      );
      await tester.pump(const Duration(seconds: 3));
      await settleIo(
        tester,
        () => find.textContaining('其他位置修改').evaluate().isNotEmpty,
      );
      await tester.tap(find.byTooltip('保存'));
      await settleIo(
        tester,
        () => find.textContaining('保存失败').evaluate().isNotEmpty,
      );
      expect(find.text('本地草稿'), findsOneWidget);
      expect(
        (await tester.runAsync(() => repository.readText('story.md')))!.text,
        '其他来源的新版本',
      );
      await tester.tap(find.byTooltip('重新读取'));
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的修改？'), findsOneWidget);
      await tester.tap(find.text('放弃修改'));
      await settleIo(tester, () => find.text('其他来源的新版本').evaluate().isNotEmpty);
      expect(find.textContaining('保存失败'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'grid shows image thumbnails and opens a zoomable preview without text controls',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        await repository.upload('封面.PNG', testPng);
        await repository.saveText('正文.md', '正文');
      });
      await launch(tester);
      expect(find.byTooltip('列表显示'), findsOneWidget);
      await settleIo(
        tester,
        () => container.read(workspaceFileProvider('封面.PNG')).hasValue,
      );
      expect(find.byType(SliverGrid), findsOneWidget);
      expect(find.byType(WorkspaceImage), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('封面.PNG')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('workspace-image-preview')),
        findsOneWidget,
      );
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-text-editor')), findsNothing);
      expect(find.byTooltip('保存'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('列表显示'));
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid), findsNothing);
      await openFile(tester, '正文.md');
      expect(find.text('正文'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'user upload and download preserve binary bytes and expose unsupported files clearly',
    (tester) async {
      await launch(tester);
      await tester.tap(find.byTooltip('新建或上传'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('上传文件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await settleIo(
        tester,
        () => find.byKey(const ValueKey('picture.bin')).evaluate().isNotEmpty,
      );
      await tester.tap(find.byKey(const ValueKey('picture.bin')));
      await settleIo(
        tester,
        () => find.textContaining('暂时无法编辑').evaluate().isNotEmpty,
      );
      expect(find.textContaining('仅支持编辑 UTF-8'), findsOneWidget);
      await tester.tap(find.byTooltip('下载已保存的文件'));
      await settleIo(tester, () => transfer.downloaded != null);
      expect(transfer.downloaded, [0, 255, 23]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
