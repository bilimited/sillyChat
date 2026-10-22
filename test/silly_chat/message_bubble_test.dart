import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/widgets/character_avatar.dart';
import 'package:flutter_example/silly-chat/widgets/message_bubble.dart';
import 'package:flutter_example/silly-chat/widgets/message_markdown.dart';
import 'package:flutter_example/silly-chat/widgets/message_presentation.dart';
import 'package:flutter_example/silly-chat/widgets/message_toolbar.dart';
import 'package:flutter_example/silly-chat/widgets/message_toolbar_anchor.dart';
import 'package:flutter_test/flutter_test.dart';

final _time = DateTime.utc(2026, 10, 22);
final _character = RoleplayCharacter(id: 'role', name: '月白');

Message _message(String content) => Message(
  id: 'm',
  sender: const CharacterSender('role'),
  createdAt: _time,
  versions: [MessageVersion(id: 'v', content: content, createdAt: _time)],
  activeVersionId: 'v',
);

Widget _toolbar(VoidCallback copy) => MessageToolbar(
  onCopy: copy,
  onEdit: () {},
  onDelete: () {},
  onRetry: () {},
  versionIndex: 0,
  versionCount: 2,
  onNextVersion: () {},
);

Future<void> _surface(WidgetTester tester, {double width = 400}) async {
  await tester.binding.setSurfaceSize(Size(width, 600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

void main() {
  testWidgets('identity visibility and plain style keep the chosen direction', (
    tester,
  ) async {
    await _surface(tester);
    final message = _message('短消息');
    var grouped = false;
    var avatars = true;
    var names = true;
    var selected = false;
    var side = MessageSide.incoming;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return ListView(
                children: [
                  MessageBubble(
                    message: message,
                    selected: selected,
                    presentation: MessagePresentation(
                      name: _character.name,
                      character: _character,
                      side: side,
                      bodyStyle: MessageBodyStyle.plain,
                      grouped: grouped,
                      showAvatar: avatars,
                      showName: names,
                    ),
                    toolbar: _toolbar(() {}),
                    onSelect: () => update(() => selected = !selected),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    final content = find.byKey(const ValueKey('message-content-m'));
    final initial = tester.getRect(content);
    final avatar = tester.getRect(find.byType(CharacterAvatar));
    expect(avatar.right, lessThan(initial.left));
    update(() => grouped = true);
    await tester.pump();
    expect(find.text(_character.name), findsNothing);
    expect(find.byType(CharacterAvatar), findsNothing);
    expect(tester.getRect(content).left, initial.left);
    update(() {
      grouped = false;
      avatars = false;
      names = false;
    });
    await tester.pump();
    expect(tester.getRect(content).left, lessThan(initial.left));
    update(() {
      avatars = true;
      side = MessageSide.outgoing;
    });
    await tester.pump();
    expect(
      tester.getRect(find.byType(CharacterAvatar)).left,
      greaterThan(tester.getRect(content).right),
    );
    final beforeSelection = tester.getSize(find.byType(MessageBubble));
    await tester.tap(content);
    await tester.pumpAndSettle();
    final afterSelection = tester.getSize(find.byType(MessageBubble));
    expect(afterSelection.width, beforeSelection.width);
    expect(afterSelection.height, beforeSelection.height + 24);
    final decoration =
        tester.widget<Container>(content).decoration as BoxDecoration;
    expect(decoration.color, isNull);
    expect(decoration.border, isNull);
    final markdown = tester.widget<MessageMarkdown>(
      find.byType(MessageMarkdown),
    );
    expect(
      markdown.style!.color,
      Theme.of(tester.element(content)).colorScheme.onSurface,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'toolbar aligns with the body edge with visible, grouped and hidden avatars',
    (tester) async {
      await _surface(tester);
      final content = find.byKey(const ValueKey('message-content-m'));
      for (final style in MessageBodyStyle.values) {
        for (final side in MessageSide.values) {
          for (final (avatars, grouped) in [
            (true, false),
            (true, true),
            (false, false),
          ]) {
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: ListView(
                    children: [
                      MessageBubble(
                        message: _message('短消息'),
                        selected: true,
                        onSelect: () {},
                        presentation: MessagePresentation(
                          name: _character.name,
                          character: _character,
                          side: side,
                          bodyStyle: style,
                          showAvatar: avatars,
                          grouped: grouped,
                        ),
                        toolbar: _toolbar(() {}),
                      ),
                    ],
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final tools = tester.getRect(find.byType(MessageToolbar));
            final body = tester.getRect(content);
            final frame = tester.getRect(find.byType(MessageBubble));
            if (side == MessageSide.incoming) {
              expect(tools.left, body.left);
              expect(tools.left - frame.left, avatars ? 42 : 0);
            } else {
              expect(tools.right, body.right);
              expect(frame.right - tools.right, avatars ? 42 : 0);
            }
            final decoration =
                tester.widget<Container>(content).decoration as BoxDecoration;
            expect(decoration.border, isNull);
            expect(tester.takeException(), isNull);
          }
        }
      }
    },
  );

  testWidgets(
    'markdown links and mouse text selection do not toggle message tools',
    (tester) async {
      await _surface(tester);
      var selections = 0;
      String? link;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                MessageBubble(
                  message: _message('[官网](https://example.com)\n\n可以选择的消息正文'),
                  character: _character,
                  onSelect: () => selections++,
                  onTapLink: (href) => link = href,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('官网', findRichText: true));
      await tester.pump();
      expect(link, 'https://example.com');
      expect(selections, 0);
      final text = tester.getRect(find.text('可以选择的消息正文', findRichText: true));
      final mouse = await tester.startGesture(
        text.centerLeft + const Offset(4, 0),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(100, 0));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(selections, 0);
      expect(find.byType(SelectionArea), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow markdown handles code, tables, scaling and partial streaming text',
    (tester) async {
      await _surface(tester, width: 280);
      const content =
          '# 标题\n\n- **粗体**\n- *强调*\n\n> 引用\n\n'
          '```dart\nfinal longLine = "abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuvwxyz";\n```\n\n'
          '| 第一列非常长的表头 | 第二列非常长的表头 | 第三列 |\n'
          '| --- | --- | --- |\n| 内容 | 内容 | 内容 |\n';
      for (final brightness in Brightness.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Builder(
              builder:
                  (context) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: const TextScaler.linear(1.8)),
                    child: Scaffold(
                      body: ListView(
                        children: [
                          MessageBubble(
                            message: _message(content),
                            character: _character,
                            onSelect: () {},
                          ),
                        ],
                      ),
                    ),
                  ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Table), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is SingleChildScrollView &&
                widget.scrollDirection == Axis.horizontal,
          ),
          findsNWidgets(2),
        );
        expect(
          tester.getRect(find.byKey(const ValueKey('message-content-m'))).right,
          lessThanOrEqualTo(280),
        );
        expect(tester.takeException(), isNull);
      }
      for (final partial in [
        '```dart\nfinal a =',
        '```dart\nfinal a = 1;\n```\n\n**完成**',
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListView(
                children: [
                  MessageBubble(message: _message(partial), onSelect: () {}),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    },
  );

  for (final reverse in [false, true]) {
    testWidgets(
      'floating toolbar sticks, remains clickable and hides offscreen (reverse: $reverse)',
      (tester) async {
        await _surface(tester, width: 280);
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        var copied = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(title: const Text('聊天')),
              body: Column(
                children: [
                  Expanded(
                    child: ListView(
                      key: const ValueKey('viewport'),
                      controller: scroll,
                      reverse: reverse,
                      children: [
                        MessageBubble(
                          message: _message(
                            List.generate(45, (i) => '第 $i 段正文').join('\n\n'),
                          ),
                          character: _character,
                          selected: true,
                          onSelect: () {},
                          toolbar: _toolbar(() => copied++),
                        ),
                        const SizedBox(height: 1000),
                      ],
                    ),
                  ),
                  const SizedBox(height: 90, child: Center(child: Text('输入区'))),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (final pixels in [0.0, 180.0, 400.0]) {
          scroll.jumpTo(pixels);
          await tester.pump();
          final toolbar = tester.getRect(find.byType(MessageToolbar));
          final viewport = tester.getRect(
            find.byKey(const ValueKey('viewport')),
          );
          expect(toolbar.left, greaterThanOrEqualTo(viewport.left));
          expect(toolbar.right, lessThanOrEqualTo(viewport.right));
          expect(toolbar.top, greaterThanOrEqualTo(viewport.top));
          expect(toolbar.bottom, lessThanOrEqualTo(viewport.bottom));
          await tester.tap(find.byTooltip('复制消息'));
          await tester.pump();
        }
        expect(copied, 3);
        // 继续滚动到消息离开视口，浮层不再命中或暴露语义。
        scroll.jumpTo(scroll.position.maxScrollExtent);
        await tester.pump();
        expect(find.byTooltip('复制消息').hitTestable(), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const MaterialApp(home: SizedBox()));
        await tester.pumpAndSettle();
        expect(find.byType(MessageToolbar), findsNothing);
      },
    );
  }

  testWidgets(
    'short bubbles reserve 24px and dock a full width toolbar at the bottom',
    (tester) async {
      await _surface(tester);
      final selected = ValueNotifier(false);
      addTearDown(selected.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: selected,
              builder:
                  (context, value, _) => ListView(
                    children: [
                      const SizedBox(height: 100),
                      MessageBubble(
                        message: _message('好'),
                        character: _character,
                        selected: value,
                        onSelect: () => selected.value = !selected.value,
                        toolbar: _toolbar(() {}),
                      ),
                      const SizedBox(key: ValueKey('next'), height: 40),
                    ],
                  ),
            ),
          ),
        ),
      );
      final before = tester.getRect(find.byKey(const ValueKey('next')));
      await tester.tap(find.byKey(const ValueKey('message-content-m')));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(const ValueKey('next'))),
        before.shift(const Offset(0, 24)),
      );
      final toolbar = tester.getRect(find.byType(MessageToolbar));
      final frame = tester.getRect(find.byType(MessageToolbarAnchor));
      expect(toolbar.bottom, frame.bottom);
      expect(toolbar.left, frame.left);
      expect(
        toolbar.left,
        tester.getRect(find.byKey(const ValueKey('message-content-m'))).left,
      );
      expect(
        toolbar.width,
        greaterThan(
          tester.getSize(find.byKey(const ValueKey('message-content-m'))).width,
        ),
      );
      selected.value = false;
      await tester.pump();
      // 淡出动画期间立即停止接收点击。
      expect(find.byTooltip('复制消息').hitTestable(), findsNothing);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(const ValueKey('next'))), before);
      expect(
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
        0,
      );
    },
  );

  testWidgets(
    'bottom edge keeps short messages bottom docked when the keyboard resizes',
    (tester) async {
      await _surface(tester, width: 320);
      final keyboard = ValueNotifier(0.0);
      addTearDown(keyboard.dispose);
      var copied = 0;
      await tester.pumpWidget(
        ValueListenableBuilder(
          valueListenable: keyboard,
          builder:
              (context, inset, _) => MaterialApp(
                builder:
                    (context, child) => MediaQuery(
                      data: MediaQuery.of(
                        context,
                      ).copyWith(viewInsets: EdgeInsets.only(bottom: inset)),
                      child: child!,
                    ),
                home: Scaffold(
                  appBar: AppBar(title: const Text('聊天')),
                  body: Column(
                    children: [
                      Expanded(
                        child: ListView(
                          key: const ValueKey('viewport'),
                          reverse: true,
                          children: [
                            MessageBubble(
                              message: _message('短消息'),
                              character: _character,
                              selected: true,
                              onSelect: () {},
                              toolbar: _toolbar(() => copied++),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 80),
                    ],
                  ),
                ),
              ),
        ),
      );
      for (final inset in [0.0, 220.0, 0.0]) {
        keyboard.value = inset;
        await tester.pumpAndSettle();
        final toolbar = tester.getRect(find.byType(MessageToolbar));
        final frame = tester.getRect(find.byType(MessageToolbarAnchor));
        final viewport = tester.getRect(find.byKey(const ValueKey('viewport')));
        // 对齐底边而非翻到上方；窄屏换行后的工具栏可以高于短正文。
        expect(toolbar.bottom, frame.bottom);
        expect(toolbar.bottom, lessThanOrEqualTo(viewport.bottom));
        expect(toolbar.top, greaterThanOrEqualTo(viewport.top));
        expect(toolbar.right, lessThanOrEqualTo(viewport.right));
        await tester.tap(find.byTooltip('复制消息'));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
      expect(copied, 3);
    },
  );

  testWidgets(
    'outgoing toolbar stops moving at its host top and leaves with the message',
    (tester) async {
      await _surface(tester);
      final scroll = ScrollController(initialScrollOffset: 300);
      addTearDown(scroll.dispose);
      var copied = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 280,
                height: 200,
                child: ListView(
                  key: const ValueKey('viewport'),
                  controller: scroll,
                  children: [
                    const SizedBox(height: 400),
                    MessageToolbarAnchor(
                      visible: true,
                      side: MessageSide.outgoing,
                      toolbar: SizedBox(
                        key: const ValueKey('tools'),
                        width: 80,
                        height: 40,
                        child: TextButton(
                          onPressed: () => copied++,
                          child: const Text('操作'),
                        ),
                      ),
                      child: const SizedBox(height: 96, width: double.infinity),
                    ),
                    const SizedBox(height: 400),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final viewport = tester.getRect(find.byKey(const ValueKey('viewport')));
      for (final pixels in [300.0, 260.0, 240.0]) {
        scroll.jumpTo(pixels);
        await tester.pump();
        final tools = tester.getRect(find.byKey(const ValueKey('tools')));
        final host = tester.getRect(find.byType(MessageToolbarAnchor));
        expect(tools.bottom, viewport.bottom);
        expect(tools.top, greaterThanOrEqualTo(host.top));
        expect(tools.right, host.right);
        await tester.tap(find.text('操作'));
        await tester.pump();
      }
      expect(copied, 3);
      // 宿主继续向下离开时，工具栏不能越过宿主顶部而单独留在视口。
      scroll.jumpTo(220);
      await tester.pump();
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('tools'))).dy,
        tester.getTopLeft(find.byType(MessageToolbarAnchor)).dy,
      );
      scroll.jumpTo(200);
      await tester.pump();
      expect(find.text('操作').hitTestable(), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'special content slot shares the outer toolbar without normal identity layout',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                MessageBubble(
                  message: _message('原始正文'),
                  character: _character,
                  selected: true,
                  onSelect: () {},
                  toolbar: _toolbar(() {}),
                  child: const MessageMarkdown(content: '> 特殊正文'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('特殊正文', findRichText: true), findsOneWidget);
      expect(find.byType(CharacterAvatar), findsNothing);
      expect(find.text(_character.name), findsNothing);
      expect(find.byType(MessageToolbar), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
