import 'package:material_ui/material_ui.dart';

import '../models/tool_category.dart';
import '../models/workspace_path.dart';

/// 仍属于角色编辑草稿，随角色的明确保存一起提交。
class AssistantToolPermissionsFields extends StatelessWidget {
  const AssistantToolPermissionsFields({
    super.key,
    required this.allTools,
    required this.categories,
    required this.allowedDirectories,
    required this.deniedDirectories,
    required this.onAllToolsChanged,
    required this.onCategoryChanged,
    required this.enabled,
  });

  final bool allTools;
  final Set<ToolCategory> categories;
  final TextEditingController allowedDirectories;
  final TextEditingController deniedDirectories;
  final ValueChanged<bool> onAllToolsChanged;
  final void Function(ToolCategory, bool) onCategoryChanged;
  final bool enabled;

  static List<String> parseDirectories(String text) =>
      text
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toSet()
          .toList();

  String? _validate(String? text) {
    try {
      for (final path in parseDirectories(text ?? '')) {
        WorkspacePath.validate(path);
      }
      return null;
    } on FormatException catch (error) {
      return error.message;
    }
  }

  @override
  Widget build(BuildContext context) {
    final workspaceEnabled =
        allTools || categories.contains(ToolCategory.workspace);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('工具授权', style: Theme.of(context).textTheme.titleMedium),
            SwitchListTile(
              key: const ValueKey('assistant-all-tools'),
              contentPadding: EdgeInsets.zero,
              title: const Text('允许全部工具'),
              subtitle: const Text('开启后也会允许以后新增的工具类别'),
              value: allTools,
              onChanged: enabled ? onAllToolsChanged : null,
            ),
            if (!allTools) ...[
              const Text('仅允许勾选的类别；全部取消即禁用工具。'),
              for (final category in ToolCategory.values)
                CheckboxListTile(
                  key: ValueKey('tool-category-${category.id}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(category.label),
                  subtitle: Text(category.description),
                  value: categories.contains(category),
                  onChanged:
                      enabled
                          ? (value) =>
                              onCategoryChanged(category, value == true)
                          : null,
                ),
            ],
            const SizedBox(height: 12),
            if (workspaceEnabled) ...[
              const Text('目录相对于创作空间，每行一项，包含其全部子目录；禁止规则优先。用户自己管理文件不受这些授权限制。'),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('assistant-allowed-directories'),
                controller: allowedDirectories,
                enabled: enabled,
                minLines: 2,
                maxLines: 5,
                validator: _validate,
                decoration: const InputDecoration(
                  labelText: '允许访问的目录',
                  helperText: '. 表示整个创作空间；留空表示禁止访问文件',
                  hintText: '.\n小说/设定',
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: const ValueKey('assistant-denied-directories'),
                controller: deniedDirectories,
                enabled: enabled,
                minLines: 2,
                maxLines: 5,
                validator: _validate,
                decoration: const InputDecoration(
                  labelText: '禁止访问的目录',
                  hintText: '私密\n小说/未公开',
                ),
              ),
            ] else
              const Text('目录限制只对「工作空间操作」生效，当前类别未开启。'),
          ],
        ),
      ),
    );
  }
}
