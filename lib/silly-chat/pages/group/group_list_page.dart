import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/chat_group.dart';
import '../../models/character.dart';
import '../../notifiers/character_notifier.dart';
import '../../widgets/character_avatar.dart';
import '../../notifiers/chat_group_notifier.dart';
import '../../notifiers/conversation_notifier.dart';
import 'group_editor_page.dart';

typedef GroupChatSelection = ({String? groupId, String? conversationId});

class GroupListPage extends ConsumerWidget {
  const GroupListPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final characters = ref.watch(charactersProvider).asData?.value.items;
    final byId = <String, Character>{
      for (final character in characters ?? <Character>[])
        character.id: character,
    };
    void edit([ChatGroup? group]) => Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => GroupEditorPage(group: group)));
    Future<void> chat(ChatGroup group) async {
      try {
        await ref.read(conversationsProvider.future);
        final catalog = ref.read(visibleConversationsProvider).requireValue;
        if (!context.mounted) return;
        // 摘要已按最近更新时间降序排列。
        final latest =
            catalog.items.where((item) => item.groupId == group.id).firstOrNull;
        Navigator.pop<GroupChatSelection>(context, (
          groupId: latest == null ? group.id : null,
          conversationId: latest?.id,
        ));
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('会话加载失败，请重试')));
        }
      }
    }

    Future<void> reload() async {
      try {
        await ref.read(chatGroupsProvider.notifier).reload();
      } catch (_) {
        if (context.mounted)
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('加载失败，请重试')));
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('群聊管理')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => edit(),
        icon: const Icon(Icons.add),
        label: const Text('新建群聊'),
      ),
      body: SafeArea(
        child: ref
            .watch(chatGroupsProvider)
            .when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error:
                  (_, __) => Center(
                    child: TextButton(
                      onPressed: reload,
                      child: const Text('群聊加载失败，点击重试'),
                    ),
                  ),
              data:
                  (collection) => Column(
                    children: [
                      if (collection.issues.isNotEmpty)
                        MaterialBanner(
                          content: Text(
                            '${collection.issues.length} 个群聊无法读取，原文件已保留',
                          ),
                          actions: [
                            TextButton(
                              onPressed: reload,
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      Expanded(
                        child:
                            collection.items.isEmpty
                                ? const Center(child: Text('还没有群聊，点击下方按钮创建'))
                                : Align(
                                  alignment: Alignment.topCenter,
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 760,
                                    ),
                                    child: ListView(
                                      padding: const EdgeInsets.fromLTRB(
                                        16,
                                        16,
                                        16,
                                        100,
                                      ),
                                      children: [
                                        for (final group in collection.items)
                                          Card(
                                            elevation: 0,
                                            child: ListTile(
                                              leading: _GroupAvatars(
                                                group: group,
                                                characters: byId,
                                              ),
                                              title: Text(group.name),
                                              subtitle: Text(
                                                '${group.memberCharacterIds.length} 位成员${group.prompt.isEmpty ? '' : '\n${group.prompt}'}',
                                                maxLines: 3,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              trailing: IconButton(
                                                key: ValueKey(
                                                  'open-group-chat-${group.id}',
                                                ),
                                                tooltip: '群聊会话',
                                                icon: const Icon(
                                                  Icons.chat_bubble_outline,
                                                ),
                                                onPressed: () => chat(group),
                                              ),
                                              onTap: () => edit(group),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                      ),
                    ],
                  ),
            ),
      ),
    );
  }
}

/// 横排头像略微重叠；超过四位时保留三位头像和剩余人数。
class _GroupAvatars extends StatelessWidget {
  const _GroupAvatars({required this.group, required this.characters});

  final ChatGroup group;
  final Map<String, Character> characters;

  @override
  Widget build(BuildContext context) {
    final ids = group.memberCharacterIds;
    if (ids.isEmpty) return const Icon(Icons.groups_outlined);
    final visible = ids.length > 4 ? 3 : ids.length;
    final count = visible + (ids.length > visible ? 1 : 0);
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: 32 + (count - 1) * 24,
      height: 32,
      child: Stack(
        children: [
          for (var index = 0; index < count; index++)
            Positioned.directional(
              textDirection: Directionality.of(context),
              start: index * 24,
              top: 0,
              child: Tooltip(
                message:
                    index < visible
                        ? characters[ids[index]]?.name ?? '成员已删除或无法读取'
                        : '另有 ${ids.length - visible} 位成员',
                child: Container(
                  width: 32,
                  height: 32,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    shape: BoxShape.circle,
                  ),
                  child:
                      index < visible
                          ? CharacterAvatar(
                            character: characters[ids[index]],
                            radius: 14,
                          )
                          : Container(
                            alignment: Alignment.center,
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerHighest,
                              shape: BoxShape.circle,
                            ),
                            child: FittedBox(
                              child: Text('...+${ids.length - visible}'),
                            ),
                          ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
