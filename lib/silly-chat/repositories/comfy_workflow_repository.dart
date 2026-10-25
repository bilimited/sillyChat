import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/comfy_workflow.dart';
import '../storage/json_file_store.dart';
import 'entity_repository.dart';

final comfyWorkflowRepositoryProvider = FutureProvider<ComfyWorkflowRepository>(
  (ref) async =>
      ComfyWorkflowRepository(await ref.watch(jsonFileStoreProvider.future)),
);

class ComfyWorkflowRepository extends EntityRepository<ComfyWorkflow> {
  ComfyWorkflowRepository(JsonFileStore store)
    : super(store, 'comfy_workflows');

  @override
  ComfyWorkflow decode(Map<String, dynamic> json) =>
      ComfyWorkflow.fromJson(json);
}
