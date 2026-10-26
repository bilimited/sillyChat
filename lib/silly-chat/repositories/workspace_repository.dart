import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/workspace_file.dart';
import '../storage/json_file_store.dart';
import '../storage/workspace_file_store.dart';

final workspaceRepositoryProvider = FutureProvider<WorkspaceRepository>((
  ref,
) async {
  return WorkspaceRepository(
    WorkspaceFileStore(await ref.watch(dataDirectoryProvider.future)),
  );
});

class WorkspaceRepository {
  WorkspaceRepository(this._store);
  final WorkspaceFileStore _store;
  static const maxTextBytes = 2 * 1024 * 1024;
  static const maxFileBytes = WorkspaceFileStore.maxFileBytes;

  Future<WorkspaceListing> list(String path, {void Function()? authorize}) =>
      _store.list(path, authorize: authorize);
  Future<WorkspaceFile> readFile(
    String path, {
    int? maxBytes,
    void Function()? authorize,
  }) => _store.read(
    path,
    maxBytes: maxBytes ?? maxFileBytes,
    authorize: authorize,
  );

  Future<WorkspaceDocument> readText(
    String path, {
    void Function()? authorize,
  }) async {
    final file = await _store.read(
      path,
      maxBytes: maxTextBytes,
      authorize: authorize,
    );
    String text;
    try {
      text = utf8.decode(file.bytes);
    } on FormatException {
      throw const FormatException('仅支持编辑 UTF-8 文本；此文件仍可下载');
    }
    if (RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]').hasMatch(text)) {
      throw const FormatException('此文件包含二进制内容，可下载后打开');
    }
    return WorkspaceDocument(text, file.revision);
  }

  Future<WorkspaceDocument> saveText(
    String path,
    String text, {
    String? expectedRevision,
    void Function()? authorize,
  }) async {
    final bytes = Uint8List.fromList(utf8.encode(text));
    if (bytes.length > maxTextBytes)
      throw const FormatException('文本编辑最多支持 2 MB');
    final revision = await _store.write(
      path,
      bytes,
      expectedRevision: expectedRevision,
      authorize: authorize,
    );
    return WorkspaceDocument(text, revision);
  }

  Future<void> upload(String path, Uint8List bytes) async {
    await _store.write(path, bytes);
  }

  Future<void> createDirectory(String path, {void Function()? authorize}) =>
      _store.createDirectory(path, authorize: authorize);
  Future<void> move(
    String source,
    String destination, {
    void Function()? authorize,
  }) => _store.move(source, destination, authorize: authorize);
  Future<void> delete(String path, {void Function()? authorize}) =>
      _store.delete(path, authorize: authorize);

  Future<WorkspaceBatchResult> paste(
    List<String> sources,
    String directory, {
    required bool cut,
  }) => _store.paste(sources, directory, cut: cut);

  Future<WorkspaceBatchResult> deleteMany(List<String> paths) =>
      _store.deleteMany(paths);
}
