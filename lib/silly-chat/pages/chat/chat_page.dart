import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/character.dart';
import '../../models/attachment.dart';
import '../../models/app_settings.dart';
import '../../models/workspace_file.dart';
import '../../notifiers/workspace_notifier.dart';
import '../workspace/workspace_page.dart';
import '../../api/api.dart' as api;
import '../../notifiers/chat_images.dart';
import '../../widgets/image_attachment_picker.dart';
import '../../models/conversation.dart';
import '../../models/chat_group.dart';
import '../../notifiers/chat_group_notifier.dart';
import '../../models/message.dart';
import '../../models/message_history.dart';
import '../../models/lorebook.dart';
import '../../models/shortcut.dart';
import '../../notifiers/character_notifier.dart';
import '../../notifiers/lorebook_context.dart';
import '../../notifiers/lorebook_notifier.dart';
import '../../notifiers/shortcut_notifier.dart';
import '../../notifiers/chat_notifier.dart';
import '../../notifiers/side_chat_notifier.dart';
import '../../notifiers/settings_notifier.dart';
import '../../notifiers/chat_reply_state.dart';
import '../../notifiers/conversation_notifier.dart';
import '../../widgets/anchored_scroll_controller.dart';
import '../../widgets/character_avatar.dart';
import '../../widgets/character_wheel.dart';
import '../../widgets/chat_composer.dart';
import '../../widgets/chat_model_button.dart';
import '../../widgets/chat_lorebook_chips.dart';
import '../../widgets/input_autocomplete.dart';
import '../../widgets/shortcut_input.dart';
import '../../widgets/message_bubble.dart';
import '../../widgets/message_presentation.dart';
import '../../widgets/message_toolbar.dart';
import '../../widgets/message_version_switcher.dart';
import '../../widgets/conversation_index_warning.dart';
import 'message_editor_page.dart';
import 'chat_context_page.dart';
import 'chat_history_page.dart';
import '../character/character_editor_page.dart';

/// 普通聊天窗口。外部导航通过回调注入，角色编辑通过独立页面打开。
/// 切换会话时由外层传入新的 key，以隔离草稿、选择和滚动位置。
class ChatPage extends ConsumerStatefulWidget {
  const ChatPage({
    super.key,
    this.conversationId,
    this.characterId,
    this.groupId,
    this.onOpenNavigation,
    this.onChooseCharacter,
    this.onConversationCreated,
    this.onOpenSidePanel,
    this.localSender = const UserSender(),
    this.messageBodyStyle,
    this.showMessageAvatars = true,
    this.showMessageNames = true,
  });

  final String? conversationId;
  final String? characterId;
  final String? groupId;
  final VoidCallback? onOpenNavigation;
  final VoidCallback? onChooseCharacter;
  final ValueChanged<String>? onConversationCreated;

  /// 打开侧栏时只提供来源会话的创建回调，由侧栏在用户创建项目时调用。
  final ValueChanged<Future<String> Function()>? onOpenSidePanel;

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
  final _scroll = ScrollAnchorController();
  late String? _conversationId = widget.conversationId;
  Future<String>? _creatingConversation;
  String? _selectedMessageId;
  String? _sendError;
  final _images = <ImageDraft>[];
  bool _pickingImages = false;
  bool _sending = false;
  bool _changingMessage = false;

  /// 新会话尚未落盘时的模型选择，创建时写入会话。
  ModelSelection? _pendingSelection;
  bool get _sideChat =>
      _conversationId != null &&
      ref.read(sideChatsProvider).containsValue(_conversationId);

  void _editCharacter(Character character) {
    if (character.isBuiltIn) return;
    Navigator.of(context).push<Character>(
      MaterialPageRoute(
        builder:
            (_) => CharacterEditorPage(
              kind: character.kind,
              character: character,
              userRole: character.isUser,
            ),
      ),
    );
  }

  Future<String> _ensureConversation(
    ProviderContainer container,
    Character? character,
    ChatGroup? group, {
    Iterable<String> lorebookIds = const [],
    String? userCharacterId,
  }) {
    if (_conversationId case final id?) return Future.value(id);
    return _creatingConversation ??= _createConversation(
      container,
      character,
      group,
      lorebookIds: lorebookIds,
      userCharacterId:
          userCharacterId ??
          container.read(activeUserCharacterProvider).requireValue.id,
    ).whenComplete(() {
      _creatingConversation = null;
    });
  }

  Future<String> _createConversation(
    ProviderContainer container,
    Character? character,
    ChatGroup? group, {
    Iterable<String> lorebookIds = const [],
    required String userCharacterId,
  }) async {
    final conversations = container.read(conversationsProvider.notifier);
    final conversation =
        group != null
            ? await conversations.createGroup(
              group.name,
              groupId: group.id,
              userCharacterId: userCharacterId,
              lorebookIds: lorebookIds,
              modelSelection: _pendingSelection,
            )
            : await conversations.createDirect(
              character!.name,
              characterId: character.id,
              userCharacterId: userCharacterId,
              lorebookIds: lorebookIds,
              modelSelection: _pendingSelection,
            );
    if (mounted) {
      setState(() => _conversationId = conversation.id);
      widget.onConversationCreated?.call(conversation.id);
    }
    return conversation.id;
  }

  void _openSidePanel(Character? character, ChatGroup? group) {
    final container = ProviderScope.containerOf(context, listen: false);
    widget.onOpenSidePanel?.call(
      () => _ensureConversation(container, character, group),
    );
  }

  Future<void> _selectSideAssistant(String assistantId) async {
    final id = _conversationId;
    if (id == null || _changingMessage) return;
    setState(() => _changingMessage = true);
    try {
      await ref
          .read(chatProvider(id).notifier)
          .selectSideChatAssistant(assistantId);
    } catch (error) {
      _notice('无法切换助手：$error');
    } finally {
      if (mounted) setState(() => _changingMessage = false);
    }
  }

  Future<void> _chooseSideAssistant(List<AssistantCharacter> assistants) async {
    final selected = await showDialog<String>(
      context: context,
      builder:
          (context) => SimpleDialog(
            title: const Text('选择助手'),
            children: [
              for (final assistant in assistants)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, assistant.id),
                  child: Row(
                    children: [
                      CharacterAvatar(character: assistant, radius: 18),
                      const SizedBox(width: 12),
                      Expanded(child: Text(assistant.name)),
                    ],
                  ),
                ),
            ],
          ),
    );
    if (selected != null && mounted) await _selectSideAssistant(selected);
  }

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

  /// 会话已存在时写入会话；尚未创建时先记在页面，首条消息创建会话时带上。
  Future<void> _changeModelSelection(ModelSelection? selection) async {
    if (!mounted) return;
    final id = _conversationId;
    if (id == null) {
      setState(() => _pendingSelection = selection);
      return;
    }
    final container = ProviderScope.containerOf(context, listen: false);
    await container
        .read(chatProvider(id).notifier)
        .setModelSelection(selection);
  }

  /// 选区菜单写入：只保存内容，名称由内容派生。
  Future<void> _addShortcut(String text) async {
    final content = text.trim();
    if (content.isEmpty) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final notifier = container.read(shortcutsProvider.notifier);
    final items =
        container.read(shortcutsProvider).asData?.value.items ??
        const <Shortcut>[];
    for (final shortcut in items) {
      if (shortcut.content == content) {
        _notice('该内容已在快捷指令中');
        return;
      }
    }
    try {
      final shortcut = await notifier.add(content);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('已添加到快捷指令'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () => notifier.deleteAndCompact(shortcut.id),
          ),
        ),
      );
    } catch (_) {
      _notice('添加失败，请重试');
    }
  }

  /// 用指令内容替换输入框中从 `/` 到光标的那一段，保留前后正文。
  void _insertShortcut(Shortcut shortcut) {
    final token = shortcutToken(_input.value);
    if (token == null) return;
    final text = _input.text.replaceRange(
      token.start,
      token.end,
      shortcut.content,
    );
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: token.start + shortcut.content.length,
      ),
    );
    _inputFocus.requestFocus();
  }

  Future<void> _send(Character? character, ChatGroup? group) async {
    if (_sending ||
        _pickingImages ||
        (_input.text.trim().isEmpty && _images.isEmpty))
      return;
    final text = _input.text;
    final images = List<ImageDraft>.of(_images);
    // 操作可以在页面离开后继续，不在异步间隙后访问 WidgetRef。
    final container = ProviderScope.containerOf(context, listen: false);
    var id = _conversationId;
    final userId = container.read(activeUserCharacterProvider).requireValue.id;
    if (id == null && character == null && group == null) return;
    setState(() {
      _sending = true;
      _sendError = null;
    });
    try {
      final current =
          id == null
              ? group != null
                  ? GroupConversation(
                    id: 'pending-conversation',
                    userCharacterId: userId,
                    name: group.name,
                    groupId: group.id,
                    createdAt: DateTime.now(),
                    updatedAt: DateTime.now(),
                    modelSelection: _pendingSelection,
                  )
                  : DirectConversation(
                    id: 'pending-conversation',
                    userCharacterId: userId,
                    name: character!.name,
                    characterId: character.id,
                    createdAt: DateTime.now(),
                    updatedAt: DateTime.now(),
                    modelSelection: _pendingSelection,
                  )
              : await container.read(chatProvider(id).future);
      if (current == null) throw StateError('会话不存在');
      final approval =
          current is GroupConversation
              ? (allowed: true, modelKey: null as String?)
              : await _approveImages(
                container.read(chatImagesProvider),
                withImageDraftMessage(
                  current,
                  text,
                  images.map((d) => d.reference).toList(),
                ),
                drafts: images,
              );
      if (!approval.allowed) return;
      if (id == null) {
        id = await _ensureConversation(
          container,
          character,
          group,
          userCharacterId: userId,
        );
      }
      final chat = container.read(chatProvider(id).notifier);
      if (current is GroupConversation) {
        await chat.send(text, images: images);
      } else {
        await chat.sendAndReply(
          text,
          images: images,
          approvedImageModelKey: approval.modelKey,
        );
      }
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

  Future<void> _activateLorebook(
    Lorebook book,
    Character? character,
    ChatGroup? group,
  ) async {
    if (_changingMessage || _sending || _pickingImages) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final input = _input.value;
    setState(() => _changingMessage = true);
    try {
      final id = _conversationId;
      if (id == null) {
        if (group != null) {
          await _ensureConversation(
            container,
            character,
            group,
            lorebookIds: [book.id],
          );
        } else {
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
        }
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

  Future<void> _referenceImage(String reference) async {
    if (_sending || _pickingImages) {
      _notice('正在准备发送，请稍后再引用');
      return;
    }
    if (_images.any((image) => image.reference == reference)) {
      _notice('此图片已在输入框中');
      return;
    }
    if (_images.length >= 8) {
      _notice('每条消息最多选择 8 张图片');
      return;
    }
    setState(() => _pickingImages = true);
    try {
      final image = await ref.read(chatImagesProvider).read(reference);
      if (!mounted) return;
      setState(() => _images.add(image));
      _inputFocus.requestFocus();
      _notice('图片已引用到输入框');
    } catch (_) {
      _notice('无法引用图片，请检查附件');
    } finally {
      if (mounted) setState(() => _pickingImages = false);
    }
  }

  Future<void> _pickWorkspaceFile() async {
    if (_pickingImages || _sending) return;
    setState(() => _pickingImages = true);
    try {
      final path = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => const WorkspacePage(selectFile: true),
        ),
      );
      if (path == null || !mounted) return;
      if (isWorkspaceImagePath(path)) {
        if (_images.length >= 8) {
          throw const FormatException('每条消息最多选择 8 张图片');
        }
        final reference = ImageReference.workspace(path);
        if (_images.any((image) => image.reference == reference)) {
          throw const FormatException('此图片已添加');
        }
        final image = await ref.read(chatImagesProvider).read(reference);
        if (!mounted) return;
        setState(() => _images.add(image));
      } else {
        final document = await ref
            .read(workspaceProvider.notifier)
            .readText(path);
        if (!mounted) return;
        final separator = _input.text.isEmpty ? '' : '\n\n';
        final text =
            '${_input.text}$separator【文件：$path】\n${document.text}\n【文件结束】';
        _input.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
      }
      setState(() => _sendError = null);
    } catch (error) {
      if (mounted)
        setState(() {
          _sendError =
              error is FormatException
                  ? error.message
                  : '无法读取创作空间文件，请重新选择：$error';
        });
    } finally {
      if (mounted) setState(() => _pickingImages = false);
    }
  }

  Future<({bool allowed, String? modelKey})> _approveImages(
    ChatImages checker,
    Conversation conversation, {
    String? regenerateMessageId,
    String? replyCharacterId,
    List<ImageDraft> drafts = const [],
  }) async {
    String? key;
    while (true) {
      try {
        await checker.check(
          conversation,
          regenerateMessageId: regenerateMessageId,
          replyCharacterId: replyCharacterId,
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

  Future<bool> _changeMessage(
    Future<void> Function(ChatNotifier) action,
  ) async {
    final id = _conversationId;
    if (id == null || _changingMessage) return false;
    final notifier = ref.read(chatProvider(id).notifier);
    setState(() => _changingMessage = true);
    try {
      await action(notifier);
      return true;
    } catch (_) {
      _notice('操作失败，请重试');
      return false;
    } finally {
      if (mounted) setState(() => _changingMessage = false);
    }
  }

  /// 只移动指针；切换后保持选中，方便连续翻看其他版本。
  Future<void> _switchVersion(Message message) async {
    if (await _changeMessage((chat) => chat.moveTo(message.id)) && mounted) {
      setState(() => _selectedMessageId = message.id);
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
    FocusScope.of(context).unfocus();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final notifier = ref.read(chatProvider(id).notifier);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder:
            (_) => MessageEditorPage(
              content: message.content,
              attachmentIds: message.attachmentIds,
              allowImages: true,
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
      ),
    );
  }

  Widget _toolbar(
    Message message, {
    required bool canRewind,
    required bool canEdit,
    required bool canRetry,
    required bool generating,
    MessageVersions? versions,
  }) {
    return MessageToolbar(
      busy: _changingMessage || _sending || generating,
      versionSwitcher:
          versions == null
              ? null
              : MessageVersionSwitcher(
                index: versions.index,
                count: versions.length,
                onPrevious:
                    versions.previous == null
                        ? null
                        : () => _switchVersion(versions.previous!),
                onNext:
                    versions.next == null
                        ? null
                        : () => _switchVersion(versions.next!),
              ),
      onCopy: () => _copy(message),
      onEdit: canEdit && !_sideChat ? () => _edit(message) : null,
      onRewind:
          canRewind && !_sideChat
              ? () => _changeMessage((chat) async {
                await chat.moveTo(message.id);
                if (mounted) setState(() => _selectedMessageId = null);
              })
              : null,
      onRetry: canRetry && !_sideChat ? () => _retryReply(message.id) : null,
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

  Future<void> _retryReply([
    String? messageId,
    String? replyCharacterId,
    ChatGroup? newGroup,
  ]) async {
    var id = _conversationId;
    if ((id == null && newGroup == null) || _changingMessage || _sending)
      return;
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _changingMessage = true);
    try {
      id ??= await _ensureConversation(container, null, newGroup);
      final conversation = await container.read(chatProvider(id).future);
      if (conversation == null) return;
      if (conversation is GroupConversation && replyCharacterId == null) {
        final last = conversation.messages.lastOrNull;
        if (last?.sender is! CharacterSender) return;
        messageId = last!.id;
      }
      final approval = await _approveImages(
        container.read(chatImagesProvider),
        conversation,
        regenerateMessageId: messageId,
        replyCharacterId: replyCharacterId,
      );
      if (approval.allowed)
        container
            .read(chatProvider(id).notifier)
            .generateReply(
              regenerateMessageId: messageId,
              replyCharacterId: replyCharacterId,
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

  Future<void> _chooseSpeaker(
    ChatGroup group,
    Map<String, Character> characters,
  ) async {
    final selected = await showDialog<String>(
      context: context,
      builder:
          (context) => Dialog(
            backgroundColor: Colors.transparent,
            elevation: 0,
            insetPadding: const EdgeInsets.all(16),
            child: CharacterWheel(
              characters: [
                for (final id in group.memberCharacterIds)
                  if (characters[id] case final character?
                      when !character.isUser)
                    character,
              ],
              onCharacterSelected:
                  (character) => Navigator.pop(context, character.id),
            ),
          ),
    );
    if (selected == null || !mounted) return;
    await _retryReply(null, selected, group);
  }

  Widget _emptyGroup(ChatGroup? group) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        group == null
            ? '群聊定义已删除或无法读取，历史消息仍会保留。'
            : '${group.name}\n\n发送消息后，手动选择一位角色发言。也可以直接让角色开始对话。',
        textAlign: TextAlign.center,
      ),
    ),
  );

  Widget _empty(
    Character? character, {
    bool missing = false,
    bool busy = false,
    List<AssistantCharacter> assistants = const [],
  }) => Center(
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
                : _sideChat
                ? '已继承来源聊天的上下文，首次发送前可以切换助手。内容仅保留在内存中。'
                : '发送消息后将自动回复，聊天记录保存在本机。',
            textAlign: TextAlign.center,
          ),
          if (_sideChat) ...[
            const SizedBox(height: 24),
            OutlinedButton.icon(
              key: const ValueKey('select-side-assistant'),
              onPressed: busy ? null : () => _chooseSideAssistant(assistants),
              icon: const Icon(Icons.swap_horiz_rounded),
              label: const Text('切换助手'),
            ),
          ] else if (widget.onChooseCharacter != null) ...[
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
        conversation != null
            ? conversation
            : _conversationId == null && character != null
            ? DirectConversation(
              id: 'context-preview',
              userCharacterId:
                  ref.read(activeUserCharacterProvider).requireValue.id,
              name: character.name,
              characterId: character.id,
              createdAt: now,
              updatedAt: now,
              modelSelection: _pendingSelection,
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
                      if (snapshot is GroupConversation &&
                          snapshot.targetCharacterId == null)
                        const Text('尚无回复角色，请先指定群成员发言后检视上下文。'),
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
                        snapshot == null || snapshot.targetCharacterId == null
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
    final sideChat = ref
        .watch(sideChatsProvider)
        .containsValue(_conversationId);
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
    final shortcuts = ref.watch(sortedShortcutsProvider);
    final shortcutItems = shortcuts.asData?.value ?? const <Shortcut>[];
    final booksById = {
      for (final book in lorebooks.asData?.value.items ?? <Lorebook>[])
        book.id: book,
    };
    final conversation = snapshot?.asData?.value;
    // 会话绑定优先；新会话尚未落盘时用页面暂存的选择；都不是则跟随默认模型。
    final boundSelection = conversation?.modelSelection ?? _pendingSelection;
    final defaultModel = settings.asData?.value.defaultModel;
    final effectiveSelection =
        boundSelection ??
        (defaultModel == null ? null : ModelSelection(model: defaultModel));
    final activeUser = ref.watch(activeUserCharacterProvider);
    final ownsConversation =
        conversation == null ||
        conversation.userCharacterId == activeUser.asData?.value.id;
    final groupId =
        conversation is GroupConversation
            ? conversation.groupId
            : widget.groupId;
    final isGroup = groupId != null;
    final groups = isGroup ? ref.watch(chatGroupsProvider) : null;
    final group =
        groups?.asData?.value.items
            .where((group) => group.id == groupId)
            .firstOrNull;
    final characterId =
        conversation != null
            ? conversation.targetCharacterId
            : widget.characterId ?? (isGroup ? null : builtInAssistant.id);
    final character = byId[characterId];
    final ready =
        activeUser.hasValue &&
        !activeUser.hasError &&
        ownsConversation &&
        (isGroup
            ? group != null && (id == null || conversation != null)
            : id == null
            ? character != null
            : conversation is DirectConversation);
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
        (characterId != null && character == null);
    final busy =
        _sending || _pickingImages || reply.running || _changingMessage;
    Widget body;
    if (!ownsConversation) {
      body = _unavailable('此会话属于其他身份，请切换身份后查看。');
    } else if (id != null && snapshot!.hasError) {
      body = _unavailable('会话无法读取，原文件已保留。', onRetry: _reload);
    } else if (id != null && snapshot!.isLoading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (id != null && conversation == null) {
      body = _unavailable('会话已不存在，请从侧边栏开始新的聊天。');
    } else if (characters.hasError) {
      body = _unavailable(
        '角色信息加载失败，请重试。',
        onRetry: () => ref.invalidate(charactersProvider),
      );
    } else if (conversation == null || conversation.visibleMessages.isEmpty) {
      body =
          isGroup
              ? _emptyGroup(group)
              : _empty(
                character,
                missing: missing,
                busy: busy,
                assistants:
                    byId.values.whereType<AssistantCharacter>().toList(),
              );
    } else {
      final messages = conversation.visibleMessages;
      final lastUserIndex = messages.lastIndexWhere(
        (m) => m.sender is UserSender,
      );
      // 只在最新的末条消息上比较版本；回溯到中途或生成中都不显示。
      final versions =
          _sideChat ||
                  _sending ||
                  reply.running ||
                  messages.last.id != conversation.history.cursorNodeId
              ? null
              : conversation.history.versionsAt(messages.last.id);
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
            // 新消息插到倒序索引 0，其余条目整体后移。交给框架按 key 复用，
            // 否则每次追加都会重建整屏消息。
            findChildIndexCallback: (key) {
              if (key is! ValueKey<String>) return null;
              final index = messages.indexWhere(
                (message) => 'message-${message.id}' == key.value,
              );
              return index < 0 ? null : messages.length - 1 - index;
            },
            itemBuilder: (context, reverseIndex) {
              final index = messages.length - 1 - reverseIndex;
              final message = messages[index];
              final sender = message.sender;
              return MessageBubble(
                key: ValueKey('message-${message.id}'),
                message: message,
                conversationId: _conversationId,
                onReferenceImage: _referenceImage,
                onEditCharacter: _editCharacter,
                presentation: MessagePresentation.resolve(
                  sender: sender,
                  character:
                      sender is CharacterSender
                          ? byId[sender.characterId]
                          : byId[(sender as UserSender).userId],
                  localSender:
                      widget.localSender is UserSender &&
                              (widget.localSender as UserSender).userId ==
                                  UserSender.selfId
                          ? UserSender(conversation.userCharacterId)
                          : widget.localSender,
                  bodyStyle: widget.messageBodyStyle,
                  showAvatar: widget.showMessageAvatars,
                  showName: widget.showMessageNames,
                  grouped:
                      index > 0 &&
                      sameMessageSender(messages[index - 1].sender, sender),
                ),
                onTapLink: _openLink,
                onAddShortcut: _addShortcut,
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
                  canRewind:
                      isGroup
                          ? index < messages.length - 1
                          : index < lastUserIndex,
                  canEdit:
                      isGroup
                          ? index == messages.length - 1 &&
                              !message.parts.any(
                                (part) => part is MessageToolRoundPart,
                              )
                          : index == lastUserIndex,
                  canRetry:
                      index == messages.length - 1 && sender is CharacterSender,
                  generating: reply.running,
                  versions: index == messages.length - 1 ? versions : null,
                ),
              );
            },
          ),
        ),
      );
    }
    return Scaffold(
      appBar:
          sideChat
              ? null
              : AppBar(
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
                    if (isGroup) ...[
                      const Icon(Icons.groups_outlined),
                      const SizedBox(width: 12),
                    ] else if (character != null) ...[
                      Tooltip(
                        message: '编辑${character.name}',
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap:
                              character.isBuiltIn
                                  ? null
                                  : () => _editCharacter(character),
                          child: CharacterAvatar(
                            character: character,
                            radius: 18,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Text(
                        isGroup
                            ? group?.name ?? conversation?.name ?? '群聊'
                            : character?.name ?? conversation?.name ?? '新聊天',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                actions: [
                  IconButton(
                    tooltip: '聊天历史',
                    onPressed:
                        conversation == null || busy ? null : _openHistory,
                    icon: const Icon(Icons.history_rounded),
                  ),
                  IconButton(
                    tooltip: '聊天信息',
                    onPressed: () => _openChatInfo(conversation, character),
                    icon: const Icon(Icons.info_outline_rounded),
                  ),
                  if (widget.onOpenSidePanel != null)
                    IconButton(
                      key: const ValueKey('open-side-panel'),
                      tooltip: '打开侧边栏',
                      icon: const Icon(Icons.view_sidebar_outlined),
                      onPressed:
                          ready ? () => _openSidePanel(character, group) : null,
                    ),
                ],
              ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (!sideChat) const ConversationIndexWarning(),
            if (isGroup && group == null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  groups?.isLoading == true ? '正在加载群聊…' : '群聊已删除或无法读取，历史仍可查看。',
                ),
              ),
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
                            if (!sideChat)
                              TextButton(
                                key: const ValueKey('retry-reply'),
                                onPressed:
                                    busy ||
                                            (isGroup &&
                                                conversation
                                                        ?.messages
                                                        .lastOrNull
                                                        ?.sender
                                                    is! CharacterSender)
                                        ? null
                                        : () =>
                                            _retryReply(reply.retryMessageId),
                                child: const Text('重试回复'),
                              ),
                          ],
                        ),
                      InputAutocomplete(
                        controller: _input,
                        focusNode: _inputFocus,
                        enabled: ready && !sourcesUnavailable && !busy,
                        triggers: <InputTrigger>[
                          InputTrigger.of<Lorebook>(
                            queryFor: _lorebookQuery,
                            optionsFor:
                                (query) =>
                                    lorebooks.isLoading || lorebooks.hasError
                                        ? const <Lorebook>[]
                                        : booksById.values.where(
                                          (book) =>
                                              !sources.containsKey(book.id) &&
                                              !boundLorebookIds.contains(
                                                book.id,
                                              ) &&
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
                                            Theme.of(
                                              context,
                                            ).textTheme.bodySmall,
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
                                            const Expanded(
                                              child: Text('世界书加载失败'),
                                            ),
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
                                (book) =>
                                    _activateLorebook(book, character, group),
                          ),
                          InputTrigger.of<Shortcut>(
                            queryFor: shortcutQuery,
                            optionsFor:
                                (query) => (query.isEmpty
                                        ? shortcutItems
                                        : shortcutItems.where(
                                          (shortcut) => shortcut.content
                                              .toLowerCase()
                                              .contains(query),
                                        ))
                                    .take(50),
                            optionBuilder:
                                (context, shortcut) => Text(
                                  shortcut.content.replaceAll(
                                    RegExp(r'\s+'),
                                    ' ',
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                            placeholderBuilder:
                                (context) =>
                                    shortcuts.isLoading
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
                                            Text('正在加载快捷指令…'),
                                          ],
                                        )
                                        : Text(
                                          shortcuts.hasError
                                              ? '快捷指令读取失败，请在设置中重试'
                                              : shortcutItems.isEmpty
                                              ? '还没有快捷指令，选中消息文字即可添加'
                                              : '没有匹配的快捷指令',
                                        ),
                            onSelected: _insertShortcut,
                          ),
                        ],
                        child: ChatComposer(
                          controller: _input,
                          focusNode: _inputFocus,
                          enabled: ready && !characters.hasError,
                          busy: busy,
                          modelButton: ChatModelButton(
                            selection: effectiveSelection,
                            isBound: boundSelection != null,
                            enabled: ready && !characters.hasError && !busy,
                            onChanged: _changeModelSelection,
                          ),
                          secondaryAction:
                              isGroup
                                  ? IconButton.filledTonal(
                                    key: const ValueKey('choose-group-speaker'),
                                    tooltip: '让角色发言',
                                    style: IconButton.styleFrom(
                                      shape: const CircleBorder(),
                                    ),
                                    onPressed:
                                        busy ||
                                                group == null ||
                                                !characters.hasValue ||
                                                characters.hasError
                                            ? null
                                            : () => _chooseSpeaker(group, byId),
                                    icon: const Icon(
                                      Icons.record_voice_over_outlined,
                                    ),
                                  )
                                  : null,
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
                          onAddWorkspaceFile: _pickWorkspaceFile,
                          onRemoveImage:
                              (index) =>
                                  setState(() => _images.removeAt(index)),
                          error: _sendError,
                          onSend: () => _send(character, group),
                        ),
                      ),
                      if (ready && (isGroup || effectiveSelection == null))
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            isGroup ? '发送仅保存消息，回复需手动指定角色' : '请在设置中配置服务商并选择模型',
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
