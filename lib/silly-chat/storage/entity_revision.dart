import 'dart:convert';

import 'package:crypto/crypto.dart';

/// 实体版本取规范化 JSON 的哈希，与文件排版和写入顺序无关。
/// 读取时返回给调用方，写入时重新计算并比对，避免覆盖他人的修改。
String entityRevision(Map<String, dynamic> json) =>
    sha256.convert(utf8.encode(_canonical(json))).toString();

String _canonical(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    return '{${keys.map((key) => '${jsonEncode(key)}:${_canonical(value[key])}').join(',')}}';
  }
  if (value is List) {
    return '[${value.map(_canonical).join(',')}]';
  }
  return jsonEncode(value);
}
