import 'dart:typed_data';

bool isWorkspaceImagePath(String path) => RegExp(
  r'\.(png|jpe?g|gif|webp|bmp|wbmp)$',
  caseSensitive: false,
).hasMatch(path);

class WorkspaceEntry {
  const WorkspaceEntry({
    required this.path,
    required this.isDirectory,
    required this.size,
    required this.modified,
  });

  final String path;
  final bool isDirectory;
  final int size;
  final DateTime modified;
  String get name => path.split('/').last;
}

class WorkspaceListing {
  WorkspaceListing(Iterable<WorkspaceEntry> entries, Iterable<String> issues)
    : entries = List.unmodifiable(entries),
      issues = List.unmodifiable(issues);

  final List<WorkspaceEntry> entries;
  final List<String> issues;
}

class WorkspaceFile {
  const WorkspaceFile(this.bytes, this.revision);
  final Uint8List bytes;
  final String revision;
}

class WorkspaceDocument {
  const WorkspaceDocument(this.text, this.revision);
  final String text;
  final String revision;
}

/// 应用内文件剪贴板只保存相对路径；剪切在粘贴时才执行移动。
class WorkspaceClipboard {
  WorkspaceClipboard(Iterable<String> paths, {required this.cut})
    : paths = List.unmodifiable(paths);

  final List<String> paths;
  final bool cut;
}

/// 批量操作逐项提交，失败不会被当作成功，也不承诺多文件事务。
class WorkspaceBatchResult {
  WorkspaceBatchResult(Iterable<String> completed, Map<String, String> failures)
    : completed = List.unmodifiable(completed),
      failures = Map.unmodifiable(failures);

  final List<String> completed;
  final Map<String, String> failures;
}

class WorkspaceConflict implements Exception {
  const WorkspaceConflict([this.message = '文件已被修改、移动或删除，请重新读取后再保存']);
  final String message;
  @override
  String toString() => message;
}
