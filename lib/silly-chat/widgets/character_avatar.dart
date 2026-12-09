import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/attachment.dart';
import '../models/character.dart';
import '../repositories/attachment_repository.dart';

/// 无头像时独立显示占位；仅有附件引用时订阅文件解析结果。
class CharacterAvatar extends StatelessWidget {
  const CharacterAvatar({
    super.key,
    this.character,
    this.kind,
    this.radius = 24,
    this.avatarId,
    this.clearAvatar = false,
  });

  final Character? character;
  final CharacterKind? kind;
  final double radius;
  final String? avatarId;
  final bool clearAvatar;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isAssistant = (character?.kind ?? kind) == CharacterKind.assistant;
    final id = clearAvatar ? null : avatarId ?? character?.avatarId;
    final placeholder = Icon(
      isAssistant ? Icons.auto_awesome_outlined : Icons.person_outline_rounded,
      size: radius,
    );
    Widget frame(Widget child) => CircleAvatar(
      radius: radius,
      backgroundColor:
          isAssistant ? colors.primaryContainer : colors.tertiaryContainer,
      foregroundColor:
          isAssistant ? colors.onPrimaryContainer : colors.onTertiaryContainer,
      child: child,
    );
    if (id == null) return frame(placeholder);
    return Consumer(
      builder: (context, ref, _) {
        final file = ref.watch(
          attachmentFileProvider((purpose: AttachmentPurpose.avatars, id: id)),
        );
        return frame(
          file.asData == null
              ? placeholder
              : ClipOval(
                child: Image.file(
                  file.asData!.value,
                  width: radius * 2,
                  height: radius * 2,
                  fit: BoxFit.cover,
                  cacheWidth: (radius * 4).round(),
                  errorBuilder: (_, __, ___) => placeholder,
                ),
              ),
        );
      },
    );
  }
}
