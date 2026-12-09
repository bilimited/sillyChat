import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/character.dart';
import '../../notifiers/character_notifier.dart';
import '../../widgets/character_avatar.dart';
import 'character_editor_page.dart';

class IdentitySwitchPage extends ConsumerStatefulWidget {
  const IdentitySwitchPage({super.key});

  @override
  ConsumerState<IdentitySwitchPage> createState() => _IdentitySwitchPageState();
}

class _IdentitySwitchPageState extends ConsumerState<IdentitySwitchPage> {
  bool _busy = false;

  Future<void> _edit([RoleplayCharacter? character]) async {
    await Navigator.of(context).push<Character>(
      MaterialPageRoute(
        builder:
            (_) => CharacterEditorPage(
              kind: CharacterKind.roleplay,
              character: character,
              userRole: true,
            ),
      ),
    );
  }

  Future<void> _select(RoleplayCharacter character) async {
    setState(() => _busy = true);
    try {
      await ref.read(charactersProvider.notifier).selectUser(character.id);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      _notice('切换失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(RoleplayCharacter character) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: Text('删除身份“${character.name}”？'),
            content: const Text(
              '该身份及其全部会话（含群聊记录）将被永久删除，正在进行的回复会停止。'
              '共享角色、群定义、设置、世界书和创作空间文件会保留。此操作无法撤销。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('删除身份及会话'),
              ),
            ],
          ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(charactersProvider.notifier).delete(character.id);
    } catch (error) {
      _notice('删除未完成，已删除的会话不会恢复，请重试：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _notice(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _reload() async {
    setState(() => _busy = true);
    try {
      await ref.read(charactersProvider.notifier).reload();
    } catch (error) {
      _notice('读取身份失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final users = ref.watch(userCharactersProvider);
    final activeId = ref.watch(activeUserCharacterProvider).asData?.value.id;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('切换身份')),
        floatingActionButton: FloatingActionButton.extended(
          key: const ValueKey('add-identity'),
          onPressed: _busy ? null : () => _edit(),
          icon: const Icon(Icons.person_add_alt_1_outlined),
          label: const Text('新增身份'),
        ),
        body: SafeArea(
          child: users.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error:
                (_, __) => Center(
                  child: TextButton(
                    onPressed: _busy ? null : _reload,
                    child: const Text('身份读取失败，点击重试'),
                  ),
                ),
            data:
                (collection) => Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(bottom: 16),
                          child: Text('选择身份后，只显示该身份的会话。设置、世界书和 AI 角色共享。'),
                        ),
                        if (_busy) const LinearProgressIndicator(),
                        if (collection.issues.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              '${collection.issues.length} 个角色文件无法读取，原文件已保留。',
                            ),
                          ),
                        for (final user in collection.items)
                          Card(
                            child: ListTile(
                              key: ValueKey('identity-${user.id}'),
                              enabled: !_busy,
                              selected: user.id == activeId,
                              leading: CharacterAvatar(
                                character: user,
                                radius: 24,
                              ),
                              title: Text(user.name),
                              subtitle: Text(
                                user.id == activeId ? '当前身份' : '点击切换',
                              ),
                              onTap: () => _select(user),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (user.id == activeId)
                                    const Icon(Icons.check_circle_outline),
                                  IconButton(
                                    tooltip: '编辑身份',
                                    onPressed: _busy ? null : () => _edit(user),
                                    icon: const Icon(Icons.edit_outlined),
                                  ),
                                  IconButton(
                                    key: ValueKey('delete-identity-${user.id}'),
                                    tooltip:
                                        collection.items.length <= 1
                                            ? '至少保留一个身份'
                                            : '删除身份',
                                    onPressed:
                                        _busy || collection.items.length <= 1
                                            ? null
                                            : () => _delete(user),
                                    icon: const Icon(Icons.delete_outline),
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
}
