import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/attachment.dart';
import 'json_file_store.dart';

/// 图片文件不可变。先提交二进制文件，再以元数据作为附件提交标记。
/// 多文件中断可能留下孤立图片，但不会发布指向尚未写完图片的元数据。
class AttachmentFileStore {
  AttachmentFileStore(Directory dataDirectory)
    : directory = Directory(p.join(dataDirectory.path, 'attachments')) {
    _metadata = JsonFileStore(directory);
  }

  final Directory directory;
  late final JsonFileStore _metadata;
  final _pending = <String, Future<void>>{};

  Future<T> _serial<T>(
    AttachmentPurpose purpose,
    String id,
    Future<T> Function() action,
  ) {
    JsonFileStore.validateSegment(id);
    final key = '${purpose.name}/$id';
    final result = (_pending[key] ?? Future<void>.value()).then(
      (_) => action(),
    );
    final settled = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    _pending[key] = settled;
    settled.then((_) {
      if (identical(_pending[key], settled)) _pending.remove(key);
    });
    return result;
  }

  File _file(Attachment attachment) => File(
    p.join(directory.path, attachment.purpose.name, attachment.filename),
  );

  Future<Attachment> _read(AttachmentPurpose purpose, String id) async {
    final json = await _metadata.read(purpose.name, id);
    if (json == null) throw const FormatException('图片附件不存在');
    final attachment = Attachment.fromJson(json);
    if (attachment.id != id || attachment.purpose != purpose) {
      throw const FormatException('图片附件 ID 或分类不匹配');
    }
    if (await _file(attachment).length() != attachment.byteLength) {
      throw const FormatException('图片附件不完整');
    }
    return attachment;
  }

  Future<File> file(AttachmentPurpose purpose, String id) =>
      _serial(purpose, id, () async => _file(await _read(purpose, id)));

  Future<({Attachment attachment, Uint8List bytes})> read(
    AttachmentPurpose purpose,
    String id,
  ) => _serial(purpose, id, () async {
    final attachment = await _read(purpose, id);
    return (
      attachment: attachment,
      bytes: await _file(attachment).readAsBytes(),
    );
  });

  Future<void> save(ImageDraft draft) =>
      _serial(draft.attachment.purpose, draft.attachment.id, () async {
        final attachment = draft.attachment;
        final existing = await _metadata.read(
          attachment.purpose.name,
          attachment.id,
        );
        if (existing != null) {
          final previous = Attachment.fromJson(existing);
          if (previous.id != attachment.id ||
              previous.purpose != attachment.purpose ||
              previous.mimeType != attachment.mimeType ||
              previous.byteLength != attachment.byteLength ||
              previous.originalName != attachment.originalName ||
              previous.createdAt != attachment.createdAt) {
            throw const FormatException('附件 ID 冲突，原文件已保留');
          }
        }
        final file = _file(attachment);
        await file.parent.create(recursive: true);
        if (await file.exists()) {
          // 保存业务引用失败后允许用同一份草稿重试，但禁止覆盖既有图片。
          if (!listEquals(await file.readAsBytes(), draft.bytes)) {
            throw const FormatException('附件 ID 冲突，原文件已保留');
          }
        } else {
          final temporary = File('${file.path}.tmp');
          await temporary.writeAsBytes(draft.bytes, flush: true);
          await temporary.rename(file.path);
        }
        await _metadata.write(
          attachment.purpose.name,
          attachment.id,
          attachment.toJson(),
        );
      });
}
