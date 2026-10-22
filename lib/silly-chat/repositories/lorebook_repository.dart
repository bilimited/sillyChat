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
  Lorebook decode(Map<String, dynamic> json) => Lorebook.fromJson(json);
}
