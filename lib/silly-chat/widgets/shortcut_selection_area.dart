import 'package:material_ui/material_ui.dart';

/// 为选区菜单追加「添加到快捷指令」。
///
/// 选中文本通过 [SelectionArea.onSelectionChanged] 缓存，菜单项按需读取，
/// 不会因为每次拖动选区重建正文。
class ShortcutSelectionArea extends StatefulWidget {
  const ShortcutSelectionArea({
    super.key,
    required this.child,
    this.onAddShortcut,
  });

  final Widget child;
  final ValueChanged<String>? onAddShortcut;

  @override
  State<ShortcutSelectionArea> createState() => _ShortcutSelectionAreaState();
}

class _ShortcutSelectionAreaState extends State<ShortcutSelectionArea> {
  String _selected = '';

  @override
  Widget build(BuildContext context) => SelectionArea(
    onSelectionChanged: (content) => _selected = content?.plainText ?? '',
    contextMenuBuilder: (context, state) {
      final items = [...state.contextMenuButtonItems];
      final onAddShortcut = widget.onAddShortcut;
      // 菜单显示时取快照：按下按钮可能先清除选区，此时 _selected 已为空。
      final selected = _selected.trim();
      if (onAddShortcut != null && selected.isNotEmpty) {
        items.add(
          ContextMenuButtonItem(
            label: '添加到快捷指令',
            onPressed: () {
              state.hideToolbar();
              onAddShortcut(selected);
            },
          ),
        );
      }
      return AdaptiveTextSelectionToolbar.buttonItems(
        anchors: state.contextMenuAnchors,
        buttonItems: items,
      );
    },
    child: widget.child,
  );
}
