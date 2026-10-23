import 'message.dart';

/// 历史导航的扁平行，界面无需遍历树或计算深度。
class HistoryLocation {
  const HistoryLocation({required this.message, required this.depth});
  final Message message;
  final int depth;
}

/// 会话内唯一的历史数据。线性路径和导航行均在模型层派生，不重复持久化。
final class MessageHistory {
  MessageHistory({Iterable<Message> nodes = const [], this.cursorNodeId})
    : nodes = Map.unmodifiable({for (final node in nodes) node.id: node}) {
    if (this.nodes.length != nodes.length) {
      throw const FormatException('会话中的消息 ID 必须唯一');
    }
    if (cursorNodeId != null && !this.nodes.containsKey(cursorNodeId)) {
      throw const FormatException('当前消息指针不存在');
    }
    // 校验整棵树，包括当前路径之外的节点；每个节点只访问一次。
    final visited = <String>{};
    for (final node in this.nodes.values) {
      final path = <String>{};
      String? id = node.id;
      while (id != null && !visited.contains(id)) {
        if (!path.add(id)) throw const FormatException('消息历史存在循环引用');
        final ancestor = this.nodes[id];
        if (ancestor == null) throw FormatException('父消息不存在: $id');
        id = ancestor.parentId;
      }
      visited.addAll(path);
    }
  }

  /// 仅用于新建线性历史/测试数据，不用于修改已有会话。
  factory MessageHistory.linear(Iterable<Message> messages) {
    String? parent;
    final nodes = <Message>[];
    for (final message in messages) {
      nodes.add(message.copyWith(parentId: parent));
      parent = message.id;
    }
    return MessageHistory(nodes: nodes, cursorNodeId: parent);
  }

  final Map<String, Message> nodes;
  final String? cursorNodeId;

  late final List<Message> messages = _path();
  late final List<HistoryLocation> locations = _locations();

  /// 只沿当前路径寻找最近一次已记录的请求，不读取其他分支的统计。
  MessageContextUsage? get contextUsage {
    for (final message in messages.reversed) {
      if (message.contextUsage != null) return message.contextUsage;
    }
    return null;
  }

  List<Message> _path() {
    final reversed = <Message>[];
    String? id = cursorNodeId;
    while (id != null) {
      final node = nodes[id]!;
      reversed.add(node);
      id = node.parentId;
    }
    return List.unmodifiable(reversed.reversed);
  }

  List<HistoryLocation> _locations() {
    final children = <String?, List<Message>>{};
    for (final node in nodes.values) {
      children.putIfAbsent(node.parentId, () => []).add(node);
    }
    final pending = <HistoryLocation>[
      for (final node in (children[null] ?? <Message>[]).reversed)
        HistoryLocation(message: node, depth: 0),
    ];
    final rows = <HistoryLocation>[];
    while (pending.isNotEmpty) {
      final row = pending.removeLast();
      rows.add(row);
      for (final child in (children[row.message.id] ?? <Message>[]).reversed) {
        pending.add(HistoryLocation(message: child, depth: row.depth + 1));
      }
    }
    return List.unmodifiable(rows);
  }

  MessageHistory moveTo(String? id) =>
      MessageHistory(nodes: nodes.values, cursorNodeId: id);

  MessageHistory append(Message node) {
    if (node.parentId != cursorNodeId || nodes.containsKey(node.id)) {
      throw StateError('新消息必须接在当前指针后，且使用新的 ID');
    }
    return MessageHistory(
      nodes: [...nodes.values, node],
      cursorNodeId: node.id,
    );
  }
}
