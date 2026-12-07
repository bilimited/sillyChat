import '../api/chat_request.dart';

/// 数据工具的授权 ID 与模型侧名称相同，不需要别名表。
abstract final class DataToolDefinitions {
  static const ids = [
    'character_list',
    'character_read',
    'character_write',
    'character_delete',
    'group_list',
    'group_read',
    'group_write',
    'group_delete',
    'lorebook_list',
    'lorebook_read',
    'lorebook_write',
    'lorebook_delete',
    'lorebook_entry_read',
    'lorebook_entry_write',
    'lorebook_entry_delete',
    'lorebook_search',
  ];

  static Map<String, dynamic> _string(String description) => {
    'type': 'string',
    'description': description,
  };
  static Map<String, dynamic> _integer(int minimum, int maximum) => {
    'type': 'integer',
    'minimum': minimum,
    'maximum': maximum,
  };
  static Map<String, dynamic> _strings(String description) => {
    'type': 'array',
    'items': {'type': 'string'},
    'description': description,
  };
  static const _id = {'type': 'string', 'description': '目标 ID。省略表示新建。'};
  static const _revision = {
    'type': 'string',
    'description': '读取时返回的 revision；修改或删除时必填，用于避免覆盖他人修改。',
  };

  static ToolDefinition _tool(
    String id,
    String description,
    Map<String, dynamic> properties, [
    List<String> required = const [],
  ]) => ToolDefinition(
    name: id,
    description: description,
    parameters: {
      'type': 'object',
      'properties': properties,
      'required': required,
      'additionalProperties': false,
    },
  );

  static final List<ToolDefinition> all = List.unmodifiable([
    _tool('character_list', '列出角色摘要，可按类别和名称过滤。不含提示词正文。', {
      'kind': {
        'type': 'string',
        'enum': ['assistant', 'roleplay'],
        'description': 'assistant 为助手，roleplay 为完整角色。',
      },
      'query': _string('按名称包含匹配，忽略大小写。'),
      'offset': _integer(0, 2147483647),
      'limit': _integer(1, 200),
    }),
    _tool(
      'character_read',
      '读取角色完整内容与 revision。修改或删除前必须先读取。',
      {'id': _string('角色 ID。')},
      ['id'],
    ),
    _tool(
      'character_write',
      '新建或修改角色。修改时必须提供读取得到的 expectedRevision；不能修改类别、用途或工具授权。'
          '新建时省略 id，kind 省略则创建完整角色；新建的助手默认不获得任何工具授权。',
      {
        'id': _id,
        'expectedRevision': _revision,
        'kind': {
          'type': 'string',
          'enum': ['assistant', 'roleplay'],
          'description': '仅新建时使用。',
        },
        'name': _string('角色名称。'),
        'prompt': _string('提示词。'),
        'brief': _string('简短介绍，仅完整角色。'),
        'lorebookIds': _strings('绑定的世界书 ID 列表，会整体替换。'),
        'relations': {
          'type': 'array',
          'description': '人物关系，仅完整角色，会整体替换。',
          'items': {
            'type': 'object',
            'properties': {
              'targetCharacterId': _string('目标角色 ID。'),
              'description': _string('关系描述。'),
            },
            'required': ['targetCharacterId', 'description'],
            'additionalProperties': false,
          },
        },
      },
    ),
    _tool(
      'character_delete',
      '删除角色。内置助手、用户角色和当前发送者不能删除。',
      {'id': _string('角色 ID。'), 'expectedRevision': _revision},
      ['id', 'expectedRevision'],
    ),
    _tool('group_list', '列出群聊摘要。', {
      'query': _string('按名称包含匹配。'),
      'offset': _integer(0, 2147483647),
      'limit': _integer(1, 200),
    }),
    _tool(
      'group_read',
      '读取群聊成员和提示词。修改前必须先读取。',
      {'id': _string('群聊 ID。')},
      ['id'],
    ),
    _tool('group_write', '新建或修改群聊。修改时必须提供 expectedRevision；成员必须是已存在的非用户角色。', {
      'id': _id,
      'expectedRevision': _revision,
      'name': _string('群聊名称。'),
      'memberCharacterIds': _strings('成员角色 ID 列表，会整体替换。'),
      'prompt': _string('群聊提示词。'),
    }),
    _tool(
      'group_delete',
      '删除群聊。不会删除其下的会话。',
      {'id': _string('群聊 ID。'), 'expectedRevision': _revision},
      ['id', 'expectedRevision'],
    ),
    _tool('lorebook_list', '列出世界书摘要。', {
      'query': _string('按名称包含匹配。'),
      'offset': _integer(0, 2147483647),
      'limit': _integer(1, 200),
    }),
    _tool(
      'lorebook_read',
      '读取世界书信息和条目摘要（不含条目正文）。条目正文用 lorebook_entry_read。',
      {'id': _string('世界书 ID。')},
      ['id'],
    ),
    _tool('lorebook_write', '新建世界书或修改其名称。', {
      'id': _id,
      'expectedRevision': _revision,
      'name': _string('世界书名称。'),
    }),
    _tool(
      'lorebook_delete',
      '删除世界书及其全部条目。仍被角色引用时会被拒绝。',
      {'id': _string('世界书 ID。'), 'expectedRevision': _revision},
      ['id', 'expectedRevision'],
    ),
    _tool(
      'lorebook_entry_read',
      '读取世界书条目的完整正文与 entryRevision。',
      {'lorebookId': _string('世界书 ID。'), 'entryId': _string('条目 ID。')},
      ['lorebookId', 'entryId'],
    ),
    _tool(
      'lorebook_entry_write',
      '新建或局部修改世界书条目。修改时必须提供 entryRevision；只传需要修改的字段，'
          'appendContent 用于在现有正文末尾追加，index 用于调整条目顺序。',
      {
        'lorebookId': _string('世界书 ID。'),
        'entryId': {'type': 'string', 'description': '条目 ID。省略表示新建。'},
        'expectedEntryRevision': {
          'type': 'string',
          'description': '读取条目时返回的 entryRevision；修改时必填。',
        },
        'name': _string('条目名称。'),
        'content': _string('完整正文，会替换原内容。'),
        'appendContent': _string('追加到现有正文末尾的文本。'),
        'enabled': {'type': 'boolean', 'description': '是否启用。'},
        'role': {
          'type': 'string',
          'enum': ['system', 'user', 'assistant'],
          'description': '插入时的消息角色。',
        },
        'position': {
          'type': 'object',
          'description': '插入位置。',
          'properties': {
            'type': {
              'type': 'string',
              'enum': ['slot', 'historyDepth'],
            },
            'slotKey': _string('插槽键，type 为 slot 时必填。'),
            'depth': _integer(0, 2147483647),
          },
          'required': ['type'],
          'additionalProperties': false,
        },
        'index': _integer(0, 2147483647),
      },
      ['lorebookId'],
    ),
    _tool(
      'lorebook_entry_delete',
      '删除世界书条目。必须先读取条目并传入 entryRevision。',
      {
        'lorebookId': _string('世界书 ID。'),
        'entryId': _string('条目 ID。'),
        'expectedEntryRevision': {
          'type': 'string',
          'description': '读取条目时返回的 entryRevision。',
        },
      },
      ['lorebookId', 'entryId', 'expectedEntryRevision'],
    ),
    _tool(
      'lorebook_search',
      '在世界书中按关键词搜索条目名称和正文，返回命中片段。',
      {
        'query': _string('关键词，忽略大小写。'),
        'lorebookId': _string('只搜索指定世界书。'),
        'limit': _integer(1, 50),
      },
      ['query'],
    ),
  ]);
}
