import 'message.dart';
import 'message_history.dart';
import 'named_entity.dart';
import 'app_settings.dart';

enum ConversationMode { direct, group }

/// 保留的运行时 ID 前缀，使会话用途不依赖页面或绑定 provider 的生命周期。
bool isSideChatId(String id) => id.startsWith('side_');

sealed class Conversation extends NamedEntity {
  Conversation({
    required super.id,
    required super.name,
    required this.userCharacterId,
    required DateTime createdAt,
    required DateTime updatedAt,
    Iterable<Message> messages = const [],
    MessageHistory? history,
    Iterable<String> lorebookIds = const [],
    this.modelSelection,
  }) : createdAt = createdAt.toUtc(),
       updatedAt = updatedAt.toUtc(),
       history = history ?? MessageHistory.linear(messages),
       lorebookIds = immutableIds(lorebookIds) {
    if (id.trim().isEmpty) throw const FormatException('会话 ID 不能为空');
    if (userCharacterId.trim().isEmpty ||
        userCharacterId == UserSender.selfId) {
      throw const FormatException('会话必须绑定一个用户角色');
    }
    for (final node in this.history.nodes.values) {
      if (node.sender case UserSender(:final userId)) {
        if (userId != userCharacterId) {
          throw const FormatException('会话不能包含其他用户角色的消息');
        }
      }
    }
    if (history != null && messages.isNotEmpty) {
      throw ArgumentError('不能同时传入线性初始消息和树状历史');
    }
  }

  final DateTime createdAt;
  final String userCharacterId;
  final DateTime updatedAt;
  final MessageHistory history;

  /// 页面和上下文构建器始终使用这一份不可变的当前路径。
  List<Message> get messages => history.messages;
  late final List<Message> visibleMessages = List.unmodifiable(
    messages.where((message) => !message.hidden),
  );
  final List<String> lorebookIds;

  /// 为空表示使用应用默认模型；绑定不影响列表排序和摘要。
  final ModelSelection? modelSelection;

  ConversationMode get mode;
  List<String> get characterIds;
  String? get targetCharacterId;

  Conversation copyWith({
    String? name,
    DateTime? updatedAt,
    MessageHistory? history,
    Iterable<String>? lorebookIds,
    ModelSelection? modelSelection,
    bool clearModelSelection = false,
  });

  factory Conversation.fromJson(Map<String, dynamic> json) {
    final createdAt = DateTime.parse(json['createdAt'] as String);
    final updatedAt = DateTime.parse(json['updatedAt'] as String);
    final nodes = (json['nodes'] as Map<String, dynamic>).entries.map((entry) {
      final message = Message.fromJson(entry.value as Map<String, dynamic>);
      if (message.id != entry.key) throw const FormatException('节点键与消息 ID 不一致');
      return message;
    });
    final history = MessageHistory(
      nodes: nodes,
      cursorNodeId: json['cursorNodeId'] as String?,
    );
    return switch (json['mode']) {
      'direct' => DirectConversation(
        id: json['id'] as String,
        name: json['name'] as String,
        userCharacterId: json['userCharacterId'] as String,
        createdAt: createdAt,
        updatedAt: updatedAt,
        history: history,
        lorebookIds: (json['lorebookIds'] as List).cast<String>(),
        characterId: json['characterId'] as String,
        modelSelection: _readModelSelection(json['modelSelection']),
      ),
      'group' => GroupConversation(
        id: json['id'] as String,
        name: json['name'] as String,
        userCharacterId: json['userCharacterId'] as String,
        createdAt: createdAt,
        updatedAt: updatedAt,
        history: history,
        lorebookIds: (json['lorebookIds'] as List).cast<String>(),
        groupId: json['groupId'] as String,
        modelSelection: _readModelSelection(json['modelSelection']),
      ),
      _ => throw FormatException('未知会话模式: ${json['mode']}'),
    };
  }

  static ModelSelection? _readModelSelection(Object? value) =>
      value == null
          ? null
          : ModelSelection.fromJson(value as Map<String, dynamic>);

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'userCharacterId': userCharacterId,
    'mode': mode.name,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'nodes': {for (final node in history.nodes.values) node.id: node.toJson()},
    'cursorNodeId': history.cursorNodeId,
    'lorebookIds': lorebookIds,
    if (modelSelection != null) 'modelSelection': modelSelection!.toJson(),
  };
}

final class DirectConversation extends Conversation {
  DirectConversation({
    required super.id,
    required super.name,
    required super.userCharacterId,
    required super.createdAt,
    required super.updatedAt,
    super.messages,
    super.history,
    super.lorebookIds,
    super.modelSelection,
    required this.characterId,
  }) {
    if (characterId.trim().isEmpty) throw const FormatException('对话角色 ID 不能为空');
  }

  final String characterId;

  @override
  String get targetCharacterId => characterId;

  @override
  ConversationMode get mode => ConversationMode.direct;
  @override
  List<String> get characterIds => List.unmodifiable([characterId]);

  @override
  DirectConversation copyWith({
    String? name,
    String? characterId,
    DateTime? updatedAt,
    MessageHistory? history,
    Iterable<String>? lorebookIds,
    ModelSelection? modelSelection,
    bool clearModelSelection = false,
  }) => DirectConversation(
    id: id,
    name: name ?? this.name,
    userCharacterId: userCharacterId,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    history: history ?? this.history,
    lorebookIds: lorebookIds ?? this.lorebookIds,
    characterId: characterId ?? this.characterId,
    modelSelection:
        clearModelSelection ? null : modelSelection ?? this.modelSelection,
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
    required super.userCharacterId,
    required super.createdAt,
    required super.updatedAt,
    super.messages,
    super.history,
    super.lorebookIds,
    super.modelSelection,
    required this.groupId,
  }) {
    if (groupId.trim().isEmpty) throw const FormatException('群聊 ID 不能为空');
  }

  final String groupId;

  /// 展示和上下文默认沿用当前路径最近的角色身份，不保存独立目标。
  @override
  String? get targetCharacterId {
    for (final message in messages.reversed) {
      if (message.sender case CharacterSender(:final characterId)) {
        return characterId;
      }
    }
    return null;
  }

  @override
  ConversationMode get mode => ConversationMode.group;

  /// 群成员属于群聊定义，会话不缓存成员。
  @override
  List<String> get characterIds => const [];

  @override
  GroupConversation copyWith({
    String? name,
    DateTime? updatedAt,
    MessageHistory? history,
    Iterable<String>? lorebookIds,
    ModelSelection? modelSelection,
    bool clearModelSelection = false,
  }) => GroupConversation(
    id: id,
    name: name ?? this.name,
    userCharacterId: userCharacterId,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    history: history ?? this.history,
    lorebookIds: lorebookIds ?? this.lorebookIds,
    groupId: groupId,
    modelSelection:
        clearModelSelection ? null : modelSelection ?? this.modelSelection,
  );

  @override
  Map<String, dynamic> toJson() => {...super.toJson(), 'groupId': groupId};
}

/// 从会话派生的可重建摘要，不包含历史消息。
final class ConversationSummary extends NamedEntity {
  ConversationSummary._({
    required super.id,
    required super.name,
    required this.mode,
    required this.userCharacterId,
    this.groupId,
    required Iterable<String> characterIds,
    required this.updatedAt,
    required this.messageCount,
    required this.lastMessage,
    required this.firstUserMessage,
  }) : characterIds = List.unmodifiable(characterIds);

  factory ConversationSummary.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String;
    final userCharacterId = json['userCharacterId'] as String;
    final mode = ConversationMode.values.byName(json['mode'] as String);
    final ids = (json['characterIds'] as List).cast<String>();
    final count = json['messageCount'] as int;
    if (id.trim().isEmpty ||
        userCharacterId.trim().isEmpty ||
        userCharacterId == UserSender.selfId ||
        count < 0 ||
        ids.any((id) => id.trim().isEmpty) ||
        ids.toSet().length != ids.length ||
        (mode == ConversationMode.direct &&
            (ids.length != 1 || json['groupId'] != null)) ||
        (mode == ConversationMode.group &&
            (ids.isNotEmpty ||
                json['groupId'] is! String ||
                (json['groupId'] as String).trim().isEmpty))) {
      throw const FormatException('无效会话摘要');
    }
    return ConversationSummary._(
      id: id,
      name: json['name'] as String,
      mode: mode,
      userCharacterId: userCharacterId,
      groupId: json['groupId'] as String?,
      characterIds: ids,
      updatedAt: DateTime.parse(json['updatedAt'] as String).toUtc(),
      messageCount: count,
      lastMessage: json['lastMessage'] as String?,
      firstUserMessage: json['firstUserMessage'] as String?,
    );
  }

  ConversationSummary.fromConversation(Conversation conversation)
    : mode = conversation.mode,
      userCharacterId = conversation.userCharacterId,
      characterIds = List.unmodifiable(conversation.characterIds),
      groupId = conversation is GroupConversation ? conversation.groupId : null,
      updatedAt = conversation.updatedAt,
      messageCount = conversation.visibleMessages.length,
      lastMessage =
          conversation.visibleMessages.isEmpty
              ? null
              : String.fromCharCodes(
                _previewText(conversation.visibleMessages.last).runes.take(160),
              ),
      firstUserMessage = _firstUserMessage(conversation.visibleMessages),
      super(id: conversation.id, name: conversation.name);

  final ConversationMode mode;
  final String userCharacterId;
  final String? groupId;
  final List<String> characterIds;
  final DateTime updatedAt;
  final int messageCount;

  /// 列表预览最多保留 160 个 Unicode 码点，不缓存完整的最后一条长回复。
  final String? lastMessage;

  /// 用于会话标题的首条用户消息摘要，随当前路径重建。
  final String? firstUserMessage;

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'mode': mode.name,
    'userCharacterId': userCharacterId,
    if (groupId != null) 'groupId': groupId,
    'characterIds': characterIds,
    'updatedAt': updatedAt.toIso8601String(),
    'messageCount': messageCount,
    'lastMessage': lastMessage,
    'firstUserMessage': firstUserMessage,
  };

  static String _previewText(Message message) =>
      message.content.trim().isEmpty &&
              message.parts.any((p) => p is MessageToolRoundPart)
          ? '[工具调用]'
          : message.content.trim().isEmpty && message.attachmentIds.isNotEmpty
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
