import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_example/silly-chat/models/appearance_settings.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/widgets/app_theme.dart';
import 'package:flutter_example/silly-chat/widgets/message_bubble.dart';

void main() {
  final longText = List.generate(
    12,
    (i) => '第 $i 行：这是一段用来撑长用户消息的正文。',
  ).join('\n');

  Widget host(Widget child) => MaterialApp(
    theme: buildAppTheme(Brightness.light, const AppearanceSettings()),
    home: Scaffold(body: Center(child: SizedBox(width: 360, child: child))),
  );

  Message message(String id, MessageSender sender, String content) => Message(
    id: id,
    sender: sender,
    content: content,
    createdAt: DateTime(2026),
  );

  double contentHeight(WidgetTester tester, String id) =>
      tester.getSize(find.byKey(ValueKey('message-content-$id'))).height;

  testWidgets('过长的用户消息收到 5 行，点展开后完整显示', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var selects = 0;
    await tester.pumpWidget(
      host(
        MessageBubble(
          message: message('m1', const UserSender(), longText),
          onSelect: () => selects++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('展开'), findsOneWidget);
    final collapsed = contentHeight(tester, 'm1');

    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();

    expect(find.text('收起'), findsOneWidget);
    // 展开按钮自己吃掉这次点击，不触发消息选中。
    expect(selects, 0);
    expect(contentHeight(tester, 'm1'), greaterThan(collapsed));
  });

  testWidgets('短用户消息不出现展开入口', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      host(
        MessageBubble(
          message: message('m2', const UserSender(), '你好，在吗'),
          onSelect: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('展开'), findsNothing);
  });

  testWidgets('AI 的长消息保持完整', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      host(
        MessageBubble(
          message: message('m3', const CharacterSender('c1'), longText),
          onSelect: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('展开'), findsNothing);
    expect(find.textContaining('第 11 行', findRichText: true), findsOneWidget);
  });
}
