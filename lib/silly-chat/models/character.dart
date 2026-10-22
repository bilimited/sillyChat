import 'named_entity.dart';

enum CharacterKind { assistant, roleplay }

/// 两类角色的共同身份；不包含预设绑定或 API 消息角色。
sealed class Character extends NamedEntity {
  const Character({
    required super.id,
    required super.name,
    this.avatarId,
    this.prompt = '',
  });

  final String? avatarId;
  final String prompt;

  CharacterKind get kind;

  factory Character.fromJson(Map<String, dynamic> json) =>
      switch (json['kind']) {
        'assistant' => AssistantCharacter(
          id: json['id'] as String,
          name: json['name'] as String,
          avatarId: json['avatarId'] as String?,
          prompt: json['prompt'] as String? ?? '',
        ),
        'roleplay' => RoleplayCharacter(
          id: json['id'] as String,
          name: json['name'] as String,
          avatarId: json['avatarId'] as String?,
          prompt: json['prompt'] as String? ?? '',
          brief: json['brief'] as String? ?? '',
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
  };

  /// 不可修改 ID 或类别；clearAvatar 用于明确清空可空的头像引用。
  Character copyWith({
    String? name,
    String? avatarId,
    bool clearAvatar = false,
    String? prompt,
  });
}

final class AssistantCharacter extends Character {
  const AssistantCharacter({
    required super.id,
    required super.name,
    super.avatarId,
    super.prompt,
  });

  @override
  CharacterKind get kind => CharacterKind.assistant;

  @override
  AssistantCharacter copyWith({
    String? name,
    String? avatarId,
    bool clearAvatar = false,
    String? prompt,
  }) => AssistantCharacter(
    id: id,
    name: name ?? this.name,
    avatarId: clearAvatar ? null : avatarId ?? this.avatarId,
    prompt: prompt ?? this.prompt,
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
    this.brief = '',
    Iterable<CharacterRelation> relations = const [],
  }) : relations = List.unmodifiable(relations);

  final String brief;
  final List<CharacterRelation> relations;

  @override
  CharacterKind get kind => CharacterKind.roleplay;

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'brief': brief,
    'relations': relations.map((relation) => relation.toJson()).toList(),
  };

  @override
  RoleplayCharacter copyWith({
    String? name,
    String? avatarId,
    bool clearAvatar = false,
    String? prompt,
    String? brief,
    Iterable<CharacterRelation>? relations,
  }) => RoleplayCharacter(
    id: id,
    name: name ?? this.name,
    avatarId: clearAvatar ? null : avatarId ?? this.avatarId,
    prompt: prompt ?? this.prompt,
    brief: brief ?? this.brief,
    relations: relations ?? this.relations,
  );
}
