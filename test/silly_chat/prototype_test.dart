import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_example/silly-chat/prototype/prototype_app.dart';

void main() {
  Future<void> openDrawer(WidgetTester tester) async {
    await tester.tap(find.byTooltip('打开侧边栏'));
    await tester.pumpAndSettle();
  }

  Future<void> showInDrawer(
    WidgetTester tester,
    Finder target, {
    bool assistant = false,
  }) async {
    await tester.scrollUntilVisible(
      target,
      220,
      scrollable: find.descendant(
        of: find.byKey(
          PageStorageKey(
            assistant ? 'assistant-history-scroll' : 'character-history-scroll',
          ),
        ),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('all modules push routes and back preserves the chat', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const SillyChatPrototypeApp());

    for (final (name, title) in [
      ('chats', '聊天'),
      ('groups', '群聊'),
      ('characters', '角色'),
      ('worldBooks', '世界书'),
      ('settings', '设置'),
    ]) {
      await openDrawer(tester);
      await tester.tap(find.byKey(ValueKey('module-$name')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, title), findsOneWidget);
      expect(find.byTooltip('打开侧边栏'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, '林间'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'assistant groups show five sessions and can expand and collapse',
    (tester) async {
      await tester.pumpWidget(const SillyChatPrototypeApp());
      await openDrawer(tester);
      expect(find.byKey(const ValueKey('recent-lin')), findsOneWidget);
      expect(find.byKey(const ValueKey('recent-moon')), findsOneWidget);
      await showInDrawer(tester, find.byKey(const ValueKey('recent-summer')));
      expect(find.byKey(const ValueKey('recent-summer')), findsOneWidget);
      await tester.tap(find.widgetWithText(Tab, '助手'));
      await tester.pumpAndSettle();
      await showInDrawer(
        tester,
        find.byKey(const ValueKey('recent-assistant-4')),
        assistant: true,
      );
      expect(find.byKey(const ValueKey('recent-assistant-4')), findsOneWidget);
      expect(find.byKey(const ValueKey('recent-assistant-5')), findsNothing);
      final expand = find.byKey(const ValueKey('expand-通用助手'));
      await showInDrawer(tester, expand, assistant: true);
      await tester.tap(expand);
      await tester.pumpAndSettle();
      await showInDrawer(
        tester,
        find.byKey(const ValueKey('recent-assistant-6')),
        assistant: true,
      );
      expect(find.byKey(const ValueKey('recent-assistant-6')), findsOneWidget);
      await showInDrawer(tester, expand, assistant: true);
      await tester.tap(expand);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('recent-assistant-5')), findsNothing);
      await showInDrawer(
        tester,
        find.byKey(const ValueKey('recent-writing-0')),
        assistant: true,
      );
      expect(find.byKey(const ValueKey('recent-writing-0')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'history tabs support tapping and swiping and retain assistant expansion',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const SillyChatPrototypeApp());
      await openDrawer(tester);
      final tabs = find.byKey(const ValueKey('history-tabs'));
      final pages = find.byKey(const ValueKey('history-pages'));
      expect(tester.widget<TabBar>(tabs).controller!.index, 0);
      await tester.tap(find.widgetWithText(Tab, '助手'));
      await tester.pumpAndSettle();
      expect(tester.widget<TabBar>(tabs).controller!.index, 1);
      final expand = find.byKey(const ValueKey('expand-通用助手'));
      await showInDrawer(tester, expand, assistant: true);
      await tester.tap(expand);
      await tester.pumpAndSettle();
      await tester.drag(pages, const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<TabBar>(tabs).controller!.index, 0);
      expect(find.byKey(const ValueKey('recent-lin')), findsOneWidget);
      await tester.drag(pages, const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<TabBar>(tabs).controller!.index, 1);
      await showInDrawer(tester, expand, assistant: true);
      expect(
        find.descendant(of: expand, matching: find.text('收起')),
        findsOneWidget,
      );
      final chat = find.byKey(const ValueKey('recent-assistant-6'));
      await showInDrawer(tester, chat, assistant: true);
      await tester.tap(chat);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, '待办清单'), findsOneWidget);
      await openDrawer(tester);
      expect(tester.widget<TabBar>(tabs).controller!.index, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'sending updates recents; route selection preserves session drafts',
    (tester) async {
      await tester.pumpWidget(const SillyChatPrototypeApp());
      await tester.enterText(find.byType(TextField), '一条演示消息');
      await tester.tap(find.byTooltip('发送消息'));
      await tester.pumpAndSettle();
      expect(find.text('一条演示消息'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '林间的草稿');
      await openDrawer(tester);
      final lin = find.byKey(const ValueKey('recent-lin'));
      expect(
        find.descendant(of: lin, matching: find.textContaining('这是一条原型演示回复')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('recent-moon')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '',
      );
      await tester.enterText(find.byType(TextField), '月白的草稿');
      await openDrawer(tester);
      await tester.tap(find.byKey(const ValueKey('module-characters')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '林间'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, '林间'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '林间的草稿',
      );
      expect(find.text('一条演示消息'), findsOneWidget);
      await openDrawer(tester);
      await tester.tap(find.byKey(const ValueKey('recent-moon')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '月白的草稿',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('compact phone supports keyboard, drawer and dark theme', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(const SillyChatPrototypeApp());
    await tester.tap(find.byType(TextField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await openDrawer(tester);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('module-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byType(TextField))).brightness,
      Brightness.dark,
    );
    expect(tester.takeException(), isNull);
  });
}
