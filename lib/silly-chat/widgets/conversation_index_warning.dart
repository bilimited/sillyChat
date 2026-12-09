import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../notifiers/conversation_notifier.dart';

/// 摘要故障独立展示，正文保存成功时不提示重新发送消息。
class ConversationIndexWarning extends ConsumerStatefulWidget {
  const ConversationIndexWarning({super.key});

  @override
  ConsumerState<ConversationIndexWarning> createState() =>
      _ConversationIndexWarningState();
}

class _ConversationIndexWarningState
    extends ConsumerState<ConversationIndexWarning> {
  bool _repairing = false;

  Future<void> _repair() async {
    setState(() => _repairing = true);
    try {
      await ref.read(conversationsProvider.notifier).reload();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('摘要修复失败，请重试')));
    } finally {
      if (mounted) setState(() => _repairing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = ref.watch(conversationsProvider).asData?.value.indexError;
    if (error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Tooltip(
            message: error.toString(),
            child: const Text('摘要索引异常，会话正文不受影响。'),
          ),
          TextButton(
            onPressed: _repairing ? null : _repair,
            child: Text(_repairing ? '修复中…' : '修复摘要'),
          ),
        ],
      ),
    );
  }
}
