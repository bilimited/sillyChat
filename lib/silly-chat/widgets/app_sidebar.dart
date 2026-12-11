import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../pages/workspace/sidebar_workspace_page.dart';

/// 侧边栏的两个分栏：聊天导航与创作空间。
enum SidebarTab {
  chats('聊天'),
  workspace('创作空间');

  const SidebarTab(this.label);

  final String label;
}

/// 导航展示组件；历史内容、创作空间和导航事件由外层注入。
class AppSidebar extends StatefulWidget {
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

  /// 打开完整创作空间页面；同时作为创作空间分栏的全屏入口。
  final VoidCallback? onOpenWorkspace;

  /// 底部右侧的当前身份入口，同时作为设置入口。
  final Widget? accountButton;

  @override
  State<AppSidebar> createState() => _AppSidebarState();
}

class _AppSidebarState extends State<AppSidebar> {
  SidebarTab _tab = SidebarTab.chats;

  /// 创作空间在首次进入时才创建，避免侧边栏尚未打开就去读取目录。
  bool _workspaceMounted = false;

  void _selectTab(SidebarTab tab) => setState(() {
    _tab = tab;
    if (tab == SidebarTab.workspace) _workspaceMounted = true;
  });

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).height < 650;
    return Drawer(
      width: math.min(MediaQuery.sizeOf(context).width * .9, 380),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                compact ? 8 : 16,
                8,
                compact ? 4 : 8,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _TabSwitcher(tab: _tab, onChanged: _selectTab),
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
            Expanded(
              child: IndexedStack(
                index: _tab.index,
                sizing: StackFit.expand,
                children: [
                  _chatsTab(compact),
                  _workspaceMounted ? _workspaceTab() : const SizedBox.shrink(),
                ],
              ),
            ),
            if (_tab == SidebarTab.chats) _bottomBar(compact),
          ],
        ),
      ),
    );
  }

  Widget _chatsTab(bool compact) => Column(
    children: [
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
                onTap: widget.onOpenCharacters,
              ),
              ListTile(
                key: const ValueKey('open-groups'),
                enabled: widget.onOpenGroups != null,
                onTap: widget.onOpenGroups,
                leading: const Icon(Icons.groups_outlined),
                title: const Text('群聊'),
                trailing: const Icon(Icons.chevron_right_rounded),
              ),
              ListTile(
                key: const ValueKey('open-lorebooks'),
                enabled: widget.onOpenLorebooks != null,
                onTap: widget.onOpenLorebooks,
                leading: const Icon(Icons.auto_stories_outlined),
                title: const Text('世界书'),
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
          child: widget.history ?? const Center(child: Text('还没有聊天会话')),
        ),
      ),
    ],
  );

  /// 侧边栏使用独立页面；完整创作空间仍从“更多”中进入。
  Widget _workspaceTab() =>
      SidebarWorkspacePage(onOpenWorkspace: widget.onOpenWorkspace);

  Widget _bottomBar(bool compact) => Padding(
    padding: EdgeInsets.fromLTRB(16, compact ? 6 : 8, 8, compact ? 6 : 8),
    child: Row(
      children: [
        FilledButton.tonalIcon(
          key: const ValueKey('new-chat'),
          onPressed: widget.onNewChat,
          icon: const Icon(Icons.add_comment_outlined, size: 20),
          label: const Text('新聊天'),
          style: FilledButton.styleFrom(
            minimumSize: Size(0, compact ? 48 : 48),
            shape: const StadiumBorder(),
            padding: const EdgeInsets.symmetric(horizontal: 36),
          ),
        ),
        if (widget.accountButton != null) ...[
          const Spacer(),
          widget.accountButton!,
        ],
      ],
    ),
  );
}

/// 顶部的胶囊分栏切换器，替代原来的应用名称标题。
class _TabSwitcher extends StatelessWidget {
  const _TabSwitcher({required this.tab, required this.onChanged});

  final SidebarTab tab;
  final ValueChanged<SidebarTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: ShapeDecoration(
        color: colors.surfaceContainerHighest,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [for (final item in SidebarTab.values) _pill(context, item)],
      ),
    );
  }

  Widget _pill(BuildContext context, SidebarTab item) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selected = item == tab;
    return Semantics(
      button: true,
      selected: selected,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        decoration: ShapeDecoration(
          color: selected ? colors.surface : Colors.transparent,
          shape: const StadiumBorder(),
          shadows:
              selected
                  ? [
                    BoxShadow(
                      color: colors.shadow.withValues(alpha: .12),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ]
                  : null,
        ),
        child: InkWell(
          key: ValueKey('sidebar-tab-${item.name}'),
          onTap: selected ? null : () => onChanged(item),
          customBorder: const StadiumBorder(),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
            child: Text(
              item.label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: selected ? colors.onSurface : colors.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
