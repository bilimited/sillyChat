import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'data_transfer_notifier.dart';

final activeRepliesProvider =
    NotifierProvider<ActiveRepliesNotifier, Set<String>>(
      ActiveRepliesNotifier.new,
    );

class ActiveRepliesNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => {};
  void update(String id, bool running) =>
      state = running ? {...state, id} : ({...state}..remove(id));
}

/// 临时请求状态与持久化消息分开；唯一写入者是对应的 ChatNotifier。
class ChatReplyState {
  const ChatReplyState({this.running = false, this.error, this.retryMessageId});
  final bool running;
  final String? error;
  final String? retryMessageId;
}

final chatReplyProvider = NotifierProvider.autoDispose
    .family<ChatReplyNotifier, ChatReplyState, String>(ChatReplyNotifier.new);

class ChatReplyNotifier extends Notifier<ChatReplyState> {
  ChatReplyNotifier(this.id);
  final String id;

  @override
  ChatReplyState build() => const ChatReplyState();

  void update(ChatReplyState value) {
    if (value.running && !state.running && ref.read(dataTransferProvider)) {
      throw StateError('正在导入/导出数据，请稍后再生成');
    }
    ref.read(activeRepliesProvider.notifier).update(id, value.running);
    state = value;
  }
}
