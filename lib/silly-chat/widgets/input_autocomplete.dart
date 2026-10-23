import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 输入区上方的补全浮层。触发规则、候选数据及选择后的输入修改由调用方提供。
class InputAutocomplete<T extends Object> extends StatefulWidget {
  const InputAutocomplete({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.queryFor,
    required this.optionsFor,
    required this.optionBuilder,
    required this.onSelected,
    required this.child,
    this.enabled = true,
    this.placeholderBuilder,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String? Function(TextEditingValue) queryFor;
  final Iterable<T> Function(String query) optionsFor;
  final Widget Function(BuildContext context, T option) optionBuilder;
  final ValueChanged<T> onSelected;
  final Widget child;
  final bool enabled;
  final WidgetBuilder? placeholderBuilder;

  @override
  State<InputAutocomplete<T>> createState() => _InputAutocompleteState<T>();
}

class _InputAutocompleteState<T extends Object>
    extends State<InputAutocomplete<T>> {
  static const _optionHeight = 36.0;
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  final _anchor = GlobalKey();
  final _scroll = ScrollController();
  int _selected = 0;
  String? _dismissedText;
  bool _scheduled = false;

  String? get _query => widget.queryFor(widget.controller.value);
  bool get _open =>
      widget.enabled &&
      widget.focusNode.hasFocus &&
      _query != null &&
      _dismissedText != widget.controller.text;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refresh);
    widget.focusNode.addListener(_refresh);
    _syncOverlay();
  }

  @override
  void didUpdateWidget(covariant InputAutocomplete<T> oldWidget) {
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

  void _select(T option) {
    _dismiss();
    widget.onSelected(option);
    widget.focusNode.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!_open ||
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
    final options = widget.optionsFor(_query!).toList();
    if (options.isEmpty) return KeyEventResult.ignored;
    final index = _selected.clamp(0, options.length - 1);
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      if (HardwareKeyboard.instance.isShiftPressed)
        return KeyEventResult.ignored;
      _select(options[index]);
      return KeyEventResult.handled;
    }
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      _ => 0,
    };
    if (direction == 0) return KeyEventResult.ignored;
    setState(() => _selected = (index + direction) % options.length);
    if (_scroll.hasClients) {
      final top = _selected * _optionHeight;
      final bottom = top + _optionHeight;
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
    if (!_open) return const SizedBox.shrink();
    final box = _anchor.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return const SizedBox.shrink();
    final available =
        box.localToGlobal(Offset.zero).dy -
        MediaQuery.paddingOf(context).top -
        12;
    if (available <= 0) return const SizedBox.shrink();
    final options = widget.optionsFor(_query!).toList();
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
              constraints: BoxConstraints(maxHeight: math.min(180, available)),
              child:
                  options.isEmpty
                      ? SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child:
                            widget.placeholderBuilder?.call(context) ??
                            const Text('没有匹配项'),
                      )
                      : ListView.builder(
                        controller: _scroll,
                        shrinkWrap: true,
                        padding: EdgeInsets.zero,
                        itemExtent: _optionHeight,
                        itemCount: options.length,
                        itemBuilder:
                            (context, index) => Semantics(
                              selected: index == selected,
                              child: InkWell(
                                canRequestFocus: false,
                                onTap: () => _select(options[index]),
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
                                    child: widget.optionBuilder(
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
