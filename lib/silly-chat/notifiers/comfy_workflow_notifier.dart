import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/comfy_workflow.dart';
import '../repositories/comfy_workflow_repository.dart';
import '../repositories/entity_repository.dart';
import 'entity_notifier.dart';

final comfyWorkflowsProvider = AsyncNotifierProvider<
  ComfyWorkflowNotifier,
  EntityCollection<ComfyWorkflow>
>(ComfyWorkflowNotifier.new, retry: (_, __) => null);

final comfyWorkflowsByTypeProvider = Provider.family<
  AsyncValue<EntityCollection<ComfyWorkflow>>,
  ComfyWorkflowType
>(
  (ref, type) => ref
      .watch(comfyWorkflowsProvider)
      .whenData(
        (collection) => EntityCollection(
          collection.items.where((item) => item.type == type),
          collection.issues,
        ),
      ),
);

class ComfyWorkflowNotifier extends EntityNotifier<ComfyWorkflow> {
  @override
  Future<ComfyWorkflowRepository> get repository =>
      ref.watch(comfyWorkflowRepositoryProvider.future);

  Future<ComfyWorkflow> create(
    String name, {
    required ComfyWorkflowType type,
    required Map<String, dynamic> workflow,
  }) async {
    final entity = ComfyWorkflow(
      id: const Uuid().v4(),
      name: name,
      type: type,
      workflow: workflow,
    );
    await save(entity);
    return entity;
  }
}
