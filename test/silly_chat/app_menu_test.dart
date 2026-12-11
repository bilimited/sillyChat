import 'package:flutter_example/silly-chat/widgets/app_menu.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 下拉菜单自绘了条目，勾选不关闭、动作项关闭这类行为不再由框架保证，
/// 用几条断言把它们固定住。
void main() {
  Future<void> pumpMenu(
    WidgetTester tester, {
    required List<AppMenuEntry> entries,
    bool settle = true,
  }) async {
    tester.view.physicalSize = const Size(420, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: AppMenu(
              triggerBuilder:
                  (context, menu) => IconButton(
                    onPressed: menu.toggle,
                    icon: const Icon(Icons.more_vert),
                  ),
              entries: entries,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.more_vert));
    if (settle) await tester.pumpAndSettle();
  }

  testWidgets('面板宽度固定且右边缘对齐触发按钮', (tester) async {
    await pumpMenu(tester, entries: [AppMenuItem('重命名', onTap: () {})]);

    final panel =
        find
            .ancestor(of: find.text('重命名'), matching: find.byType(Material))
            .first;
    final trigger = tester.getRect(find.byType(IconButton));
    expect(tester.getSize(panel).width, AppMenuMetrics.defaultWidth);
    expect(tester.getRect(panel).right, trigger.right);
    expect(tester.getRect(panel).top, greaterThan(trigger.bottom));
  });

  testWidgets('勾选条目不关闭面板', (tester) async {
    final toggled = <bool>[];
    await pumpMenu(
      tester,
      entries: [AppMenuCheck(label: '助手', value: true, onChanged: toggled.add)],
    );

    await tester.tap(find.text('助手'));
    await tester.pumpAndSettle();

    expect(toggled, [false]);
    expect(find.text('助手'), findsOneWidget);
  });

  testWidgets('动作条目触发回调并关闭面板', (tester) async {
    var taps = 0;
    await pumpMenu(tester, entries: [AppMenuItem('删除', onTap: () => taps++)]);

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(taps, 1);
    expect(find.text('删除'), findsNothing);
  });

  testWidgets('返回键先关面板而不是退出页面', (tester) async {
    await pumpMenu(tester, entries: [AppMenuItem('删除', onTap: () {})]);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('删除'), findsNothing);
    expect(find.byType(Scaffold), findsOneWidget);
  });

  testWidgets('展开时自上而下生长，不会先弹到按钮上方', (tester) async {
    await pumpMenu(
      tester,
      settle: false,
      entries: [for (var i = 0; i < 6; i++) AppMenuItem('条目 $i', onTap: () {})],
    );
    final trigger = tester.getRect(find.byType(IconButton));

    var lastHeight = 0.0;
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      final rect = tester.getRect(
        find
            .ancestor(of: find.text('条目 0'), matching: find.byType(Material))
            .first,
      );
      expect(
        rect.top,
        greaterThanOrEqualTo(trigger.bottom - 1),
        reason: '第 $frame 帧面板顶边弹到了按钮上方',
      );
      expect(rect.height, greaterThanOrEqualTo(lastHeight - 0.5));
      lastHeight = rect.height;
    }
    expect(lastHeight, greaterThan(0));
  });
}
