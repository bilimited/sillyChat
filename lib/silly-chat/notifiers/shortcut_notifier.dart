import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'entity_notifier.dart';
import '../repositories/entity_repository.dart';
import '../repositories/shortcut_repository.dart';
import '../models/shortcut.dart';

final shortcutsProvider =
    AsyncNotifierProvider<ShortcutNotifier, EntityCollection<Shortcut>>(
      ShortcutNotifier.new,
      retry: (_, __) => null,
    );

/// 菜单与管理页共用的展示顺序：先按 order，再按名称，损坏项不参与排序。
final sortedShortcutsProvider = Provider<AsyncValue<List<Shortcut>>>((ref) {
  return ref.watch(shortcutsProvider).whenData((collection) {
    final items = [...collection.items]..sort((a, b) {
      final byOrder = a.order.compareTo(b.order);
      return byOrder != 0 ? byOrder : a.name.compareTo(b.name);
    });
    return List<Shortcut>.unmodifiable(items);
  });
});

class ShortcutNotifier extends EntityNotifier<Shortcut> {
  @override
  Future<ShortcutRepository> get repository =>
      ref.watch(shortcutRepositoryProvider.future);

  /// 内容已在列表中时直接返回已有指令，避免重复添加。
  Future<Shortcut> add(String content) async {
    final text = content.trim();
    if (text.isEmpty) throw const FormatException('快捷指令内容不能为空');
    final current = await future;
    final existing =
        current.items.where((shortcut) => shortcut.content == text).firstOrNull;
    if (existing != null) return existing;
    final order = current.items.fold<int>(
      0,
      (max, shortcut) => shortcut.order > max ? shortcut.order : max,
    );
    final shortcut = Shortcut(
      id: const Uuid().v4(),
      content: text,
      order: order + 1,
    );
    await save(shortcut);
    return shortcut;
  }

  Future<void> updateContent(String id, String content) {
    final text = content.trim();
    if (text.isEmpty) throw const FormatException('快捷指令内容不能为空');
    return changeEntity(id, (shortcut) => shortcut.copyWith(content: text));
  }

  /// 按传入的 ID 顺序重排；与当前列表不一致说明期间被改动，要求调用方重试。
  Future<void> reorder(List<String> ids) => mutateEntities((repo) async {
    final items = (await repo.list()).items;
    final byId = {for (final shortcut in items) shortcut.id: shortcut};
    if (ids.length != byId.length || ids.any((id) => !byId.containsKey(id))) {
      throw StateError('快捷指令列表已变化，请重试');
    }
    for (var index = 0; index < ids.length; index++) {
      final shortcut = byId[ids[index]]!;
      if (shortcut.order == index) continue;
      await repo.save(shortcut.copyWith(order: index));
    }
  });

  /// 始终按最新顺序取下一个序号，删除后再添加也不会与现存项冲突。
  Future<void> deleteAndCompact(String id) => mutateEntities((repo) async {
    await repo.delete(id);
    final items =
        (await repo.list()).items.toList()
          ..sort((a, b) => a.order.compareTo(b.order));
    for (var index = 0; index < items.length; index++) {
      final shortcut = items[index];
      if (shortcut.order == index) continue;
      await repo.save(shortcut.copyWith(order: index));
    }
  });
}
