import 'dart:typed_data';

import 'workspace_path.dart';

/// 聊天图片统一使用附件 ID 或创作空间相对路径引用。
abstract final class ImageReference {
  static const _workspacePrefix = 'workspace:';

  static String workspace(String path) {
    WorkspacePath.validate(path);
    if (path == '.') throw const FormatException('图片路径不能是目录');
    return '$_workspacePrefix$path';
  }

  static String? workspacePath(String reference) =>
      reference.startsWith(_workspacePrefix)
          ? reference.substring(_workspacePrefix.length)
          : null;

  static void validate(String reference) {
    final path = workspacePath(reference);
    if (path != null) {
      workspace(path);
    } else if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(reference)) {
      throw const FormatException('无效图片引用');
    }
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
        byteLength <= 0 ||
        byteLength > maxImageBytes) {
      throw const FormatException('无效的图片附件信息');
    }
  }

  static const maxImageBytes = 10 * 1024 * 1024;
  static const extensions = {
    'image/jpeg': 'jpg',
    'image/png': 'png',
    'image/webp': 'webp',
    'image/gif': 'gif',
  };
  final String id;
  final AttachmentPurpose purpose;
  final String originalName;
  final String mimeType;
  final int byteLength;
  final DateTime createdAt;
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

/// 尚未提交业务引用的图片，跟随编辑页/输入框草稿释放。
class ImageDraft {
  ImageDraft(this.attachment, Uint8List bytes, {this.workspacePath})
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView() {
    if (bytes.length != attachment.byteLength) {
      throw const FormatException('附件信息与图片大小不匹配');
    }
    if (workspacePath != null) {
      ImageReference.workspace(workspacePath!);
      if (attachment.purpose != AttachmentPurpose.messages) {
        throw const FormatException('创作空间引用仅用于聊天图片');
      }
    }
  }

  final Attachment attachment;
  final Uint8List bytes;
  final String? workspacePath;
  String get reference =>
      workspacePath == null
          ? attachment.id
          : ImageReference.workspace(workspacePath!);
}
