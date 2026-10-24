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

class WorkspaceConflict implements Exception {
  const WorkspaceConflict([this.message = '文件已被修改、移动或删除，请重新读取后再保存']);
  final String message;
  @override
  String toString() => message;
}
