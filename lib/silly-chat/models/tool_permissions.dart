import 'tool_category.dart';
import 'workspace_path.dart';

/// 权限只属于助手。授权按工具类别划分，目录规则只对工作空间类工具生效。
final class ToolPermissions {
  const ToolPermissions.all()
    : allTools = true,
      categories = const {
        ToolCategory.data,
        ToolCategory.chat,
        ToolCategory.workspace,
        ToolCategory.web,
        ToolCategory.comfy,
      },
      allowedDirectories = const ['.'],
      deniedDirectories = const [];

  const ToolPermissions.none()
    : allTools = false,
      categories = const {},
      allowedDirectories = const [],
      deniedDirectories = const [];

  factory ToolPermissions({
    required bool allTools,
    Iterable<ToolCategory> categories = const [],
    Iterable<String> allowedDirectories = const ['.'],
    Iterable<String> deniedDirectories = const [],
  }) {
    List<String> paths(Iterable<String> values) =>
        List.unmodifiable(values.map(WorkspacePath.validate).toSet());
    return ToolPermissions._(
      allTools,
      Set.unmodifiable(categories),
      paths(allowedDirectories),
      paths(deniedDirectories),
    );
  }

  const ToolPermissions._(
    this.allTools,
    this.categories,
    this.allowedDirectories,
    this.deniedDirectories,
  );

  final bool allTools;
  final Set<ToolCategory> categories;
  final List<String> allowedDirectories;
  final List<String> deniedDirectories;

  factory ToolPermissions.fromJson(Map<String, dynamic> json) {
    if (json['allTools'] is! bool) {
      throw const FormatException('无效的工具授权配置');
    }
    final allTools = json['allTools'] as bool;
    final categories = <ToolCategory>{};
    if (json['categories'] is List) {
      for (final value in json['categories'] as List) {
        if (value is! String) throw const FormatException('无效的工具类别');
        final category = ToolCategory.fromId(value);
        // 未知类别可能来自更新版本，忽略即可，不影响其余授权。
        if (category != null) categories.add(category);
      }
    }
    // v5 及更早版本按单个工具授权；升级时按前缀折算成类别。
    if (json['toolIds'] is List) {
      for (final value in json['toolIds'] as List) {
        if (value is! String) continue;
        if (value.startsWith('workspace_')) {
          categories.add(ToolCategory.workspace);
        } else if (value.startsWith('comfy_')) {
          categories.add(ToolCategory.comfy);
        }
      }
    }
    List<String> directories(Object? value, List<String> fallback) {
      if (value == null) return fallback;
      if (value is! List) throw const FormatException('无效的目录授权');
      return value.cast<String>();
    }

    return ToolPermissions(
      allTools: allTools,
      categories: allTools ? ToolCategory.values : categories,
      allowedDirectories: directories(json['allowedDirectories'], const ['.']),
      deniedDirectories: directories(json['deniedDirectories'], const []),
    );
  }

  Map<String, dynamic> toJson() => {
    'allTools': allTools,
    'categories': [
      for (final category in ToolCategory.values)
        if (categories.contains(category)) category.id,
    ],
    'allowedDirectories': allowedDirectories,
    'deniedDirectories': deniedDirectories,
  };

  bool permits(ToolCategory category) =>
      allTools || categories.contains(category);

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
