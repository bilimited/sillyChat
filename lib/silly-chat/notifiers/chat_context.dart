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
  'char': '回复角色名称（群聊同名时使用短别名）',
  'char_id': '回复角色 ID',
  'prompt': '角色提示词',
  'brief': '完整角色简介（助手为空）',
  'relations': '指向会话内其他成员的关系描述',
  'user': '会话绑定的用户角色名称',
  'user_brief': '会话绑定的用户角色简介',
  'time': '请求开始时的本地时间',
  'group': '群聊名称（单聊为空）',
  'group_prompt': '群聊背景与规则（单聊为空）',
  'members': '群成员名称与简短介绍（介绍为空时使用完整提示词，同名时使用短别名，单聊为空）',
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
    GroupConversation() =>
      conversation.targetCharacterId ?? (throw StateError('尚无回复角色，请先指定群成员发言')),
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
  bool labelSenders = false,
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
  String keyOf(MessageSender sender) => switch (sender) {
    UserSender(:final userId) => 'user:$userId',
    CharacterSender(:final characterId) => 'character:$characterId',
  };
  String rawNameOf(MessageSender sender) => switch (sender) {
    UserSender(:final userId) =>
      userId == UserSender.selfId
          ? '我'
          : userId == userCharacter?.id
          ? userCharacter!.name
          : characters[userId]?.isUser == true
          ? characters[userId]!.name
          : '用户角色已删除',
    CharacterSender(:final characterId) =>
      characters[characterId]?.name ?? '角色已删除',
  };
  final userSender =
      userCharacter == null ? const UserSender() : UserSender(userCharacter.id);
  final groupNames = <String, String>{};
  if (isGroup) {
    final names = <String, String>{};
    void add(MessageSender sender) =>
        names.putIfAbsent(keyOf(sender), () => rawNameOf(sender));
    for (final id in selected.memberIds) {
      add(CharacterSender(id));
    }
    add(userSender);
    // 使用整条当前路径分配名称，重生成截断和切换回复角色不会改变别名。
    for (final message in conversation.messages) {
      add(message.sender);
    }
    final counts = <String, int>{};
    for (final name in names.values) {
      counts.update(name, (count) => count + 1, ifAbsent: () => 1);
    }
    final used = names.values.toSet();
    final next = <String, int>{};
    for (final entry in names.entries) {
      var name = entry.value;
      if (counts[name]! > 1) {
        var index = next[name] ?? 1;
        while (!used.add('$name·$index')) {
          index++;
        }
        next[name] = index + 1;
        name = '$name·$index';
      }
      groupNames[entry.key] = name;
    }
  }
  String nameOf(MessageSender sender) =>
      groupNames[keyOf(sender)] ?? rawNameOf(sender);
  String memberText(String id) {
    final character = characters[id];
    final name = nameOf(CharacterSender(id));
    final description =
        character is RoleplayCharacter && character.brief.trim().isNotEmpty
            ? character.brief.trim()
            : character?.prompt.trim() ?? '';
    return description.isEmpty ? name : '$name：$description';
  }

  bool isTarget(MessageSender sender) =>
      sender is CharacterSender && sender.characterId == targetId;
  // 外层长度仍为业务消息数，深度插入永远发生在整条回复之外。
  final historyMessages = [
    for (final message in history)
      expandMessageContent(
        message,
        assistant: isTarget(message.sender),
        replayTools: target is AssistantCharacter,
        imageForId: imageForId,
        prefix:
            labelSenders
                ? '[${nameOf(message.sender)}｜${keyOf(message.sender)}]\n'
                : isGroup && !isTarget(message.sender)
                ? '[${nameOf(message.sender)}]\n'
                : '',
      ),
  ];
  final time = (now ?? DateTime.now()).toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  final variables = <String, String>{
    'char': isGroup ? nameOf(CharacterSender(targetId)) : target.name,
    'char_id': target.id,
    'prompt': target.prompt,
    'brief': target is RoleplayCharacter ? target.brief : '',
    'relations':
        target is RoleplayCharacter
            ? [
              for (final relation in target.relations)
                if (relation.targetCharacterId != targetId &&
                    selected.memberIds.contains(relation.targetCharacterId) &&
                    characters.containsKey(relation.targetCharacterId))
                  isGroup
                      ? '${nameOf(CharacterSender(relation.targetCharacterId))}：${relation.description}'
                      : '${characters[relation.targetCharacterId]!.name}（${relation.targetCharacterId}）：${relation.description}',
            ].join('\n')
            : '',
    'user': isGroup ? nameOf(userSender) : userCharacter?.name ?? '我',
    'user_brief': userCharacter?.brief ?? '',
    'time':
        '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}:${two(time.second)}',
    'group': isGroup ? group!.name : '',
    'group_prompt': isGroup ? group!.prompt : '',
    'members':
        isGroup
            ? [for (final id in selected.memberIds) memberText(id)].join('\n')
            : '',
  };
  final messages = <api.ChatMessage>[];
  final prompts =
      (preset ??
              Preset.builtIn(
                isGroup
                    ? PresetKind.group
                    : PresetKind.forCharacter(target.kind),
              ))
          .entries;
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
