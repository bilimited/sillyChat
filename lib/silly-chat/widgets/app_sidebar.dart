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
    this.onOpenSettings,
    this.onOpenLorebooks,
  });

  final VoidCallback onNewChat;
  final VoidCallback onOpenCharacters;
  final Widget? history;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenLorebooks;

  @override
  Widget build(BuildContext context) => Drawer(
    width: math.min(MediaQuery.sizeOf(context).width * .9, 380),
    child: SafeArea(
      child: DefaultTabController(
        length: 2,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 12, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'SillyChat',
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
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: FilledButton.tonalIcon(
                key: const ValueKey('new-chat'),
                onPressed: onNewChat,
                icon: const Icon(Icons.add_comment_outlined),
                label: const Text('新聊天'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Column(
                children: [
                  ListTile(
                    key: const ValueKey('open-characters'),
                    leading: const Icon(Icons.people_outline_rounded),
                    title: const Text('角色与助手'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: onOpenCharacters,
                  ),
                  const ListTile(
                    enabled: false,
                    leading: Icon(Icons.groups_outlined),
                    title: Text('群聊'),
                  ),
                  ListTile(
                    key: const ValueKey('open-lorebooks'),
                    enabled: onOpenLorebooks != null,
                    onTap: onOpenLorebooks,
                    leading: const Icon(Icons.auto_stories_outlined),
                    title: const Text('世界书'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                  ),
                  const Divider(indent: 12, endIndent: 12),
                ],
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
                              Center(child: Text('还没有角色会话')),
                              Center(child: Text('还没有助手会话')),
                            ],
                          ),
                        ),
                      ],
                    ),
              ),
            ),
            const Divider(height: 1),
            ListTile(
              key: const ValueKey('open-settings'),
              enabled: onOpenSettings != null,
              onTap: onOpenSettings,
              leading: const Icon(Icons.settings_outlined),
              title: const Text('设置'),
            ),
          ],
        ),
      ),
    ),
  );
}
