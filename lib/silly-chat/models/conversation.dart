import 'message.dart';
import 'named_entity.dart';

enum ConversationMode { direct, group }

sealed class Conversation extends NamedEntity {
  Conversation({
    required super.id,
    required super.name,
    required DateTime createdAt,
    required DateTime updatedAt,
    Iterable<Message> messages = const [],
    Iterable<String> lorebookIds = const [],
  }) : createdAt = createdAt.toUtc(),
       updatedAt = updatedAt.toUtc(),
       messages = List.unmodifiable(messages),
       lorebookIds = immutableIds(lorebookIds) {
    if (id.trim().isEmpty) throw const FormatException('会话 ID 不能为空');
    if (this.messages.map((message) => message.id).toSet().length !=
        this.messages.length) {
      throw const FormatException('会话中的消息 ID 必须唯一');
    }
  }

  final DateTime createdAt;
  final DateTime updatedAt;
  final List<Message> messages;
  final List<String> lorebookIds;

  ConversationMode get mode;
  List<String> get characterIds;

  Conversation copyWith({
    String? name,
    DateTime? updatedAt,
    Iterable<Message>? messages,
    Iterable<String>? lorebookIds,
  });

  factory Conversation.fromJson(Map<String, dynamic> json) {
    final createdAt = DateTime.parse(json['createdAt'] as String);
    final updatedAt = DateTime.parse(json['updatedAt'] as String);
    final messages = (json['messages'] as List).map(
      (item) => Message.fromJson(item as Map<String, dynamic>),
    );
    return switch (json['mode']) {
      'direct' => DirectConversation(
        id: json['id'] as String,
        name: json['name'] as String,
        createdAt: createdAt,
        updatedAt: updatedAt,
        messages: messages,
        lorebookIds: (json['lorebookIds'] as List).cast<String>(),
        characterId: json['characterId'] as String,
      ),
      'group' => GroupConversation(
        id: json['id'] as String,
        name: json['name'] as String,
        createdAt: createdAt,
        updatedAt: updatedAt,
        messages: messages,
        lorebookIds: (json['lorebookIds'] as List).cast<String>(),
        memberCharacterIds: (json['memberCharacterIds'] as List).cast<String>(),
      ),
      _ => throw FormatException('未知会话模式: ${json['mode']}'),
    };
  }

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'mode': mode.name,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'messages': messages.map((message) => message.toJson()).toList(),
    'lorebookIds': lorebookIds,
  };
}

final class DirectConversation extends Conversation {
  DirectConversation({
    required super.id,
    required super.name,
    required super.createdAt,
    required super.updatedAt,
    super.messages,
    super.lorebookIds,
    required this.characterId,
  }) {
    if (characterId.trim().isEmpty) throw const FormatException('对话角色 ID 不能为空');
  }

  final String characterId;

  @override
  ConversationMode get mode => ConversationMode.direct;
  @override
  List<String> get characterIds => List.unmodifiable([characterId]);

  @override
  DirectConversation copyWith({
    String? name,
    DateTime? updatedAt,
    Iterable<Message>? messages,
    Iterable<String>? lorebookIds,
  }) => DirectConversation(
    id: id,
    name: name ?? this.name,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    messages: messages ?? this.messages,
    lorebookIds: lorebookIds ?? this.lorebookIds,
    characterId: characterId,
  );

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'characterId': characterId,
  };
}

final class GroupConversation extends Conversation {
  GroupConversation({
    required super.id,
    required super.name,
    required super.createdAt,
    required super.updatedAt,
    super.messages,
    super.lorebookIds,
    required Iterable<String> memberCharacterIds,
  }) : memberCharacterIds = List.unmodifiable(memberCharacterIds) {
    if (this.memberCharacterIds.any((id) => id.trim().isEmpty) ||
        this.memberCharacterIds.toSet().length !=
            this.memberCharacterIds.length) {
      throw const FormatException('群成员 ID 不能为空或重复');
    }
  }

  final List<String> memberCharacterIds;

  @override
  ConversationMode get mode => ConversationMode.group;
  @override
  List<String> get characterIds => memberCharacterIds;

  @override
  GroupConversation copyWith({
    String? name,
    DateTime? updatedAt,
    Iterable<Message>? messages,
    Iterable<String>? lorebookIds,
    Iterable<String>? memberCharacterIds,
  }) => GroupConversation(
    id: id,
    name: name ?? this.name,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    messages: messages ?? this.messages,
    lorebookIds: lorebookIds ?? this.lorebookIds,
    memberCharacterIds: memberCharacterIds ?? this.memberCharacterIds,
  );

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'memberCharacterIds': memberCharacterIds,
  };
}

/// 从会话派生的可重建摘要，不包含历史消息。
final class ConversationSummary extends NamedEntity {
  ConversationSummary._({
    required super.id,
    required super.name,
    required this.mode,
    required Iterable<String> characterIds,
    required this.updatedAt,
    required this.messageCount,
    required this.lastMessage,
    required this.firstUserMessage,
  }) : characterIds = List.unmodifiable(characterIds);

  factory ConversationSummary.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String;
    final mode = ConversationMode.values.byName(json['mode'] as String);
    final ids = (json['characterIds'] as List).cast<String>();
    final count = json['messageCount'] as int;
    if (id.trim().isEmpty ||
        count < 0 ||
        ids.any((id) => id.trim().isEmpty) ||
        ids.toSet().length != ids.length ||
        (mode == ConversationMode.direct && ids.length != 1)) {
      throw const FormatException('无效会话摘要');
    }
    return ConversationSummary._(
      id: id,
      name: json['name'] as String,
      mode: mode,
      characterIds: ids,
      updatedAt: DateTime.parse(json['updatedAt'] as String).toUtc(),
      messageCount: count,
      lastMessage: json['lastMessage'] as String?,
      firstUserMessage: json['firstUserMessage'] as String?,
    );
  }

  ConversationSummary.fromConversation(Conversation conversation)
    : mode = conversation.mode,
      characterIds = List.unmodifiable(conversation.characterIds),
      updatedAt = conversation.updatedAt,
      messageCount = conversation.messages.length,
      lastMessage =
          conversation.messages.isEmpty
              ? null
              : String.fromCharCodes(
                _previewText(conversation.messages.last).runes.take(160),
              ),
      firstUserMessage = _firstUserMessage(conversation.messages),
      super(id: conversation.id, name: conversation.name);

  final ConversationMode mode;
  final List<String> characterIds;
  final DateTime updatedAt;
  final int messageCount;

  /// 列表预览最多保留 160 个 Unicode 码点，不缓存完整的最后一条长回复。
  final String? lastMessage;

  /// 用于会话标题的首条用户消息摘要，随当前选中的消息版本重建。
  final String? firstUserMessage;

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'mode': mode.name,
    'characterIds': characterIds,
    'updatedAt': updatedAt.toIso8601String(),
    'messageCount': messageCount,
    'lastMessage': lastMessage,
    'firstUserMessage': firstUserMessage,
  };

  static String _previewText(Message message) =>
      message.content.trim().isEmpty &&
              message.activeVersion.attachmentIds.isNotEmpty
          ? '[图片]'
          : message.content;

  static String? _firstUserMessage(List<Message> messages) {
    for (final message in messages) {
      if (message.sender is UserSender) {
        return String.fromCharCodes(
          _previewText(
            message,
          ).trim().replaceAll(RegExp(r'\s+'), ' ').runes.take(160),
        );
      }
    }
    return null;
  }
}
