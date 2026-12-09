import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_example/silly-chat/models/shortcut.dart';
import 'package:flutter_example/silly-chat/widgets/input_autocomplete.dart';
import 'package:flutter_example/silly-chat/widgets/shortcut_input.dart';

class _Alpha {
  const _Alpha(this.value);
  final String value;
}

class _Beta {
  const _Beta(this.value);
  final String value;
}

void main() {
  testWidgets('多个触发器按顺序命中，并把选择交给对应触发器', (tester) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    String? selected;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: InputAutocomplete(
                controller: controller,
                focusNode: focus,
                triggers: <InputTrigger>[
                  InputTrigger.of<_Alpha>(
                    queryFor:
                        (value) =>
                            value.text.startsWith('#')
                                ? value.text.substring(1)
                                : null,
                    optionsFor: (_) => const [_Alpha('alpha 选项')],
                    optionBuilder: (_, option) => Text(option.value),
                    onSelected: (_) => selected = 'alpha',
                  ),
                  InputTrigger.of<_Beta>(
                    queryFor:
                        (value) =>
                            value.text.startsWith('/')
                                ? value.text.substring(1)
                                : null,
                    optionsFor: (_) => const [_Beta('beta 选项')],
                    optionBuilder: (_, option) => Text(option.value),
                    onSelected: (_) {
                      selected = 'beta';
                      // 插入内容本身以触发符号开头，菜单也不应重新打开。
                      controller.text = '/插入内容';
                    },
                  ),
                ],
                child: TextField(controller: controller, focusNode: focus),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '/');
    await tester.pumpAndSettle();
    expect(find.text('beta 选项'), findsOneWidget);
    expect(find.text('alpha 选项'), findsNothing);

    await tester.tap(find.text('beta 选项'));
    await tester.pumpAndSettle();
    expect(selected, 'beta');
    expect(find.text('beta 选项'), findsNothing);
    expect(controller.text, '/插入内容');
  });

  testWidgets('删掉唯一的 / 后不崩溃，候选只显示内容', (tester) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    var selected = '';
    final shortcuts = [Shortcut(id: 'a', content: '## 标题\n请翻译成英文')];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: InputAutocomplete(
                controller: controller,
                focusNode: focus,
                triggers: <InputTrigger>[
                  InputTrigger.of<Shortcut>(
                    queryFor: shortcutQuery,
                    optionsFor: (_) => shortcuts,
                    optionBuilder: (_, shortcut) => Text(shortcut.content),
                    onSelected: (shortcut) => selected = shortcut.content,
                  ),
                ],
                child: TextField(controller: controller, focusNode: focus),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '/');
    await tester.pumpAndSettle();
    expect(find.text('## 标题\n请翻译成英文'), findsOneWidget);
    expect(find.text('标题'), findsNothing);

    // 回归：空文本的 cursor 为 0，此前会触发 RangeError 并打断整页。
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.text('## 标题\n请翻译成英文'), findsNothing);
    expect(tester.takeException(), isNull);
    expect(selected, '');
  });
}
