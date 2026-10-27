import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/attachment.dart';
import '../models/file_reference.dart';
import '../storage/attachment_file_store.dart';
import '../storage/json_file_store.dart';

final attachmentRepositoryProvider = FutureProvider<AttachmentRepository>(
  (ref) async => AttachmentRepository(
    AttachmentFileStore(await ref.watch(dataDirectoryProvider.future)),
  ),
);

final attachmentFileProvider = FutureProvider.autoDispose
    .family<File, ({AttachmentPurpose purpose, String id})>(
      (ref, key) async => (await ref.watch(
        attachmentRepositoryProvider.future,
      )).file(key.purpose, key.id),
    );

class AttachmentRepository {
  AttachmentRepository(this.store);
  final AttachmentFileStore store;
  static const maxImageBytes = Attachment.maxImageBytes;
  static const maxImagePixels = 32 * 1000 * 1000;
  static const maxImagesPerMessage = 8;

  /// 通过签名识别真实格式，并检查尺寸、首帧解码；不信任文件扩展名。
  static Future<ImageDraft> prepareImage(
    Uint8List bytes, {
    required String name,
    required AttachmentPurpose purpose,
    String? workspacePath,
  }) async {
    final mime = await _validateImage(bytes);
    return ImageDraft(
      Attachment(
        id: const Uuid().v4(),
        purpose: purpose,
        originalName: name,
        mimeType: mime,
        byteLength: bytes.length,
        createdAt: DateTime.now(),
      ),
      bytes,
      workspacePath: workspacePath,
    );
  }

  static Future<String> _validateImage(Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > maxImageBytes) {
      throw const FormatException('图片不能为空，且每张不能超过 10 MB');
    }
    bool starts(List<int> signature) =>
        bytes.length >= signature.length &&
        List.generate(
          signature.length,
          (i) => bytes[i] == signature[i],
        ).every((v) => v);
    final mime =
        starts([0xff, 0xd8, 0xff])
            ? 'image/jpeg'
            : starts([137, 80, 78, 71, 13, 10, 26, 10])
            ? 'image/png'
            : starts([71, 73, 70, 56, 55, 97]) ||
                starts([71, 73, 70, 56, 57, 97])
            ? 'image/gif'
            : starts([82, 73, 70, 70]) &&
                bytes.length >= 12 &&
                bytes[8] == 87 &&
                bytes[9] == 69 &&
                bytes[10] == 66 &&
                bytes[11] == 80
            ? 'image/webp'
            : null;
    if (mime == null) throw const FormatException('请选择 JPEG、PNG、WebP 或 GIF 图片');
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (descriptor.width * descriptor.height > maxImagePixels) {
        throw const FormatException('图片像素过大，请缩小后重试（最多 3200 万像素）');
      }
      codec = await descriptor.instantiateCodec(
        targetWidth: descriptor.width > 256 ? 256 : descriptor.width,
      );
      final frame = await codec.getNextFrame();
      frame.image.dispose();
    } catch (error) {
      if (error is FormatException) rethrow;
      throw const FormatException('图片无法解码，请重新选择');
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
    return mime;
  }

  /// 裁剪器统一接收静态 PNG，兼容 GIF 首帧并限制裁剪时的内存占用。
  static Future<Uint8List> avatarCropBytes(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final longest =
          descriptor.width > descriptor.height
              ? descriptor.width
              : descriptor.height;
      // 极小图片也要有足够的裁剪坐标精度，避免裁剪区域舍入为空。
      final ratio =
          longest > 2048
              ? 2048 / longest
              : longest < 64
              ? 64 / longest
              : 1.0;
      codec = await descriptor.instantiateCodec(
        targetWidth: (descriptor.width * ratio).round().clamp(1, 2048),
        targetHeight: (descriptor.height * ratio).round().clamp(1, 2048),
      );
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw const FormatException('无法准备头像裁剪');
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  static AttachmentDraft prepareTextFile(
    Uint8List bytes, {
    required String name,
  }) {
    if (bytes.length > Attachment.maxTextBytes) {
      throw const FormatException('文本附件最多支持 2 MB');
    }
    ReferenceFile.decodeText(bytes);
    final mime =
        ReferenceFile.isHtml(name)
            ? 'text/html'
            : RegExp(r'\.(md|markdown)$', caseSensitive: false).hasMatch(name)
            ? 'text/markdown'
            : 'text/plain';
    return AttachmentDraft(
      Attachment(
        id: const Uuid().v4(),
        purpose: AttachmentPurpose.messages,
        originalName: name,
        mimeType: mime,
        byteLength: bytes.length,
        createdAt: DateTime.now(),
      ),
      bytes,
    );
  }

  Future<void> save(AttachmentDraft draft) async {
    if (draft is ImageDraft && draft.workspacePath != null) {
      throw const FormatException('创作空间图片应保留路径引用，不能复制为附件');
    }
    await _validateFile(draft.attachment, draft.bytes);
    await store.save(draft);
  }

  Future<File> file(AttachmentPurpose purpose, String id) async {
    await read(purpose, id);
    return store.file(purpose, id);
  }

  Future<({Attachment attachment, Uint8List bytes})> read(
    AttachmentPurpose purpose,
    String id,
  ) async {
    final stored = await store.read(purpose, id);
    if (await _validateImage(stored.bytes) != stored.attachment.mimeType) {
      throw const FormatException('图片附件格式不匹配');
    }
    return stored;
  }

  Future<({Attachment attachment, Uint8List bytes})> readFile(String id) async {
    final stored = await store.read(AttachmentPurpose.messages, id);
    await _validateFile(stored.attachment, stored.bytes);
    return stored;
  }

  static Future<void> _validateFile(
    Attachment attachment,
    Uint8List bytes,
  ) async {
    if (attachment.isImage) {
      if (await _validateImage(bytes) != attachment.mimeType) {
        throw const FormatException('附件格式与图片不匹配');
      }
    } else {
      ReferenceFile.decodeText(bytes);
    }
  }
}
