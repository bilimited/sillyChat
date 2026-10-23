import 'package:flutter/material.dart';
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
    this.error,
    this.images = const [],
    this.onAddImages,
    this.onRemoveImage,
    this.focusNode,
    this.references,
  });

  final TextEditingController controller;
  final VoidCallback onSend;
  final bool enabled;
  final bool busy;
  final String? error;
  final List<ImageDraft> images;
  final VoidCallback? onAddImages;
  final ValueChanged<int>? onRemoveImage;
  final FocusNode? focusNode;
  final Widget? references;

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
              Material(
                color: colors.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                  side: BorderSide(color: colors.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (references != null)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: compact ? 56 : 112,
                          ),
                          child: SingleChildScrollView(child: references!),
                        ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (onAddImages != null)
                            IconButton(
                              key: const ValueKey('add-chat-images'),
                              tooltip: '添加图片',
                              onPressed: enabled && !busy ? onAddImages : null,
                              icon: const Icon(
                                Icons.add_photo_alternate_outlined,
                              ),
                            ),
                          Expanded(
                            child: TextField(
                              key: const ValueKey('chat-input'),
                              controller: controller,
                              focusNode: focusNode,
                              enabled: enabled,
                              readOnly: busy,
                              minLines: 1,
                              maxLines: compact ? 3 : 6,
                              keyboardType: TextInputType.multiline,
                              textInputAction: TextInputAction.newline,
                              decoration: InputDecoration(
                                hintText: enabled ? '输入消息…' : '请先选择角色或助手',
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                disabledBorder: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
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
