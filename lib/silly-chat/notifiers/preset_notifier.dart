import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../repositories/entity_repository.dart';
import '../models/preset.dart';
import '../models/character.dart';
import '../repositories/preset_repository.dart';

final presetsProvider =
    AsyncNotifierProvider<PresetNotifier, EntityCollection<Preset>>(
      PresetNotifier.new,
      retry: (_, __) => null,
    );

class PresetNotifier extends AsyncNotifier<EntityCollection<Preset>> {
  late Future<PresetRepository> _repository;
  Future<void> _pending = Future.value();

  @override
  Future<EntityCollection<Preset>> build() async {
    _repository = ref.watch(presetRepositoryProvider.future);
    return (await _repository).list();
  }

  Future<void> _change(Future<void> Function(PresetRepository) action) {
    final result = _pending.then((_) async {
      // 重置也可恢复读取失败的预设；初始化快照不能覆盖随后完成的保存。
      try {
        await future;
      } catch (_) {}
      final repository = await _repository;
      await action(repository);
      final snapshot = await repository.list();
      if (ref.mounted) state = AsyncData(snapshot);
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> save(Preset preset) =>
      _change((repository) => repository.save(preset));
  Future<void> reset(CharacterKind kind) => save(Preset.builtIn(kind));
  Future<void> reload() => _change((_) async {});

  Future<Preset> resolve(CharacterKind kind) async {
    final id = Preset.builtIn(kind).id;
    final snapshot = await future;
    for (final issue in snapshot.issues) {
      if (issue.id == id) throw StateError('预设无法读取，请在设置中重置：${issue.error}');
    }
    return snapshot.items.where((preset) => preset.id == id).firstOrNull ??
        (throw StateError('预设无法读取，请在设置中重置'));
  }
}
