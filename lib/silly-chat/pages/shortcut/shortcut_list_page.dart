import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/shortcut.dart';
import '../../notifiers/shortcut_notifier.dart';
import '../../widgets/shortcut_editor_dialog.dart';

/// 快捷指令的增删改与排序；内容只插入输入框，不参与发送协议。
class ShortcutListPage extends ConsumerWidget {
  const ShortcutListPage({super.key});

  void _notice(BuildContext context, String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final content = await showDialog<String>(
      context: context,
      builder: (_) => const ShortcutEditorDialog(),
    );
    if (content == null) return;
    try {
      await ref.read(shortcutsProvider.notifier).add(content);
    } catch (error) {
      if (context.mounted) {
        _notice(context, switch (error) {
          FormatException(:final message) => message,
          _ => '保存失败，请重试',
        });
      }
    }
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    Shortcut shortcut,
  ) async {
    final content = await showDialog<String>(
      context: context,
      builder: (_) => ShortcutEditorDialog(shortcut: shortcut),
    );
    if (content == null) return;
    try {
      await ref
          .read(shortcutsProvider.notifier)
          .updateContent(shortcut.id, content);
    } catch (error) {
      if (context.mounted) {
        _notice(context, switch (error) {
          FormatException(:final message) => message,
          StateError(:final message) => message,
          _ => '保存失败，请重试',
        });
      }
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    Shortcut shortcut,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (dialog) => AlertDialog(
            title: const Text('删除快捷指令？'),
            content: Text('将从输入框菜单中移除：${shortcut.name}'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialog).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialog).pop(true),
                child: const Text('删除'),
              ),
            ],
          ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(shortcutsProvider.notifier).deleteAndCompact(shortcut.id);
    } catch (_) {
      if (context.mounted) _notice(context, '删除失败，请重试');
    }
  }

  Future<void> _reorder(
    BuildContext context,
    WidgetRef ref,
    List<Shortcut> shortcuts,
    int oldIndex,
    int newIndex,
  ) async {
    final ids = shortcuts.map((shortcut) => shortcut.id).toList();
    final moved = ids.removeAt(oldIndex);
    ids.insert(newIndex > oldIndex ? newIndex - 1 : newIndex, moved);
    try {
      await ref.read(shortcutsProvider.notifier).reorder(ids);
    } catch (error) {
      if (context.mounted) {
        _notice(context, switch (error) {
          StateError(:final message) => message,
          _ => '排序保存失败，请重试',
        });
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shortcuts = ref.watch(sortedShortcutsProvider);
    final collection = ref.watch(shortcutsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('快捷指令')),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('create-shortcut'),
        onPressed: () => _create(context, ref),
        icon: const Icon(Icons.add),
        label: const Text('新建'),
      ),
      body: shortcuts.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error:
            (_, __) => Center(
              child: TextButton(
                onPressed: () => ref.invalidate(shortcutsProvider),
                child: const Text('快捷指令读取失败，重试'),
              ),
            ),
        data: (items) {
          final issues = collection.asData?.value.issues ?? const [];
          return ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
            buildDefaultDragHandles: false,
            header: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 0, 4, 12),
                  child: Text(
                    '在输入框输入 / 即可呼出；选中消息文字后长按或右键也能直接添加。',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
                if (issues.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                    child: Text(
                      '有 ${issues.length} 个指令文件无法读取，原文件已保留。',
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (items.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Text('还没有快捷指令', textAlign: TextAlign.center),
                  ),
              ],
            ),
            itemCount: items.length,
            onReorder:
                (oldIndex, newIndex) =>
                    _reorder(context, ref, items, oldIndex, newIndex),
            itemBuilder: (context, index) {
              final shortcut = items[index];
              return Card(
                key: ValueKey('shortcut-${shortcut.id}'),
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: ReorderableDragStartListener(
                    index: index,
                    child: const Icon(Icons.drag_handle),
                  ),
                  // 名称由内容首行派生，只展示内容本身，避免同一段文字出现两次。
                  title: Text(
                    shortcut.content,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: PopupMenuButton<String>(
                    tooltip: '更多操作',
                    onSelected:
                        (action) => switch (action) {
                          'edit' => _edit(context, ref, shortcut),
                          _ => _delete(context, ref, shortcut),
                        },
                    itemBuilder:
                        (_) => const [
                          PopupMenuItem(value: 'edit', child: Text('编辑')),
                          PopupMenuItem(value: 'delete', child: Text('删除')),
                        ],
                  ),
                  onTap: () => _edit(context, ref, shortcut),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
