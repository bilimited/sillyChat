import 'workspace_path.dart';

/// 权限只属于助手。工具 ID 和目录都是字符串；目录规则匹配整段子树。
final class ToolPermissions {
  const ToolPermissions.all()
    : allTools = true,
      toolIds = const [],
      allowedDirectories = const ['.'],
      deniedDirectories = const [];

  const ToolPermissions.none()
    : allTools = false,
      toolIds = const [],
      allowedDirectories = const [],
      deniedDirectories = const [];

  factory ToolPermissions({
    required bool allTools,
    Iterable<String> toolIds = const [],
    Iterable<String> allowedDirectories = const ['.'],
    Iterable<String> deniedDirectories = const [],
  }) {
    final ids = List<String>.unmodifiable(toolIds);
    if (ids.any((id) => id.trim().isEmpty) ||
        ids.toSet().length != ids.length) {
      throw const FormatException('工具 ID 不能为空或重复');
    }
    List<String> paths(Iterable<String> values) =>
        List.unmodifiable(values.map(WorkspacePath.validate).toSet());
    return ToolPermissions._(
      allTools,
      ids,
      paths(allowedDirectories),
      paths(deniedDirectories),
    );
  }

  const ToolPermissions._(
    this.allTools,
    this.toolIds,
    this.allowedDirectories,
    this.deniedDirectories,
  );

  final bool allTools;
  final List<String> toolIds;
  final List<String> allowedDirectories;
  final List<String> deniedDirectories;

  factory ToolPermissions.fromJson(Map<String, dynamic> json) {
    if (json['allTools'] is! bool ||
        json['toolIds'] is! List ||
        json['allowedDirectories'] is! List ||
        json['deniedDirectories'] is! List) {
      throw const FormatException('无效的工具授权配置');
    }
    return ToolPermissions(
      allTools: json['allTools'] as bool,
      toolIds: (json['toolIds'] as List).cast<String>(),
      allowedDirectories: (json['allowedDirectories'] as List).cast<String>(),
      deniedDirectories: (json['deniedDirectories'] as List).cast<String>(),
    );
  }

  Map<String, dynamic> toJson() => {
    'allTools': allTools,
    'toolIds': toolIds,
    'allowedDirectories': allowedDirectories,
    'deniedDirectories': deniedDirectories,
  };

  bool permitsTool(String id) => allTools || toolIds.contains(id);

  bool _within(String parent, String path, bool caseSensitive) {
    if (!caseSensitive) {
      parent = parent.toLowerCase();
      path = path.toLowerCase();
    }
    return parent == '.' || parent == path || path.startsWith('$parent/');
  }

  bool permitsPath(String path, {bool caseSensitive = true}) {
    WorkspacePath.validate(path);
    return !deniedDirectories.any((dir) => _within(dir, path, caseSensitive)) &&
        allowedDirectories.any((dir) => _within(dir, path, caseSensitive));
  }

  /// 可列出允许目录的祖先以供导航，但结果只能包含通向授权目录的项目。
  bool canList(String path, {bool caseSensitive = true}) {
    WorkspacePath.validate(path);
    return !deniedDirectories.any((dir) => _within(dir, path, caseSensitive)) &&
        allowedDirectories.any(
          (dir) =>
              _within(dir, path, caseSensitive) ||
              _within(path, dir, caseSensitive),
        );
  }

  /// 禁止通过移动父目录绕过被禁止子目录；目标路径也按同一规则检查。
  bool permitsSubtree(String path, {bool caseSensitive = true}) =>
      permitsPath(path, caseSensitive: caseSensitive) &&
      !deniedDirectories.any((dir) => _within(path, dir, caseSensitive));
}
