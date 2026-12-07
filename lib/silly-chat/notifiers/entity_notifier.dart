import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../repositories/entity_repository.dart';
import '../models/named_entity.dart';
import '../storage/entity_revision.dart';

/// 模块唯一的列表状态。写入成功后刷新；失败保留已有状态并向调用方抛出。
abstract class EntityNotifier<T extends NamedEntity>
    extends AsyncNotifier<EntityCollection<T>> {
  Future<EntityRepository<T>> get repository;
  late Future<EntityRepository<T>> _repository;
  Future<void> _pending = Future<void>.value();

  @override
  Future<EntityCollection<T>> build() async {
    _repository = repository;
    return (await _repository).list();
  }

  /// 子类的复合操作也必须进入此队列；action 内不要再次调用 save/delete。
  Future<void> mutateEntities(
    Future<void> Function(EntityRepository<T>) action, {
    bool recover = false,
  }) {
    final result = _pending.then((_) async {
      // 防止初始化的旧快照覆盖刚完成的修改。
      try {
        await future;
      } catch (_) {
        if (!recover) rethrow;
      }
      final repo = await _repository;
      await action(repo);
      final snapshot = await repo.list();
      if (ref.mounted) state = AsyncData(snapshot);
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  /// 在修改队列内校验，避免校验和保存之间插入其他实体修改。
  Future<void> validateEntity(T entity) async {}

  Future<void> save(T entity) => mutateEntities((repo) async {
    await validateEntity(entity);
    await repo.save(entity);
  });

  /// 在模块修改队列内读取最新实体，避免连续条目编辑互相覆盖。
  Future<void> changeEntity(String id, T Function(T) change) =>
      mutateEntities((repo) async {
        final current = await repo.get(id);
        if (current == null) throw StateError('实体不存在: $id');
        final next = change(current);
        if (next.id != id) throw ArgumentError('不能修改实体 ID');
        await validateEntity(next);
        await repo.save(next);
      });
  Future<void> delete(String id) => mutateEntities((repo) => repo.delete(id));

  /// 修改必须携带读取时拿到的版本；比对和保存都在同一队列内完成，
  /// 因此用户与工具同时修改时，后提交的一方会得到冲突而不是静默覆盖。
  Future<void> updateIfRevision(
    String id,
    String expectedRevision,
    T Function(T) change,
  ) => mutateEntities((repo) async {
    final current = await repo.get(id);
    if (current == null) throw EntityMissing(id);
    final revision = entityRevision(current.toJson());
    if (revision != expectedRevision) {
      throw EntityConflict(id, revision);
    }
    final next = change(current);
    if (next.id != id) throw ArgumentError('不能修改实体 ID');
    await validateEntity(next);
    await repo.save(next);
  });

  Future<void> deleteIfRevision(String id, String expectedRevision) =>
      mutateEntities((repo) async {
        final current = await repo.get(id);
        if (current == null) throw EntityMissing(id);
        final revision = entityRevision(current.toJson());
        if (revision != expectedRevision) {
          throw EntityConflict(id, revision);
        }
        await repo.delete(id);
      });

  Future<void> reload() => mutateEntities((_) async {}, recover: true);
}
