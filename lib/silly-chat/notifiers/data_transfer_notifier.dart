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
import '../storage/json_file_store.dart';
import 'chat_notifier.dart';
import 'chat_images.dart';
import 'chat_connection.dart';
import 'chat_reply_state.dart';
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

  Future<Uint8List> export(Set<DataCategory> selected) =>
      _run((repository) => repository.export(selected));

  Future<List<String>> import(
    Uint8List bytes,
    Set<DataCategory> selected, {
    required bool deleteOriginal,
    bool acceptMissingReferences = false,
  }) => _run((repository) async {
    if (ref.read(activeRepliesProvider).isNotEmpty)
      throw StateError('有会话正在生成，请等待完成或停止生成后再导入');
    final warnings = await repository.import(
      bytes,
      selected,
      deleteOriginal: deleteOriginal,
      acceptMissingReferences: acceptMissingReferences,
    );
    if (warnings.isEmpty) {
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
    }
    return warnings;
  });
}
