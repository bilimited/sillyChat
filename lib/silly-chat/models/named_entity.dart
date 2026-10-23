/// 模块骨架的共同字段。业务字段由各模块在后续阶段补齐。
abstract class NamedEntity {
  const NamedEntity({required this.id, required this.name});

  final String id;
  final String name;

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

/// 引用列表保留顺序，拒绝空值和重复值，并与调用方的可变列表隔离。
List<String> immutableIds(Iterable<String> ids) {
  final result = List<String>.unmodifiable(ids);
  if (result.any((id) => id.trim().isEmpty) ||
      result.toSet().length != result.length) {
    throw const FormatException('引用 ID 不能为空或重复');
  }
  return result;
}
