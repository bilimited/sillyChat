import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../api/model_descriptor.dart';
import '../api/api.dart' show AccountBalance, BalanceEntry;
import '../models/provider_profile.dart';
import '../storage/credential_store.dart';
import '../storage/json_file_store.dart';
import 'entity_repository.dart';

final builtinProvidersProvider = FutureProvider<List<ProviderProfile>>((
  ref,
) async {
  final json =
      jsonDecode(
            await rootBundle.loadString(
              'lib/silly-chat/config/builtin_providers.json',
            ),
          )
          as Map<String, dynamic>;
  if (json['schemaVersion'] != 1) throw const FormatException('不支持的预装服务商目录版本');
  final profiles =
      (json['providers'] as List)
          .map(
            (entry) => ProviderProfile.fromJson(
              entry as Map<String, dynamic>,
              builtin: true,
            ),
          )
          .toList();
  if (profiles.map((profile) => profile.id).toSet().length != profiles.length ||
      profiles.any((profile) => !profile.id.startsWith('builtin_')))
    throw const FormatException('预装服务商 ID 无效或重复');
  return List.unmodifiable(profiles);
});

final providerRepositoryProvider = FutureProvider<ProviderProfileRepository>(
  (ref) async => ProviderProfileRepository(
    await ref.watch(jsonFileStoreProvider.future),
    builtins: await ref.watch(builtinProvidersProvider.future),
    cache: await ref.watch(cacheFileStoreProvider.future),
  ),
);

class ProviderProfileRepository extends EntityRepository<ProviderProfile> {
  ProviderProfileRepository(
    JsonFileStore store, {
    List<ProviderProfile> builtins = const [],
    this.cache,
  }) : _builtins = {for (final profile in builtins) profile.id: profile},
       super(store, 'providers');
  final Map<String, ProviderProfile> _builtins;
  final JsonFileStore? cache;
  @override
  int get schemaVersion => 2;
  @override
  Set<int> get supportedVersions => const {1, 2};
  @override
  ProviderProfile decode(Map<String, dynamic> json) {
    if (json['schemaVersion'] == 1)
      throw const FormatException('旧服务商占位实体没有地址和协议，请重新配置；原文件已保留');
    return ProviderProfile.fromJson(json);
  }

  @override
  Future<ProviderProfile?> get(String id) async =>
      _builtins[id] ?? await super.get(id);
  @override
  Future<EntityCollection<ProviderProfile>> list() async {
    final items = <ProviderProfile>[..._builtins.values];
    final issues = <EntityLoadIssue>[];
    for (final id in await store.ids(collection)) {
      try {
        if (id.startsWith('builtin_'))
          throw const FormatException('用户文件不可覆盖预装服务商');
        final profile = await super.get(id);
        if (profile != null) items.add(profile);
      } catch (error, stack) {
        issues.add(EntityLoadIssue(id, error, stack));
      }
    }
    return EntityCollection(items, issues);
  }

  @override
  Future<void> save(ProviderProfile entity) {
    if (entity.id.startsWith('builtin_') || entity.isBuiltin)
      throw StateError('预装服务商不可修改或添加');
    return super.save(entity);
  }

  @override
  Future<void> delete(String id) {
    if (id.startsWith('builtin_')) throw StateError('预装服务商不可删除');
    return super.delete(id);
  }

  Future<EntityCollection<ProviderEntry>> entries(
    CredentialStore credentials,
  ) async {
    final profiles = await list();
    final entries = <ProviderEntry>[];
    for (final profile in profiles.items) {
      var hasKey = false;
      String? issue;
      try {
        hasKey =
            (await credentials.read(profile.id))?.trim().isNotEmpty == true;
      } catch (_) {
        issue = '密钥存储读取失败，请重试';
      }
      final models = {for (final model in profile.models) model.id: model};
      DateTime? refreshedAt;
      try {
        final json = await cache?.read('provider_models', profile.id);
        // 缓存不能跨端点/协议套用。
        if (json != null &&
            json['baseUrl'] == profile.baseUrl &&
            json['adapterType'] == profile.adapterType.name) {
          final time = DateTime.parse(json['refreshedAt'] as String);
          final cached =
              (json['models'] as List)
                  .map(
                    (value) =>
                        ModelDescriptor.fromJson(value as Map<String, dynamic>),
                  )
                  .toList();
          final ids = cached.map((model) => model.id).toSet();
          if (ids.length != cached.length || ids.any((id) => id.trim().isEmpty))
            throw const FormatException('模型 ID 为空或重复');
          for (final model in cached) {
            final defined = models[model.id];
            var merged = (defined ?? ModelDescriptor(id: model.id)).overlay(
              model,
            );
            // 自定义模型的手填窗口是用户数据，不能被可重建缓存覆盖。
            if (!profile.isBuiltin && defined?.contextWindow != null) {
              merged = merged.withContextWindow(defined!.contextWindow);
            }
            models[model.id] = merged;
          }
          refreshedAt = time;
        }
      } catch (_) {
        issue = [if (issue != null) issue, '模型缓存无法读取，可重新刷新'].join('；');
      }
      AccountBalance? balance;
      DateTime? balanceAt;
      try {
        final json = await store.read('provider_balance', profile.id);
        if (json != null) {
          balance = _decodeBalance(json);
          balanceAt = DateTime.parse(json['fetchedAt'] as String);
        }
      } catch (_) {
        issue = [if (issue != null) issue, '余额记录无法读取，可重新查询'].join('；');
      }
      entries.add(
        ProviderEntry(
          profile: profile,
          hasKey: hasKey,
          models: models.values,
          refreshedAt: refreshedAt,
          issue: issue,
          balance: balance,
          balanceAt: balanceAt,
        ),
      );
    }
    return EntityCollection(entries, profiles.issues);
  }

  Future<void> saveModels(
    ProviderProfile profile,
    List<ModelDescriptor> models,
  ) async {
    if (cache == null) throw StateError('未配置模型缓存目录');
    final ids = models.map((m) => m.id).toSet();
    if (ids.length != models.length || ids.any((id) => id.trim().isEmpty))
      throw const FormatException('模型 ID 无效或重复');
    await cache!.write('provider_models', profile.id, {
      'baseUrl': profile.baseUrl,
      'adapterType': profile.adapterType.name,
      'refreshedAt': DateTime.now().toUtc().toIso8601String(),
      'models': models.map((m) => m.toJson()).toList(),
    });
  }

  /// 余额是派生数据，与实体分开存放；按服务商 ID 各一份，可随时重建。
  Future<void> saveBalance(String providerId, AccountBalance balance) =>
      store.write('provider_balance', providerId, {
        'providerId': providerId,
        'fetchedAt': DateTime.now().toUtc().toIso8601String(),
        'available': balance.available,
        'entries': [
          for (final entry in balance.entries)
            {
              'currency': entry.currency,
              'total': entry.total,
              'granted': entry.granted,
              'toppedUp': entry.toppedUp,
            },
        ],
      });

  Future<void> clearBalance(String providerId) =>
      store.delete('provider_balance', providerId);

  static AccountBalance _decodeBalance(Map<String, dynamic> json) =>
      AccountBalance(
        available: json['available'] as bool? ?? false,
        entries: [
          for (final entry in json['entries'] as List? ?? const [])
            BalanceEntry(
              currency: (entry as Map)['currency'] as String? ?? 'CNY',
              total: entry['total'] as String? ?? '0.00',
              granted: entry['granted'] as String? ?? '0.00',
              toppedUp: entry['toppedUp'] as String? ?? '0.00',
            ),
        ],
      );
}
