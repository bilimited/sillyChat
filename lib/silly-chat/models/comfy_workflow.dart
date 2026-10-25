import 'dart:convert';

import 'named_entity.dart';

enum ComfyWorkflowType {
  textToImage('文生图'),
  imageToImage('图生图');

  const ComfyWorkflowType(this.label);
  final String label;
}

class ComfyWorkflow extends NamedEntity {
  ComfyWorkflow({
    required super.id,
    required super.name,
    required this.type,
    required Map<String, dynamic> workflow,
  }) : workflow = _freeze(workflow) as Map<String, dynamic> {
    if (id.trim().isEmpty || name.trim().isEmpty) {
      throw const FormatException('工作流 ID 和名称不能为空');
    }
    validateWorkflow(this.workflow);
  }

  final ComfyWorkflowType type;
  final Map<String, dynamic> workflow;

  /// 只检查 API 导出格式；节点是否存在及输入是否可执行由后端验证。
  static void validateWorkflow(Map<String, dynamic> workflow) {
    if (workflow.isEmpty) throw const FormatException('工作流至少需要一个节点');
    for (final entry in workflow.entries) {
      final node = entry.value;
      if (entry.key.trim().isEmpty ||
          node is! Map<String, dynamic> ||
          node['class_type'] is! String ||
          (node['class_type'] as String).trim().isEmpty ||
          node['inputs'] is! Map<String, dynamic>) {
        throw const FormatException(
          '请使用 ComfyUI 的 API 导出 JSON，每个节点需包含 class_type 和 inputs',
        );
      }
    }
    // 同时拒绝 NaN、Infinity 等无法持久化的值。
    jsonEncode(workflow);
  }

  factory ComfyWorkflow.fromJson(Map<String, dynamic> json) => ComfyWorkflow(
    id: json['id'] as String,
    name: json['name'] as String,
    type: ComfyWorkflowType.values.byName(json['type'] as String),
    workflow: json['workflow'] as Map<String, dynamic>,
  );

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'type': type.name,
    'workflow': workflow,
  };

  ComfyWorkflow copyWith({
    String? name,
    ComfyWorkflowType? type,
    Map<String, dynamic>? workflow,
  }) => ComfyWorkflow(
    id: id,
    name: name ?? this.name,
    type: type ?? this.type,
    workflow: workflow ?? this.workflow,
  );
}

dynamic _freeze(dynamic value) => switch (value) {
  Map<String, dynamic>() => Map<String, dynamic>.unmodifiable(
    value.map((key, value) => MapEntry(key, _freeze(value))),
  ),
  List() => List<dynamic>.unmodifiable(value.map(_freeze)),
  null || String() || num() || bool() => value,
  _ => throw const FormatException('工作流必须是有效的 JSON'),
};
