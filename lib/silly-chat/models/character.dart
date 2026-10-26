import 'named_entity.dart';
import 'tool_permissions.dart';

enum CharacterKind { assistant, roleplay }

enum CharacterUsage { regular, user }

/// 固定身份，不依赖角色文件，普通聊天未选择助手时使用。
final builtInAssistant = AssistantCharacter(
  id: 'builtin_assistant',
  name: '内置助手',
);

/// 两类角色的共同身份；不包含预设绑定或 API 消息角色。
sealed class Character extends NamedEntity {
  Character({
    required super.id,
    required super.name,
    this.avatarId,
    this.prompt = '',
    Iterable<String> lorebookIds = const [],
  }) : lorebookIds = immutableIds(lorebookIds);

  final String? avatarId;
  final String prompt;
  final List<String> lorebookIds;

  CharacterKind get kind;
  ToolPermissions get toolPermissions;
  bool get isUser => false;
  bool get isBuiltIn => id == builtInAssistant.id;

  factory Character.fromJson(Map<String, dynamic> json) =>
      switch (json['kind']) {
        'assistant' => AssistantCharacter(
          id: json['id'] as String,
          name: json['name'] as String,
          avatarId: json['avatarId'] as String?,
          prompt: json['prompt'] as String? ?? '',
          lorebookIds: (json['lorebookIds'] as List).cast<String>(),
          toolPermissions:
              json['toolPermissions'] == null
                  ? const ToolPermissions.all()
                  : ToolPermissions.fromJson(
                    json['toolPermissions'] as Map<String, dynamic>,
                  ),
        ),
        'roleplay' => RoleplayCharacter(
          id: json['id'] as String,
          name: json['name'] as String,
          avatarId: json['avatarId'] as String?,
          prompt: json['prompt'] as String? ?? '',
          lorebookIds: (json['lorebookIds'] as List).cast<String>(),
          brief: json['brief'] as String? ?? '',
          usage: switch (json['usage'] ?? 'regular') {
            'regular' => CharacterUsage.regular,
            'user' => CharacterUsage.user,
            _ => throw FormatException('未知角色用途: ${json['usage']}'),
          },
          relations: (json['relations'] as List<dynamic>? ?? const []).map(
            (item) => CharacterRelation.fromJson(item as Map<String, dynamic>),
          ),
        ),
        _ => throw FormatException('未知角色类型: ${json['kind']}'),
      };

  /// v1 仅支持原骨架的 ID/名称，不把其他未知格式猜测为助手。
  factory Character.fromLegacyJson(Map<String, dynamic> json) {
    if (json.keys.any(
      (key) => !{'schemaVersion', 'id', 'name'}.contains(key),
    )) {
      throw const FormatException('不支持的 v1 角色字段');
    }
    return AssistantCharacter(
      id: json['id'] as String,
      name: json['name'] as String,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'kind': kind.name,
    'avatarId': avatarId,
    'prompt': prompt,
    'lorebookIds': lorebookIds,
  };

  /// 不可修改 ID 或类别；clearAvatar 用于明确清空可空的头像引用。
  Character copyWith({
    String? name,
    String? avatarId,
    bool clearAvatar = false,
    String? prompt,
    Iterable<String>? lorebookIds,
  });
}

final class AssistantCharacter extends Character {
  AssistantCharacter({
    required super.id,
    required super.name,
    super.avatarId,
    super.prompt,
    super.lorebookIds,
    this.toolPermissions = const ToolPermissions.all(),
  });

  @override
  final ToolPermissions toolPermissions;

  @override
  CharacterKind get kind => CharacterKind.assistant;

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'toolPermissions': toolPermissions.toJson(),
  };

  @override
  AssistantCharacter copyWith({
    String? name,
    String? avatarId,
    bool clearAvatar = false,
    String? prompt,
    Iterable<String>? lorebookIds,
    ToolPermissions? toolPermissions,
  }) => AssistantCharacter(
    id: id,
    name: name ?? this.name,
    avatarId: clearAvatar ? null : avatarId ?? this.avatarId,
    prompt: prompt ?? this.prompt,
    lorebookIds: lorebookIds ?? this.lorebookIds,
    toolPermissions: toolPermissions ?? this.toolPermissions,
  );
}

/// 关系由所属完整角色指向另一个角色；不保存对象副本或自动生成反向关系。
final class CharacterRelation {
  const CharacterRelation({
    required this.targetCharacterId,
    required this.description,
  });

  final String targetCharacterId;
  final String description;

  factory CharacterRelation.fromJson(Map<String, dynamic> json) =>
      CharacterRelation(
        targetCharacterId: json['targetCharacterId'] as String,
        description: json['description'] as String,
      );

  Map<String, dynamic> toJson() => {
    'targetCharacterId': targetCharacterId,
    'description': description,
  };
}

final class RoleplayCharacter extends Character {
  RoleplayCharacter({
    required super.id,
    required super.name,
    super.avatarId,
    super.prompt,
    super.lorebookIds,
    this.brief = '',
    this.usage = CharacterUsage.regular,
    Iterable<CharacterRelation> relations = const [],
  }) : relations = List.unmodifiable(relations);

  final String brief;
  final CharacterUsage usage;
  final List<CharacterRelation> relations;

  @override
  bool get isUser => usage == CharacterUsage.user;

  @override
  CharacterKind get kind => CharacterKind.roleplay;

  @override
  ToolPermissions get toolPermissions => const ToolPermissions.none();

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'brief': brief,
    'usage': usage.name,
    'relations': relations.map((relation) => relation.toJson()).toList(),
  };

  @override
  RoleplayCharacter copyWith({
    String? name,
    String? avatarId,
    bool clearAvatar = false,
    String? prompt,
    Iterable<String>? lorebookIds,
    String? brief,
    Iterable<CharacterRelation>? relations,
  }) => RoleplayCharacter(
    id: id,
    name: name ?? this.name,
    avatarId: clearAvatar ? null : avatarId ?? this.avatarId,
    prompt: prompt ?? this.prompt,
    lorebookIds: lorebookIds ?? this.lorebookIds,
    brief: brief ?? this.brief,
    usage: usage,
    relations: relations ?? this.relations,
  );
}
