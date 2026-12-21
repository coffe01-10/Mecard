// Adapted from GPL-3.0 upstream code. See third_party/GPL-3.0/NOTICE.md.
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;

import 'compat.dart';
import 'haptics.dart';
import 'liquid_glass.dart';
import 'motion.dart';
import 'navigation_dock.dart';

const _alertRadius = 34.0;
const _alertDuration = Duration(milliseconds: 404);
const _reducedAlertDuration = Duration(milliseconds: 160);
final _alertSpring = SpringCurve(
  SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 275),
  ),
  seconds: _alertDuration.inMicroseconds / Duration.microsecondsPerSecond,
);

Future<T?> showGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool glassSurface = true,
}) {
  final reduceMotion = context.reduceMotion;
  return Navigator.of(context, rootNavigator: true).push<T>(
    _GlassDialogRoute<T>(
      builder: builder,
      glassSurface: glassSurface,
      duration: context.motionDuration(
        _alertDuration,
        reduced: _reducedAlertDuration,
      ),
      reduceMotion: reduceMotion,
      barrierColor: context.colorScheme.scrim.withValues(
        alpha: context.colorScheme.brightness == Brightness.dark ? .48 : .2,
      ),
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    ),
  );
}

/// FlClash 同源的底部悬浮液态玻璃面板：
/// - 共享液态玻璃材质、高光折边、柔暗幕布与弹簧入场动效；
/// - 内置高度变化平滑动画（增删表单项时整张玻璃面板柔和伸缩）；
/// - 支持键盘弹出避让与顶部下拉手势关闭。
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  if (LiquidGlassScope.modernOf(context) && !context.reduceMotion) {
    final outerTheme = Theme.of(context);
    final outerScheme = outerTheme.colorScheme;
    final outerDark = outerScheme.brightness == Brightness.dark;
    final floatingSurface = SurfaceLevel.floatingOf(outerScheme)
        .colorOf(outerScheme);
    return modern.GlassModalSheet.show<T>(
      context: context,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final scheme = theme.colorScheme;
        final dark = scheme.brightness == Brightness.dark;
        final sheetFill = dark
            ? scheme.surfaceContainerHighest.withValues(alpha: .58)
            : scheme.surface.withValues(alpha: .82);
        // 必须使用默认 MaterialType.canvas（而非 transparency）并显式提供 textStyle，
        // 否则脱离 Scaffold 的模态路由内未指定样式的文字会退化为红字黄双下划线调试样式。
        return Material(
          color: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          textStyle: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurface,
            decoration: TextDecoration.none,
          ),
          child: IconTheme(
            data: theme.iconTheme.copyWith(color: scheme.onSurfaceVariant),
            child: Theme(
              data: theme.copyWith(
                inputDecorationTheme: theme.inputDecorationTheme.copyWith(
                  fillColor: sheetFill,
                  hoverColor: Colors.transparent,
                  focusColor: Colors.transparent,
                ),
              ),
              child: Padding(
                padding: EdgeInsets.only(
                  top: 22,
                  bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
                ),
                child: builder(sheetContext),
              ),
            ),
          ),
        );
      },
      useRootNavigator: true,
      detents: const {modern.GlassSheetDetent.fitted},
      topBorderRadius: _alertRadius,
      bottomBorderRadius: _alertRadius,
      horizontalMargin: 12,
      bottomMargin: 12,
      dragIndicatorTopPadding: 10,
      dragIndicatorColor: outerScheme.onSurfaceVariant.withValues(alpha: .32),
      expandedColor: floatingSurface,
      expandedDarkColor: floatingSurface,
      barrierColor: outerScheme.scrim.withValues(alpha: outerDark ? .48 : .2),
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      quality: LiquidGlassScope.modernQualityOf(context),
      settings: LiquidGlassScope.alertStyleOf(context).modernSettings,
    );
  }
  final reduceMotion = context.reduceMotion;
  return Navigator.of(context, rootNavigator: true).push<T>(
    _GlassSheetRoute<T>(
      builder: builder,
      duration: context.motionDuration(
        _alertDuration,
        reduced: _reducedAlertDuration,
      ),
      reduceMotion: reduceMotion,
      barrierColor: context.colorScheme.scrim.withValues(
        alpha: context.colorScheme.brightness == Brightness.dark ? .48 : .2,
      ),
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    ),
  );
}

class _GlassSheetRoute<T> extends PopupRoute<T> {
  _GlassSheetRoute({
    required this.builder,
    required this.duration,
    required this.reduceMotion,
    required this.barrierColor,
    required this.barrierLabel,
  });

  final WidgetBuilder builder;
  final Duration duration;
  final bool reduceMotion;
  @override
  final Color barrierColor;
  @override
  final String barrierLabel;
  @override
  bool get barrierDismissible => true;
  @override
  Duration get transitionDuration => duration;

  late final _spring = CurvedAnimation(
    parent: animation!,
    curve: reduceMotion ? Curves.easeOutCubic : _alertSpring,
    reverseCurve: reduceMotion ? Curves.easeInCubic : _alertSpring.flipped,
  );

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: _GlassSheetShell(child: Builder(builder: builder)),
  );

  @override
  Widget buildModalBarrier() => LiquidGlassVeil(
    color: _spring.drive(
      ColorTween(begin: barrierColor.withValues(alpha: 0), end: barrierColor),
    ),
    child: ModalBarrier(
      dismissible: barrierDismissible,
      semanticsLabel: barrierLabel,
      barrierSemanticsDismissible: semanticsDismissible,
    ),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _SheetTransition(
    animation: _spring,
    reduceMotion: reduceMotion,
    child: child,
  );

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }
}

class _SheetTransition extends StatefulWidget {
  const _SheetTransition({
    required this.animation,
    required this.reduceMotion,
    required this.child,
  });

  final Animation<double> animation;
  final bool reduceMotion;
  final Widget child;

  @override
  State<_SheetTransition> createState() => _SheetTransitionState();
}

class _SheetTransitionState extends State<_SheetTransition> {
  double? _heldScale;

  double get _scale => widget.reduceMotion
      ? 1.0
      : (_heldScale ?? 0.94 + 0.06 * widget.animation.value);

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_handleStatus);
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_handleStatus);
    super.dispose();
  }

  void _handleStatus(AnimationStatus status) {
    _heldScale = status == AnimationStatus.reverse ? _scale : null;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.reduceMotion) {
      if (LiquidGlassScope.modernOf(context)) {
        return GlassReveal(animation: widget.animation, child: widget.child);
      }
      return LiquidGlassFade(opacity: widget.animation, child: widget.child);
    }
    return LiquidGlassFade(
      opacity: widget.animation,
      child: AnimatedBuilder(
        animation: widget.animation,
        builder: (_, child) {
          final dy = (1 - widget.animation.value) * 32.0;
          return Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(
              scale: _scale,
              alignment: Alignment.bottomCenter,
              child: child,
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}

class _GlassSheetShell extends StatefulWidget {
  const _GlassSheetShell({required this.child});

  final Widget child;

  @override
  State<_GlassSheetShell> createState() => _GlassSheetShellState();
}

class _GlassSheetShellState extends State<_GlassSheetShell> {
  final _sheetBodyKey = GlobalKey();
  double _dragOffset = 0;
  bool _dragging = false;
  bool _dismissThresholdArmed = false;

  void _onDragUpdate(DragUpdateDetails details) {
    final next = _dragOffset + details.delta.dy;
    final clamped = next < 0 ? next * .18 : next;
    final armed = clamped > 72;
    if (armed && !_dismissThresholdArmed) {
      AppHaptics.selection(context);
    }
    _dismissThresholdArmed = armed;
    setState(() {
      _dragging = true;
      _dragOffset = clamped;
    });
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    _dismissThresholdArmed = false;
    if (_dragOffset > 72 || velocity > 650) {
      Navigator.maybePop(context);
      return;
    }
    if (_dragOffset != 0 || _dragging) {
      setState(() {
        _dragging = false;
        _dragOffset = 0;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final glass = LiquidGlassScope.of(context);
    final scheme = context.colorScheme;
    final theme = Theme.of(context);
    final dark = scheme.brightness == Brightness.dark;
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    final sheetFill = glass
        ? (dark
              ? scheme.surfaceContainerHighest.withValues(alpha: .58)
              : scheme.surface.withValues(alpha: .78))
        : (dark ? scheme.surfaceContainerHigh : scheme.surface);

    final sheetBody = Column(
      key: _sheetBodyKey,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragUpdate: _onDragUpdate,
          onVerticalDragEnd: _onDragEnd,
          onVerticalDragCancel: () {
            if (_dragOffset != 0 || _dragging) {
              setState(() {
                _dragging = false;
                _dragOffset = 0;
              });
            }
          },
          child: Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.onSurfaceVariant.withValues(alpha: .32),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
        ),
        Flexible(child: widget.child),
      ],
    );
    final sheetSizeDuration = context.motionDuration(
      const Duration(milliseconds: 240),
      reduced: Duration.zero,
    );

    final surface = Material(
      color: glass
          ? Colors.transparent
          : SurfaceLevel.floatingOf(scheme).colorOf(scheme),
      surfaceTintColor: Colors.transparent,
      elevation: glass ? 0 : 8,
      shadowColor: scheme.shadow.withValues(alpha: .16),
      shape: AppShape.all(_alertRadius),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: theme.copyWith(
          inputDecorationTheme: theme.inputDecorationTheme.copyWith(
            fillColor: sheetFill,
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent,
          ),
        ),
        child: sheetSizeDuration == Duration.zero
            ? sheetBody
            : AnimatedSize(
                duration: sheetSizeDuration,
                curve: Curves.easeOutCubic,
                alignment: Alignment.bottomCenter,
                clipBehavior: Clip.hardEdge,
                child: sheetBody,
              ),
      ),
    );

    final framed = ElasticPress(
      enabled: !MediaQuery.disableAnimationsOf(context),
      pullPastEdges: true,
      maxGrowth: 3,
      maxPull: 2.5,
      panelOf: _surfaceRectIn,
      child: LiquidGlassScope.modernOf(context)
          ? LiquidGlass(
              style: LiquidGlassScope.alertStyleOf(context),
              borderRadius: BorderRadius.circular(_alertRadius),
              child: surface,
            )
          : glass
          ? _AlertGlass(
              style: LiquidGlassScope.alertStyleOf(context),
              rim: LiquidGlassRim.alert(scheme),
              shadows: menuShadows(scheme),
              child: surface,
            )
          : surface,
    );

    final availableHeight =
        (MediaQuery.sizeOf(context).height -
                viewInsets -
                MediaQuery.paddingOf(context).vertical -
                24)
            .clamp(240.0, double.infinity);

    return AnimatedPadding(
      duration: context.motionDuration(
        const Duration(milliseconds: 180),
        reduced: Duration.zero,
      ),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: viewInsets),
      child: SafeArea(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 540,
                maxHeight: availableHeight * .9,
              ),
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: _dragOffset),
                duration: _dragging
                    ? Duration.zero
                    : context.motionDuration(
                        const Duration(milliseconds: 220),
                        reduced: Duration.zero,
                      ),
                curve: Curves.easeOutCubic,
                builder: (_, dy, child) =>
                    Transform.translate(offset: Offset(0, dy), child: child),
                child: framed,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassDialogRoute<T> extends PopupRoute<T> {
  _GlassDialogRoute({
    required this.builder,
    required this.glassSurface,
    required this.duration,
    required this.reduceMotion,
    required this.barrierColor,
    required this.barrierLabel,
  });

  final WidgetBuilder builder;
  final bool glassSurface;
  final Duration duration;
  final bool reduceMotion;
  @override
  final Color barrierColor;
  @override
  final String barrierLabel;
  @override
  bool get barrierDismissible => true;
  @override
  Duration get transitionDuration => duration;

  late final _spring = CurvedAnimation(
    parent: animation!,
    curve: reduceMotion ? Curves.easeOutCubic : _alertSpring,
    reverseCurve: reduceMotion ? Curves.easeInCubic : _alertSpring.flipped,
  );

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: SafeArea(child: Builder(builder: builder)),
  );

  @override
  Widget buildModalBarrier() => LiquidGlassVeil(
    color: _spring.drive(
      ColorTween(begin: barrierColor.withValues(alpha: 0), end: barrierColor),
    ),
    child: ModalBarrier(
      dismissible: barrierDismissible,
      semanticsLabel: barrierLabel,
      barrierSemanticsDismissible: semanticsDismissible,
    ),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final modernGlass = glassSurface && LiquidGlassScope.modernOf(context);
    final scaled = reduceMotion
        ? child
        : _AlertScale(animation: _spring, child: child);
    if (modernGlass) {
      // The backdrop follows material visibility; only geometry follows the spring.
      return GlassReveal(animation: animation, child: scaled);
    }
    return LiquidGlassFade(opacity: _spring, child: scaled);
  }

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }
}

class _AlertScale extends StatefulWidget {
  const _AlertScale({required this.animation, required this.child});
  final Animation<double> animation;
  final Widget child;
  @override
  State<_AlertScale> createState() => _AlertScaleState();
}

class _AlertScaleState extends State<_AlertScale> {
  double? _heldScale;
  double get _scale => _heldScale ?? 1.2 - .2 * widget.animation.value;

  @override
  void didUpdateWidget(_AlertScale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeStatusListener(_handleStatus);
      widget.animation.addStatusListener(_handleStatus);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_handleStatus);
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_handleStatus);
    super.dispose();
  }

  void _handleStatus(AnimationStatus status) {
    // Dismissal fades at the current size, including during entry.
    _heldScale = status == AnimationStatus.reverse ? _scale : null;
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.animation,
    builder: (_, child) => Transform.scale(scale: _scale, child: child),
    child: widget.child,
  );
}

/// Keeps Material's dialog layout while painting glass at its actual surface.
class GlassAlertDialog extends StatelessWidget {
  const GlassAlertDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.scrollable = false,
  });
  final Widget title, content;
  final List<Widget> actions;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final glass = LiquidGlassScope.of(context);
    final scheme = context.colorScheme;
    final text = Theme.of(context).textTheme;
    final dialog = AlertDialog(
      scrollable: scrollable,
      insetPadding: scrollable
          ? const EdgeInsets.symmetric(horizontal: 40, vertical: 12)
          : null,
      backgroundColor: glass
          ? Colors.transparent
          : SurfaceLevel.floatingOf(scheme).colorOf(scheme),
      surfaceTintColor: Colors.transparent,
      elevation: glass ? 0 : null,
      shape: AppShape.all(_alertRadius),
      titleTextStyle: text.titleLarge?.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
        decoration: TextDecoration.none,
      ),
      contentTextStyle: text.bodyMedium?.copyWith(
        fontSize: 15,
        height: 1.5,
        color: scheme.onSurfaceVariant,
        decoration: TextDecoration.none,
      ),
      titlePadding: const EdgeInsets.fromLTRB(30, 24, 30, 0),
      contentPadding: const EdgeInsets.fromLTRB(30, 8, 30, 24),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      title: title,
      // AlertDialog 默认把按钮固定在滚动区外，横屏键盘会挤占输入区。
      content: scrollable && actions.isNotEmpty
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                content,
                const SizedBox(height: 16),
                if (actions.length == 1)
                  actions.first
                else
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    overflowAlignment: OverflowBarAlignment.end,
                    spacing: 8,
                    overflowSpacing: 8,
                    children: actions,
                  ),
              ],
            )
          : content,
      actions: scrollable ? null : actions,
    );
    if (!glass) return dialog;
    final Widget panel;
    if (LiquidGlassScope.modernOf(context)) {
      final heading = Semantics(
        header: true,
        namesRoute: true,
        child: DefaultTextStyle.merge(
          style: dialog.titleTextStyle,
          child: title,
        ),
      );
      final body = DefaultTextStyle.merge(
        style: dialog.contentTextStyle,
        child: dialog.content!,
      );
      panel = Dialog(
        insetPadding: dialog.insetPadding,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: dialog.shape,
        constraints: const BoxConstraints(minWidth: 280, maxWidth: 560),
        child: modern.AdaptiveGlass(
          shape: const modern.LiquidRoundedSuperellipse(
            borderRadius: _alertRadius,
          ),
          settings: LiquidGlassScope.alertStyleOf(context).modernSettings,
          // The lightweight shader starts with a flat tint on cold load. For
          // frosted dialogs the built-in blur can paint from the first frame.
          quality:
              LiquidGlassScope.modernQualityOf(context) ==
                  modern.GlassQuality.premium
              ? modern.GlassQuality.premium
              : modern.GlassQuality.minimal,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (scrollable)
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [heading, const SizedBox(height: 8), body],
                      ),
                    ),
                  )
                else ...[
                  heading,
                  const SizedBox(height: 8),
                  Flexible(child: body),
                  if (actions.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    OverflowBar(
                      alignment: MainAxisAlignment.end,
                      spacing: 8,
                      overflowSpacing: 8,
                      children: actions,
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      );
    } else {
      panel = _AlertGlass(
        style: LiquidGlassScope.alertStyleOf(context),
        rim: LiquidGlassRim.alert(scheme),
        shadows: menuShadows(scheme),
        child: dialog,
      );
    }
    return ElasticPress(
      enabled: !MediaQuery.disableAnimationsOf(context),
      pullPastEdges: true,
      maxGrowth: 4,
      maxPull: 3,
      panelOf: _surfaceRectIn,
      child: panel,
    );
  }
}

RenderPhysicalShape? _surfaceIn(RenderObject node) {
  if (node is RenderPhysicalShape) return node;
  RenderPhysicalShape? surface;
  node.visitChildren((child) => surface ??= _surfaceIn(child));
  return surface;
}

Rect _surfaceRectIn(RenderBox box) {
  final surface = _surfaceIn(box);
  if (surface == null) return Offset.zero & box.size;
  return MatrixUtils.transformRect(
    surface.getTransformTo(box),
    Offset.zero & surface.size,
  );
}

class _AlertGlass extends SingleChildRenderObjectWidget {
  const _AlertGlass({
    required this.style,
    required this.rim,
    required this.shadows,
    required super.child,
  });
  final LiquidGlassStyle style;
  final LiquidGlassRim rim;
  final List<BoxShadow> shadows;
  @override
  _RenderAlertGlass createRenderObject(BuildContext context) =>
      _RenderAlertGlass(style, rim, shadows);
  @override
  void updateRenderObject(
    BuildContext context,
    _RenderAlertGlass renderObject,
  ) {
    renderObject
      ..style = style
      ..rim = rim
      ..shadows = shadows;
  }
}

class _RenderAlertGlass extends RenderProxyBox {
  _RenderAlertGlass(this._style, this._rim, this._shadows);
  late final _pane = LiquidGlassPane(markNeedsPaint);
  LiquidGlassStyle _style;
  set style(LiquidGlassStyle value) {
    if (value == _style) return;
    _style = value;
    markNeedsPaint();
  }

  LiquidGlassRim _rim;
  set rim(LiquidGlassRim value) {
    if (value == _rim) return;
    _rim = value;
    markNeedsPaint();
  }

  List<BoxShadow> _shadows;
  set shadows(List<BoxShadow> value) {
    if (listEquals(value, _shadows)) return;
    _shadows = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;
  @override
  void dispose() {
    _pane.dispose();
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_surfaceIn(this) == null) {
      _pane.clear();
    } else {
      final rect = _surfaceRectIn(this).shift(offset);
      _pane.paint(
        context,
        rect,
        shape: LiquidGlassCorners.circular(_alertRadius),
        style: _style,
        shadows: _shadows,
        hold: rect.inflate(7),
        steadyFrost: true,
        rim: _rim,
      );
      _rim.paintLine(context.canvas, rect, _alertRadius);
    }
    super.paint(context, offset);
  }
}
