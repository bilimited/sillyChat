import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/attachment.dart';
import '../repositories/attachment_repository.dart';

final imageAttachmentPickerProvider = Provider(
  (ref) => ImageAttachmentPicker(),
);

class ImageAttachmentPicker {
  Future<List<ImageDraft>> pick(
    AttachmentPurpose purpose, {
    bool multiple = false,
  }) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', 'gif'],
      allowMultiple: multiple,
    );
    if (result == null) return [];
    if (result.files.length > AttachmentRepository.maxImagesPerMessage) {
      throw const FormatException('每条消息最多选择 8 张图片');
    }
    final drafts = <ImageDraft>[];
    for (final selected in result.files) {
      if (selected.size > AttachmentRepository.maxImageBytes) {
        throw const FormatException('每张图片不能超过 10 MB');
      }
      final file = selected.path == null ? null : File(selected.path!);
      if (file != null &&
          await file.length() > AttachmentRepository.maxImageBytes) {
        throw const FormatException('每张图片不能超过 10 MB');
      }
      final bytes = selected.bytes ?? await file?.readAsBytes();
      if (bytes == null) throw const FormatException('无法读取所选图片，请重新选择');
      drafts.add(
        await AttachmentRepository.prepareImage(
          bytes,
          name: selected.name,
          purpose: purpose,
        ),
      );
    }
    return drafts;
  }
}
