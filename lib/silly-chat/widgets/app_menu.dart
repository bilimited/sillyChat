import 'package:material_ui/material_ui.dart';

/// 下拉面板的尺寸，条目与面板共用同一套数值，改一处即全局生效。
///
/// 默认值比 Material 的菜单明显紧凑：条目 34（默认 48）、面板圆角 12（默认 4）、
/// 面板内边距 4（默认 8）。触摸命中区由条目自身的 `SizedBox` 撑到可点范围，
/// 视觉密度不受影响。
abstract final class AppMenuMetrics {
  /// 单行条目高度。
  static const double itemHeight = 34;

  /// 分区标题高度。
  static const double headerHeight = 26;

  /// 面板圆角。
  static const double panelRadius = 12;

  /// 条目悬浮高亮的圆角。
  static const double itemRadius = 8;

  /// 面板内边距，条目在此基础上再内缩，悬浮高亮才不会顶到面板圆角。
  static const double panelPadding = 4;

  /// 面板与触发按钮之间的垂直间距。
  static const double panelGap = 4;

  /// 面板内容的最大高度，超出后滚动。
  static const double panelMaxHeight = 320;

  /// 条目内部左右留白；叠上面板内边距后，文字距面板边缘 12。
  static const double itemInset = 8;

  /// 面板默认宽度。
  static const double defaultWidth = 200;
}

/// 下拉菜单的一行。用数据而不是 Widget 描述条目，样式才能在各处保持一致。
sealed class AppMenuEntry {
  const AppMenuEntry();
}

/// 分区标题，用于把互斥的几组条目分开。
class AppMenuHeader extends AppMenuEntry {
  const AppMenuHeader(this.label);

  final String label;
}

/// 分隔线，与 [AppMenuHeader] 二选一，不要同时用。
class AppMenuDivider extends AppMenuEntry {
  const AppMenuDivider();
}

/// 一次性的动作条目，点击后关闭面板。
class AppMenuItem extends AppMenuEntry {
  const AppMenuItem(
    this.label, {
    this.icon,
    this.shortcut,
    this.enabled = true,
    this.danger = false,
    this.onTap,
  });

  final String label;

  /// 行首图标；同一菜单内要么都给，要么都不给。
  final IconData? icon;

  /// 行尾快捷键提示，仅桌面端有意义。
  final String? shortcut;

  final bool enabled;

  /// 破坏性操作，用错误色提示。
  final bool danger;

  final VoidCallback? onTap;
}

/// 多选条目：切换后面板保持打开，状态由调用方重建刷新。
class AppMenuCheck extends AppMenuEntry {
  const AppMenuCheck({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
}

/// 单选条目：选中后关闭面板，行尾显示勾选。
class AppMenuChoice extends AppMenuEntry {
  const AppMenuChoice({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;
}

/// 触发按钮拿到的开合句柄，省掉每个调用点自己判断打开还是关闭。
class AppMenuHandle {
  const AppMenuHandle._(this._controller, {required this.isOpen});

  final MenuController _controller;

  /// 面板当前是否展开，可用于驱动触发按钮的选中态。
  final bool isOpen;

  void open() => _controller.open();

  void close() => _controller.close();

  void toggle() => isOpen ? close() : open();
}

/// 下拉菜单的统一入口：固定宽度、右对齐触发按钮、紧凑条目与展开动画。
///
/// 面板仍然是 [MenuAnchor]，因此免费获得键盘上下移动、Esc 关闭、焦点归还、
/// 屏幕边缘翻转，以及内容超高时的滚动。这里只负责把它改造成项目要的样子：
/// 1. 宽度靠每个条目统一的 `SizedBox` 撑出，面板不随内容忽宽忽窄；
/// 2. 只用 `maximumSize` 限高：面板高度必须跟着内容走，否则展开动画没有余地；
/// 3. 右对齐靠 `bottomEnd` 再左移一个面板宽度推导，调用方不必提供按钮宽度；
/// 4. 条目改用 `InkWell` 自绘，绕开 `MenuItemButton` 写死的 48 高度与直角高亮。
class AppMenu extends StatefulWidget {
  const AppMenu({
    super.key,
    required this.triggerBuilder,
    required this.entries,
    this.width = AppMenuMetrics.defaultWidth,
  });

  /// 触发按钮；[handle] 提供开合与 `isOpen`。
  final Widget Function(BuildContext context, AppMenuHandle handle)
  triggerBuilder;

  final List<AppMenuEntry> entries;

  /// 面板宽度，条目按该宽度减去内边距撑满，右边缘与触发按钮右边缘对齐。
  final double width;

  @override
  State<AppMenu> createState() => _AppMenuState();
}

class _AppMenuState extends State<AppMenu> {
  final _controller = MenuController();

  double get _contentWidth => widget.width - AppMenuMetrics.panelPadding * 2;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MenuAnchor(
      controller: _controller,
      // 打开时面板高度增长、条目错峰淡入；不开这个开关则完全没有动画。
      animated: true,
      // bottomEnd 让面板左上角落在按钮右下角，再左移一个面板宽度实现右对齐。
      alignmentOffset: Offset(-widget.width, AppMenuMetrics.panelGap),
      style: MenuStyle(
        alignment: AlignmentDirectional.bottomEnd,
        padding: const WidgetStatePropertyAll(
          EdgeInsets.all(AppMenuMetrics.panelPadding),
        ),
        // 只用 maximumSize 限高；不能用 fixedSize，它的 Height 是 infinity，
        // 会被 maximumSize 夹成 320 并反向锁死面板高度，内容不满也撑满，
        // 展开途中还会因放不下而翻到按钮上方。宽度由条目自身的 SizedBox 决定。
        maximumSize: WidgetStatePropertyAll(
          Size(widget.width, AppMenuMetrics.panelMaxHeight),
        ),
        backgroundColor: WidgetStatePropertyAll(colors.surfaceContainerHigh),
        // 关掉 M3 的 elevation 色调叠加，否则面板会被主色染上一层。
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shadowColor: WidgetStatePropertyAll(colors.shadow),
        elevation: const WidgetStatePropertyAll(6),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppMenuMetrics.panelRadius),
            side: BorderSide(color: colors.outlineVariant, width: 0.5),
          ),
        ),
      ),
      menuChildren: [
        for (final entry in widget.entries) _entry(context, entry),
      ],
      builder:
          (context, controller, _) => PopScope(
            // MenuAnchor 的浮层不是路由，返回键原本会直接退出页面；
            // 面板展开时先吃掉这次返回，关掉面板再让下一次返回生效。
            canPop: !controller.isOpen,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) controller.close();
            },
            child: widget.triggerBuilder(
              context,
              AppMenuHandle._(controller, isOpen: controller.isOpen),
            ),
          ),
    );
  }

  Widget _entry(BuildContext context, AppMenuEntry entry) => switch (entry) {
    AppMenuHeader(:final label) => _header(context, label),
    AppMenuDivider() => _divider(context),
    AppMenuItem() => _item(context, entry),
    AppMenuCheck() => _check(context, entry),
    AppMenuChoice() => _choice(context, entry),
  };

  Widget _header(BuildContext context, String label) {
    final theme = Theme.of(context);
    return SizedBox(
      width: _contentWidth,
      height: AppMenuMetrics.headerHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMenuMetrics.itemInset,
        ),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 11,
              letterSpacing: 0.3,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _divider(BuildContext context) {
    return SizedBox(
      width: _contentWidth,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMenuMetrics.itemInset,
          vertical: 4,
        ),
        child: Container(
          height: 1,
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
      ),
    );
  }

  Widget _item(BuildContext context, AppMenuItem entry) {
    final colors = Theme.of(context).colorScheme;
    final foreground =
        !entry.enabled
            ? colors.onSurface.withValues(alpha: 0.38)
            : entry.danger
            ? colors.error
            : colors.onSurface;
    final onTap = entry.onTap;
    return _row(
      context,
      onTap:
          entry.enabled && onTap != null
              ? () {
                _controller.close();
                onTap();
              }
              : null,
      child: Row(
        children: [
          if (entry.icon != null) ...[
            Icon(entry.icon, size: 16, color: foreground),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              entry.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: foreground),
            ),
          ),
          if (entry.shortcut != null)
            Text(
              entry.shortcut!,
              style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
            ),
        ],
      ),
    );
  }

  Widget _check(BuildContext context, AppMenuCheck entry) {
    final theme = Theme.of(context);
    return Semantics(
      checked: entry.value,
      child: _row(
        context,
        onTap: () => entry.onChanged(!entry.value),
        child: Row(
          children: [
            _checkBox(context, entry.value),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                entry.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _choice(BuildContext context, AppMenuChoice entry) {
    final colors = Theme.of(context).colorScheme;
    return _row(
      context,
      onTap: () {
        _controller.close();
        entry.onSelected();
      },
      child: Row(
        children: [
          Expanded(
            child: Text(
              entry.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: colors.onSurface),
            ),
          ),
          if (entry.selected)
            Icon(Icons.check_rounded, size: 16, color: colors.primary),
        ],
      ),
    );
  }

  /// 手绘勾选框：系统 `Checkbox` 的命中区与禁用态配色不适合 34 高的紧凑行。
  Widget _checkBox(BuildContext context, bool value) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        color: value ? colors.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: value ? colors.primary : colors.outline,
          width: 1.2,
        ),
      ),
      child:
          value
              ? Icon(Icons.check_rounded, size: 12, color: colors.onPrimary)
              : null,
    );
  }

  Widget _row(
    BuildContext context, {
    required Widget child,
    VoidCallback? onTap,
  }) {
    return SizedBox(
      width: _contentWidth,
      height: AppMenuMetrics.itemHeight,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppMenuMetrics.itemRadius),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppMenuMetrics.itemInset,
          ),
          child: child,
        ),
      ),
    );
  }
}
