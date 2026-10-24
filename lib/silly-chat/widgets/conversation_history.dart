import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/character.dart';
import '../models/conversation.dart';
import '../notifiers/character_notifier.dart';
import '../notifiers/conversation_notifier.dart';
import 'character_avatar.dart';
import 'character_kind_switch.dart';
import 'conversation_index_warning.dart';

/// 导航使用摘要，不订阅或保活各会话的完整消息。
class ConversationHistory extends ConsumerStatefulWidget {
  const ConversationHistory({
    super.key,
    required this.onSelected,
    this.selectedId,
  });
  final ValueChanged<String> onSelected;
  final String? selectedId;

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
    Map<String, Character> characters, {
    required String kind,
    required String emptyLabel,
  }) {
    if (groups.isEmpty) return Center(child: Text(emptyLabel));
    return ListView(
      key: PageStorageKey('$kind-history'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        for (final MapEntry(key: id, value: items) in groups.entries) ...[
          ListTile(
            key: ValueKey('$kind-group-$id'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            minLeadingWidth: 40,
            horizontalTitleGap: 16,
            onTap: () => widget.onSelected(items.first.id),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            leading: CharacterAvatar(character: characters[id], radius: 18),
            minTileHeight: 68,
            minVerticalPadding: 2,
            titleTextStyle: Theme.of(context).textTheme.bodyLarge,
            title: TweenAnimationBuilder<double>(
              tween: Tween(end: _openGroupId == id ? 1 : 0),
              duration: _transitionDuration,
              curve: Curves.easeInOut,
              builder:
                  (context, progress, child) => Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        characters[id]?.name ?? items.first.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      ClipRect(
                        child: Align(
                          alignment: AlignmentDirectional.topStart,
                          heightFactor: 1 - progress,
                          child: Opacity(
                            opacity: 1 - progress,
                            child: ExcludeSemantics(
                              excluding: _openGroupId == id,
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
            trailing: IconButton(
              key: ValueKey('toggle-$kind-$id'),
              tooltip: _openGroupId == id ? '收起分组' : '展开分组',
              icon: Icon(
                _openGroupId == id
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
              ),
              onPressed:
                  () => setState(() {
                    _openGroupId = _openGroupId == id ? null : id;
                  }),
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
                  if (_openGroupId == id) ...[
                    for (final item in items.take(
                      _expandedGroups.contains(id) ? items.length : 5,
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
                                  if (!_expandedGroups.add(id))
                                    _expandedGroups.remove(id);
                                }),
                            icon: Icon(
                              _expandedGroups.contains(id)
                                  ? Icons.expand_less_rounded
                                  : Icons.expand_more_rounded,
                            ),
                            label: Text(
                              _expandedGroups.contains(id) ? '收起' : '展开显示',
                            ),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(conversationsProvider);
    final characters = ref.watch(charactersProvider);
    final byId = {
      for (final c in characters.asData?.value.items ?? <Character>[]) c.id: c,
    };
    return Column(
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
              // Repository 已按更新时间倒序排列；分组保留这一顺序。
              final roleplay = <String, List<ConversationSummary>>{};
              final assistants = <String, List<ConversationSummary>>{};
              for (final item in collection.items) {
                if (item.mode != ConversationMode.direct) continue;
                final id = item.characterIds.single;
                final groups =
                    byId[id]?.kind == CharacterKind.assistant
                        ? assistants
                        : roleplay;
                (groups[id] ??= []).add(item);
              }
              return Column(
                children: [
                  const ConversationIndexWarning(),
                  if (collection.issues.isNotEmpty)
                    TextButton(
                      onPressed: _reload,
                      child: Text('${collection.issues.length} 个会话无法读取，点击重试'),
                    ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        _groupedList(
                          roleplay,
                          byId,
                          kind: 'roleplay',
                          emptyLabel: '还没有角色会话',
                        ),
                        _groupedList(
                          assistants,
                          byId,
                          kind: 'assistant',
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
    );
  }
}
