import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'entity_repository.dart';
import '../storage/json_file_store.dart';
import '../models/conversation.dart';
import '../models/message.dart';
import '../notifiers/character_notifier.dart';
import '../notifiers/settings_notifier.dart';

final conversationRepositoryProvider = FutureProvider<ConversationRepository>((
  ref,
) async {
  final store = await ref.watch(jsonFileStoreProvider.future);
  final cache = await ref.watch(cacheFileStoreProvider.future);
  await ref.read(charactersProvider.future);
  final settings = await ref.read(settingsProvider.future);
  return ConversationRepository(
    store,
    cacheStore: cache,
    legacyUserCharacterId: settings.activeUserCharacterId,
  );
});

/// 索引错误与损坏会话分别报告，索引错误不表示会话正文保存失败。
class ConversationCatalog extends EntityCollection<ConversationSummary> {
  ConversationCatalog(super.items, [super.issues, this.indexError]);
  final Object? indexError;
}

/// 仅在正文提交成功而索引提交失败时抛出。
class ConversationIndexException implements Exception {
  const ConversationIndexException(this.cause);
  final Object cause;
  @override
  String toString() => '会话已保存，但摘要索引更新失败：$cause';
}

class ConversationIssueDetails {
  const ConversationIssueDetails({
    this.createdAt,
    this.updatedAt,
    this.fileModifiedAt,
    this.userCharacterId,
  });

  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? fileModifiedAt;
  final String? userCharacterId;
}

class ConversationRepository extends EntityRepository<Conversation> {
  ConversationRepository(
    JsonFileStore store, {
    required this.cacheStore,
    this.legacyUserCharacterId,
  }) : super(store, 'conversations');

  final JsonFileStore cacheStore;
  final String? legacyUserCharacterId;
  Future<void> _pending = Future.value();
  ConversationCatalog? _catalog;
  Map<String, String> _fingerprints = {};

  Future<ConversationIssueDetails> inspectIssue(String id) async {
    final details = await store.inspect(collection, id);
    DateTime? date(String key) {
      final value = details.data?[key];
      return value is String ? DateTime.tryParse(value)?.toUtc() : null;
    }

    return ConversationIssueDetails(
      createdAt: date('createdAt'),
      updatedAt: date('updatedAt'),
      fileModifiedAt: details.modifiedAt,
      userCharacterId:
          details.data?['userCharacterId'] is String
              ? details.data!['userCharacterId'] as String
              : null,
    );
  }

  @override
  int get schemaVersion => 13;
  @override
  Set<int> get supportedVersions => const {6, 7, 8, 9, 10, 11, 12, 13};
  @override
  Conversation decode(Map<String, dynamic> json) {
    if ((json['schemaVersion'] as int) < 9 && json['mode'] == 'group') {
      throw const FormatException('旧版群聊会话没有独立群聊引用，需要明确转换，原文件已保留');
    }
    if (json['schemaVersion'] == 6 || json['schemaVersion'] == 7) {
      json = {
        ...json,
        'nodes': {
          for (final entry in (json['nodes'] as Map<String, dynamic>).entries)
            entry.key: _upgradeMessage(entry.value as Map<String, dynamic>),
        },
      };
    }
    if ((json['schemaVersion'] as int) < 12) {
      final nodes = (json['nodes'] as Map<String, dynamic>);
      final userIds = <String>{
        for (final node in nodes.values)
          if (node['sender']['type'] == 'user' &&
              node['sender']['userId'] != UserSender.selfId)
            node['sender']['userId'] as String,
      };
      if (userIds.length > 1) {
        throw const FormatException('旧会话包含多个用户身份，无法自动转换，原文件已保留');
      }
      final userId = userIds.singleOrNull ?? legacyUserCharacterId;
      if (userId == null) {
        throw const FormatException('旧会话缺少用户身份，无法自动转换，原文件已保留');
      }
      json = {
        ...json,
        'userCharacterId': userId,
        'nodes': {
          for (final entry in nodes.entries)
            entry.key: {
              ...entry.value as Map<String, dynamic>,
              if (entry.value['sender']['type'] == 'user')
                'sender': {'type': 'user', 'userId': userId},
            },
        },
      };
    }
    return Conversation.fromJson(json);
  }

  // 首次读取旧版本时将明确转换结果落盘，后续切换身份不会重新归属。
  @override
  Future<Conversation?> get(String id) => _serial(() => _read(id));

  Future<Conversation?> _read(String id) async {
    final json = await store.read(
      collection,
      id,
      supportedVersions: supportedVersions,
    );
    if (json == null) return null;
    final entity = decode(json);
    if (entity.id != id) throw FormatException('文件名与实体 ID 不一致: $id');
    if (json['schemaVersion'] != schemaVersion) await super.save(entity);
    return entity;
  }

  Map<String, dynamic> _upgradeMessage(Map<String, dynamic> json) {
    final text = json['content'] as String;
    final ids = (json['attachmentIds'] as List? ?? const []).cast<String>();
    return {
      ...json,
      'parts': [
        if (text.isNotEmpty) {'type': 'text', 'text': text},
        for (final id in ids) {'type': 'image', 'attachmentId': id},
      ],
    };
  }

  // 不同会话共用索引，整个“读取/修改摘要—保存”必须串行。
  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  ConversationCatalog _sorted(
    Iterable<ConversationSummary> items,
    Iterable<EntityLoadIssue> issues, [
    Object? error,
  ]) {
    final sorted =
        items.toList()..sort((a, b) {
          final time = b.updatedAt.compareTo(a.updatedAt);
          return time != 0 ? time : a.id.compareTo(b.id);
        });
    return ConversationCatalog(sorted, issues, error);
  }

  Future<Map<String, String>> _inventory() async {
    final result = <String, String>{};
    for (final id in await store.ids(collection)) {
      final stamp = await store.fingerprint(collection, id);
      if (stamp != null) result[id] = stamp;
    }
    return result;
  }

  Future<void> _writeIndex({bool dirty = false}) =>
      cacheStore.write('indexes', 'conversations', {
        'conversationSchemaVersion': schemaVersion,
        'dirty': dirty,
        'fingerprints': _fingerprints,
        'items': _catalog!.items.map((item) => item.toJson()).toList(),
        'issues': [
          for (final issue in _catalog!.issues)
            {'id': issue.id, 'error': issue.error.toString()},
        ],
      });

  Future<ConversationCatalog> _load() async {
    if (_catalog != null) return _catalog!;
    Object? indexError;
    try {
      final json = await cacheStore.read('indexes', 'conversations');
      if (json != null) {
        if (json['dirty'] is! bool) throw const FormatException('无效摘要索引');
        if (json['dirty'] == false &&
            json['conversationSchemaVersion'] == schemaVersion) {
          final stamps = (json['fingerprints'] as Map).cast<String, String>();
          final items =
              (json['items'] as List)
                  .map(
                    (item) => ConversationSummary.fromJson(
                      item as Map<String, dynamic>,
                    ),
                  )
                  .toList();
          final issues =
              (json['issues'] as List)
                  .map(
                    (item) => EntityLoadIssue(
                      item['id'] as String,
                      FormatException(item['error'] as String),
                      StackTrace.empty,
                    ),
                  )
                  .toList();
          final ids = [
            ...items.map((item) => item.id),
            ...issues.map((issue) => issue.id),
          ];
          if (ids.toSet().length != ids.length ||
              ids.length != stamps.length ||
              ids.any((id) => !stamps.containsKey(id))) {
            throw const FormatException('摘要索引条目不一致');
          }
          final actual = await _inventory();
          if (actual.length == stamps.length &&
              actual.entries.every(
                (entry) => stamps[entry.key] == entry.value,
              )) {
            _fingerprints = actual;
            return _catalog = _sorted(items, issues);
          }
        }
      }
    } catch (error) {
      // 缓存损坏或版本未知时明确报告，同时从正文恢复列表。
      indexError = error;
    }
    return _rebuild(indexError);
  }

  Future<ConversationCatalog> _rebuild([Object? indexError]) async {
    final items = <ConversationSummary>[];
    final issues = <EntityLoadIssue>[];
    final stamps = <String, String>{};
    for (final id in await store.ids(collection)) {
      try {
        final conversation = await _read(id);
        if (conversation != null)
          items.add(ConversationSummary.fromConversation(conversation));
      } catch (error, stackTrace) {
        issues.add(EntityLoadIssue(id, error, stackTrace));
      }
      final stamp = await store.fingerprint(collection, id);
      if (stamp != null) stamps[id] = stamp;
    }
    _fingerprints = stamps;
    _catalog = _sorted(items, issues, indexError);
    try {
      await _writeIndex();
    } catch (error) {
      _catalog = _sorted(items, issues, error);
    }
    return _catalog!;
  }

  /// 正常加载读取单个摘要文件及元数据；缓存失效或显式修复时扫描正文。
  Future<ConversationCatalog> listSummaries({bool rebuild = false}) =>
      _serial(() => rebuild ? _rebuild() : _load());

  Future<void> _mutate(
    String id,
    Future<void> Function() write,
    Conversation? next,
  ) => _serial(() async {
    JsonFileStore.validateSegment(id);
    await _load();
    // 先落盘中断标记；若缓存无法写入，至少移除旧索引，防止重启误信旧摘要。
    try {
      await _writeIndex(dirty: true);
    } catch (_) {
      await cacheStore.delete('indexes', 'conversations');
    }
    try {
      await write();
    } catch (_) {
      _catalog = null; // 保留 dirty 标记，下次从实际正文恢复。
      rethrow;
    }
    final items = _catalog!.items.where((item) => item.id != id).toList();
    if (next != null) items.add(ConversationSummary.fromConversation(next));
    _catalog = _sorted(
      items,
      _catalog!.issues.where((issue) => issue.id != id),
    );
    try {
      final stamp = await store.fingerprint(collection, id);
      if (stamp == null) {
        _fingerprints.remove(id);
      } else {
        _fingerprints[id] = stamp;
      }
      await _writeIndex();
    } catch (error) {
      _catalog = _sorted(_catalog!.items, _catalog!.issues, error);
      throw ConversationIndexException(error);
    }
  });

  @override
  Future<void> save(Conversation entity) {
    if (isSideChatId(entity.id)) throw StateError('侧边聊天不能写入会话文件');
    return _mutate(entity.id, () => super.save(entity), entity);
  }

  @override
  Future<void> delete(String id) => _mutate(id, () => super.delete(id), null);
}
