import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/widgets/app_sidebar.dart';

/// 等待创作空间的目录读取完成，避免加载动画让 pumpAndSettle 一直等待。
Future<void> _settleIo(WidgetTester tester) async {
  for (var i = 0; i < 300; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      await tester.pumpAndSettle();
      return;
    }
  }
  fail('创作空间目录未加载完成');
}

void main() {
  testWidgets('侧边栏在聊天与创作空间分栏之间切换', (tester) async {
    final directory = await tester.runAsync(
      () => Directory.systemTemp.createTemp('silly-sidebar-'),
    );
    addTearDown(() => directory!.delete(recursive: true));
    await tester.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dataDirectoryProvider.overrideWith((ref) async => directory!),
        ],
        child: MaterialApp(
          home: Scaffold(
            drawer: AppSidebar(
              onNewChat: () {},
              onOpenCharacters: () {},
              history: ListView(
                children: const [
                  ListTile(title: Text('会话一')),
                  ListTile(title: Text('会话二')),
                ],
              ),
              onOpenGroups: () {},
              onOpenLorebooks: () {},
              onOpenWorkspace: () {},
              accountButton: const CircleAvatar(child: Text('A')),
            ),
            body: const SizedBox.expand(),
          ),
        ),
      ),
    );
    tester.firstState<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    await _settleIo(tester);

    // 默认停留在聊天分栏：导航入口与历史会话可用。
    expect(find.text('角色与助手'), findsOneWidget);
    expect(find.text('会话一'), findsOneWidget);
    expect(find.text('新聊天'), findsOneWidget);
    expect(find.byKey(const ValueKey('open-workspace')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('sidebar-tab-workspace')));
    await _settleIo(tester);

    // 创作空间分栏复用创作空间页面，不再显示聊天下拉入口与新聊天按钮。
    expect(find.text('角色与助手'), findsNothing);
    expect(find.text('新聊天'), findsNothing);
    expect(find.text('在这里开始创作'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sidebar-tab-chats')));
    await _settleIo(tester);
    expect(find.text('会话一'), findsOneWidget);
    expect(find.text('新聊天'), findsOneWidget);
  });

  testWidgets('侧边栏创作空间按树状展开文件夹', (tester) async {
    final directory = await tester.runAsync(
      () => Directory.systemTemp.createTemp('silly-tree-'),
    );
    addTearDown(() => directory!.delete(recursive: true));
    await tester.runAsync(() async {
      final nested = Directory('${directory!.path}/workspace/notes');
      await nested.create(recursive: true);
      await File('${nested.path}/第一章.md').writeAsString('# 第一章');
    });
    await tester.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dataDirectoryProvider.overrideWith((ref) async => directory!),
        ],
        child: MaterialApp(
          home: Scaffold(
            drawer: AppSidebar(
              onNewChat: () {},
              onOpenCharacters: () {},
              onOpenWorkspace: () {},
            ),
            body: const SizedBox.expand(),
          ),
        ),
      ),
    );
    tester.firstState<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    await _settleIo(tester);

    await tester.tap(find.byKey(const ValueKey('sidebar-tab-workspace')));
    await _settleIo(tester);

    // 顶部只剩“更多”；新建、复制、粘贴都在行尾下拉里。
    expect(find.byTooltip('更多'), findsOneWidget);
    expect(find.byTooltip('新建文件'), findsNothing);
    expect(find.byTooltip('新建文件夹'), findsNothing);
    expect(find.byTooltip('刷新'), findsNothing);
    expect(find.byTooltip('打开完整创作空间'), findsNothing);
    expect(find.byTooltip('网格显示'), findsNothing);

    // 折叠状态只显示文件夹行，展开后才出现子文件。
    final folder = find.byKey(const ValueKey('workspace-tree-notes'));
    expect(folder, findsOneWidget);
    expect(find.text('第一章.md'), findsNothing);

    // 文件夹行下拉：复制、剪切、粘贴与新建都作用在此文件夹。
    await tester.tap(
      find.descendant(of: folder, matching: find.byIcon(Icons.more_vert)),
    );
    await tester.pumpAndSettle();
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('粘贴到此文件夹'), findsOneWidget);
    expect(find.text('在此新建文件'), findsOneWidget);

    // 复制只更新剪贴板，不重读目录：立刻出现状态提示且没有加载动画。
    await tester.tap(find.text('复制'));
    await tester.pump();
    expect(find.text('已复制 1 项'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.tap(folder);
    await _settleIo(tester);
    expect(find.text('第一章.md'), findsOneWidget);

    // 文件行没有“粘贴到此文件夹”，但有下载。
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('workspace-tree-notes/第一章.md')),
        matching: find.byIcon(Icons.more_vert),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('下载'), findsOneWidget);
    expect(find.text('粘贴到此文件夹'), findsNothing);
  });
}
