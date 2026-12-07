import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'entity_repository.dart';
import '../storage/json_file_store.dart';
import '../models/character.dart';

final characterRepositoryProvider = FutureProvider<CharacterRepository>((
  ref,
) async {
  return CharacterRepository(await ref.watch(jsonFileStoreProvider.future));
});

class CharacterRepository extends EntityRepository<Character> {
  CharacterRepository(JsonFileStore store) : super(store, 'characters');

  @override
  Future<Character?> get(String id) async =>
      id == builtInAssistant.id ? builtInAssistant : await super.get(id);

  @override
  Future<EntityCollection<Character>> list() async {
    final collection = await super.list();
    return EntityCollection([
      builtInAssistant,
      ...collection.items.where((character) => !character.isBuiltIn),
    ], collection.issues);
  }

  @override
  Future<void> save(Character entity) {
    if (entity.isBuiltIn) throw StateError('内置助手不能修改');
    return super.save(entity);
  }

  @override
  Future<void> delete(String id) {
    if (id == builtInAssistant.id) throw StateError('内置助手不能删除');
    return super.delete(id);
  }

  @override
  int get schemaVersion => 6;

  @override
  Set<int> get supportedVersions => const {1, 2, 3, 4, 5, 6};

  @override
  Character decode(Map<String, dynamic> json) =>
      switch (json['schemaVersion']) {
        1 => Character.fromLegacyJson(json),
        2 => Character.fromJson({
          ...json,
          'lorebookIds': <String>[],
          'toolPermissions': null,
          'usage': 'regular',
        }),
        3 => Character.fromJson({
          ...json,
          'toolPermissions': null,
          'usage': 'regular',
        }),
        4 => _decodeCurrent({...json, 'usage': 'regular'}),
        5 => _decodeCurrent(json),
        6 => _decodeCurrent(json),
        _ => throw FormatException('不支持的角色版本: ${json['schemaVersion']}'),
      };

  Character _decodeCurrent(Map<String, dynamic> json) {
    if ((json['schemaVersion'] as int) >= 5 &&
        json['kind'] == 'roleplay' &&
        json['usage'] is! String) {
      throw const FormatException('角色缺少用途');
    }
    if (json['kind'] == 'assistant' &&
        json['toolPermissions'] is! Map<String, dynamic>) {
      throw const FormatException('助手缺少工具授权配置');
    }
    if (json['kind'] == 'roleplay' && json.containsKey('toolPermissions')) {
      throw const FormatException('角色不能配置工具授权');
    }
    return Character.fromJson(json);
  }
}
