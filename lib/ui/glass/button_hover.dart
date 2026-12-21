import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'compat.dart';
import 'navigation_dock.dart';

/// 桌面端工具栏按钮悬停反馈外壳。
///
/// - 单个按钮（`grouped == false`）委托给 [ElasticHover] 提供轻微悬停抬升；
/// - 多按钮组（`grouped == true`）在组内渲染一枚随光标平滑滑移的胶囊柔光背板。
class GlassHoverGroup extends StatefulWidget {
  const GlassHoverGroup({super.key, required this.child, this.grouped = true});

  final Widget child;
  final bool grouped;

  @override
  State<GlassHoverGroup> createState() => _GlassHoverGroupState();
}

class _GlassHoverGroupState extends State<GlassHoverGroup>
    with TickerProviderStateMixin {
  static const _hoverAlpha = 0.08;
  static const _pillInset = EdgeInsets.symmetric(horizontal: 2, vertical: 4);

  final _hostKey = GlobalKey();
  late final AnimationController _glide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 170),
    value: 1,
  );
  late final AnimationController _visibility = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
    reverseDuration: const Duration(milliseconds: 140),
  );
  late final Listenable _repaint = Listenable.merge([_glide, _visibility]);

  Object? _activeSlot;
  RenderBox? _activeBox;
  Rect? _startRect;
  Rect? _lastPaintedRect;
  bool _reduceMotion = false;

  @override
  void dispose() {
    _glide.dispose();
    _visibility.dispose();
    super.dispose();
  }

  void _onSlotEnter(Object slot, RenderBox box) {
    _activeSlot = slot;
    _activeBox = box;
    if (_visibility.value < 0.01 || _reduceMotion || _lastPaintedRect == null) {
      _startRect = null;
      _glide.value = 1;
    } else {
      _startRect = _lastPaintedRect;
      _glide.forward(from: 0);
    }
    _visibility.forward();
  }

  void _onSlotExit(Object slot) {
    if (!identical(_activeSlot, slot)) return;
    _activeSlot = null;
    _activeBox = null;
    _startRect = _lastPaintedRect;
    _visibility.reverse();
  }

  Rect? _measureSlotRect() {
    final box = _activeBox;
    final host = _hostKey.currentContext?.findRenderObject();
    if (box == null || !box.attached || !box.hasSize || host is! RenderBox) {
      return null;
    }
    var rect = MatrixUtils.transformRect(
      box.getTransformTo(host),
      Offset.zero & box.size,
    );
    RenderObject child = box;
    for (var node = box.parent; node != null && !identical(node, host);) {
      final clip = node.describeApproximatePaintClip(child);
      if (clip != null) {
        rect = rect.intersect(
          MatrixUtils.transformRect(node.getTransformTo(host), clip),
        );
      }
      child = node;
      node = node.parent;
    }
    return _pillInset.deflateRect(rect);
  }

  Rect? _currentRect() {
    if (_visibility.value < 0.01) {
      _lastPaintedRect = null;
      return null;
    }
    final target = _measureSlotRect();
    final origin = _startRect;
    final t = Curves.easeOutCubic.transform(_glide.value);
    final rect = target == null
        ? origin
        : origin == null
        ? target
        : Rect.lerp(origin, target, t);
    _lastPaintedRect = rect;
    return rect;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.grouped) return ElasticHover(child: widget.child);
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion && _glide.isAnimating) {
      _glide.value = 1;
    }
    final baseStyle = IconButtonTheme.of(context).style ?? const ButtonStyle();
    return IconButtonTheme(
      data: IconButtonThemeData(
        style: baseStyle.copyWith(
          backgroundBuilder: (context, states, child) => _HoverTrackSlot(
            enabled: !states.contains(WidgetState.disabled),
            onEnter: _onSlotEnter,
            onExit: _onSlotExit,
            child: child!,
          ),
        ),
      ),
      child: Stack(
        key: _hostKey,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _HoverPillPainter(
                  repaint: _repaint,
                  rectOf: _currentRect,
                  opacityOf: () =>
                      _hoverAlpha *
                      Curves.easeOutCubic.transform(_visibility.value),
                  color: context.colorScheme.onSurface,
                ),
              ),
            ),
          ),
          widget.child,
        ],
      ),
    );
  }
}

class _HoverPillPainter extends CustomPainter {
  _HoverPillPainter({
    required super.repaint,
    required this.rectOf,
    required this.opacityOf,
    required this.color,
  });

  final Rect? Function() rectOf;
  final double Function() opacityOf;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = rectOf();
    final alpha = opacityOf();
    if (rect == null || rect.width <= 0 || rect.height <= 0 || alpha <= 0) {
      return;
    }
    canvas.drawPath(
      AppShape.full.getOuterPath(rect),
      Paint()..color = color.withValues(alpha: alpha),
    );
  }

  @override
  bool shouldRepaint(_HoverPillPainter oldDelegate) =>
      color != oldDelegate.color;
}

class _HoverTrackSlot extends StatefulWidget {
  const _HoverTrackSlot({
    required this.enabled,
    required this.onEnter,
    required this.onExit,
    required this.child,
  });

  final bool enabled;
  final void Function(Object slot, RenderBox box) onEnter;
  final ValueChanged<Object> onExit;
  final Widget child;

  @override
  State<_HoverTrackSlot> createState() => _HoverTrackSlotState();
}

class _HoverTrackSlotState extends State<_HoverTrackSlot> {
  void _handleEnter(PointerEnterEvent event) {
    if (!widget.enabled || event.kind == PointerDeviceKind.touch) return;
    final box = context.findRenderObject();
    if (box is RenderBox) {
      widget.onEnter(this, box);
    }
  }

  void _handleExit(PointerExitEvent event) => widget.onExit(this);

  @override
  void didUpdateWidget(_HoverTrackSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      widget.onExit(this);
    }
  }

  @override
  void dispose() {
    widget.onExit(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    opaque: false,
    onEnter: _handleEnter,
    onExit: _handleExit,
    child: widget.child,
  );
}
