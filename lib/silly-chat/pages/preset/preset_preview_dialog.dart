import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/character.dart';
import '../../models/conversation.dart';
import '../../models/chat_group.dart';
import '../../notifiers/chat_group_notifier.dart';
import '../../models/preset.dart';
import '../../notifiers/character_notifier.dart';
import '../../notifiers/chat_context.dart';
import '../../notifiers/chat_notifier.dart';
import '../../notifiers/conversation_notifier.dart';
import '../../notifiers/lorebook_notifier.dart';
import '../../notifiers/lorebook_context.dart';
import '../../notifiers/settings_notifier.dart';
import '../../models/lorebook_evaluation.dart';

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
  String? _groupId;
  final _time = DateTime.now();
  Object? _previewKey;
  Future<ChatContextResult>? _preview;

  @override
  Widget build(BuildContext context) {
    final characters = ref.watch(charactersProvider);
    final user = ref.watch(activeUserCharacterProvider);
    final summaries = ref.watch(visibleConversationsProvider);
    final lorebooks = ref.watch(lorebooksProvider);
    final settings = ref.watch(settingsProvider);
    final evaluate = ref.watch(lorebookEvaluatorProvider);
    final byId = {
      for (final c in characters.asData?.value.items ?? <Character>[]) c.id: c,
    };
    final snapshot =
        _conversationId == null
            ? null
            : ref.watch(chatProvider(_conversationId!));
    final conversation = snapshot?.asData?.value;
    final isGroupPreset =
        widget.preset.id == Preset.builtIn(PresetKind.group).id;
    final groups =
        isGroupPreset || conversation is GroupConversation
            ? ref.watch(chatGroupsProvider)
            : null;
    final groupItems = groups?.asData?.value.items ?? <ChatGroup>[];
    final groupId =
        conversation is GroupConversation
            ? conversation.groupId
            : _groupId ?? groupItems.firstOrNull?.id;
    final group = groupItems.where((g) => g.id == groupId).firstOrNull;
    final candidates =
        byId.values
            .where(
              (c) =>
                  !c.isUser &&
                  (conversation is GroupConversation ||
                          (conversation == null && isGroupPreset)
                      ? group?.memberCharacterIds.contains(c.id) == true
                      : conversation == null ||
                          conversation.characterIds.contains(c.id)),
            )
            .toList();
    final targetId =
        conversation != null
            ? conversation.targetCharacterId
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
    if (characters.isLoading ||
        user.isLoading ||
        snapshot?.isLoading == true ||
        lorebooks.isLoading ||
        settings.isLoading ||
        groups?.isLoading == true) {
      preview = const Center(child: CircularProgressIndicator());
    } else if (characters.hasError ||
        user.hasError ||
        snapshot?.hasError == true ||
        lorebooks.hasError ||
        settings.hasError ||
        groups?.hasError == true) {
      preview = const Center(child: Text('预览数据无法读取，请关闭后重试；原文件已保留。'));
    } else if (_conversationId != null && conversation == null) {
      preview = const Center(child: Text('所选会话已不存在，请重新选择。'));
    } else if (conversation != null &&
        conversation.userCharacterId != user.requireValue.id) {
      preview = const Center(child: Text('所选会话属于其他身份，请重新选择。'));
    } else if ((conversation is GroupConversation || isGroupPreset) &&
        group == null) {
      preview = const Center(child: Text('请选择可用群聊，群聊定义缺失时无法预览。'));
    } else if (conversation is GroupConversation && targetId == null) {
      preview = const Center(child: Text('尚无回复角色，请先指定群成员发言。'));
    } else if (!byId.containsKey(targetId)) {
      preview = const Center(child: Text('请选择可用角色；缺失的回复角色无法预览。'));
    } else {
      try {
        final key = (
          conversation,
          group,
          targetId,
          widget.preset,
          characters.requireValue,
          lorebooks.requireValue,
          settings.requireValue,
          user.requireValue,
          evaluate,
        );
        if (_previewKey != key) {
          _previewKey = key;
          _preview = buildLorebookChatContext(
            conversation:
                conversation ??
                (isGroupPreset
                    ? GroupConversation(
                      id: 'preview',
                      userCharacterId: user.requireValue.id,
                      name: group!.name,
                      groupId: group.id,
                      createdAt: _time,
                      updatedAt: _time,
                    )
                    : DirectConversation(
                      id: 'preview',
                      userCharacterId: user.requireValue.id,
                      name: '预览',
                      characterId: targetId!,
                      createdAt: _time,
                      updatedAt: _time,
                    )),
            group: group,
            characters: byId,
            userCharacter: user.requireValue,
            replyCharacterId: targetId,
            preset: widget.preset,
            now: _time,
            lorebooks: lorebooks.requireValue,
            globalLorebookIds: settings.requireValue.globalLorebookIds,
            evaluate: evaluate,
          );
        }
        preview = FutureBuilder<ChatContextResult>(
          future: _preview,
          builder: (context, snapshot) {
            if (snapshot.hasError)
              return Center(child: Text('预览失败：${snapshot.error}'));
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final result = snapshot.requireData;
            final messages = result.messages;
            final names = {
              for (final book in lorebooks.requireValue.items)
                book.id: book.name,
            };
            String bookName(String id) => names[id] ?? '已删除的世界书（$id）';
            const labels = {
              LorebookActivationSource.global: '全局激活',
              LorebookActivationSource.character: '角色绑定',
              LorebookActivationSource.conversation: '聊天中激活',
            };
            return ListView(
              children: [
                for (final source in result.lorebookSources.entries)
                  Text(
                    '${bookName(source.key)}：${source.value.map((s) => labels[s]).join('、')}',
                  ),
                for (final entry in result.lorebookEntries)
                  Text('${entry.entry.name}：${entry.reason}'),
                for (final issue in result.diagnostics)
                  Text(
                    '${bookName(issue.lorebookId)}${issue.entryId == null ? '' : ' / ${result.lorebookEntries.where((e) => e.lorebookId == issue.lorebookId && e.entry.id == issue.entryId).firstOrNull?.entry.name ?? issue.entryId}'}：${issue.reason}',
                  ),
                if (messages.isEmpty) const Text('预设未生成任何消息'),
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
          },
        );
      } catch (error) {
        preview = Center(child: Text('预览失败：$error'));
      }
    }
    final options =
        (summaries.asData?.value.items ?? <ConversationSummary>[])
            .where((c) => (c.mode == ConversationMode.group) == isGroupPreset)
            .toList();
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
              if (isGroupPreset && conversation == null)
                DropdownButtonFormField<String>(
                  key: ValueKey('preview-group-$groupId'),
                  initialValue: group?.id,
                  decoration: const InputDecoration(labelText: '群聊'),
                  items: [
                    for (final item in groupItems)
                      DropdownMenuItem(value: item.id, child: Text(item.name)),
                  ],
                  onChanged:
                      (id) => setState(() {
                        _groupId = id;
                        _characterId = null;
                      }),
                ),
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
                    conversation != null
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
