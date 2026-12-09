import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_example/silly-chat/widgets/anchored_scroll_controller.dart';

/// 一个可增删条目、可改条目高度的倒序列表，用来模拟聊天列表在底部增长。
class _List extends StatefulWidget {
  const _List({super.key, required this.controller});

  final ScrollAnchorController controller;

  @override
  State<_List> createState() => _ListState();
}

class _ListState extends State<_List> {
  // 0 号最新，和聊天列表的倒序索引一致。
  final items = <String>[for (var i = 0; i < 12; i++) 'item$i'];
  final heights = <String, double>{};

  /// 用例里改动数据后重建，模拟新消息或流式增长。
  void change(VoidCallback edit) => setState(edit);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 300,
      child: ListView.builder(
        controller: widget.controller,
        reverse: true,
        itemCount: items.length,
        findChildIndexCallback: (key) {
          if (key is! ValueKey<String>) return null;
          final index = items.indexOf(key.value);
          return index < 0 ? null : index;
        },
        itemBuilder: (context, index) {
          final id = items[index];
          return SizedBox(
            key: ValueKey(id),
            height: heights[id] ?? 100,
            child: Text(id),
          );
        },
      ),
    );
  }
}

void main() {
  late _ListState list;
  late ScrollAnchorController controller;

  Future<void> pumpList(WidgetTester tester) async {
    controller = ScrollAnchorController(keepScrollOffset: false);
    await tester.pumpWidget(
      MaterialApp(
        // 每个用例都要一棵新树，否则列表状态会留到下一个用例。
        home: Scaffold(body: _List(key: UniqueKey(), controller: controller)),
      ),
    );
    list = tester.state<_ListState>(find.byType(_List));
  }

  /// 视口里某条消息的屏幕位置，用来判断阅读位置是否被顶走。
  double topOf(WidgetTester tester, String id) =>
      tester.getTopLeft(find.text(id)).dy;

  testWidgets('底部追加消息时保持阅读位置', (tester) async {
    await pumpList(tester);
    // 12 条 × 100 = 1200，视口 300，上滑到中间。
    controller.jumpTo(500);
    await tester.pump();
    final before = topOf(tester, 'item7');

    list.change(() => list.items.insert(0, 'incoming'));
    await tester.pump();

    expect(topOf(tester, 'item7'), moreOrLessEquals(before, epsilon: 0.5));
    expect(controller.offset, moreOrLessEquals(600, epsilon: 0.5));
  });

  testWidgets('底部消息流式变高时保持阅读位置', (tester) async {
    await pumpList(tester);
    controller.jumpTo(200);
    await tester.pump();
    final before = topOf(tester, 'item4');

    list.change(() => list.heights['item0'] = 180);
    await tester.pump();

    expect(topOf(tester, 'item4'), moreOrLessEquals(before, epsilon: 0.5));
    expect(controller.offset, moreOrLessEquals(280, epsilon: 0.5));
  });

  testWidgets('停在底部时继续贴住最新消息', (tester) async {
    await pumpList(tester);
    expect(controller.offset, 0);

    list.change(() => list.items.insert(0, 'incoming'));
    await tester.pump();

    expect(controller.offset, 0);
    // 最新消息贴在视口底部。
    expect(tester.getBottomLeft(find.text('incoming')).dy, 300);
  });

  testWidgets('滚动本身不被改写', (tester) async {
    await pumpList(tester);
    controller.jumpTo(200);
    await tester.pump();
    controller.jumpTo(400);
    await tester.pump();

    expect(controller.offset, moreOrLessEquals(400, epsilon: 0.5));
  });
}
