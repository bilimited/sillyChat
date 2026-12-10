import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_settings.dart';
import '../models/appearance_settings.dart';
import '../api/api_config.dart';
import '../repositories/settings_repository.dart';

final settingsProvider = AsyncNotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
  retry: (_, __) => null,
);

class SettingsNotifier extends AsyncNotifier<AppSettings> {
  late Future<SettingsRepository> _repository;
  Future<void> _pending = Future<void>.value();

  @override
  Future<AppSettings> build() async {
    _repository = ref.watch(settingsRepositoryProvider.future);
    return (await _repository).load();
  }

  Future<void> _change(AppSettings Function(AppSettings) change) {
    final result = _pending.then((_) async {
      final settings = change(await future);
      await (await _repository).save(settings);
      if (ref.mounted) state = AsyncData(settings);
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> setThemeMode(AppThemeMode mode) =>
      _change((settings) => settings.copyWith(themeMode: mode));

  Future<void> setAppearance(AppThemeMode mode, AppearanceSettings appearance) {
    appearance.validate();
    return _change(
      (settings) => settings.copyWith(themeMode: mode, appearance: appearance),
    );
  }

  /// 用户角色的存在性由 CharacterNotifier 在同一个角色修改队列中校验。
  Future<void> setActiveUserCharacter(String id) =>
      _change((settings) => settings.copyWith(activeUserCharacterId: id));

  Future<void> setGlobalLorebookIds(Iterable<String> ids) {
    final snapshot = List<String>.of(ids);
    return _change(
      (settings) => settings.copyWith(globalLorebookIds: snapshot),
    );
  }

  Future<void> setModel(ModelPurpose purpose, ModelRef? model) => _change(
    (settings) => switch (purpose) {
      ModelPurpose.chat => settings.copyWith(
        defaultModel: model,
        clearDefaultModel: model == null,
      ),
      ModelPurpose.quick => settings.copyWith(
        quickModel: model,
        clearQuickModel: model == null,
      ),
    },
  );
  Future<void> setNetwork(ApiNetworkOptions network) {
    network.validate();
    return _change((settings) => settings.copyWith(network: network));
  }

  /// 收藏列表是全局一份，顺序即展示顺序；再次点击取消收藏。
  Future<void> toggleFavorite(ModelRef model) => _change((settings) {
    final next = settings.favoriteModels.toList();
    if (!next.remove(model)) next.add(model);
    return settings.copyWith(favoriteModels: next);
  });
}
