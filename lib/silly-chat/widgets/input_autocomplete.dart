import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// 一个输入触发器的配置。查询规则、候选数据及选择后的输入修改由调用方提供。
///
/// 用 [InputTrigger.of] 构造：泛型只用于约束调用方参数，内部以 `Object`
/// 存档回调，避免把 `InputTrigger<A>` 当成 `InputTrigger<Object>` 时的函数参数型变错误。
class InputTrigger {
  InputTrigger._({
    required this.queryFor,
    required this.optionsFor,
    required this.buildOption,
    required this.onSelected,
    this.placeholderBuilder,
    this.optionHeight = 36,
  });

  static InputTrigger of<T extends Object>({
    required String? Function(TextEditingValue value) queryFor,
    required Iterable<T> Function(String query) optionsFor,
    required Widget Function(BuildContext context, T option) optionBuilder,
    required ValueChanged<T> onSelected,
    WidgetBuilder? placeholderBuilder,
    double optionHeight = 36,
  }) => InputTrigger._(
    queryFor: queryFor,
    optionsFor: (query) => optionsFor(query).cast<Object>(),
    buildOption: (context, option) => optionBuilder(context, option as T),
    onSelected: (option) => onSelected(option as T),
    placeholderBuilder: placeholderBuilder,
    optionHeight: optionHeight,
  );

  /// 返回查询文本表示正在触发，返回 null 表示不触发。
  final String? Function(TextEditingValue value) queryFor;
  final Iterable<Object> Function(String query) optionsFor;
  final Widget Function(BuildContext context, Object option) buildOption;
  final ValueChanged<Object> onSelected;

  /// 无候选或被过滤空时的提示内容。
  final WidgetBuilder? placeholderBuilder;

  /// 单条候选高度；两行内容需要更高的行高。
  final double optionHeight;
}

/// 输入区上方的补全浮层，可同时挂多个互斥触发器，按列表顺序取第一个命中的。
class InputAutocomplete extends StatefulWidget {
  const InputAutocomplete({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.triggers,
    required this.child,
    this.enabled = true,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final List<InputTrigger> triggers;
  final Widget child;
  final bool enabled;

  @override
  State<InputAutocomplete> createState() => _InputAutocompleteState();
}

class _InputAutocompleteState extends State<InputAutocomplete> {
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  final _anchor = GlobalKey();
  final _scroll = ScrollController();
  int _selected = 0;
  String? _dismissedText;
  bool _scheduled = false;

  ({InputTrigger trigger, String query})? get _active {
    if (!widget.enabled || !widget.focusNode.hasFocus) return null;
    if (_dismissedText == widget.controller.text) return null;
    for (final trigger in widget.triggers) {
      final query = trigger.queryFor(widget.controller.value);
      if (query != null) return (trigger: trigger, query: query);
    }
    return null;
  }

  bool get _open => _active != null;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refresh);
    widget.focusNode.addListener(_refresh);
    _syncOverlay();
  }

  @override
  void didUpdateWidget(covariant InputAutocomplete oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.enabled && widget.enabled) _dismissedText = null;
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_refresh);
      widget.controller.addListener(_refresh);
      _dismissedText = null;
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_refresh);
      widget.focusNode.addListener(_refresh);
    }
    _syncOverlay();
  }

  void _refresh() {
    if (_dismissedText != widget.controller.text) _dismissedText = null;
    setState(() => _selected = 0);
    if (_scroll.hasClients && _scroll.offset != 0) _scroll.jumpTo(0);
    _syncOverlay();
  }

  void _syncOverlay() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      if (_open) {
        _portal.show();
      } else {
        _portal.hide();
      }
    });
  }

  void _dismiss() {
    setState(() => _dismissedText = widget.controller.text);
    _portal.hide();
  }

  void _select(InputTrigger trigger, Object option) {
    _dismiss();
    trigger.onSelected(option);
    // 选择后保持关闭：插入文本本身带有触发符号时也不会立刻重新打开。
    _dismissedText = widget.controller.text;
    widget.focusNode.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final active = _active;
    if (active == null ||
        !widget.controller.value.composing.isCollapsed ||
        (event is! KeyDownEvent && event is! KeyRepeatEvent) ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isAltPressed) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _dismiss();
      return KeyEventResult.handled;
    }
    final options = active.trigger.optionsFor(active.query).toList();
    if (options.isEmpty) return KeyEventResult.ignored;
    final index = _selected.clamp(0, options.length - 1);
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      if (HardwareKeyboard.instance.isShiftPressed)
        return KeyEventResult.ignored;
      _select(active.trigger, options[index]);
      return KeyEventResult.handled;
    }
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      _ => 0,
    };
    if (direction == 0) return KeyEventResult.ignored;
    setState(() => _selected = (index + direction) % options.length);
    final height = active.trigger.optionHeight;
    if (_scroll.hasClients) {
      final top = _selected * height;
      final bottom = top + height;
      final position = _scroll.position;
      if (top < position.pixels) {
        _scroll.jumpTo(top);
      } else if (bottom > position.pixels + position.viewportDimension) {
        _scroll.jumpTo(
          (bottom - position.viewportDimension).clamp(
            0.0,
            position.maxScrollExtent,
          ),
        );
      }
    }
    return KeyEventResult.handled;
  }

  Widget _overlay(BuildContext context) {
    final active = _active;
    if (active == null) return const SizedBox.shrink();
    final box = _anchor.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return const SizedBox.shrink();
    final available =
        box.localToGlobal(Offset.zero).dy -
        MediaQuery.paddingOf(context).top -
        12;
    if (available <= 0) return const SizedBox.shrink();
    final trigger = active.trigger;
    final height = trigger.optionHeight;
    final options = trigger.optionsFor(active.query).toList();
    final selected = _selected.clamp(0, math.max(0, options.length - 1));
    return Positioned(
      top: 0,
      left: 0,
      width: math.min(320, box.size.width),
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: Alignment.topLeft,
        followerAnchor: Alignment.bottomLeft,
        offset: const Offset(0, -4),
        child: TextFieldTapRegion(
          child: Material(
            key: const ValueKey('input-autocomplete'),
            elevation: 4,
            borderRadius: BorderRadius.circular(10),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.min(height * 5, available),
              ),
              child:
                  options.isEmpty
                      ? SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child:
                            trigger.placeholderBuilder?.call(context) ??
                            const Text('没有匹配项'),
                      )
                      : ListView.builder(
                        controller: _scroll,
                        shrinkWrap: true,
                        padding: EdgeInsets.zero,
                        itemExtent: height,
                        itemCount: options.length,
                        itemBuilder:
                            (context, index) => Semantics(
                              selected: index == selected,
                              child: InkWell(
                                canRequestFocus: false,
                                onTap: () => _select(trigger, options[index]),
                                child: Ink(
                                  color:
                                      index == selected
                                          ? Theme.of(
                                            context,
                                          ).colorScheme.secondaryContainer
                                          : null,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: trigger.buildOption(
                                      context,
                                      options[index],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                      ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onKeyEvent: _onKey,
    child: OverlayPortal(
      controller: _portal,
      overlayChildBuilder: _overlay,
      child: CompositedTransformTarget(
        key: _anchor,
        link: _link,
        child: widget.child,
      ),
    ),
  );

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    widget.focusNode.removeListener(_refresh);
    _scroll.dispose();
    super.dispose();
  }
}
