import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/character.dart';
import '../../models/attachment.dart';
import '../../api/api.dart' as api;
import '../../notifiers/chat_images.dart';
import '../../widgets/image_attachment_picker.dart';
import '../../models/conversation.dart';
import '../../models/message.dart';
import '../../models/lorebook.dart';
import '../../notifiers/character_notifier.dart';
import '../../notifiers/lorebook_context.dart';
import '../../notifiers/lorebook_notifier.dart';
import '../../notifiers/chat_notifier.dart';
import '../../notifiers/settings_notifier.dart';
import '../../notifiers/chat_reply_state.dart';
import '../../notifiers/conversation_notifier.dart';
import '../../widgets/character_avatar.dart';
import '../../widgets/chat_composer.dart';
import '../../widgets/chat_lorebook_chips.dart';
import '../../widgets/input_autocomplete.dart';
import '../../widgets/message_bubble.dart';
import '../../widgets/message_presentation.dart';
import '../../widgets/message_toolbar.dart';
import '../../widgets/conversation_index_warning.dart';
import 'message_editor_dialog.dart';
import 'chat_context_page.dart';
import 'chat_history_page.dart';

/// 普通聊天窗口。外部导航通过回调注入，不依赖侧边栏或角色管理页面。
/// 切换会话时由外层传入新的 key，以隔离草稿、选择和滚动位置。
class ChatPage extends ConsumerStatefulWidget {
  const ChatPage({
    super.key,
    this.conversationId,
    this.characterId,
    this.onOpenNavigation,
    this.onChooseCharacter,
    this.onConversationCreated,
    this.localSender = const UserSender(),
    this.messageBodyStyle,
    this.showMessageAvatars = true,
    this.showMessageNames = true,
  });

  final String? conversationId;
  final String? characterId;
  final VoidCallback? onOpenNavigation;
  final VoidCallback? onChooseCharacter;
  final ValueChanged<String>? onConversationCreated;

  /// 当前展示视角；不改变消息身份或发送/生成业务规则。
  final MessageSender localSender;
  final MessageBodyStyle? messageBodyStyle;
  final bool showMessageAvatars;
  final bool showMessageNames;

  @override
  ConsumerState<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends ConsumerState<ChatPage> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();
  late String? _conversationId = widget.conversationId;
  String? _selectedMessageId;
  String? _sendError;
  final _images = <ImageDraft>[];
  bool _pickingImages = false;
  bool _sending = false;
  bool _changingMessage = false;

  @override
  void dispose() {
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _notice(String text) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _send(Character? character) async {
    if (_sending ||
        _pickingImages ||
        (_input.text.trim().isEmpty && _images.isEmpty))
      return;
    final text = _input.text;
    final images = List<ImageDraft>.of(_images);
    // 操作可以在页面离开后继续，不在异步间隙后访问 WidgetRef。
    final container = ProviderScope.containerOf(context, listen: false);
    var id = _conversationId;
    if (id == null && character == null) return;
    setState(() {
      _sending = true;
      _sendError = null;
    });
    try {
      final current =
          id == null
              ? DirectConversation(
                id: 'pending-conversation',
                name: character!.name,
                characterId: character.id,
                createdAt: DateTime.now(),
                updatedAt: DateTime.now(),
              )
              : await container.read(chatProvider(id).future);
      if (current == null) throw StateError('会话不存在');
      final approval = await _approveImages(
        container.read(chatImagesProvider),
        withImageDraftMessage(
          current,
          text,
          images.map((d) => d.attachment.id).toList(),
        ),
        drafts: images,
      );
      if (!approval.allowed) return;
      if (id == null) {
        final conversation = await container
            .read(conversationsProvider.notifier)
            .createDirect(character!.name, characterId: character.id);
        id = conversation.id;
        if (mounted) {
          setState(() => _conversationId = id);
          widget.onConversationCreated?.call(id);
        }
      }
      await container
          .read(chatProvider(id).notifier)
          .sendAndReply(
            text,
            images: images,
            approvedImageModelKey: approval.modelKey,
          );
      if (!mounted) return;
      _input.clear();
      setState(() {
        _images.clear();
        _selectedMessageId = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    } catch (error) {
      if (mounted)
        setState(
          () =>
              _sendError = switch (error) {
                api.ApiException(:final message) => message,
                UnknownImageCapability(:final message) => message,
                FormatException(:final message) => message,
                _ => '发送失败，输入已保留，请重试',
              },
        );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String? _lorebookQuery(TextEditingValue value) {
    if (!value.composing.isCollapsed ||
        !value.selection.isCollapsed ||
        value.selection.extentOffset != value.text.length ||
        !RegExp(r'^#[^#\r\n]*$').hasMatch(value.text)) {
      return null;
    }
    return value.text.substring(1).trim().toLowerCase();
  }

  Future<void> _activateLorebook(Lorebook book, Character? character) async {
    if (_changingMessage || _sending || _pickingImages) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final input = _input.value;
    setState(() => _changingMessage = true);
    try {
      final id = _conversationId;
      if (id == null) {
        if (character == null) throw StateError('请先选择角色或助手');
        final conversation = await container
            .read(conversationsProvider.notifier)
            .createDirect(
              character.name,
              characterId: character.id,
              lorebookIds: [book.id],
            );
        if (!mounted) return;
        setState(() => _conversationId = conversation.id);
        widget.onConversationCreated?.call(conversation.id);
      } else {
        await container
            .read(chatProvider(id).notifier)
            .activateLorebook(book.id);
      }
      if (mounted && _input.value == input) _input.clear();
    } catch (error) {
      _notice(switch (error) {
        FormatException(:final message) => message,
        StateError(:final message) => message,
        _ => '激活失败，请重试',
      });
    } finally {
      if (mounted) setState(() => _changingMessage = false);
    }
  }

  Future<void> _pickImages() async {
    if (_pickingImages || _sending) return;
    setState(() => _pickingImages = true);
    try {
      final images = await ref
          .read(imageAttachmentPickerProvider)
          .pick(AttachmentPurpose.messages, multiple: true);
      if (!mounted) return;
      if (_images.length + images.length > 8) {
        throw const FormatException('每条消息最多选择 8 张图片');
      }
      setState(() {
        _images.addAll(images);
        _sendError = null;
      });
    } catch (error) {
      if (mounted)
        setState(
          () =>
              _sendError =
                  error is FormatException ? error.message : '无法读取图片，请重新选择',
        );
    } finally {
      if (mounted) setState(() => _pickingImages = false);
    }
  }

  Future<({bool allowed, String? modelKey})> _approveImages(
    ChatImages checker,
    Conversation conversation, {
    String? regenerateMessageId,
    List<ImageDraft> drafts = const [],
  }) async {
    String? key;
    while (true) {
      try {
        await checker.check(
          conversation,
          regenerateMessageId: regenerateMessageId,
          approvedModelKey: key,
          drafts: drafts,
        );
        return (allowed: true, modelKey: key);
      } on UnknownImageCapability catch (unknown) {
        if (!await _confirmImageCapability(unknown)) {
          return (allowed: false, modelKey: null);
        }
        key = unknown.modelKey;
      }
    }
  }

  Future<bool> _confirmImageCapability(UnknownImageCapability unknown) async {
    if (!mounted) return false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('模型图像能力未知'),
            content: Text(unknown.message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('仍然发送'),
              ),
            ],
          ),
    );
    return confirmed == true;
  }

  Future<void> _changeMessage(
    Future<void> Function(ChatNotifier) action,
  ) async {
    final id = _conversationId;
    if (id == null || _changingMessage) return;
    final notifier = ref.read(chatProvider(id).notifier);
    setState(() => _changingMessage = true);
    try {
      await action(notifier);
    } catch (_) {
      _notice('操作失败，请重试');
    } finally {
      if (mounted) setState(() => _changingMessage = false);
    }
  }

  Future<void> _copy(Message message) async {
    try {
      await Clipboard.setData(ClipboardData(text: message.content));
      _notice('消息已复制');
    } catch (_) {
      _notice('复制失败，请重试');
    }
  }

  Future<void> _openLink(String href) async {
    final uri = Uri.tryParse(href);
    if (uri == null || !{'http', 'https', 'mailto'}.contains(uri.scheme)) {
      _notice('不支持的链接');
      return;
    }
    try {
      if (!await launchUrl(uri)) _notice('无法打开链接');
    } catch (_) {
      _notice('无法打开链接');
    }
  }

  Future<void> _edit(Message message) async {
    final id = _conversationId;
    if (id == null) return;
    final notifier = ref.read(chatProvider(id).notifier);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder:
          (_) => MessageEditorDialog(
            content: message.content,
            attachmentIds: message.attachmentIds,
            allowImages: message.sender is UserSender,
            onSave: (text, ids, drafts) async {
              String? modelKey;
              while (true) {
                try {
                  await notifier.editMessage(
                    message.id,
                    text,
                    attachmentIds: ids,
                    images: drafts,
                    approvedImageModelKey: modelKey,
                  );
                  return;
                } on UnknownImageCapability catch (unknown) {
                  if (!await _confirmImageCapability(unknown)) {
                    throw const FormatException('已取消发送，修改尚未保存');
                  }
                  modelKey = unknown.modelKey;
                }
              }
            },
          ),
    );
  }

  Widget _toolbar(
    Message message, {
    required bool canRewind,
    required bool canEdit,
    required bool canRetry,
    required bool generating,
  }) {
    return MessageToolbar(
      busy: _changingMessage || _sending || generating,
      onCopy: () => _copy(message),
      onEdit: canEdit ? () => _edit(message) : null,
      onRewind:
          canRewind
              ? () => _changeMessage((chat) async {
                await chat.moveTo(message.id);
                if (mounted) setState(() => _selectedMessageId = null);
              })
              : null,
      onRetry: canRetry ? () => _retryReply(message.id) : null,
    );
  }

  Future<void> _openHistory() async {
    final id = _conversationId;
    if (id == null) return;
    final moved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => ChatHistoryPage(conversationId: id)),
    );
    if (moved == true && mounted) {
      setState(() => _selectedMessageId = null);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
  }

  Future<void> _retryReply([String? messageId]) async {
    final id = _conversationId;
    if (id == null || _changingMessage || _sending) return;
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _changingMessage = true);
    try {
      final conversation = await container.read(chatProvider(id).future);
      if (conversation == null) return;
      final approval = await _approveImages(
        container.read(chatImagesProvider),
        conversation,
        regenerateMessageId: messageId,
      );
      if (approval.allowed)
        container
            .read(chatProvider(id).notifier)
            .generateReply(
              regenerateMessageId: messageId,
              approvedImageModelKey: approval.modelKey,
            );
    } catch (error) {
      _notice(switch (error) {
        api.ApiException(:final message) => message,
        FormatException(:final message) => message,
        _ => '无法准备图片，请重试',
      });
    } finally {
      if (mounted) setState(() => _changingMessage = false);
    }
  }

  Widget _empty(Character? character, {bool missing = false}) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.chat_bubble_outline_rounded,
            size: 56,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 20),
          Text(
            missing
                ? '角色暂不可用'
                : character == null
                ? '开始一段新的对话'
                : '与 ${character.name} 聊聊',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          Text(
            missing
                ? '历史消息仍会保留，可以选择其他角色开始新的聊天。'
                : character == null
                ? '选择角色或助手，开始聊天。'
                : '发送消息后将自动回复，聊天记录保存在本机。',
            textAlign: TextAlign.center,
          ),
          if (widget.onChooseCharacter != null) ...[
            const SizedBox(height: 24),
            OutlinedButton.icon(
              onPressed: widget.onChooseCharacter,
              icon: const Icon(Icons.people_outline_rounded),
              label: const Text('选择角色或助手'),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _unavailable(String text, {VoidCallback? onRetry}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, textAlign: TextAlign.center),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    ),
  );

  Future<void> _reload() async {
    final id = _conversationId;
    if (id == null) return;
    try {
      await ref.read(chatProvider(id).notifier).reload();
    } catch (_) {
      _notice('会话加载失败，请重试');
    }
  }

  Future<void> _openChatInfo(
    Conversation? conversation,
    Character? character,
  ) async {
    final now = DateTime.now();
    final snapshot =
        conversation is DirectConversation
            ? conversation
            : _conversationId == null && character != null
            ? DirectConversation(
              id: 'context-preview',
              name: character.name,
              characterId: character.id,
              createdAt: now,
              updatedAt: now,
            )
            : null;
    final inspect = await showDialog<bool>(
      context: context,
      builder:
          (context) => Consumer(
            builder: (context, ref, _) {
              final current =
                  _conversationId == null
                      ? snapshot
                      : ref.watch(chatProvider(_conversationId!)).asData?.value;
              final usage = current?.history.contextUsage;
              final fraction = usage?.fraction;
              return AlertDialog(
                title: const Text('聊天信息'),
                content: SizedBox(
                  width: 360,
                  child: Column(
                    key: const ValueKey('chat-context-usage'),
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        usage == null
                            ? '暂无上下文用量'
                            : '上下文使用：${usage.inputTokens}'
                                '${usage.contextWindow == null ? '' : ' / ${usage.contextWindow}'} Token',
                      ),
                      if (fraction != null) ...[
                        const SizedBox(height: 8),
                        Text('使用程度：${(fraction * 100).toStringAsFixed(1)}%'),
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: fraction.clamp(0.0, 1.0),
                        ),
                      ],
                      if (usage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          '当前分支最近一次已记录请求的输入统计。'
                          '${usage.contextWindow == null ? '模型窗口未知。' : ''}'
                          '下次请求后更新。',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('关闭'),
                  ),
                  FilledButton.tonal(
                    onPressed:
                        snapshot == null
                            ? null
                            : () => Navigator.pop(context, true),
                    child: const Text('检视上下文'),
                  ),
                ],
              );
            },
          ),
    );
    if (inspect != true || snapshot == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatContextPage(conversation: snapshot),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final characters = ref.watch(charactersProvider);
    final boundLorebookIds = ref.watch(characterBoundLorebookIdsProvider);
    final byId = {
      for (final c in characters.asData?.value.items ?? <Character>[]) c.id: c,
    };
    final id = _conversationId;
    final snapshot = id == null ? null : ref.watch(chatProvider(id));
    final reply =
        id == null ? const ChatReplyState() : ref.watch(chatReplyProvider(id));
    final settings = ref.watch(settingsProvider);
    final lorebooks = ref.watch(lorebooksProvider);
    final booksById = {
      for (final book in lorebooks.asData?.value.items ?? <Lorebook>[])
        book.id: book,
    };
    final conversation = snapshot?.asData?.value;
    final characterId =
        conversation is DirectConversation
            ? conversation.characterId
            : widget.characterId;
    final character = byId[characterId];
    final ready =
        id == null ? character != null : conversation is DirectConversation;
    final missing =
        characterId != null && character == null && !characters.isLoading;
    final sources = resolveLorebookSources(
      globalIds: settings.asData?.value.globalLorebookIds ?? const [],
      character: character,
      conversation: conversation,
    );
    final sourcesUnavailable =
        !settings.hasValue ||
        settings.hasError ||
        !characters.hasValue ||
        characters.hasError ||
        character == null;
    final busy =
        _sending || _pickingImages || reply.running || _changingMessage;
    Widget body;
    if (id != null && snapshot!.hasError) {
      body = _unavailable('会话无法读取，原文件已保留。', onRetry: _reload);
    } else if (id != null && snapshot!.isLoading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (id != null && conversation == null) {
      body = _unavailable('会话已不存在，请从侧边栏开始新的聊天。');
    } else if (conversation is GroupConversation) {
      body = _unavailable('群聊界面将在后续阶段开放。');
    } else if (characters.hasError) {
      body = _unavailable(
        '角色信息加载失败，请重试。',
        onRetry: () => ref.invalidate(charactersProvider),
      );
    } else if (conversation == null || conversation.messages.isEmpty) {
      body = _empty(character, missing: missing);
    } else {
      final messages = conversation.messages;
      final lastUserIndex = messages.lastIndexWhere(
        (m) => m.sender is UserSender,
      );
      body = Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: ListView.builder(
            key: ValueKey('messages-$id'),
            controller: _scroll,
            reverse: true,
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemCount: messages.length,
            itemBuilder: (context, reverseIndex) {
              final index = messages.length - 1 - reverseIndex;
              final message = messages[index];
              final sender = message.sender;
              return MessageBubble(
                key: ValueKey('message-${message.id}'),
                message: message,
                presentation: MessagePresentation.resolve(
                  sender: sender,
                  character:
                      sender is CharacterSender
                          ? byId[sender.characterId]
                          : byId[(sender as UserSender).userId],
                  localSender: widget.localSender,
                  bodyStyle: widget.messageBodyStyle,
                  showAvatar: widget.showMessageAvatars,
                  showName: widget.showMessageNames,
                  grouped:
                      index > 0 &&
                      sameMessageSender(messages[index - 1].sender, sender),
                ),
                onTapLink: _openLink,
                selected: _selectedMessageId == message.id,
                onSelect:
                    () => setState(
                      () =>
                          _selectedMessageId =
                              _selectedMessageId == message.id
                                  ? null
                                  : message.id,
                    ),
                toolbar: _toolbar(
                  message,
                  canRewind: index < lastUserIndex,
                  canEdit: index == lastUserIndex,
                  canRetry:
                      index == messages.length - 1 && sender is CharacterSender,
                  generating: reply.running,
                ),
              );
            },
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        leading:
            widget.onOpenNavigation == null
                ? null
                : IconButton(
                  tooltip: '打开导航菜单',
                  onPressed: widget.onOpenNavigation,
                  icon: const Icon(Icons.menu_rounded),
                ),
        title: Row(
          children: [
            if (character != null) ...[
              CharacterAvatar(character: character, radius: 18),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Text(
                character?.name ?? conversation?.name ?? '新聊天',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '聊天历史',
            onPressed: conversation == null || busy ? null : _openHistory,
            icon: const Icon(Icons.history_rounded),
          ),
          IconButton(
            tooltip: '聊天信息',
            onPressed: () => _openChatInfo(conversation, character),
            icon: const Icon(Icons.info_outline_rounded),
          ),
          const IconButton(
            tooltip: '打开侧边栏',
            onPressed: null,
            icon: Icon(Icons.view_sidebar_outlined),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            const ConversationIndexWarning(),
            if (missing && conversation != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  '角色暂不可用，历史消息仍可查看。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            Expanded(child: body),
            Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 800),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (reply.running)
                        Row(
                          children: [
                            const Expanded(child: Text('正在回复…')),
                            TextButton.icon(
                              key: const ValueKey('stop-reply'),
                              onPressed:
                                  () =>
                                      ref
                                          .read(chatProvider(id!).notifier)
                                          .stopReply(),
                              icon: const Icon(Icons.stop_rounded),
                              label: const Text('停止'),
                            ),
                          ],
                        ),
                      if (reply.error != null)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                reply.error!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                            TextButton(
                              key: const ValueKey('retry-reply'),
                              onPressed:
                                  () => _retryReply(reply.retryMessageId),
                              child: const Text('重试回复'),
                            ),
                          ],
                        ),
                      InputAutocomplete<Lorebook>(
                        controller: _input,
                        focusNode: _inputFocus,
                        enabled: ready && !sourcesUnavailable && !busy,
                        queryFor: _lorebookQuery,
                        optionsFor:
                            (query) =>
                                lorebooks.isLoading || lorebooks.hasError
                                    ? const <Lorebook>[]
                                    : booksById.values.where(
                                      (book) =>
                                          !sources.containsKey(book.id) &&
                                          !boundLorebookIds.contains(book.id) &&
                                          book.name.toLowerCase().contains(
                                            query,
                                          ),
                                    ),
                        optionBuilder:
                            (context, book) => Row(
                              key: ValueKey('suggest-lorebook-${book.id}'),
                              children: [
                                const Icon(
                                  Icons.auto_stories_outlined,
                                  size: 16,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    book.name,
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                        placeholderBuilder:
                            (context) =>
                                lorebooks.isLoading
                                    ? const Row(
                                      children: [
                                        SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        ),
                                        SizedBox(width: 12),
                                        Text('正在加载世界书…'),
                                      ],
                                    )
                                    : lorebooks.hasError
                                    ? Row(
                                      children: [
                                        const Expanded(child: Text('世界书加载失败')),
                                        TextButton(
                                          onPressed:
                                              () => ref.invalidate(
                                                lorebooksProvider,
                                              ),
                                          child: const Text('重试'),
                                        ),
                                      ],
                                    )
                                    : Text(
                                      lorebooks
                                                  .asData
                                                  ?.value
                                                  .issues
                                                  .isNotEmpty ??
                                              false
                                          ? '没有可选的匹配世界书，部分世界书无法读取。'
                                          : '没有可选的匹配世界书',
                                    ),
                        onSelected:
                            (book) => _activateLorebook(book, character),
                        child: ChatComposer(
                          controller: _input,
                          focusNode: _inputFocus,
                          enabled: ready && !characters.hasError,
                          busy: busy,
                          references:
                              sources.isEmpty
                                  ? null
                                  : ChatLorebookChips(
                                    sources: sources,
                                    onDeactivate:
                                        busy || sourcesUnavailable
                                            ? null
                                            : (bookId) => _changeMessage(
                                              (chat) => chat.deactivateLorebook(
                                                bookId,
                                              ),
                                            ),
                                  ),
                          images: _images,
                          onAddImages: _pickImages,
                          onRemoveImage:
                              (index) =>
                                  setState(() => _images.removeAt(index)),
                          error: _sendError,
                          onSend: () => _send(character),
                        ),
                      ),
                      if (ready)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            settings.asData?.value.defaultModel == null
                                ? '请在设置中配置服务商并选择默认模型'
                                : '回复由 AI 生成',
                            style: Theme.of(
                              context,
                            ).textTheme.labelSmall?.copyWith(
                              color:
                                  Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
