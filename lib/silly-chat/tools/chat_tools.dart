import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/chat_message.dart';
import '../api/chat_request.dart';
import '../models/tool_category.dart';
import 'chat_history_tools.dart';
import 'comfy_tools.dart';
import 'data_tools.dart';
import 'tool_catalog.dart';
import 'tool_context.dart';
import 'tool_error.dart';
import 'web_tools.dart';
import 'workspace_tools.dart';

final chatToolsProvider = Provider(ChatTools.new);

/// 聊天只依赖薄分发入口：按工具类别路由到对应实现，
/// 各实现自行检查类别授权、目录范围和取消状态。
class ChatTools {
  ChatTools(this.ref);
  final Ref ref;

  Future<List<ToolDefinition>> definitions(
    String characterId, {
    Set<String> imageReferences = const {},
  }) async => [
    ...await ref.read(dataToolsProvider).definitions(characterId),
    ...await ref.read(chatHistoryToolsProvider).definitions(characterId),
    ...await ref.read(workspaceToolsProvider).definitions(characterId),
    ...await ref.read(webToolsProvider).definitions(characterId),
    ...await ref
        .read(comfyToolsProvider)
        .definitions(characterId, imageReferences: imageReferences),
  ];

  Future<Map<String, dynamic>> executeCall(
    String characterId,
    ToolCallPart call, {
    required String conversationId,
    Set<String> imageReferences = const {},
    ToolCallBudget? budget,
    bool Function()? isCancelled,
  }) async {
    if (!call.isComplete || call.arguments.length > 4 * 1024 * 1024) {
      return toolError('invalid_arguments', '工具参数未完成或过大');
    }
    final category = ToolCatalog.categoryOfName(call.name);
    if (category == null) return toolError('unknown_tool', '未知工具');
    try {
      final args = freezeJson(jsonDecode(call.arguments));
      if (args is! Map<String, dynamic>) throw const FormatException();
      final context = ToolCallContext(
        conversationId: conversationId,
        toolCallId: call.id,
        imageReferences: imageReferences,
        budget: budget,
        isCancelled: isCancelled,
      );
      return switch (category) {
        ToolCategory.data => await ref
            .read(dataToolsProvider)
            .execute(characterId, call.name, args, context: context),
        ToolCategory.chat => await ref
            .read(chatHistoryToolsProvider)
            .execute(characterId, call.name, args, context: context),
        ToolCategory.workspace => await ref
            .read(workspaceToolsProvider)
            .execute(characterId, call.name, args, context: context),
        ToolCategory.web => await ref
            .read(webToolsProvider)
            .execute(characterId, call.name, args, context: context),
        ToolCategory.comfy => await ref
            .read(comfyToolsProvider)
            .execute(characterId, call.name, args, context: context),
      };
    } on FormatException {
      return toolError('invalid_arguments', '工具参数必须是完整的 JSON 对象');
    }
  }
}
