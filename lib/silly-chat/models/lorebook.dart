import 'named_entity.dart';
import 'preset.dart';

sealed class LorebookPosition {
  const LorebookPosition();

  factory LorebookPosition.fromJson(Map<String, dynamic> json) =>
      switch (json['type']) {
        'slot' => SlotPosition(json['slotKey'] as String),
        'historyDepth' => HistoryDepthPosition(json['depth'] as int),
        _ => throw FormatException('未知世界书插入位置: ${json['type']}'),
      };

  Map<String, dynamic> toJson();
}

final class SlotPosition extends LorebookPosition {
  SlotPosition(this.slotKey) {
    if (slotKey.trim().isEmpty) throw const FormatException('插槽键不能为空');
  }
  final String slotKey;
  @override
  Map<String, dynamic> toJson() => {'type': 'slot', 'slotKey': slotKey};
}

final class HistoryDepthPosition extends LorebookPosition {
  HistoryDepthPosition(this.depth) {
    if (depth < 0) throw const FormatException('历史深度不能为负数');
  }
  final int depth;
  @override
  Map<String, dynamic> toJson() => {'type': 'historyDepth', 'depth': depth};
}

class LorebookEntry {
  LorebookEntry({
    required this.id,
    required this.name,
    this.content = '',
    this.enabled = true,
    this.role = PromptRole.system,
    required this.position,
  }) {
    if (id.trim().isEmpty || name.trim().isEmpty) {
      throw const FormatException('世界书条目 ID 和名称不能为空');
    }
  }
  final String id;
  final String name;
  final String content;
  final bool enabled;
  final PromptRole role;
  final LorebookPosition position;

  factory LorebookEntry.fromJson(Map<String, dynamic> json) => LorebookEntry(
    id: json['id'] as String,
    name: json['name'] as String,
    content: json['content'] as String,
    enabled: json['enabled'] as bool,
    role: PromptRole.values.byName(json['role'] as String),
    position: LorebookPosition.fromJson(
      json['position'] as Map<String, dynamic>,
    ),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'content': content,
    'enabled': enabled,
    'role': role.name,
    'position': position.toJson(),
  };

  LorebookEntry copyWith({
    String? name,
    String? content,
    bool? enabled,
    PromptRole? role,
    LorebookPosition? position,
  }) => LorebookEntry(
    id: id,
    name: name ?? this.name,
    content: content ?? this.content,
    enabled: enabled ?? this.enabled,
    role: role ?? this.role,
    position: position ?? this.position,
  );
}

class Lorebook extends NamedEntity {
  Lorebook({
    required super.id,
    required super.name,
    Iterable<LorebookEntry> entries = const [],
  }) : entries = List.unmodifiable(entries) {
    if (id.trim().isEmpty || name.trim().isEmpty) {
      throw const FormatException('世界书 ID 和名称不能为空');
    }
    if (this.entries.map((e) => e.id).toSet().length != this.entries.length) {
      throw const FormatException('世界书内条目 ID 必须唯一');
    }
  }
  final List<LorebookEntry> entries;

  factory Lorebook.fromJson(Map<String, dynamic> json) => Lorebook(
    id: json['id'] as String,
    name: json['name'] as String,
    entries: (json['entries'] as List).map(
      (e) => LorebookEntry.fromJson(e as Map<String, dynamic>),
    ),
  );

  Lorebook copyWith({String? name, Iterable<LorebookEntry>? entries}) =>
      Lorebook(
        id: id,
        name: name ?? this.name,
        entries: entries ?? this.entries,
      );

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'entries': entries.map((e) => e.toJson()).toList(),
  };
}
