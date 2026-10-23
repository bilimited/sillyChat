import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'entity_repository.dart';
import '../storage/json_file_store.dart';
import '../models/lorebook.dart';

final lorebookRepositoryProvider = FutureProvider<LorebookRepository>((
  ref,
) async {
  return LorebookRepository(await ref.watch(jsonFileStoreProvider.future));
});

class LorebookRepository extends EntityRepository<Lorebook> {
  LorebookRepository(JsonFileStore store) : super(store, 'lorebooks');

  @override
  int get schemaVersion => 2;
  @override
  Set<int> get supportedVersions => const {1, 2};

  @override
  Lorebook decode(Map<String, dynamic> json) {
    if (json['schemaVersion'] == 1) {
      if (json.keys.any(
        (key) => !{'schemaVersion', 'id', 'name'}.contains(key),
      )) {
        throw const FormatException('不支持的 v1 世界书字段');
      }
      return Lorebook.fromJson({...json, 'entries': <dynamic>[]});
    }
    return Lorebook.fromJson(json);
  }
}
