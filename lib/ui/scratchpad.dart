import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;
import 'package:flutter/material.dart';

import 'glass/button_hover.dart';
import 'glass/compat.dart';
import 'glass/liquid_glass.dart';
import 'glass/navigation_dock.dart';

/// 草稿板画笔颜色预设：在浅色与深色主题下均保持高对比度。
enum ScratchpadInk {
  neutral('墨色', Color(0xFF1F242D), Color(0xFFF3F5F8)),
  red('红色', Color(0xFFD93025), Color(0xFFFF6B63)),
  blue('蓝色', Color(0xFF1A66E5), Color(0xFF69A9FF)),
  green('绿色', Color(0xFF188038), Color(0xFF57D17B));

  const ScratchpadInk(this.label, this.lightColor, this.darkColor);

  final String label;
  final Color lightColor;
  final Color darkColor;

  /// 根据当前明暗主题返回高对比画笔颜色。
  Color resolve(Brightness brightness) =>
      brightness == Brightness.dark ? darkColor : lightColor;
}

/// 草稿板画笔粗细档位。
enum ScratchpadWidth {
  thin('细', 2.4, 4.5),
  medium('中', 4.4, 7.5),
  thick('粗', 7.6, 11.0);

  const ScratchpadWidth(this.label, this.strokeWidth, this.previewDiameter);

  final String label;
  final double strokeWidth;
  final double previewDiameter;
}

/// 草稿板当前工具。
enum ScratchpadTool { pen, eraser }

/// 单条草稿笔迹，惰性缓存几何路径与包围盒以避免重绘与擦除时重复计算。
class ScratchpadStroke {
  ScratchpadStroke({
    required this.points,
    required this.ink,
    required this.width,
    Path? cachedPath,
  }) : _path = cachedPath;

  final List<Offset> points;
  final ScratchpadInk ink;
  final double width;

  Path? _path;
  Rect? _bounds;

  /// 两点及以上的平滑曲线路径（惰性构建并缓存）。
  Path? get path {
    if (points.length < 2) return null;
    return _path ??= _buildStrokePath(points);
  }

  /// 笔迹采样点的轴对齐包围盒，用于橡皮擦快速粗剪枝。
  Rect get bounds {
    final existing = _bounds;
    if (existing != null) return existing;
    if (points.isEmpty) return _bounds = Rect.zero;
    var minX = points.first.dx;
    var maxX = minX;
    var minY = points.first.dy;
    var maxY = minY;
    for (var i = 1; i < points.length; i++) {
      final p = points[i];
      if (p.dx < minX) minX = p.dx;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dy > maxY) maxY = p.dy;
    }
    return _bounds = Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  static Path _buildStrokePath(List<Offset> points) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    if (points.length == 2) {
      path.lineTo(points[1].dx, points[1].dy);
      return path;
    }
    for (var i = 1; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      path.quadraticBezierTo(
        p0.dx,
        p0.dy,
        (p0.dx + p1.dx) / 2,
        (p0.dy + p1.dy) / 2,
      );
    }
    path.lineTo(points.last.dx, points.last.dy);
    return path;
  }
}

class _ScratchpadSignal extends ChangeNotifier {
  void emit() => notifyListeners();
}

/// 悬浮草稿板控制器：管理当前卡片的笔迹、工具状态与撤销栈。
///
/// 外部可在切卡、撤销回退或进入暂停/完成页时调用 [clear] 清空笔迹；
/// 同卡临时收起再展开时保持控制器实例即可保留笔迹。
class ScratchpadController extends ChangeNotifier {
  static const _minSampleDistanceSq = 0.8 * 0.8;

  final _toolbarSignal = _ScratchpadSignal();
  final _committedSignal = _ScratchpadSignal();
  final _activeSignal = _ScratchpadSignal();

  final List<ScratchpadStroke> _strokes = [];
  final List<List<ScratchpadStroke>> _undoStack = [];
  List<Offset>? _activePoints;
  Path? _activeStablePath;
  ScratchpadInk _activeInk = ScratchpadInk.neutral;
  double _activeWidth = ScratchpadWidth.medium.strokeWidth;

  ScratchpadInk _ink = ScratchpadInk.neutral;
  ScratchpadWidth _strokeWidth = ScratchpadWidth.medium;
  ScratchpadTool _tool = ScratchpadTool.pen;

  List<ScratchpadStroke>? _eraseBaseline;
  Offset? _lastErasePoint;
  bool _erasedAny = false;

  /// 工具栏与顶栏角标状态变更通知（墨色、粗细、工具、撤销/清空可用态）。
  Listenable get toolbarListenable => _toolbarSignal;

  /// 已提交静态笔迹层变更通知（落笔、擦除命中、撤销、清空）。
  Listenable get committedListenable => _committedSignal;

  /// 正在书写中的活跃笔迹层变更通知。
  Listenable get activeStrokeListenable => _activeSignal;

  void _emit({
    bool toolbar = false,
    bool committed = false,
    bool active = false,
  }) {
    if (toolbar) _toolbarSignal.emit();
    if (committed) _committedSignal.emit();
    if (active) _activeSignal.emit();
    notifyListeners();
  }

  @override
  void dispose() {
    _toolbarSignal.dispose();
    _committedSignal.dispose();
    _activeSignal.dispose();
    super.dispose();
  }

  /// 已落笔完成的全部笔迹。
  List<ScratchpadStroke> get strokes => List.unmodifiable(_strokes);

  /// 正在书写中的临时笔迹。
  ScratchpadStroke? get activeStroke {
    final points = _activePoints;
    if (points == null || points.isEmpty) return null;
    return ScratchpadStroke(
      points: points,
      ink: _activeInk,
      width: _activeWidth,
    );
  }

  /// 供活跃笔迹层零遍历直接绘制当前增量路径。
  Path? _buildActivePath() {
    final points = _activePoints;
    if (points == null || points.length < 2) return null;
    if (points.length == 2) {
      return Path()
        ..moveTo(points.first.dx, points.first.dy)
        ..lineTo(points[1].dx, points[1].dy);
    }
    final stable = _activeStablePath;
    if (stable == null) return ScratchpadStroke._buildStrokePath(points);
    return Path.from(stable)..lineTo(points.last.dx, points.last.dy);
  }

  /// 画布上是否存在任何笔迹（含正在书写的笔迹）。
  bool get hasStrokes => _strokes.isNotEmpty || _activePoints != null;

  /// 已完成的笔迹数量。
  int get strokeCount => _strokes.length;

  /// 是否可以撤销上一笔或上一次擦除。
  bool get canUndo => _undoStack.isNotEmpty;

  ScratchpadInk get ink => _ink;
  ScratchpadWidth get strokeWidth => _strokeWidth;
  ScratchpadTool get tool => _tool;
  bool get isErasing => _tool == ScratchpadTool.eraser;

  /// 切换画笔颜色并自动回到画笔模式。
  void selectInk(ScratchpadInk value) {
    if (_ink == value && _tool == ScratchpadTool.pen) return;
    _ink = value;
    _tool = ScratchpadTool.pen;
    _emit(toolbar: true);
  }

  /// 切换画笔粗细并自动回到画笔模式。
  void selectWidth(ScratchpadWidth value) {
    if (_strokeWidth == value && _tool == ScratchpadTool.pen) return;
    _strokeWidth = value;
    _tool = ScratchpadTool.pen;
    _emit(toolbar: true);
  }

  /// 设置当前工具（画笔或按笔划橡皮擦）。
  void setTool(ScratchpadTool value) {
    if (_tool == value) return;
    _tool = value;
    _emit(toolbar: true);
  }

  /// 在画笔与橡皮擦之间切换。
  void toggleEraser() => setTool(
    _tool == ScratchpadTool.eraser ? ScratchpadTool.pen : ScratchpadTool.eraser,
  );

  /// 开始新的一笔。
  void startStroke(Offset point) {
    final hadStrokes = hasStrokes;
    _activeInk = _ink;
    _activeWidth = _strokeWidth.strokeWidth;
    _activePoints = [point];
    _activeStablePath = Path()..moveTo(point.dx, point.dy);
    _emit(toolbar: !hadStrokes, active: true);
  }

  /// 向当前笔迹追加采样点，过滤微小抖动以保持线条顺滑。
  void appendPoint(Offset point) {
    final points = _activePoints;
    if (points == null) return;
    final last = points.last;
    final dx = point.dx - last.dx;
    final dy = point.dy - last.dy;
    if (dx * dx + dy * dy < _minSampleDistanceSq) return;
    points.add(point);
    final n = points.length;
    if (n >= 3) {
      final p0 = points[n - 2];
      _activeStablePath?.quadraticBezierTo(
        p0.dx,
        p0.dy,
        (p0.dx + point.dx) / 2,
        (p0.dy + point.dy) / 2,
      );
    }
    _emit(active: true);
  }

  /// 结束当前笔迹并记入撤销历史。
  void endStroke() {
    final points = _activePoints;
    if (points == null) return;
    final cachedPath = _buildActivePath();
    _activePoints = null;
    _activeStablePath = null;
    if (points.isNotEmpty) {
      _undoStack.add(List<ScratchpadStroke>.of(_strokes));
      _strokes.add(
        ScratchpadStroke(
          points: List<Offset>.unmodifiable(points),
          ink: _activeInk,
          width: _activeWidth,
          cachedPath: cachedPath,
        ),
      );
    }
    _emit(toolbar: true, committed: true, active: true);
  }

  /// 取消当前未落笔的书写。
  void cancelStroke() {
    if (_activePoints == null) return;
    _activePoints = null;
    _activeStablePath = null;
    _emit(toolbar: _strokes.isEmpty, active: true);
  }

  /// 开始一次按笔划擦除手势。
  void startErase(Offset point) {
    _eraseBaseline = List<ScratchpadStroke>.of(_strokes);
    _lastErasePoint = point;
    _erasedAny = false;
    _eraseSegment(point, point);
  }

  /// 拖动橡皮擦，擦除路径碰到的整条笔划。
  void continueErase(Offset point) {
    final previous = _lastErasePoint;
    if (previous == null) {
      startErase(point);
      return;
    }
    _lastErasePoint = point;
    _eraseSegment(previous, point);
  }

  /// 结束擦除手势；若实际擦除了笔迹则记录为一步可撤销操作。
  void endErase() {
    final baseline = _eraseBaseline;
    final erased = _erasedAny;
    _eraseBaseline = null;
    _lastErasePoint = null;
    _erasedAny = false;
    if (baseline != null && erased) {
      _undoStack.add(baseline);
      _emit(toolbar: true);
    }
  }

  /// 收起草稿板时收敛未完成的笔迹或擦除动作。
  void finishPending() {
    if (_activePoints != null) endStroke();
    if (_eraseBaseline != null) endErase();
  }

  /// 撤销上一笔或上一次擦除。
  bool undo() {
    if (_activePoints != null) {
      cancelStroke();
      return true;
    }
    if (_undoStack.isEmpty) return false;
    final previous = _undoStack.removeLast();
    _strokes
      ..clear()
      ..addAll(previous);
    _emit(toolbar: true, committed: true);
    return true;
  }

  /// 清空全部笔迹与撤销记录（保留用户偏好的画笔颜色与粗细）。
  void clear() {
    final hadState =
        _strokes.isNotEmpty ||
        _activePoints != null ||
        _undoStack.isNotEmpty ||
        _eraseBaseline != null;
    _strokes.clear();
    _undoStack.clear();
    _activePoints = null;
    _activeStablePath = null;
    _eraseBaseline = null;
    _lastErasePoint = null;
    _erasedAny = false;
    if (hadState) _emit(toolbar: true, committed: true, active: true);
  }

  void _eraseSegment(Offset a, Offset b) {
    if (_strokes.isEmpty) return;
    final before = _strokes.length;
    final segLeft = math.min(a.dx, b.dx);
    final segRight = math.max(a.dx, b.dx);
    final segTop = math.min(a.dy, b.dy);
    final segBottom = math.max(a.dy, b.dy);
    _strokes.removeWhere(
      (stroke) =>
          _hitsStroke(stroke, a, b, segLeft, segTop, segRight, segBottom),
    );
    if (_strokes.length != before) {
      _erasedAny = true;
      _emit(toolbar: _strokes.isEmpty, committed: true);
    }
  }

  static bool _hitsStroke(
    ScratchpadStroke stroke,
    Offset a,
    Offset b,
    double segLeft,
    double segTop,
    double segRight,
    double segBottom,
  ) {
    final radius = math.max(14.0, stroke.width * 1.5 + 10.0);
    final points = stroke.points;
    if (points.isEmpty) return false;
    final bounds = stroke.bounds;
    if (bounds.right + radius < segLeft ||
        bounds.left - radius > segRight ||
        bounds.bottom + radius < segTop ||
        bounds.top - radius > segBottom) {
      return false;
    }
    final radiusSq = radius * radius;
    if (points.length == 1) {
      return _pointToSegmentDistanceSq(points.first, a, b) <= radiusSq;
    }
    for (var i = 0; i < points.length - 1; i++) {
      final p1 = points[i];
      final p2 = points[i + 1];
      final pMaxX = p1.dx > p2.dx ? p1.dx : p2.dx;
      final pMinX = p1.dx < p2.dx ? p1.dx : p2.dx;
      final pMaxY = p1.dy > p2.dy ? p1.dy : p2.dy;
      final pMinY = p1.dy < p2.dy ? p1.dy : p2.dy;
      if (pMaxX + radius < segLeft ||
          pMinX - radius > segRight ||
          pMaxY + radius < segTop ||
          pMinY - radius > segBottom) {
        continue;
      }
      if (_segmentToSegmentDistanceSq(p1, p2, a, b) <= radiusSq) {
        return true;
      }
    }
    return false;
  }

  static double _segmentToSegmentDistanceSq(
    Offset p1,
    Offset p2,
    Offset q1,
    Offset q2,
  ) {
    if (_segmentsIntersect(p1, p2, q1, q2)) return 0;
    return math.min(
      math.min(
        _pointToSegmentDistanceSq(p1, q1, q2),
        _pointToSegmentDistanceSq(p2, q1, q2),
      ),
      math.min(
        _pointToSegmentDistanceSq(q1, p1, p2),
        _pointToSegmentDistanceSq(q2, p1, p2),
      ),
    );
  }

  static double _pointToSegmentDistanceSq(Offset p, Offset a, Offset b) {
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    final lengthSquared = dx * dx + dy * dy;
    if (lengthSquared == 0) {
      final ox = p.dx - a.dx;
      final oy = p.dy - a.dy;
      return ox * ox + oy * oy;
    }
    var t = ((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / lengthSquared;
    if (t < 0) {
      t = 0;
    } else if (t > 1) {
      t = 1;
    }
    final ox = p.dx - (a.dx + t * dx);
    final oy = p.dy - (a.dy + t * dy);
    return ox * ox + oy * oy;
  }

  static bool _segmentsIntersect(Offset p1, Offset p2, Offset q1, Offset q2) {
    double cross(Offset a, Offset b, Offset c) =>
        (b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx);
    bool onSegment(Offset a, Offset b, Offset p) =>
        p.dx >= math.min(a.dx, b.dx) - 1e-6 &&
        p.dx <= math.max(a.dx, b.dx) + 1e-6 &&
        p.dy >= math.min(a.dy, b.dy) - 1e-6 &&
        p.dy <= math.max(a.dy, b.dy) + 1e-6;

    final d1 = cross(q1, q2, p1);
    final d2 = cross(q1, q2, p2);
    final d3 = cross(p1, p2, q1);
    final d4 = cross(p1, p2, q2);
    if (((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
        ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))) {
      return true;
    }
    if (d1.abs() < 1e-6 && onSegment(q1, q2, p1)) return true;
    if (d2.abs() < 1e-6 && onSegment(q1, q2, p2)) return true;
    if (d3.abs() < 1e-6 && onSegment(p1, p2, q1)) return true;
    if (d4.abs() < 1e-6 && onSegment(p1, p2, q2)) return true;
    return false;
  }
}

/// 顶栏草稿板开关按钮：放入 `_GlassToolbar` 中，开启态高亮，收起且留有笔迹时显示角标提示。
class ScratchpadToggleButton extends StatelessWidget {
  const ScratchpadToggleButton({
    super.key,
    required this.active,
    required this.controller,
    required this.onPressed,
    this.shortcutHint,
  });

  final bool active;
  final ScratchpadController controller;
  final VoidCallback? onPressed;
  final String? shortcutHint;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final suffix = shortcutHint == null ? '' : ' · 按 $shortcutHint';
    final tooltip = active ? '收起草稿板$suffix' : '草稿板$suffix';
    return ListenableBuilder(
      listenable: controller.toolbarListenable,
      builder: (context, _) {
        final hasHiddenStrokes = !active && controller.hasStrokes;
        return IconButton(
          key: const ValueKey('scratchpad-toggle'),
          tooltip: tooltip,
          isSelected: active,
          onPressed: onPressed,
          icon: AnimatedContainer(
            duration: context.motionDuration(const Duration(milliseconds: 180)),
            curve: Curves.easeOutCubic,
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active ? c.primaryContainer : Colors.transparent,
              border: Border.all(
                color: active
                    ? c.primary.withValues(alpha: .35)
                    : Colors.transparent,
                width: 1,
              ),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(
                  active ? Icons.draw_rounded : Icons.draw_outlined,
                  size: 21,
                  color: onPressed == null
                      ? c.onSurface.withValues(alpha: .38)
                      : active
                      ? c.onPrimaryContainer
                      : c.onSurface,
                ),
                if (hasHiddenStrokes)
                  Positioned(
                    right: 5,
                    top: 5,
                    child: Container(
                      key: const ValueKey('scratchpad-toggle-badge'),
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: c.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 透明悬浮草稿板覆层：直接浮在卡片阅读区域上方，不遮挡底部揭晓与评分操作栏。
class ScratchpadOverlay extends StatefulWidget {
  const ScratchpadOverlay({
    super.key,
    required this.controller,
    required this.active,
    required this.onClose,
    this.toolbarTop = 6,
    required this.child,
  });

  final ScratchpadController controller;
  final bool active;
  final VoidCallback onClose;

  /// 工具条距离草稿层顶部的偏移，学习/练习页可贴合进度条区域以避免遮挡题目。
  final double toolbarTop;
  final Widget child;

  @override
  State<ScratchpadOverlay> createState() => _ScratchpadOverlayState();
}

class _ScratchpadOverlayState extends State<ScratchpadOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _visibility = AnimationController(
    vsync: this,
    value: widget.active ? 1 : 0,
  );
  late bool _mountedOverlay = widget.active;

  @override
  void initState() {
    super.initState();
    _visibility.addStatusListener(_onVisibilityStatus);
  }

  void _onVisibilityStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        !widget.active &&
        _mountedOverlay) {
      setState(() => _mountedOverlay = false);
    }
  }

  @override
  void didUpdateWidget(ScratchpadOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    if (widget.active && !_mountedOverlay) {
      _mountedOverlay = true;
    }
    if (!widget.active) widget.controller.finishPending();
    final duration = context.motionDuration(const Duration(milliseconds: 200));
    if (duration == Duration.zero) {
      _visibility.value = widget.active ? 1 : 0;
      if (!widget.active) _mountedOverlay = false;
    } else if (widget.active) {
      _visibility.animateTo(1, duration: duration, curve: Curves.easeOutCubic);
    } else {
      _visibility.animateBack(0, duration: duration, curve: Curves.easeInCubic);
    }
  }

  @override
  void dispose() {
    _visibility.removeStatusListener(_onVisibilityStatus);
    _visibility.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        widget.child,
        if (_mountedOverlay)
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !widget.active,
              child: ExcludeSemantics(
                excluding: !widget.active,
                child: ExcludeFocus(
                  excluding: !widget.active,
                  child: Stack(
                    fit: StackFit.expand,
                    clipBehavior: Clip.none,
                    children: [
                      FadeTransition(
                        opacity: _visibility,
                        child: _ScratchpadCanvas(
                          controller: widget.controller,
                          active: widget.active,
                        ),
                      ),
                      Positioned(
                        top: widget.toolbarTop,
                        left: 12,
                        right: 12,
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: LiquidGlassFade(
                            opacity: _visibility,
                            child: reduced
                                ? _ScratchpadToolbar(
                                    controller: widget.controller,
                                    onClose: widget.onClose,
                                  )
                                : AnimatedBuilder(
                                    animation: _visibility,
                                    child: _ScratchpadToolbar(
                                      controller: widget.controller,
                                      onClose: widget.onClose,
                                    ),
                                    builder: (context, child) =>
                                        Transform.translate(
                                          offset: Offset(
                                            0,
                                            (1 - _visibility.value) * -8,
                                          ),
                                          child: child,
                                        ),
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ScratchpadCanvas extends StatefulWidget {
  const _ScratchpadCanvas({required this.controller, required this.active});
  final ScratchpadController controller;
  final bool active;

  @override
  State<_ScratchpadCanvas> createState() => _ScratchpadCanvasState();
}

class _ScratchpadCanvasState extends State<_ScratchpadCanvas> {
  int? _activePointer;
  bool _strokeErasing = false;

  @override
  void didUpdateWidget(_ScratchpadCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) {
      _activePointer = null;
      _strokeErasing = false;
    }
  }

  @override
  void dispose() {
    _activePointer = null;
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_activePointer != null) return;
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryButton) == 0) {
      return;
    }
    _activePointer = event.pointer;
    _strokeErasing =
        widget.controller.isErasing ||
        event.kind == PointerDeviceKind.invertedStylus;
    if (_strokeErasing) {
      widget.controller.startErase(event.localPosition);
    } else {
      widget.controller.startStroke(event.localPosition);
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer) return;
    if (_strokeErasing) {
      widget.controller.continueErase(event.localPosition);
    } else {
      widget.controller.appendPoint(event.localPosition);
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    if (_strokeErasing) {
      widget.controller.endErase();
    } else {
      widget.controller.endStroke();
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    if (_strokeErasing) {
      widget.controller.endErase();
    } else {
      widget.controller.cancelStroke();
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return ListenableBuilder(
      listenable: widget.controller.toolbarListenable,
      builder: (context, child) => MouseRegion(
        cursor: widget.controller.isErasing
            ? SystemMouseCursors.cell
            : SystemMouseCursors.precise,
        child: child,
      ),
      child: Semantics(
        label: '草稿板画布',
        child: GestureDetector(
          key: const ValueKey('scratchpad-canvas'),
          behavior: HitTestBehavior.opaque,
          // 占满卡片阅读区手势竞技场，阻止书写拖动误触发滚动或卡片点击。
          onPanDown: (_) {},
          onPanStart: (_) {},
          onPanUpdate: (_) {},
          onPanEnd: (_) {},
          onTap: () {},
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerCancel,
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    painter: _CommittedStrokesPainter(
                      controller: widget.controller,
                      brightness: brightness,
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
                RepaintBoundary(
                  child: CustomPaint(
                    painter: _ActiveStrokePainter(
                      controller: widget.controller,
                      brightness: brightness,
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CommittedStrokesPainter extends CustomPainter {
  _CommittedStrokesPainter({required this.controller, required this.brightness})
    : super(repaint: controller.committedListenable);

  final ScratchpadController controller;
  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    final strokes = controller._strokes;
    if (strokes.isEmpty) return;
    canvas.clipRect(Offset.zero & size);
    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    for (final stroke in strokes) {
      final points = stroke.points;
      if (points.isEmpty) continue;
      final color = stroke.ink.resolve(brightness);
      if (points.length == 1) {
        fillPaint.color = color;
        canvas.drawCircle(points.first, stroke.width / 2, fillPaint);
        continue;
      }
      final path = stroke.path;
      if (path == null) continue;
      strokePaint
        ..color = color
        ..strokeWidth = stroke.width;
      canvas.drawPath(path, strokePaint);
    }
  }

  @override
  bool shouldRepaint(_CommittedStrokesPainter oldDelegate) =>
      oldDelegate.controller != controller ||
      oldDelegate.brightness != brightness;
}

class _ActiveStrokePainter extends CustomPainter {
  _ActiveStrokePainter({required this.controller, required this.brightness})
    : super(repaint: controller.activeStrokeListenable);

  final ScratchpadController controller;
  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    final points = controller._activePoints;
    if (points == null || points.isEmpty) return;
    canvas.clipRect(Offset.zero & size);
    final color = controller._activeInk.resolve(brightness);
    final width = controller._activeWidth;
    if (points.length == 1) {
      canvas.drawCircle(
        points.first,
        width / 2,
        Paint()
          ..color = color
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
      return;
    }
    final path = controller._buildActivePath();
    if (path == null) return;
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_ActiveStrokePainter oldDelegate) =>
      oldDelegate.controller != controller ||
      oldDelegate.brightness != brightness;
}

class _ScratchpadToolbar extends StatelessWidget {
  const _ScratchpadToolbar({required this.controller, required this.onClose});

  final ScratchpadController controller;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final glass = LiquidGlassScope.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final tight = constraints.maxWidth < 352;
        final swatchWidth = tight ? 24.0 : 28.0;
        final widthSlot = tight ? 24.0 : 26.0;
        final actionWidth = tight ? 28.0 : 30.0;
        final dividerMargin = tight ? 3.0 : 4.0;
        return ListenableBuilder(
          listenable: controller.toolbarListenable,
          builder: (context, _) {
            final actionsRow = Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                for (final ink in ScratchpadInk.values)
                  _ColorSwatchButton(
                    key: ValueKey('scratchpad-color-${ink.name}'),
                    ink: ink,
                    slotWidth: swatchWidth,
                    selected: !controller.isErasing && controller.ink == ink,
                    onPressed: () => controller.selectInk(ink),
                  ),
                _ToolbarDivider(color: c.outlineVariant, margin: dividerMargin),
                for (final width in ScratchpadWidth.values)
                  _WidthOptionButton(
                    key: ValueKey('scratchpad-width-${width.name}'),
                    width: width,
                    slotWidth: widthSlot,
                    color: controller.ink.resolve(c.brightness),
                    selected:
                        !controller.isErasing &&
                        controller.strokeWidth == width,
                    onPressed: () => controller.selectWidth(width),
                  ),
                _ToolbarDivider(color: c.outlineVariant, margin: dividerMargin),
                IconButton(
                  key: const ValueKey('scratchpad-eraser'),
                  tooltip: '橡皮擦（按笔划擦除）',
                  isSelected: controller.isErasing,
                  onPressed: controller.toggleEraser,
                  icon: AnimatedContainer(
                    duration: context.motionDuration(
                      const Duration(milliseconds: 160),
                    ),
                    width: tight ? 26 : 28,
                    height: tight ? 26 : 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: controller.isErasing
                          ? c.primaryContainer
                          : Colors.transparent,
                    ),
                    alignment: Alignment.center,
                    child: CustomPaint(
                      size: Size.square(tight ? 17 : 18),
                      painter: _EraserIconPainter(
                        color: controller.isErasing
                            ? c.onPrimaryContainer
                            : c.onSurface,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('scratchpad-undo'),
                  tooltip: '撤销上一笔',
                  onPressed: controller.canUndo ? controller.undo : null,
                  icon: const Icon(Icons.undo_rounded),
                ),
                IconButton(
                  key: const ValueKey('scratchpad-clear'),
                  tooltip: '清空画布',
                  onPressed: controller.hasStrokes ? controller.clear : null,
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
                IconButton(
                  key: const ValueKey('scratchpad-close'),
                  tooltip: '收起草稿板',
                  onPressed: onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            );
            final content = SizedBox(
              height: 40,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: tight ? 6 : 8),
                child: IconButtonTheme(
                  data: IconButtonThemeData(
                    style: IconButton.styleFrom(
                      fixedSize: Size(actionWidth, 34),
                      minimumSize: Size(actionWidth, 34),
                      padding: EdgeInsets.zero,
                      iconSize: tight ? 18 : 19,
                      foregroundColor: c.onSurface,
                      backgroundColor: Colors.transparent,
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ).merge(glass ? ElasticPress.buttonStyle : null),
                  ),
                  child: glass
                      ? GlassHoverGroup(child: actionsRow)
                      : actionsRow,
                ),
              ),
            );

            final pillMaterial = Material(
              color: glass
                  ? Colors.transparent
                  : SurfaceLevel.floatingOf(c).colorOf(c),
              elevation: glass ? 0 : 4,
              shadowColor: Colors.black26,
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: content,
            );

            final pill = glass
                ? ElasticButton(
                    enabled: !reduced,
                    child: LiquidGlass(
                      style: LiquidGlassScope.controlStyleOf(context),
                      shadows: menuShadows(c),
                      child: pillMaterial,
                    ),
                  )
                : pillMaterial;

            return SingleChildScrollView(
              key: const ValueKey('scratchpad-toolbar'),
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              child: pill,
            );
          },
        );
      },
    );
  }
}

class _ColorSwatchButton extends StatelessWidget {
  const _ColorSwatchButton({
    super.key,
    required this.ink,
    required this.slotWidth,
    required this.selected,
    required this.onPressed,
  });

  final ScratchpadInk ink;
  final double slotWidth;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final swatch = ink.resolve(c.brightness);
    return Tooltip(
      message: '${ink.label}画笔',
      child: Semantics(
        button: true,
        selected: selected,
        label: '${ink.label}画笔',
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: slotWidth,
            height: 36,
            child: Center(
              child: AnimatedContainer(
                duration: context.motionDuration(
                  const Duration(milliseconds: 160),
                ),
                width: selected ? 20 : 15,
                height: selected ? 20 : 15,
                padding: EdgeInsets.all(selected ? 2 : 0),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? c.primary : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: swatch,
                    border: Border.all(
                      color: c.outline.withValues(alpha: .35),
                      width: .8,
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
}

class _WidthOptionButton extends StatelessWidget {
  const _WidthOptionButton({
    super.key,
    required this.width,
    required this.slotWidth,
    required this.color,
    required this.selected,
    required this.onPressed,
  });

  final ScratchpadWidth width;
  final double slotWidth;
  final Color color;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Tooltip(
      message: '${width.label}笔宽',
      child: Semantics(
        button: true,
        selected: selected,
        label: '${width.label}笔宽',
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: slotWidth,
            height: 36,
            child: Center(
              child: AnimatedContainer(
                duration: context.motionDuration(
                  const Duration(milliseconds: 160),
                ),
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? c.primaryContainer : Colors.transparent,
                ),
                alignment: Alignment.center,
                child: Container(
                  width: width.previewDiameter,
                  height: width.previewDiameter,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? c.onPrimaryContainer : color,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolbarDivider extends StatelessWidget {
  const _ToolbarDivider({required this.color, this.margin = 4});
  final Color color;
  final double margin;

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 18,
    margin: EdgeInsets.symmetric(horizontal: margin),
    color: color.withValues(alpha: .5),
  );
}

/// 简洁倾斜橡皮擦图标，与 Material Rounded 图标笔触保持一致。
class _EraserIconPainter extends CustomPainter {
  const _EraserIconPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24;
    final sy = size.height / 24;
    canvas.save();
    canvas.scale(sx, sy);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final body = Path()
      ..moveTo(15.6, 4.4)
      ..lineTo(20.1, 8.9)
      ..quadraticBezierTo(21.2, 10.0, 20.1, 11.1)
      ..lineTo(11.7, 19.5)
      ..lineTo(6.6, 19.5)
      ..lineTo(3.9, 16.8)
      ..quadraticBezierTo(2.8, 15.7, 3.9, 14.6)
      ..lineTo(13.4, 4.4)
      ..quadraticBezierTo(14.5, 3.3, 15.6, 4.4)
      ..close();
    canvas.drawPath(body, stroke);
    canvas.drawLine(const Offset(9.2, 9.0), const Offset(15.0, 14.8), stroke);
    canvas.drawLine(const Offset(11.7, 19.5), const Offset(20.5, 19.5), stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_EraserIconPainter oldDelegate) =>
      oldDelegate.color != color;
}
