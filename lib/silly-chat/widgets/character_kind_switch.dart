import 'package:flutter/material.dart';

/// 胶囊式类别切换，沿用 TabController 的点击与滑动联动。
class CharacterKindSwitch extends StatelessWidget {
  const CharacterKindSwitch({super.key, this.controller});

  final TabController? controller;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 48,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: colors.surfaceContainerHighest,
          shape: const StadiumBorder(),
        ),
        child: TabBar(
          controller: controller,
          padding: const EdgeInsets.all(4),
          dividerHeight: 0,
          indicatorSize: TabBarIndicatorSize.tab,
          indicator: ShapeDecoration(
            color: colors.primary,
            shape: const StadiumBorder(),
          ),
          labelColor: colors.onPrimary,
          unselectedLabelColor: colors.onSurfaceVariant,
          labelStyle: const TextStyle(fontWeight: FontWeight.w600),
          splashBorderRadius: BorderRadius.circular(24),
          tabs: const [Tab(text: '角色'), Tab(text: '助手')],
        ),
      ),
    );
  }
}
