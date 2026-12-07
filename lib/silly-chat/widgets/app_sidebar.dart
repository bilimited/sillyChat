import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'character_kind_switch.dart';

/// 导航展示组件；历史内容和导航事件由外层注入。
class AppSidebar extends StatelessWidget {
  const AppSidebar({
    super.key,
    required this.onNewChat,
    required this.onOpenCharacters,
    this.history,
    this.onOpenGroups,
    this.onOpenLorebooks,
    this.onOpenWorkspace,
    this.accountButton,
  });

  final VoidCallback onNewChat;
  final VoidCallback onOpenCharacters;
  final Widget? history;
  final VoidCallback? onOpenGroups;
  final VoidCallback? onOpenLorebooks;
  final VoidCallback? onOpenWorkspace;

  /// 底部右侧的当前身份入口，同时作为设置入口。
  final Widget? accountButton;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).height < 650;
    return Drawer(
      width: math.min(MediaQuery.sizeOf(context).width * .9, 380),
      child: SafeArea(
        child: DefaultTabController(
          length: 2,
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  24,
                  compact ? 8 : 20,
                  12,
                  compact ? 4 : 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'sillychat-next',
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭侧边栏',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(12, compact ? 4 : 8, 12, 0),
                child: ListTileTheme(
                  data: ListTileThemeData(minTileHeight: compact ? 48 : null),
                  child: Column(
                    children: [
                      ListTile(
                        key: const ValueKey('open-characters'),
                        leading: const Icon(Icons.people_outline_rounded),
                        title: const Text('角色与助手'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: onOpenCharacters,
                      ),
                      ListTile(
                        key: const ValueKey('open-groups'),
                        enabled: onOpenGroups != null,
                        onTap: onOpenGroups,
                        leading: const Icon(Icons.groups_outlined),
                        title: const Text('群聊'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                      ),
                      ListTile(
                        key: const ValueKey('open-lorebooks'),
                        enabled: onOpenLorebooks != null,
                        onTap: onOpenLorebooks,
                        leading: const Icon(Icons.auto_stories_outlined),
                        title: const Text('世界书'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                      ),
                      if (onOpenWorkspace != null)
                        ListTile(
                          key: const ValueKey('open-workspace'),
                          enabled: onOpenWorkspace != null,
                          onTap: onOpenWorkspace,
                          leading: const Icon(Icons.folder_open_outlined),
                          title: const Text('创作空间'),
                          trailing: const Icon(Icons.chevron_right_rounded),
                        ),
                      const Divider(indent: 12, endIndent: 12),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child:
                      history ??
                      const Column(
                        children: [
                          CharacterKindSwitch(),
                          Expanded(
                            child: TabBarView(
                              children: [
                                Center(child: Text('还没有聊天会话')),
                                Center(child: Text('还没有助手会话')),
                              ],
                            ),
                          ),
                        ],
                      ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  compact ? 6 : 8,
                  8,
                  compact ? 6 : 8,
                ),
                child: Row(
                  children: [
                    FilledButton.tonalIcon(
                      key: const ValueKey('new-chat'),
                      onPressed: onNewChat,
                      icon: const Icon(Icons.add_comment_outlined, size: 20),
                      label: const Text('新聊天'),
                      style: FilledButton.styleFrom(
                        minimumSize: Size(0, compact ? 48 : 48),
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(horizontal: 36),
                      ),
                    ),
                    if (accountButton != null) ...[
                      const Spacer(),
                      accountButton!,
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
