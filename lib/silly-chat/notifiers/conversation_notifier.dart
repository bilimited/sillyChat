import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/conversation.dart';
import '../models/character.dart';
import '../models/app_settings.dart';
import '../repositories/conversation_repository.dart';
import 'chat_notifier.dart';
import 'character_notifier.dart';

/// 按群聊 ID 派生会话列表，不持久化反向索引或加载完整历史。
final groupConversationsProvider = Provider.autoDispose
    .family<AsyncValue<ConversationCatalog>, String>((ref, groupId) {
      return ref
          .watch(visibleConversationsProvider)
          .whenData(
            (catalog) => ConversationCatalog(
              catalog.items.where(
                (item) =>
                    item.mode == ConversationMode.group &&
                    item.groupId == groupId,
              ),
              catalog.issues,
              catalog.indexError,
            ),
          );
    });

final conversationsProvider =
    AsyncNotifierProvider<ConversationNotifier, ConversationCatalog>(
      ConversationNotifier.new,
      retry: (_, __) => null,
    );

/// 全量摘要只有一个修改入口，当前身份的列表由此派生。
final visibleConversationsProvider = Provider<AsyncValue<ConversationCatalog>>((
  ref,
) {
  final user = ref.watch(activeUserCharacterProvider);
  final catalog = ref.watch(conversationsProvider);
  if (user.hasError) return AsyncError(user.error!, user.stackTrace!);
  if (!user.hasValue) return const AsyncLoading();
  return catalog.whenData(
    (value) => ConversationCatalog(
      value.items.where((c) => c.userCharacterId == user.requireValue.id),
      value.issues,
      value.indexError,
    ),
  );
});

/// 列表只缓存派生摘要；创建/删除也委托给对应会话的唯一修改入口。
class ConversationNotifier extends AsyncNotifier<ConversationCatalog> {
  Future<void> _pending = Future.value();

  @override
  Future<ConversationCatalog> build() async =>
      (await ref.watch(conversationRepositoryProvider.future)).listSummaries();

  Future<DirectConversation> createDirect(
    String name, {
    String? characterId,
    String? userCharacterId,
    Iterable<String> lorebookIds = const [],
    ModelSelection? modelSelection,
  }) async {
    await ref.read(charactersProvider.future);
    final userId =
        userCharacterId ??
        ref.read(activeUserCharacterProvider).requireValue.id;
    final now = DateTime.now().toUtc();
    final conversation = DirectConversation(
      id: const Uuid().v4(),
      name: name,
      userCharacterId: userId,
      characterId: characterId ?? builtInAssistant.id,
      lorebookIds: lorebookIds,
      createdAt: now,
      updatedAt: now,
      modelSelection: modelSelection,
    );
    await ref.read(chatProvider(conversation.id).notifier).create(conversation);
    return conversation;
  }

  Future<GroupConversation> createGroup(
    String name, {
    required String groupId,
    String? userCharacterId,
    Iterable<String> lorebookIds = const [],
    ModelSelection? modelSelection,
  }) async {
    await ref.read(charactersProvider.future);
    final userId =
        userCharacterId ??
        ref.read(activeUserCharacterProvider).requireValue.id;
    final now = DateTime.now().toUtc();
    final conversation = GroupConversation(
      id: const Uuid().v4(),
      name: name,
      userCharacterId: userId,
      groupId: groupId,
      lorebookIds: lorebookIds,
      createdAt: now,
      updatedAt: now,
      modelSelection: modelSelection,
    );
    await ref.read(chatProvider(conversation.id).notifier).create(conversation);
    return conversation;
  }

  Future<void> delete(String id) =>
      ref.read(chatProvider(id).notifier).delete();

  /// 保存后发布 Repository 已更新的摘要快照，不失效或重新扫描完整历史。
  Future<void> refresh({bool rebuild = false}) {
    final result = _pending.then((_) async {
      try {
        await future;
      } catch (_) {
        // 初次读取失败后仍允许显式修复。
      }
      final repository = await ref.read(conversationRepositoryProvider.future);
      final catalog = await repository.listSummaries(rebuild: rebuild);
      if (ref.mounted) state = AsyncData(catalog);
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> reload() => refresh(rebuild: true);
}
