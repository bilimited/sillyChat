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
      supportedVersions: const {1, 2, 3, 4, 5, 6, 7, 8},
    );
    if (json == null) return AppSettings();
    final version = json['schemaVersion'] as int;
    if (version >= 7 && json['appearance'] is! Map<String, dynamic>) {
      throw const FormatException('外观设置缺失或格式无效');
    }
    return AppSettings.fromJson({
      ...json,
      if (version < 5) 'globalLorebookIds': <String>[],
      if (version < 6) 'activeUserCharacterId': null,
      if (version < 7) 'appearance': null,
      if (version < 8) 'favoriteModels': <Map<String, dynamic>>[],
    });
  }

  Future<void> save(AppSettings settings) =>
      store.write('settings', 'app', settings.toJson(), schemaVersion: 8);
}
