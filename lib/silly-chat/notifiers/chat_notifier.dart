import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../api/api.dart' as api;
import '../models/conversation.dart';
import '../models/message.dart';
import '../models/message_history_graph.dart';
import '../models/attachment.dart';
import '../repositories/attachment_repository.dart';
import 'chat_images.dart';
import '../repositories/character_repository.dart';
import '../repositories/conversation_repository.dart';
import 'conversation_notifier.dart';
import 'character_notifier.dart';
import 'chat_connection.dart';
import 'chat_context.dart';
import 'chat_reply_state.dart';
import 'preset_notifier.dart';
import 'lorebook_notifier.dart';
import 'lorebook_context.dart';
import 'settings_notifier.dart';

final chatProvider = AsyncNotifierProvider.autoDispose
    .family<ChatNotifier, Conversation?, String>(
      ChatNotifier.new,
      retry: (_, __) => null,
    );

/// 全树的扁平导航数据由模型派生，界面只负责展示行和请求移动指针。
final chatHistoryGraphProvider = Provider.autoDispose
    .family<MessageHistoryGraph?, String>((ref, id) {
      final history = ref.watch(chatProvider(id)).asData?.value?.history;
      return history == null ? null : MessageHistoryGraph(history);
    });

/// 只构建打开检视页时的会话快照，不发起生成或修改聊天记录。
final chatContextInspectionProvider = FutureProvider.autoDispose
    .family<ChatContextResult, DirectConversation>((ref, conversation) async {
      final result = await _buildReplyContext(ref, conversation);
      final messages = await ref
          .read(chatImagesProvider)
          .hydrate(result.messages);
      return ChatContextResult(
        messages: messages,
        diagnostics: result.diagnostics,
        lorebookSources: result.lorebookSources,
        lorebookEntries: result.lorebookEntries,
      );
    }, retry: (_, __) => null);

/// 实际发送与检视共用预设解析、变量替换和世界书筛选/注入流程。
Future<ChatContextResult> _buildReplyContext(
  Ref ref,
  DirectConversation conversation, {
  String? regenerateMessageId,
}) async {
  final characters = await ref.read(characterRepositoryProvider.future);
  final character = await characters.get(conversation.characterId);
  if (character == null)
    throw StateError('回复角色不存在: ${conversation.characterId}');
  final requestTime = DateTime.now();
  final preset = await ref
      .read(presetsProvider.notifier)
      .resolve(character.kind);
  final settings = await ref.read(settingsProvider.future);
  final lorebooks = await ref.read(lorebooksProvider.future);
  return buildLorebookChatContext(
    conversation: conversation,
    characters: {character.id: character},
    regenerateMessageId: regenerateMessageId,
    preset: preset,
    now: requestTime,
    imageForId: ChatImages.reference,
    globalLorebookIds: settings.globalLorebookIds,
    lorebooks: lorebooks,
    evaluate: ref.read(lorebookEvaluatorProvider),
  );
}

/// 每个 ID 唯一的完整会话状态。普通修改落盘后发布；生成增量先更新内存，
/// 每两秒保存一次检查点并在终态落盘，失败明确报告。
/// 无页面订阅且无待完成操作时释放；生成期间保活，页面切换不会取消请求。
class ChatNotifier extends AsyncNotifier<Conversation?> {
  ChatNotifier(this.id);
  final String id;
  Future<void> _pending = Future<void>.value();
  late Future<ConversationRepository> _repository;
  bool _replyBusy = false;
  bool _cancelReply = false;
  api.ChatHandle? _handle;

  @override
  Future<Conversation?> build() {
    _repository = ref.watch(conversationRepositoryProvider.future);
    ref.onDispose(() => _handle?.cancel());
    return _repository.then((repository) => repository.get(id));
  }

  Future<T> _serial<T>(Future<T> Function(ConversationRepository) action) {
    if (_replyBusy) return Future.error(StateError('请先停止当前回复，再修改会话'));
    // 在排队前保活，调用方无需依赖页面继续存在来完成保存。
    final link = ref.keepAlive();
    final result = _pending.then((_) async => action(await _repository));
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result.whenComplete(link.close);
  }

  Future<Conversation> _current() async =>
      await future ?? (throw StateError('会话不存在: $id'));

  Future<void> _publish(
    ConversationRepository repository,
    Conversation next,
  ) async {
    try {
      await repository.save(next);
    } on ConversationIndexException {
      // 正文已经提交。通过摘要状态展示可重试警告，不让调用方重复发送或编辑。
    }
    state = AsyncData(next);
    await ref.read(conversationsProvider.notifier).refresh();
  }

  Future<void> _checkCharacters(Iterable<String> ids) async {
    final repository = await ref.read(characterRepositoryProvider.future);
    for (final characterId in ids) {
      if (await repository.get(characterId) == null) {
        throw StateError('角色不存在: $characterId');
      }
    }
  }

  Future<void> create(Conversation conversation) => _serial((repository) async {
    if (await future != null) throw StateError('会话已存在: $id');
    if (conversation.id != id) throw ArgumentError('会话 ID 与状态 ID 不一致');
    if (conversation.name.trim().isEmpty) throw ArgumentError('会话名称不能为空');
    await _checkCharacters(conversation.characterIds);
    for (final bookId in conversation.lorebookIds) {
      await _checkLorebookActivation(bookId);
    }
    await _publish(repository, conversation);
  });

  Future<void> rename(String name) => _serial((repository) async {
    if (name.trim().isEmpty) throw ArgumentError('会话名称不能为空');
    final current = await _current();
    await _publish(
      repository,
      current.copyWith(name: name, updatedAt: DateTime.now()),
    );
  });

  Future<void> setMembers(Iterable<String> characterIds) {
    final members = List<String>.of(characterIds);
    return _serial((repository) async {
      final current = await _current();
      if (current is! GroupConversation) throw StateError('只有群聊可以修改成员');
      final next = current.copyWith(
        memberCharacterIds: members,
        updatedAt: DateTime.now(),
      );
      await _checkCharacters(members);
      // 移除成员不删除其历史发言。
      await _publish(repository, next);
    });
  }

  Future<void> setLorebookIds(Iterable<String> ids) {
    final snapshot = List<String>.of(ids);
    return _serial((repository) async {
      final current = await _current();
      await _publish(
        repository,
        current.copyWith(lorebookIds: snapshot, updatedAt: DateTime.now()),
      );
    });
  }

  Future<void> deactivateLorebook(String bookId) => _serial((repository) async {
    final current = await _current();
    if (current is! DirectConversation) throw StateError('群聊界面尚未开放');
    final settings = await ref.read(settingsProvider.future);
    final characters = await ref.read(characterRepositoryProvider.future);
    final character = await characters.get(current.characterId);
    if (character == null) throw StateError('角色暂不可用，无法修改激活来源');
    if (settings.globalLorebookIds.contains(bookId) ||
        character.lorebookIds.contains(bookId)) {
      throw StateError('全局或角色激活的世界书无法在聊天中停用');
    }
    await _publish(
      repository,
      current.copyWith(
        lorebookIds: current.lorebookIds.where((id) => id != bookId),
        updatedAt: DateTime.now(),
      ),
    );
  });

  Future<void> _checkLorebookActivation(String bookId) async {
    final books = await ref.read(lorebooksProvider.future);
    if (!books.items.any((book) => book.id == bookId)) {
      throw const FormatException('世界书已删除或无法读取');
    }
    await ref.read(charactersProvider.future);
    if (ref.read(characterBoundLorebookIdsProvider).contains(bookId)) {
      throw const FormatException('绑定角色或助手的世界书不能手动激活');
    }
  }

  Future<void> activateLorebook(String bookId) => _serial((repository) async {
    final current = await _current();
    await _checkLorebookActivation(bookId);
    if (current.lorebookIds.contains(bookId)) return;
    await _publish(
      repository,
      current.copyWith(
        lorebookIds: [...current.lorebookIds, bookId],
        updatedAt: DateTime.now(),
      ),
    );
  });

  /// 仅保存用户消息；普通聊天返回自动回复目标，群聊目标为 null。
  Future<({Message message, String? replyCharacterId})> send(
    String content, {
    List<String> attachmentIds = const [],
  }) => _serial((repository) async {
    final current = await _current();
    final message = await _add(
      repository,
      current,
      const UserSender(),
      content,
      attachmentIds: attachmentIds,
    );
    return (
      message: message,
      replyCharacterId: switch (current) {
        DirectConversation(:final characterId) => characterId,
        GroupConversation() => null,
      },
    );
  });

  /// 用户消息成功落盘即返回；后台生成失败由 chatReplyProvider 单独报告，
  /// 不让界面误以为用户消息发送失败而重复发送。
  Future<void> sendAndReply(
    String content, {
    List<ImageDraft> images = const [],
    String? approvedImageModelKey,
  }) => _changeAndReply((repository) async {
    final current = await _current();
    await _saveImages(
      images,
      withImageDraftMessage(
        current,
        content,
        images.map((d) => d.attachment.id).toList(),
      ),
      approvedImageModelKey,
    );
    await _add(
      repository,
      current,
      const UserSender(),
      content,
      attachmentIds: images.map((d) => d.attachment.id).toList(),
    );
  }, approvedImageModelKey: approvedImageModelKey);

  Future<void> _saveImages(
    List<ImageDraft> images,
    Conversation preview,
    String? approvedImageModelKey,
  ) async {
    if (images.length > AttachmentRepository.maxImagesPerMessage ||
        images.any((d) => d.attachment.purpose != AttachmentPurpose.messages)) {
      throw const FormatException('只能发送最多 8 张聊天分类的图片附件');
    }
    await ref
        .read(chatImagesProvider)
        .check(
          preview,
          approvedModelKey: approvedImageModelKey,
          drafts: images,
        );
    if (images.isEmpty) return;
    final attachments = await ref.read(attachmentRepositoryProvider.future);
    for (final image in images) {
      await attachments.save(image);
    }
  }

  /// 保存与随后的生成占用同一个队列项。调用方在消息落盘后返回，
  /// 生成在后台继续；中间不会插入回溯、发送或另一轮生成。
  Future<T> _changeAndReply<T>(
    Future<T> Function(ConversationRepository) change, {
    String? approvedImageModelKey,
  }) {
    if (_replyBusy) return Future.error(StateError('请先停止当前回复，再修改会话'));
    final committed = Completer<void>();
    late T result;
    unawaited(
      _runReply(
        prepare: (repository) async {
          result = await change(repository);
        },
        committed: committed,
        approvedImageModelKey: approvedImageModelKey,
      ),
    );
    return committed.future.then((_) => result);
  }

  void stopReply() {
    _cancelReply = true;
    _handle?.cancel();
  }

  /// UI → 业务上下文 → API → 消息树/文件的桥接。整个生成占用此会话的修改队列，
  /// 同一会话不能并发生成或编辑；不同会话互不阻塞。
  Future<void> generateReply({
    String? regenerateMessageId,
    String? approvedImageModelKey,
  }) {
    return _runReply(
      regenerateMessageId: regenerateMessageId,
      approvedImageModelKey: approvedImageModelKey,
    );
  }

  Future<void> _runReply({
    String? regenerateMessageId,
    String? approvedImageModelKey,
    Future<void> Function(ConversationRepository)? prepare,
    Completer<void>? committed,
  }) {
    if (_replyBusy) return Future.value();
    // 订阅使请求状态与本会话一起保活，而不是把所有历史会话常驻内存。
    final generationLink = ref.keepAlive();
    final status = ref.read(chatReplyProvider(id).notifier);
    final subscription = ref.listen(chatReplyProvider(id), (_, __) {});
    final previousStatus = ref.read(chatReplyProvider(id));
    status.update(
      ChatReplyState(running: true, retryMessageId: regenerateMessageId),
    );
    _cancelReply = false;
    var retryId = regenerateMessageId;
    var prepared = prepare == null;
    var finalStatus = previousStatus;
    Object? prepareError;
    StackTrace? prepareStack;
    final operation = _serial((repository) async {
      await prepare?.call(repository);
      prepared = true;
      committed?.complete();
      final original = await _current();
      if (original is! DirectConversation) {
        if (prepare != null) return;
        throw StateError('群聊生成尚未接入');
      }
      if (regenerateMessageId != null &&
          (original.messages.isEmpty ||
              original.messages.last.id != regenerateMessageId ||
              original.messages.last.sender is! CharacterSender)) {
        throw StateError('只能重新生成当前路径的最新一条角色或助手消息');
      }
      final context = await _buildReplyContext(
        ref,
        original,
        regenerateMessageId: regenerateMessageId,
      );
      final messages = context.messages;
      if (messages.isEmpty) throw StateError('预设未生成任何消息，请检查条目开关与内容');
      final resolved = await resolveChatModel(ref);
      final client = resolved.client;
      ChatImages.checkCapability(
        messages,
        client,
        resolved.model,
        approvedImageModelKey,
      );
      final hydrated = await ref.read(chatImagesProvider).hydrate(messages);
      final request = api.ChatRequest(
        model: resolved.model.id,
        modelOverride: resolved.model,
        messages: hydrated,
      );
      if (_cancelReply)
        throw const api.ApiException(api.ApiErrorType.cancelled, '回复已停止。');
      final messageId = const Uuid().v4();
      final now = DateTime.now().toUtc();
      final base =
          regenerateMessageId == null
              ? original.history
              : original.history.moveTo(original.messages.last.parentId);
      MessageContextUsage? contextUsage;
      void recordUsage(api.TokenUsage? usage) {
        final inputTokens = usage?.inputTokens;
        if (inputTokens != null) {
          contextUsage = MessageContextUsage(
            inputTokens: inputTokens,
            contextWindow: resolved.model.contextWindow,
          );
        }
      }

      Conversation withText(String text, MessageState messageState) {
        final message = Message(
          id: messageId,
          parentId: base.cursorNodeId,
          sender: CharacterSender(original.characterId),
          content: text,
          createdAt: now,
          state: messageState,
          contextUsage: contextUsage,
        );
        return original.copyWith(
          history: base.append(message),
          updatedAt: DateTime.now(),
        );
      }

      var text = '';
      final checkpoint = Stopwatch()..start();
      _handle = client.generate(request);
      // 立即订阅，避免广播流丢失首个增量。等待终态后才释放订阅和保活。
      await for (final event in _handle!.events) {
        if (event is api.UsageReceived) {
          recordUsage(event.usage);
          if (ref.mounted && contextUsage != null) {
            state = AsyncData(withText(text, MessageState.incomplete));
          }
        }
        if (event is api.TextDelta || event is api.RefusalDelta) {
          text +=
              event is api.TextDelta
                  ? event.text
                  : (event as api.RefusalDelta).text;
          if (!ref.mounted) continue;
          retryId = messageId;
          state = AsyncData(withText(text, MessageState.incomplete));
          if (checkpoint.elapsed >= const Duration(seconds: 2)) {
            try {
              await _publish(
                repository,
                withText(text, MessageState.incomplete),
              );
              checkpoint.reset();
            } catch (_) {
              _handle!.cancel();
              // 先退出事件循环，再等待 API 清理；保留已收到的内存草稿。
              rethrow;
            }
          }
        }
        if (event is api.ChatFinished) break;
      }
      final result = await _handle!.result;
      if (!ref.mounted) return;
      recordUsage(result.usage);
      text =
          result.message.parts
              .map(
                (part) => switch (part) {
                  api.TextPart(:final text) ||
                  api.RefusalPart(:final text) => text,
                  _ => '',
                },
              )
              .join();
      final complete =
          result.state == api.RequestState.completed &&
          text.trim().isNotEmpty &&
          result.finishReason != api.FinishReason.length &&
          result.finishReason != api.FinishReason.toolCalls;
      if (text.isNotEmpty || contextUsage != null) {
        retryId = messageId;
        state = AsyncData(withText(text, MessageState.incomplete));
        await _publish(
          repository,
          withText(
            text,
            complete ? MessageState.complete : MessageState.incomplete,
          ),
        );
      }
      if (!complete) {
        throw result.error ??
            const api.ApiException(
              api.ApiErrorType.protocol,
              '回复未完整结束或未收到可用正文，请重试。',
            );
      }
    });
    // _serial 已入队；从这一刻拒绝外部修改，直到终态保存完成。
    _replyBusy = true;
    return operation
        .then<void>(
          (_) {
            finalStatus = const ChatReplyState();
          },
          onError: (Object error, StackTrace stack) {
            _handle?.cancel();
            if (!prepared) {
              prepareError = error;
              prepareStack = stack;
              return;
            }
            finalStatus = ChatReplyState(
              error: switch (error) {
                api.ApiException(:final message) => message,
                UnknownImageCapability(:final message) => message,
                StateError(:final message) => message,
                FormatException(:final message) => '数据无法读取：$message',
                _ => '回复或保存失败，已收到的内容会保留，请重试。',
              },
              retryMessageId: retryId,
            );
          },
        )
        .whenComplete(() async {
          await _handle?.result;
          _handle = null;
          _replyBusy = false;
          if (ref.mounted) status.update(finalStatus);
          if (prepareError != null)
            committed!.completeError(prepareError!, prepareStack!);
          subscription.close();
          generationLink.close();
        });
  }

  /// 手动提交一条完整角色消息；自动生成通过 generateReply 写入。
  Future<Message> addCharacterMessage(String characterId, String content) =>
      _serial((repository) async {
        final current = await _current();
        if (!current.characterIds.contains(characterId))
          throw StateError('发送者不是会话成员');
        await _checkCharacters([characterId]);
        return _add(repository, current, CharacterSender(characterId), content);
      });

  Future<Message> _add(
    ConversationRepository repository,
    Conversation current,
    MessageSender sender,
    String content, {
    List<String> attachmentIds = const [],
  }) async {
    if (content.trim().isEmpty && attachmentIds.isEmpty)
      throw ArgumentError('消息内容不能为空');
    await _validateAttachments(attachmentIds);
    final now = DateTime.now().toUtc();
    final message = Message(
      id: const Uuid().v4(),
      parentId: current.history.cursorNodeId,
      sender: sender,
      content: content,
      createdAt: now,
      attachmentIds: attachmentIds,
    );
    await _publish(
      repository,
      current.copyWith(
        history: current.history.append(message),
        updatedAt: now,
      ),
    );
    return message;
  }

  /// 只替换当前路径的最后一条用户消息。旧输入和原回复留在树中，
  /// 新输入落盘后自动回复；API 失败不使调用方重复提交编辑。
  Future<Message> editMessage(
    String messageId,
    String content, {
    List<String>? attachmentIds,
    List<ImageDraft> images = const [],
    String? approvedImageModelKey,
  }) => _changeAndReply((repository) async {
    final current = await _current();
    final index = current.messages.lastIndexWhere(
      (m) => m.sender is UserSender,
    );
    if (index < 0 || current.messages[index].id != messageId) {
      throw StateError('只能编辑当前路径的最新一条用户消息，请先回溯');
    }
    final original = current.messages[index];
    final ids = attachmentIds ?? original.attachmentIds;
    if (content.trim().isEmpty && ids.isEmpty) throw ArgumentError('消息内容不能为空');
    final base = current.copyWith(
      history: current.history.moveTo(original.parentId),
    );
    await _saveImages(
      images,
      withImageDraftMessage(base, content, ids),
      approvedImageModelKey,
    );
    return _add(repository, base, original.sender, content, attachmentIds: ids);
  }, approvedImageModelKey: approvedImageModelKey);

  /// 只移动指针，不修改节点。保存失败时仍停留在原路径。
  Future<void> moveTo(String? nodeId) => _serial((repository) async {
    final current = await _current();
    if (nodeId == current.history.cursorNodeId) return;
    await _publish(
      repository,
      current.copyWith(
        history: current.history.moveTo(nodeId),
        updatedAt: DateTime.now(),
      ),
    );
    ref.read(chatReplyProvider(id).notifier).update(const ChatReplyState());
  });

  Future<void> _validateAttachments(List<String> ids) async {
    if (ids.length > AttachmentRepository.maxImagesPerMessage) {
      throw const FormatException('每条消息最多选择 8 张图片');
    }
    if (ids.isEmpty) return;
    final attachments = await ref.read(attachmentRepositoryProvider.future);
    for (final id in ids) {
      await attachments.file(AttachmentPurpose.messages, id);
    }
  }

  Future<void> delete() => _serial((repository) async {
    // 等待首次加载，避免旧快照在删除后重新发布；损坏文件仍允许明确删除。
    try {
      await future;
    } catch (_) {}
    try {
      await repository.delete(id);
    } on ConversationIndexException {
      // 删除已提交，索引失败单独报告。
    }
    await ref.read(conversationsProvider.notifier).refresh();
    state = const AsyncData(null);
  });

  Future<void> reload() => _serial((repository) async {
    try {
      await future;
    } catch (_) {}
    try {
      state = AsyncData(await repository.get(id));
    } catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
      rethrow;
    } finally {
      await ref.read(conversationsProvider.notifier).reload();
    }
  });
}
