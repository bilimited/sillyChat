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
}
