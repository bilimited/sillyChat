import 'package:material_ui/material_ui.dart';

/// 下拉菜单的统一入口，集中处理面板宽度、与按钮右对齐及条目样式。
///
/// 直接使用 [MenuAnchor] 的三个坑：
/// 1. `MenuStyle.minimumSize` 对面板不生效，条目按内容收缩会让面板过窄，
///    这里把每个条目包成固定宽度；
/// 2. 右对齐需要按面板宽度反算 `alignmentOffset`，这里由 [width] 与
///    [anchorWidth] 推导，不再手写魔法数；
/// 3. `CheckboxMenuButton` / `MenuItemButton` 会把自身的 key 透传给内部按钮，
///    调用方在条目上传入 key 会命中两个 widget，这里由包装组件接收 key 而不再下传。
class AppMenuAnchor extends StatelessWidget {
  const AppMenuAnchor({
    super.key,
    required this.builder,
    required this.items,
    this.controller,
    this.width = 200,
    this.anchorWidth = 48,
    this.gap = 2,
  });

  /// 触发按钮；controller 用于开合，`isOpen` 可驱动选中态。
  final Widget Function(BuildContext context, MenuController controller)
  builder;

  /// 菜单条目，通常由 [MenuSectionLabel]、[MenuCheckItem]、[MenuChoiceItem] 与分隔线组成。
  final List<Widget> items;

  final MenuController? controller;

  /// 面板宽度，条目会统一撑满该宽度。
  final double width;

  /// 触发按钮的宽度，用于让面板右边缘与按钮右边缘对齐。
  final double anchorWidth;

  /// 面板与按钮之间的垂直间距。
  final double gap;

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      controller: controller,
      alignmentOffset: Offset(anchorWidth - width, gap),
      style: const MenuStyle(visualDensity: VisualDensity.compact),
      menuChildren: [
        for (final item in items) SizedBox(width: width, child: item),
      ],
      builder: (context, controller, _) => builder(context, controller),
    );
  }
}

/// 菜单内的分区标题。
class MenuSectionLabel extends StatelessWidget {
  const MenuSectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 4),
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 多选条目：勾选后面板不关闭，状态由调用方的 `setState` 刷新。
class MenuCheckItem extends StatelessWidget {
  const MenuCheckItem({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return CheckboxMenuButton(
      value: value,
      closeOnActivate: false,
      onChanged: (selected) => onChanged(selected ?? false),
      child: Text(label),
    );
  }
}

/// 单选条目：点击后关闭面板，选中项右侧显示勾选。
class MenuChoiceItem extends StatelessWidget {
  const MenuChoiceItem({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    return MenuItemButton(
      onPressed: onSelected,
      trailingIcon:
          selected
              ? Icon(
                Icons.check_rounded,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              )
              : null,
      child: Text(label),
    );
  }
}
