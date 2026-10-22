import 'package:flutter/material.dart';

import '../models/character.dart';

/// 附件展示接入前统一使用占位头像，不将附件 ID 当作文件路径。
class CharacterAvatar extends StatelessWidget {
  const CharacterAvatar({
    super.key,
    this.character,
    this.kind,
    this.radius = 24,
  });

  final Character? character;
  final CharacterKind? kind;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isAssistant = (character?.kind ?? kind) == CharacterKind.assistant;
    return CircleAvatar(
      radius: radius,
      backgroundColor:
          isAssistant ? colors.primaryContainer : colors.tertiaryContainer,
      foregroundColor:
          isAssistant ? colors.onPrimaryContainer : colors.onTertiaryContainer,
      child: Icon(
        isAssistant
            ? Icons.auto_awesome_outlined
            : Icons.person_outline_rounded,
        size: radius,
      ),
    );
  }
}
