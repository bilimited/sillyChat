import 'package:material_ui/material_ui.dart';

/// 消息版本的紧凑切换条，只展示序号并回调相邻版本，不访问聊天状态。
class MessageVersionSwitcher extends StatelessWidget {
  const MessageVersionSwitcher({
    super.key,
    required this.index,
    required this.count,
    this.onPrevious,
    this.onNext,
  });

  /// 当前版本从 0 开始的序号。
  final int index;
  final int count;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Widget step(IconData icon, String tooltip, VoidCallback? onPressed) =>
        IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          icon: Icon(icon, size: 18),
          constraints: const BoxConstraints.tightFor(width: 28, height: 40),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        step(Icons.chevron_left_rounded, '上一个版本', onPrevious),
        Text(
          '${index + 1}/$count',
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        step(Icons.chevron_right_rounded, '下一个版本', onNext),
      ],
    );
  }
}
