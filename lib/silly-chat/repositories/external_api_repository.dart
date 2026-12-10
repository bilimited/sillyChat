import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/external_api_settings.dart';
import '../storage/credential_store.dart';
import '../storage/json_file_store.dart';

final externalApiRepositoryProvider = FutureProvider<ExternalApiRepository>((
  ref,
) async {
  return ExternalApiRepository(
    await ref.watch(jsonFileStoreProvider.future),
    ref.watch(credentialStoreProvider),
  );
});

/// 配置写入 settings/external_api.json，密钥写入系统凭证。
///
/// 密钥不在 JSON 里，数据导出包因此天然不含联网密钥。
class ExternalApiRepository {
  ExternalApiRepository(this.store, this.credentials);

  final JsonFileStore store;
  final CredentialStore credentials;

  static const collection = 'settings';
  static const id = 'external_api';

  Future<ExternalApiSettings> load() async {
    final json = await store.read(
      collection,
      id,
      supportedVersions: const {ExternalApiSettings.schemaVersion},
    );
    if (json == null) return const ExternalApiSettings();
    return ExternalApiSettings.fromJson(json);
  }

  Future<void> save(ExternalApiSettings settings) => store.write(
    collection,
    id,
    settings.toJson(),
    schemaVersion: ExternalApiSettings.schemaVersion,
  );

  Future<String?> readKey(ExternalApiProvider provider) =>
      credentials.read(provider.credentialId);

  Future<bool> hasKey(ExternalApiProvider provider) async =>
      (await readKey(provider))?.trim().isNotEmpty == true;

  Future<void> writeKey(ExternalApiProvider provider, String value) {
    final key = value.trim();
    if (key.isEmpty) throw ArgumentError.value(value, 'key', '密钥不能为空');
    return credentials.write(provider.credentialId, key);
  }

  Future<void> clearKey(ExternalApiProvider provider) =>
      credentials.delete(provider.credentialId);

  /// 沿用已配置的模型服务商密钥，便于同一个 DeepSeek 账号。
  Future<void> copyKeyFrom(
    String providerId,
    ExternalApiProvider provider,
  ) async {
    final key = (await credentials.read(providerId))?.trim();
    if (key == null || key.isEmpty) throw StateError('该服务商尚未配置密钥');
    await credentials.write(provider.credentialId, key);
  }
}
