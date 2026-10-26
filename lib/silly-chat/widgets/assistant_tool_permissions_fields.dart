import 'package:flutter/material.dart';

import '../models/workspace_path.dart';
import '../tools/workspace_tool_definitions.dart';
import '../tools/comfy_tools.dart';

/// 仍属于角色编辑草稿，随角色的明确保存一起提交。
class AssistantToolPermissionsFields extends StatelessWidget {
  const AssistantToolPermissionsFields({
    super.key,
    required this.allTools,
    required this.toolIds,
    required this.allowedDirectories,
    required this.deniedDirectories,
    required this.onAllToolsChanged,
    required this.onToolChanged,
    required this.enabled,
  });

  final bool allTools;
  final Set<String> toolIds;
  final TextEditingController allowedDirectories;
  final TextEditingController deniedDirectories;
  final ValueChanged<bool> onAllToolsChanged;
  final void Function(String, bool) onToolChanged;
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
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('工具与文件授权', style: Theme.of(context).textTheme.titleMedium),
          SwitchListTile(
            key: const ValueKey('assistant-all-tools'),
            contentPadding: EdgeInsets.zero,
            title: const Text('允许全部工具'),
            subtitle: const Text('开启后也会允许以后新增的工具'),
            value: allTools,
            onChanged: enabled ? onAllToolsChanged : null,
          ),
          if (!allTools) ...[
            const Text('仅允许勾选的工具；全部取消即禁用工具。'),
            for (final id in {
              ...WorkspaceToolDefinitions.labels.keys,
              ...ComfyTools.labels.keys,
              ...toolIds,
            })
              CheckboxListTile(
                key: ValueKey('tool-$id'),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  WorkspaceToolDefinitions.labels[id] ??
                      ComfyTools.labels[id] ??
                      '暂不可用：$id',
                ),
                value: toolIds.contains(id),
                onChanged:
                    enabled
                        ? (value) => onToolChanged(id, value == true)
                        : null,
              ),
          ],
          const SizedBox(height: 12),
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
        ],
      ),
    ),
  );
}
