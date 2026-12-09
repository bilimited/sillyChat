import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/lorebook.dart';
import '../../notifiers/lorebook_notifier.dart';
import '../../notifiers/settings_notifier.dart';
import 'lorebook_editor_page.dart';

class LorebookListPage extends ConsumerStatefulWidget {
  const LorebookListPage({super.key});

  @override
  ConsumerState<LorebookListPage> createState() => _LorebookListPageState();
}

class _LorebookListPageState extends ConsumerState<LorebookListPage> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('操作失败，请重试')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _edit([Lorebook? book]) => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => LorebookEditorPage(lorebook: book)));

  Future<void> _toggle(String id, bool active) => _run(() async {
    final ids = (await ref.read(settingsProvider.future)).globalLorebookIds;
    await ref
        .read(settingsProvider.notifier)
        .setGlobalLorebookIds(
          active
              ? [...ids.where((item) => item != id), id]
              : ids.where((item) => item != id),
        );
  });

  Future<void> _delete(Lorebook book) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('删除世界书？'),
            content: Text('“${book.name}”及其条目将被删除。角色、聊天和全局设置中的引用会保留，并显示为不可用。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('删除'),
              ),
            ],
          ),
    );
    if (confirmed == true && mounted) {
      await _run(() => ref.read(lorebooksProvider.notifier).delete(book.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final books = ref.watch(lorebooksProvider);
    final settings = ref.watch(settingsProvider);
    final activeIds = settings.asData?.value.globalLorebookIds ?? <String>[];
    return Scaffold(
      appBar: AppBar(title: const Text('世界书')),
      body: SafeArea(
        child: books.when(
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
          data: (collection) {
            final unavailable = activeIds.where(
              (id) => !collection.items.any((book) => book.id == id),
            );
            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(bottom: 16),
                      child: Text('全局激活的世界书会用于所有聊天。点击世界书可编辑条目。'),
                    ),
                    if (settings.isLoading) const LinearProgressIndicator(),
                    if (settings.hasError)
                      ListTile(
                        leading: const Icon(Icons.error_outline),
                        title: const Text('无法读取全局激活设置'),
                        trailing: TextButton(
                          onPressed: () => ref.invalidate(settingsProvider),
                          child: const Text('重试'),
                        ),
                      ),
                    if (collection.issues.isNotEmpty)
                      ListTile(
                        leading: const Icon(Icons.warning_amber_rounded),
                        title: Text(
                          '有 ${collection.issues.length} 个世界书文件无法读取，原文件已保留。',
                        ),
                        subtitle: Text(
                          collection.issues.map((issue) => issue.id).join('、'),
                        ),
                        trailing: TextButton(
                          onPressed:
                              _busy
                                  ? null
                                  : () => _run(
                                    () =>
                                        ref
                                            .read(lorebooksProvider.notifier)
                                            .reload(),
                                  ),
                          child: const Text('重试'),
                        ),
                      ),
                    for (final id in unavailable)
                      Card(
                        elevation: 0,
                        child: ListTile(
                          title: const Text('全局激活的世界书不可用'),
                          subtitle: Text(id),
                          leading: const Icon(Icons.link_off_rounded),
                          trailing: IconButton(
                            tooltip: '移除全局引用',
                            onPressed: _busy ? null : () => _toggle(id, false),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ),
                      ),
                    if (collection.items.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 64),
                        child: Column(
                          children: [
                            Icon(Icons.auto_stories_outlined, size: 56),
                            SizedBox(height: 16),
                            Text('还没有世界书'),
                            SizedBox(height: 8),
                            Text('创建世界书，记录背景设定与通用规则。'),
                          ],
                        ),
                      ),
                    for (final book in collection.items)
                      Card(
                        elevation: 0,
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Column(
                          children: [
                            ListTile(
                              key: ValueKey('lorebook-${book.id}'),
                              leading: const Icon(Icons.auto_stories_outlined),
                              title: Text(
                                book.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${book.entries.length} 个条目 · ${book.entries.where((entry) => entry.enabled).length} 个已启用',
                              ),
                              onTap: _busy ? null : () => _edit(book),
                              trailing: IconButton(
                                tooltip: '删除世界书',
                                onPressed: _busy ? null : () => _delete(book),
                                icon: const Icon(Icons.delete_outline_rounded),
                              ),
                            ),
                            SwitchListTile(
                              key: ValueKey('global-lorebook-${book.id}'),
                              title: const Text('全局激活'),
                              value: activeIds.contains(book.id),
                              onChanged:
                                  _busy ||
                                          !settings.hasValue ||
                                          settings.hasError
                                      ? null
                                      : (active) => _toggle(book.id, active),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('create-lorebook'),
        onPressed: _busy ? null : () => _edit(),
        icon: const Icon(Icons.add_rounded),
        label: const Text('新建世界书'),
      ),
    );
  }
}
