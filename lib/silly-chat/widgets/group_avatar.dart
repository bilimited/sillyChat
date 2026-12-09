import 'package:material_ui/material_ui.dart';

import '../models/character.dart';
import '../models/chat_group.dart';
import 'character_avatar.dart';

/// 在单个头像的位置叠放最多三位成员，与普通聊天分组保持相同占位。
class GroupAvatar extends StatelessWidget {
  const GroupAvatar({super.key, required this.group, required this.characters});

  final ChatGroup? group;
  final Map<String, Character> characters;

  @override
  Widget build(BuildContext context) {
    final ids = group?.memberCharacterIds.take(3).toList() ?? <String>[];
    if (ids.isEmpty) {
      return const CircleAvatar(radius: 18, child: Icon(Icons.groups_outlined));
    }
    final diameter = ids.length == 1 ? 36.0 : 26.0;
    final step = ids.length == 1 ? 0.0 : (36 - diameter) / (ids.length - 1);
    return SizedBox.square(
      dimension: 36,
      child: Stack(
        children: [
          for (var index = 0; index < ids.length; index++)
            Positioned.directional(
              textDirection: Directionality.of(context),
              start: index * step,
              top: index * step,
              child: Container(
                width: diameter,
                height: diameter,
                padding: const EdgeInsets.all(1.5),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  shape: BoxShape.circle,
                ),
                child: CharacterAvatar(
                  character: characters[ids[index]],
                  radius: (diameter - 3) / 2,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
