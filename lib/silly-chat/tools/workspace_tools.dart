import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/chat_message.dart';
import '../api/chat_request.dart';
import '../models/character.dart';
import '../models/tool_category.dart';
import '../models/tool_permissions.dart';
import '../models/workspace_file.dart';
import '../models/workspace_path.dart';
import '../notifiers/character_notifier.dart';
import '../notifiers/workspace_notifier.dart';
import '../repositories/workspace_repository.dart';
import 'tool_context.dart';
import 'workspace_tool_definitions.dart';

final workspaceToolsProvider = Provider<WorkspaceTools>(WorkspaceTools.new);

class _ToolDenied implements Exception {}

class _ToolCancelled implements Exception {}

/// characterId 必须来自应用选定的发送者，绝不能取自模型生成的工具参数。
/// 每次调用和队列落盘前从唯一角色状态重新检查权限，不缓存授权快照。
class WorkspaceTools {
  WorkspaceTools(this._ref);
  final Ref _ref;
  bool get _caseSensitive => !Platform.isWindows;

  ToolPermissions _permissions(String characterId) {
    if (!_ref.mounted) throw _ToolDenied();
    final character =
        _ref
            .read(charactersProvider)
            .asData
            ?.value
            .items
            .where((entry) => entry.id == characterId)
            .firstOrNull;
    if (character is! AssistantCharacter) throw _ToolDenied();
    return character.toolPermissions;
  }

  Future<List<ToolDefinition>> definitions(String characterId) async {
    await _ref.read(charactersProvider.future);
    try {
      final permissions = _permissions(characterId);
      return List.unmodifiable(
        WorkspaceToolDefinitions.all.where(
          (tool) => permissions.permits(ToolCategory.workspace),
        ),
      );
    } on _ToolDenied {
      return const [];
    }
  }

  Map<String, dynamic> _error(String code, String message) => {
    'ok': false,
    'error': {'code': code, 'message': message},
  };

  Future<Map<String, dynamic>> executeCall(
    String characterId,
    ToolCallPart call, {
    required ToolCallContext context,
  }) async {
    if (!call.isComplete || call.arguments.length > 4 * 1024 * 1024) {
      return _error('invalid_arguments', '工具参数未完成或过大');
    }
    try {
      final arguments = jsonDecode(call.arguments);
      if (arguments is! Map<String, dynamic>) throw const FormatException();
      return await execute(characterId, call.name, arguments, context: context);
    } on FormatException {
      return _error('invalid_arguments', '工具参数必须是 JSON 对象');
    }
  }

  Future<Map<String, dynamic>> execute(
    String characterId,
    String name,
    Map<String, dynamic> arguments, {
    required ToolCallContext context,
  }) async {
    try {
      // 冻结输入，异步等待期间调用方也不能替换路径或内容。
      final args = freezeJson(arguments) as Map<String, dynamic>;
      name = WorkspaceToolDefinitions.idForName(name);
      await _ref.read(charactersProvider.future);
      if (!WorkspaceToolDefinitions.labels.containsKey(name)) {
        return _error('unknown_tool', '未知文件工具');
      }
      if (!_permissions(characterId).permits(ToolCategory.workspace))
        throw _ToolDenied();
      final keys = switch (name) {
        'workspace_list' || 'workspace_read' => {'path', 'offset', 'limit'},
        'workspace_write' => {'path', 'text', 'expectedRevision'},
        'workspace_move' => {'source', 'destination'},
        _ => {'path'},
      };
      if (args.keys.any((key) => !keys.contains(key)))
        throw const FormatException('包含未知参数');
      String string(String key) {
        final value = args[key];
        if (value is! String) throw FormatException('$key 必须是字符串');
        return value;
      }

      String path(String key) => WorkspacePath.validate(string(key));
      int integer(String key, int fallback, int maximum) {
        if (!args.containsKey(key)) return fallback;
        final value = args[key];
        if (value is! int ||
            value < (key == 'limit' ? 1 : 0) ||
            value > maximum) {
          throw FormatException('$key 超出允许范围');
        }
        return value;
      }

      final paths =
          name == 'workspace_move'
              ? [path('source'), path('destination')]
              : [path('path')];
      void authorize() {
        if (context.isCancelled?.call() == true) throw _ToolCancelled();
        final permissions = _permissions(characterId);
        if (!permissions.permits(ToolCategory.workspace)) throw _ToolDenied();
        for (final path in paths) {
          final allowed = switch (name) {
            'workspace_list' => permissions.canList(
              path,
              caseSensitive: _caseSensitive,
            ),
            'workspace_move' || 'workspace_delete' => permissions
                .permitsSubtree(path, caseSensitive: _caseSensitive),
            _ => permissions.permitsPath(path, caseSensitive: _caseSensitive),
          };
          if (!allowed) throw _ToolDenied();
        }
      }

      authorize();
      final repository = await _ref.read(workspaceRepositoryProvider.future);
      final notifier = _ref.read(workspaceProvider.notifier);
      switch (name) {
        case 'workspace_list':
          final offset = integer('offset', 0, 2147483647);
          final limit = integer('limit', 200, 500);
          final listing = await repository.list(
            paths.single,
            authorize: authorize,
          );
          authorize();
          final permissions = _permissions(characterId);
          final entries =
              listing.entries
                  .where(
                    (entry) =>
                        entry.isDirectory
                            ? permissions.canList(
                              entry.path,
                              caseSensitive: _caseSensitive,
                            )
                            : permissions.permitsPath(
                              entry.path,
                              caseSensitive: _caseSensitive,
                            ),
                  )
                  .toList();
          final page = entries.skip(offset).take(limit).toList();
          return {
            'ok': true,
            'entries': [
              for (final entry in page)
                {
                  'path': entry.path, 'isDirectory': entry.isDirectory,
                  // 导航祖先不暴露文件统计；损坏/未授权条目的错误也不回传名称。
                  if (permissions.permitsPath(
                    entry.path,
                    caseSensitive: _caseSensitive,
                  )) ...{
                    'size': entry.size,
                    'modified': entry.modified.toUtc().toIso8601String(),
                  },
                },
            ],
            'total': entries.length,
            'nextOffset':
                offset + page.length < entries.length
                    ? offset + page.length
                    : null,
          };
        case 'workspace_read':
          final offset = integer('offset', 0, 2147483647);
          final limit = integer('limit', 8000, 16000);
          final document = await repository.readText(
            paths.single,
            authorize: authorize,
          );
          authorize();
          final runes = document.text.runes;
          final text = String.fromCharCodes(runes.skip(offset).take(limit));
          final end = offset + text.runes.length;
          return {
            'ok': true,
            'text': text,
            'revision': document.revision,
            'total': runes.length,
            'nextOffset': end < runes.length ? end : null,
          };
        case 'workspace_write':
          final text = string('text');
          String? revision;
          if (args.containsKey('expectedRevision')) {
            revision = string('expectedRevision');
            if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(revision))
              throw const FormatException('无效的 revision');
          }
          final saved = await notifier.saveText(
            paths.single,
            text,
            expectedRevision: revision,
            authorize: authorize,
          );
          return {'ok': true, 'revision': saved.revision};
        case 'workspace_mkdir':
          await notifier.createDirectory(paths.single, authorize: authorize);
          return {'ok': true};
        case 'workspace_move':
          await notifier.move(paths[0], paths[1], authorize: authorize);
          return {'ok': true};
        case 'workspace_delete':
          await notifier.delete(paths.single, authorize: authorize);
          return {'ok': true};
        default:
          return _error('unknown_tool', '未知文件工具');
      }
    } on _ToolCancelled {
      return _error('cancelled', '工具调用已停止');
    } on _ToolDenied {
      return _error('permission_denied', '此助手无权使用该工具或访问此路径');
    } on WorkspaceConflict {
      return _error('conflict', '文件已变化或目标已存在；请重新读取后再操作');
    } on FormatException catch (error) {
      return _error('invalid_arguments', error.message.toString());
    } on FileSystemException {
      // 系统异常可能包含绝对路径；仅返回稳定且不泄露设备路径的错误。
      return _error('file_error', '文件操作失败：请检查文件类型、父目录、链接路径或非空目录');
    } catch (_) {
      return _error('unavailable', '无法完成文件操作，请稍后重试');
    }
  }
}
