import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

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
    if (Platform.isAndroid || Platform.isIOS) {
      final picker = ImagePicker();
      final selected =
          multiple
              ? await picker.pickMultiImage()
              : [
                if (await picker.pickImage(source: ImageSource.gallery)
                    case final image?)
                  image,
              ];
      if (selected.length > AttachmentRepository.maxImagesPerMessage) {
        throw const FormatException('每条消息最多选择 8 张图片');
      }
      final drafts = <ImageDraft>[];
      for (final image in selected) {
        if (await image.length() > AttachmentRepository.maxImageBytes) {
          throw const FormatException('每张图片不能超过 10 MB');
        }
        drafts.add(
          await AttachmentRepository.prepareImage(
            await image.readAsBytes(),
            name: image.name,
            purpose: purpose,
          ),
        );
      }
      return drafts;
    }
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
