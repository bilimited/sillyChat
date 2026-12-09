import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../notifiers/chat_notifier.dart';
import '../notifiers/conversation_notifier.dart';
import '../repositories/conversation_repository.dart';

class ConversationIssuesDialog extends ConsumerStatefulWidget {
  const ConversationIssuesDialog({super.key});

  @override
  ConsumerState<ConversationIssuesDialog> createState() =>
      _ConversationIssuesDialogState();
}

class _ConversationIssuesDialogState
    extends ConsumerState<ConversationIssuesDialog> {
  final _details = <String, Future<ConversationIssueDetails>>{};
  String? _busyId;
  String? _notice;

  Future<void> _act(String id, {bool delete = false}) async {
    setState(() {
      _busyId = id;
      _notice = null;
    });
    try {
      if (delete) {
        await ref.read(conversationsProvider.notifier).delete(id);
      } else {
        await ref.read(chatProvider(id).notifier).reload();
      }
      if (mounted)
        setState(() => _notice = delete ? '已删除会话：$id' : '已重新加载会话：$id');
    } catch (error) {
      if (mounted)
        setState(() => _notice = '${delete ? '删除失败' : '重新加载失败，原文件已保留'}：$error');
    } finally {
      if (mounted)
        setState(() {
          _busyId = null;
          _details.remove(id);
        });
    }
  }

  String _date(DateTime? date) {
    if (date == null) return '无法读取';
    final value = date.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${value.year}-${two(value.month)}-${two(value.day)} ${two(value.hour)}:${two(value.minute)}:${two(value.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(conversationsProvider);
    final issues = catalog.asData?.value.issues;
    return AlertDialog(
      title: const Text('无法读取的会话'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_notice != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: SelectableText(_notice!),
                ),
              if (issues == null)
                const Text('暂时无法读取会话列表，请关闭后重试。')
              else if (issues.isEmpty)
                const Text('没有无法读取的会话。')
              else
                for (final issue in issues)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText('ID：${issue.id}'),
                        FutureBuilder<ConversationIssueDetails>(
                          future: _details.putIfAbsent(
                            issue.id,
                            () async => (await ref.read(
                              conversationRepositoryProvider.future,
                            )).inspectIssue(issue.id),
                          ),
                          builder: (context, snapshot) {
                            if (snapshot.connectionState !=
                                ConnectionState.done)
                              return const Text('正在读取时间…');
                            final details = snapshot.data;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('创建时间：${_date(details?.createdAt)}'),
                                Text('修改时间：${_date(details?.updatedAt)}'),
                                if (details?.createdAt == null ||
                                    details?.updatedAt == null)
                                  Text(
                                    '文件修改时间：${_date(details?.fileModifiedAt)}',
                                  ),
                                if (snapshot.hasError)
                                  Text('详情读取失败：${snapshot.error}'),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                        SelectableText('原因：${issue.error}'),
                        Wrap(
                          spacing: 8,
                          children: [
                            TextButton.icon(
                              key: ValueKey('reload-issue-${issue.id}'),
                              onPressed:
                                  _busyId == null ? () => _act(issue.id) : null,
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('重新加载'),
                            ),
                            TextButton.icon(
                              key: ValueKey('delete-issue-${issue.id}'),
                              style: TextButton.styleFrom(
                                foregroundColor:
                                    Theme.of(context).colorScheme.error,
                              ),
                              onPressed:
                                  _busyId == null
                                      ? () => _act(issue.id, delete: true)
                                      : null,
                              icon: const Icon(Icons.delete_outline_rounded),
                              label: const Text('删除'),
                            ),
                          ],
                        ),
                        if (_busyId == issue.id)
                          const LinearProgressIndicator(),
                        const Divider(),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
