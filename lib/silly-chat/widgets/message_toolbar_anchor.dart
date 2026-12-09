import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import 'message_presentation.dart';

/// 工具栏叠放在消息容器底部，超出视口时仅在所属消息范围内向上吸附。
/// 延续旧版的 24px 选中留白与淡入淡出，不翻到消息上方。
class MessageToolbarAnchor extends StatelessWidget {
  const MessageToolbarAnchor({
    super.key,
    required this.visible,
    required this.side,
    required this.toolbar,
    required this.child,
  });

  final bool visible;
  final MessageSide side;
  final Widget toolbar;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        AnimatedPadding(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCirc,
          padding: EdgeInsets.only(bottom: visible ? 24 : 0),
          child: child,
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !visible,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: visible ? 1 : 0,
              child: _ToolbarPositioner(
                position: Scrollable.maybeOf(context)?.position,
                side: side,
                child: toolbar,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ToolbarPositioner extends SingleChildRenderObjectWidget {
  const _ToolbarPositioner({
    required this.position,
    required this.side,
    required super.child,
  });

  final ScrollPosition? position;
  final MessageSide side;

  @override
  _RenderToolbarPositioner createRenderObject(BuildContext context) =>
      _RenderToolbarPositioner(position, side);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderToolbarPositioner renderObject,
  ) {
    renderObject.update(position, side);
  }
}

class _RenderToolbarPositioner extends RenderShiftedBox {
  _RenderToolbarPositioner(this._position, this._side) : super(null);

  ScrollPosition? _position;
  MessageSide _side;

  void update(ScrollPosition? position, MessageSide side) {
    if (_position != position) {
      if (attached) _position?.removeListener(_scrolled);
      _position = position;
      if (attached) _position?.addListener(_scrolled);
    }
    _side = side;
    _scrolled();
  }

  void _scrolled() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _position?.addListener(_scrolled);
  }

  @override
  void detach() {
    _position?.removeListener(_scrolled);
    super.detach();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    // 使用正文列的可用宽度，而非短气泡宽度；保留窄屏下的按钮换行。
    child?.layout(BoxConstraints(maxWidth: size.width), parentUsesSize: true);
  }

  Rect? get _viewportRect {
    final viewport = RenderAbstractViewport.maybeOf(this);
    if (viewport is! RenderBox) return null;
    final box = viewport as RenderBox;
    return MatrixUtils.transformRect(
      box.getTransformTo(this),
      Offset.zero & box.size,
    );
  }

  Offset get _offset {
    if (child == null) return Offset.zero;
    final x =
        _side == MessageSide.outgoing ? size.width - child!.size.width : 0.0;
    final bottom = size.height - child!.size.height;
    final viewport = _viewportRect;
    // 只补偿容器底部超出视口的距离；不作顶部避让或上下翻转。
    // 最大上移量限制为容器内剩余高度，短消息随容器一起滚出视口。
    final shift =
        viewport == null
            ? 0.0
            : (size.height - viewport.bottom).clamp(0.0, math.max(0.0, bottom));
    return Offset(x, bottom - shift);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child != null) context.paintChild(child!, offset + _offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (child == null) return false;
    return result.addWithPaintOffset(
      offset: _offset,
      position: position,
      hitTest:
          (result, transformed) =>
              child!.hitTest(result, position: transformed),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final offset = _offset;
    transform.translateByDouble(offset.dx, offset.dy, 0, 1);
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    final viewport = _viewportRect;
    if (child != null &&
        (viewport == null || viewport.overlaps(_offset & child!.size))) {
      super.visitChildrenForSemantics(visitor);
    }
  }
}
