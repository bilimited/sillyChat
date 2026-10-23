import 'dart:convert';

import 'package:flutter/material.dart';

import '../api/chat_message.dart' as api;
import '../models/message_part.dart';
import '../tools/workspace_tool_definitions.dart';
import 'message_detail_block.dart';

/// 数据来自真实调用记录，不解析正文标签。
class ToolCallResult extends StatelessWidget {
  const ToolCallResult({
    super.key,
    required this.call,
    required this.execution,
  });
  final api.ToolCallPart call;
  final ToolExecution execution;

  String get _result =>
      execution.output ??
      switch (execution.state) {
        ToolExecutionState.pending => call.isComplete ? '待执行' : '正在接收参数…',
        ToolExecutionState.running => '执行中…',
        ToolExecutionState.uncertain => '执行状态未确认，请检查文件；不会自动重新执行。',
        _ => '',
      };

  String get _args {
    try {
      return const JsonEncoder.withIndent(
        '  ',
      ).convert(jsonDecode(call.arguments));
    } catch (_) {
      return call.arguments;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MessageDetailBlock(
      icon: Icons.terminal,
      title:
          call.name.isEmpty
              ? '工具调用'
              : WorkspaceToolDefinitions.nameForId(call.name),
      summary: _result,
      accent: colors.tertiary,
      summaryColor:
          execution.state == ToolExecutionState.failed ? colors.error : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest.withValues(alpha: .25),
              borderRadius: BorderRadius.circular(4),
            ),
            child: SelectableText(
              _args,
              style: TextStyle(
                fontSize: 11,
                height: 1.3,
                fontFamily: 'monospace',
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 4),
          SelectableText(
            _result.trim().isEmpty ? '(empty)' : _result.trim(),
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
