import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../models/preset.dart';
import '../../models/conversation.dart';
import '../../notifiers/chat_notifier.dart';
import '../../notifiers/chat_context.dart';
import '../../notifiers/preset_notifier.dart';
import 'preset_preview_dialog.dart';

class PresetEditorPage extends ConsumerStatefulWidget {
  const PresetEditorPage({
    super.key,
    required this.kind,
    this.characterId,
    this.conversationId,
  });
  final PresetKind kind;
  final String? characterId;
  final String? conversationId;

  @override
  ConsumerState<PresetEditorPage> createState() => _PresetEditorPageState();
}

class _PresetEditorPageState extends ConsumerState<PresetEditorPage> {
  List<PromptEntry> _entries = [];
  bool _loaded = false;
  bool _dirty = false;
  bool _saving = false;
  bool _leaving = false;
  String? _error;

  Preset _draft() => Preset.builtIn(widget.kind).copyWith(entries: _entries);

  Future<void> _reset() async {
    final notifier = ref.read(presetsProvider.notifier);
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('重置预设？'),
            content: const Text('恢复此预设的默认条目并立即保存，当前修改将被替换。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('重置'),
              ),
            ],
          ),
    );
    if (confirmed != true || !mounted || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await notifier.reset(widget.kind);
      if (mounted)
        setState(() {
          _entries = Preset.builtIn(widget.kind).entries.toList();
          _loaded = true;
          _dirty = false;
        });
    } catch (error) {
      if (mounted) setState(() => _error = '重置失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _leave() async {
    if (_saving) return;
    final discard = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('放弃未保存的修改？'),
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
    if (discard == true && mounted) {
      setState(() => _leaving = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context);
      });
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final notifier = ref.read(presetsProvider.notifier);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await notifier.save(_draft());
      if (mounted) {
        setState(() {
          _dirty = false;
          _leaving = true;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.pop(context, true);
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = '保存失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit([PromptEntry? entry, bool slot = false]) async {
    final result = await showDialog<PromptEntry>(
      context: context,
      barrierDismissible: false,
      builder:
          (_) => _EntryDialog(
            entry:
                entry ??
                (slot
                    ? LorebookSlotPromptEntry(
                      id: const Uuid().v4(),
                      name: '世界书插槽',
                      slotKey: '',
                    )
                    : null),
            usedSlots: {
              for (final item in _entries.whereType<LorebookSlotPromptEntry>())
                if (item.id != entry?.id) item.slotKey,
            },
          ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _dirty = true;
      if (entry == null) {
        _entries.add(result);
      } else {
        _entries[_entries.indexWhere((e) => e.id == entry.id)] = result;
      }
    });
  }

  void _preview() {
    try {
      final preset = _draft();
      final id = widget.conversationId;
      final current =
          id == null ? null : ref.read(chatProvider(id)).asData?.value;
      final matchingMode =
          (widget.kind == PresetKind.group) == (current is GroupConversation);
      showDialog<void>(
        context: context,
        builder:
            (_) => PresetPreviewDialog(
              preset: preset,
              characterId: widget.characterId,
              conversationId: matchingMode ? id : null,
            ),
      );
    } catch (error) {
      setState(() => _error = '$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(presetsProvider);
    final defaults = Preset.builtIn(widget.kind);
    final saved =
        snapshot.asData?.value.items
            .where((preset) => preset.id == defaults.id)
            .firstOrNull;
    if (!_loaded && saved != null) {
      _entries = saved.entries.toList();
      _loaded = true;
    }
    final warnings = <String>{
      for (final entry in _entries.whereType<TextPromptEntry>())
        ...renderPromptText(entry.content, {
          for (final key in promptVariables.keys) key: '',
        }).unknownVariables,
    };
    final hasHistory = _entries.any(
      (e) => e is HistoryPromptEntry && e.enabled,
    );
    return PopScope(
      canPop: !_saving && (!_dirty || _leaving),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            defaults.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            IconButton(
              tooltip: '预览消息',
              onPressed: _saving || !_loaded ? null : _preview,
              icon: const Icon(Icons.preview_outlined),
            ),
            IconButton(
              key: const ValueKey('reset-preset'),
              tooltip: '重置预设',
              onPressed: _saving ? null : _reset,
              icon: const Icon(Icons.restore),
            ),
            TextButton(
              key: const ValueKey('save-preset'),
              onPressed: _saving || !_loaded ? null : _save,
              child: const Text('保存'),
            ),
          ],
        ),
        body:
            !_loaded
                ? Center(
                  child:
                      snapshot.isLoading
                          ? const CircularProgressIndicator()
                          : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Padding(
                                padding: EdgeInsets.all(16),
                                child: Text('预设读取失败，原文件已保留。可重试，或使用右上角按钮重置。'),
                              ),
                              if (_error != null) Text(_error!),
                              TextButton(
                                onPressed:
                                    () => ref.invalidate(presetsProvider),
                                child: const Text('重试'),
                              ),
                            ],
                          ),
                )
                : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 800),
                    child: ReorderableListView.builder(
                      header: Column(
                        children: [
                          if (_saving) const LinearProgressIndicator(),
                          ExpansionTile(
                            title: const Text('占位符说明'),
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(16),
                                child: SelectableText(
                                  [
                                    for (final entry in promptVariables.entries)
                                      '{{${entry.key}}}：${entry.value}',
                                    r'使用 \{{char}} 输出字面量 {{char}}。只替换条目正文一次，不处理聊天历史。',
                                  ].join('\n'),
                                ),
                              ),
                            ],
                          ),
                          if (!hasHistory)
                            const Padding(
                              padding: EdgeInsets.all(8),
                              child: Text('本次请求不包含聊天历史'),
                            ),
                          if (warnings.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text('未知占位符将保留原文：${warnings.join('、')}'),
                            ),
                          if (_error != null)
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                _error!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                        ],
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      buildDefaultDragHandles: false,
                      itemCount: _entries.length,
                      onReorder: (oldIndex, newIndex) {
                        if (_saving) return;
                        setState(() {
                          if (newIndex > oldIndex) newIndex--;
                          _entries.insert(
                            newIndex,
                            _entries.removeAt(oldIndex),
                          );
                          _dirty = true;
                        });
                      },
                      itemBuilder: (context, index) {
                        final entry = _entries[index];
                        return Card(
                          key: ValueKey(entry.id),
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                            ),
                            leading: ReorderableDragStartListener(
                              index: index,
                              enabled: !_saving,
                              child: const Padding(
                                padding: EdgeInsets.all(12),
                                child: Icon(Icons.drag_handle),
                              ),
                            ),
                            title: Text(entry.name),
                            subtitle: Text(
                              switch (entry) {
                                TextPromptEntry() =>
                                  '${entry.role.name} · ${entry.content}',
                                HistoryPromptEntry() => '展开聊天历史，保留每条消息',
                                LorebookSlotPromptEntry() =>
                                  '世界书插槽 · ${entry.slotKey}',
                              },
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: _saving ? null : () => _edit(entry),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Switch(
                                  key: ValueKey('enable-${entry.id}'),
                                  value: entry.enabled,
                                  onChanged:
                                      _saving
                                          ? null
                                          : (value) => setState(() {
                                            _entries[index] = entry.copyWith(
                                              enabled: value,
                                            );
                                            _dirty = true;
                                          }),
                                ),
                                PopupMenuButton<String>(
                                  enabled: !_saving,
                                  onSelected:
                                      (action) => setState(() {
                                        if (action == 'copy') {
                                          _entries.insert(
                                            index + 1,
                                            entry.copyWith(
                                              id: const Uuid().v4(),
                                              name: '${entry.name} 副本',
                                            ),
                                          );
                                        } else {
                                          _entries.removeAt(index);
                                        }
                                        _dirty = true;
                                      }),
                                  itemBuilder:
                                      (_) => [
                                        if (entry is TextPromptEntry)
                                          const PopupMenuItem(
                                            value: 'copy',
                                            child: Text('复制条目'),
                                          ),
                                        const PopupMenuItem(
                                          value: 'delete',
                                          child: Text('删除条目'),
                                        ),
                                      ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                      footer: SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Wrap(
                            spacing: 12,
                            children: [
                              OutlinedButton.icon(
                                key: const ValueKey('add-prompt-entry'),
                                onPressed: _saving ? null : () => _edit(),
                                icon: const Icon(Icons.add),
                                label: const Text('添加提示词'),
                              ),
                              TextButton(
                                key: const ValueKey('add-lorebook-slot'),
                                onPressed:
                                    _saving ? null : () => _edit(null, true),
                                child: const Text('添加世界书插槽'),
                              ),
                              TextButton(
                                onPressed:
                                    _saving ||
                                            _entries.any(
                                              (e) => e is HistoryPromptEntry,
                                            )
                                        ? null
                                        : () => setState(() {
                                          _entries.add(
                                            HistoryPromptEntry(
                                              id: const Uuid().v4(),
                                              name: '聊天历史',
                                            ),
                                          );
                                          _dirty = true;
                                        }),
                                child: const Text('添加聊天历史'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
      ),
    );
  }
}

class _EntryDialog extends StatefulWidget {
  const _EntryDialog({this.entry, this.usedSlots = const {}});
  final PromptEntry? entry;
  final Set<String> usedSlots;
  @override
  State<_EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<_EntryDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.entry?.name ?? '新提示词');
  late final _content = TextEditingController(
    text: switch (widget.entry) {
      TextPromptEntry(:final content) => content,
      _ => '',
    },
  );
  late PromptRole _role = switch (widget.entry) {
    TextPromptEntry(:final role) => role,
    _ => PromptRole.system,
  };
  late final _slotKey = TextEditingController(
    text: switch (widget.entry) {
      LorebookSlotPromptEntry(:final slotKey) => slotKey,
      _ => '',
    },
  );
  @override
  void dispose() {
    _name.dispose();
    _content.dispose();
    _slotKey.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(switch (widget.entry) {
      HistoryPromptEntry() => '编辑历史条目',
      LorebookSlotPromptEntry() => '编辑世界书插槽',
      _ => '编辑提示词',
    }),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                key: const ValueKey('entry-name'),
                controller: _name,
                decoration: const InputDecoration(labelText: '条目名称'),
                validator:
                    (value) =>
                        value == null || value.trim().isEmpty ? '请输入名称' : null,
              ),
              if (widget.entry is LorebookSlotPromptEntry)
                TextFormField(
                  key: const ValueKey('entry-slot-key'),
                  controller: _slotKey,
                  decoration: const InputDecoration(labelText: '插槽键'),
                  validator: (value) {
                    final key = value?.trim() ?? '';
                    if (key.isEmpty) return '请输入插槽键';
                    if (widget.usedSlots.contains(key)) return '插槽键已存在';
                    return null;
                  },
                ),
              if (widget.entry == null || widget.entry is TextPromptEntry) ...[
                DropdownButtonFormField<PromptRole>(
                  initialValue: _role,
                  decoration: const InputDecoration(labelText: '消息角色'),
                  items: [
                    for (final role in PromptRole.values)
                      DropdownMenuItem(value: role, child: Text(role.name)),
                  ],
                  onChanged: (value) => setState(() => _role = value!),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('entry-content'),
                  controller: _content,
                  minLines: 4,
                  maxLines: 10,
                  decoration: const InputDecoration(
                    labelText: '正文',
                    alignLabelWithHint: true,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const ValueKey('save-entry'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          final entry = widget.entry;
          Navigator.pop(context, switch (entry) {
            HistoryPromptEntry() => entry.copyWith(name: _name.text.trim()),
            LorebookSlotPromptEntry() => entry.copyWith(
              name: _name.text.trim(),
              slotKey: _slotKey.text.trim(),
            ),
            _ => TextPromptEntry(
              id: entry?.id ?? const Uuid().v4(),
              name: _name.text.trim(),
              enabled: entry?.enabled ?? true,
              role: _role,
              content: _content.text,
            ),
          });
        },
        child: const Text('确定'),
      ),
    ],
  );
}
