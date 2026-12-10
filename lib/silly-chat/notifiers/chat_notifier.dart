import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../api/api.dart' as api;
import '../models/app_settings.dart';
import '../models/conversation.dart';
import '../models/character.dart';
import '../models/preset.dart';
import '../models/message.dart';
import '../models/message_history_graph.dart';
import '../models/attachment.dart';
import '../repositories/attachment_repository.dart';
import '../tools/chat_tools.dart';
import '../tools/comfy_tools.dart';
import '../tools/tool_context.dart';
import '../tools/workspace_tool_definitions.dart';
import 'chat_images.dart';
import 'chat_reference.dart';
import '../repositories/chat_group_repository.dart';
import '../repositories/character_repository.dart';
import '../repositories/conversation_repository.dart';
import '../repositories/provider_repository.dart';
import 'conversation_notifier.dart';
import 'character_notifier.dart';
import 'provider_notifier.dart';
import 'chat_connection.dart';
import 'chat_context.dart';
import 'chat_reply_state.dart';
import 'side_chat_notifier.dart';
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
final chatContextInspectionProvider = FutureProvider.autoDispose.family<
  ChatContextResult,
  Conversation
>((ref, conversation) async {
  final result = await _buildReplyContext(ref, conversation);
  final messages = await ref.read(chatImagesProvider).hydrate(result.messages);
  // 检视无需密钥或建立连接；未选模型时仍可检视原始结构化上下文。
  final settings = await ref.read(settingsProvider.future);
  final selection = conversation.modelSelection?.model ?? settings.defaultModel;
  final profile =
      selection == null
          ? null
          : await (await ref.read(
            providerRepositoryProvider.future,
          )).get(selection.providerId);
  return ChatContextResult(
    messages:
        profile == null
            ? messages
            : prepareProtocolReplay(messages, profile.adapterType),
    diagnostics: result.diagnostics,
    lorebookSources: result.lorebookSources,
    lorebookEntries: result.lorebookEntries,
  );
}, retry: (_, __) => null);

/// 实际发送与检视共用预设解析、变量替换和世界书筛选/注入流程。
Future<ChatContextResult> _buildReplyContext(
  Ref ref,
  Conversation conversation, {
  String? replyCharacterId,
  String? regenerateMessageId,
  RoleplayCharacter? userCharacter,
  bool labelSenders = false,
}) async {
  final collection = await ref.read(charactersProvider.future);
  userCharacter ??= await ref
      .read(charactersProvider.notifier)
      .requireUser(conversation.userCharacterId);
  if (userCharacter.id != conversation.userCharacterId) {
    throw StateError('上下文用户身份与会话不一致');
  }
  final characters = {for (final c in collection.items) c.id: c};
  characters[userCharacter.id] = userCharacter;
  final group =
      conversation is GroupConversation
          ? await (await ref.read(
            chatGroupRepositoryProvider.future,
          )).get(conversation.groupId)
          : null;
  var character =
      selectChatHistory(
        conversation: conversation,
        group: group,
        characters: characters,
        replyCharacterId: replyCharacterId,
        regenerateMessageId: regenerateMessageId,
      ).target;
  final stored = await (await ref.read(
    characterRepositoryProvider.future,
  )).get(character.id);
  if (stored == null) throw StateError('回复角色不存在: ${character.id}');
  character = stored;
  characters[character.id] = character;
  final requestTime = DateTime.now();
  final preset = await ref
      .read(presetsProvider.notifier)
      .resolve(
        conversation is GroupConversation
            ? PresetKind.group
            : PresetKind.forCharacter(character.kind),
      );
  final settings = await ref.read(settingsProvider.future);
  final lorebooks = await ref.read(lorebooksProvider.future);
  return buildLorebookChatContext(
    conversation: conversation,
    group: group,
    replyCharacterId: character.id,
    characters: characters,
    userCharacter: userCharacter,
    regenerateMessageId: regenerateMessageId,
    preset: preset,
    now: requestTime,
    imageForId: ChatImages.reference,
    globalLorebookIds: settings.globalLorebookIds,
    lorebooks: lorebooks,
    evaluate: ref.read(lorebookEvaluatorProvider),
    labelSenders: labelSenders,
  );
}

List<MessagePart> _responseParts(api.ChatMessage response) {
  final calls = response.parts.whereType<api.ToolCallPart>().toList();
  if (calls.isNotEmpty) {
    return [
      MessageToolRoundPart(
        response: response,
        executions: [for (final call in calls) ToolExecution(callId: call.id)],
      ),
    ];
  }
  return [
    for (final part in response.parts)
      switch (part) {
        api.TextPart(:final text) ||
        api.RefusalPart(:final text) => MessageTextPart(text),
        api.ReasoningPart() => MessageReasoningPart(part),
        _ => throw const FormatException('不支持的生成内容块'),
      },
  ];
}

/// 协议回传数据只传回所属适配器；切换模型不修改已保存的原始记录。
List<api.ChatMessage> prepareProtocolReplay(
  List<api.ChatMessage> messages,
  api.ApiAdapterType adapter,
) => [
  for (final message in messages)
    api.ChatMessage(
      role: message.role,
      parts: [
        for (final part in message.parts)
          if (part is api.ToolCallPart)
            api.ToolCallPart(
              id: part.id,
              name: WorkspaceToolDefinitions.nameForId(part.name),
              arguments: part.arguments,
              isComplete: part.isComplete,
            )
          else if (part is! api.ReasoningPart ||
              (adapter != api.ApiAdapterType.openaiChatCompletions &&
                  part.replay?.provider == adapter))
            part,
        if (message.parts.every((p) => p is api.ReasoningPart) &&
            (adapter == api.ApiAdapterType.openaiChatCompletions ||
                message.parts.whereType<api.ReasoningPart>().every(
                  (p) => p.replay?.provider != adapter,
                )))
          const api.TextPart(''),
      ],
    ),
];

/// 每个 ID 唯一的完整会话状态。普通修改落盘后发布；生成增量先更新内存，
/// 每两秒保存一次检查点并在终态落盘，失败明确报告。
/// 无页面订阅且无待完成操作时释放；生成期间保活，页面切换不会取消请求。
class ChatNotifier extends AsyncNotifier<Conversation?> {
  ChatNotifier(this.id);
  final String id;
  Future<void> _pending = Future<void>.value();
  late Future<ConversationRepository> _repository;
  bool _temporary = false;
  bool _closing = false;
  Future<void>? _replyTask;
  bool _replyBusy = false;
  bool _cancelReply = false;
  api.ChatHandle? _handle;

  @override
  Future<Conversation?> build() {
    _temporary = isSideChatId(id);
    final images = ref.read(chatImagesProvider);
    ref.onDispose(() {
      _handle?.cancel();
      if (_temporary) images.releaseTemporary(id, invalidate: false);
    });
    if (_temporary) return Future.value(null);
    _repository = ref.watch(conversationRepositoryProvider.future);
    return _repository.then((repository) => repository.get(id));
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    if (_closing) return Future.error(StateError('侧边聊天已关闭'));
    if (_replyBusy) return Future.error(StateError('请先停止当前回复，再修改会话'));
    // 在排队前保活，调用方无需依赖页面继续存在来完成保存。
    final link = ref.keepAlive();
    final result = _pending.then((_) async {
      if (!_temporary) await _repository;
      return action();
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result.whenComplete(link.close);
  }

  Future<Conversation> _current() async =>
      await future ?? (throw StateError('会话不存在: $id'));

  Future<void> _publish(Conversation next) async {
    if (_closing || !ref.mounted) return;
    if (_temporary) {
      state = AsyncData(next);
      return;
    }
    try {
      await (await _repository).save(next);
    } on ConversationIndexException {
      // 正文已经提交。通过摘要状态展示可重试警告，不让调用方重复发送或编辑。
    }
    state = AsyncData(next);
    await ref.read(conversationsProvider.notifier).refresh();
  }

  Future<void> _checkCharacters(Iterable<String> ids) async {
    final repository = await ref.read(characterRepositoryProvider.future);
    for (final characterId in ids) {
      final character = await repository.get(characterId);
      if (character == null || character.isUser) {
        throw StateError('角色不存在: $characterId');
      }
    }
  }

  Future<void> create(Conversation conversation) {
    final link = ref.keepAlive();
    return ref
        .read(charactersProvider.notifier)
        .createUserConversation(
          conversation.userCharacterId,
          () => _create(conversation),
        )
        .whenComplete(link.close);
  }

  Future<void> _create(Conversation conversation) => _serial(() async {
    if (_temporary) throw StateError('请通过侧边聊天入口创建临时会话');
    if (await future != null) throw StateError('会话已存在: $id');
    if (conversation.id != id) throw ArgumentError('会话 ID 与状态 ID 不一致');
    if (conversation.name.trim().isEmpty) throw ArgumentError('会话名称不能为空');
    await ref
        .read(charactersProvider.notifier)
        .requireUser(conversation.userCharacterId);
    if (conversation is GroupConversation) {
      final group = await (await ref.read(
        chatGroupRepositoryProvider.future,
      )).get(conversation.groupId);
      if (group == null) throw StateError('群聊不存在: ${conversation.groupId}');
    } else {
      await _checkCharacters(conversation.characterIds);
    }
    for (final bookId in conversation.lorebookIds) {
      await _checkLorebookActivation(bookId);
    }
    await _publish(conversation);
  });

  Future<void> createSideChat(String sourceId, {required String assistantId}) =>
      _serial(() async {
        if (!_temporary || sourceId == id || isSideChatId(sourceId)) {
          throw StateError('不能从侧边聊天创建侧边聊天');
        }
        if (await future != null) throw StateError('侧边聊天已存在');
        final assistant = await (await ref.read(
          characterRepositoryProvider.future,
        )).get(assistantId);
        if (assistant is! AssistantCharacter) throw StateError('请选择助手');
        final source = await ref.read(chatProvider(sourceId).future);
        if (source == null) throw StateError('来源会话不存在');
        String? replyCharacterId;
        if (source is GroupConversation && source.targetCharacterId == null) {
          final group = await (await ref.read(
            chatGroupRepositoryProvider.future,
          )).get(source.groupId);
          replyCharacterId = group?.memberCharacterIds.firstOrNull;
        }
        final context = await _buildReplyContext(
          ref,
          source,
          replyCharacterId: replyCharacterId,
          labelSenders: true,
        );
        final parts = await buildChatReference(
          source,
          context.messages,
          ref.read(chatImagesProvider),
          id,
        );
        final now = DateTime.now().toUtc();
        await _publish(
          DirectConversation(
            id: id,
            name: '侧边聊天',
            userCharacterId: source.userCharacterId,
            characterId: assistant.id,
            createdAt: now,
            updatedAt: now,
            messages: [
              Message(
                id: const Uuid().v4(),
                sender: UserSender(source.userCharacterId),
                parts: parts,
                createdAt: now,
                hidden: true,
              ),
            ],
          ),
        );
      });

  /// 隐形参考历史不算已开始聊天；第一条可见消息发送后固定助手身份。
  Future<void> selectSideChatAssistant(String assistantId) => _serial(() async {
    if (!_temporary) throw StateError('不是侧边聊天');
    final current = await _current();
    if (current is! DirectConversation || current.visibleMessages.isNotEmpty) {
      throw StateError('发送消息后不能切换助手');
    }
    final assistant = await (await ref.read(
      characterRepositoryProvider.future,
    )).get(assistantId);
    if (assistant is! AssistantCharacter) throw StateError('请选择助手');
    await _publish(
      current.copyWith(characterId: assistant.id, updatedAt: DateTime.now()),
    );
  });

  /// 显式销毁才取消任务；收起侧栏和切换主聊天都保留临时会话。
  Future<void> closeSideChat() async {
    if (!_temporary) throw StateError('不是侧边聊天');
    _closing = true;
    stopReply();
    await _replyTask;
    await _pending;
    if (ref.mounted) {
      state = const AsyncData(null);
      ref.read(chatImagesProvider).releaseTemporary(id);
    }
  }

  void _requireHistoryChanges() {
    if (_temporary) throw StateError('侧边聊天不支持编辑、分支或重试');
  }

  Future<void> rename(String name) => _serial(() async {
    if (name.trim().isEmpty) throw ArgumentError('会话名称不能为空');
    final current = await _current();
    await _publish(current.copyWith(name: name, updatedAt: DateTime.now()));
  });

  Future<void> setLorebookIds(Iterable<String> ids) {
    final snapshot = List<String>.of(ids);
    return _serial(() async {
      final current = await _current();
      await _publish(
        current.copyWith(lorebookIds: snapshot, updatedAt: DateTime.now()),
      );
    });
  }

  /// 只改变该会话使用的模型，不更新时间，避免把会话顶到列表最前。
  Future<void> setModelSelection(ModelSelection? selection) =>
      _serial(() async {
        final current = await _current();
        await _publish(
          current.copyWith(
            modelSelection: selection,
            clearModelSelection: selection == null,
          ),
        );
      });

  Future<void> deactivateLorebook(String bookId) => _serial(() async {
    final current = await _current();
    final settings = await ref.read(settingsProvider.future);
    final characters = await ref.read(characterRepositoryProvider.future);
    final targetId = current.targetCharacterId;
    final character = targetId == null ? null : await characters.get(targetId);
    if (targetId != null && character == null)
      throw StateError('角色暂不可用，无法修改激活来源');
    if (settings.globalLorebookIds.contains(bookId) ||
        (character?.lorebookIds.contains(bookId) ?? false)) {
      throw StateError('全局或角色激活的世界书无法在聊天中停用');
    }
    await _publish(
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

  Future<void> activateLorebook(String bookId) => _serial(() async {
    final current = await _current();
    await _checkLorebookActivation(bookId);
    if (current.lorebookIds.contains(bookId)) return;
    await _publish(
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
    List<ImageDraft> images = const [],
  }) => _serial(() async {
    final current = await _current();
    await ref.read(charactersProvider.future);
    final user = await ref
        .read(charactersProvider.notifier)
        .requireUser(current.userCharacterId);
    final ids = [...attachmentIds, ...images.map((image) => image.reference)];
    await _saveImages(
      images,
      withImageDraftMessage(current, content, ids),
      null,
    );
    final message = await _add(
      current,
      UserSender(user.id),
      content,
      attachmentIds: ids,
    );
    ref.read(chatReplyProvider(id).notifier).update(const ChatReplyState());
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
  }) => _changeAndReply((user) async {
    final current = await _current();
    await _saveImages(
      images,
      withImageDraftMessage(
        current,
        content,
        images.map((d) => d.reference).toList(),
      ),
      approvedImageModelKey,
    );
    await _add(
      current,
      UserSender(user.id),
      content,
      attachmentIds: images.map((d) => d.reference).toList(),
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
    if (preview is DirectConversation)
      await ref
          .read(chatImagesProvider)
          .check(
            preview,
            approvedModelKey: approvedImageModelKey,
            drafts: images,
          );
    final uploads =
        images.where((image) => image.workspacePath == null).toList();
    if (_temporary) {
      ref.read(chatImagesProvider).retainTemporary(id, uploads);
      return;
    }
    if (uploads.isEmpty) return;
    final attachments = await ref.read(attachmentRepositoryProvider.future);
    for (final image in uploads) {
      await attachments.save(image);
    }
  }

  /// 保存与随后的生成占用同一个队列项。调用方在消息落盘后返回，
  /// 生成在后台继续；中间不会插入回溯、发送或另一轮生成。
  Future<T> _changeAndReply<T>(
    Future<T> Function(RoleplayCharacter) change, {
    String? approvedImageModelKey,
  }) {
    if (_closing) return Future.error(StateError('侧边聊天已关闭'));
    if (_replyBusy) return Future.error(StateError('请先停止当前回复，再修改会话'));
    final committed = Completer<void>();
    late T result;
    unawaited(
      _runReply(
        prepare: (user) async {
          result = await change(user);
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
    String? replyCharacterId,
    String? regenerateMessageId,
    String? approvedImageModelKey,
  }) {
    _requireHistoryChanges();
    return _runReply(
      replyCharacterId: replyCharacterId,
      regenerateMessageId: regenerateMessageId,
      approvedImageModelKey: approvedImageModelKey,
    );
  }

  Future<void> _runReply({
    String? replyCharacterId,
    String? regenerateMessageId,
    String? approvedImageModelKey,
    Future<void> Function(RoleplayCharacter)? prepare,
    Completer<void>? committed,
  }) {
    if (_closing) return Future.error(StateError('侧边聊天已关闭'));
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
    String? usedProviderId;
    final operation = _serial(() async {
      final current = await _current();
      final user = await ref
          .read(charactersProvider.notifier)
          .requireUser(current.userCharacterId);
      await prepare?.call(user);
      prepared = true;
      committed?.complete();
      final original = await _current();
      if (original is! DirectConversation) {
        if (prepare != null) return;
        if (replyCharacterId == null && regenerateMessageId == null) {
          throw StateError('请指定群成员发言');
        }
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
        replyCharacterId: replyCharacterId,
        regenerateMessageId: regenerateMessageId,
        userCharacter: user,
      );
      final targetId = replyCharacterId ?? original.targetCharacterId!;
      final messages = context.messages;
      if (messages.isEmpty) throw StateError('预设未生成任何消息，请检查条目开关与内容');
      final selection = original.modelSelection;
      final resolved = await resolveChatModel(ref, selection: selection);
      // 档位可能因服务商目录变化而失效，此时按默认档位请求。
      final reasoningEffort = effectiveReasoningEffort(
        selection?.reasoningEffort,
        resolved.model,
      );
      final client = resolved.client;
      usedProviderId = client.config.id;
      ChatImages.checkCapability(
        messages,
        client,
        resolved.model,
        approvedImageModelKey,
      );
      final hydrated = await ref.read(chatImagesProvider).hydrate(messages);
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

      final parts = <MessagePart>[];
      Conversation withParts(MessageState messageState) {
        final message = Message(
          id: messageId,
          parentId: base.cursorNodeId,
          sender: CharacterSender(targetId),
          parts: parts,
          createdAt: now,
          state: messageState,
          contextUsage: contextUsage,
        );
        return original.copyWith(
          history: base.append(message),
          updatedAt: DateTime.now(),
        );
      }

      void checkStopped() {
        if (_cancelReply)
          throw const api.ApiException(
            api.ApiErrorType.cancelled,
            '回复已停止。已完成的文件修改会保留。',
          );
      }

      void preview() {
        if (parts.isEmpty && contextUsage == null) return;
        retryId = messageId;
        if (ref.mounted && !_closing)
          state = AsyncData(withParts(MessageState.incomplete));
      }

      Future<void> save([
        MessageState messageState = MessageState.incomplete,
      ]) async {
        preview();
        await _publish(withParts(messageState));
      }

      final tools = ref.read(chatToolsProvider);
      final toolImageReferences = <String>{
        for (final message in original.messages) ...message.attachmentIds,
        for (final message in original.messages)
          for (final round in message.parts.whereType<MessageToolRoundPart>())
            for (var i = 0; i < round.calls.length; i++)
              ...ComfyTools.resultReferences(
                round.calls[i].name,
                round.executions[i],
              ),
      };
      final requestMessages = List<api.ChatMessage>.of(hydrated);
      final seenCalls = {
        for (final message in requestMessages)
          for (final call in message.parts.whereType<api.ToolCallPart>())
            call.id,
      };
      var toolRounds = 0;
      // 联网等外部调用的配额按回复重置，与轮次上限互补。
      final toolBudget = ToolCallBudget();
      try {
        while (true) {
          checkStopped();
          final definitions =
              resolved.model.supportsTools == false
                  ? <api.ToolDefinition>[]
                  : await tools.definitions(
                    targetId,
                    imageReferences: toolImageReferences,
                  );
          checkStopped();
          final request = api.ChatRequest(
            model: resolved.model.id,
            modelOverride: resolved.model,
            reasoningEffort: reasoningEffort,
            messages: prepareProtocolReplay(
              requestMessages,
              client.config.adapterType,
            ),
            tools: definitions,
          );
          final start = parts.length;
          final pendingCalls = <int, api.ToolCallPart>{};
          var text = '';
          var reasoning = '';
          void updateDraft() {
            parts.removeRange(start, parts.length);
            final response = api.ChatMessage(
              role: api.ChatRole.assistant,
              parts: [
                if (reasoning.isNotEmpty) api.ReasoningPart(reasoning),
                if (text.isNotEmpty) api.TextPart(text),
                for (final index in pendingCalls.keys.toList()..sort())
                  pendingCalls[index]!,
              ],
            );
            parts.addAll(_responseParts(response));
            preview();
          }

          final checkpoint = Stopwatch()..start();
          _handle = client.generate(request);
          // 立即订阅，避免广播流丢失首个增量。
          await for (final event in _handle!.events) {
            var changed = false;
            if (event is api.UsageReceived) {
              recordUsage(event.usage);
              changed = true;
            } else if (event is api.TextDelta || event is api.RefusalDelta) {
              text +=
                  event is api.TextDelta
                      ? event.text
                      : (event as api.RefusalDelta).text;
              changed = true;
            } else if (event is api.ReasoningDelta) {
              reasoning += event.text;
              changed = true;
            } else if (event is api.ToolCallDelta) {
              final old = pendingCalls[event.index];
              pendingCalls[event.index] = api.ToolCallPart(
                // 流式草稿也需要稳定且不重复的临时 ID；终态以协议返回替换。
                id: event.id ?? old?.id ?? 'pending-${event.index}',
                name: '${old?.name ?? ''}${event.name ?? ''}',
                arguments: '${old?.arguments ?? ''}${event.arguments}',
                isComplete: false,
              );
              changed = true;
            }
            if (changed) {
              updateDraft();
              if (checkpoint.elapsed >= const Duration(seconds: 2)) {
                await save();
                checkpoint.reset();
              }
            }
            if (event is api.ChatFinished) break;
          }
          final result = await _handle!.result;
          if (!ref.mounted) return;
          recordUsage(result.usage);
          parts.removeRange(start, parts.length);
          parts.addAll(_responseParts(result.message));
          preview();
          final calls =
              result.message.parts.whereType<api.ToolCallPart>().toList();
          if (result.state != api.RequestState.completed ||
              result.finishReason == api.FinishReason.length ||
              (calls.isNotEmpty &&
                  (result.finishReason != api.FinishReason.toolCalls ||
                      calls.any((c) => !c.isComplete)))) {
            if (parts.isNotEmpty || contextUsage != null) await save();
            throw result.error ??
                const api.ApiException(
                  api.ApiErrorType.protocol,
                  '回复未完整结束，请重试。',
                );
          }
          checkStopped();
          if (calls.isEmpty) {
            final hasText = result.message.parts.any(
              (p) => switch (p) {
                api.TextPart(:final text) ||
                api.RefusalPart(:final text) => text.trim().isNotEmpty,
                _ => false,
              },
            );
            if (!hasText && toolRounds == 0) {
              if (parts.isNotEmpty || contextUsage != null) await save();
              throw const api.ApiException(
                api.ApiErrorType.protocol,
                '未收到可用正文，请重试。',
              );
            }
            await save(MessageState.complete);
            break;
          }
          await save(); // 完整调用列表先落盘，尚未执行任何工具。
          final character =
              (await ref.read(
                charactersProvider.future,
              )).items.where((c) => c.id == targetId).firstOrNull;
          if (character is! AssistantCharacter)
            throw StateError('此发送者不能调用工具，回复已停止。');
          if (toolRounds >= 10)
            throw StateError('已达到 10 轮工具调用上限，回复未完成。已完成的文件修改会保留。');
          if (calls.any(
            (c) => c.id.isEmpty || c.name.isEmpty || !seenCalls.add(c.id),
          )) {
            throw const api.ApiException(
              api.ApiErrorType.protocol,
              '工具调用 ID 无效或重复，已停止执行。',
            );
          }
          toolRounds++;
          final roundIndex = parts.length - 1;
          var round = parts[roundIndex] as MessageToolRoundPart;
          requestMessages.add(result.message);
          for (var index = 0; index < calls.length; index++) {
            checkStopped();
            final call = calls[index];
            round = round.withExecution(
              index,
              ToolExecution(callId: call.id, state: ToolExecutionState.running),
            );
            parts[roundIndex] = round;
            await save(); // 若保存失败，禁止开始文件操作。
            checkStopped();
            final output = await tools.executeCall(
              targetId,
              call,
              conversationId: id,
              imageReferences: toolImageReferences,
              budget: toolBudget,
              isCancelled: () => _cancelReply,
            );
            round = round.withExecution(
              index,
              ToolExecution(
                callId: call.id,
                state:
                    output['ok'] == true
                        ? ToolExecutionState.succeeded
                        : ToolExecutionState.failed,
                output: jsonEncode(output),
              ),
            );
            parts[roundIndex] = round;
            if (output['ok'] == true && output['imageReferences'] is List) {
              for (final reference
                  in (output['imageReferences'] as List).cast<String>()) {
                toolImageReferences.add(reference);
              }
            }
            await save(); // 已提交的文件操作无论停止与否都保存其结果。
            requestMessages.add(
              api.ChatMessage(
                role: api.ChatRole.tool,
                parts: [api.ToolResultPart(call.id, jsonEncode(output))],
              ),
            );
          }
        }
      } catch (_) {
        _handle?.cancel();
        // 停止或失败保留整个回复及执行结果；失败保存不能伪装成功。
        if (parts.isNotEmpty || contextUsage != null) {
          for (var i = 0; i < parts.length; i++) {
            final part = parts[i];
            if (part is MessageToolRoundPart) {
              parts[i] = MessageToolRoundPart(
                response: part.response,
                executions: [
                  for (final e in part.executions)
                    e.state == ToolExecutionState.running
                        ? ToolExecution(
                          callId: e.callId,
                          state: ToolExecutionState.uncertain,
                        )
                        : e,
                ],
              );
            }
          }
          await save();
        }
        rethrow;
      }
    });
    // _serial 已入队；从这一刻拒绝外部修改，直到终态保存完成。
    _replyBusy = true;
    return _replyTask = operation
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
          // 余额随每次请求结束刷新；失败只影响余额显示，不影响回复结果。
          if (usedProviderId != null) _refreshBalance(usedProviderId!);
          if (prepareError != null)
            committed!.completeError(prepareError!, prepareStack!);
          subscription.close();
          generationLink.close();
        });
  }

  void _refreshBalance(String providerId) {
    final providers = ref.read(providersProvider.notifier);
    unawaited(() async {
      try {
        await providers.refreshBalance(providerId);
      } catch (_) {
        // 余额是附加信息：服务商不支持、无权限或网络失败时保持上一次的值。
      }
    }());
  }

  /// 手动提交一条完整角色消息；自动生成通过 generateReply 写入。
  Future<Message> addCharacterMessage(String characterId, String content) =>
      _serial(() async {
        _requireHistoryChanges();
        final current = await _current();
        final memberIds =
            current is GroupConversation
                ? (await (await ref.read(
                      chatGroupRepositoryProvider.future,
                    )).get(current.groupId))?.memberCharacterIds ??
                    <String>[]
                : current.characterIds;
        if (!memberIds.contains(characterId)) throw StateError('发送者不是会话成员');
        await _checkCharacters([characterId]);
        return _add(current, CharacterSender(characterId), content);
      });

  Future<Message> _add(
    Conversation current,
    MessageSender sender,
    String content, {
    List<String> attachmentIds = const [],
    bool hidden = false,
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
      hidden: hidden,
    );
    await _publish(
      current.copyWith(
        history: current.history.append(message),
        updatedAt: now,
      ),
    );
    return message;
  }

  /// 额外上下文与普通消息使用相同的持久化、路径和版本规则。
  Future<Message> addHiddenMessage(
    String content, {
    List<String> attachmentIds = const [],
  }) => _serial(() async {
    final current = await _current();
    return _add(
      current,
      UserSender(current.userCharacterId),
      content,
      attachmentIds: attachmentIds,
      hidden: true,
    );
  });

  /// 单聊编辑最新用户消息并自动回复；群聊编辑末条普通消息，只保存新分支。
  /// 旧输入和原回复留在树中，API 失败不使调用方重复提交编辑。
  Future<Message> editMessage(
    String messageId,
    String content, {
    List<String>? attachmentIds,
    List<ImageDraft> images = const [],
    String? approvedImageModelKey,
  }) async {
    _requireHistoryChanges();
    Future<Message> change(RoleplayCharacter? user) async {
      final current = await _current();
      final index =
          current is GroupConversation
              ? current.messages.length - 1
              : current.messages.lastIndexWhere(
                (m) => !m.hidden && m.sender is UserSender,
              );
      if (index < 0 || current.messages[index].id != messageId) {
        throw StateError('只能编辑当前路径最新的可编辑消息，请先回溯');
      }
      final original = current.messages[index];
      if (original.hidden) throw StateError('隐形消息不能编辑');
      if (original.parts.any((part) => part is MessageToolRoundPart)) {
        throw StateError('工具调用记录不能作为普通消息编辑');
      }
      final ids = attachmentIds ?? original.attachmentIds;
      if (content.trim().isEmpty && ids.isEmpty)
        throw ArgumentError('消息内容不能为空');
      final base = current.copyWith(
        history: current.history.moveTo(original.parentId),
      );
      await _saveImages(
        images,
        withImageDraftMessage(base, content, ids),
        approvedImageModelKey,
      );
      return _add(base, original.sender, content, attachmentIds: ids);
    }

    final link = ref.keepAlive();
    try {
      if (await _current() is GroupConversation) {
        return await _serial(() async {
          final message = await change(null);
          ref
              .read(chatReplyProvider(id).notifier)
              .update(const ChatReplyState());
          return message;
        });
      }
      return await _changeAndReply(
        change,
        approvedImageModelKey: approvedImageModelKey,
      );
    } finally {
      link.close();
    }
  }

  /// 只移动指针，不修改节点。保存失败时仍停留在原路径。
  Future<void> moveTo(String? nodeId) => _serial(() async {
    _requireHistoryChanges();
    final current = await _current();
    if (nodeId != null && current.history.nodes[nodeId]?.hidden == true) {
      throw StateError('不能回溯到隐形消息');
    }
    if (nodeId == current.history.cursorNodeId) return;
    await _publish(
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
    for (final id in ids) {
      await ref.read(chatImagesProvider).read(id);
    }
  }

  Future<void> delete({bool stopGeneration = false}) async {
    if (_temporary) throw StateError('请关闭侧边聊天');
    final link = ref.keepAlive();
    try {
      if (stopGeneration) {
        stopReply();
        await _replyTask;
      }
      await ref.read(sideChatsProvider.notifier).close(id);
      await _serial(() async {
        // 等待首次加载，避免旧快照在删除后重新发布；损坏文件仍允许明确删除。
        try {
          await future;
        } catch (_) {}
        try {
          await (await _repository).delete(id);
        } on ConversationIndexException {
          // 删除已提交，索引失败单独报告。
        }
        await ref.read(conversationsProvider.notifier).refresh();
        state = const AsyncData(null);
      });
    } finally {
      link.close();
    }
  }

  Future<void> reload() => _serial(() async {
    if (_temporary) return;
    try {
      await future;
    } catch (_) {}
    try {
      state = AsyncData(await (await _repository).get(id));
    } catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
      rethrow;
    } finally {
      await ref.read(conversationsProvider.notifier).reload();
    }
  });
}
