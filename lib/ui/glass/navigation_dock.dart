import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;

import 'compat.dart';
import 'haptics.dart';
import 'liquid_glass.dart';

const double _dockHeight = 62;
const double _dockEdgeMargin = 21;
const double _dockShadowRoom = 8;
const double _dockBarPadding = 4;
const double _dockMaxItemWidth = 86;
const int _dockFullWidthThreshold = 5;
const double _dockLabelSize = 10;
const double _dockHitPadding = 8;

/// 底部悬浮胶囊与独立浮岛按钮使用的柔和外投影。
List<BoxShadow> dockShadows(ColorScheme colorScheme) {
  final factor = colorScheme.brightness == Brightness.dark ? 2.6 : 1.0;
  return [
    BoxShadow(
      color: colorScheme.shadow.withValues(alpha: 0.08 * factor),
      blurRadius: 24,
      offset: const Offset(0, 8),
    ),
    BoxShadow(
      color: colorScheme.shadow.withValues(alpha: 0.04 * factor),
      blurRadius: 4,
      offset: const Offset(0, 1),
    ),
  ];
}

/// 悬浮导航栏与分段条的目标项模型。
class NavigationDockDestination {
  const NavigationDockDestination({required this.glyph, required this.label});

  final Glyph glyph;
  final String label;
}

/// 悬浮液态玻璃导航栏（支持底部横向与宽屏右侧纵向两种形态）。
class NavigationDock extends StatelessWidget {
  const NavigationDock({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    this.axis = Axis.horizontal,
  });

  final List<NavigationDockDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Axis axis;

  static double heightOf(BuildContext context) =>
      _dockHeight +
      MediaQuery.textScalerOf(context).scale(_dockLabelSize) -
      _dockLabelSize;

  static double _bottomMarginOf(BuildContext context) =>
      math.max(_dockEdgeMargin, MediaQuery.paddingOf(context).bottom);

  /// 底部悬浮导航栏占用的安全留白高度。
  static double insetOf(BuildContext context) =>
      heightOf(context) + _bottomMarginOf(context);

  /// 宽屏右侧竖向导航栏占用的安全留白宽度。
  static double sideInsetOf(BuildContext context) =>
      heightOf(context) +
      _dockEdgeMargin * 2 +
      MediaQuery.paddingOf(context).right;

  @override
  Widget build(BuildContext context) {
    final barThickness = heightOf(context);
    if (axis == Axis.vertical) {
      final useGlassVertical =
          LiquidGlassScope.of(context) &&
          destinations.length >= 2 &&
          destinations.length <= 6 &&
          selectedIndex >= 0 &&
          selectedIndex < destinations.length;
      final reduceMotion = context.reduceMotion;
      return SafeArea(
        left: false,
        child: Padding(
          padding: const EdgeInsets.all(_dockEdgeMargin),
          child: Center(
            child: AnimatedSwitcher(
              duration: context.motionDuration(
                const Duration(milliseconds: 240),
                reduced: const Duration(milliseconds: 110),
              ),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  for (final child in previous)
                    ExcludeFocus(
                      child: ExcludeSemantics(
                        child: IgnorePointer(child: child),
                      ),
                    ),
                  ?current,
                ],
              ),
              transitionBuilder: (child, animation) =>
                  LiquidGlassFade(opacity: animation, child: child),
              child: useGlassVertical
                  ? LayoutBuilder(
                      key: const ValueKey('glass-vertical-dock'),
                      builder: (context, constraints) =>
                          modern.GlassSegmentedControl(
                            direction: Axis.vertical,
                            height: barThickness,
                            segmentExtent: math.min(
                              _dockMaxItemWidth,
                              constraints.maxHeight / destinations.length,
                            ),
                            segments: [
                              for (final item in destinations)
                                modern.GlassSegment(
                                  icon: Icon(item.glyph, size: 22),
                                  label: item.label,
                                ),
                            ],
                            selectedIndex: selectedIndex,
                            onSegmentSelected: (index) {
                              if (index != selectedIndex) {
                                AppHaptics.selection(context);
                              }
                              onSelected(index);
                            },
                            activeSelectedColor: context.colorScheme.primary,
                            interactionBehavior: reduceMotion
                                ? modern.GlassInteractionBehavior.none
                                : modern.GlassInteractionBehavior.full,
                            quality: LiquidGlassScope.modernQualityOf(context),
                            settings: LiquidGlassScope.dockStyleOf(context)
                                .modernSettings,
                          ),
                    )
                  : ConstrainedBox(
                      key: const ValueKey('solid-vertical-dock'),
                      constraints: BoxConstraints(
                        maxHeight:
                            destinations.length * _dockMaxItemWidth +
                            _dockBarPadding * 4,
                      ),
                      child: SizedBox(
                        width: barThickness,
                        child: _FallbackNavigationBar(
                          axis: Axis.vertical,
                          destinations: destinations,
                          selectedIndex: selectedIndex,
                          onSelected: onSelected,
                          labelsOnly: false,
                          compact: false,
                        ),
                      ),
                    ),
            ),
          ),
        ),
      );
    }

    final bar = Padding(
      padding: EdgeInsets.fromLTRB(
        _dockEdgeMargin,
        _dockShadowRoom,
        _dockEdgeMargin,
        _bottomMarginOf(context),
      ),
      child: _ExpandedHitArea(
        slop: _dockHitPadding,
        child: SizedBox(
          height: barThickness,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: destinations.length >= _dockFullWidthThreshold
                        ? double.infinity
                        : destinations.length * _dockMaxItemWidth +
                              _dockBarPadding * 4,
                  ),
                  child: FloatingNavigationBar(
                    destinations: destinations,
                    selectedIndex: selectedIndex,
                    onSelected: onSelected,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return SizedBox(
      width: double.infinity,
      height: _dockShadowRoom + barThickness + _bottomMarginOf(context),
      child: RepaintBoundary(child: bar),
    );
  }
}

/// 放宽胶囊底栏周围的触控命中边距，减少靠近屏幕边缘点击落空。
class _ExpandedHitArea extends SingleChildRenderObjectWidget {
  const _ExpandedHitArea({required this.slop, super.child});

  final double slop;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderExpandedHitArea(slop);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderExpandedHitArea renderObject,
  ) {
    renderObject.slop = slop;
  }
}

class _RenderExpandedHitArea extends RenderProxyBox {
  _RenderExpandedHitArea(this.slop);

  double slop;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (size.contains(position)) {
      return super.hitTest(result, position: position);
    }
    if (size.isEmpty ||
        !(Offset.zero & size).inflate(slop).contains(position)) {
      return false;
    }
    final radius = size.shortestSide / 2;
    final projected = Offset(
      position.dx.clamp(radius, math.max(radius, size.width - radius)),
      size.height / 2,
    );
    if (!hitTestChildren(result, position: projected)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}

/// 由外部代码控制按压与悬停轻弹状态的句柄接口。
abstract interface class ElasticPressHandle {
  void press(Offset position);
  void drag(Offset position);
  void release();
  void hover(bool entered);
}

/// 按钮与浮层胶囊的轻弹按压手势外壳。
///
/// 按压时以标准物理弹簧产生轻微膨胀与柔和跟随位移，松手平滑回弹；
/// 仅作用在绘制变换层，不改变实际排版布局。在“减少动态效果”下自动降级为静止。
class ElasticPress extends StatefulWidget {
  const ElasticPress({
    super.key,
    this.enabled = true,
    this.pullPastEdges = false,
    this.maxGrowth = 12,
    this.maxPull,
    this.panelOf,
    required this.child,
  });

  /// 移除 Material 水波纹与按压叠色，让轻弹手势成为唯一视觉反馈。
  static const buttonStyle = ButtonStyle(
    splashFactory: NoSplash.splashFactory,
    overlayColor: WidgetStateMapper<Color?>({
      WidgetState.pressed: Colors.transparent,
    }),
  );

  final bool enabled;
  final bool pullPastEdges;
  final double maxGrowth;
  final double? maxPull;
  final Rect Function(RenderBox box)? panelOf;
  final Widget child;

  static ElasticPressHandle? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<_ElasticPressState>();

  /// 按控件最长边计算受限的膨胀比例，避免大卡片过度放大。
  static double growthOf(double side, {double maxGrowth = 12}) =>
      side <= 0 ? 0.0 : math.min(0.14, maxGrowth / side);

  @override
  State<ElasticPress> createState() => _ElasticPressState();
}

class _ElasticPressState extends State<ElasticPress>
    with TickerProviderStateMixin
    implements ElasticPressHandle {
  static final _pressSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 340,
    ratio: 0.72,
  );
  static final _releaseSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 320,
    ratio: 0.70,
  );
  static final _hoverSpring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 220),
    bounce: 0.12,
  );
  static const _hoverScaleLift = 0.32;
  static const _pullScaleFactor = 0.36;

  late final AnimationController _pressCtrl = AnimationController.unbounded(
    vsync: this,
  );
  late final AnimationController _hoverCtrl = AnimationController.unbounded(
    vsync: this,
  );
  late final AnimationController _pullXCtrl = AnimationController.unbounded(
    vsync: this,
  );
  late final AnimationController _pullYCtrl = AnimationController.unbounded(
    vsync: this,
  );
  late final Listenable _motion = Listenable.merge([
    _pressCtrl,
    _hoverCtrl,
    _pullXCtrl,
    _pullYCtrl,
  ]);

  int? _activePointer;
  int _hoverCount = 0;
  Offset _pressOrigin = Offset.zero;
  bool _pendingRelease = false;
  bool _reduceMotion = false;

  bool get _isActive => widget.enabled && !_reduceMotion;

  @override
  void initState() {
    super.initState();
    _pressCtrl.addListener(_maybeFinishRelease);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (!_isActive) _resetAll();
  }

  @override
  void didUpdateWidget(ElasticPress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isActive) _resetAll();
  }

  @override
  void dispose() {
    _pressCtrl.removeListener(_maybeFinishRelease);
    _pressCtrl.dispose();
    _hoverCtrl.dispose();
    _pullXCtrl.dispose();
    _pullYCtrl.dispose();
    super.dispose();
  }

  void _resetAll() {
    _activePointer = null;
    _pendingRelease = false;
    _pressCtrl.value = 0;
    _hoverCtrl.value = 0;
    _pullXCtrl.value = 0;
    _pullYCtrl.value = 0;
  }

  void _animateSpring(
    AnimationController ctrl,
    double target,
    SpringDescription spring,
  ) {
    if (!_isActive) {
      ctrl.value = target;
      return;
    }
    ctrl.animateWith(
      SpringSimulation(spring, ctrl.value, target, ctrl.velocity),
    );
  }

  double _softClamp(double delta, double limit) {
    if (limit <= 0 || delta == 0) return 0;
    final abs = delta.abs();
    return delta.sign * (limit * abs / (abs + limit * 1.8));
  }

  void _beginPress(Offset local) {
    _pressOrigin = local;
    _pendingRelease = false;
    _animateSpring(_pressCtrl, 1.0, _pressSpring);
  }

  void _updateDrag(Offset local) {
    final renderBox = context.findRenderObject();
    if (renderBox is! RenderBox || !renderBox.hasSize) return;
    final panel =
        widget.panelOf?.call(renderBox) ?? Offset.zero & renderBox.size;
    final limit = widget.maxPull ?? math.min(8.0, panel.shortestSide * 0.16);
    final rawDelta = widget.pullPastEdges
        ? local -
              Offset(
                local.dx.clamp(panel.left, panel.right),
                local.dy.clamp(panel.top, panel.bottom),
              )
        : local - _pressOrigin;
    _pullXCtrl.value = _softClamp(rawDelta.dx, limit);
    _pullYCtrl.value = _softClamp(rawDelta.dy, limit);
  }

  void _endPress() {
    _activePointer = null;
    _animateSpring(_pullXCtrl, 0, _releaseSpring);
    _animateSpring(_pullYCtrl, 0, _releaseSpring);
    _pendingRelease = true;
    _maybeFinishRelease();
  }

  void _maybeFinishRelease() {
    if (!_pendingRelease || _pressCtrl.value < 0.72) return;
    _pendingRelease = false;
    _animateSpring(_pressCtrl, 0, _releaseSpring);
  }

  void _onPointerDown(PointerDownEvent event) {
    if (!_isActive ||
        _activePointer != null ||
        event.buttons & kPrimaryButton == 0) {
      return;
    }
    _activePointer = event.pointer;
    _beginPress(event.localPosition);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!mounted || !_isActive || event.pointer != _activePointer) return;
    _updateDrag(event.localPosition);
  }

  void _onPointerEnd(PointerEvent event) {
    if (!mounted || event.pointer != _activePointer) return;
    _endPress();
  }

  Offset _toLocal(Offset global) {
    final box = context.findRenderObject() as RenderBox?;
    return box == null ? Offset.zero : box.globalToLocal(global);
  }

  @override
  void press(Offset position) {
    if (_isActive) _beginPress(_toLocal(position));
  }

  @override
  void drag(Offset position) {
    if (_isActive) _updateDrag(_toLocal(position));
  }

  @override
  void release() => _endPress();

  @override
  void hover(bool entered) {
    if (!mounted) return;
    _hoverCount = math.max(0, _hoverCount + (entered ? 1 : -1));
    if (!_isActive) {
      _hoverCtrl.value = 0;
      return;
    }
    _animateSpring(
      _hoverCtrl,
      _hoverCount > 0 ? _hoverScaleLift : 0.0,
      _hoverSpring,
    );
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onPointerDown,
    onPointerMove: _onPointerMove,
    onPointerUp: _onPointerEnd,
    onPointerCancel: _onPointerEnd,
    child: AnimatedBuilder(
      animation: _motion,
      child: widget.child,
      builder: (_, child) {
        final pressVal = _pressCtrl.value.clamp(0.0, 1.35);
        final hoverVal = _hoverCtrl.value.clamp(0.0, 1.0);
        final lift = pressVal + (1 - pressVal.clamp(0.0, 1.0)) * hoverVal;
        return _ElasticTransform(
          lift: lift,
          pull: Offset(_pullXCtrl.value, _pullYCtrl.value),
          maxGrowth: widget.maxGrowth,
          pullScale: _pullScaleFactor,
          panelOf: widget.panelOf,
          child: child,
        );
      },
    ),
  );
}

class _ElasticTransform extends SingleChildRenderObjectWidget {
  const _ElasticTransform({
    required this.lift,
    required this.pull,
    required this.maxGrowth,
    required this.pullScale,
    required this.panelOf,
    super.child,
  });

  final double lift;
  final Offset pull;
  final double maxGrowth;
  final double pullScale;
  final Rect Function(RenderBox box)? panelOf;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderElasticTransform(lift, pull, maxGrowth, pullScale, panelOf);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderElasticTransform renderObject,
  ) {
    renderObject
      ..lift = lift
      ..pull = pull
      ..maxGrowth = maxGrowth
      ..pullScale = pullScale
      ..panelOf = panelOf;
  }
}

class _RenderElasticTransform extends RenderProxyBox {
  _RenderElasticTransform(
    this._lift,
    this._pull,
    this._maxGrowth,
    this._pullScale,
    this._panelOf,
  );

  double _lift;
  set lift(double value) {
    if (value == _lift) return;
    _lift = value;
    markNeedsPaint();
  }

  Offset _pull;
  set pull(Offset value) {
    if (value == _pull) return;
    _pull = value;
    markNeedsPaint();
  }

  double _maxGrowth;
  set maxGrowth(double value) {
    if (value == _maxGrowth) return;
    _maxGrowth = value;
    markNeedsPaint();
  }

  double _pullScale;
  set pullScale(double value) {
    if (value == _pullScale) return;
    _pullScale = value;
    markNeedsPaint();
  }

  Rect Function(RenderBox box)? _panelOf;
  set panelOf(Rect Function(RenderBox box)? value) {
    if (value == _panelOf) return;
    _panelOf = value;
    markNeedsPaint();
  }

  bool get _hasTransform =>
      child != null &&
      hasSize &&
      !size.isEmpty &&
      (_lift.abs() > 1e-4 || _pull != Offset.zero);

  Matrix4 get _matrix {
    final panel = _panelOf?.call(child!) ?? Offset.zero & size;
    final baseScale =
        1.0 +
        _lift * ElasticPress.growthOf(panel.longestSide, maxGrowth: _maxGrowth);
    final stretchX = panel.width > 0
        ? 1.0 + (_pull.dx.abs() / panel.width) * _pullScale
        : 1.0;
    final stretchY = panel.height > 0
        ? 1.0 + (_pull.dy.abs() / panel.height) * _pullScale
        : 1.0;
    final sx = baseScale * stretchX;
    final sy = baseScale * stretchY;
    final c = panel.center;
    return Matrix4.diagonal3Values(sx, sy, 1)..setTranslationRaw(
      c.dx * (1 - sx) + _pull.dx,
      c.dy * (1 - sy) + _pull.dy,
      0,
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (_hasTransform) transform.multiply(_matrix);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (!_hasTransform) {
      return super.hitTestChildren(result, position: position);
    }
    return result.addWithPaintTransform(
      transform: _matrix,
      position: position,
      hitTest: (result, local) =>
          super.hitTestChildren(result, position: local),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_hasTransform) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _matrix,
      super.paint,
      oldLayer: layer is TransformLayer ? layer as TransformLayer : null,
    );
  }
}

/// 桌面端悬停时驱动外层 [ElasticPress] 产生轻微抬升。
class ElasticHover extends StatefulWidget {
  const ElasticHover({super.key, required this.child});

  final Widget child;

  @override
  State<ElasticHover> createState() => _ElasticHoverState();
}

class _ElasticHoverState extends State<ElasticHover> {
  ElasticPressHandle? _handle;

  void _enter(PointerEnterEvent event) {
    if (event.kind == PointerDeviceKind.touch || _handle != null) return;
    _handle = ElasticPress.maybeOf(context)?..hover(true);
  }

  void _leave() {
    _handle?.hover(false);
    _handle = null;
  }

  @override
  void dispose() {
    _leave();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    opaque: false,
    onEnter: _enter,
    onExit: (_) => _leave(),
    child: widget.child,
  );
}

/// 为图标按钮与填充按钮统一包裹 [ElasticPress]，并在减少动态效果下保留柔和按压高光。
class ElasticButton extends StatelessWidget {
  const ElasticButton({super.key, this.enabled = true, required this.child});

  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = enabled && !MediaQuery.disableAnimationsOf(context);
    final style = active
        ? ElasticPress.buttonStyle
        : ButtonStyle(
            splashFactory: NoSplash.splashFactory,
            overlayColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.pressed)) {
                return theme.colorScheme.onSurface.withValues(alpha: 0.08);
              }
              if (states.contains(WidgetState.hovered)) {
                return theme.colorScheme.onSurface.withValues(alpha: 0.04);
              }
              return null;
            }),
          );
    return ElasticPress(
      enabled: active,
      child: Theme(
        data: theme.copyWith(
          splashFactory: NoSplash.splashFactory,
          highlightColor: active
              ? Colors.transparent
              : theme.colorScheme.onSurface.withValues(alpha: 0.08),
        ),
        child: IconTheme(
          data: IconTheme.of(context),
          child: IconButtonTheme(
            data: IconButtonThemeData(
              style: style.merge(IconButtonTheme.of(context).style),
            ),
            child: FilledButtonTheme(
              data: FilledButtonThemeData(
                style: style.merge(FilledButtonTheme.of(context).style),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// 底部导航栏与页内分段控件的统一入口。
///
/// - 液态玻璃开启且段数处于 2–6 之间且有选中项时，直接基于纯 MIT 的
///   `liquid_glass_widgets`（[modern.GlassTabBar.bottom] / [modern.GlassSegmentedControl]）；
/// - 关闭液态玻璃，或遇到多行分段中未选中行 / 单项行等边界场景时，
///   回退至原创轻量胶囊导航/分段控件，保留顺滑切换与完整无障碍语义。
class FloatingNavigationBar extends StatelessWidget {
  const FloatingNavigationBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    this.labelsOnly = false,
    this.compact = false,
    this.contentQuarterTurns = 0,
  });

  final List<NavigationDockDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool labelsOnly;
  final bool compact;
  final int contentQuarterTurns;

  static const double _compactBarHeight = 56;
  static const double _compactLabelSize = 11;

  static double compactHeightOf(BuildContext context) =>
      _compactBarHeight +
      MediaQuery.textScalerOf(context).scale(_compactLabelSize) -
      _compactLabelSize;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final glass = LiquidGlassScope.of(context);
    final reduceMotion = context.reduceMotion;
    final canUseLibrary =
        glass &&
        contentQuarterTurns == 0 &&
        selectedIndex >= 0 &&
        selectedIndex < destinations.length &&
        destinations.length >= 2 &&
        destinations.length <= 6;

    final Widget content;
    if (canUseLibrary) {
      final quality = LiquidGlassScope.modernQualityOf(context);
      final settings = LiquidGlassScope.dockStyleOf(context).modernSettings;
      final interaction = reduceMotion
          ? modern.GlassInteractionBehavior.none
          : modern.GlassInteractionBehavior.full;
      content = LayoutBuilder(
        key: const ValueKey('glass-nav-bar'),
        builder: (context, constraints) {
          final height = constraints.hasBoundedHeight
              ? constraints.maxHeight
              : (compact
                    ? compactHeightOf(context)
                    : NavigationDock.heightOf(context));
          if (labelsOnly) {
            return modern.GlassSegmentedControl(
              segments: [
                for (final item in destinations)
                  modern.GlassSegment(label: item.label),
              ],
              selectedIndex: selectedIndex,
              onSegmentSelected: (index) {
                if (index != selectedIndex) AppHaptics.selection(context);
                onSelected(index);
              },
              height: height,
              activeSelectedColor: scheme.primary,
              selectedTextStyle: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: scheme.primary,
              ),
              unselectedTextStyle: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: scheme.onSurface,
              ),
              interactionBehavior: interaction,
              quality: quality,
              settings: settings,
            );
          }
          return modern.GlassTabBar.bottom(
            tabs: [
              for (final item in destinations)
                modern.GlassTab(icon: Icon(item.glyph), label: item.label),
            ],
            selectedIndex: selectedIndex,
            onTabSelected: (index) {
              if (index != selectedIndex) AppHaptics.selection(context);
              onSelected(index);
            },
            selectedIconColor: scheme.primary,
            selectedLabelColor: scheme.primary,
            unselectedIconColor: scheme.onSurface,
            unselectedLabelColor: scheme.onSurface,
            iconSize: compact ? 22 : 24,
            labelFontSize: compact ? 11 : 10.5,
            iconLabelSpacing: compact ? 2 : 3,
            horizontalPadding: 0,
            verticalPadding: 0,
            barHeight: height,
            interactionBehavior: interaction,
            quality: quality,
            settings: settings,
          );
        },
      );
    } else {
      content = _FallbackNavigationBar(
        key: const ValueKey('solid-nav-bar'),
        axis: Axis.horizontal,
        destinations: destinations,
        selectedIndex: selectedIndex,
        onSelected: onSelected,
        labelsOnly: labelsOnly,
        compact: compact,
      );
    }

    return AnimatedSwitcher(
      duration: context.motionDuration(
        const Duration(milliseconds: 240),
        reduced: const Duration(milliseconds: 110),
      ),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.center,
        fit: StackFit.passthrough,
        clipBehavior: Clip.none,
        children: [
          for (final child in previous)
            Positioned.fill(
              child: ExcludeFocus(
                child: ExcludeSemantics(child: IgnorePointer(child: child)),
              ),
            ),
          ?current,
        ],
      ),
      transitionBuilder: (child, animation) =>
          LiquidGlassFade(opacity: animation, child: child),
      child: content,
    );
  }
}

/// 关闭液态玻璃或处于边界分段场景（如多行分段中的未选中行）时的轻量原创导航/分段栏。
class _FallbackNavigationBar extends StatefulWidget {
  const _FallbackNavigationBar({
    super.key,
    required this.axis,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.labelsOnly,
    required this.compact,
  });

  final Axis axis;
  final List<NavigationDockDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool labelsOnly;
  final bool compact;

  @override
  State<_FallbackNavigationBar> createState() => _FallbackNavigationBarState();
}

class _FallbackNavigationBarState extends State<_FallbackNavigationBar> {
  int? _dragIndex;
  int? _hoveredIndex;

  int get _activeIndex => _dragIndex ?? widget.selectedIndex;

  int _indexForOffset(Offset local, Size size) {
    final count = widget.destinations.length;
    if (count <= 1) return 0;
    final horizontal = widget.axis == Axis.horizontal;
    final span = (horizontal ? size.width : size.height) - _dockBarPadding * 2;
    if (span <= 0) return 0;
    final raw = horizontal
        ? (Directionality.of(context) == TextDirection.rtl
              ? size.width - local.dx
              : local.dx)
        : local.dy;
    final normalized = (raw - _dockBarPadding) / span;
    return (normalized * count).floor().clamp(0, count - 1);
  }

  void _select(int index) {
    if (index < 0 || index >= widget.destinations.length) return;
    if (index != widget.selectedIndex) {
      AppHaptics.selection(context);
      widget.onSelected(index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final glass = LiquidGlassScope.of(context);
    final count = widget.destinations.length;
    final horizontal = widget.axis == Axis.horizontal;
    final indicatorDuration = context.motionDuration(
      const Duration(milliseconds: 220),
      reduced: const Duration(milliseconds: 120),
    );
    final pillColor = glass
        ? glassFillOf(scheme)
        : SurfaceLevel.floatingOf(scheme).next.colorOf(scheme);
    final labelSize = widget.labelsOnly
        ? 14.0
        : widget.compact
        ? 11.0
        : 10.5;
    final iconSize = widget.compact ? 22.0 : 24.0;

    final inner = Padding(
      padding: const EdgeInsets.all(_dockBarPadding),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final slotExtent = count == 0
              ? 0.0
              : (horizontal ? size.width : size.height) / count;
          final active = _activeIndex;
          final showIndicator = active >= 0 && active < count;
          final isRtl = Directionality.of(context) == TextDirection.rtl;

          double indicatorLeft() {
            if (!horizontal) return 0;
            final index = isRtl ? (count - 1 - active) : active;
            return index * slotExtent;
          }

          Widget buildCell(int index, NavigationDockDestination item) {
            final selected = index == active;
            final hovered = index == _hoveredIndex && !selected;
            final fg = selected ? scheme.primary : scheme.onSurfaceVariant;
            return Expanded(
              child: _FallbackBarCell(
                selected: selected,
                hovered: hovered,
                label: item.label,
                onActivate: () => _select(index),
                onHover: (inside) {
                  if (inside && _hoveredIndex != index) {
                    setState(() => _hoveredIndex = index);
                  } else if (!inside && _hoveredIndex == index) {
                    setState(() => _hoveredIndex = null);
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (!widget.labelsOnly) ...[
                        GlyphIcon(item.glyph, size: iconSize, color: fg),
                        const SizedBox(height: 2),
                      ],
                      Text(
                        item.label,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: labelSize,
                          height: 1.25,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: fg,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: horizontal && count > 1
                ? (d) => setState(
                    () => _dragIndex = _indexForOffset(d.localPosition, size),
                  )
                : null,
            onHorizontalDragUpdate: horizontal && count > 1
                ? (d) {
                    final next = _indexForOffset(d.localPosition, size);
                    if (next != _dragIndex) {
                      AppHaptics.selection(context);
                      setState(() => _dragIndex = next);
                    }
                  }
                : null,
            onHorizontalDragEnd: horizontal && count > 1
                ? (_) {
                    final target = _dragIndex;
                    setState(() => _dragIndex = null);
                    if (target != null && target != widget.selectedIndex) {
                      widget.onSelected(target);
                    }
                  }
                : null,
            onHorizontalDragCancel: horizontal && count > 1
                ? () => setState(() => _dragIndex = null)
                : null,
            child: Stack(
              children: [
                if (showIndicator)
                  AnimatedPositioned(
                    duration: _dragIndex != null
                        ? const Duration(milliseconds: 90)
                        : indicatorDuration,
                    curve: Curves.easeOutCubic,
                    left: indicatorLeft(),
                    top: horizontal ? 0 : active * slotExtent,
                    width: horizontal ? slotExtent : size.width,
                    height: horizontal ? size.height : slotExtent,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: pillColor,
                          shape: AppShape.full,
                        ),
                      ),
                    ),
                  ),
                if (horizontal)
                  Row(
                    children: [
                      for (var i = 0; i < count; i++)
                        buildCell(i, widget.destinations[i]),
                    ],
                  )
                else
                  Column(
                    children: [
                      for (var i = 0; i < count; i++)
                        buildCell(i, widget.destinations[i]),
                    ],
                  ),
              ],
            ),
          );
        },
      ),
    );

    if (glass) {
      return LiquidGlass(
        style: LiquidGlassScope.dockStyleOf(context),
        shadows: dockShadows(scheme),
        child: Material(
          color: Colors.transparent,
          shape: AppShape.full,
          child: inner,
        ),
      );
    }

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: SurfaceLevel.floatingOf(scheme).colorOf(scheme),
        shape: AppShape.full,
        shadows: dockShadows(scheme),
      ),
      child: Material(
        color: Colors.transparent,
        shape: AppShape.full,
        clipBehavior: Clip.antiAlias,
        child: inner,
      ),
    );
  }
}

class _FallbackBarCell extends StatefulWidget {
  const _FallbackBarCell({
    required this.selected,
    required this.hovered,
    required this.label,
    required this.onActivate,
    required this.onHover,
    required this.child,
  });

  final bool selected;
  final bool hovered;
  final String label;
  final VoidCallback onActivate;
  final ValueChanged<bool> onHover;
  final Widget child;

  @override
  State<_FallbackBarCell> createState() => _FallbackBarCellState();
}

class _FallbackBarCellState extends State<_FallbackBarCell> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Semantics(
      container: true,
      button: true,
      selected: widget.selected,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onActivate,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onActivate();
              return null;
            },
          ),
        },
        child: MouseRegion(
          onEnter: (e) {
            if (e.kind != PointerDeviceKind.touch) widget.onHover(true);
          },
          onExit: (_) => widget.onHover(false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: widget.onActivate,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: _focused
                    ? scheme.onSurface.withValues(alpha: 0.1)
                    : widget.hovered
                    ? scheme.onSurface.withValues(alpha: 0.06)
                    : Colors.transparent,
                shape: AppShape.full.copyWith(
                  side: _focused ? focusRingSide(scheme) : BorderSide.none,
                ),
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
