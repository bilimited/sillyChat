import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../api/chat_message.dart';
import '../api/chat_request.dart';
import 'comfy_tools.dart';
import 'workspace_tools.dart';

final chatToolsProvider = Provider(ChatTools.new);

/// 聊天只依赖薄分发入口，各工具保留各自授权和执行实现。
class ChatTools {
  ChatTools(this.ref);
  final Ref ref;
  Future<List<ToolDefinition>> definitions(
    String characterId, {
    Set<String> imageReferences = const {},
  }) async => [
    ...await ref.read(workspaceToolsProvider).definitions(characterId),
    ...await ref
        .read(comfyToolsProvider)
        .definitions(characterId, imageReferences: imageReferences),
  ];

  Future<Map<String, dynamic>> executeCall(
    String characterId,
    ToolCallPart call, {
    required String conversationId,
    Set<String> imageReferences = const {},
    bool Function()? isCancelled,
  }) async {
    if (!ComfyTools.labels.containsKey(call.name))
      return ref
          .read(workspaceToolsProvider)
          .executeCall(characterId, call, isCancelled: isCancelled);
    try {
      if (!call.isComplete || call.arguments.length > 4 * 1024 * 1024)
        throw const FormatException();
      final args = freezeJson(jsonDecode(call.arguments));
      if (args is! Map<String, dynamic>) throw const FormatException();
      return await ref
          .read(comfyToolsProvider)
          .execute(
            characterId,
            call.name,
            args,
            conversationId: conversationId,
            toolCallId: call.id,
            imageReferences: Set.unmodifiable(imageReferences),
            isCancelled: isCancelled,
          );
    } on FormatException {
      return {
        'ok': false,
        'error': {'code': 'invalid_arguments', 'message': '工具参数必须是完整的 JSON 对象'},
      };
    }
  }
}
