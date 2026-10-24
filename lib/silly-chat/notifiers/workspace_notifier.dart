import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/workspace_file.dart';
import '../repositories/workspace_repository.dart';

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
  @override
  int build() => 0;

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
}
