import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// 保留子树的右侧抽屉：宽屏并排显示，窄屏遮罩覆盖并支持触摸滑动关闭。
class SideDrawerLayout extends StatefulWidget {
  const SideDrawerLayout({
    super.key,
    required this.open,
    required this.onClose,
    required this.body,
    required this.drawer,
    this.maxWidth = 420,
  }) : assert(maxWidth > 0);

  final bool open;
  final VoidCallback onClose;
  final Widget body;
  final Widget drawer;
  final double maxWidth;

  @override
  State<SideDrawerLayout> createState() => _SideDrawerLayoutState();
}

class _SideDrawerLayoutState extends State<SideDrawerLayout>
    with SingleTickerProviderStateMixin {
  final _drawerFocus = FocusScopeNode();
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 246),
    value: widget.open ? 1 : 0,
  );

  @override
  void initState() {
    super.initState();
    if (widget.open) _focusDrawer();
  }

  void _focusDrawer() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.open) _drawerFocus.requestScopeFocus();
    });
  }

  @override
  void didUpdateWidget(SideDrawerLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open != oldWidget.open) {
      _animate(widget.open);
      if (widget.open) {
        _focusDrawer();
      } else {
        _drawerFocus.unfocus();
      }
    }
  }

  void _animate(bool open) {
    if (open) {
      _animation.animateTo(1, curve: Curves.easeOutCubic);
    } else {
      _animation.animateBack(0, curve: Curves.easeOutCubic);
    }
  }

  void _close() {
    if (!widget.open) return;
    _drawerFocus.unfocus();
    widget.onClose();
  }

  void _endDrag(DragEndDetails details) {
    final speed = details.primaryVelocity ?? 0;
    final close = speed.abs() > 365 ? speed > 0 : _animation.value < .5;
    if (close) {
      _close();
    } else {
      _animate(true);
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    _drawerFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !widget.open,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _close();
    },
    child: CallbackShortcuts(
      bindings: {
        if (widget.open)
          const SingleActivator(LogicalKeyboardKey.escape): _close,
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          final width = math.min(widget.maxWidth, constraints.maxWidth * .9);
          return AnimatedBuilder(
            animation: _animation,
            builder: (context, _) {
              final visible = widget.open || _animation.value > 0;
              final blocked = !wide && visible;
              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    right: wide ? width * _animation.value : 0,
                    child: ExcludeFocus(
                      excluding: blocked,
                      child: ExcludeSemantics(
                        excluding: blocked,
                        child: widget.body,
                      ),
                    ),
                  ),
                  if (blocked)
                    ModalBarrier(
                      color: Colors.black.withValues(
                        alpha: .54 * _animation.value,
                      ),
                      onDismiss: _close,
                      semanticsLabel: '收起侧边栏',
                    ),
                  Positioned(
                    top: 0,
                    bottom: 0,
                    right: -width * (1 - _animation.value),
                    width: width,
                    // 动画结束后只隐藏子树，草稿、附件与滚动位置仍留在 Widget 内。
                    child: Offstage(
                      offstage: !visible,
                      child: TickerMode(
                        enabled: visible,
                        child: IgnorePointer(
                          ignoring: !widget.open,
                          child: ExcludeFocus(
                            excluding: !widget.open,
                            child: FocusScope(
                              node: _drawerFocus,
                              child: GestureDetector(
                                supportedDevices: const {
                                  PointerDeviceKind.touch,
                                },
                                onHorizontalDragStart:
                                    wide ? null : (_) => _animation.stop(),
                                onHorizontalDragUpdate:
                                    wide
                                        ? null
                                        : (details) {
                                          _animation.value -=
                                              (details.primaryDelta ?? 0) /
                                              width;
                                        },
                                onHorizontalDragEnd: wide ? null : _endDrag,
                                onHorizontalDragCancel:
                                    wide ? null : () => _animate(widget.open),
                                child: widget.drawer,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    ),
  );
}
