import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../api/api.dart';
import '../models/app_settings.dart';
import '../models/provider_profile.dart';
import '../repositories/entity_repository.dart';
import '../repositories/provider_repository.dart';
import '../storage/credential_store.dart';
import 'chat_connection.dart';
import 'settings_notifier.dart';

final providersProvider = AsyncNotifierProvider<
  ProviderProfileNotifier,
  EntityCollection<ProviderEntry>
>(ProviderProfileNotifier.new, retry: (_, __) => null);

class ProviderProfileNotifier
    extends AsyncNotifier<EntityCollection<ProviderEntry>> {
  late Future<ProviderProfileRepository> _repository;
  Future<void> _pending = Future.value();
  @override
  Future<EntityCollection<ProviderEntry>> build() async {
    _repository = ref.watch(providerRepositoryProvider.future);
    return (await _repository).entries(ref.watch(credentialStoreProvider));
  }

  Future<T> _serial<T>(
    Future<T> Function(ProviderProfileRepository, CredentialStore) action, {
    bool recover = false,
  }) {
    final result = _pending.then((_) async {
      try {
        await future;
      } catch (_) {
        if (!recover) rethrow;
      }
      final repository = await _repository;
      final credentials = ref.read(credentialStoreProvider);
      try {
        return await action(repository, credentials);
      } finally {
        if (ref.mounted)
          state = AsyncData(await repository.entries(credentials));
      }
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> reload() => _serial((_, __) async {}, recover: true);

  Future<String> saveCustom({
    String? id,
    required String name,
    required String baseUrl,
    ApiAdapterType adapterType = ApiAdapterType.openaiChatCompletions,
    String? apiKey,
  }) => _serial((repository, credentials) async {
    if (adapterType == ApiAdapterType.deepseek)
      throw ArgumentError('自定义服务商请选择 OpenAI 兼容协议');
    final original = id == null ? null : await repository.get(id);
    final profile = ProviderProfile(
      id: id ?? const Uuid().v4(),
      name: name.trim(),
      baseUrl: baseUrl.trim(),
      adapterType: adapterType,
      models: original?.models ?? const [],
    );
    await repository.save(profile);
    // 两份存储不是事务；失败明确报告，finally 重读已经提交的状态。
    if (apiKey != null) await credentials.write(profile.id, apiKey.trim());
    return profile.id;
  });

  Future<void> setKey(String id, String key) =>
      _serial((repository, credentials) async {
        if (await repository.get(id) == null) throw StateError('服务商不存在');
        if (key.trim().isEmpty) throw ArgumentError('API Key 不能为空');
        await credentials.write(id, key.trim());
      });
  Future<void> clearKey(String id) => _serial((repository, credentials) async {
    await credentials.delete(id);
    await repository.clearBalance(id);
    await ref.read(chatConnectionsProvider).remove(id);
  });
  Future<void> delete(String id) => _serial((repository, credentials) async {
    if (id.startsWith('builtin_')) throw StateError('预装服务商不可删除');
    // 先撤销凭据，再删除定义；失败后可重试，不自动改写用途引用。
    await credentials.delete(id);
    await repository.clearBalance(id);
    await ref.read(chatConnectionsProvider).remove(id);
    await repository.delete(id);
  });
  Future<void> addModel(String id, String modelId) => _serial((
    repository,
    _,
  ) async {
    final profile = await repository.get(id);
    if (profile == null || profile.isBuiltin)
      throw StateError('只能为自定义服务商手动添加模型');
    final value = modelId.trim();
    if (value.isEmpty) throw ArgumentError('模型 ID 不能为空');
    if (profile.models.any((model) => model.id == value)) return;
    await repository.save(
      profile.copyWith(models: [...profile.models, ModelDescriptor(id: value)]),
    );
  });

  Future<void> setModelContextWindow(
    String id,
    String modelId,
    int? contextWindow,
  ) => _serial((repository, _) async {
    final profile = await repository.get(id);
    if (profile == null || profile.isBuiltin) {
      throw StateError('只能修改自定义服务商的模型窗口');
    }
    final value = modelId.trim();
    if (value.isEmpty) throw ArgumentError('模型 ID 不能为空');
    final models = {for (final model in profile.models) model.id: model};
    models[value] = (models[value] ?? ModelDescriptor(id: value))
        .withContextWindow(contextWindow);
    await repository.save(profile.copyWith(models: models.values));
  });

  Future<({ApiClient client, ModelDescriptor model})> resolve(
    ModelRef selection,
    ApiNetworkOptions network,
  ) => _serial((repository, credentials) async {
    final profile = await repository.get(selection.providerId);
    if (profile == null)
      throw const ApiException(
        ApiErrorType.configuration,
        '所选服务商已删除，请在设置中重新选择模型。',
      );
    final key = await credentials.read(profile.id);
    if (key?.trim().isNotEmpty != true)
      throw const ApiException(
        ApiErrorType.configuration,
        '请先在设置中配置所选服务商的 API Key。',
      );
    final config = ApiConfig(
      id: profile.id,
      adapterType: profile.adapterType,
      baseUrl: profile.baseUrl,
      apiKey: key!,
      network: network,
    );
    final manager = ref.read(chatConnectionsProvider);
    await manager.register(config);
    final entry = (await repository.entries(
      credentials,
    )).items.firstWhere((entry) => entry.id == profile.id);
    return (
      client: manager.client(profile.id),
      model:
          entry.models
              .where((model) => model.id == selection.modelId)
              .firstOrNull ??
          ModelDescriptor(id: selection.modelId),
    );
  });

  Future<void> refreshModels(
    String id,
    ApiNetworkOptions network, {
    ApiCancellation? cancellation,
  }) async {
    final selection = ModelRef(providerId: id, modelId: '_model_list');
    final connection = await resolve(selection, network);
    final models = await connection.client.listModels(
      cancellation: cancellation,
    );
    await _serial((repository, credentials) async {
      final current = await repository.get(id);
      if (current == null ||
          current.adapterType != connection.client.config.adapterType ||
          current.baseUrl != connection.client.config.baseUrl ||
          await credentials.read(id) != connection.client.config.apiKey) {
        throw StateError('服务商配置已改变，请重新刷新');
      }
      await repository.saveModels(current, models);
    });
  }

  /// 查询并保存余额。余额只是附加信息，失败时抛错但不改变服务商状态；
  /// 后台调用（对话结束后的自动刷新）由调用方吞掉异常。
  Future<AccountBalance> refreshBalance(
    String id, {
    ApiNetworkOptions? network,
    ApiCancellation? cancellation,
  }) async {
    final options =
        network ?? (await ref.read(settingsProvider.future)).network;
    final connection = await resolve(
      ModelRef(providerId: id, modelId: '_balance'),
      options,
    );
    final balance = await connection.client.fetchBalance(
      cancellation: cancellation,
    );
    await _serial((repository, _) async => repository.saveBalance(id, balance));
    return balance;
  }
}
