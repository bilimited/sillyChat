import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/character.dart';
import '../models/chat_group.dart';
import '../models/conversation.dart';
import '../notifiers/character_notifier.dart';
import '../notifiers/chat_group_notifier.dart';
import '../notifiers/conversation_notifier.dart';
import 'app_menu.dart';
import 'character_avatar.dart';
import 'group_avatar.dart';
import 'conversation_index_warning.dart';
import 'conversation_issues_dialog.dart';

/// 混合列表中的会话类型，仅用于筛选展示。
enum _ChatType {
  assistant('助手'),
  roleplay('角色'),
  group('群聊');

  const _ChatType(this.label);

  final String label;
}

/// 分组之间的排序方式。
enum _HistorySort {
  recent('按时间'),
  category('按类别');

  const _HistorySort(this.label);

  final String label;
}

/// 同一角色或同一群聊下的会话，在混合列表中仍作为一个可展开分组。
class _HistoryGroup {
  _HistoryGroup({required this.key, required this.type, required this.id});

  final String key;
  final _ChatType type;
  final String id;
  final List<ConversationSummary> items = [];

  /// 分组内会话已按更新时间降序，首项即最近一次会话。
  DateTime get latest => items.first.updatedAt;
}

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
  final _selectedTypes = {..._ChatType.values};
  final _menuController = MenuController();
  var _sort = _HistorySort.recent;
  String? _openGroupId;
  static const _transitionDuration = Duration(milliseconds: 220);

  bool get _filtered => _selectedTypes.length != _ChatType.values.length;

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

  /// 助手、角色与群聊共用同一个列表，只按所选类型过滤。
  List<_HistoryGroup> _buildGroups(
    Iterable<ConversationSummary> items,
    Map<String, Character> characters,
  ) {
    final byKey = <String, _HistoryGroup>{};
    for (final item in items) {
      final _HistoryGroup group;
      if (item.mode == ConversationMode.group) {
        final id = item.groupId!;
        group =
            byKey['group:$id'] ??= _HistoryGroup(
              key: 'group:$id',
              type: _ChatType.group,
              id: id,
            );
      } else {
        final id = item.characterIds.single;
        group =
            byKey['character:$id'] ??= _HistoryGroup(
              key: 'character:$id',
              type:
                  characters[id]?.kind == CharacterKind.assistant
                      ? _ChatType.assistant
                      : _ChatType.roleplay,
              id: id,
            );
      }
      group.items.add(item);
    }
    final groups = byKey.values.toList();
    for (final group in groups) {
      group.items.sort((a, b) {
        final time = b.updatedAt.compareTo(a.updatedAt);
        return time != 0 ? time : a.id.compareTo(b.id);
      });
    }
    groups.sort((a, b) {
      if (_sort == _HistorySort.category && a.type != b.type) {
        return a.type.index.compareTo(b.type.index);
      }
      final time = b.latest.compareTo(a.latest);
      return time != 0 ? time : a.key.compareTo(b.key);
    });
    return groups
        .where((group) => _selectedTypes.contains(group.type))
        .toList();
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '最近聊天',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          AppMenuAnchor(
            controller: _menuController,
            builder:
                (context, controller) => IconButton(
                  key: const ValueKey('history-filter'),
                  tooltip: '筛选与排序',
                  isSelected: controller.isOpen,
                  onPressed:
                      () =>
                          controller.isOpen
                              ? controller.close()
                              : controller.open(),
                  // 筛选生效时用圆点提示，避免与全部类型混淆。
                  icon: Badge(
                    isLabelVisible: _filtered,
                    smallSize: 6,
                    child: const Icon(Icons.tune_rounded, size: 20),
                  ),
                ),
            items: _filterItems(),
          ),
        ],
      ),
    );
  }

  List<Widget> _filterItems() {
    return [
      const MenuSectionLabel('聊天类型'),
      for (final type in _ChatType.values)
        MenuCheckItem(
          label: type.label,
          value: _selectedTypes.contains(type),
          onChanged:
              (selected) => setState(() {
                if (selected) {
                  _selectedTypes.add(type);
                } else {
                  _selectedTypes.remove(type);
                }
              }),
        ),
      const Divider(height: 12),
      const MenuSectionLabel('分组排序'),
      for (final sort in _HistorySort.values)
        MenuChoiceItem(
          key: ValueKey('sort-${sort.name}'),
          label: sort.label,
          selected: sort == _sort,
          onSelected: () => setState(() => _sort = sort),
        ),
      const SizedBox(height: 4),
    ];
  }

  Widget _list(
    List<_HistoryGroup> groups,
    Map<String, Character> characters,
    Map<String, ChatGroup> chatGroups,
  ) {
    if (groups.isEmpty) {
      return Center(child: Text(_filtered ? '没有符合筛选条件的会话' : '还没有聊天会话'));
    }
    return ListView(
      key: const PageStorageKey('recent-history'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        for (final group in groups)
          ..._groupTiles(group, characters, chatGroups),
      ],
    );
  }

  List<Widget> _groupTiles(
    _HistoryGroup entry,
    Map<String, Character> characters,
    Map<String, ChatGroup> chatGroups,
  ) {
    final isGroup = entry.type == _ChatType.group;
    final id = entry.id;
    final character = isGroup ? null : characters[id];
    final chatGroup = isGroup ? chatGroups[id] : null;
    final name =
        isGroup
            ? chatGroup?.name ?? '群聊已删除或无法读取'
            : character?.name ?? entry.items.first.name;
    final canCreate =
        isGroup
            ? chatGroup != null && widget.onNewGroupChat != null
            : character != null &&
                !character.isUser &&
                widget.onNewCharacterChat != null;
    final kind = entry.type.name;
    final open = _openGroupId == entry.key;
    final items = entry.items;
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
                ? GroupAvatar(group: chatGroup, characters: characters)
                : CharacterAvatar(character: character, radius: 18),
        minTileHeight: 68,
        minVerticalPadding: 2,
        titleTextStyle: Theme.of(context).textTheme.bodyLarge,
        title: TweenAnimationBuilder<double>(
          tween: Tween(end: open ? 1 : 0),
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
                          excluding: open,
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
            if (open)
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
              tooltip: open ? '收起分组' : '展开分组',
              icon: Icon(
                open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              ),
              onPressed:
                  () => setState(() {
                    _openGroupId = open ? null : entry.key;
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
              if (open) ...[
                for (final item in items.take(
                  _expandedGroups.contains(entry.key) ? items.length : 5,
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
                              if (!_expandedGroups.add(entry.key))
                                _expandedGroups.remove(entry.key);
                            }),
                        icon: Icon(
                          _expandedGroups.contains(entry.key)
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                        ),
                        label: Text(
                          _expandedGroups.contains(entry.key) ? '收起' : '展开显示',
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
    return Column(
      children: [
        _header(context),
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
              final groups = _buildGroups(collection.items, byId);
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
                      child: Text('${collection.issues.length} 个会话无法读取，点击查看详情'),
                    ),
                  Expanded(child: _list(groups, byId, chatGroups)),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
