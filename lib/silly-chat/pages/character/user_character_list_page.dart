import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/character.dart';
import '../../notifiers/character_notifier.dart';
import '../../widgets/character_avatar.dart';
import 'character_editor_page.dart';

class UserCharacterListPage extends ConsumerStatefulWidget {
  const UserCharacterListPage({super.key});

  @override
  ConsumerState<UserCharacterListPage> createState() =>
      _UserCharacterListPageState();
}

class _UserCharacterListPageState extends ConsumerState<UserCharacterListPage> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('操作失败：$error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _edit([RoleplayCharacter? character]) {
    Navigator.of(context).push<Character>(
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

  Future<void> _delete(RoleplayCharacter character) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: Text('删除「${character.name}」？'),
            content: const Text('历史消息会保留。删除正在使用的角色时，会自动切换到另一个用户角色。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('删除'),
              ),
            ],
          ),
    );
    if (confirmed == true && mounted) {
      await _run(
        () => ref.read(charactersProvider.notifier).delete(character.id),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final users = ref.watch(userCharactersProvider);
    final active = ref.watch(activeUserCharacterProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('用户角色')),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('create-user-character'),
        onPressed: _busy || !users.hasValue ? null : () => _edit(),
        icon: const Icon(Icons.add_rounded),
        label: const Text('创建用户角色'),
      ),
      body: SafeArea(
        child: users.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error:
              (error, _) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('用户角色加载失败：$error', textAlign: TextAlign.center),
                    TextButton(
                      onPressed:
                          _busy
                              ? null
                              : () => _run(
                                () =>
                                    ref
                                        .read(charactersProvider.notifier)
                                        .reload(),
                              ),
                      child: const Text('重试'),
                    ),
                  ],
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
                      if (collection.issues.isNotEmpty)
                        MaterialBanner(
                          content: Text(
                            '有 ${collection.issues.length} 个角色文件无法读取，原文件已保留。',
                          ),
                          actions: [
                            TextButton(
                              onPressed:
                                  _busy
                                      ? null
                                      : () => _run(
                                        () =>
                                            ref
                                                .read(
                                                  charactersProvider.notifier,
                                                )
                                                .reload(),
                                      ),
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      if (active.hasError)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: Text('当前身份不可用，请选择一个用户角色使用。'),
                        ),
                      for (final character in collection.items)
                        Card(
                          elevation: 0,
                          child: ListTile(
                            key: ValueKey('user-character-${character.id}'),
                            leading: CharacterAvatar(character: character),
                            title: Text(
                              character.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              character.brief.trim().isEmpty
                                  ? '点击编辑用户角色'
                                  : character.brief,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: _busy ? null : () => _edit(character),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextButton(
                                  key: ValueKey(
                                    'use-user-character-${character.id}',
                                  ),
                                  onPressed:
                                      _busy ||
                                              active.asData?.value.id ==
                                                  character.id
                                          ? null
                                          : () => _run(
                                            () => ref
                                                .read(
                                                  charactersProvider.notifier,
                                                )
                                                .useUserCharacter(character.id),
                                          ),
                                  child: Text(
                                    active.asData?.value.id == character.id
                                        ? '使用中'
                                        : '使用',
                                  ),
                                ),
                                IconButton(
                                  key: ValueKey(
                                    'delete-user-character-${character.id}',
                                  ),
                                  tooltip:
                                      collection.items.length <= 1
                                          ? '至少保留一个用户角色'
                                          : '删除用户角色',
                                  onPressed:
                                      _busy || collection.items.length <= 1
                                          ? null
                                          : () => _delete(character),
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                  ),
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
    );
  }
}
