import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/comfy_settings.dart';
import '../models/comfy_workflow.dart';
import '../storage/json_file_store.dart';

final comfySettingsRepositoryProvider = FutureProvider<ComfySettingsRepository>(
  (ref) async =>
      ComfySettingsRepository(await ref.watch(jsonFileStoreProvider.future)),
);

class ComfySettingsRepository {
  ComfySettingsRepository(this.store);
  final JsonFileStore store;

  Future<ComfySettings> load() async {
    final json = await store.read(
      'settings',
      'comfyui',
      supportedVersions: const {1, 2, 3},
    );
    return json == null
        ? ComfySettings()
        : ComfySettings.fromJson({
          ...json,
          if (json['schemaVersion'] == 1)
            'maxImagePixels': ComfySettings.defaultMaxImagePixels,
          if (json['schemaVersion'] != 3) ...{
            'textToImageWorkflowId': ComfyWorkflow.defaultTextToImageId,
            'imageToImageWorkflowId': ComfyWorkflow.defaultImageToImageId,
          },
        });
  }

  Future<void> save(ComfySettings settings) =>
      store.write('settings', 'comfyui', settings.toJson(), schemaVersion: 3);
}
