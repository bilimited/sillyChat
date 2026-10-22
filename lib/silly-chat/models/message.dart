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

enum MessageVersionState { complete, incomplete }

final class MessageVersion {
  MessageVersion({
    required this.id,
    required this.content,
    required DateTime createdAt,
    this.state = MessageVersionState.complete,
    Iterable<String> attachmentIds = const [],
  }) : createdAt = createdAt.toUtc(),
       attachmentIds = List.unmodifiable(attachmentIds) {
    if (id.trim().isEmpty) throw const FormatException('消息版本 ID 不能为空');
    if (this.attachmentIds.toSet().length != this.attachmentIds.length ||
        this.attachmentIds.any(
          (id) => !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id),
        )) {
      throw const FormatException('图片附件 ID 必须合法且唯一');
    }
  }

  final String id;
  final String content;
  final List<String> attachmentIds;
  final DateTime createdAt;

  /// 生成中的检查点和中断输出不作为完整的助手历史发送。
  final MessageVersionState state;

  factory MessageVersion.fromJson(Map<String, dynamic> json) => MessageVersion(
    id: json['id'] as String,
    content: json['content'] as String,
    attachmentIds: (json['attachmentIds'] as List? ?? const []).cast<String>(),
    createdAt: DateTime.parse(json['createdAt'] as String),
    state: MessageVersionState.values.byName(
      json['state'] as String? ?? 'complete',
    ),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'content': content,
    'attachmentIds': attachmentIds,
    'createdAt': createdAt.toIso8601String(),
    'state': state.name,
  };
}

final class Message {
  Message({
    required this.id,
    required this.sender,
    required DateTime createdAt,
    required Iterable<MessageVersion> versions,
    required this.activeVersionId,
  }) : createdAt = createdAt.toUtc(),
       versions = List.unmodifiable(versions) {
    if (id.trim().isEmpty) throw const FormatException('消息 ID 不能为空');
    final senderId = switch (sender) {
      UserSender(:final userId) => userId,
      CharacterSender(:final characterId) => characterId,
    };
    if (senderId.trim().isEmpty) throw const FormatException('发送者 ID 不能为空');
    final ids = this.versions.map((version) => version.id).toSet();
    if (ids.length != this.versions.length || !ids.contains(activeVersionId)) {
      throw const FormatException('版本 ID 必须唯一，且选中版本必须存在');
    }
  }

  final String id;
  final MessageSender sender;
  final DateTime createdAt;
  final List<MessageVersion> versions;
  final String activeVersionId;

  MessageVersion get activeVersion =>
      versions.firstWhere((version) => version.id == activeVersionId);
  String get content => activeVersion.content;

  /// 仅替换版本集合/选择；消息身份、发送者和创建时间不变。
  Message copyWith({
    Iterable<MessageVersion>? versions,
    String? activeVersionId,
  }) => Message(
    id: id,
    sender: sender,
    createdAt: createdAt,
    versions: versions ?? this.versions,
    activeVersionId: activeVersionId ?? this.activeVersionId,
  );

  factory Message.fromJson(Map<String, dynamic> json) => Message(
    id: json['id'] as String,
    sender: MessageSender.fromJson(json['sender'] as Map<String, dynamic>),
    createdAt: DateTime.parse(json['createdAt'] as String),
    versions: (json['versions'] as List).map(
      (item) => MessageVersion.fromJson(item as Map<String, dynamic>),
    ),
    activeVersionId: json['activeVersionId'] as String,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'sender': sender.toJson(),
    'createdAt': createdAt.toIso8601String(),
    'versions': versions.map((version) => version.toJson()).toList(),
    'activeVersionId': activeVersionId,
  };
}
