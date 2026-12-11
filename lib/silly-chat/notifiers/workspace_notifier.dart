import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/workspace_file.dart';
import '../repositories/workspace_repository.dart';
import '../storage/workspace_file_store.dart';

/// 唯一可修改状态入口。目录内容按需派生，编辑草稿保留在页面中。
final workspaceProvider = NotifierProvider<WorkspaceNotifier, int>(
  WorkspaceNotifier.new,
);

final workspaceDirectoryProvider = FutureProvider.autoDispose
    .family<WorkspaceListing, String>((ref, path) {
      ref.watch(workspaceProvider);
      return ref
          .watch(workspaceRepositoryProvider.future)
          .then((repository) => repository.list(path));
    });

final workspaceFileProvider = FutureProvider.autoDispose
    .family<WorkspaceFile, String>((ref, path) {
      ref.watch(workspaceProvider);
      return ref
          .watch(workspaceRepositoryProvider.future)
          .then((repository) => repository.readFile(path));
    });

class WorkspaceNotifier extends Notifier<int> {
  /// 剪贴板只影响操作入口，不改变目录内容，因此单独通知，
  /// 免得复制/剪切把整棵文件树重新读一遍造成闪烁。
  final ValueNotifier<WorkspaceClipboard?> _clipboard =
      ValueNotifier<WorkspaceClipboard?>(null);
  ValueListenable<WorkspaceClipboard?> get clipboardListenable => _clipboard;
  WorkspaceClipboard? get clipboard => _clipboard.value;

  @override
  int build() {
    ref.onDispose(_clipboard.dispose);
    return 0;
  }

  void refresh() => state++;

  Future<T> _change<T>(Future<T> Function(WorkspaceRepository) action) async {
    final repository = await ref.read(workspaceRepositoryProvider.future);
    final result = await action(repository);
    if (ref.mounted) state++;
    return result;
  }

  Future<WorkspaceDocument> readText(String path) async =>
      (await ref.read(workspaceRepositoryProvider.future)).readText(path);

  Future<WorkspaceFile> readFile(String path) async =>
      (await ref.read(workspaceRepositoryProvider.future)).readFile(path);

  Future<WorkspaceDocument> saveText(
    String path,
    String text, {
    String? expectedRevision,
    void Function()? authorize,
  }) => _change(
    (repository) => repository.saveText(
      path,
      text,
      expectedRevision: expectedRevision,
      authorize: authorize,
    ),
  );

  Future<void> upload(String path, Uint8List bytes) =>
      _change((repository) => repository.upload(path, bytes));
  Future<void> createDirectory(String path, {void Function()? authorize}) =>
      _change(
        (repository) => repository.createDirectory(path, authorize: authorize),
      );
  Future<void> move(
    String source,
    String destination, {
    void Function()? authorize,
  }) => _change(
    (repository) => repository.move(source, destination, authorize: authorize),
  );
  Future<void> delete(String path, {void Function()? authorize}) =>
      _change((repository) => repository.delete(path, authorize: authorize));

  void copy(Iterable<String> paths, {bool cut = false}) {
    final selected = paths.toSet().toList();
    if (selected.isEmpty) return;
    for (final path in selected) {
      WorkspaceFileStore.validatePath(path);
      if (path == '.') throw const FormatException('不能复制或剪切根目录');
    }
    _clipboard.value = WorkspaceClipboard(selected, cut: cut);
  }

  Future<WorkspaceBatchResult> paste(String directory) async {
    final snapshot = _clipboard.value;
    if (snapshot == null) throw const FormatException('剪贴板为空');
    return _change((repository) async {
      final result = await repository.paste(
        snapshot.paths,
        directory,
        cut: snapshot.cut,
      );
      if (ref.mounted &&
          snapshot.cut &&
          identical(_clipboard.value, snapshot)) {
        final remaining =
            snapshot.paths
                .where((path) => !result.completed.contains(path))
                .toList();
        _clipboard.value =
            remaining.isEmpty ? null : WorkspaceClipboard(remaining, cut: true);
      }
      return result;
    });
  }

  Future<WorkspaceBatchResult> deleteMany(List<String> paths) =>
      _change((repository) => repository.deleteMany(paths));
}
