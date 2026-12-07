import 'message.dart';

/// 历史导航的扁平行，界面无需遍历树或计算深度。
class HistoryLocation {
  const HistoryLocation({required this.message, required this.depth});
  final Message message;
  final int depth;
}

/// 同一父节点下同一发送者的叶子消息集合，用于在会话尾部切换版本。
/// 序号从 0 开始，对应按创建时间排序后的位置。
final class MessageVersions {
  MessageVersions(Iterable<Message> messages, this.index)
    : messages = List.unmodifiable(messages) {
    if (this.messages.length < 2) throw ArgumentError('版本集合至少需要两条消息');
    if (index < 0 || index >= this.messages.length) {
      throw RangeError.index(index, this.messages, 'index');
    }
  }

  final List<Message> messages;
  final int index;

  int get length => messages.length;
  Message? get previous => index > 0 ? messages[index - 1] : null;
  Message? get next => index + 1 < messages.length ? messages[index + 1] : null;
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

  /// 父子关系索引，按节点插入顺序保留同级先后。
  late final Map<String?, List<Message>> childrenById = _children();

  Map<String?, List<Message>> _children() {
    final children = <String?, List<Message>>{};
    for (final node in nodes.values) {
      children.putIfAbsent(node.parentId, () => []).add(node);
    }
    return children;
  }

  /// 节点与其同角色兄弟构成的版本集合；仅当这些兄弟都是叶子
  /// （没有可见子节点）时返回，避免切换后隐藏已有的后续分支。
  MessageVersions? versionsAt(String nodeId) {
    final node = nodes[nodeId];
    if (node == null || node.hidden) return null;
    final siblings = [
      for (final sibling in childrenById[node.parentId] ?? const <Message>[])
        if (!sibling.hidden && sibling.sender.sameIdentity(node.sender))
          sibling,
    ];
    if (siblings.length < 2) return null;
    for (final sibling in siblings) {
      final children = childrenById[sibling.id];
      if (children != null && children.any((child) => !child.hidden))
        return null;
    }
    siblings.sort((a, b) {
      final byTime = a.createdAt.compareTo(b.createdAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
    final index = siblings.indexWhere((sibling) => sibling.id == nodeId);
    return index < 0 ? null : MessageVersions(siblings, index);
  }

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
    final pending = <HistoryLocation>[
      for (final node in (childrenById[null] ?? <Message>[]).reversed)
        HistoryLocation(message: node, depth: 0),
    ];
    final rows = <HistoryLocation>[];
    while (pending.isNotEmpty) {
      final row = pending.removeLast();
      rows.add(row);
      for (final child
          in (childrenById[row.message.id] ?? <Message>[]).reversed) {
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
