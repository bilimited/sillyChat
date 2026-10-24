import '../api/chat_message.dart' as api;
import 'attachment.dart';

/// 所有发送者共用内容块；工具执行权限仍由发送者及实时授权决定。
sealed class MessagePart {
  const MessagePart();
  Map<String, dynamic> toJson();

  factory MessagePart.fromJson(Map<String, dynamic> json) =>
      switch (json['type']) {
        'text' => MessageTextPart(json['text'] as String),
        'image' => MessageImagePart(json['attachmentId'] as String),
        'workspace_image' => MessageImagePart(
          ImageReference.workspace(json['path'] as String),
        ),
        'reasoning' => MessageReasoningPart(
          api.ChatPart.fromJson(json['part'] as Map<String, dynamic>)
              as api.ReasoningPart,
        ),
        'tool_round' => MessageToolRoundPart(
          response: api.ChatMessage.fromJson(
            json['response'] as Map<String, dynamic>,
          ),
          executions: (json['executions'] as List).map(
            (value) => ToolExecution.fromJson(value as Map<String, dynamic>),
          ),
        ),
        _ => throw const FormatException('未知消息内容块'),
      };
}

final class MessageTextPart extends MessagePart {
  const MessageTextPart(this.text);
  final String text;
  @override
  Map<String, dynamic> toJson() => {'type': 'text', 'text': text};
}

final class MessageImagePart extends MessagePart {
  const MessageImagePart(this.attachmentId);

  /// 附件 ID 或 ImageReference.workspace 生成的相对路径引用。
  final String attachmentId;
  @override
  Map<String, dynamic> toJson() {
    final path = ImageReference.workspacePath(attachmentId);
    return path == null
        ? {'type': 'image', 'attachmentId': attachmentId}
        : {'type': 'workspace_image', 'path': path};
  }
}

final class MessageReasoningPart extends MessagePart {
  const MessageReasoningPart(this.part);
  final api.ReasoningPart part;
  @override
  Map<String, dynamic> toJson() => {'type': 'reasoning', 'part': part.toJson()};
}

enum ToolExecutionState { pending, running, succeeded, failed, uncertain }

final class ToolExecution {
  ToolExecution({
    required this.callId,
    this.state = ToolExecutionState.pending,
    this.output,
  }) {
    final finished =
        state == ToolExecutionState.succeeded ||
        state == ToolExecutionState.failed;
    if (finished != (output != null))
      throw const FormatException('工具执行状态与结果不一致');
  }
  final String callId;
  final ToolExecutionState state;
  final String? output;
  bool get finished => output != null;

  factory ToolExecution.fromJson(Map<String, dynamic> json) {
    final state = ToolExecutionState.values.byName(json['state'] as String);
    return ToolExecution(
      callId: json['callId'] as String,
      // 无法跨应用退出确认文件操作是否提交；绝不自动重放。
      state:
          state == ToolExecutionState.running
              ? ToolExecutionState.uncertain
              : state,
      output: json['output'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'callId': callId,
    'state': state.name,
    if (output != null) 'output': output,
  };
}

/// 明确保存一轮响应边界，连续的无正文调用也不能合并。
final class MessageToolRoundPart extends MessagePart {
  MessageToolRoundPart({
    required this.response,
    required Iterable<ToolExecution> executions,
  }) : executions = List.unmodifiable(executions) {
    final calls = this.calls;
    if (response.role != api.ChatRole.assistant ||
        calls.isEmpty ||
        response.parts.any(
          (p) => p is api.ImagePart || p is api.ToolResultPart,
        ) ||
        calls.length != this.executions.length ||
        calls.map((c) => c.id).toSet().length != calls.length) {
      throw const FormatException('无效工具轮次');
    }
    for (var i = 0; i < calls.length; i++) {
      if (calls[i].id != this.executions[i].callId ||
          (!calls[i].isComplete &&
              this.executions[i].state != ToolExecutionState.pending)) {
        throw const FormatException('工具调用与执行记录不一致');
      }
    }
  }
  final api.ChatMessage response;
  final List<ToolExecution> executions;
  List<api.ToolCallPart> get calls =>
      response.parts.whereType<api.ToolCallPart>().toList();
  bool get complete =>
      calls.every(
        (c) => c.isComplete && c.id.isNotEmpty && c.name.isNotEmpty,
      ) &&
      executions.every((e) => e.finished);
  String get text =>
      response.parts
          .map(
            (p) => switch (p) {
              api.TextPart(:final text) || api.RefusalPart(:final text) => text,
              _ => '',
            },
          )
          .join();

  MessageToolRoundPart withExecution(int index, ToolExecution execution) =>
      MessageToolRoundPart(
        response: response,
        executions: [
          for (var i = 0; i < executions.length; i++)
            i == index ? execution : executions[i],
        ],
      );

  @override
  Map<String, dynamic> toJson() => {
    'type': 'tool_round',
    'response': response.toJson(),
    'executions': executions.map((e) => e.toJson()).toList(),
  };
}
