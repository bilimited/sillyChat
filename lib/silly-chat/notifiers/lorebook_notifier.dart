import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'entity_notifier.dart';
import '../repositories/entity_repository.dart';
import '../models/lorebook.dart';
import '../models/preset.dart';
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

  Future<LorebookEntry> createEntry(
    String bookId,
    String name, {
    String content = '',
    LorebookPosition? position,
    PromptRole role = PromptRole.system,
  }) async {
    final entry = LorebookEntry(
      id: const Uuid().v4(),
      name: name,
      content: content,
      role: role,
      position: position ?? SlotPosition('before_character'),
    );
    await changeEntity(
      bookId,
      (book) => book.copyWith(entries: [...book.entries, entry]),
    );
    return entry;
  }

  Future<void> saveEntry(String bookId, LorebookEntry entry) =>
      changeEntity(bookId, (book) {
        final entries = book.entries.toList();
        final index = entries.indexWhere((e) => e.id == entry.id);
        if (index < 0) throw StateError('世界书条目不存在: ${entry.id}');
        entries[index] = entry;
        return book.copyWith(entries: entries);
      });

  Future<void> deleteEntry(String bookId, String entryId) => changeEntity(
    bookId,
    (book) {
      if (!book.entries.any((e) => e.id == entryId)) {
        throw StateError('世界书条目不存在: $entryId');
      }
      return book.copyWith(entries: book.entries.where((e) => e.id != entryId));
    },
  );

  /// index 是移动后的最终位置。
  Future<void> moveEntry(String bookId, String entryId, int index) =>
      changeEntity(bookId, (book) {
        final entries = book.entries.toList();
        final oldIndex = entries.indexWhere((e) => e.id == entryId);
        if (oldIndex < 0) throw StateError('世界书条目不存在: $entryId');
        if (index < 0 || index >= entries.length)
          throw RangeError.index(index, entries);
        entries.insert(index, entries.removeAt(oldIndex));
        return book.copyWith(entries: entries);
      });
}
