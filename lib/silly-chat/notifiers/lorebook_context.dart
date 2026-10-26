import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/chat_message.dart' as api;
import '../models/character.dart';
import '../models/chat_group.dart';
import '../models/conversation.dart';
import '../models/lorebook.dart';
import '../models/lorebook_evaluation.dart';
import '../models/preset.dart';
import '../repositories/entity_repository.dart';
import 'chat_context.dart';

/// 将来可注入关键词/RAG 筛选器；当前不持久化激活配置和请求结果。
final lorebookEvaluatorProvider = Provider<LorebookEvaluator>(
  (ref) => evaluateLorebookEntries,
);

Map<String, Set<LorebookActivationSource>> resolveLorebookSources({
  required Iterable<String> globalIds,
  required Character? character,
  required Conversation? conversation,
}) {
  final sources = <String, Set<LorebookActivationSource>>{};
  void add(Iterable<String> ids, LorebookActivationSource source) {
    for (final id in ids) {
      sources.putIfAbsent(id, () => {}).add(source);
    }
  }

  add(globalIds, LorebookActivationSource.global);
  add(character?.lorebookIds ?? const [], LorebookActivationSource.character);
  add(
    conversation?.lorebookIds ?? const [],
    LorebookActivationSource.conversation,
  );
  return Map.unmodifiable({
    for (final entry in sources.entries)
      entry.key: Set<LorebookActivationSource>.unmodifiable(entry.value),
  });
}

Future<List<ResolvedLorebookEntry>> evaluateLorebookEntries({
  required List<Lorebook> books,
  required LorebookEvaluationContext context,
}) async => List.unmodifiable([
  for (final book in books)
    for (final entry in book.entries)
      if (entry.enabled)
        ResolvedLorebookEntry(
          lorebookId: book.id,
          entry: entry,
          reason: '始终激活',
        ),
]);

/// 仅使用传入的不可变快照；不读取文件、不修改共享状态。
Future<ChatContextResult> buildLorebookChatContext({
  required Conversation conversation,
  ChatGroup? group,
  required Map<String, Character> characters,
  RoleplayCharacter? userCharacter,
  required EntityCollection<Lorebook> lorebooks,
  required Iterable<String> globalLorebookIds,
  String? replyCharacterId,
  String? regenerateMessageId,
  Preset? preset,
  DateTime? now,
  api.ChatPart Function(String id)? imageForId,
  bool labelSenders = false,
  LorebookEvaluator evaluate = evaluateLorebookEntries,
}) async {
  final requestTime = now ?? DateTime.now();
  final characterSnapshot = Map<String, Character>.unmodifiable(characters);
  final selected = selectChatHistory(
    conversation: conversation,
    group: group,
    characters: characterSnapshot,
    replyCharacterId: replyCharacterId,
    regenerateMessageId: regenerateMessageId,
  );
  final sources = resolveLorebookSources(
    globalIds: globalLorebookIds,
    character: selected.target,
    conversation: conversation,
  );
  final byId = {for (final book in lorebooks.items) book.id: book};
  final diagnostics = <LorebookDiagnostic>[];
  for (final issue in lorebooks.issues) {
    if (sources.containsKey(issue.id)) {
      throw StateError('激活的世界书无法读取（${issue.id}），原文件已保留：${issue.error}');
    }
  }
  final books = <Lorebook>[];
  for (final id in sources.keys) {
    final book = byId[id];
    if (book == null) {
      diagnostics.add(
        LorebookDiagnostic(lorebookId: id, reason: '世界书已删除或不存在，已跳过'),
      );
    } else {
      books.add(book);
    }
  }
  final entries = await evaluate(
    books: List.unmodifiable(books),
    context: LorebookEvaluationContext(
      conversationId: conversation.id,
      replyCharacterId: selected.target.id,
      history: selected.history,
    ),
  );
  final result = buildChatContextResult(
    conversation: conversation,
    group: group,
    characters: characterSnapshot,
    userCharacter: userCharacter,
    replyCharacterId: selected.target.id,
    regenerateMessageId: regenerateMessageId,
    preset: preset,
    now: requestTime,
    imageForId: imageForId,
    labelSenders: labelSenders,
    lorebookEntries: entries,
  );
  return ChatContextResult(
    messages: result.messages,
    diagnostics: [...diagnostics, ...result.diagnostics],
    lorebookSources: sources,
    lorebookEntries: entries,
  );
}
