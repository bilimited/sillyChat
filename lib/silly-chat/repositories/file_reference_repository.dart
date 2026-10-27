import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/attachment.dart';
import '../models/file_reference.dart';
import '../models/workspace_file.dart';
import 'attachment_repository.dart';
import 'workspace_repository.dart';

final fileReferenceRepositoryProvider = Provider(
  (ref) => FileReferenceRepository(ref),
);

/// 引用只负责读取和分类；不复制工作空间文件，不持有可修改的业务状态。
class FileReferenceRepository {
  FileReferenceRepository(this.ref);
  final Ref ref;

  Future<ReferenceFile> read(String value) async {
    final reference = FileReference.parse(value);
    final path = reference.workspacePath;
    late final String name;
    late final ReferenceFileKind kind;
    late final List<int> content;
    if (path != null) {
      name = reference.name;
      kind =
          isWorkspaceImagePath(path)
              ? ReferenceFileKind.image
              : ReferenceFile.isHtml(path)
              ? ReferenceFileKind.html
              : ReferenceFileKind.text;
      final repository = await ref.read(workspaceRepositoryProvider.future);
      content =
          (await repository.readFile(
            path,
            maxBytes:
                kind == ReferenceFileKind.image
                    ? Attachment.maxImageBytes
                    : WorkspaceRepository.maxTextBytes,
          )).bytes;
    } else {
      final stored = await (await ref.read(
        attachmentRepositoryProvider.future,
      )).readFile(value);
      name = stored.attachment.originalName;
      content = stored.bytes;
      kind =
          stored.attachment.isImage
              ? ReferenceFileKind.image
              : stored.attachment.mimeType == 'text/html'
              ? ReferenceFileKind.html
              : ReferenceFileKind.text;
    }
    return ReferenceFile(
      reference: reference,
      name: name,
      bytes: content is Uint8List ? content : Uint8List.fromList(content),
      kind: kind,
      text:
          kind == ReferenceFileKind.image
              ? null
              : ReferenceFile.decodeText(content),
    );
  }
}
