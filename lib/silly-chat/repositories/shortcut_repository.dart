import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'entity_repository.dart';
import '../storage/json_file_store.dart';
import '../models/shortcut.dart';

final shortcutRepositoryProvider = FutureProvider<ShortcutRepository>((
  ref,
) async {
  return ShortcutRepository(await ref.watch(jsonFileStoreProvider.future));
});

class ShortcutRepository extends EntityRepository<Shortcut> {
  ShortcutRepository(JsonFileStore store) : super(store, 'shortcuts');

  @override
  Shortcut decode(Map<String, dynamic> json) => Shortcut.fromJson(json);
}
