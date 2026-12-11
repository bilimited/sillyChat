import 'dart:typed_data';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/data_transfer.dart';
import '../repositories/data_transfer_repository.dart';
import '../repositories/attachment_repository.dart';
import '../repositories/character_repository.dart';
import '../repositories/chat_group_repository.dart';
import '../repositories/comfy_settings_repository.dart';
import '../repositories/comfy_workflow_repository.dart';
import '../repositories/conversation_repository.dart';
import '../repositories/lorebook_repository.dart';
import '../repositories/preset_repository.dart';
import '../repositories/provider_repository.dart';
import '../repositories/settings_repository.dart';
import '../repositories/shortcut_repository.dart';
import '../repositories/workspace_repository.dart';
import '../storage/credential_store.dart';
import '../storage/json_file_store.dart';
import 'chat_notifier.dart';
import 'chat_images.dart';
import 'chat_connection.dart';
import 'chat_reply_state.dart';
import 'provider_notifier.dart';
import 'workspace_notifier.dart';

final dataTransferProvider = NotifierProvider<DataTransferNotifier, bool>(
  DataTransferNotifier.new,
);

class DataTransferNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  Future<T> _run<T>(Future<T> Function(DataTransferRepository) action) async {
    if (state) throw StateError('正在处理数据包');
    state = true;
    try {
      return await action(
        DataTransferRepository(await ref.read(dataDirectoryProvider.future)),
      );
    } finally {
      state = false;
    }
  }

  Future<({Uint8List bytes, int providerKeyCount})> export(
    Set<DataCategory> selected, {
    required bool includeProviderKeys,
  }) => _run((repository) async {
    final keys = includeProviderKeys ? await _readProviderKeys() : null;
    return (
      bytes: await repository.export(selected, providerKeys: keys),
      providerKeyCount: keys?.length ?? 0,
    );
  });

  /// 只收集当前所有服务商已配置的密钥；单个读取失败时中止，避免导出残缺备份。
  Future<Map<String, String>> _readProviderKeys() async {
    final profiles =
        (await (await ref.read(providerRepositoryProvider.future)).list())
            .items;
    final credentials = ref.read(credentialStoreProvider);
    final keys = <String, String>{};
    for (final profile in profiles) {
      String? key;
      try {
        key = (await credentials.read(profile.id))?.trim();
      } catch (error) {
        throw StateError('读取「${profile.name}」的密钥失败：$error');
      }
      if (key != null && key.isNotEmpty) keys[profile.id] = key;
    }
    return keys;
  }

  Future<DataImportResult> import(
    Uint8List bytes,
    Set<DataCategory> selected, {
    required bool deleteOriginal,
    required bool includeProviderKeys,
    bool acceptMissingReferences = false,
  }) => _run((repository) async {
    if (ref.read(activeRepliesProvider).isNotEmpty)
      throw StateError('有会话正在生成，请等待完成或停止生成后再导入');
    final result = await repository.import(
      bytes,
      selected,
      deleteOriginal: deleteOriginal,
      acceptMissingReferences: acceptMissingReferences,
    );
    if (result.warnings.isNotEmpty) return result;
    ref.invalidate(chatProvider);
    for (final provider in [
      characterRepositoryProvider,
      chatGroupRepositoryProvider,
      lorebookRepositoryProvider,
      shortcutRepositoryProvider,
      conversationRepositoryProvider,
      settingsRepositoryProvider,
      presetRepositoryProvider,
      providerRepositoryProvider,
      comfySettingsRepositoryProvider,
      comfyWorkflowRepositoryProvider,
      attachmentRepositoryProvider,
      workspaceRepositoryProvider,
    ]) {
      ref.invalidate(provider);
    }
    ref.invalidate(attachmentFileProvider);
    ref.invalidate(chatImageProvider);
    ref.invalidate(chatConnectionsProvider);
    ref.invalidate(workspaceProvider);
    final keys = includeProviderKeys ? result.providerKeys : null;
    if (keys == null || keys.isEmpty) return result;
    // 数据已提交；密钥逐项写入系统凭证，失败只报告受影响的服务商。
    final names = <String, String>{
      for (final entry
          in (await (await ref.read(providerRepositoryProvider.future)).list())
              .items)
        entry.id: entry.name,
    };
    final credentials = ref.read(credentialStoreProvider);
    final errors = <String>[];
    for (final entry in keys.entries) {
      final name = names[entry.key];
      if (name == null) {
        errors.add('服务商 ${entry.key} 不存在，已跳过');
        continue;
      }
      try {
        await credentials.write(entry.key, entry.value);
      } catch (error) {
        errors.add('$name：$error');
      }
    }
    // 至少写入一项时刷新视图；全部跳过则界面状态没有变化。
    if (errors.length != keys.length) ref.invalidate(providersProvider);
    return result.withKeyErrors(errors);
  });
}
