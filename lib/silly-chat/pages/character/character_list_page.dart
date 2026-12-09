import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/entity_repository.dart';
import '../../models/character.dart';
import '../../widgets/character_avatar.dart';
import 'character_editor_page.dart';
import '../../notifiers/character_notifier.dart';

class CharacterListPage extends ConsumerStatefulWidget {
  const CharacterListPage({super.key});

  @override
  ConsumerState<CharacterListPage> createState() => _CharacterListPageState();
}

class _CharacterListPageState extends ConsumerState<CharacterListPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this)..addListener(_tabChanged);
  }

  void _tabChanged() {
    if (_index != _tabs.index) setState(() => _index = _tabs.index);
  }

  @override
  void dispose() {
    _tabs.removeListener(_tabChanged);
    _tabs.dispose();
    super.dispose();
  }

  void _edit(CharacterKind kind, [Character? character]) {
    Navigator.of(context).push<Character>(
      MaterialPageRoute(
        builder: (_) => CharacterEditorPage(kind: kind, character: character),
      ),
    );
  }

  Future<void> _reload() async {
    try {
      await ref.read(charactersProvider.notifier).reload();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('加载失败，请稍后重试')));
    }
  }

  Widget _list(CharacterKind kind) {
    final AsyncValue<EntityCollection<Character>> state =
        kind == CharacterKind.assistant
            ? ref.watch(assistantCharactersProvider)
            : ref.watch(roleplayCharactersProvider);
    final label = kind == CharacterKind.assistant ? '助手' : '角色';
    return state.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error:
          (_, __) => Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline_rounded, size: 40),
                const SizedBox(height: 12),
                const Text('暂时无法加载角色与助手'),
                TextButton(
                  onPressed: () => ref.invalidate(charactersProvider),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
      data:
          (collection) => Column(
            children: [
              if (collection.issues.isNotEmpty)
                MaterialBanner(
                  content: Text(
                    '有 ${collection.issues.length} 个角色文件无法读取，原文件已保留。',
                  ),
                  leading: const Icon(Icons.info_outline_rounded),
                  actions: [
                    TextButton(onPressed: _reload, child: const Text('重试')),
                  ],
                ),
              Expanded(
                child:
                    collection.items.isEmpty
                        ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  kind == CharacterKind.assistant
                                      ? Icons.auto_awesome_outlined
                                      : Icons.people_outline_rounded,
                                  size: 56,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  '还没有$label',
                                  style:
                                      Theme.of(context).textTheme.titleMedium,
                                ),
                                const SizedBox(height: 8),
                                Text('点击下方按钮，创建第一个$label。'),
                              ],
                            ),
                          ),
                        )
                        : Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 760),
                            child: ListView.builder(
                              key: PageStorageKey(
                                'character-list-${kind.name}',
                              ),
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                16,
                                16,
                                100,
                              ),
                              itemCount: collection.items.length,
                              itemBuilder: (context, index) {
                                final character = collection.items[index];
                                final description =
                                    character is RoleplayCharacter
                                        ? character.brief
                                        : character.prompt;
                                return Card(
                                  elevation: 0,
                                  margin: const EdgeInsets.only(bottom: 12),
                                  child: ListTile(
                                    key: ValueKey('character-${character.id}'),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 12,
                                    ),
                                    leading: CharacterAvatar(
                                      character: character,
                                    ),
                                    title: Text(
                                      character.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      description.trim().isEmpty
                                          ? character.isBuiltIn
                                              ? '默认助手 · 无角色提示词'
                                              : '点击编辑$label'
                                          : description,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    onTap:
                                        character.isBuiltIn
                                            ? null
                                            : () => _edit(kind, character),
                                    trailing: IconButton(
                                      tooltip: '与 ${character.name} 聊天',
                                      icon: const Icon(
                                        Icons.chat_bubble_outline_rounded,
                                      ),
                                      onPressed:
                                          () => Navigator.of(
                                            context,
                                          ).pop(character.id),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
              ),
            ],
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final kind = _index == 0 ? CharacterKind.roleplay : CharacterKind.assistant;
    return Scaffold(
      appBar: AppBar(
        title: const Text('角色与助手'),
        bottom: TabBar(
          key: const ValueKey('character-tabs'),
          controller: _tabs,
          tabs: const [Tab(text: '角色'), Tab(text: '助手')],
        ),
      ),
      body: SafeArea(
        top: false,
        child: TabBarView(
          controller: _tabs,
          children: [
            _list(CharacterKind.roleplay),
            _list(CharacterKind.assistant),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('create-character'),
        onPressed: () => _edit(kind),
        icon: const Icon(Icons.add_rounded),
        label: Text(_index == 0 ? '新建角色' : '新建助手'),
      ),
    );
  }
}
