import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'entity_notifier.dart';
import '../repositories/entity_repository.dart';
import '../models/lorebook.dart';
import '../repositories/lorebook_repository.dart';

final lorebooksProvider =
    AsyncNotifierProvider<LorebookNotifier, EntityCollection<Lorebook>>(
      LorebookNotifier.new,
      retry: (_, __) => null,
    );

class LorebookNotifier extends EntityNotifier<Lorebook> {
  @override
  Future<LorebookRepository> get repository =>
      ref.watch(lorebookRepositoryProvider.future);

  Future<Lorebook> create(String name) async {
    final lorebook = Lorebook(id: const Uuid().v4(), name: name);
    await save(lorebook);
    return lorebook;
  }
}
