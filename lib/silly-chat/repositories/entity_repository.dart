import '../storage/json_file_store.dart';
import '../models/named_entity.dart';

class EntityLoadIssue {
  const EntityLoadIssue(this.id, this.error, this.stackTrace);

  final String id;
  final Object error;
  final StackTrace stackTrace;
}

/// 损坏实体单独报告，调用方仍能展示其余有效数据。
class EntityCollection<T extends NamedEntity> {
  EntityCollection(
    Iterable<T> items, [
    Iterable<EntityLoadIssue> issues = const [],
  ]) : items = List.unmodifiable(items),
       issues = List.unmodifiable(issues);

  final List<T> items;
  final List<EntityLoadIssue> issues;
}

/// 只复用当前五个列表模块相同的文件操作，不维护第二份业务缓存。
abstract class EntityRepository<T extends NamedEntity> {
  EntityRepository(this.store, this.collection);

  final JsonFileStore store;
  final String collection;

  int get schemaVersion => 1;
  Set<int> get supportedVersions => {schemaVersion};

  T decode(Map<String, dynamic> json);

  Future<T?> get(String id) async {
    final json = await store.read(
      collection,
      id,
      supportedVersions: supportedVersions,
    );
    if (json == null) return null;
    final entity = decode(json);
    if (entity.id != id) throw FormatException('文件名与实体 ID 不一致: $id');
    return entity;
  }

  Future<EntityCollection<T>> list() async {
    final items = <T>[];
    final issues = <EntityLoadIssue>[];
    for (final id in await store.ids(collection)) {
      try {
        final entity = await get(id);
        if (entity != null) items.add(entity);
      } catch (error, stackTrace) {
        issues.add(EntityLoadIssue(id, error, stackTrace));
      }
    }
    return EntityCollection(items, issues);
  }

  Future<void> save(T entity) => store.write(
    collection,
    entity.id,
    entity.toJson(),
    schemaVersion: schemaVersion,
  );
  Future<void> delete(String id) => store.delete(collection, id);
}
