import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'workspace_file_store.dart';

final workspaceFileTransferProvider = Provider(
  (ref) => WorkspaceFileTransfer(),
);

/// 只有用户通过系统选择器选中的外部文件会经过此入口，不供助手工具调用。
class WorkspaceFileTransfer {
  Future<({String name, Uint8List bytes})?> pick() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.any);
    if (result == null) return null;
    final selected = result.files.single;
    if (selected.size > WorkspaceFileStore.maxFileBytes) {
      throw const FormatException('单个上传文件最多 32 MB');
    }
    Uint8List? bytes = selected.bytes;
    if (bytes == null && selected.path != null) {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in File(selected.path!).openRead()) {
        if (builder.length + chunk.length > WorkspaceFileStore.maxFileBytes) {
          throw const FormatException('单个上传文件最多 32 MB');
        }
        builder.add(chunk);
      }
      bytes = builder.takeBytes();
    }
    if (bytes == null) throw const FileSystemException('无法读取所选文件');
    if (bytes.length > WorkspaceFileStore.maxFileBytes)
      throw const FormatException('单个上传文件最多 32 MB');
    return (name: selected.name, bytes: bytes);
  }

  Future<bool> save(
    String name,
    Uint8List bytes, {
    required Directory dataDirectory,
  }) async {
    final mobile = Platform.isAndroid || Platform.isIOS;
    final destination = await FilePicker.platform.saveFile(
      dialogTitle: '下载文件',
      fileName: name,
      type: FileType.any,
      bytes: mobile ? bytes : null,
    );
    if (destination == null) return false;
    if (!mobile) {
      final file = File(destination);
      final parent = await file.parent.resolveSymbolicLinks();
      final full = p.join(parent, p.basename(destination));
      final dataPath = await dataDirectory.resolveSymbolicLinks();
      if (p.equals(dataPath, full) || p.isWithin(dataPath, full)) {
        throw const FileSystemException('请下载到应用数据目录之外');
      }
      if (await FileSystemEntity.type(full, followLinks: false) ==
          FileSystemEntityType.link) {
        throw const FileSystemException('下载目标不能是符号链接');
      }
      await file.writeAsBytes(bytes, flush: true);
    }
    return true;
  }
}
