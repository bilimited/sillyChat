import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// 文件操作与整包快照/提交共用的应用内队列，嵌套调用沿用当前操作。
class DataAccess {
  static final _instances = <String, DataAccess>{};
  static final _zoneKey = Object();
  static DataAccess forDirectory(Directory directory) => _instances.putIfAbsent(
    p.normalize(directory.absolute.path).toLowerCase(),
    DataAccess._,
  );
  DataAccess._();
  Future<void> _pending = Future.value();

  Future<T> run<T>(Future<T> Function() action) {
    if (Zone.current[_zoneKey] == this) return action();
    final result = _pending.then(
      (_) => runZoned(action, zoneValues: {_zoneKey: this}),
    );
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  static Directory backup(Directory data) =>
      Directory('${data.path}.transfer-backup');
  static Directory stage(Directory data) =>
      Directory('${data.path}.transfer-stage');

  /// 提交点为新目录改名成功；之前中断恢复旧目录，之后中断保留新目录。
  static Future<void> recover(Directory data) async {
    final previous = backup(data);
    if (await previous.exists()) {
      if (!await data.exists()) {
        await previous.rename(data.path);
      } else {
        await previous.delete(recursive: true);
      }
    }
    final temporary = stage(data);
    if (await temporary.exists()) await temporary.delete(recursive: true);
  }
}
