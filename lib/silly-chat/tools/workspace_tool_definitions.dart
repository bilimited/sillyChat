import '../api/chat_request.dart';

/// ID 同时用于持久化授权和 API function name，重命名需要显式迁移。
abstract final class WorkspaceToolDefinitions {
  static const labels = {
    'workspace_list': '列出文件',
    'workspace_read': '读取文本',
    'workspace_write': '新建或保存文本',
    'workspace_mkdir': '新建目录',
    'workspace_move': '移动或重命名',
    'workspace_delete': '删除文件或空目录',
  };

  static const _path = {
    'type': 'string',
    'description': '创作空间相对路径，以 / 分隔；根目录为 .',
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
    _define(
      'workspace_list',
      '列出授权范围内的直属文件和目录。不会递归。offset 默认 0，limit 默认 200。',
      {
        'path': _path,
        'offset': _integer(0, 2147483647),
        'limit': _integer(1, 500),
      },
      ['path'],
    ),
    _define(
      'workspace_read',
      '读取 UTF-8 文本及整个文件的 revision。offset 和 limit 以 Unicode 码点计数，默认 0 / 8000；分页读取，文本最多 2 MB。',
      {
        'path': _path,
        'offset': _integer(0, 2147483647),
        'limit': _integer(1, 16000),
      },
      ['path'],
    ),
    _define(
      'workspace_write',
      '写入完整 UTF-8 文本，最多 2 MB。新建时省略 expectedRevision；覆盖必须提供最近读取的 revision。冲突时先重新读取，不能强制覆盖。',
      {
        'path': _path,
        'text': {'type': 'string'},
        'expectedRevision': {'type': 'string', 'pattern': '^[a-f0-9]{64}\$'},
      },
      ['path', 'text'],
    ),
    _define(
      'workspace_mkdir',
      '新建一个目录；父目录必须存在，不覆盖同名项目。',
      {'path': _path},
      ['path'],
    ),
    _define(
      'workspace_move',
      '移动或重命名文件或目录；目标父目录必须存在，不覆盖目标。禁止移动包含被禁止目录的子树。',
      {'source': _path, 'destination': _path},
      ['source', 'destination'],
    ),
    _define(
      'workspace_delete',
      '永久删除文件或空目录。不能删除根目录或非空目录。',
      {'path': _path},
      ['path'],
    ),
  ]);
}
