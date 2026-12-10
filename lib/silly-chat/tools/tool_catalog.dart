import '../models/tool_category.dart';
import 'chat_history_tools.dart';
import 'comfy_tools.dart';
import 'data_tool_definitions.dart';
import 'web_tools.dart';
import 'workspace_tool_definitions.dart';

/// 授权 ID 到类别的唯一映射；模型侧名称先经工作空间别名表还原。
abstract final class ToolCatalog {
  static final Map<String, ToolCategory> _byId = {
    for (final id in DataToolDefinitions.ids) id: ToolCategory.data,
    for (final id in ChatHistoryTools.ids) id: ToolCategory.chat,
    for (final id in WorkspaceToolDefinitions.labels.keys)
      id: ToolCategory.workspace,
    for (final id in WebTools.labels.keys) id: ToolCategory.web,
    for (final id in ComfyTools.labels.keys) id: ToolCategory.comfy,
  };

  static ToolCategory? categoryOfName(String name) =>
      _byId[WorkspaceToolDefinitions.idForName(name)] ?? _byId[name];
}
