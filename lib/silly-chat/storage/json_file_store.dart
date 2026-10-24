import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 新版专用目录；也可在测试中通过 provider override 指向临时目录。
final dataDirectoryProvider = FutureProvider<Directory>((ref) async {
  final documents = await getApplicationDocumentsDirectory();
  return Directory(p.join(documents.path, 'SillyChatNext', 'data'));
});

final jsonFileStoreProvider = FutureProvider<JsonFileStore>((ref) async {
  return JsonFileStore(await ref.watch(dataDirectoryProvider.future));
});

final cacheDirectoryProvider = FutureProvider<Directory>(
  (ref) async => Directory(
    p.join((await getTemporaryDirectory()).path, 'SillyChatNext', 'cache'),
  ),
);
final cacheFileStoreProvider = FutureProvider<JsonFileStore>(
  (ref) async => JsonFileStore(await ref.watch(cacheDirectoryProvider.future)),
);

/// 一个应用作用域共用一个实例，按相对路径串行读写。
class JsonFileStore {
  JsonFileStore(this.directory);

  final Directory directory;
  final _pending = <String, Future<void>>{};
  static final _segment = RegExp(r'^[a-zA-Z0-9_-]+$');

  static void validateSegment(String value) {
    if (!_segment.hasMatch(value)) {
      throw ArgumentError.value(value, 'path segment', '只允许字母、数字、下划线和连字符');
    }
  }

  String _key(String collection, String id) {
    validateSegment(collection);
    validateSegment(id);
    return p.join(collection, '$id.json');
  }

  Future<T> _serial<T>(String key, Future<T> Function() action) {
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

  /// 替换中断后优先保留已提交文件，否则恢复上一份备份。
  Future<void> _recover(File file) async {
    final backup = File('${file.path}.bak');
    if (!await file.exists() && await backup.exists()) {
      await backup.rename(file.path);
    }
  }

  Future<Map<String, dynamic>?> read(
    String collection,
    String id, {
    Set<int> supportedVersions = const {1},
  }) {
    final key = _key(collection, id);
    return _serial(key, () async {
      final file = File(p.join(directory.path, key));
      await _recover(file);
      if (!await file.exists()) return null;
      final value = jsonDecode(await file.readAsString());
      if (value is! Map<String, dynamic> ||
          value['schemaVersion'] is! int ||
          !supportedVersions.contains(value['schemaVersion'])) {
        throw FormatException('无效文件或不支持的 schemaVersion: $key');
      }
      return value;
    });
  }

  Future<void> write(
    String collection,
    String id,
    Map<String, dynamic> data, {
    int schemaVersion = 1,
  }) {
    final key = _key(collection, id);
    // 在排队前编码，保存调用时的快照，且编码失败不会碰原文件。
    final contents = const JsonEncoder.withIndent(
      '  ',
    ).convert({...data, 'schemaVersion': schemaVersion});
    return _serial(key, () async {
      final file = File(p.join(directory.path, key));
      await file.parent.create(recursive: true);
      await _recover(file);
      final temporary = File('${file.path}.tmp');
      final backup = File('${file.path}.bak');
      await temporary.writeAsString(contents, flush: true);
      if (await backup.exists()) await backup.delete();
      if (await file.exists()) await file.rename(backup.path);
      try {
        await temporary.rename(file.path);
      } catch (_) {
        await _recover(file);
        rethrow;
      }
    });
  }

  Future<void> delete(String collection, String id) {
    final key = _key(collection, id);
    return _serial(key, () async {
      final file = File(p.join(directory.path, key));
      // 先移除恢复文件，避免删除后又被恢复。
      for (final suffix in ['.bak', '.tmp', '']) {
        final candidate = File('${file.path}$suffix');
        if (await candidate.exists()) await candidate.delete();
      }
    });
  }

  /// 只读取文件元数据，用于检查派生索引；不读取或解析业务正文。
  Future<String?> fingerprint(String collection, String id) {
    final key = _key(collection, id);
    return _serial(key, () async {
      final file = File(p.join(directory.path, key));
      await _recover(file);
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.notFound) return null;
      if (stat.type != FileSystemEntityType.file) {
        throw FileSystemException('不是普通文件', file.path);
      }
      return '${stat.size}:${stat.modified.microsecondsSinceEpoch}:${stat.changed.microsecondsSinceEpoch}';
    });
  }

  /// 仅用于损坏文件的诊断：不校验业务版本，不据此恢复或保存实体。
  Future<({Map<String, dynamic>? data, DateTime? modifiedAt})> inspect(
    String collection,
    String id,
  ) {
    final key = _key(collection, id);
    return _serial(key, () async {
      final file = File(p.join(directory.path, key));
      await _recover(file);
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.notFound) {
        return (data: null, modifiedAt: null);
      }
      Map<String, dynamic>? data;
      try {
        final value = jsonDecode(await file.readAsString());
        if (value is Map<String, dynamic>) data = value;
      } on FormatException {
        // JSON 本身损坏时仍展示可读取的文件时间。
      }
      return (data: data, modifiedAt: stat.modified.toUtc());
    });
  }

  Future<List<String>> ids(String collection) async {
    validateSegment(collection);
    final folder = Directory(p.join(directory.path, collection));
    if (!await folder.exists()) return [];
    final ids = <String>{};
    await for (final entry in folder.list(followLinks: false)) {
      if (entry is! File) continue;
      final filename = p.basename(entry.path);
      // 备份文件也参与发现，以便崩溃后恢复缺失的正式文件。
      final match = RegExp(
        r'^([a-zA-Z0-9_-]+)\.json(?:\.bak)?$',
      ).firstMatch(filename);
      if (match != null) ids.add(match.group(1)!);
    }
    return ids.toList()..sort();
  }
}
