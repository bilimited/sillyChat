import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/workspace_file.dart';
import '../models/workspace_path.dart';

/// 一个应用实例共用一个队列；目录移动、文件读写和删除不会互相穿插。
/// 仅支持应用内并发，不承诺与其他进程进行文件系统事务。
class WorkspaceFileStore {
  WorkspaceFileStore(Directory dataDirectory) : _dataDirectory = dataDirectory;

  final Directory _dataDirectory;
  late final Directory root;
  late final Directory _recovery;
  bool _initialized = false;
  Future<void> _pending = Future.value();
  static const maxFileBytes = 32 * 1024 * 1024;

  /// 使用各平台一致的文件名规则，拒绝 Windows 路径别名和特殊设备名。
  static String validatePath(String path) => WorkspacePath.validate(path);

  static String childPath(String parent, String name) {
    if (name.contains('/') || name == '.') {
      throw const FormatException('名称不能包含目录分隔符');
    }
    return validatePath(parent == '.' ? name : '$parent/$name');
  }

  Future<T> _serial<T>(
    Future<T> Function() action, {
    void Function()? authorize,
  }) {
    final result = _pending.then((_) async {
      authorize?.call();
      if (!_initialized) {
        await _dataDirectory.create(recursive: true);
        // 信任应用提供的数据目录，先解析 Android 等平台的系统路径别名。
        // workspace 和恢复区仍须是该真实目录下的普通目录。
        final base = await _dataDirectory.resolveSymbolicLinks();
        root = Directory(p.join(base, 'workspace'));
        _recovery = Directory(p.join(base, '.workspace-recovery'));
        _initialized = true;
      }
      await _ensureDirectory(root);
      await _ensureDirectory(_recovery);
      await _recover();
      authorize?.call();
      return action();
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> _ensureDirectory(Directory directory) async {
    var type = await FileSystemEntity.type(directory.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await directory.create(recursive: true);
      type = await FileSystemEntity.type(directory.path, followLinks: false);
    }
    if (type != FileSystemEntityType.directory ||
        !p.equals(
          await directory.resolveSymbolicLinks(),
          p.normalize(directory.absolute.path),
        )) {
      throw FileSystemException('创作空间目录不可为链接或重定向目录', directory.path);
    }
  }

  /// 检查每一级，包含不存在文件的父目录；不向调用方暴露任意 File 句柄。
  Future<String> _resolve(String path) async {
    validatePath(path);
    var current = root.absolute.path;
    if (path == '.') return current;
    final parts = path.split('/');
    for (var i = 0; i < parts.length; i++) {
      current = p.join(current, parts[i]);
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type == FileSystemEntityType.link) {
        throw const FileSystemException('不支持符号链接或重定向路径');
      }
      if (type == FileSystemEntityType.notFound) {
        if (i != parts.length - 1) {
          throw const FileSystemException('父目录不存在');
        }
      } else {
        final resolved =
            await (type == FileSystemEntityType.directory
                ? Directory(current).resolveSymbolicLinks()
                : File(current).resolveSymbolicLinks());
        if (!p.equals(resolved, p.normalize(current))) {
          throw const FileSystemException('不支持重定向路径');
        }
        if (i != parts.length - 1 && type != FileSystemEntityType.directory) {
          throw const FileSystemException('父路径不是目录');
        }
      }
    }
    return current;
  }

  Future<void> _internalFilesAreRegular() async {
    for (final name in [
      'operation.json',
      'operation.tmp',
      'content.tmp',
      'content.bak',
    ]) {
      final type = await FileSystemEntity.type(
        p.join(_recovery.path, name),
        followLinks: false,
      );
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.file) {
        throw const FileSystemException('文件恢复区包含不支持的项目');
      }
    }
  }

  File _internal(String name) => File(p.join(_recovery.path, name));

  Future<void> _clearRecovery() async {
    // 先移除操作标记；之后遗留的临时文件不会再被解释为待恢复操作。
    for (final name in [
      'operation.json',
      'operation.tmp',
      'content.tmp',
      'content.bak',
    ]) {
      final file = _internal(name);
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> _recover() async {
    await _internalFilesAreRegular();
    final marker = _internal('operation.json');
    if (await marker.exists()) {
      final json = jsonDecode(await marker.readAsString());
      if (json is! Map<String, dynamic> ||
          json['schemaVersion'] != 1 ||
          json['path'] is! String ||
          json['path'] == '.') {
        throw const FormatException('无法识别创作空间恢复记录，原文件已保留');
      }
      final target = File(await _resolve(json['path'] as String));
      final type = await FileSystemEntity.type(target.path, followLinks: false);
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.file) {
        throw const FileSystemException('待恢复文件的路径已被占用');
      }
      if (type == FileSystemEntityType.notFound &&
          await _internal('content.bak').exists()) {
        await _internal('content.bak').rename(target.path);
      }
    }
    await _clearRecovery();
  }

  Future<WorkspaceListing> list(String path, {void Function()? authorize}) =>
      _serial(() async {
        final directory = Directory(await _resolve(path));
        final entries = <WorkspaceEntry>[];
        final issues = <String>[];
        await for (final entity in directory.list(followLinks: false)) {
          final name = p.basename(entity.path);
          try {
            final child = childPath(path, name);
            final full = await _resolve(child);
            final stat = await FileStat.stat(full);
            if (stat.type != FileSystemEntityType.file &&
                stat.type != FileSystemEntityType.directory) {
              throw const FileSystemException('不是普通文件或目录');
            }
            entries.add(
              WorkspaceEntry(
                path: child,
                isDirectory: stat.type == FileSystemEntityType.directory,
                size: stat.size,
                modified: stat.modified,
              ),
            );
          } catch (_) {
            issues.add('$name：无法读取或不支持的路径，原文件已保留');
          }
        }
        entries.sort(
          (a, b) =>
              a.isDirectory != b.isDirectory
                  ? (a.isDirectory ? -1 : 1)
                  : a.name.compareTo(b.name),
        );
        authorize?.call();
        return WorkspaceListing(entries, issues);
      }, authorize: authorize);

  Future<WorkspaceFile> _read(String full, int maxBytes) async {
    final file = File(full);
    if (await FileSystemEntity.type(full, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FileSystemException('文件不存在或不是普通文件');
    }
    if (await file.length() > maxBytes)
      throw const FormatException('文件过大，无法读取');
    // 限制流的实际读取量，外部程序并发追加也不会无限占用内存。
    final builder = BytesBuilder(copy: false);
    await for (final bytes in file.openRead()) {
      if (builder.length + bytes.length > maxBytes)
        throw const FormatException('文件过大，无法读取');
      builder.add(bytes);
    }
    final bytes = builder.takeBytes();
    return WorkspaceFile(bytes, sha256.convert(bytes).toString());
  }

  Future<WorkspaceFile> read(
    String path, {
    int maxBytes = maxFileBytes,
    void Function()? authorize,
  }) => _serial(() async {
    final file = await _read(await _resolve(path), maxBytes);
    authorize?.call();
    return file;
  }, authorize: authorize);

  Future<String> write(
    String path,
    Uint8List bytes, {
    String? expectedRevision,
    void Function()? authorize,
  }) {
    if (bytes.length > maxFileBytes)
      throw const FormatException('单个文件最多 32 MB');
    final snapshot = Uint8List.fromList(bytes);
    return _serial(
      () => _write(
        path,
        snapshot,
        expectedRevision: expectedRevision,
        authorize: authorize,
      ),
      authorize: authorize,
    );
  }

  Future<String> _write(
    String path,
    Uint8List snapshot, {
    String? expectedRevision,
    void Function()? authorize,
  }) async {
    if (path == '.') throw const FormatException('不能覆盖创作空间根目录');
    final full = await _resolve(path);
    final type = await FileSystemEntity.type(full, followLinks: false);
    if (expectedRevision == null) {
      if (type != FileSystemEntityType.notFound) {
        throw const WorkspaceConflict('同名文件或目录已存在，请使用其他名称');
      }
    } else {
      if (type != FileSystemEntityType.file ||
          (await _read(full, maxFileBytes)).revision != expectedRevision) {
        throw const WorkspaceConflict();
      }
    }
    final temporary = _internal('content.tmp');
    await temporary.writeAsBytes(snapshot, flush: true);
    final marker = _internal('operation.tmp');
    await marker.writeAsString(
      jsonEncode({'schemaVersion': 1, 'path': path}),
      flush: true,
    );
    await marker.rename(_internal('operation.json').path);
    try {
      authorize?.call();
      if (type == FileSystemEntityType.file)
        await File(full).rename(_internal('content.bak').path);
      await temporary.rename(full);
    } catch (_) {
      await _recover();
      rethrow;
    }
    await _clearRecovery();
    return sha256.convert(snapshot).toString();
  }

  // 先校验整棵树，不能因内部链接而复制/删除到创作空间外。
  Future<List<({String path, bool directory})>> _tree(String path) async {
    if (path == '.') throw const FormatException('不能对根目录执行批量操作');
    final entries = <({String path, bool directory})>[];
    final pending = [path];
    while (pending.isNotEmpty) {
      final current = pending.removeLast();
      final full = await _resolve(current);
      final type = await FileSystemEntity.type(full, followLinks: false);
      if (type == FileSystemEntityType.directory) {
        entries.add((path: current, directory: true));
        await for (final child in Directory(full).list(followLinks: false)) {
          pending.add(childPath(current, p.basename(child.path)));
        }
      } else if (type == FileSystemEntityType.file) {
        entries.add((path: current, directory: false));
      } else {
        throw FileSystemException('文件不存在或不是普通文件/目录', current);
      }
    }
    return entries;
  }

  Future<void> _removeTree(String path) async {
    final entries = await _tree(path);
    for (final entry in entries.reversed) {
      final full = await _resolve(entry.path);
      if (entry.directory) {
        await Directory(full).delete();
      } else {
        await File(full).delete();
      }
    }
  }

  Future<String> _pasteDestination(
    String source,
    String directory,
    bool folder,
  ) async {
    final name = source.split('/').last;
    final extension = folder ? '' : p.posix.extension(name);
    final stem = name.substring(0, name.length - extension.length);
    var candidate = childPath(directory, name);
    var index = 1;
    while (await FileSystemEntity.type(
          await _resolve(candidate),
          followLinks: false,
        ) !=
        FileSystemEntityType.notFound) {
      final suffix = index == 1 ? '副本' : '副本 $index';
      candidate = childPath(directory, '$stem ($suffix)$extension');
      index++;
    }
    return candidate;
  }

  Future<WorkspaceBatchResult> paste(
    List<String> sources,
    String directory, {
    required bool cut,
  }) {
    final snapshot = List<String>.of(sources);
    return _serial(() async {
      final target = await _resolve(directory);
      if (await FileSystemEntity.type(target, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw const FileSystemException('粘贴目标不是目录');
      }
      final completed = <String>[];
      final failures = <String, String>{};
      for (final source in snapshot.toSet()) {
        try {
          final entries = await _tree(source);
          final from = await _resolve(source);
          if (p.equals(from, target) || p.isWithin(from, target)) {
            throw const FormatException('不能将文件夹粘贴到自身或子文件夹中');
          }
          if (cut && p.equals(p.dirname(from), target)) {
            completed.add(source);
            continue;
          }
          final destination = await _pasteDestination(
            source,
            directory,
            entries.first.directory,
          );
          final to = await _resolve(destination);
          if (cut) {
            if (entries.first.directory) {
              await Directory(from).rename(to);
            } else {
              await File(from).rename(to);
            }
          } else {
            // 文件逐个可靠写入；本项失败时移除其尚未完成的副本，原文件不变。
            try {
              for (final entry in entries) {
                final child =
                    '${destination}${entry.path.substring(source.length)}';
                if (entry.directory) {
                  await Directory(await _resolve(child)).create();
                } else {
                  final file = await _read(
                    await _resolve(entry.path),
                    maxFileBytes,
                  );
                  await _write(child, file.bytes);
                }
              }
            } catch (error) {
              await _recover();
              if (await FileSystemEntity.type(to, followLinks: false) !=
                  FileSystemEntityType.notFound) {
                try {
                  await _removeTree(destination);
                } catch (cleanupError) {
                  throw FileSystemException(
                    '复制失败：$error；未完成副本清理失败：$cleanupError',
                    destination,
                  );
                }
              }
              rethrow;
            }
          }
          completed.add(source);
        } catch (error) {
          failures[source] = '$error';
        }
      }
      return WorkspaceBatchResult(completed, failures);
    });
  }

  Future<WorkspaceBatchResult> deleteMany(List<String> paths) {
    final snapshot = List<String>.of(paths);
    return _serial(() async {
      final completed = <String>[];
      final failures = <String, String>{};
      for (final path in snapshot.toSet()) {
        try {
          await _removeTree(path);
          completed.add(path);
        } catch (error) {
          failures[path] = '$error';
        }
      }
      return WorkspaceBatchResult(completed, failures);
    });
  }

  Future<void> createDirectory(String path, {void Function()? authorize}) =>
      _serial(() async {
        final full = await _resolve(path);
        if (await FileSystemEntity.type(full, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw const WorkspaceConflict('同名文件或目录已存在');
        }
        authorize?.call();
        await Directory(full).create();
      }, authorize: authorize);

  Future<void> move(
    String source,
    String destination, {
    void Function()? authorize,
  }) => _serial(() async {
    if (source == '.' || destination == '.')
      throw const FormatException('不能移动或覆盖根目录');
    final from = await _resolve(source);
    final to = await _resolve(destination);
    final type = await FileSystemEntity.type(from, followLinks: false);
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.directory) {
      throw const FileSystemException('要移动的文件或目录不存在');
    }
    if (from == to) return;
    if (p.isWithin(from, to)) throw const FormatException('不能将目录移入自身');
    if (!p.equals(from, to) &&
        await FileSystemEntity.type(to, followLinks: false) !=
            FileSystemEntityType.notFound) {
      throw const WorkspaceConflict('目标路径已存在，请使用其他名称');
    }
    authorize?.call();
    if (type == FileSystemEntityType.directory) {
      await Directory(from).rename(to);
    } else if (type == FileSystemEntityType.file) {
      await File(from).rename(to);
    } else {
      throw const FileSystemException('要移动的文件或目录不存在');
    }
  }, authorize: authorize);

  Future<void> delete(String path, {void Function()? authorize}) =>
      _serial(() async {
        if (path == '.') throw const FormatException('不能删除创作空间根目录');
        final full = await _resolve(path);
        final type = await FileSystemEntity.type(full, followLinks: false);
        if (type == FileSystemEntityType.directory) {
          if (!await Directory(full).list(followLinks: false).isEmpty) {
            throw const FileSystemException('只能删除空目录，请先移出或删除其中的文件');
          }
          authorize?.call();
          await Directory(full).delete();
        } else if (type == FileSystemEntityType.file) {
          authorize?.call();
          await File(full).delete();
        } else {
          throw const FileSystemException('文件或目录不存在');
        }
      }, authorize: authorize);
}
