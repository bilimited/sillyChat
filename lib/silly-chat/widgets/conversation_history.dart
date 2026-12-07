import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/character.dart';
import '../models/conversation.dart';
import '../models/chat_group.dart';
import '../notifiers/character_notifier.dart';
import '../notifiers/conversation_notifier.dart';
import '../notifiers/chat_group_notifier.dart';
import 'character_avatar.dart';
import 'group_avatar.dart';
import 'character_kind_switch.dart';
import 'conversation_index_warning.dart';
import 'conversation_issues_dialog.dart';

/// 导航使用摘要，不订阅或保活各会话的完整消息。
class ConversationHistory extends ConsumerStatefulWidget {
  const ConversationHistory({
    super.key,
    required this.onSelected,
    this.selectedId,
    this.onNewCharacterChat,
    this.onNewGroupChat,
  });
  final ValueChanged<String> onSelected;
  final String? selectedId;
  final ValueChanged<String>? onNewCharacterChat;
  final ValueChanged<String>? onNewGroupChat;

  @override
  ConsumerState<ConversationHistory> createState() =>
      _ConversationHistoryState();
}

class _ConversationHistoryState extends ConsumerState<ConversationHistory> {
  final _expandedGroups = <String>{};
  String? _openGroupId;
  static const _transitionDuration = Duration(milliseconds: 220);

  Future<void> _reload() async {
    try {
      await ref.read(conversationsProvider.notifier).reload();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('会话列表刷新失败，请重试')));
    }
  }

  Widget _groupedList(
    Map<String, List<ConversationSummary>> groups,
    Map<String, Character> characters,
    Map<String, ChatGroup> chatGroups, {
    required String tab,
    required String emptyLabel,
  }) {
    if (groups.isEmpty) return Center(child: Text(emptyLabel));
    return ListView(
      key: PageStorageKey('$tab-history'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        for (final items in groups.values)
          ..._groupTiles(items, characters, chatGroups),
      ],
    );
  }

  List<Widget> _groupTiles(
    List<ConversationSummary> items,
    Map<String, Character> characters,
    Map<String, ChatGroup> chatGroups,
  ) {
    final isGroup = items.first.mode == ConversationMode.group;
    final id = isGroup ? items.first.groupId! : items.first.characterIds.single;
    final kind =
        isGroup
            ? 'group'
            : characters[id]?.kind == CharacterKind.assistant
            ? 'assistant'
            : 'roleplay';
    final identity = '$kind:$id';
    final group = isGroup ? chatGroups[id] : null;
    final name =
        isGroup
            ? group?.name ?? '群聊已删除或无法读取'
            : characters[id]?.name ?? items.first.name;
    final canCreate =
        isGroup
            ? group != null && widget.onNewGroupChat != null
            : characters[id] != null &&
                !characters[id]!.isUser &&
                widget.onNewCharacterChat != null;
    return [
      ListTile(
        key: ValueKey('$kind-group-$id'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        minLeadingWidth: 40,
        horizontalTitleGap: 16,
        onTap: () => widget.onSelected(items.first.id),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        leading:
            isGroup
                ? GroupAvatar(group: group, characters: characters)
                : CharacterAvatar(character: characters[id], radius: 18),
        minTileHeight: 68,
        minVerticalPadding: 2,
        titleTextStyle: Theme.of(context).textTheme.bodyLarge,
        title: TweenAnimationBuilder<double>(
          tween: Tween(end: _openGroupId == identity ? 1 : 0),
          duration: _transitionDuration,
          curve: Curves.easeInOut,
          builder:
              (context, progress, child) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ClipRect(
                    child: Align(
                      alignment: AlignmentDirectional.topStart,
                      heightFactor: 1 - progress,
                      child: Opacity(
                        opacity: 1 - progress,
                        child: ExcludeSemantics(
                          excluding: _openGroupId == identity,
                          child: Text(
                            items.first.lastMessage ?? '暂无消息',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(
                              context,
                            ).textTheme.bodyMedium?.copyWith(
                              color:
                                  Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_openGroupId == identity)
              IconButton(
                key: ValueKey('new-$kind-$id'),
                tooltip: '新增',
                onPressed:
                    canCreate
                        ? () {
                          if (isGroup) {
                            widget.onNewGroupChat?.call(id);
                          } else {
                            widget.onNewCharacterChat?.call(id);
                          }
                        }
                        : null,
                icon: const Icon(Icons.add_rounded),
              ),
            IconButton(
              key: ValueKey('toggle-$kind-$id'),
              tooltip: _openGroupId == identity ? '收起分组' : '展开分组',
              icon: Icon(
                _openGroupId == identity
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
              ),
              onPressed:
                  () => setState(() {
                    _openGroupId = _openGroupId == identity ? null : identity;
                  }),
            ),
          ],
        ),
      ),
      AnimatedSize(
        duration: _transitionDuration,
        curve: Curves.easeInOut,
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_openGroupId == identity) ...[
                for (final item in items.take(
                  _expandedGroups.contains(identity) ? items.length : 5,
                ))
                  ListTile(
                    key: ValueKey('open-conversation-${item.id}'),
                    // 与分组标题的头像占位及文字间距对齐。
                    contentPadding: const EdgeInsetsDirectional.only(
                      start: 72,
                      end: 16,
                    ),
                    dense: true,
                    minTileHeight: 40,
                    minVerticalPadding: 0,
                    titleTextStyle: Theme.of(context).textTheme.bodyLarge,
                    selected: widget.selectedId == item.id,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    title: Text(
                      item.firstUserMessage?.isNotEmpty == true
                          ? item.firstUserMessage!
                          : item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => widget.onSelected(item.id),
                  ),
                if (items.length > 5)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(start: 72),
                      child: TextButton.icon(
                        key: ValueKey('expand-$kind-$id'),
                        iconAlignment: IconAlignment.end,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                        ),
                        onPressed:
                            () => setState(() {
                              if (!_expandedGroups.add(identity))
                                _expandedGroups.remove(identity);
                            }),
                        icon: Icon(
                          _expandedGroups.contains(identity)
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                        ),
                        label: Text(
                          _expandedGroups.contains(identity) ? '收起' : '展开显示',
                        ),
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(visibleConversationsProvider);
    final characters = ref.watch(charactersProvider);
    final chatGroups = {
      for (final group
          in ref.watch(chatGroupsProvider).asData?.value.items ?? <ChatGroup>[])
        group.id: group,
    };
    final byId = {
      for (final c in characters.asData?.value.items ?? <Character>[]) c.id: c,
    };
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          const CharacterKindSwitch(),
          Expanded(
            child: state.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error:
                  (_, __) => Center(
                    child: TextButton(
                      onPressed: _reload,
                      child: const Text('会话加载失败，点击重试'),
                    ),
                  ),
              data: (collection) {
                // 保留摘要的更新时间顺序，群聊与角色会话共用第一栏。
                final chats = <String, List<ConversationSummary>>{};
                final assistants = <String, List<ConversationSummary>>{};
                for (final item in collection.items) {
                  if (item.mode == ConversationMode.group) {
                    (chats['group:${item.groupId}'] ??= []).add(item);
                  } else {
                    final id = item.characterIds.single;
                    final groups =
                        byId[id]?.kind == CharacterKind.assistant
                            ? assistants
                            : chats;
                    (groups['character:$id'] ??= []).add(item);
                  }
                }
                return Column(
                  children: [
                    const ConversationIndexWarning(),
                    if (collection.issues.isNotEmpty)
                      TextButton(
                        onPressed:
                            () => showDialog<void>(
                              context: context,
                              builder: (_) => const ConversationIssuesDialog(),
                            ),
                        child: Text(
                          '${collection.issues.length} 个会话无法读取，点击查看详情',
                        ),
                      ),
                    Expanded(
                      child: TabBarView(
                        children: [
                          _groupedList(
                            chats,
                            byId,
                            chatGroups,
                            tab: 'chat',
                            emptyLabel: '还没有聊天会话',
                          ),
                          _groupedList(
                            assistants,
                            byId,
                            chatGroups,
                            tab: 'assistant',
                            emptyLabel: '还没有助手会话',
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
