import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_example/silly-chat/models/attachment.dart';
import 'package:flutter_example/silly-chat/repositories/attachment_repository.dart';
import 'package:flutter_example/silly-chat/widgets/image_attachment_picker.dart';

Uint8List get testPng => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

Future<ImageDraft> testImage([
  AttachmentPurpose purpose = AttachmentPurpose.messages,
]) => AttachmentRepository.prepareImage(
  testPng,
  name: 'photo.jpg',
  purpose: purpose,
);

class TestImagePicker extends ImageAttachmentPicker {
  TestImagePicker(this.images);
  final List<ImageDraft> images;

  @override
  Future<List<ImageDraft>> pick(
    AttachmentPurpose purpose, {
    bool multiple = false,
  }) async => images;
}
