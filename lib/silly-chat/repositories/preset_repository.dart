import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'entity_repository.dart';
import '../storage/json_file_store.dart';
import '../models/preset.dart';
import '../models/character.dart';

final presetRepositoryProvider = FutureProvider<PresetRepository>((ref) async {
  return PresetRepository(await ref.watch(jsonFileStoreProvider.future));
});

/// 只读取两个固定预设；未编辑时使用内置内容，不扫描历史自定义文件。
class PresetRepository {
  PresetRepository(this.store);
  final JsonFileStore store;

  Future<Preset> get(CharacterKind kind) async {
    final defaults = Preset.builtIn(kind);
    final json = await store.read(
      'presets',
      defaults.id,
      supportedVersions: const {1, 2, 3},
    );
    if (json == null) return defaults;
    // v2 只有文本和历史条目；不猜测已编辑预设中的世界书插槽位置。
    if (json['schemaVersion'] == 2 &&
        (json['entries'] as List).any(
          (entry) => !{'text', 'history'}.contains(entry['type']),
        )) {
      throw const FormatException('不支持的 v2 预设条目类型');
    }
    final preset =
        json['schemaVersion'] == 1
            ? Preset.fromLegacyJson(json)
            : Preset.fromJson(json);
    if (preset.id != defaults.id) throw const FormatException('文件名与预设 ID 不一致');
    return preset.copyWith(name: defaults.name);
  }

  Future<EntityCollection<Preset>> list() async {
    final items = <Preset>[];
    final issues = <EntityLoadIssue>[];
    for (final kind in CharacterKind.values) {
      try {
        items.add(await get(kind));
      } catch (error, stack) {
        issues.add(EntityLoadIssue(Preset.builtIn(kind).id, error, stack));
      }
    }
    return EntityCollection(items, issues);
  }

  Future<void> save(Preset preset) {
    final kind =
        CharacterKind.values
            .where((kind) => Preset.builtIn(kind).id == preset.id)
            .firstOrNull;
    if (kind == null) throw const FormatException('只能保存两个内置预设');
    return store.write(
      'presets',
      preset.id,
      preset.copyWith(name: Preset.builtIn(kind).name).toJson(),
      schemaVersion: 3,
    );
  }
}
