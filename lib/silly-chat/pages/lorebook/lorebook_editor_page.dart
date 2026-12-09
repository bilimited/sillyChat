import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../models/lorebook.dart';
import '../../notifiers/lorebook_notifier.dart';
import 'lorebook_entry_page.dart';

class LorebookEditorPage extends ConsumerStatefulWidget {
  const LorebookEditorPage({super.key, this.lorebook});
  final Lorebook? lorebook;

  @override
  ConsumerState<LorebookEditorPage> createState() => _LorebookEditorPageState();
}

class _LorebookEditorPageState extends ConsumerState<LorebookEditorPage> {
  final _form = GlobalKey<FormState>();
  late final String _id;
  late final TextEditingController _name;
  late final List<LorebookEntry> _entries;
  bool _saving = false;
  bool _leaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _id = widget.lorebook?.id ?? const Uuid().v4();
    _name = TextEditingController(text: widget.lorebook?.name ?? '')
      ..addListener(_changed);
    _entries = List.of(widget.lorebook?.entries ?? []);
  }

  void _changed() => setState(() {});

  bool get _dirty =>
      _name.text != (widget.lorebook?.name ?? '') ||
      jsonEncode(_entries.map((entry) => entry.toJson()).toList()) !=
          jsonEncode(
            (widget.lorebook?.entries ?? <LorebookEntry>[])
                .map((entry) => entry.toJson())
                .toList(),
          );

  @override
  void dispose() {
    _name.removeListener(_changed);
    _name.dispose();
    super.dispose();
  }

  void _finish([Lorebook? book]) {
    setState(() => _leaving = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context, book);
    });
  }

  Future<void> _close() async {
    if (_saving) return;
    if (_dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder:
            (context) => AlertDialog(
              title: const Text('放弃未保存的修改？'),
              content: const Text('世界书名称和条目的修改尚未保存。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('继续编辑'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('放弃修改'),
                ),
              ],
            ),
      );
      if (discard != true || !mounted) return;
    }
    _finish();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final book = Lorebook(
        id: _id,
        name: _name.text.trim(),
        entries: _entries,
      );
      await ref.read(lorebooksProvider.notifier).save(book);
      if (mounted) _finish(book);
    } catch (_) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = '保存失败，修改已保留，请重试。';
        });
    }
  }

  Future<void> _editEntry([int? index]) async {
    final entry = await Navigator.of(context).push<LorebookEntry>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder:
            (_) => LorebookEntryPage(
              entry: index == null ? null : _entries[index],
            ),
      ),
    );
    if (entry == null || !mounted) return;
    setState(() {
      if (index == null) {
        _entries.add(entry);
      } else {
        _entries[index] = entry;
      }
    });
  }

  void _entryAction(int index, String action) {
    setState(() {
      if (action == 'delete') {
        _entries.removeAt(index);
      } else {
        final entry = _entries.removeAt(index);
        _entries.insert(action == 'up' ? index - 1 : index + 1, entry);
      }
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _leaving || (!_saving && !_dirty),
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _close();
    },
    child: Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: _saving ? null : _close),
        title: Text(widget.lorebook == null ? '新建世界书' : '编辑世界书'),
        actions: [
          TextButton.icon(
            key: const ValueKey('save-lorebook'),
            onPressed: _saving ? null : _save,
            icon:
                _saving
                    ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                    : const Icon(Icons.check_rounded),
            label: const Text('保存'),
          ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Form(
              key: _form,
              child: ListView(
                key: const ValueKey('lorebook-editor-form'),
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  TextFormField(
                    key: const ValueKey('lorebook-name'),
                    controller: _name,
                    enabled: !_saving,
                    decoration: const InputDecoration(labelText: '世界书名称'),
                    validator:
                        (value) =>
                            value == null || value.trim().isEmpty
                                ? '请输入世界书名称'
                                : null,
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '条目（${_entries.length}）',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      TextButton.icon(
                        key: const ValueKey('add-lore-entry'),
                        onPressed: _saving ? null : () => _editEntry(),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('添加条目'),
                      ),
                    ],
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('同一插入位置的条目按列表顺序插入。全部修改将在保存世界书后生效。'),
                  ),
                  if (_entries.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 40),
                      child: Center(child: Text('还没有条目，添加一条背景设定吧。')),
                    ),
                  for (final (index, entry) in _entries.indexed)
                    Card(
                      elevation: 0,
                      child: ListTile(
                        key: ValueKey('lore-entry-${entry.id}'),
                        leading: Checkbox(
                          value: entry.enabled,
                          onChanged:
                              _saving
                                  ? null
                                  : (enabled) => setState(
                                    () =>
                                        _entries[index] = entry.copyWith(
                                          enabled: enabled,
                                        ),
                                  ),
                        ),
                        title: Text(
                          entry.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${lorebookPositionLabel(entry.position)} · ${entry.role.name}\n${entry.content.trim().isEmpty ? '正文为空，将跳过' : entry.content}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: _saving ? null : () => _editEntry(index),
                        trailing: PopupMenuButton<String>(
                          key: ValueKey('lore-entry-menu-${entry.id}'),
                          enabled: !_saving,
                          tooltip: '条目操作',
                          onSelected: (action) => _entryAction(index, action),
                          itemBuilder:
                              (_) => [
                                PopupMenuItem(
                                  value: 'up',
                                  enabled: index > 0,
                                  child: const Text('上移'),
                                ),
                                PopupMenuItem(
                                  value: 'down',
                                  enabled: index < _entries.length - 1,
                                  child: const Text('下移'),
                                ),
                                const PopupMenuItem(
                                  value: 'delete',
                                  child: Text('删除条目'),
                                ),
                              ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
