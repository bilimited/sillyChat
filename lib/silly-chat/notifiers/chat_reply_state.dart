import 'package:flutter_riverpod/flutter_riverpod.dart';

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

  void update(ChatReplyState value) => state = value;
}
