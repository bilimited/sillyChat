import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../api/api.dart' as api;
import '../models/attachment.dart';
import '../models/conversation.dart';
import '../models/message.dart';
import '../models/preset.dart';
import '../repositories/attachment_repository.dart';
import '../repositories/character_repository.dart';
import '../repositories/chat_group_repository.dart';
import '../repositories/workspace_repository.dart';
import 'workspace_notifier.dart';
import 'chat_connection.dart';
import 'chat_context.dart';
import 'preset_notifier.dart';

class UnknownImageCapability implements Exception {
  const UnknownImageCapability(this.modelKey, this.modelName);
  final String modelKey;
  final String modelName;
  String get message => '当前模型「$modelName」的图像输入能力未知，服务端可能拒绝。是否仍要发送图片？';
}

/// 校验和读取只针对预设及重生成范围内的当前路径，不读取所有会话。
final chatImagesProvider = Provider((ref) => ChatImages(ref));

final chatImageProvider = FutureProvider.autoDispose.family<ImageDraft, String>(
  (ref, reference) {
    if (ImageReference.workspacePath(reference) != null) {
      ref.watch(workspaceProvider);
    }
    return ref.watch(chatImagesProvider).read(reference);
  },
);

class ChatImages {
  ChatImages(this.ref);
  final Ref ref;
  static const _prefix = 'sillychat-attachment:';
  final _temporary = <String, Map<String, ImageDraft>>{};

  static String? referenceId(api.ImagePart part) =>
      part.url.startsWith(_prefix) ? part.url.substring(_prefix.length) : null;

  void retainTemporary(String conversationId, Iterable<ImageDraft> images) {
    final owned = _temporary.putIfAbsent(conversationId, () => {});
    for (final image in images) {
      owned[image.reference] = image;
    }
  }

  void releaseTemporary(String conversationId, {bool invalidate = true}) {
    final removed = _temporary.remove(conversationId);
    if (!invalidate) return;
    for (final reference in removed?.keys ?? <String>[]) {
      ref.invalidate(chatImageProvider(reference));
    }
  }

  static api.ImagePart reference(String id) => api.ImagePart.url('$_prefix$id');

  Future<ImageDraft> read(String reference) async {
    ImageReference.validate(reference);
    for (final owned in _temporary.values) {
      final image = owned[reference];
      if (image != null) return image;
    }
    final path = ImageReference.workspacePath(reference);
    if (path != null) {
      try {
        final file = await (await ref.read(
          workspaceRepositoryProvider.future,
        )).readFile(path, maxBytes: Attachment.maxImageBytes);
        return await AttachmentRepository.prepareImage(
          file.bytes,
          name: path.split('/').last,
          purpose: AttachmentPurpose.messages,
          workspacePath: path,
        );
      } catch (error) {
        throw FormatException('无法读取创作空间图片「$path」：$error');
      }
    }
    final stored = await (await ref.read(
      attachmentRepositoryProvider.future,
    )).read(AttachmentPurpose.messages, reference);
    return ImageDraft(stored.attachment, stored.bytes);
  }

  static void checkCapability(
    List<api.ChatMessage> messages,
    api.ApiClient client,
    api.ModelDescriptor model,
    String? approvedModelKey,
  ) {
    if (!messages.any((m) => m.parts.any((p) => p is api.ImagePart))) return;
    if (model.supportsImages == false) {
      throw api.ApiException(
        api.ApiErrorType.unsupported,
        '当前模型「${model.id}」不支持图像输入。本次发送内容或历史上下文包含图片，请切换模型或移除图片。',
      );
    }
    final key = '${client.config.id}|${client.config.baseUrl}|${model.id}';
    if (model.supportsImages == null && key != approvedModelKey) {
      throw UnknownImageCapability(key, model.name ?? model.id);
    }
  }

  Future<void> check(
    Conversation conversation, {
    String? replyCharacterId,
    String? regenerateMessageId,
    String? approvedModelKey,
    List<ImageDraft> drafts = const [],
  }) async {
    // 纯文本流程保留现有行为，不因发送前检查提前要求 API 配置。
    if (!conversation.messages.any((m) => m.attachmentIds.isNotEmpty)) return;
    final characters =
        (await (await ref.read(characterRepositoryProvider.future)).list())
            .items;
    final byId = {for (final c in characters) c.id: c};
    final group =
        conversation is GroupConversation
            ? await (await ref.read(
              chatGroupRepositoryProvider.future,
            )).get(conversation.groupId)
            : null;
    final character =
        selectChatHistory(
          conversation: conversation,
          group: group,
          characters: byId,
          replyCharacterId: replyCharacterId,
          regenerateMessageId: regenerateMessageId,
        ).target;
    final preset = await ref
        .read(presetsProvider.notifier)
        .resolve(
          conversation is GroupConversation
              ? PresetKind.group
              : PresetKind.forCharacter(character.kind),
        );
    final messages = buildChatContext(
      conversation: conversation,
      group: group,
      characters: byId,
      replyCharacterId: character.id,
      preset: preset,
      regenerateMessageId: regenerateMessageId,
      imageForId: reference,
    );
    if (!messages.any((m) => m.parts.any((p) => p is api.ImagePart))) return;
    final resolved = await resolveChatModel(
      ref,
      selection: conversation.modelSelection,
    );
    checkCapability(
      messages,
      resolved.client,
      resolved.model,
      approvedModelKey,
    );
    await hydrate(messages, drafts: drafts);
  }

  Future<List<api.ChatMessage>> hydrate(
    List<api.ChatMessage> messages, {
    List<ImageDraft> drafts = const [],
  }) async {
    final loaded = <String, api.ImagePart>{};
    final result = <api.ChatMessage>[];
    var totalBytes = 0;
    for (final message in messages) {
      final parts = <api.ChatPart>[];
      for (final part in message.parts) {
        if (part is! api.ImagePart || !part.url.startsWith(_prefix)) {
          parts.add(part);
          continue;
        }
        final id = part.url.substring(_prefix.length);
        if (!loaded.containsKey(id)) {
          final draft = drafts.where((d) => d.reference == id).firstOrNull;
          final stored =
              draft == null || draft.workspacePath != null
                  ? await read(id)
                  : draft;
          totalBytes += stored.bytes.length;
          if (totalBytes > 32 * 1024 * 1024) {
            throw const FormatException('本次上下文的图片总大小超过 32 MB，请减少图片或调整历史预设');
          }
          loaded[id] = api.ImagePart.bytes(
            stored.bytes,
            mimeType: stored.attachment.mimeType,
          );
        }
        parts.add(api.TextPart('[图片引用：$id]'));
        parts.add(loaded[id]!);
      }
      result.add(api.ChatMessage(role: message.role, parts: parts));
    }
    return result;
  }
}

/// 用于发送前检查的临时快照；ID 不参与模型输入，也不会写入文件。
Conversation withImageDraftMessage(
  Conversation conversation,
  String text,
  List<String> ids,
) {
  final now = DateTime.now();
  final message = Message(
    id: const Uuid().v4(),
    parentId: conversation.history.cursorNodeId,
    sender: UserSender(conversation.userCharacterId),
    content: text,
    createdAt: now,
    attachmentIds: ids,
  );
  return conversation.copyWith(history: conversation.history.append(message));
}
