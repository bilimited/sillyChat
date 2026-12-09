import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_example/silly-chat/models/appearance_settings.dart';
import 'package:flutter_example/silly-chat/widgets/app_theme.dart';
import 'package:flutter_example/silly-chat/widgets/generated_ui/generated_ui_block.dart';
import 'package:flutter_example/silly-chat/widgets/markdown_document.dart';
import 'package:flutter_example/silly-chat/widgets/message_markdown.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
    theme: ThemeData(useMaterial3: true),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 320, child: child),
      ),
    ),
  );

  const card = '''
```ui
import core;
import ui;

widget root = UiCard(
  title: "本月预算",
  child: Column(
    mainAxisSize: "min",
    children: [
      UiRow(label: "餐饮", value: "¥1,240"),
      UiBar(label: "已用", value: 1240, total: 2000),
      UiTag(text: "注意", tone: "accent"),
    ],
  ),
);
```''';

  testWidgets('闭合的 ui 围栏渲染成界面，原文不再出现', (tester) async {
    await tester.pumpWidget(
      host(const MarkdownDocument(content: '前文\n\n$card\n\n后文')),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(GeneratedUiBlock), findsOneWidget);
    expect(find.text('本月预算'), findsOneWidget);
    expect(find.text('餐饮'), findsOneWidget);
    expect(find.text('¥1,240'), findsOneWidget);
    expect(find.text('注意'), findsOneWidget);
    // 围栏内容不再当代码显示，前后正文照常。
    expect(
      find.textContaining('widget root', findRichText: true),
      findsNothing,
    );
    expect(find.textContaining('前文', findRichText: true), findsOneWidget);
    expect(find.textContaining('后文', findRichText: true), findsOneWidget);
  });

  testWidgets('围栏没闭合时仍按代码块显示', (tester) async {
    await tester.pumpWidget(
      host(
        const MarkdownDocument(
          content:
              '写完给你看：\n\n```ui\nimport ui;\nwidget root = UiButton(label: "hi");',
          isStreaming: true,
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byType(GeneratedUiBlock), findsNothing);
    expect(
      find.textContaining('widget root', findRichText: true),
      findsWidgets,
    );
  });

  testWidgets('语法错误退回原文，不抛异常', (tester) async {
    await tester.pumpWidget(
      host(const MarkdownDocument(content: '```ui\nwidget root = (\n```')),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('界面描述无法解析，按原文显示'), findsOneWidget);
  });

  testWidgets('按钮事件带着参数抛给宿主', (tester) async {
    final actions = <GeneratedUiAction>[];
    await tester.pumpWidget(
      host(
        MarkdownDocument(
          onUiAction: actions.add,
          content: '''
```ui
import ui;

widget root = UiCard(
  title: "选一个方向",
  child: UiButton(
    label: "更克制",
    kind: "primary",
    onPressed: event 'ui.action' { kind: "reply", text: "更克制一点" },
  ),
);
```''',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('更克制'));
    await tester.pumpAndSettle();

    expect(actions, hasLength(1));
    expect(actions.single.kind, 'reply');
    expect(actions.single.data['text'], '更克制一点');
  });

  testWidgets('消息正文里按钮仍可点（选中区不吞点击）', (tester) async {
    final actions = <GeneratedUiAction>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light, const AppearanceSettings()),
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: MessageMarkdown(
              onUiAction: actions.add,
              content: '''
```ui
import ui;

widget root = UiCard(
  child: UiButton(
    label: "重来一次",
    onPressed: event 'ui.action' { kind: "reply", text: "重来一次" },
  ),
);
```''',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('重来一次'));
    await tester.pumpAndSettle();

    expect(actions.single.data['text'], '重来一次');
  });

  testWidgets('组件被塞进 Row 时退化成竖排，不抛异常', (tester) async {
    await tester.pumpWidget(
      host(
        const MarkdownDocument(
          content: '''
```ui
import core;
import ui;

widget root = UiCard(
  child: Row(
    children: [
      UiRow(label: "标签", value: "值"),
      UiBar(label: "进度", value: 30),
    ],
  ),
);
```''',
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 无界宽度里放 flex 会断言，进而把选中区一起带崩，所以这里要求零异常。
    expect(tester.takeException(), isNull);
    expect(find.text('标签'), findsOneWidget);
    expect(find.text('值'), findsOneWidget);
  });

  testWidgets('用了目录外的组件时退回原文，不留半截界面', (tester) async {
    await tester.pumpWidget(
      host(
        const MarkdownDocument(
          content:
              '```ui\nimport core;\nimport ui;\n'
              'widget root = UiCard(child: ListView(children: []));\n```',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('这个界面用了消息里不支持的组件，按原文显示'), findsOneWidget);
  });
}
