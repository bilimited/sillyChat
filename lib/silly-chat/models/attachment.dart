import 'dart:typed_data';

import 'file_reference.dart';

/// 聊天图片统一使用附件 ID 或创作空间相对路径引用。
abstract final class ImageReference {
  static String workspace(String path) => FileReference.workspace(path);

  static String? workspacePath(String reference) =>
      FileReference.workspacePathOf(reference);

  static void validate(String reference) {
    FileReference.parse(reference);
  }
}

enum AttachmentPurpose { avatars, backgrounds, messages }

/// 附件文件名由 ID 和实际格式派生，原文件名仅用于展示。
class Attachment {
  Attachment({
    required this.id,
    required this.purpose,
    required this.originalName,
    required this.mimeType,
    required this.byteLength,
    required DateTime createdAt,
  }) : createdAt = createdAt.toUtc() {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id)) {
      throw const FormatException('无效附件 ID');
    }
    if (!extensions.containsKey(mimeType) ||
        byteLength < 0 ||
        (isImage && byteLength == 0) ||
        byteLength > (isImage ? maxImageBytes : maxTextBytes) ||
        (!isImage && purpose != AttachmentPurpose.messages)) {
      throw const FormatException('无效的附件信息');
    }
  }

  static const maxImageBytes = 10 * 1024 * 1024;
  static const maxTextBytes = 2 * 1024 * 1024;
  static const extensions = {
    'image/jpeg': 'jpg',
    'image/png': 'png',
    'image/webp': 'webp',
    'image/gif': 'gif',
    'text/plain': 'txt',
    'text/markdown': 'md',
    'text/html': 'html',
  };
  final String id;
  final AttachmentPurpose purpose;
  final String originalName;
  final String mimeType;
  final int byteLength;
  final DateTime createdAt;
  bool get isImage => mimeType.startsWith('image/');
  String get filename => '$id.${extensions[mimeType]}';

  factory Attachment.fromJson(Map<String, dynamic> json) => Attachment(
    id: json['id'] as String,
    purpose: AttachmentPurpose.values.byName(json['purpose'] as String),
    originalName: json['originalName'] as String,
    mimeType: json['mimeType'] as String,
    byteLength: json['byteLength'] as int,
    createdAt: DateTime.parse(json['createdAt'] as String),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'purpose': purpose.name,
    'originalName': originalName,
    'mimeType': mimeType,
    'byteLength': byteLength,
    'createdAt': createdAt.toIso8601String(),
  };
}

/// 尚未提交业务引用的附件；内容不可变，跟随调用方草稿释放。
class AttachmentDraft {
  AttachmentDraft(this.attachment, Uint8List bytes)
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView() {
    if (bytes.length != attachment.byteLength) {
      throw const FormatException('附件信息与文件大小不匹配');
    }
  }

  final Attachment attachment;
  final Uint8List bytes;
}

/// 图片专用草稿继续用于头像、聊天和 ComfyUI。
class ImageDraft extends AttachmentDraft {
  ImageDraft(super.attachment, super.bytes, {this.workspacePath}) {
    if (!attachment.isImage) throw const FormatException('此附件不是图片');
    if (workspacePath != null) {
      ImageReference.workspace(workspacePath!);
      if (attachment.purpose != AttachmentPurpose.messages) {
        throw const FormatException('创作空间引用仅用于聊天图片');
      }
    }
  }

  final String? workspacePath;
  String get reference =>
      workspacePath == null
          ? attachment.id
          : ImageReference.workspace(workspacePath!);
}
