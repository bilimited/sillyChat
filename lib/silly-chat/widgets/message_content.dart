import 'package:material_ui/material_ui.dart';

import '../api/chat_message.dart' as api;
import '../models/message.dart';
import 'image_attachments.dart';
import 'message_markdown.dart';
import 'message_detail_block.dart';
import 'tool_call_result.dart';
import '../tools/comfy_tools.dart';

class MessageContent extends StatelessWidget {
  const MessageContent({
    super.key,
    required this.message,
    this.showDetails = true,
    this.style,
    this.onTap,
    this.onTapLink,
    this.onAddShortcut,
    this.conversationId,
    this.onReferenceImage,
  });
  final Message message;
  final bool showDetails;
  final TextStyle? style;
  final VoidCallback? onTap;
  final ValueChanged<String>? onTapLink;
  final ValueChanged<String>? onAddShortcut;
  final String? conversationId;
  final ValueChanged<String>? onReferenceImage;

  Widget _text(String text) => MessageMarkdown(
    content: text,
    style: style,
    onTap: onTap,
    onTapLink: onTapLink,
    onAddShortcut: onAddShortcut,
    isStreaming: message.state == MessageState.incomplete,
  );
  Widget _reasoning(BuildContext context, String text) =>
      text.isEmpty
          ? const SizedBox.shrink()
          : MessageDetailBlock(
            icon: Icons.psychology_outlined,
            title: '思考过程',
            summary: text,
            accent: Theme.of(context).colorScheme.primary,
            child: SelectableText(
              text,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var index = 0; index < message.parts.length; index++)
        switch (message.parts[index]) {
          MessageTextPart(:final text) => _text(text),
          MessageImagePart(:final attachmentId) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ImageAttachments(ids: [attachmentId]),
          ),
          MessageReasoningPart(:final part) =>
            showDetails
                ? _reasoning(context, part.text)
                : const SizedBox.shrink(),
          MessageToolRoundPart round => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final part in round.response.parts)
                if (part is api.TextPart)
                  _text(part.text)
                else if (part is api.RefusalPart)
                  _text(part.text)
                else if (showDetails && part is api.ReasoningPart)
                  _reasoning(context, part.text),
              for (
                var callIndex = 0;
                callIndex < round.calls.length;
                callIndex++
              )
                if (showDetails ||
                    ComfyTools.labels.containsKey(round.calls[callIndex].name))
                  ToolCallResult(
                    key: ValueKey('${message.id}:$index:$callIndex'),
                    call: round.calls[callIndex],
                    execution: round.executions[callIndex],
                    showDetails: showDetails,
                    conversationId: conversationId,
                    onReferenceImage: onReferenceImage,
                  ),
            ],
          ),
        },
    ],
  );
}
