import 'package:flutter/material.dart';

/// 独立的消息操作栏，不访问聊天状态或存储。
class MessageToolbar extends StatelessWidget {
  const MessageToolbar({
    super.key,
    required this.onCopy,
    this.onRewind,
    this.onEdit,
    this.busy = false,
    this.onRetry,
  });

  final VoidCallback onCopy;
  final VoidCallback? onEdit;
  final VoidCallback? onRewind;
  final bool busy;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget action(String label, IconData icon, VoidCallback? callback) =>
        IconButton(
          tooltip: label,
          onPressed: busy ? null : callback,
          icon: Icon(icon, size: 18),
          constraints: const BoxConstraints.tightFor(width: 36, height: 40),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
        );
    return Material(
      elevation: 4,
      shadowColor: colors.shadow.withValues(alpha: .15),
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            action('复制消息', Icons.copy_outlined, onCopy),
            if (onEdit != null) action('编辑消息', Icons.edit_outlined, onEdit),
            if (onRewind != null)
              action('回溯到这里', Icons.history_rounded, onRewind),
            if (onRetry != null)
              action('重新生成回复', Icons.refresh_rounded, onRetry),
          ],
        ),
      ),
    );
  }
}
