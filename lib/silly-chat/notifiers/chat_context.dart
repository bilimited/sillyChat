import '../api/chat_message.dart' as api;
import '../models/character.dart';
import '../models/conversation.dart';
import '../models/message.dart';
import '../models/preset.dart';

const promptVariables = <String, String>{
  'char': '回复角色名称',
  'prompt': '角色提示词',
  'brief': '完整角色简介（助手为空）',
  'relations': '指向会话内其他成员的关系描述',
  'user': '当前用户显示名（我）',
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

/// 构造本次回复的文本请求快照；不执行请求，不改变会话或角色。
/// 按预设顺序展开，不合并消息或修改历史正文。
List<api.ChatMessage> buildChatContext({
  required Conversation conversation,
  required Map<String, Character> characters,
  String? replyCharacterId,
  String? regenerateMessageId,
  Preset? preset,
  DateTime? now,
  api.ChatPart Function(String id)? imageForId,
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
  if (!conversation.characterIds.contains(targetId))
    throw StateError('回复角色不是会话成员');
  final target = characters[targetId];
  if (target == null || target.id != targetId)
    throw StateError('回复角色不存在: $targetId');

  final group = conversation is GroupConversation;
  String nameOf(MessageSender sender) => switch (sender) {
    UserSender(:final userId) =>
      userId == UserSender.selfId ? '我' : '用户 $userId',
    CharacterSender(:final characterId) =>
      characters[characterId]?.name ?? '角色已删除 $characterId',
  };
  final historyMessages = [
    for (final message in history)
      if (message.activeVersion.state == MessageVersionState.complete)
        api.ChatMessage(
          role:
              message.sender is CharacterSender &&
                      (message.sender as CharacterSender).characterId ==
                          targetId
                  ? api.ChatRole.assistant
                  : api.ChatRole.user,
          parts: [
            if (message.content.isNotEmpty)
              api.TextPart(
                group
                    ? '[${nameOf(message.sender)} | ${switch (message.sender) {
                      UserSender(:final userId) => userId,
                      CharacterSender(:final characterId) => characterId,
                    }}]\n${message.content}'
                    : message.content,
              ),
            for (final id in message.activeVersion.attachmentIds)
              imageForId?.call(id) ?? api.TextPart('[图片：$id]'),
          ],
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
                    conversation.characterIds.contains(
                      relation.targetCharacterId,
                    ) &&
                    characters.containsKey(relation.targetCharacterId))
                  '${characters[relation.targetCharacterId]!.name}（${relation.targetCharacterId}）：${relation.description}',
            ].join('\n')
            : '',
    'user': '我',
    'time':
        '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}:${two(time.second)}',
  };
  final messages = <api.ChatMessage>[
    if (group)
      api.ChatMessage.text(
        api.ChatRole.system,
        '这是群聊。只以 ${target.name}（角色 ID：${target.id}）的身份发言，不代替其他成员回复。',
      ),
  ];
  for (final entry in (preset ?? Preset.builtIn(target.kind)).entries) {
    if (!entry.enabled) continue;
    switch (entry) {
      case HistoryPromptEntry():
        messages.addAll(historyMessages);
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
  return List.unmodifiable(messages);
}
