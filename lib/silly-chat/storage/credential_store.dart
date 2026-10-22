import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'json_file_store.dart';

final credentialStoreProvider = Provider<CredentialStore>(
  (ref) => CredentialStore(),
);

/// 独立命名空间；只逐项读写，兼容 Windows 插件。无明文降级。
class CredentialStore {
  final _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(
      encryptedSharedPreferences: true,
      sharedPreferencesName: 'SillyChatNextCredentials',
    ),
  );
  String _key(String id) {
    JsonFileStore.validateSegment(id);
    return 'silly_chat_next_api_$id';
  }

  Future<String?> read(String id) => _storage.read(key: _key(id));
  Future<void> write(String id, String value) =>
      _storage.write(key: _key(id), value: value);
  Future<void> delete(String id) => _storage.delete(key: _key(id));
}
