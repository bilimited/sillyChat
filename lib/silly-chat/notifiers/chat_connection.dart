import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../api/api.dart';
import '../models/app_settings.dart';
import 'provider_notifier.dart';
import 'settings_notifier.dart';

final chatConnectionsProvider = Provider<ConnectionManager>((ref) {
  final connections = ConnectionManager();
  ref.onDispose(() => unawaited(connections.close()));
  return connections;
});

Future<({ApiClient client, ModelDescriptor model})> resolveChatModel(
  Ref ref, {
  ModelPurpose purpose = ModelPurpose.chat,
}) async {
  final settings = await ref.read(settingsProvider.future);
  final selection = settings.modelFor(purpose);
  if (selection == null)
    throw const ApiException(ApiErrorType.configuration, '请在设置中选择默认模型。');
  return ref
      .read(providersProvider.notifier)
      .resolve(selection, settings.network);
}
