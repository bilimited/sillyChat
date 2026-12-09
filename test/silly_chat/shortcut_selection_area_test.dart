import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_example/silly-chat/widgets/shortcut_selection_area.dart';

void main() {
  testWidgets('选区菜单提供添加动作并回传选中文字', (tester) async {
    String? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShortcutSelectionArea(
            onAddShortcut: (text) => captured = text,
            child: const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Hello world'),
            ),
          ),
        ),
      ),
    );

    // 长按文字起始字符：长按正中会落在词间空格上，选不到可用的词。
    await tester.longPressAt(
      tester.getTopLeft(find.text('Hello world')) + const Offset(6, 8),
    );
    await tester.pumpAndSettle();
    expect(find.text('添加到快捷指令'), findsOneWidget);

    await tester.tap(find.text('添加到快捷指令'));
    await tester.pumpAndSettle();
    expect(captured, 'Hello');
  });
}
