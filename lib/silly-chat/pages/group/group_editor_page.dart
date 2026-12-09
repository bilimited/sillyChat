import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/chat_group.dart';
import '../../models/character.dart';
import '../../notifiers/chat_group_notifier.dart';
import '../../notifiers/character_notifier.dart';
import '../../widgets/character_avatar.dart';

class GroupEditorPage extends ConsumerStatefulWidget {
  const GroupEditorPage({super.key, this.group});
  final ChatGroup? group;
  @override
  ConsumerState<GroupEditorPage> createState() => _GroupEditorPageState();
}

class _GroupEditorPageState extends ConsumerState<GroupEditorPage> {
  late final _name = TextEditingController(text: widget.group?.name ?? '');
  late final _prompt = TextEditingController(text: widget.group?.prompt ?? '');
  late final _members = [...?widget.group?.memberCharacterIds];
  bool _busy = false;
  bool _leaving = false;
  bool get _dirty =>
      _name.text != (widget.group?.name ?? '') ||
      _prompt.text != (widget.group?.prompt ?? '') ||
      _members.join('\n') !=
          (widget.group?.memberCharacterIds.join('\n') ?? '');
  @override
  void dispose() {
    _name.dispose();
    _prompt.dispose();
    super.dispose();
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
        context: context,
        builder:
            (context) => AlertDialog(
              title: Text(title),
              content: Text(message),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('确认'),
                ),
              ],
            ),
      ) ??
      false;
  void _error(Object error) {
    if (mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('操作失败：$error')));
  }

  Future<void> _leave() async {
    if (_busy) return;
    if (_dirty && !await _confirm('放弃修改？', '未保存的修改将丢失。')) return;
    if (mounted) {
      setState(() => _leaving = true);
      Navigator.pop(context);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    if (_name.text.trim().isEmpty) {
      _error('请输入群聊名称');
      return;
    }
    setState(() => _busy = true);
    try {
      final notifier = ref.read(chatGroupsProvider.notifier);
      if (widget.group case final group?) {
        await notifier.save(
          group.copyWith(
            name: _name.text.trim(),
            prompt: _prompt.text,
            memberCharacterIds: _members,
          ),
        );
      } else {
        await notifier.create(
          _name.text.trim(),
          prompt: _prompt.text,
          memberCharacterIds: _members,
        );
      }
      if (mounted) {
        setState(() {
          _busy = false;
          _leaving = true;
        });
        Navigator.pop(context);
      }
    } catch (error) {
      _error(error);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    if (_busy || !await _confirm('删除群聊？', '删除群聊定义，已有会话和历史仍会保留。')) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(chatGroupsProvider.notifier).delete(widget.group!.id);
      if (mounted) {
        setState(() {
          _busy = false;
          _leaving = true;
        });
        Navigator.pop(context);
      }
    } catch (error) {
      _error(error);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final characters = ref.watch(charactersProvider);
    final byId = <String, Character>{
      for (final c in characters.asData?.value.items ?? <Character>[]) c.id: c,
    };
    return PopScope(
      canPop: _leaving || (!_dirty && !_busy),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.group == null ? '新建群聊' : '编辑群聊'),
          actions: [
            TextButton(
              onPressed: _busy ? null : _save,
              child: const Text('保存'),
            ),
          ],
        ),
        body: SafeArea(
          child: AbsorbPointer(
            absorbing: _busy,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    TextField(
                      controller: _name,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: '群聊名称',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      controller: _prompt,
                      onChanged: (_) => setState(() {}),
                      minLines: 4,
                      maxLines: 12,
                      decoration: const InputDecoration(
                        labelText: '群聊提示词',
                        helperText: '群聊共用的背景与对话规则',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      '群成员（${_members.length}）',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const Text('可选择角色或助手，也可暂时不添加成员。'),
                    if (characters.isLoading) const LinearProgressIndicator(),
                    if (characters.hasError ||
                        (characters.asData?.value.issues.isNotEmpty ?? false))
                      TextButton(
                        onPressed: () => ref.invalidate(charactersProvider),
                        child: const Text('部分成员信息无法加载，点击重试'),
                      ),
                    for (final id in _members)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        leading: Padding(
                          padding: const EdgeInsets.all(4),
                          child: CharacterAvatar(
                            character: byId[id],
                            radius: 20,
                          ),
                        ),
                        title: Text(byId[id]?.name ?? '成员已删除或无法读取'),
                        subtitle: byId[id] == null ? Text(id) : null,
                        trailing: IconButton(
                          tooltip: '移除成员',
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () => setState(() => _members.remove(id)),
                        ),
                      ),
                    for (final c in byId.values.where(
                      (c) => !c.isUser && !_members.contains(c.id),
                    ))
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        leading: Padding(
                          padding: const EdgeInsets.all(4),
                          child: CharacterAvatar(character: c, radius: 20),
                        ),
                        title: Text(c.name),
                        subtitle: Text(c is AssistantCharacter ? '助手' : '角色'),
                        trailing: IconButton(
                          tooltip: '添加成员',
                          icon: const Icon(Icons.add_circle_outline),
                          onPressed: () => setState(() => _members.add(c.id)),
                        ),
                      ),
                    if (_busy) const Center(child: CircularProgressIndicator()),
                    if (widget.group != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 24),
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _delete,
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('删除群聊'),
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
}
