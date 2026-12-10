/// 一次工具调用需要的会话信息。由分发器构造，工具只读不修改。
class ToolCallContext {
  ToolCallContext({
    required this.conversationId,
    required this.toolCallId,
    Set<String> imageReferences = const {},
    this.budget,
    this.isCancelled,
  }) : imageReferences = Set.unmodifiable(imageReferences);

  final String conversationId;
  final String toolCallId;
  final Set<String> imageReferences;
  final ToolCallBudget? budget;
  final bool Function()? isCancelled;
}

/// 单次回复内的调用配额；由聊天分发器按回复创建，跨会话不共享。
class ToolCallBudget {
  ToolCallBudget({this.webCalls = defaultWebCalls});

  static const defaultWebCalls = 8;

  /// 联网搜索与链接读取合计上限。
  final int webCalls;
  int _usedWeb = 0;

  int get usedWeb => _usedWeb;

  bool takeWeb() {
    if (_usedWeb >= webCalls) return false;
    _usedWeb++;
    return true;
  }
}
