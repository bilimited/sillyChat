import '../api/chat_request.dart';

/// 授权 ID 保持稳定，对模型使用简短的功能名称。
abstract final class WorkspaceToolDefinitions {
  static const labels = {
    'workspace_list': '列出文件',
    'workspace_read': '读取文本',
    'workspace_write': '新建或保存文本',
    'workspace_mkdir': '新建目录',
    'workspace_move': '移动或重命名',
    'workspace_delete': '删除文件或空目录',
  };

  static const names = {
    'workspace_list': 'list_files',
    'workspace_read': 'read_file',
    'workspace_write': 'write_file',
    'workspace_mkdir': 'create_directory',
    'workspace_move': 'move',
    'workspace_delete': 'delete',
  };

  static String nameForId(String id) => names[id] ?? id;

  /// 旧名称仍可解析，已有授权及历史记录无需改写。
  static String idForName(String name) =>
      names.entries.where((entry) => entry.value == name).firstOrNull?.key ??
      name;

  static const _path = {
    'type': 'string',
    'description': '相对路径，以 / 分隔，. 表示根目录。',
  };
  static Map<String, dynamic> _integer(int minimum, int maximum) => {
    'type': 'integer',
    'minimum': minimum,
    'maximum': maximum,
  };
  static ToolDefinition _define(
    String id,
    String description,
    Map<String, dynamic> properties,
    List<String> required,
  ) => ToolDefinition(
    name: nameForId(id),
    description: description,
    parameters: {
      'type': 'object',
      'properties': properties,
      'required': required,
      'additionalProperties': false,
    },
  );

  static final List<ToolDefinition> all = List.unmodifiable([
    _define(
      'workspace_list',
      '列出目录中的文件和子目录。',
      {
        'path': _path,
        'offset': _integer(0, 2147483647),
        'limit': _integer(1, 500),
      },
      ['path'],
    ),
    _define(
      'workspace_read',
      '读取文本文件的内容和版本。',
      {
        'path': _path,
        'offset': _integer(0, 2147483647),
        'limit': _integer(1, 16000),
      },
      ['path'],
    ),
    _define(
      'workspace_write',
      '新建或更新文本文件。',
      {
        'path': _path,
        'text': {'type': 'string'},
        'expectedRevision': {
          'type': 'string',
          'description': '更新文件时填写读取时返回的版本；新建文件时省略。',
        },
      },
      ['path', 'text'],
    ),
    _define('workspace_mkdir', '创建目录。', {'path': _path}, ['path']),
    _define(
      'workspace_move',
      '移动或重命名文件或目录。',
      {'source': _path, 'destination': _path},
      ['source', 'destination'],
    ),
    _define('workspace_delete', '删除文件或空目录。', {'path': _path}, ['path']),
  ]);
}
