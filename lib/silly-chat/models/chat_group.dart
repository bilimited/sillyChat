import 'named_entity.dart';

/// 群聊定义独立于会话历史；成员可以是助手或完整角色。
final class ChatGroup extends NamedEntity {
  ChatGroup({
    required super.id,
    required super.name,
    Iterable<String> memberCharacterIds = const [],
    this.prompt = '',
  }) : memberCharacterIds = immutableIds(memberCharacterIds) {
    if (id.trim().isEmpty) throw const FormatException('群聊 ID 不能为空');
    if (name.trim().isEmpty) throw const FormatException('群聊名称不能为空');
  }

  final List<String> memberCharacterIds;
  final String prompt;

  factory ChatGroup.fromJson(Map<String, dynamic> json) => ChatGroup(
    id: json['id'] as String,
    name: json['name'] as String,
    memberCharacterIds: (json['memberCharacterIds'] as List).cast<String>(),
    prompt: json['prompt'] as String,
  );

  ChatGroup copyWith({
    String? name,
    Iterable<String>? memberCharacterIds,
    String? prompt,
  }) => ChatGroup(
    id: id,
    name: name ?? this.name,
    memberCharacterIds: memberCharacterIds ?? this.memberCharacterIds,
    prompt: prompt ?? this.prompt,
  );

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'memberCharacterIds': memberCharacterIds,
    'prompt': prompt,
  };
}
