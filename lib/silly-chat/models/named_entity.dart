/// 模块骨架的共同字段。业务字段由各模块在后续阶段补齐。
abstract class NamedEntity {
  const NamedEntity({required this.id, required this.name});

  final String id;
  final String name;

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}
