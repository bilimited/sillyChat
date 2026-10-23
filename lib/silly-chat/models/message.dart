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
}

final class UserSender extends MessageSender {
  const UserSender([this.userId = selfId]);
  static const selfId = 'user:self';
  final String userId;

  @override
  Map<String, dynamic> toJson() => {'type': 'user', 'userId': userId};
}

final class CharacterSender extends MessageSender {
  const CharacterSender(this.characterId);
  final String characterId;

  @override
  Map<String, dynamic> toJson() => {
    'type': 'character',
    'characterId': characterId,
  };
}

enum MessageState { complete, incomplete }

/// 一个确定历史位置的消息；编辑和重试创建新节点，不修改原节点。
final class Message {
  static const _unchanged = Object();
  Message({
    required this.id,
    required this.sender,
    required this.content,
    required DateTime createdAt,
    this.parentId,
    this.state = MessageState.complete,
    Iterable<String> attachmentIds = const [],
  }) : createdAt = createdAt.toUtc(),
       attachmentIds = List.unmodifiable(attachmentIds) {
    if (id.trim().isEmpty) throw const FormatException('消息 ID 不能为空');
    final senderId = switch (sender) {
      UserSender(:final userId) => userId,
      CharacterSender(:final characterId) => characterId,
    };
    if (senderId.trim().isEmpty) throw const FormatException('发送者 ID 不能为空');
    if (parentId != null && parentId!.trim().isEmpty) {
      throw const FormatException('父消息 ID 不能为空');
    }
    if (this.attachmentIds.toSet().length != this.attachmentIds.length ||
        this.attachmentIds.any(
          (id) => !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id),
        )) {
      throw const FormatException('图片附件 ID 必须合法且唯一');
    }
  }

  final String id;
  final String? parentId;
  final MessageSender sender;
  final String content;
  final List<String> attachmentIds;
  final DateTime createdAt;

  /// 生成中的检查点和中断输出不作为完整的助手历史发送。
  final MessageState state;

  factory Message.fromJson(Map<String, dynamic> json) => Message(
    id: json['id'] as String,
    parentId: json['parentId'] as String?,
    sender: MessageSender.fromJson(json['sender'] as Map<String, dynamic>),
    content: json['content'] as String,
    attachmentIds: (json['attachmentIds'] as List? ?? const []).cast<String>(),
    createdAt: DateTime.parse(json['createdAt'] as String),
    state: MessageState.values.byName(json['state'] as String? ?? 'complete'),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'parentId': parentId,
    'sender': sender.toJson(),
    'content': content,
    'attachmentIds': attachmentIds,
    'createdAt': createdAt.toIso8601String(),
    'state': state.name,
  };

  /// 用于构建线性初始历史；运行时由 Notifier 创建替代节点。
  Message copyWith({String? content, Object? parentId = _unchanged}) => Message(
    id: id,
    sender: sender,
    createdAt: createdAt,
    content: content ?? this.content,
    parentId:
        identical(parentId, _unchanged) ? this.parentId : parentId as String?,
    attachmentIds: attachmentIds,
    state: state,
  );
}
