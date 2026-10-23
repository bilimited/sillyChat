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
      supportedVersions: const {1, 2, 3, 4, 5, 6},
    );
    if (json == null) return AppSettings();
    final version = json['schemaVersion'] as int;
    return AppSettings.fromJson({
      ...json,
      if (version < 5) 'globalLorebookIds': <String>[],
      if (version < 6) 'activeUserCharacterId': null,
    });
  }

  Future<void> save(AppSettings settings) =>
      store.write('settings', 'app', settings.toJson(), schemaVersion: 6);
}
