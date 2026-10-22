import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/character.dart';
import '../../models/conversation.dart';
import '../../models/preset.dart';
import '../../notifiers/character_notifier.dart';
import '../../notifiers/chat_context.dart';
import '../../notifiers/chat_notifier.dart';
import '../../notifiers/conversation_notifier.dart';

class PresetPreviewDialog extends ConsumerStatefulWidget {
  const PresetPreviewDialog({
    super.key,
    required this.preset,
    this.characterId,
    this.conversationId,
  });
  final Preset preset;
  final String? characterId;
  final String? conversationId;
  @override
  ConsumerState<PresetPreviewDialog> createState() =>
      _PresetPreviewDialogState();
}

class _PresetPreviewDialogState extends ConsumerState<PresetPreviewDialog> {
  late String? _characterId = widget.characterId;
  late String? _conversationId = widget.conversationId;
  final _time = DateTime.now();

  @override
  Widget build(BuildContext context) {
    final characters = ref.watch(charactersProvider);
    final summaries = ref.watch(conversationsProvider);
    final byId = {
      for (final c in characters.asData?.value.items ?? <Character>[]) c.id: c,
    };
    final snapshot =
        _conversationId == null
            ? null
            : ref.watch(chatProvider(_conversationId!));
    final conversation = snapshot?.asData?.value;
    final candidates =
        byId.values
            .where(
              (c) =>
                  conversation == null ||
                  conversation.characterIds.contains(c.id),
            )
            .toList();
    final targetId =
        conversation is DirectConversation
            ? conversation.characterId
            : candidates.any((c) => c.id == _characterId)
            ? _characterId
            : candidates.firstOrNull?.id;
    final warnings = <String>{
      for (final entry in widget.preset.entries
          .whereType<TextPromptEntry>()
          .where((e) => e.enabled))
        ...renderPromptText(entry.content, {
          for (final key in promptVariables.keys) key: '',
        }).unknownVariables,
    };
    Widget preview;
    if (characters.isLoading || snapshot?.isLoading == true) {
      preview = const Center(child: CircularProgressIndicator());
    } else if (characters.hasError || snapshot?.hasError == true) {
      preview = const Center(child: Text('预览数据无法读取，请关闭后重试；原文件已保留。'));
    } else if (_conversationId != null && conversation == null) {
      preview = const Center(child: Text('所选会话已不存在，请重新选择。'));
    } else if (!byId.containsKey(targetId)) {
      preview = const Center(child: Text('请选择可用角色；缺失的回复角色无法预览。'));
    } else {
      try {
        final messages = buildChatContext(
          conversation:
              conversation ??
              DirectConversation(
                id: 'preview',
                name: '预览',
                characterId: targetId!,
                createdAt: _time,
                updatedAt: _time,
              ),
          characters: byId,
          replyCharacterId: targetId,
          preset: widget.preset,
          now: _time,
        );
        preview =
            messages.isEmpty
                ? const Center(child: Text('预设未生成任何消息'))
                : ListView(
                  children: [
                    for (var i = 0; i < messages.length; i++)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${i + 1} · ${messages[i].role.name}',
                                style: Theme.of(context).textTheme.labelLarge,
                              ),
                              const SizedBox(height: 8),
                              SelectableText(messages[i].text),
                            ],
                          ),
                        ),
                      ),
                  ],
                );
      } catch (error) {
        preview = Center(child: Text('预览失败：$error'));
      }
    }
    final options = summaries.asData?.value.items ?? <ConversationSummary>[];
    return Dialog(
      child: SizedBox(
        width: 720,
        height: MediaQuery.sizeOf(context).height * .85,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(child: Text('消息预览')),
                  IconButton(
                    tooltip: '关闭预览',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              DropdownButtonFormField<String>(
                key: ValueKey('preview-conversation-${_conversationId ?? ''}'),
                initialValue: _conversationId ?? '',
                isExpanded: true,
                decoration: const InputDecoration(labelText: '会话'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('空历史（仅预览角色）')),
                  if (_conversationId != null &&
                      !options.any((c) => c.id == _conversationId))
                    DropdownMenuItem(
                      value: _conversationId,
                      child: const Text('当前会话'),
                    ),
                  for (final c in options)
                    DropdownMenuItem(
                      value: c.id,
                      child: Text(c.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged:
                    (id) =>
                        setState(() => _conversationId = id == '' ? null : id),
              ),
              if (summaries.hasError) const Text('会话列表读取失败，当前会话仍可预览'),
              DropdownButtonFormField<String>(
                key: ValueKey('preview-character-$targetId'),
                initialValue:
                    candidates.any((c) => c.id == targetId) ? targetId : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '回复角色'),
                items: [
                  for (final c in candidates)
                    DropdownMenuItem(
                      value: c.id,
                      child: Text(
                        '${c.name} · ${c.id}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged:
                    conversation is DirectConversation
                        ? null
                        : (id) => setState(() => _characterId = id),
              ),
              if (!widget.preset.entries.any(
                (e) => e is HistoryPromptEntry && e.enabled,
              ))
                const Text('本次请求不包含聊天历史'),
              if (warnings.isNotEmpty) Text('未知占位符将保留原文：${warnings.join('、')}'),
              const SizedBox(height: 12),
              Expanded(child: preview),
            ],
          ),
        ),
      ),
    );
  }
}
