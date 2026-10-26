import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/character.dart';
import '../models/conversation.dart';
import 'chat_notifier.dart';

final sideChatsProvider =
    NotifierProvider<SideChatNotifier, Map<String, String>>(
      SideChatNotifier.new,
    );

/// 只维护绑定及订阅，会话正文仍由对应的 ChatNotifier 唯一持有。
class SideChatNotifier extends Notifier<Map<String, String>> {
  final _subscriptions =
      <String, ProviderSubscription<AsyncValue<Conversation?>>>{};
  final _opening = <String, Future<String>>{};
  final _closing = <String, Future<void>>{};

  @override
  Map<String, String> build() {
    ref.onDispose(() {
      for (final subscription in _subscriptions.values) {
        subscription.close();
      }
      _subscriptions.clear();
    });
    return const {};
  }

  Future<String> open(String sourceId, {String? assistantId}) {
    if (isSideChatId(sourceId)) {
      return Future.error(StateError('不能从侧边聊天创建侧边聊天'));
    }
    final closing = _closing[sourceId];
    if (closing != null) {
      return closing.then((_) => open(sourceId, assistantId: assistantId));
    }
    return _opening[sourceId] ??= _open(sourceId, assistantId).whenComplete(() {
      _opening.remove(sourceId);
    });
  }

  Future<String> _open(String sourceId, String? assistantId) async {
    final existing = state[sourceId];
    if (existing != null) return existing;
    final id = 'side_${const Uuid().v4()}';
    // 先注册用途，再创建正文 provider；临时会话从不读取会话文件。
    state = Map.unmodifiable({...state, sourceId: id});
    _subscriptions[id] = ref.listen(chatProvider(id), (_, __) {});
    try {
      await ref
          .read(chatProvider(id).notifier)
          .createSideChat(
            sourceId,
            assistantId: assistantId ?? builtInAssistant.id,
          );
      return id;
    } catch (_) {
      await ref.read(chatProvider(id).notifier).closeSideChat();
      _subscriptions.remove(id)?.close();
      state = Map.unmodifiable({...state}..remove(sourceId));
      rethrow;
    }
  }

  Future<void> close(String sourceId) =>
      _closing[sourceId] ??= _close(sourceId).whenComplete(() {
        _closing.remove(sourceId);
      });

  Future<void> _close(String sourceId) async {
    await _opening[sourceId];
    final id = state[sourceId];
    if (id == null) return;
    await ref.read(chatProvider(id).notifier).closeSideChat();
    _subscriptions.remove(id)?.close();
    if (ref.mounted) state = Map.unmodifiable({...state}..remove(sourceId));
  }
}
