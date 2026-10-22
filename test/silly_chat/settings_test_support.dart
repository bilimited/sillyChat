import 'package:flutter_example/silly-chat/storage/credential_store.dart';

class MemoryCredentials extends CredentialStore {
  final values = <String, String>{};
  bool failWrite = false;
  @override
  Future<String?> read(String id) async => values[id];
  @override
  Future<void> write(String id, String value) async {
    if (failWrite) throw StateError('credential write failed');
    values[id] = value;
  }

  @override
  Future<void> delete(String id) async {
    values.remove(id);
  }
}
