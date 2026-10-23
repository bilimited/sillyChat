import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../storage/json_file_store.dart';
import '../models/app_settings.dart';

final settingsRepositoryProvider = FutureProvider<SettingsRepository>((
  ref,
) async {
  return SettingsRepository(await ref.watch(jsonFileStoreProvider.future));
});

class SettingsRepository {
  SettingsRepository(this.store);

  final JsonFileStore store;

  Future<AppSettings> load() async {
    final json = await store.read(
      'settings',
      'app',
      supportedVersions: const {1, 2, 3, 4, 5},
    );
    if (json == null) return AppSettings();
    return AppSettings.fromJson(
      json['schemaVersion'] == 5
          ? json
          : {...json, 'globalLorebookIds': <String>[]},
    );
  }

  Future<void> save(AppSettings settings) =>
      store.write('settings', 'app', settings.toJson(), schemaVersion: 5);
}
