import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/lorebook.dart';
import '../notifiers/lorebook_notifier.dart';

/// 只修改角色编辑草稿，实际绑定随角色一起保存。
class CharacterLorebookCard extends ConsumerWidget {
  const CharacterLorebookCard({
    super.key,
    required this.ids,
    required this.onChanged,
  });

  final List<String> ids;
  final ValueChanged<List<String>>? onChanged;

  Future<void> _pick(BuildContext context) async {
    final selected = await showDialog<List<String>>(
      context: context,
      builder: (_) => _LorebookPicker(ids: ids),
    );
    if (selected != null) onChanged?.call(selected);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(lorebooksProvider);
    final books = <String, Lorebook>{
      for (final book in state.asData?.value.items ?? []) book.id: book,
    };
    return Card(
      key: const ValueKey('character-lorebook-card'),
      elevation: 0,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.auto_stories_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '绑定世界书',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                TextButton.icon(
                  key: const ValueKey('add-character-lorebook'),
                  onPressed: onChanged == null ? null : () => _pick(context),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('添加'),
                ),
              ],
            ),
            const Text('此角色回复时激活；绑定变更随角色一起保存。'),
            if (state.isLoading) const LinearProgressIndicator(),
            if (state.hasError)
              Row(
                children: [
                  const Expanded(child: Text('世界书加载失败，已有绑定已保留。')),
                  TextButton(
                    onPressed: () => ref.invalidate(lorebooksProvider),
                    child: const Text('重试'),
                  ),
                ],
              ),
            if (state.asData?.value.issues.isNotEmpty ?? false)
              const Text('部分世界书无法读取，已有引用仍会保留。'),
            if (ids.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text('尚未绑定世界书'),
              ),
            for (final (index, id) in ids.indexed)
              ListTile(
                key: ValueKey('character-lorebook-$id'),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  books[id]?.name ??
                      (state.isLoading || state.hasError
                          ? '世界书：$id'
                          : '世界书不可用'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle:
                    books[id] == null
                        ? Text(id)
                        : Text('${books[id]!.entries.length} 个条目'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (ids.length > 1)
                      IconButton(
                        tooltip: '上移绑定',
                        onPressed:
                            onChanged == null || index == 0
                                ? null
                                : () {
                                  final next = List<String>.of(ids);
                                  next.insert(index - 1, next.removeAt(index));
                                  onChanged!(next);
                                },
                        icon: const Icon(Icons.arrow_upward_rounded),
                      ),
                    IconButton(
                      tooltip: '移除绑定',
                      onPressed:
                          onChanged == null
                              ? null
                              : () => onChanged!(
                                ids.where((item) => item != id).toList(),
                              ),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LorebookPicker extends ConsumerStatefulWidget {
  const _LorebookPicker({required this.ids});
  final List<String> ids;

  @override
  ConsumerState<_LorebookPicker> createState() => _LorebookPickerState();
}

class _LorebookPickerState extends ConsumerState<_LorebookPicker> {
  late final List<String> _ids = List.of(widget.ids);

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(lorebooksProvider);
    return AlertDialog(
      title: const Text('选择世界书'),
      content: SizedBox(
        width: 440,
        height: 360,
        child: state.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error:
              (_, __) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('无法加载世界书'),
                    TextButton(
                      onPressed: () => ref.invalidate(lorebooksProvider),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
          data:
              (collection) => ListView(
                children: [
                  if (collection.issues.isNotEmpty)
                    const Text('部分世界书无法读取，已有绑定不会被清除。'),
                  if (collection.items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('没有可选的世界书，请先从侧边栏进入世界书管理创建。'),
                    ),
                  for (final book in collection.items)
                    CheckboxListTile(
                      key: ValueKey('pick-lorebook-${book.id}'),
                      title: Text(book.name),
                      subtitle: Text('${book.entries.length} 个条目'),
                      value: _ids.contains(book.id),
                      onChanged:
                          (selected) => setState(() {
                            if (selected == true) {
                              _ids.add(book.id);
                            } else {
                              _ids.remove(book.id);
                            }
                          }),
                    ),
                ],
              ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('confirm-lorebook-selection'),
          onPressed:
              state.hasValue && !state.hasError
                  ? () => Navigator.pop(context, _ids)
                  : null,
          child: const Text('完成'),
        ),
      ],
    );
  }
}
