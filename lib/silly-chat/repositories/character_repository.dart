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
  int get schemaVersion => 3;

  @override
  Set<int> get supportedVersions => const {1, 2, 3};

  @override
  Character decode(Map<String, dynamic> json) =>
      switch (json['schemaVersion']) {
        1 => Character.fromLegacyJson(json),
        2 => Character.fromJson({...json, 'lorebookIds': <String>[]}),
        3 => Character.fromJson(json),
        _ => throw FormatException('不支持的角色版本: ${json['schemaVersion']}'),
      };
}
