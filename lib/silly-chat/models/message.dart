import 'message_part.dart';
import 'attachment.dart';
export 'message_part.dart';

/// 业务身份，不包含模型请求中的 ChatRole 或界面样式。
sealed class MessageSender {
  const MessageSender();

  factory MessageSender.fromJson(Map<String, dynamic> json) =>
      switch (json['type']) {
        'user' => UserSender(json['userId'] as String),
        'character' => CharacterSender(json['characterId'] as String),
        _ => throw FormatException('未知发送者类型: ${json['type']}'),
      };

  Map<String, dynamic> toJson();

  /// 是否为同一业务身份，用于把同角色的多个消息视为同一组版本。
  bool sameIdentity(MessageSender other);
}

final class UserSender extends MessageSender {
  const UserSender([this.userId = selfId]);
  static const selfId = 'user:self';
  final String userId;

  @override
  Map<String, dynamic> toJson() => {'type': 'user', 'userId': userId};

  @override
  bool sameIdentity(MessageSender other) =>
      other is UserSender && other.userId == userId;
}

final class CharacterSender extends MessageSender {
  const CharacterSender(this.characterId);
  final String characterId;

  @override
  Map<String, dynamic> toJson() => {
    'type': 'character',
    'characterId': characterId,
  };

  @override
  bool sameIdentity(MessageSender other) =>
      other is CharacterSender && other.characterId == characterId;
}

enum MessageState { complete, incomplete }

/// 一次生成的实际输入用量及当时的模型窗口，不包含输出或累计用量。
final class MessageContextUsage {
  MessageContextUsage({required this.inputTokens, this.contextWindow}) {
    if (inputTokens < 0) throw const FormatException('输入 Token 数不能为负数');
    if (contextWindow != null && contextWindow! <= 0) {
      throw const FormatException('上下文窗口必须为正整数');
    }
  }

  final int inputTokens;
  final int? contextWindow;
  double? get fraction =>
      contextWindow == null ? null : inputTokens / contextWindow!;

  factory MessageContextUsage.fromJson(Map<String, dynamic> json) =>
      MessageContextUsage(
        inputTokens: json['inputTokens'] as int,
        contextWindow: json['contextWindow'] as int?,
      );

  Map<String, dynamic> toJson() => {
    'inputTokens': inputTokens,
    if (contextWindow != null) 'contextWindow': contextWindow,
  };
}

/// 一个确定历史位置的消息；编辑和重试创建新节点，不修改原节点。
final class Message {
  static const _unchanged = Object();
  Message({
    required this.id,
    required this.sender,
    String? content,
    Iterable<MessagePart>? parts,
    required DateTime createdAt,
    this.parentId,
    this.state = MessageState.complete,
    this.hidden = false,
    this.contextUsage,
    Iterable<String> attachmentIds = const [],
  }) : createdAt = createdAt.toUtc(),
       parts = List.unmodifiable(
         parts ??
             [
               if (content != null && content.isNotEmpty)
                 MessageTextPart(content),
               for (final id in attachmentIds) MessageImagePart(id),
             ],
       ) {
    if (parts != null && (content != null || attachmentIds.isNotEmpty)) {
      throw ArgumentError('内容块与便捷文本/图片参数不能同时提供');
    }
    if (id.trim().isEmpty) throw const FormatException('消息 ID 不能为空');
    final senderId = switch (sender) {
      UserSender(:final userId) => userId,
      CharacterSender(:final characterId) => characterId,
    };
    if (senderId.trim().isEmpty) throw const FormatException('发送者 ID 不能为空');
    if (parentId != null && parentId!.trim().isEmpty) {
      throw const FormatException('父消息 ID 不能为空');
    }
    if (this.attachmentIds.toSet().length != this.attachmentIds.length) {
      throw const FormatException('图片附件 ID 必须合法且唯一');
    }
    for (final reference in this.attachmentIds) {
      ImageReference.validate(reference);
    }
    final rounds = this.parts.whereType<MessageToolRoundPart>();
    if (sender is UserSender &&
        this.parts.any(
          (p) => p is MessageToolRoundPart || p is MessageReasoningPart,
        )) {
      throw const FormatException('用户消息不能包含工具轮次或推理数据');
    }
    if (state == MessageState.complete && rounds.any((r) => !r.complete)) {
      throw const FormatException('完整消息不能包含未完成的工具调用');
    }
    final calls =
        rounds
            .expand((r) => r.calls)
            .where((c) => c.isComplete)
            .map((c) => c.id)
            .toList();
    if (state == MessageState.complete && calls.toSet().length != calls.length)
      throw const FormatException('工具调用 ID 重复');
  }

  final String id;
  final String? parentId;
  final MessageSender sender;
  final List<MessagePart> parts;

  /// 兼容文本消费者的派生视图，不另存一份正文。
  String get content =>
      parts
          .map(
            (p) => switch (p) {
              MessageTextPart(:final text) => text,
              MessageToolRoundPart(:final text) => text,
              _ => '',
            },
          )
          .join();
  String get text => content;
  List<String> get attachmentIds => List.unmodifiable(
    parts.whereType<MessageImagePart>().map((p) => p.attachmentId),
  );
  final DateTime createdAt;

  /// 生成中的检查点和中断输出不作为完整的助手历史发送。
  final MessageState state;

  /// 参与上下文构建，但不出现在消息列表、历史导航或会话摘要中。
  final bool hidden;
  final MessageContextUsage? contextUsage;

  factory Message.fromJson(Map<String, dynamic> json) => Message(
    id: json['id'] as String,
    parentId: json['parentId'] as String?,
    sender: MessageSender.fromJson(json['sender'] as Map<String, dynamic>),
    parts: (json['parts'] as List).map(
      (p) => MessagePart.fromJson(p as Map<String, dynamic>),
    ),
    createdAt: DateTime.parse(json['createdAt'] as String),
    state: MessageState.values.byName(json['state'] as String? ?? 'complete'),
    hidden: json['hidden'] as bool? ?? false,
    contextUsage:
        json['contextUsage'] == null
            ? null
            : MessageContextUsage.fromJson(
              json['contextUsage'] as Map<String, dynamic>,
            ),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'parentId': parentId,
    'sender': sender.toJson(),
    'parts': parts.map((p) => p.toJson()).toList(),
    'createdAt': createdAt.toIso8601String(),
    'state': state.name,
    if (hidden) 'hidden': true,
    if (contextUsage != null) 'contextUsage': contextUsage!.toJson(),
  };

  /// 用于构建线性初始历史；运行时由 Notifier 创建替代节点。
  Message copyWith({String? content, Object? parentId = _unchanged}) => Message(
    id: id,
    sender: sender,
    createdAt: createdAt,
    parts:
        content == null
            ? parts
            : [
              MessageTextPart(content),
              for (final id in attachmentIds) MessageImagePart(id),
            ],
    parentId:
        identical(parentId, _unchanged) ? this.parentId : parentId as String?,
    state: state,
    hidden: hidden,
    contextUsage: contextUsage,
  );
}
