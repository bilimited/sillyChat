import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// 一次锚定采样：被锚定的子节点，以及它在滚动空间里的位置。
typedef ScrollAnchorSample = ({RenderBox target, double offset});

/// 让滚动位置在内容尺寸变化时保持视口里的内容不动。
///
/// 倒序列表（`reverse: true`）把滚动原点放在最新一条消息的边缘，因此只要底部
/// 内容变高（新消息、流式输出、图片加载完成），所有旧消息在滚动空间里都会整体
/// 位移，而 `pixels` 保持不变，用户正在读的内容就被顶走。这里在
/// [ScrollPosition.correctForNewDimensions] 中按锚点位移补偿 `pixels`，并返回
/// false 让视口在同一帧用新位置重排，避免下一帧才纠正带来的抖动。
///
/// 锚点取视口里最靠上的一条：在它下方增长时才补偿；在它上方增长时视口内容本来
/// 就不动，补偿量自然为 0。停在底部（`pixels` 接近 0）时不补偿，继续贴住最新
/// 消息。
class ScrollAnchorController extends ScrollController {
  ScrollAnchorController({
    this.followThreshold = 32,
    super.initialScrollOffset,
    super.keepScrollOffset,
  });

  /// 距底部小于这个距离时视为贴底，不做补偿。
  final double followThreshold;

  /// 当前锚点。只在布局稳定后重新挑选，内容变化那一帧沿用旧锚点测量位移。
  ScrollAnchorSample? _anchor;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _AnchoredScrollPosition(
    controller: this,
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
    oldPosition: oldPosition,
    debugLabel: debugLabel,
  );

  /// 布局稳定后确认锚点：仍在视口内就沿用，否则改取视口里最靠上的一条。
  void sample(ScrollContext context, double pixels, double extent) {
    final sliver = _sliverOf(context);
    if (sliver == null) return;
    final anchor = _anchor;
    if (anchor != null && anchor.target.parent == sliver) {
      final offset = _offsetOf(anchor.target);
      if (offset != null && offset >= pixels && offset <= pixels + extent) {
        _anchor = (target: anchor.target, offset: offset);
        return;
      }
    }
    // 视口里最靠上的一条：位置最大、但下沿仍在视口内。
    RenderBox? picked;
    var pickedOffset = double.negativeInfinity;
    for (
      var child = sliver.firstChild;
      child != null;
      child = sliver.childAfter(child)
    ) {
      final offset = _offsetOf(child);
      if (offset == null || offset < pixels || offset > pixels + extent) {
        continue;
      }
      if (offset > pickedOffset) {
        picked = child;
        pickedOffset = offset;
      }
    }
    _anchor = picked == null ? null : (target: picked, offset: pickedOffset);
  }

  /// 内容变化时测量锚点移动了多少。只要节点还在列表里就读得到，不要求它仍在
  /// 视口内——位移本身就可能把它推出视口。
  double? measure(ScrollAnchorSample anchor) =>
      anchor.target.parent is RenderSliver ? _offsetOf(anchor.target) : null;

  /// 子节点在滚动空间里的位置，与当前 `pixels` 无关，两次采样之差就是内容位移。
  /// 不读 `size`：布局过程中读子节点尺寸会触发 debug 断言。
  static double? _offsetOf(RenderBox child) {
    final data = child.parentData;
    return data is SliverMultiBoxAdaptorParentData ? data.layoutOffset : null;
  }

  /// 列表本体：滚动视图子树里第一个多子节点 sliver。
  static RenderSliverMultiBoxAdaptor? _sliverOf(ScrollContext context) {
    final root = context.storageContext.findRenderObject();
    if (root == null) return null;
    return _descendant(
          root,
          (node) => node is RenderSliverMultiBoxAdaptor,
        )
        as RenderSliverMultiBoxAdaptor?;
  }

  static RenderObject? _descendant(
    RenderObject root,
    bool Function(RenderObject) test,
  ) {
    if (test(root)) return root;
    RenderObject? found;
    root.visitChildren((child) => found ??= _descendant(child, test));
    return found;
  }
}

class _AnchoredScrollPosition extends ScrollPositionWithSingleContext {
  _AnchoredScrollPosition({
    required this.controller,
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  final ScrollAnchorController controller;

  static const _tolerance = 0.01;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final accepted = super.applyContentDimensions(
      minScrollExtent,
      maxScrollExtent,
    );
    // 布局被接受才重新确认锚点，否则这一帧还会重排，读数不可靠。
    if (accepted) controller.sample(context, pixels, viewportDimension);
    return accepted;
  }

  @override
  bool correctForNewDimensions(
    ScrollMetrics oldPosition,
    ScrollMetrics newPosition,
  ) {
    final anchor = controller._anchor;
    if (pixels > controller.followThreshold && anchor != null) {
      final offset = controller.measure(anchor);
      if (offset != null) {
        final delta = offset - anchor.offset;
        if (delta.abs() > _tolerance) {
          // 先记下新位置，重排时比对结果为 0，避免反复纠正。
          controller._anchor = (target: anchor.target, offset: offset);
          correctPixels(pixels + delta);
          // 返回 false 让视口在同一帧用新位置重排，避免先画错再纠正。
          return false;
        }
      }
    }
    return super.correctForNewDimensions(oldPosition, newPosition);
  }
}
