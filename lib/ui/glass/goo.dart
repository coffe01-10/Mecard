// ignore_for_file: prefer_initializing_formals
// Adapted from FlClash v0.9.2 (GPL-3.0). See third_party/GPL-3.0/NOTICE.md.
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';

import 'liquid_glass.dart';
import 'navigation_dock.dart';

// At rest no closer than buttons stand in a bar, so none bulges toward its
// neighbor until a press swells it, as iOS 27 merges a search field it swells
// with its cancel button.
const double _restBlend = 8;
const double _pressBlend = 8;
const double _neckStep = 0.5;

/// Draws the [GooPane]s below, pills in rows, as one surface that flows
/// together where two neighbors in a row come close, as iOS 27 draws controls
/// whose glass shares a container. `TonalButtonTheme` and `TonalButtonGroup`
/// below put their buttons on panes.
class GooSurface extends StatelessWidget {
  const GooSurface({
    super.key,
    this.glass,
    required this.color,
    this.shadows = const [],
    required this.child,
  });

  final LiquidGlassStyle? glass;
  final Color color;

  /// Cast only outside the surface, as one under glass would show through.
  final List<BoxShadow> shadows;
  final Widget child;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GooScope>() != null;

  /// 当内部按钮通过透明度隐藏或恢复显示（如玻璃菜单弹出期间）时通知表面重绘。
  static void notifyVisibilityChanged(BuildContext context) {
    final surface = context.findAncestorRenderObjectOfType<_RenderGooSurface>();
    surface?.markNeedsPaint();
    final modernSurface = context
        .findAncestorRenderObjectOfType<_RenderModernGooBridge>();
    modernSurface?.markNeedsPaint();
  }

  /// The last painted contour, for checking actual joins during a gesture.
  @visibleForTesting
  static Path? debugPaintedOutlineOf(BuildContext context) {
    final render = context.findRenderObject();
    if (render is _RenderGooSurface) return render._outline?.path;
    if (render is _RenderModernGooBridge) return render._outline?.path;
    return null;
  }

  static const buttonStyle = ButtonStyle(
    backgroundColor: WidgetStatePropertyAll(Colors.transparent),
    backgroundBuilder: _paneBehind,
  );

  static Widget _paneBehind(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) => GooPane(child: child);

  @override
  Widget build(BuildContext context) {
    if (glass != null && LiquidGlassScope.modernOf(context)) {
      return _GooScope(
        modernStyle: glass,
        child: _ModernGooBridgeBox(
          glass: glass!,
          brightness: Theme.of(context).brightness,
          child: child,
        ),
      );
    }
    return _GooScope(
      child: _GooSurfaceBox(
        glass: glass,
        color: color,
        shadows: shadows,
        child: child,
      ),
    );
  }
}

class _GooScope extends InheritedWidget {
  const _GooScope({this.modernStyle, required super.child});
  final LiquidGlassStyle? modernStyle;

  @override
  bool updateShouldNotify(_GooScope oldWidget) =>
      modernStyle != oldWidget.modernStyle;
}

/// A pill of the [GooSurface] above, swelling with the presses around it.
class GooPane extends StatelessWidget {
  const GooPane({super.key, this.child});
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final style = context
        .dependOnInheritedWidgetOfExactType<_GooScope>()
        ?.modernStyle;
    if (style == null) {
      return _GooMarker(child: child);
    }
    // 保留各自独立的新版玻璃胶囊外观与精确尺寸，同时注册到 _RenderModernGooBridge；
    // 静止零开销，相邻胶囊在按压或拖动靠近时平滑生出液态连接水桥。
    return _GooMarker(
      child: LiquidGlass(style: style, child: child),
    );
  }
}

class _GooMarker extends SingleChildRenderObjectWidget {
  const _GooMarker({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGooPane();
}

class _RenderGooPane extends RenderProxyBox {
  _RenderGooSurface? _surface;
  _RenderModernGooBridge? _modernBridge;
  VoidCallback? _unfollow;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    for (var node = parent; node != null; node = node.parent) {
      if (node is _RenderGooSurface) {
        _surface = node.._panes.add(this);
        _unfollow = ElasticPress.followPresses(this, node.markNeedsPaint);
        node.markNeedsPaint();
        return;
      }
      if (node is _RenderModernGooBridge) {
        _modernBridge = node.._panes.add(this);
        _unfollow = ElasticPress.followPresses(this, node.markNeedsPaint);
        node.markNeedsPaint();
        return;
      }
    }
  }

  @override
  void detach() {
    _unfollow?.call();
    _unfollow = null;
    _surface
      ?.._panes.remove(this)
      ..markNeedsPaint();
    _surface = null;
    _modernBridge
      ?.._panes.remove(this)
      ..markNeedsPaint();
    _modernBridge = null;
    super.detach();
  }

  @override
  void performLayout() {
    super.performLayout();
    _surface?.markNeedsPaint();
    _modernBridge?.markNeedsPaint();
  }
}

/// 新版液态玻璃模式下的相邻胶囊水桥层：静止不改胶囊外形，拉近或按压膨胀时自动融合成水桥。
class _ModernGooBridgeBox extends SingleChildRenderObjectWidget {
  const _ModernGooBridgeBox({
    required this.glass,
    required this.brightness,
    super.child,
  });

  final LiquidGlassStyle glass;
  final Brightness brightness;

  @override
  _RenderModernGooBridge createRenderObject(BuildContext context) =>
      _RenderModernGooBridge(glass: glass, brightness: brightness);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderModernGooBridge renderObject,
  ) {
    renderObject
      ..glass = glass
      ..brightness = brightness;
  }
}

class _RenderModernGooBridge extends RenderProxyBox {
  _RenderModernGooBridge({
    required LiquidGlassStyle glass,
    required Brightness brightness,
  }) : _glass = glass,
       _brightness = brightness;

  final _panes = <_RenderGooPane>{};
  ({List<Rect> pills, List<double> blends, Path path})? _outline;

  LiquidGlassStyle _glass;
  set glass(LiquidGlassStyle value) {
    if (value == _glass) return;
    _glass = value;
    markNeedsPaint();
  }

  Brightness _brightness;
  set brightness(Brightness value) {
    if (value == _brightness) return;
    _brightness = value;
    markNeedsPaint();
  }

  bool _isHidden(RenderObject pane) {
    for (
      RenderObject? node = pane.parent;
      node != null && !identical(node, this);
      node = node.parent
    ) {
      if (node is RenderOpacity && node.opacity == 0) {
        return true;
      }
    }
    return false;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final panes = _RenderGooSurface._rows([
      for (final pane in _panes)
        if (pane.attached &&
            pane.hasSize &&
            !pane.size.isEmpty &&
            !_isHidden(pane))
          (
            rect: MatrixUtils.transformRect(
              pane.getTransformTo(this),
              Offset.zero & pane.size,
            ),
            lift: ElasticPress.liftOf(pane),
          ),
    ]);
    if (panes.length >= 2) {
      final pills = [for (final pane in panes) pane.rect];
      final blends = [
        for (var index = 1; index < panes.length; index++)
          _RenderGooSurface._inRow(panes[index - 1].rect, panes[index].rect)
              ? _restBlend +
                    _pressBlend *
                        math.max(panes[index - 1].lift, panes[index].lift)
              : 0.0,
      ];
      final necks = <Path>[];
      for (var index = 1; index < pills.length; index++) {
        final neck = _neck(pills[index - 1], pills[index], blends[index - 1]);
        if (neck != null) {
          // 仅保留两枚胶囊之间露出的连接颈，不覆盖胶囊自身的 AdaptiveGlass 高光与折射层。
          final leftPill = Path()
            ..addRSuperellipse(
              RSuperellipse.fromRectAndRadius(
                pills[index - 1],
                Radius.circular(pills[index - 1].shortestSide / 2),
              ),
            );
          final rightPill = Path()
            ..addRSuperellipse(
              RSuperellipse.fromRectAndRadius(
                pills[index],
                Radius.circular(pills[index].shortestSide / 2),
              ),
            );
          final trimmed = Path.combine(
            PathOperation.difference,
            Path.combine(PathOperation.difference, neck, leftPill),
            rightPill,
          );
          necks.add(trimmed);
        }
      }
      if (necks.isNotEmpty) {
        _outline = (
          pills: pills,
          blends: blends,
          path: gooOutline(pills, blends),
        );
        final canvas = context.canvas;
        final dark = _brightness == Brightness.dark;
        final fillPaint = Paint()
          ..color = _glass.tint.withValues(
            alpha: (_glass.tint.a * 0.92).clamp(0.18, 0.88),
          )
          ..style = PaintingStyle.fill
          ..isAntiAlias = true;
        final rimPaint = Paint()
          ..color = (dark ? Colors.white : Colors.white).withValues(
            alpha: dark ? 0.22 : 0.65,
          )
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.85
          ..isAntiAlias = true;
        canvas
          ..save()
          ..translate(offset.dx, offset.dy);
        for (final bridge in necks) {
          canvas
            ..drawPath(bridge, fillPaint)
            ..drawPath(bridge, rimPaint);
        }
        canvas.restore();
      } else {
        _outline = null;
      }
    } else {
      _outline = null;
    }
    super.paint(context, offset);
  }
}

class _GooSurfaceBox extends SingleChildRenderObjectWidget {
  const _GooSurfaceBox({
    required this.glass,
    required this.color,
    required this.shadows,
    super.child,
  });

  final LiquidGlassStyle? glass;
  final Color color;
  final List<BoxShadow> shadows;

  @override
  _RenderGooSurface createRenderObject(BuildContext context) =>
      _RenderGooSurface(glass: glass, color: color, shadows: shadows);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderGooSurface renderObject,
  ) {
    renderObject
      ..glass = glass
      ..color = color
      ..shadows = shadows;
  }
}

typedef _Placed = ({Rect rect, double lift});

class _RenderGooSurface extends RenderProxyBox {
  _RenderGooSurface({
    required LiquidGlassStyle? glass,
    required Color color,
    required List<BoxShadow> shadows,
  }) : _glass = glass,
       _color = color,
       _shadows = shadows;

  final _panes = <_RenderGooPane>{};
  late final _pane = LiquidGlassPane(markNeedsPaint);
  Offset? _touch;
  ({
    List<Rect> pills,
    List<double> blends,
    Path path,
    Path localPath,
    Rect bounds,
  })?
  _outline;

  LiquidGlassStyle? _glass;
  set glass(LiquidGlassStyle? value) {
    if (value == _glass) {
      return;
    }
    if ((value == null) != (_glass == null)) {
      markNeedsCompositingBitsUpdate();
    }
    _glass = value;
    markNeedsPaint();
  }

  Color _color;
  set color(Color value) {
    if (value == _color) {
      return;
    }
    _color = value;
    markNeedsPaint();
  }

  List<BoxShadow> _shadows;
  set shadows(List<BoxShadow> value) {
    if (listEquals(value, _shadows)) {
      return;
    }
    _shadows = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _glass != null;

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent || event is PointerMoveEvent) {
      _touch = event.localPosition;
    }
  }

  @override
  void dispose() {
    _pane.dispose();
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final panes = _rows([
      for (final pane in _panes)
        if (pane.attached &&
            pane.hasSize &&
            !pane.size.isEmpty &&
            !_isHidden(pane))
          (
            rect: MatrixUtils.transformRect(
              pane.getTransformTo(this),
              Offset.zero & pane.size,
            ),
            lift: ElasticPress.liftOf(pane),
          ),
    ]);
    final pills = [for (final pane in panes) pane.rect];
    if (pills.isEmpty) {
      _pane.clear();
      super.paint(context, offset);
      return;
    }
    final blends = [
      for (var index = 1; index < panes.length; index++)
        _inRow(panes[index - 1].rect, panes[index].rect)
            ? _restBlend +
                  _pressBlend *
                      math.max(panes[index - 1].lift, panes[index].lift)
            : 0.0,
    ];
    final bounds = pills.reduce((a, b) => a.expandToInclude(b));
    final cached = _outlineOf(pills, blends, bounds);
    final path = cached.path;
    final canvas = context.canvas;
    _paintShadows(canvas, path, bounds, offset);
    final glass = _glass;
    if (glass == null) {
      _pane.clear();
      canvas
        ..save()
        ..translate(offset.dx, offset.dy)
        ..drawPath(path, Paint()..color = _color)
        ..restore();
    } else {
      final pressed = panes.reduce((a, b) => b.lift > a.lift ? b : a);
      final touch = _touch;
      _pane.paint(
        context,
        bounds.shift(offset),
        shape: LiquidGlassGoo(cached.localPath, [
          for (final pill in pills) pill.shift(-bounds.topLeft),
        ], blends),
        style: glass,
        glow: LiquidGlassGlow(
          center:
              (touch != null && pressed.rect.contains(touch)
                  ? touch
                  : pressed.rect.center) -
              bounds.topLeft,
          reach: pressed.rect.height / math.sqrt2,
          strength: pressed.lift * 0.16,
        ),
      );
    }
    super.paint(context, offset);
  }

  bool _isHidden(RenderObject pane) {
    for (
      RenderObject? node = pane.parent;
      node != null && !identical(node, this);
      node = node.parent
    ) {
      if (node is RenderOpacity && node.opacity == 0) {
        return true;
      }
    }
    return false;
  }

  static bool _inRow(Rect a, Rect b) =>
      (a.center.dy - b.center.dy).abs() < math.min(a.height, b.height) / 2;

  /// [panes] in rows from the top, each from the left.
  static List<_Placed> _rows(List<_Placed> panes) {
    final rows = <List<_Placed>>[];
    for (final pane
        in panes
          ..removeWhere((pane) => pane.rect.isEmpty)
          ..sort((a, b) => a.rect.center.dy.compareTo(b.rect.center.dy))) {
      if (rows.isNotEmpty && _inRow(rows.last.first.rect, pane.rect)) {
        rows.last.add(pane);
      } else {
        rows.add([pane]);
      }
    }
    return [
      for (final row in rows)
        ...row..sort((a, b) => a.rect.center.dx.compareTo(b.rect.center.dx)),
    ];
  }

  ({
    List<Rect> pills,
    List<double> blends,
    Path path,
    Path localPath,
    Rect bounds,
  })
  _outlineOf(List<Rect> pills, List<double> blends, Rect bounds) {
    final outline = _outline;
    if (outline != null &&
        outline.bounds == bounds &&
        listEquals(outline.pills, pills) &&
        listEquals(outline.blends, blends)) {
      return outline;
    }
    final path = gooOutline(pills, blends);
    final next = (
      pills: pills,
      blends: blends,
      path: path,
      localPath: path.shift(-bounds.topLeft),
      bounds: bounds,
    );
    _outline = next;
    return next;
  }

  void _paintShadows(Canvas canvas, Path path, Rect bounds, Offset offset) {
    if (_shadows.isEmpty) {
      return;
    }
    final reach = _shadows.fold(
      0.0,
      (reach, shadow) =>
          math.max(reach, shadow.offset.distance + shadow.blurRadius * 2),
    );
    canvas
      ..save()
      ..translate(offset.dx, offset.dy)
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(bounds.inflate(reach))
          ..addPath(path, Offset.zero),
      );
    for (final shadow in _shadows) {
      canvas
        ..save()
        ..translate(shadow.offset.dx, shadow.offset.dy)
        ..drawPath(path, shadow.toPaint())
        ..restore();
    }
    canvas.restore();
  }
}

/// The outline of [pills], as gooGeometry in shaders/liquid_glass.frag blends
/// their distances.
@visibleForTesting
Path gooOutline(List<Rect> pills, List<double> blends) {
  var outline = Path();
  for (final pill in pills) {
    outline.addRSuperellipse(
      RSuperellipse.fromRectAndRadius(
        pill,
        Radius.circular(pill.shortestSide / 2),
      ),
    );
  }
  for (var index = 1; index < pills.length; index++) {
    final neck = _neck(pills[index - 1], pills[index], blends[index - 1]);
    if (neck != null) {
      outline = Path.combine(PathOperation.union, outline, neck);
    }
  }
  return outline;
}

/// [a], rounded by [radius], and the pill [b] flowing together either way
/// they lie, as gooGeometry blends a first pill given that radius.
Path gooPairOutline(
  Rect a,
  double radius,
  Rect b,
  double blend, {
  bool coarse = false,
}) {
  final platter = Path()
    ..addRSuperellipse(
      RSuperellipse.fromRectAndRadius(a, Radius.circular(radius)),
    );
  final pillRadius = b.shortestSide / 2;
  final pill = Path()
    ..addRSuperellipse(
      RSuperellipse.fromRectAndRadius(b, Radius.circular(pillRadius)),
    );
  if (gooPairDepth(a, radius, b, blend) >= 0) {
    return platter;
  }
  if (gooPairDepth(b, pillRadius, a, blend) >= 0) {
    return pill;
  }
  final bridge = coarse
      ? _bridge(a, radius, b, blend, turns: 64, tolerance: 0.15)
      : _bridge(a, radius, b, blend, turns: 128, tolerance: 0.05);
  return bridge == null
      ? Path.combine(PathOperation.union, platter, pill)
      : Path.combine(
          PathOperation.union,
          platter..addPath(pill, Offset.zero),
          bridge,
        );
}

/// How far inside [a], rounded by [radius], all of [b] lies past where
/// [blend] still swells [a]'s outline toward it; negative while it does.
double gooPairDepth(Rect a, double radius, Rect b, double blend) {
  final outermost = [
    b.topLeft,
    b.topRight,
    b.bottomLeft,
    b.bottomRight,
  ].map((corner) => _roundedDistance(a, radius, corner)).reduce(math.max);
  return -outermost - blend;
}

double _roundedDistance(Rect rect, double radius, Offset point) {
  final hw = rect.width * 0.5;
  final hh = rect.height * 0.5;
  final round = math.min(radius, math.min(hw, hh));
  return _roundedDistXY(
    rect.left + hw,
    rect.top + hh,
    hw,
    hh,
    round,
    point.dx,
    point.dy,
  );
}

@pragma('vm:prefer-inline')
double _roundedDistXY(
  double cx,
  double cy,
  double hw,
  double hh,
  double round,
  double px,
  double py,
) {
  final qx = (px - cx).abs() - hw + round;
  final qy = (py - cy).abs() - hh + round;
  if (qx > 0 && qy > 0) {
    return math.sqrt(qx * qx + qy * qy) - round;
  }
  return (qx > qy ? qx : qy) - round;
}

const _seedTurns = 4;

enum _Reach { deep, flowing, clear }

/// Fans out of [b]'s center where it flows into [a], each ray stepping as far
/// as no distance can cross zero, to where the blend ends or deep into [a];
/// convex, [a] holds all between the first and last of a run of those deep.
/// Of [turns] rays, every [_seedTurns]th goes first, the rest only where the
/// pair flows and until one cast midway lies within [tolerance] of the chord.
Path? _bridge(
  Rect a,
  double radius,
  Rect b,
  double blend, {
  required int turns,
  required double tolerance,
}) {
  if (blend <= 0 || b.isEmpty) {
    return null;
  }
  final aHw = a.width * 0.5;
  final aHh = a.height * 0.5;
  final aCx = a.left + aHw;
  final aCy = a.top + aHh;
  final aRound = math.min(radius, math.min(aHw, aHh));

  final bHw = b.width * 0.5;
  final bHh = b.height * 0.5;
  final bCx = b.left + bHw;
  final bCy = b.top + bHh;
  final bRound = math.min(bHw, bHh);

  double toA(double px, double py) =>
      _roundedDistXY(aCx, aCy, aHw, aHh, aRound, px, py);
  double toB(double px, double py) =>
      _roundedDistXY(bCx, bCy, bHw, bHh, bRound, px, py);
  double field(double px, double py) =>
      _smoothMin(toA(px, py), toB(px, py), blend);

  final center = Offset(bCx, bCy);
  final limit = b.longestSide / 2 + a.longestSide + blend;
  (Offset, double) reach(double dx, double dy) {
    var inside = 0.0;
    for (var distance = 0.0; distance < limit;) {
      final px = bCx + dx * distance;
      final py = bCy + dy * distance;
      final platter = toA(px, py);
      if (platter < -blend) {
        return (Offset(px, py), platter);
      }
      final depth = _smoothMin(platter, toB(px, py), blend);
      if (depth >= 0) {
        var outside = distance;
        for (var step = 0; step < 4; step++) {
          final middle = (inside + outside) * 0.5;
          if (field(bCx + dx * middle, bCy + dy * middle) < 0) {
            inside = middle;
          } else {
            outside = middle;
          }
        }
        break;
      }
      inside = distance;
      distance += math.max(0.5, math.min(-depth, platter + blend));
    }
    final ex = bCx + dx * inside;
    final ey = bCy + dy * inside;
    return (Offset(ex, ey), toA(ex, ey));
  }

  final ends = List<Offset?>.filled(turns, null);
  final depths = List<double>.filled(turns, 0);
  _Reach reachOf(int turn) {
    final depth = depths[turn % turns];
    return depth < -blend
        ? _Reach.deep
        : depth < blend
        ? _Reach.flowing
        : _Reach.clear;
  }

  final stepAngle = 2 * math.pi / turns;
  void cast(int turn) {
    final angle = turn * stepAngle;
    final (end, depth) = reach(math.cos(angle), math.sin(angle));
    ends[turn] = end;
    depths[turn] = depth;
  }

  void skip(int from, int to) {
    for (var turn = from + 1; turn < to; turn++) {
      if (ends[turn] == null) {
        depths[turn] = depths[from];
      }
    }
  }

  void refine(int from, int to) {
    if (to - from < 2) {
      return;
    }
    final alike = reachOf(from) == reachOf(to);
    if (alike && reachOf(from) != _Reach.flowing) {
      skip(from, to);
      return;
    }
    final middle = (from + to) ~/ 2;
    cast(middle);
    if (alike &&
        reachOf(middle) == reachOf(from) &&
        _offChord(ends[from]!, ends[to % turns]!, ends[middle]!) <= tolerance) {
      skip(from, to);
      return;
    }
    refine(from, middle);
    refine(middle, to);
  }

  for (var turn = 0; turn < turns; turn += _seedTurns) {
    cast(turn);
  }
  for (var turn = 0; turn < turns; turn += _seedTurns) {
    refine(turn, turn + _seedTurns);
  }
  final flows = [for (final depth in depths) depth < blend];
  if (!flows.contains(true)) {
    return null;
  }
  bool deep(int turn) => depths[turn] < -blend;
  final first = flows.contains(false) ? flows.indexOf(false) : 0;
  final path = Path();
  var fan = <int>[];
  void close() {
    if (fan.length > 1) {
      final rim = [
        for (final (index, turn) in fan.indexed)
          if (ends[turn] case final end?
              when index == 0 ||
                  index == fan.length - 1 ||
                  !deep(fan[index - 1]) ||
                  !deep(turn) ||
                  !deep(fan[index + 1]))
            end,
      ];
      path.addPolygon([center, ..._douglasPeucker(rim, tolerance)], true);
    }
    fan = [];
  }

  for (var index = 0; index <= turns; index++) {
    final turn = (first + index) % turns;
    if (flows[turn]) {
      fan.add(turn);
    } else {
      close();
    }
  }
  close();
  return path;
}

double _offChord(Offset from, Offset to, Offset point) {
  final chord = to - from;
  final length = chord.distance;
  final offset = point - from;
  return length == 0
      ? offset.distance
      : (offset.dx * chord.dy - offset.dy * chord.dx).abs() / length;
}

List<Offset> _douglasPeucker(List<Offset> points, double tolerance) {
  if (points.length < 3) {
    return points;
  }
  final kept = List<bool>.filled(points.length, false)
    ..[0] = true
    ..[points.length - 1] = true;
  void split(int from, int to) {
    var farthest = 0.0;
    var at = -1;
    for (var index = from + 1; index < to; index++) {
      final off = _offChord(points[from], points[to], points[index]);
      if (off > farthest) {
        farthest = off;
        at = index;
      }
    }
    if (at >= 0 && farthest > tolerance) {
      kept[at] = true;
      split(from, at);
      split(at, to);
    }
  }

  split(0, points.length - 1);
  return [
    for (final (index, point) in points.indexed)
      if (kept[index]) point,
  ];
}

@pragma('vm:prefer-inline')
double _smoothMin(double a, double b, double blend) {
  final raw = 0.5 + 0.5 * (b - a) / blend;
  final h = raw < 0.0 ? 0.0 : (raw > 1.0 ? 1.0 : raw);
  return b + (a - b) * h - blend * h * (1.0 - h);
}

/// What [a] and [b] add to their own outlines between the centers of their
/// facing ends: a neck, or a bulge from each toward the other. Only where they
/// flow together, so each keeps its superellipse elsewhere, as the shader's
/// line does.
Path? _neck(Rect a, Rect b, double blend) {
  final aHw = a.width * 0.5;
  final aHh = a.height * 0.5;
  final aRound = math.min(aHw, aHh);
  final bHw = b.width * 0.5;
  final bHh = b.height * 0.5;
  final bRound = math.min(bHw, bHh);

  final from = a.right - aRound;
  final to = b.left + bRound;
  if (blend <= 0 || to <= from || b.left - a.right >= blend) {
    return null;
  }
  final aCx = a.left + aHw;
  final aCy = a.top + aHh;
  final bCx = b.left + bHw;
  final bCy = b.top + bHh;
  final invSpan = 1.0 / (to - from);
  final symmetric = (aCy - bCy).abs() < 1e-6 && (aHh - bHh).abs() < 1e-6;

  double distA(double x, double y) =>
      _roundedDistXY(aCx, aCy, aHw, aHh, aRound, x, y);
  double distB(double x, double y) =>
      _roundedDistXY(bCx, bCy, bHw, bHh, bRound, x, y);
  double field(double x, double y) =>
      _smoothMin(distA(x, y), distB(x, y), blend);
  double axisAt(double x) =>
      symmetric ? aCy : aCy + (bCy - aCy) * ((x - from) * invSpan);
  final reach = math.max(aHh, bHh) + blend;
  double edge(double x, double axis, double toward) {
    var inside = 0.0;
    var outside = reach;
    for (var step = 0; step < 16; step++) {
      final middle = (inside + outside) * 0.5;
      if (field(x, axis + toward * middle) < 0) {
        inside = middle;
      } else {
        outside = middle;
      }
    }
    return axis + toward * (inside + outside) * 0.5;
  }

  double tip(double inside, double outside) {
    for (var step = 0; step < 16; step++) {
      final middle = (inside + outside) * 0.5;
      if (field(middle, axisAt(middle)) < 0) {
        inside = middle;
      } else {
        outside = middle;
      }
    }
    return (inside + outside) * 0.5;
  }

  final path = Path();
  final steps = math.max(2, ((to - from) / _neckStep).ceil());
  var top = <Offset>[];
  var bottom = <Offset>[];
  void close() {
    if (top.isEmpty) {
      return;
    }
    path.addPolygon([...top, ...bottom.reversed], true);
    top = [];
    bottom = [];
  }

  bool flows(double x, double y) => (distA(x, y) - distB(x, y)).abs() < blend;

  double? previous;
  var wasInside = false;
  for (var index = 0; index <= steps; index++) {
    final x = from + (to - from) * index / steps;
    final axis = axisAt(x);
    final inside = field(x, axis) < 0;
    if (inside) {
      final upperY = edge(x, axis, -1);
      final lowerY = symmetric ? 2 * axis - upperY : edge(x, axis, 1);
      if (flows(x, upperY) || (!symmetric && flows(x, lowerY))) {
        if (top.isEmpty && previous != null && !wasInside) {
          final start = tip(x, previous);
          top.add(Offset(start, axisAt(start)));
        }
        top.add(Offset(x, upperY));
        bottom.add(Offset(x, lowerY));
      } else if (top.isNotEmpty) {
        close();
      }
    } else if (top.isNotEmpty) {
      final end = tip(previous!, x);
      top.add(Offset(end, axisAt(end)));
      close();
    }
    previous = x;
    wasInside = inside;
  }
  close();
  return path;
}
