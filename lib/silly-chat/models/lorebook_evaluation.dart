import 'lorebook.dart';
import 'message.dart';

enum LorebookActivationSource { global, character, conversation }

/// 尚未注入世界书的有效历史；筛选器不能修改会话或原始列表。
class LorebookEvaluationContext {
  LorebookEvaluationContext({
    required this.conversationId,
    required this.replyCharacterId,
    required Iterable<Message> history,
  }) : history = List.unmodifiable(history);

  final String conversationId;
  final String replyCharacterId;
  final List<Message> history;
}

class ResolvedLorebookEntry {
  const ResolvedLorebookEntry({
    required this.lorebookId,
    required this.entry,
    required this.reason,
  });
  final String lorebookId;
  final LorebookEntry entry;
  final String reason;
}

class LorebookDiagnostic {
  const LorebookDiagnostic({
    required this.lorebookId,
    this.entryId,
    required this.reason,
  });
  final String lorebookId;
  final String? entryId;
  final String reason;
}

typedef LorebookEvaluator =
    Future<List<ResolvedLorebookEntry>> Function({
      required List<Lorebook> books,
      required LorebookEvaluationContext context,
    });
