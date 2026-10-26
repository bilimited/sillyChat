import 'message.dart';
import 'message_history.dart';

/// 一行内的连线片段；纵向位置用 0 / .5 / 1 表示行首、节点和行尾。
class HistoryGraphLine {
  const HistoryGraphLine({
    required this.fromLane,
    required this.toLane,
    required this.fromY,
    required this.toY,
    required this.targetId,
  });
  final int fromLane;
  final int toLane;
  final double fromY;
  final double toY;
  final String targetId;
}

class HistoryGraphRow {
  HistoryGraphRow({
    required this.message,
    required this.number,
    required this.lane,
    required Iterable<HistoryGraphLine> lines,
  }) : lines = List.unmodifiable(lines);
  final Message? message;

  /// 当前路径中的消息序号，起点为 0；同一深度的替代节点序号相同。
  final int number;
  final int lane;
  final List<HistoryGraphLine> lines;
}

/// 可重建的提交图布局，不保存坐标或分支实体，也不改变当前聊天路径。
/// 沿首个子节点继续原轨道，其余子节点在旁边插入轨道；待访问的轨道
/// 随插入平移，已结束的轨道可重用。非递归遍历，长直线历史只占一轨。
class MessageHistoryGraph {
  MessageHistoryGraph(MessageHistory history) {
    // 隐形节点保留在业务历史中；展示时将连线接到最近的可见祖先。
    if (history.nodes.values.any((message) => message.hidden)) {
      String? visibleParent(String? id) {
        while (id != null && history.nodes[id]!.hidden) {
          id = history.nodes[id]!.parentId;
        }
        return id;
      }

      history = MessageHistory(
        nodes: [
          for (final message in history.nodes.values)
            if (!message.hidden)
              message.copyWith(parentId: visibleParent(message.parentId)),
        ],
        cursorNodeId: visibleParent(history.cursorNodeId),
      );
    }
    final children = <String?, List<String>>{};
    for (final node in history.nodes.values) {
      children.putIfAbsent(node.parentId, () => []).add(node.id);
    }
    final lanes = <String?>[null];
    final result = <HistoryGraphRow>[];
    var width = 1;
    for (final location in <HistoryLocation?>[null, ...history.locations]) {
      final message = location?.message;
      final lane = message == null ? 0 : lanes.indexOf(message.id);
      final before = List<String?>.of(lanes);
      final next = children[message?.id] ?? const <String>[];
      if (next.isEmpty) {
        lanes[lane] = null;
      } else {
        lanes[lane] = next.first;
        // 利用两侧相邻的空轨道，不跨越其他待访问的连线。
        // 逐层回溯后再分叉时，也能使用左侧已经结束的轨道。
        final free = <int>[];
        for (var i = lane - 1; i >= 0 && lanes[i] == null; i--) {
          free.add(i);
        }
        for (var i = lane + 1; i < lanes.length && lanes[i] == null; i++) {
          free.add(i);
        }
        var childIndex = 1;
        for (final position in free) {
          if (childIndex == next.length) break;
          lanes[position] = next[childIndex++];
        }
        if (childIndex < next.length) {
          lanes.insertAll(lane + 1, next.skip(childIndex));
        }
      }
      while (lanes.isNotEmpty && lanes.last == null) {
        lanes.removeLast();
      }
      if (lanes.length > width) width = lanes.length;
      final positions = {
        for (var i = 0; i < lanes.length; i++)
          if (lanes[i] != null) lanes[i]!: i,
      };
      final lines = <HistoryGraphLine>[
        if (message != null)
          HistoryGraphLine(
            fromLane: lane,
            toLane: lane,
            fromY: 0,
            toY: .5,
            targetId: message.id,
          ),
        for (var i = 0; i < before.length; i++)
          if (i != lane && before[i] != null)
            HistoryGraphLine(
              fromLane: i,
              toLane: positions[before[i]]!,
              fromY: 0,
              toY: 1,
              targetId: before[i]!,
            ),
        for (final child in next)
          HistoryGraphLine(
            fromLane: lane,
            toLane: positions[child]!,
            fromY: .5,
            toY: 1,
            targetId: child,
          ),
      ];
      result.add(
        HistoryGraphRow(
          message: message,
          number: location == null ? 0 : location.depth + 1,
          lane: lane,
          lines: lines,
        ),
      );
    }
    rows = List.unmodifiable(result);
    laneCount = width;
  }

  late final List<HistoryGraphRow> rows;
  late final int laneCount;
}
