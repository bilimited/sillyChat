import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/comfy_settings.dart';
import '../repositories/comfy_settings_repository.dart';

final comfySettingsProvider =
    AsyncNotifierProvider<ComfySettingsNotifier, ComfySettings>(
      ComfySettingsNotifier.new,
      retry: (_, __) => null,
    );

class ComfySettingsNotifier extends AsyncNotifier<ComfySettings> {
  late Future<ComfySettingsRepository> _repository;
  Future<void> _pending = Future<void>.value();

  @override
  Future<ComfySettings> build() async {
    _repository = ref.watch(comfySettingsRepositoryProvider.future);
    return (await _repository).load();
  }

  Future<void> setBaseUrl(String baseUrl) =>
      _update((current) => current.copyWith(baseUrl: baseUrl));

  Future<void> save(ComfySettings settings) => _update((_) => settings);

  Future<void> _update(ComfySettings Function(ComfySettings) update) {
    final result = _pending.then((_) async {
      final current = await future; // 读取失败时禁止用默认配置覆盖原文件。
      final settings = update(current);
      await (await _repository).save(settings);
      if (ref.mounted) state = AsyncData(settings);
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }
}
