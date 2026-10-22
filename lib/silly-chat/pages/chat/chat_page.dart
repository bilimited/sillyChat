import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/character.dart';
import '../../models/conversation.dart';
import '../../models/message.dart';
import '../../notifiers/character_notifier.dart';
import '../../notifiers/chat_notifier.dart';
import '../../notifiers/settings_notifier.dart';
import '../../notifiers/chat_reply_state.dart';
import '../../notifiers/conversation_notifier.dart';
import '../../widgets/character_avatar.dart';
import '../../widgets/chat_composer.dart';
import '../../widgets/message_bubble.dart';
import '../../widgets/message_toolbar.dart';
import '../../widgets/conversation_index_warning.dart';
import 'message_editor_dialog.dart';

/// 普通聊天窗口。外部导航通过回调注入，不依赖侧边栏或角色管理页面。
/// 切换会话时由外层传入新的 key，以隔离草稿、选择和滚动位置。
class ChatPage extends ConsumerStatefulWidget {
  const ChatPage({
    super.key,
    this.conversationId,
    this.characterId,
    this.onOpenNavigation,
    this.onChooseCharacter,
    this.onEditCharacter,
    this.onConversationCreated,
    this.onOpenSettings,
  });

  final String? conversationId;
  final String? characterId;
  final VoidCallback? onOpenNavigation;
  final VoidCallback? onChooseCharacter;
  final ValueChanged<Character>? onEditCharacter;
  final ValueChanged<String>? onConversationCreated;
  final VoidCallback? onOpenSettings;

  @override
  ConsumerState<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends ConsumerState<ChatPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  late String? _conversationId = widget.conversationId;
  String? _selectedMessageId;
  String? _sendError;
  bool _sending = false;
  bool _changingMessage = false;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _notice(String text) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _send(Character? character) async {
    if (_sending || _input.text.trim().isEmpty) return;
    final text = _input.text;
    // 操作可以在页面离开后继续，不在异步间隙后访问 WidgetRef。
    final container = ProviderScope.containerOf(context, listen: false);
    var id = _conversationId;
    if (id == null && character == null) return;
    setState(() {
      _sending = true;
      _sendError = null;
    });
    try {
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
      await container.read(chatProvider(id).notifier).sendAndReply(text);
      if (!mounted) return;
      _input.clear();
      setState(() => _selectedMessageId = null);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    } catch (_) {
      if (mounted) setState(() => _sendError = '发送失败，输入已保留，请重试');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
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

  Future<void> _edit(Message message, bool hasFollowingMessages) async {
    final id = _conversationId;
    if (id == null) return;
    final notifier = ref.read(chatProvider(id).notifier);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder:
          (_) => MessageEditorDialog(
            content: message.content,
            hasFollowingMessages: hasFollowingMessages,
            onSave: (text) async {
              await notifier.editMessage(message.id, text);
            },
          ),
    );
  }

  Future<void> _delete(Message message) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('删除这条消息？'),
            content: const Text('消息及其所有版本将一起删除，其他消息不受影响。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('删除'),
              ),
            ],
          ),
    );
    if (confirmed != true || !mounted) return;
    await _changeMessage((chat) => chat.deleteMessage(message.id));
  }

  Widget _toolbar(Message message, bool hasFollowingMessages, bool generating) {
    final index = message.versions.indexWhere(
      (v) => v.id == message.activeVersionId,
    );
    Future<void> select(int offset) => _changeMessage((chat) async {
      await chat.selectVersion(message.id, message.versions[index + offset].id);
      if (hasFollowingMessages) _notice('版本已切换，后续回复不会自动重新生成');
    });
    return MessageToolbar(
      busy: _changingMessage || generating,
      onCopy: () => _copy(message),
      onEdit: () => _edit(message, hasFollowingMessages),
      onDelete: () => _delete(message),
      onRetry:
          message.sender is CharacterSender
              ? () => _retryReply(message.id)
              : !hasFollowingMessages
              ? () => _retryReply()
              : null,
      versionIndex: index,
      versionCount: message.versions.length,
      onPreviousVersion: index > 0 ? () => select(-1) : null,
      onNextVersion:
          index < message.versions.length - 1 ? () => select(1) : null,
    );
  }

  void _retryReply([String? messageId]) {
    final id = _conversationId;
    if (id == null || _changingMessage || _sending) return;
    ref
        .read(chatProvider(id).notifier)
        .generateReply(regenerateMessageId: messageId);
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

  @override
  Widget build(BuildContext context) {
    final characters = ref.watch(charactersProvider);
    final byId = {
      for (final c in characters.asData?.value.items ?? <Character>[]) c.id: c,
    };
    final id = _conversationId;
    final snapshot = id == null ? null : ref.watch(chatProvider(id));
    final reply =
        id == null ? const ChatReplyState() : ref.watch(chatReplyProvider(id));
    final settings = ref.watch(settingsProvider);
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
                character:
                    sender is CharacterSender ? byId[sender.characterId] : null,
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
                  index < messages.length - 1,
                  reply.running,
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
                  tooltip: '打开侧边栏',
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
          if (widget.onOpenSettings != null)
            IconButton(
              tooltip: '打开设置',
              onPressed: widget.onOpenSettings,
              icon: const Icon(Icons.settings_outlined),
            ),
          if (character != null && widget.onEditCharacter != null)
            IconButton(
              tooltip: '编辑当前角色',
              onPressed: () => widget.onEditCharacter!(character),
              icon: const Icon(Icons.edit_outlined),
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
                      ChatComposer(
                        controller: _input,
                        enabled: ready && !characters.hasError,
                        busy: _sending || reply.running || _changingMessage,
                        error: _sendError,
                        onSend: () => _send(character),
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
