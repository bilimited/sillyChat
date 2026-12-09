import 'dart:math' as math;
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../models/character.dart';
import 'character_avatar.dart';

/// 沿用旧版的圆形角色选择器；成员较多时分页，避免头像相互遮挡。
class CharacterWheel extends StatefulWidget {
  const CharacterWheel({
    super.key,
    required this.characters,
    required this.onCharacterSelected,
  });

  final List<Character> characters;
  final ValueChanged<Character> onCharacterSelected;

  @override
  State<CharacterWheel> createState() => _CharacterWheelState();
}

class _CharacterWheelState extends State<CharacterWheel> {
  static const _pageSize = 8;
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final pages = math.max(1, (widget.characters.length / _pageSize).ceil());
    final page = math.min(_page, pages - 1);
    final members =
        widget.characters.skip(page * _pageSize).take(_pageSize).toList();
    return LayoutBuilder(
      builder: (context, constraints) {
        final diameter = math.min(
          320.0,
          math.min(constraints.maxWidth, constraints.maxHeight),
        );
        final center = diameter / 2;
        final orbit = diameter * .33;
        return SizedBox.square(
          dimension: diameter,
          child: Stack(
            children: [
              Positioned.fill(
                child: ClipOval(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                    child: ColoredBox(
                      color: colors.surfaceContainerHighest.withValues(
                        alpha: .7,
                      ),
                    ),
                  ),
                ),
              ),
              if (members.isEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(48),
                    child: Text('没有可发言的成员，请先编辑群聊', textAlign: TextAlign.center),
                  ),
                ),
              for (var i = 0; i < members.length; i++)
                Positioned(
                  left:
                      center +
                      orbit * math.cos(2 * math.pi * i / members.length) -
                      36,
                  top:
                      center +
                      orbit * math.sin(2 * math.pi * i / members.length) -
                      37,
                  width: 72,
                  child: Tooltip(
                    message: members[i].name,
                    child: Semantics(
                      button: true,
                      child: InkWell(
                        key: ValueKey('speak-as-${members[i].id}'),
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => widget.onCharacterSelected(members[i]),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: colors.primary,
                              ),
                              child: CharacterAvatar(
                                character: members[i],
                                radius: 23,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              members[i].name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: colors.primary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (pages > 1)
                Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: '上一页成员',
                        visualDensity: VisualDensity.compact,
                        onPressed:
                            page > 0
                                ? () => setState(() => _page = page - 1)
                                : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Text('${page + 1}/$pages'),
                      IconButton(
                        tooltip: '下一页成员',
                        visualDensity: VisualDensity.compact,
                        onPressed:
                            page + 1 < pages
                                ? () => setState(() => _page = page + 1)
                                : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
