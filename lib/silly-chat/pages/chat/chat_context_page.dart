import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/chat_message.dart' as api;
import '../../models/conversation.dart';
import '../../notifiers/chat_notifier.dart';

class ChatContextPage extends ConsumerWidget {
  const ChatContextPage({super.key, required this.conversation});

  final Conversation conversation;

  Widget _image(String url) {
    final data = Uri.parse(url).data;
    if (data == null) return SelectableText(url);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 320),
      child: Image.memory(
        data.contentAsBytes(),
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const Text('图片无法显示'),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = chatContextInspectionProvider(conversation);
    final result = ref.watch(provider);
    return Scaffold(
      appBar: AppBar(title: const Text('检视上下文')),
      body: SafeArea(
        child: result.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error:
              (error, _) => Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('上下文构建失败：$error', textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: () => ref.invalidate(provider),
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              ),
          data:
              (result) => ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text('以下为当前已保存消息构建的上下文，按发送顺序展示，不包含未发送的草稿。'),
                  const SizedBox(height: 12),
                  for (final issue in result.diagnostics)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '世界书 ${issue.lorebookId}${issue.entryId == null ? '' : ' / ${issue.entryId}'}：${issue.reason}',
                      ),
                    ),
                  if (result.messages.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text('预设未生成任何消息，请检查条目开关与内容。'),
                    ),
                  for (var i = 0; i < result.messages.length; i++)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              '${i + 1} · ${result.messages[i].role.name}',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            for (final part in result.messages[i].parts)
                              Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: switch (part) {
                                  api.TextPart(:final text) => SelectableText(
                                    text,
                                  ),
                                  api.ImagePart(:final url) => _image(url),
                                  _ => SelectableText(
                                    jsonEncode(part.toJson()),
                                  ),
                                },
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
        ),
      ),
    );
  }
}
