import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/message_history.dart';
import 'package:flutter_example/silly-chat/models/message_history_graph.dart';
import 'package:flutter_test/flutter_test.dart';

Message node(String id, String? parent) => Message(
  id: id,
  parentId: parent,
  sender: const UserSender(),
  content: id,
  createdAt: DateTime.utc(2026),
);

void main() {
  test(
    'forks have continuous tracks, including nested forks and multiple roots',
    () {
      final history = MessageHistory(
        nodes: [
          // Parent order in storage need not be topological.
          node('d', 'b'), node('a', null), node('b', 'a'), node('c', 'a'),
          node('e', 'b'), node('f', 'c'), node('g', null),
        ],
        cursorNodeId: 'e',
      );
      final graph = MessageHistoryGraph(history);
      expect(graph.rows.map((r) => r.message?.id), [
        null,
        'a',
        'b',
        'd',
        'e',
        'c',
        'f',
        'g',
      ]);
      expect(graph.rows.map((r) => r.number), [0, 1, 2, 3, 3, 2, 3, 1]);
      expect(graph.rows.map((r) => r.lane), [0, 0, 0, 0, 1, 2, 2, 3]);
      for (var i = 0; i < graph.rows.length - 1; i++) {
        final outgoing = {
          for (final line in graph.rows[i].lines.where((l) => l.toY == 1))
            line.targetId: line.toLane,
        };
        final incoming = {
          for (final line in graph.rows[i + 1].lines.where((l) => l.fromY == 0))
            line.targetId: line.fromLane,
        };
        expect(outgoing, incoming, reason: 'track continuity at row $i');
      }
      for (final row in graph.rows) {
        for (final line in row.lines.where((l) => l.fromY == .5)) {
          expect(history.nodes[line.targetId]!.parentId, row.message?.id);
          expect(line.fromLane, row.lane);
        }
      }
      final moved = MessageHistoryGraph(history.moveTo('g'));
      expect(
        moved.rows.map((r) => '${r.message?.id}:${r.lane}'),
        graph.rows.map((r) => '${r.message?.id}:${r.lane}'),
      );
      expect(history.cursorNodeId, 'e');
    },
  );

  test(
    'empty tree has a selectable start; long linear history uses one lane',
    () {
      final empty = MessageHistoryGraph(MessageHistory());
      expect(empty.rows.single.message, isNull);
      expect(empty.rows.single.lines, isEmpty);
      final graph = MessageHistoryGraph(
        MessageHistory(
          nodes: [
            for (var i = 0; i < 5000; i++)
              node('$i', i == 0 ? null : '${i - 1}'),
          ],
        ),
      );
      expect(graph.rows, hasLength(5001));
      expect(graph.laneCount, 1);
      expect(graph.rows.last.number, 5000);
    },
  );

  test('finished lanes are reused when later branches fork again', () {
    final nodes = <Message>[];
    for (var i = 0; i < 500; i++) {
      nodes.add(node('path-$i', i == 0 ? null : 'path-${i - 1}'));
      nodes.add(node('leaf-$i', 'path-$i'));
    }
    final graph = MessageHistoryGraph(MessageHistory(nodes: nodes));
    expect(graph.rows.length, nodes.length + 1);
    expect(graph.laneCount, 2);
  });
}
