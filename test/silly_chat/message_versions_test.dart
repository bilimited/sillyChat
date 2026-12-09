import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/message_history.dart';
import 'package:flutter_example/silly-chat/widgets/message_version_switcher.dart';

Message _message(
  String id,
  String? parentId, {
  MessageSender sender = const CharacterSender('char:a'),
  int second = 0,
  bool hidden = false,
}) => Message(
  id: id,
  parentId: parentId,
  sender: sender,
  content: id,
  createdAt: DateTime.utc(2026, 1, 1, 0, 0, second),
  hidden: hidden,
);

const _user = UserSender('user:me');

void main() {
  test('同角色兄弟按创建时间排序并定位当前版本', () {
    final history = MessageHistory(
      nodes: [
        _message('u1', null, sender: _user),
        _message('a1', 'u1', second: 1),
        _message('a2', 'u1', second: 2),
        _message('a3', 'u1', second: 3),
      ],
      cursorNodeId: 'a2',
    );

    final versions = history.versionsAt('a2')!;
    expect(versions.length, 3);
    expect(versions.index, 1);
    expect(versions.previous!.id, 'a1');
    expect(versions.next!.id, 'a3');
    expect(history.versionsAt('a1')!.previous, isNull);
    expect(history.versionsAt('a3')!.next, isNull);
  });

  test('任一版本已有后继时不再提供切换', () {
    final history = MessageHistory(
      nodes: [
        _message('u1', null, sender: _user),
        _message('a1', 'u1', second: 1),
        _message('a2', 'u1', second: 2),
        _message('u2', 'a1', sender: _user, second: 3),
        _message('a3', 'u2', second: 4),
      ],
      cursorNodeId: 'a3',
    );

    expect(history.versionsAt('a3'), isNull);
    expect(history.versionsAt('a1'), isNull);
  });

  test('隐形检查点不影响叶子判断', () {
    final history = MessageHistory(
      nodes: [
        _message('u1', null, sender: _user),
        _message('a1', 'u1', second: 1),
        _message('a2', 'u1', second: 2),
        _message('h1', 'a1', sender: _user, second: 3, hidden: true),
      ],
      cursorNodeId: 'a2',
    );

    expect(history.versionsAt('a2')!.length, 2);
    expect(history.versionsAt('h1'), isNull);
  });

  test('不同发送者的兄弟不进入同一版本集合', () {
    final history = MessageHistory(
      nodes: [
        _message('u1', null, sender: _user),
        _message('a1', 'u1', second: 1),
        _message('b1', 'u1', sender: const CharacterSender('char:b')),
        _message('a2', 'u1', second: 2),
        _message('b2', 'b1', sender: const CharacterSender('char:b')),
      ],
      cursorNodeId: 'a2',
    );

    final versions = history.versionsAt('a2')!;
    expect(versions.length, 2);
    expect(versions.previous!.id, 'a1');
    expect(history.versionsAt('b1'), isNull);
  });

  test('单个末端消息没有版本集合', () {
    final history = MessageHistory.linear([_message('a1', null)]);
    expect(history.versionsAt('a1'), isNull);
    expect(history.versionsAt('missing'), isNull);
  });

  test('版本索引复用父子索引，导航行保持完整', () {
    final history = MessageHistory(
      nodes: [
        _message('u1', null, sender: _user),
        _message('a1', 'u1', second: 1),
        _message('a2', 'u1', second: 2),
      ],
      cursorNodeId: 'a2',
    );

    expect(history.childrenById['u1']!.map((m) => m.id), ['a1', 'a2']);
    expect(history.locations.map((row) => row.message.id), ['u1', 'a1', 'a2']);
    expect(history.messages.map((m) => m.id), ['u1', 'a2']);
  });

  testWidgets('切换条显示序号并只在可切换方向响应', (tester) async {
    var previous = 0;
    var next = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageVersionSwitcher(
            index: 0,
            count: 3,
            onNext: () => next++,
          ),
        ),
      ),
    );

    expect(find.text('1/3'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.chevron_left_rounded));
    expect(previous, 0);
    await tester.tap(find.byIcon(Icons.chevron_right_rounded));
    expect(next, 1);
  });
}
