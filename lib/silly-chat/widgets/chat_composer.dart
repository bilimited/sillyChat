import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/attachment.dart';
import 'image_attachments.dart';

/// 只管理输入展示；草稿、发送状态和发送事件由聊天页面提供。
class ChatComposer extends StatelessWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.onSend,
    this.enabled = true,
    this.busy = false,
    this.generating = false,
    this.onStop,
    this.error,
    this.images = const [],
    this.onAddImages,
    this.onAddWorkspaceFile,
    this.onRemoveImage,
    this.focusNode,
    this.references,
    this.secondaryAction,
    this.modelButton,
  });

  final TextEditingController controller;
  final VoidCallback onSend;
  final bool enabled;
  final bool busy;

  /// 正在生成回复：发送按钮就地变成停止按钮。
  final bool generating;
  final VoidCallback? onStop;
  final String? error;
  final List<ImageDraft> images;
  final VoidCallback? onAddImages;
  final VoidCallback? onAddWorkspaceFile;
  final ValueChanged<int>? onRemoveImage;
  final FocusNode? focusNode;
  final Widget? references;
  final Widget? secondaryAction;

  /// 下半部分左侧的模型入口，由聊天页面构造。
  final Widget? modelButton;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final compact =
        MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom <
        360;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final canSend =
            enabled &&
            !busy &&
            (value.text.trim().isNotEmpty || images.isNotEmpty) &&
            value.composing.isCollapsed;
        void submit() {
          if (canSend) onSend();
        }

        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.enter, control: true):
                submit,
            const SingleActivator(LogicalKeyboardKey.enter, meta: true): submit,
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(error!, style: TextStyle(color: colors.error)),
                  ),
                ),
              if (images.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SizedBox(
                    height: 88,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ImageAttachments(
                        drafts: images,
                        onRemove: busy ? null : onRemoveImage,
                      ),
                    ),
                  ),
                ),
              if (references != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: references!,
                ),
              Material(
                color: colors.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                  side: BorderSide(color: colors.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 8, 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        key: const ValueKey('chat-input'),
                        controller: controller,
                        focusNode: focusNode,
                        enabled: enabled,
                        readOnly: busy,
                        minLines: 2,
                        maxLines: compact ? 3 : 6,
                        textAlignVertical: TextAlignVertical.top,
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.newline,
                        decoration: InputDecoration(
                          hintText: enabled ? '输入消息…' : '请先选择角色或助手',
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.only(
                            top: 2,
                            bottom: 4,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: modelButton ?? const SizedBox.shrink(),
                            ),
                          ),
                          if (secondaryAction != null) ...[
                            secondaryAction!,
                            const SizedBox(width: 2),
                          ],
                          if (onAddWorkspaceFile != null)
                            PopupMenuButton<String>(
                              key: const ValueKey('add-chat-images'),
                              tooltip: '添加附件',
                              enabled: enabled && !busy,
                              icon: const Icon(Icons.add_rounded),
                              onSelected: (source) {
                                if (source == 'gallery') {
                                  onAddImages?.call();
                                } else {
                                  onAddWorkspaceFile!();
                                }
                              },
                              itemBuilder:
                                  (_) => [
                                    if (onAddImages != null)
                                      const PopupMenuItem(
                                        value: 'gallery',
                                        child: Text('从相册上传'),
                                      ),
                                    const PopupMenuItem(
                                      value: 'workspace',
                                      child: Text('从工作空间上传'),
                                    ),
                                  ],
                            )
                          else if (onAddImages != null)
                            IconButton(
                              key: const ValueKey('add-chat-images'),
                              tooltip: '添加图片',
                              onPressed: enabled && !busy ? onAddImages : null,
                              icon: const Icon(Icons.add_rounded),
                            ),
                          const SizedBox(width: 4),
                          if (generating)
                            IconButton.filled(
                              key: const ValueKey('stop-reply'),
                              tooltip: '停止生成',
                              onPressed: onStop,
                              icon: const Icon(Icons.stop_rounded),
                            )
                          else
                            IconButton.filled(
                              key: const ValueKey('send-message'),
                              tooltip: busy ? '正在保存' : '发送消息（Ctrl+Enter）',
                              onPressed: canSend ? onSend : null,
                              icon:
                                  busy
                                      ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                      : const Icon(Icons.arrow_upward_rounded),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
