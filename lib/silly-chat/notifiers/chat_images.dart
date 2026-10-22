import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../api/api.dart' as api;
import '../models/attachment.dart';
import '../models/conversation.dart';
import '../models/message.dart';
import '../repositories/attachment_repository.dart';
import '../repositories/character_repository.dart';
import 'chat_connection.dart';
import 'chat_context.dart';
import 'preset_notifier.dart';

class UnknownImageCapability implements Exception {
  const UnknownImageCapability(this.modelKey, this.modelName);
  final String modelKey;
  final String modelName;
  String get message => '当前模型「$modelName」的图像输入能力未知，服务端可能拒绝。是否仍要发送图片？';
}

/// 校验和读取只针对预设及重生成范围内的选中版本，不读取所有会话。
final chatImagesProvider = Provider((ref) => ChatImages(ref));

class ChatImages {
  ChatImages(this.ref);
  final Ref ref;
  static const _prefix = 'sillychat-attachment:';

  static api.ImagePart reference(String id) => api.ImagePart.url('$_prefix$id');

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
    String? regenerateMessageId,
    String? approvedModelKey,
    List<ImageDraft> drafts = const [],
  }) async {
    // 纯文本流程保留现有行为，不因发送前检查提前要求 API 配置。
    if (!conversation.messages.any(
      (m) => m.activeVersion.attachmentIds.isNotEmpty,
    ))
      return;
    if (conversation is! DirectConversation) throw StateError('群聊图片生成尚未接入');
    final character = await (await ref.read(
      characterRepositoryProvider.future,
    )).get(conversation.characterId);
    if (character == null) throw StateError('回复角色不存在');
    final preset = await ref
        .read(presetsProvider.notifier)
        .resolve(character.kind);
    final messages = buildChatContext(
      conversation: conversation,
      characters: {character.id: character},
      preset: preset,
      regenerateMessageId: regenerateMessageId,
      imageForId: reference,
    );
    if (!messages.any((m) => m.parts.any((p) => p is api.ImagePart))) return;
    final resolved = await resolveChatModel(ref);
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
          final draft = drafts.where((d) => d.attachment.id == id).firstOrNull;
          final stored =
              draft == null
                  ? await (await ref.read(
                    attachmentRepositoryProvider.future,
                  )).read(AttachmentPurpose.messages, id)
                  : (attachment: draft.attachment, bytes: draft.bytes);
          totalBytes += stored.bytes.length;
          if (totalBytes > 32 * 1024 * 1024) {
            throw const FormatException('本次上下文的图片总大小超过 32 MB，请减少图片或调整历史预设');
          }
          loaded[id] = api.ImagePart.bytes(
            stored.bytes,
            mimeType: stored.attachment.mimeType,
          );
        }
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
  final version = MessageVersion(
    id: 'pending-version',
    content: text,
    createdAt: now,
    attachmentIds: ids,
  );
  return conversation.copyWith(
    messages: [
      ...conversation.messages,
      Message(
        id: const Uuid().v4(),
        sender: const UserSender(),
        createdAt: now,
        versions: [version],
        activeVersionId: version.id,
      ),
    ],
  );
}
