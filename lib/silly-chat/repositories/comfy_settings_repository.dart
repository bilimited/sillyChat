import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/comfy_settings.dart';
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
      supportedVersions: const {1},
    );
    return json == null ? ComfySettings() : ComfySettings.fromJson(json);
  }

  Future<void> save(ComfySettings settings) =>
      store.write('settings', 'comfyui', settings.toJson(), schemaVersion: 1);
}
