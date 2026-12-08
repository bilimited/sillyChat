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
  ModelSelection? selection,
}) async {
  final settings = await ref.read(settingsProvider.future);
  final target = selection?.model ?? settings.modelFor(purpose);
  if (target == null)
    throw const ApiException(ApiErrorType.configuration, '请在设置中选择默认模型。');
  return ref.read(providersProvider.notifier).resolve(target, settings.network);
}

/// 服务商目录变化后，绑定档位可能已不存在；此时回退到服务商默认。
String? effectiveReasoningEffort(String? effort, ModelDescriptor model) {
  if (effort == null || effort.isEmpty) return null;
  if (model.supportsReasoning == false) return null;
  final efforts = model.reasoningEfforts;
  if (efforts != null && !efforts.contains(effort)) return null;
  return effort;
}
