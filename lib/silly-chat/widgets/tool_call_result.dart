import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/chat_message.dart' as api;
import '../models/message_part.dart';
import '../tools/workspace_tool_definitions.dart';
import '../tools/comfy_tools.dart';
import '../notifiers/comfy_task_notifier.dart';
import 'message_detail_block.dart';
import 'image_attachments.dart';

/// 数据来自真实调用记录，不解析正文标签。
class ToolCallResult extends ConsumerWidget {
  const ToolCallResult({
    super.key,
    required this.call,
    required this.execution,
    this.conversationId,
    this.showDetails = true,
    this.onReferenceImage,
  });
  final api.ToolCallPart call;
  final ToolExecution execution;
  final String? conversationId;
  final bool showDetails;
  final ValueChanged<String>? onReferenceImage;

  String get _result =>
      execution.output ??
      switch (execution.state) {
        ToolExecutionState.pending => call.isComplete ? '待执行' : '正在接收参数…',
        ToolExecutionState.running => '执行中…',
        ToolExecutionState.uncertain => '执行状态未确认，请检查文件或后端任务；不会自动重新执行。',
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

  String? get _sizeLabel {
    try {
      final size = jsonDecode(execution.output ?? '')['imageSize'];
      if (size is Map && size['width'] is int && size['height'] is int) {
        return '画布尺寸：${size['width']}×${size['height']}';
      }
    } catch (_) {}
    return null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final isComfy = ComfyTools.labels.containsKey(call.name);
    final task =
        isComfy && execution.state == ToolExecutionState.running
            ? ref
                .watch(comfyTasksProvider)
                .values
                .where(
                  (task) =>
                      task.toolCallId == call.id &&
                      (conversationId == null ||
                          task.conversationId == conversationId),
                )
                .firstOrNull
            : null;
    final phase = task?.phase;
    final images = ComfyTools.resultReferences(call.name, execution);
    final progress = switch (phase) {
      'preparing' => '校验并适配图片尺寸…',
      'uploading' => '上传输入图片…',
      'submitting' => '提交工作流…',
      'queued' => '排队中…',
      'running' => '生成中…',
      'reconnecting' => '连接中断，正在查询任务…',
      'reconciling' => '正在核对后端任务…',
      'saving' => '下载并保存结果…',
      _ => images.isNotEmpty ? '生成完成 · ${images.length} 张图片' : _result,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showDetails || isComfy)
          MessageDetailBlock(
            icon: Icons.terminal,
            title:
                call.name.isEmpty
                    ? '工具调用'
                    : ComfyTools.labels[call.name] ??
                        WorkspaceToolDefinitions.nameForId(call.name),
            summary: progress,
            accent: colors.tertiary,
            expandable: showDetails,
            footer:
                task == null
                    ? null
                    : DefaultTextStyle(
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: colors.onSurfaceVariant,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            task.step != null &&
                                    phase == 'running' &&
                                    task.progressConnected
                                ? '正在采样 · ${task.step} / ${task.totalSteps} 步（当前节点）'
                                : progress,
                          ),
                          const SizedBox(height: 8),
                          LinearProgressIndicator(
                            color: colors.tertiary,
                            backgroundColor: colors.tertiary.withValues(
                              alpha: .12,
                            ),
                            borderRadius: BorderRadius.circular(3),
                            value:
                                phase == 'running' &&
                                        task.progressConnected &&
                                        task.totalSteps != null
                                    ? task.step! / task.totalSteps!
                                    : null,
                          ),
                          if (!task.progressConnected)
                            const Padding(
                              padding: EdgeInsets.only(top: 6),
                              child: Text('进度连接恢复中，仍在查询任务结果'),
                            ),
                          if (task.sizeDescription != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(task.sizeDescription!),
                            ),
                        ],
                      ),
                    ),
            summaryColor:
                execution.state == ToolExecutionState.failed
                    ? colors.error
                    : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest.withValues(
                      alpha: .25,
                    ),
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
          ),
        if (!showDetails && !isComfy && task == null && images.isEmpty)
          Text(progress),
        if (images.isNotEmpty && _sizeLabel != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              _sizeLabel!,
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
          ),
        if (images.isNotEmpty)
          ImageAttachments(
            ids: images,
            showActions: true,
            largePreview: true,
            onReference: onReferenceImage,
          ),
      ],
    );
  }
}
