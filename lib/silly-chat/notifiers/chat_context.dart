import '../api/chat_message.dart' as api;
import '../models/character.dart';
import '../models/chat_group.dart';
import '../models/conversation.dart';
import '../models/message.dart';
import '../models/preset.dart';
import '../models/lorebook.dart';
import '../models/lorebook_evaluation.dart';

class ChatContextResult {
  ChatContextResult({
    required Iterable<api.ChatMessage> messages,
    Iterable<LorebookDiagnostic> diagnostics = const [],
    Map<String, Set<LorebookActivationSource>> lorebookSources = const {},
    Iterable<ResolvedLorebookEntry> lorebookEntries = const [],
  }) : messages = List.unmodifiable(messages),
       diagnostics = List.unmodifiable(diagnostics),
       lorebookEntries = List.unmodifiable(lorebookEntries),
       lorebookSources = Map.unmodifiable({
         for (final source in lorebookSources.entries)
           source.key: Set<LorebookActivationSource>.unmodifiable(source.value),
       });
  final List<api.ChatMessage> messages;
  final List<LorebookDiagnostic> diagnostics;
  final List<ResolvedLorebookEntry> lorebookEntries;
  final Map<String, Set<LorebookActivationSource>> lorebookSources;
}

const promptVariables = <String, String>{
  'char': '回复角色名称',
  'prompt': '角色提示词',
  'brief': '完整角色简介（助手为空）',
  'relations': '指向会话内其他成员的关系描述',
  'user': '当前用户角色名称',
  'user_brief': '当前用户角色简介',
  'time': '请求开始时的本地时间',
};

/// 只扫描模板一次；插入值和转义后的字面量不再求值。
({String text, Set<String> unknownVariables}) renderPromptText(
  String template,
  Map<String, String> variables,
) {
  final unknown = <String>{};
  final text = template.replaceAllMapped(RegExp(r'\\?\{\{([^{}\r\n]*)\}\}'), (
    match,
  ) {
    final literal = match.group(0)!;
    if (literal.startsWith(r'\')) return literal.substring(1);
    final key = match.group(1)!.trim();
    if (variables.containsKey(key)) return variables[key]!;
    unknown.add(key);
    return literal;
  });
  return (text: text, unknownVariables: Set.unmodifiable(unknown));
}

/// 筛选和插入共用同一套目标角色、重生成截断及完整消息选择规则。
({Character target, List<Message> history, List<String> memberIds})
selectChatHistory({
  required Conversation conversation,
  ChatGroup? group,
  required Map<String, Character> characters,
  String? replyCharacterId,
  String? regenerateMessageId,
}) {
  var history = conversation.messages;
  String? targetId = replyCharacterId;
  if (regenerateMessageId != null) {
    final index = history.indexWhere(
      (message) => message.id == regenerateMessageId,
    );
    if (index < 0) throw StateError('消息不存在: $regenerateMessageId');
    final sender = history[index].sender;
    if (sender is! CharacterSender) throw StateError('只能重新生成角色或助手的消息');
    if (targetId != null && targetId != sender.characterId) {
      throw ArgumentError('重生成目标必须是原消息发送者');
    }
    targetId = sender.characterId;
    history = history.sublist(0, index);
  }
  targetId ??= switch (conversation) {
    DirectConversation(:final characterId) => characterId,
    GroupConversation() => throw ArgumentError('群聊必须指定回复成员'),
  };
  final memberIds = switch (conversation) {
    DirectConversation(:final characterId) => [characterId],
    GroupConversation(:final groupId) =>
      group?.id == groupId
          ? group!.memberCharacterIds
          : throw StateError('缺少匹配的群聊定义: $groupId'),
  };
  if (!memberIds.contains(targetId)) throw StateError('回复角色不是会话成员');
  final target = characters[targetId];
  if (target == null || target.id != targetId)
    throw StateError('回复角色不存在: $targetId');
  if (target.isUser) throw StateError('用户角色不能作为回复角色');

  return (
    target: target,
    memberIds: List.unmodifiable(memberIds),
    history: List.unmodifiable([
      for (final message in history)
        if (message.state == MessageState.complete) message,
    ]),
  );
}

/// 兼容不需要世界书诊断的文本/图片预检查调用。
List<api.ChatMessage> buildChatContext({
  required Conversation conversation,
  ChatGroup? group,
  required Map<String, Character> characters,
  RoleplayCharacter? userCharacter,
  String? replyCharacterId,
  String? regenerateMessageId,
  Preset? preset,
  DateTime? now,
  api.ChatPart Function(String id)? imageForId,
  Iterable<ResolvedLorebookEntry> lorebookEntries = const [],
}) =>
    buildChatContextResult(
      conversation: conversation,
      group: group,
      characters: characters,
      userCharacter: userCharacter,
      replyCharacterId: replyCharacterId,
      regenerateMessageId: regenerateMessageId,
      preset: preset,
      now: now,
      imageForId: imageForId,
      lorebookEntries: lorebookEntries,
    ).messages;

/// 按预设顺序展开，不合并消息或修改历史正文。所有深度基于未注入的历史。
ChatContextResult buildChatContextResult({
  required Conversation conversation,
  ChatGroup? group,
  required Map<String, Character> characters,
  RoleplayCharacter? userCharacter,
  String? replyCharacterId,
  String? regenerateMessageId,
  Preset? preset,
  DateTime? now,
  api.ChatPart Function(String id)? imageForId,
  Iterable<ResolvedLorebookEntry> lorebookEntries = const [],
}) {
  final selected = selectChatHistory(
    conversation: conversation,
    group: group,
    characters: characters,
    replyCharacterId: replyCharacterId,
    regenerateMessageId: regenerateMessageId,
  );
  final target = selected.target;
  final targetId = target.id;
  final history = selected.history;

  final isGroup = conversation is GroupConversation;
  if (userCharacter != null && !userCharacter.isUser) {
    throw ArgumentError('当前用户身份必须是用户角色');
  }
  String nameOf(MessageSender sender) => switch (sender) {
    UserSender(:final userId) =>
      userId == UserSender.selfId
          ? '我'
          : characters[userId]?.isUser == true
          ? characters[userId]!.name
          : '用户角色已删除 $userId',
    CharacterSender(:final characterId) =>
      characters[characterId]?.name ?? '角色已删除 $characterId',
  };
  // 外层长度仍为业务消息数，深度插入永远发生在整条回复之外。
  final historyMessages = [
    for (final message in history)
      expandMessageContent(
        message,
        assistant:
            message.sender is CharacterSender &&
            (message.sender as CharacterSender).characterId == targetId,
        replayTools: target is AssistantCharacter,
        imageForId: imageForId,
        prefix:
            isGroup
                ? '[${nameOf(message.sender)} | ${switch (message.sender) {
                  UserSender(:final userId) => userId,
                  CharacterSender(:final characterId) => characterId,
                }}]\n'
                : '',
      ),
  ];
  final time = (now ?? DateTime.now()).toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  final variables = <String, String>{
    'char': target.name,
    'prompt': target.prompt,
    'brief': target is RoleplayCharacter ? target.brief : '',
    'relations':
        target is RoleplayCharacter
            ? [
              for (final relation in target.relations)
                if (relation.targetCharacterId != targetId &&
                    selected.memberIds.contains(relation.targetCharacterId) &&
                    characters.containsKey(relation.targetCharacterId))
                  '${characters[relation.targetCharacterId]!.name}（${relation.targetCharacterId}）：${relation.description}',
            ].join('\n')
            : '',
    'user': userCharacter?.name ?? '我',
    'user_brief': userCharacter?.brief ?? '',
    'time':
        '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}:${two(time.second)}',
  };
  final messages = <api.ChatMessage>[
    if (isGroup)
      api.ChatMessage.text(
        api.ChatRole.system,
        [
          '这是群聊。只以 ${target.name}（角色 ID：${target.id}）的身份发言，不代替其他成员回复。',
          if (group!.prompt.trim().isNotEmpty) group.prompt,
        ].join('\n\n'),
      ),
  ];
  final prompts = (preset ?? Preset.builtIn(target.kind)).entries;
  final slots = <String, List<api.ChatMessage>>{};
  final depths = <int, List<api.ChatMessage>>{};
  final diagnostics = <LorebookDiagnostic>[];
  final entries = List<ResolvedLorebookEntry>.unmodifiable(lorebookEntries);
  for (final resolved in entries) {
    final entry = resolved.entry;
    if (!entry.enabled) continue;
    String? issue;
    final message = api.ChatMessage.text(switch (entry.role) {
      PromptRole.system => api.ChatRole.system,
      PromptRole.user => api.ChatRole.user,
      PromptRole.assistant => api.ChatRole.assistant,
    }, entry.content);
    if (entry.content.trim().isEmpty) {
      issue = '条目正文为空，已跳过';
    } else {
      switch (entry.position) {
        case SlotPosition(:final slotKey):
          if (prompts.whereType<LorebookSlotPromptEntry>().any(
            (p) => p.enabled && p.slotKey == slotKey,
          )) {
            slots.putIfAbsent(slotKey, () => []).add(message);
          } else {
            issue = '预设缺少或停用了插槽 $slotKey，已跳过';
          }
        case HistoryDepthPosition(:final depth):
          if (prompts.any((p) => p is HistoryPromptEntry && p.enabled)) {
            final index =
                depth >= historyMessages.length
                    ? 0
                    : historyMessages.length - depth;
            depths.putIfAbsent(index, () => []).add(message);
          } else {
            issue = '预设未展开聊天历史，深度条目已跳过';
          }
      }
    }
    if (issue != null)
      diagnostics.add(
        LorebookDiagnostic(
          lorebookId: resolved.lorebookId,
          entryId: entry.id,
          reason: issue,
        ),
      );
  }
  for (final entry in prompts) {
    if (!entry.enabled) continue;
    switch (entry) {
      case HistoryPromptEntry():
        for (var i = 0; i <= historyMessages.length; i++) {
          messages.addAll(depths[i] ?? const []);
          if (i < historyMessages.length) messages.addAll(historyMessages[i]);
        }
      case LorebookSlotPromptEntry(:final slotKey):
        messages.addAll(slots[slotKey] ?? const []);
      case TextPromptEntry():
        final text = renderPromptText(entry.content, variables).text;
        if (text.trim().isNotEmpty)
          messages.add(
            api.ChatMessage.text(switch (entry.role) {
              PromptRole.system => api.ChatRole.system,
              PromptRole.user => api.ChatRole.user,
              PromptRole.assistant => api.ChatRole.assistant,
            }, text),
          );
    }
  }
  return ChatContextResult(
    messages: messages,
    diagnostics: diagnostics,
    lorebookEntries: entries,
  );
}

/// 仅还原已完成的结构化记录，标签文本永不作为工具协议解释。
List<api.ChatMessage> expandMessageContent(
  Message message, {
  required bool assistant,
  bool replayTools = true,
  String prefix = '',
  api.ChatPart Function(String id)? imageForId,
}) {
  final result = <api.ChatMessage>[];
  var buffer = <api.ChatPart>[if (prefix.isNotEmpty) api.TextPart(prefix)];
  final role = assistant ? api.ChatRole.assistant : api.ChatRole.user;
  void flush() {
    if (buffer.isEmpty) return;
    result.add(api.ChatMessage(role: role, parts: buffer));
    buffer = [];
  }

  for (final part in message.parts) {
    switch (part) {
      case MessageTextPart(:final text):
        buffer.add(api.TextPart(text));
      case MessageImagePart(:final attachmentId):
        buffer.add(
          imageForId?.call(attachmentId) ?? api.TextPart('[图片：$attachmentId]'),
        );
      case MessageReasoningPart(:final part):
        if (assistant && replayTools) buffer.add(part);
      case MessageToolRoundPart():
        if (assistant && replayTools) {
          if (!part.complete) throw const FormatException('不能还原未完成工具轮次');
          buffer.addAll(part.response.parts);
          flush();
          for (final execution in part.executions) {
            result.add(
              api.ChatMessage(
                role: api.ChatRole.tool,
                parts: [
                  api.ToolResultPart(execution.callId, execution.output!),
                ],
              ),
            );
          }
        } else {
          if (part.text.isNotEmpty) buffer.add(api.TextPart(part.text));
          for (final call in part.calls) {
            buffer.add(api.TextPart('[调用了工具：${call.name}]'));
          }
        }
    }
  }
  flush();
  return result;
}
