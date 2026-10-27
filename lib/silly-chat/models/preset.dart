import 'character.dart';
import 'named_entity.dart';

enum PresetKind {
  assistant,
  roleplay,
  group;

  static PresetKind forCharacter(CharacterKind kind) => switch (kind) {
    CharacterKind.assistant => assistant,
    CharacterKind.roleplay => roleplay,
  };

  String get label => switch (this) {
    assistant => '助手预设',
    roleplay => '完整角色预设',
    group => '群聊预设',
  };
}

enum PromptRole { system, user, assistant }

sealed class PromptEntry {
  const PromptEntry({
    required this.id,
    required this.name,
    this.enabled = true,
  });
  final String id;
  final String name;
  final bool enabled;

  factory PromptEntry.fromJson(Map<String, dynamic> json) =>
      switch (json['type']) {
        'text' => TextPromptEntry(
          id: json['id'] as String,
          name: json['name'] as String,
          enabled: json['enabled'] as bool,
          role: PromptRole.values.byName(json['role'] as String),
          content: json['content'] as String,
        ),
        'history' => HistoryPromptEntry(
          id: json['id'] as String,
          name: json['name'] as String,
          enabled: json['enabled'] as bool,
        ),
        'lorebookSlot' => LorebookSlotPromptEntry(
          id: json['id'] as String,
          name: json['name'] as String,
          enabled: json['enabled'] as bool,
          slotKey: json['slotKey'] as String,
        ),
        _ => throw FormatException('未知提示词条目类型: ${json['type']}'),
      };

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'enabled': enabled};
  PromptEntry copyWith({String? id, String? name, bool? enabled});
}

final class TextPromptEntry extends PromptEntry {
  const TextPromptEntry({
    required super.id,
    required super.name,
    super.enabled,
    this.role = PromptRole.system,
    this.content = '',
  });
  final PromptRole role;
  final String content;

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'type': 'text',
    'role': role.name,
    'content': content,
  };

  @override
  TextPromptEntry copyWith({
    String? id,
    String? name,
    bool? enabled,
    PromptRole? role,
    String? content,
  }) => TextPromptEntry(
    id: id ?? this.id,
    name: name ?? this.name,
    enabled: enabled ?? this.enabled,
    role: role ?? this.role,
    content: content ?? this.content,
  );
}

final class HistoryPromptEntry extends PromptEntry {
  const HistoryPromptEntry({
    required super.id,
    required super.name,
    super.enabled,
  });

  @override
  Map<String, dynamic> toJson() => {...super.toJson(), 'type': 'history'};

  @override
  HistoryPromptEntry copyWith({String? id, String? name, bool? enabled}) =>
      HistoryPromptEntry(
        id: id ?? this.id,
        name: name ?? this.name,
        enabled: enabled ?? this.enabled,
      );
}

final class LorebookSlotPromptEntry extends PromptEntry {
  const LorebookSlotPromptEntry({
    required super.id,
    required super.name,
    super.enabled,
    required this.slotKey,
  });
  final String slotKey;

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'type': 'lorebookSlot',
    'slotKey': slotKey,
  };

  @override
  LorebookSlotPromptEntry copyWith({
    String? id,
    String? name,
    bool? enabled,
    String? slotKey,
  }) => LorebookSlotPromptEntry(
    id: id ?? this.id,
    name: name ?? this.name,
    enabled: enabled ?? this.enabled,
    slotKey: slotKey ?? this.slotKey,
  );
}

class Preset extends NamedEntity {
  Preset({
    required super.id,
    required super.name,
    Iterable<PromptEntry> entries = const [],
  }) : entries = List.unmodifiable(entries) {
    if (id.trim().isEmpty || name.trim().isEmpty) {
      throw const FormatException('预设 ID 和名称不能为空');
    }
    if (this.entries.any((e) => e.id.trim().isEmpty || e.name.trim().isEmpty) ||
        this.entries.map((e) => e.id).toSet().length != this.entries.length) {
      throw const FormatException('条目 ID 必须唯一，ID 和名称不能为空');
    }
    if (this.entries.whereType<HistoryPromptEntry>().length > 1) {
      throw const FormatException('每个预设最多包含一个聊天历史条目');
    }
    final slots = this.entries.whereType<LorebookSlotPromptEntry>().toList();
    if (slots.any((e) => e.slotKey.trim().isEmpty) ||
        slots.map((e) => e.slotKey).toSet().length != slots.length) {
      throw const FormatException('世界书插槽键不能为空或重复');
    }
  }
  final List<PromptEntry> entries;

  factory Preset.fromJson(Map<String, dynamic> json) => Preset(
    id: json['id'] as String,
    name: json['name'] as String,
    entries: (json['entries'] as List).map(
      (entry) => PromptEntry.fromJson(entry as Map<String, dynamic>),
    ),
  );

  /// 明确迁移新版 v1 骨架，不接收旧版 ChatOption 或其他未知字段。
  factory Preset.fromLegacyJson(Map<String, dynamic> json) {
    if (json.keys.any(
      (key) => !{'schemaVersion', 'id', 'name'}.contains(key),
    )) {
      throw const FormatException('不支持的 v1 预设字段');
    }
    return Preset(
      id: json['id'] as String,
      name: json['name'] as String,
      entries: builtIn(PresetKind.assistant).entries.where(
        (e) => e.id != 'user_character' && e.id != 'file_references',
      ),
    );
  }

  static Preset builtIn(PresetKind kind) => Preset(
    id: 'builtin_${kind.name}',
    name: '内置${kind.label}',
    entries: [
      if (kind == PresetKind.assistant)
        const TextPromptEntry(
          id: 'file_references',
          name: '文件引用规则',
          content:
              '消息和工作空间 Markdown 文件支持相同的文件引用语法。附件使用真实附件 ID，工作空间文件使用 workspace:相对路径（以工作空间根目录为基准，使用 / 分隔）。'
              '\n普通引用：[[workspace:文档/说明.md]]、[[workspace:文档/说明.md|说明文档]] 或 [说明文档](workspace:文档/说明.md)。附件可写为 [[附件ID]]。'
              '\n在引用开头加 ! 表示预览，例如 ![[workspace:图片/示例.png]]、![说明文档](workspace:文档/说明.md) 或 ![[附件ID]]。'
              '\n文本预览显示文件名及前几行，图片可点击放大，HTML 可点击在应用内渲染。普通引用只在点击时读取，预览会立即尝试读取文件。'
              '\n仅引用已知的实际路径或工具返回的附件 ID，不虚构 ID，不使用设备绝对路径。引用不会自动将文件内容发送给模型；需要内容时应使用获授权的文件读取工具。',
        ),
      if (kind == PresetKind.group)
        const TextPromptEntry(
          id: 'group',
          name: '群聊背景',
          content: '这是群聊：{{group}}。\n\n{{group_prompt}}\n\n群成员：\n{{members}}',
        ),
      const LorebookSlotPromptEntry(
        id: 'lore_before_character',
        name: '世界书·角色前',
        slotKey: 'before_character',
      ),
      TextPromptEntry(
        id: 'character',
        name: '角色定义',
        content:
            kind == PresetKind.assistant
                ? '{{prompt}}'
                : '你是 {{char}}。\n\n{{brief}}\n\n{{prompt}}',
      ),
      const LorebookSlotPromptEntry(
        id: 'lore_after_character',
        name: '世界书·角色后',
        slotKey: 'after_character',
      ),
      if (kind != PresetKind.assistant)
        const TextPromptEntry(
          id: 'relations',
          name: '人物关系',
          content: '{{relations}}',
        ),
      const TextPromptEntry(
        id: 'user_character',
        name: '用户角色',
        content: '用户名称：{{user}}\n用户简介：{{user_brief}}',
      ),
      const HistoryPromptEntry(id: 'history', name: '聊天历史'),
      if (kind == PresetKind.group)
        const TextPromptEntry(
          id: 'group_reply',
          name: '本次发言',
          content: '接下来只以 {{char}} 的身份发言，不代替其他成员回复。只输出本次发言正文，不重复姓名或发言标记。',
        ),
    ],
  );

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'entries': entries.map((e) => e.toJson()).toList(),
  };

  Preset copyWith({String? name, Iterable<PromptEntry>? entries}) =>
      Preset(id: id, name: name ?? this.name, entries: entries ?? this.entries);
}
