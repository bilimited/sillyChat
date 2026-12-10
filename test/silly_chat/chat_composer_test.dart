import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_example/silly-chat/widgets/chat_composer.dart';

void main() {
  testWidgets('输入框默认两行，附件入口在发送旁边', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatComposer(
            controller: controller,
            onSend: () {},
            onAddImages: () {},
            onAddWorkspaceFile: () {},
            modelButton: const Text('模型'),
          ),
        ),
      ),
    );

    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('chat-input')),
    );
    expect(field.minLines, 2);
    expect(find.byIcon(Icons.add_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('生成中发送按钮就地变成停止按钮', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    var stops = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatComposer(
            controller: controller,
            onSend: () {},
            busy: true,
            generating: true,
            onStop: () => stops++,
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('send-message')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('stop-reply')));
    expect(stops, 1);
  });
}
