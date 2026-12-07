/// 一次工具调用需要的会话信息。由分发器构造，工具只读不修改。
class ToolCallContext {
  ToolCallContext({
    required this.conversationId,
    required this.toolCallId,
    Set<String> imageReferences = const {},
    this.isCancelled,
  }) : imageReferences = Set.unmodifiable(imageReferences);

  final String conversationId;
  final String toolCallId;
  final Set<String> imageReferences;
  final bool Function()? isCancelled;
}
