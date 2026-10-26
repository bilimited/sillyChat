import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/comfyui/workflow_binding.dart';
import '../models/comfy_workflow.dart';
import '../storage/json_file_store.dart';
import 'entity_repository.dart';

final builtinComfyWorkflowsProvider = FutureProvider<List<ComfyWorkflow>>((
  ref,
) async {
  final catalog = jsonDecode(
    await rootBundle.loadString(
      'lib/silly-chat/config/builtin_comfy_workflows.json',
    ),
  );
  if (catalog is! Map<String, dynamic> ||
      catalog['schemaVersion'] != 1 ||
      catalog['workflows'] is! List) {
    throw const FormatException('不支持的内置 ComfyUI 工作流目录版本');
  }
  final workflows =
      (catalog['workflows'] as List)
          .map((entry) => ComfyWorkflow.fromJson(entry as Map<String, dynamic>))
          .toList();
  if (workflows.map((entry) => entry.id).toSet().length != workflows.length ||
      workflows.any((entry) => !entry.isBuiltin)) {
    throw const FormatException('内置 ComfyUI 工作流 ID 无效或重复');
  }
  for (final workflow in workflows) {
    WorkflowBinding.validate(workflow);
  }
  return List.unmodifiable(workflows);
});

final comfyWorkflowRepositoryProvider = FutureProvider<ComfyWorkflowRepository>(
  (ref) async {
    return ComfyWorkflowRepository(
      await ref.watch(jsonFileStoreProvider.future),
      builtins: await ref.watch(builtinComfyWorkflowsProvider.future),
    );
  },
);

class ComfyWorkflowRepository extends EntityRepository<ComfyWorkflow> {
  ComfyWorkflowRepository(
    JsonFileStore store, {
    List<ComfyWorkflow> builtins = const [],
  }) : _builtins = List.unmodifiable(builtins),
       super(store, 'comfy_workflows');

  final List<ComfyWorkflow> _builtins;

  @override
  Future<ComfyWorkflow?> get(String id) async =>
      id.startsWith(ComfyWorkflow.builtinPrefix)
          ? _builtins.where((workflow) => workflow.id == id).firstOrNull
          : super.get(id);

  @override
  Future<EntityCollection<ComfyWorkflow>> list() async {
    final custom = await super.list();
    // 旧版落盘的内置副本不再参与读取，固定 ID 始终解析到随包定义。
    return EntityCollection([
      ..._builtins,
      ...custom.items.where((workflow) => !workflow.isBuiltin),
    ], custom.issues);
  }

  @override
  Future<void> save(ComfyWorkflow entity) async {
    if (entity.isBuiltin) throw const FormatException('内置工作流为只读预设');
    await super.save(entity);
  }

  @override
  Future<void> delete(String id) async {
    if (id.startsWith(ComfyWorkflow.builtinPrefix))
      throw const FormatException('内置工作流为只读预设');
    await super.delete(id);
  }

  @override
  int get schemaVersion => 2;
  @override
  Set<int> get supportedVersions => {1, 2};

  @override
  ComfyWorkflow decode(Map<String, dynamic> json) {
    // v1 明确迁移为未绑定草稿，下一次保存写入 v2；不推断节点语义。
    if (json['schemaVersion'] == 1)
      return ComfyWorkflow.fromJson({...json, 'bindings': <String, dynamic>{}});
    if (json['bindings'] is! Map<String, dynamic>)
      throw const FormatException('v2 工作流缺少 bindings 字典');
    return ComfyWorkflow.fromJson(json);
  }
}
