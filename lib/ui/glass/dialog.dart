import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;

import 'compat.dart';
import 'haptics.dart';
import 'liquid_glass.dart';
import 'motion.dart';
import 'navigation_dock.dart';

const _dialogCornerRadius = 32.0;
const _modalDuration = Duration(milliseconds: 340);
const _reducedModalDuration = Duration(milliseconds: 150);

final _modalEnterCurve = SpringCurve(
  SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 260),
    bounce: 0.08,
  ),
  seconds: _modalDuration.inMicroseconds / Duration.microsecondsPerSecond,
);

/// 弹出居中液态玻璃（或非玻璃纯色）模态对话框。
Future<T?> showGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool glassSurface = true,
}) {
  final reduceMotion = context.reduceMotion;
  final scheme = context.colorScheme;
  return Navigator.of(context, rootNavigator: true).push<T>(
    _GlassDialogRoute<T>(
      builder: builder,
      glassSurface: glassSurface,
      duration: context.motionDuration(
        _modalDuration,
        reduced: _reducedModalDuration,
      ),
      reduceMotion: reduceMotion,
      barrierColor: scheme.scrim.withValues(
        alpha: scheme.brightness == Brightness.dark ? 0.48 : 0.22,
      ),
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    ),
  );
}

/// 弹出底部悬浮液态玻璃面板。
///
/// - 开启液态玻璃且未开启减少动态效果时，直接复用纯 MIT 的 [modern.GlassModalSheet.show]；
/// - 关闭液态玻璃或开启减少动态效果时，使用原创轻量底部浮层壳（含下拉关闭手势、键盘避让与高度平滑过渡）。
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  final reduceMotion = context.reduceMotion;
  final outerScheme = context.colorScheme;
  final outerDark = outerScheme.brightness == Brightness.dark;
  final barrierColor = outerScheme.scrim.withValues(
    alpha: outerDark ? 0.48 : 0.22,
  );
  final barrierLabel = MaterialLocalizations.of(context)
      .modalBarrierDismissLabel;

  if (LiquidGlassScope.of(context) && !reduceMotion) {
    final floatingSurface = SurfaceLevel.floatingOf(outerScheme)
        .colorOf(outerScheme);
    return modern.GlassModalSheet.show<T>(
      context: context,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final scheme = theme.colorScheme;
        final dark = scheme.brightness == Brightness.dark;
        final sheetFill = dark
            ? scheme.surfaceContainerHighest.withValues(alpha: 0.58)
            : scheme.surface.withValues(alpha: 0.82);
        // 显式注入 Material textStyle 与 IconTheme，防止脱离 Scaffold 的模态路由内文字退化为调试样式。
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
              child: _AdaptiveSheetBody(
                child: Padding(
                  padding: EdgeInsets.only(
                    top: 22,
                    bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
                  ),
                  child: builder(sheetContext),
                ),
              ),
            ),
          ),
        );
      },
      useRootNavigator: true,
      detents: const {modern.GlassSheetDetent.fitted},
      topBorderRadius: _dialogCornerRadius,
      bottomBorderRadius: _dialogCornerRadius,
      horizontalMargin: 12,
      bottomMargin: 12,
      dragIndicatorTopPadding: 10,
      dragIndicatorColor: outerScheme.onSurfaceVariant.withValues(alpha: 0.32),
      expandedColor: floatingSurface,
      expandedDarkColor: floatingSurface,
      barrierColor: barrierColor,
      barrierLabel: barrierLabel,
      quality: LiquidGlassScope.modernQualityOf(context),
      settings: LiquidGlassScope.alertStyleOf(context).modernSettings,
    );
  }

  return Navigator.of(context, rootNavigator: true).push<T>(
    _GlassSheetRoute<T>(
      builder: builder,
      duration: context.motionDuration(
        _modalDuration,
        reduced: _reducedModalDuration,
      ),
      reduceMotion: reduceMotion,
      barrierColor: barrierColor,
      barrierLabel: barrierLabel,
    ),
  );
}

class _AnimatedScrimBarrier extends StatelessWidget {
  const _AnimatedScrimBarrier({
    required this.animation,
    required this.color,
    required this.dismissible,
    required this.label,
    required this.semanticsDismissible,
  });

  final Animation<double> animation;
  final Color color;
  final bool dismissible;
  final String label;
  final bool semanticsDismissible;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    builder: (_, child) => ColoredBox(
      color: color.withValues(
        alpha: (color.a * animation.value).clamp(0.0, 1.0),
      ),
      child: child,
    ),
    child: ModalBarrier(
      dismissible: dismissible,
      semanticsLabel: label,
      barrierSemanticsDismissible: semanticsDismissible,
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

  late final CurvedAnimation _curved = CurvedAnimation(
    parent: animation!,
    curve: reduceMotion ? Curves.easeOutCubic : _modalEnterCurve,
    reverseCurve: reduceMotion ? Curves.easeInCubic : Curves.easeInCubic,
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
  Widget buildModalBarrier() => _AnimatedScrimBarrier(
    animation: _curved,
    color: barrierColor,
    dismissible: barrierDismissible,
    label: barrierLabel,
    semanticsDismissible: semanticsDismissible,
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduceMotion) {
      if (LiquidGlassScope.of(context)) {
        return GlassReveal(animation: animation, child: child);
      }
      return LiquidGlassFade(opacity: _curved, child: child);
    }
    return LiquidGlassFade(
      opacity: _curved,
      child: AnimatedBuilder(
        animation: _curved,
        child: child,
        builder: (_, child) {
          final dy = (1 - _curved.value) * 28.0;
          final scale = 0.96 + 0.04 * _curved.value;
          return Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.bottomCenter,
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }
}

class _GlassSheetShell extends StatefulWidget {
  const _GlassSheetShell({required this.child});

  final Widget child;

  @override
  State<_GlassSheetShell> createState() => _GlassSheetShellState();
}

class _GlassSheetShellState extends State<_GlassSheetShell> {
  double _dragOffset = 0;
  bool _dragging = false;
  bool _armedDismiss = false;

  void _onDragUpdate(DragUpdateDetails details) {
    final next = _dragOffset + details.delta.dy;
    final damped = next < 0 ? next * 0.18 : next;
    final armed = damped > 72;
    if (armed && !_armedDismiss) {
      AppHaptics.selection(context);
    }
    _armedDismiss = armed;
    setState(() {
      _dragging = true;
      _dragOffset = damped;
    });
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    _armedDismiss = false;
    if (_dragOffset > 72 || velocity > 640) {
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

  void _onDragCancel() {
    _armedDismiss = false;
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    final fieldFill = glass
        ? (dark
              ? scheme.surfaceContainerHighest.withValues(alpha: 0.58)
              : scheme.surface.withValues(alpha: 0.80))
        : (dark ? scheme.surfaceContainerHigh : scheme.surface);

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragUpdate: _onDragUpdate,
          onVerticalDragEnd: _onDragEnd,
          onVerticalDragCancel: _onDragCancel,
          child: Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.32),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
        ),
        Flexible(child: widget.child),
      ],
    );

    final surface = Material(
      color: glass
          ? Colors.transparent
          : SurfaceLevel.floatingOf(scheme).colorOf(scheme),
      surfaceTintColor: Colors.transparent,
      textStyle: theme.textTheme.bodyMedium?.copyWith(
        color: scheme.onSurface,
        decoration: TextDecoration.none,
      ),
      elevation: glass ? 0 : 8,
      shadowColor: scheme.shadow.withValues(alpha: 0.16),
      shape: AppShape.all(_dialogCornerRadius),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: theme.copyWith(
          inputDecorationTheme: theme.inputDecorationTheme.copyWith(
            fillColor: fieldFill,
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent,
          ),
        ),
        child: _AdaptiveSheetBody(child: body),
      ),
    );

    final framed = ElasticPress(
      enabled: !MediaQuery.disableAnimationsOf(context),
      pullPastEdges: true,
      maxGrowth: 3,
      maxPull: 2.5,
      child: glass
          ? modern.AdaptiveGlass(
              shape: const modern.LiquidRoundedSuperellipse(
                borderRadius: _dialogCornerRadius,
              ),
              settings: LiquidGlassScope.alertStyleOf(context).modernSettings,
              quality:
                  LiquidGlassScope.modernQualityOf(context) ==
                      modern.GlassQuality.premium
                  ? modern.GlassQuality.premium
                  : modern.GlassQuality.minimal,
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
            padding: const EdgeInsets.all(12),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 540,
                maxHeight: availableHeight * 0.9,
              ),
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: _dragOffset),
                duration: _dragging
                    ? Duration.zero
                    : context.motionDuration(
                        const Duration(milliseconds: 200),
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

  late final CurvedAnimation _curved = CurvedAnimation(
    parent: animation!,
    curve: reduceMotion ? Curves.easeOutCubic : _modalEnterCurve,
    reverseCurve: Curves.easeInCubic,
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
  Widget buildModalBarrier() => _AnimatedScrimBarrier(
    animation: _curved,
    color: barrierColor,
    dismissible: barrierDismissible,
    label: barrierLabel,
    semanticsDismissible: semanticsDismissible,
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final useGlassReveal = glassSurface && LiquidGlassScope.of(context);
    final scaled = reduceMotion
        ? child
        : _DialogScaleHold(animation: _curved, child: child);
    if (useGlassReveal) {
      return GlassReveal(animation: animation, child: scaled);
    }
    return LiquidGlassFade(opacity: _curved, child: scaled);
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }
}

/// 入场轻微缩放到位；退场（含中途打断）锁定当前尺寸原位淡出，避免尺寸跳变。
class _DialogScaleHold extends StatefulWidget {
  const _DialogScaleHold({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  State<_DialogScaleHold> createState() => _DialogScaleHoldState();
}

class _DialogScaleHoldState extends State<_DialogScaleHold> {
  double? _lockedScale;

  double get _currentScale =>
      _lockedScale ?? (1.08 - 0.08 * widget.animation.value);

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_onStatus);
  }

  @override
  void didUpdateWidget(_DialogScaleHold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeStatusListener(_onStatus);
      widget.animation.addStatusListener(_onStatus);
    }
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatus);
    super.dispose();
  }

  void _onStatus(AnimationStatus status) {
    _lockedScale = status == AnimationStatus.reverse ? _currentScale : null;
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.animation,
    child: widget.child,
    builder: (_, child) => Transform.scale(scale: _currentScale, child: child),
  );
}

/// 统一的液态玻璃 / 纯色超椭圆确认对话框。
class GlassAlertDialog extends StatelessWidget {
  const GlassAlertDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.scrollable = false,
  });

  final Widget title;
  final Widget content;
  final List<Widget> actions;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final glass = LiquidGlassScope.of(context);
    final scheme = context.colorScheme;
    final text = Theme.of(context).textTheme;
    final titleStyle = text.titleLarge?.copyWith(
      fontSize: 20,
      fontWeight: FontWeight.w600,
      color: scheme.onSurface,
      decoration: TextDecoration.none,
    );
    final contentStyle = text.bodyMedium?.copyWith(
      fontSize: 15,
      height: 1.5,
      color: scheme.onSurfaceVariant,
      decoration: TextDecoration.none,
    );

    final bodyContent = scrollable && actions.isNotEmpty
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
        : content;

    if (!glass) {
      return AlertDialog(
        scrollable: scrollable,
        insetPadding: scrollable
            ? const EdgeInsets.symmetric(horizontal: 40, vertical: 12)
            : null,
        backgroundColor: SurfaceLevel.floatingOf(scheme).colorOf(scheme),
        surfaceTintColor: Colors.transparent,
        shape: AppShape.all(_dialogCornerRadius),
        titleTextStyle: titleStyle,
        contentTextStyle: contentStyle,
        titlePadding: const EdgeInsets.fromLTRB(28, 24, 28, 0),
        contentPadding: const EdgeInsets.fromLTRB(28, 8, 28, 24),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        title: title,
        content: bodyContent,
        actions: scrollable ? null : actions,
      );
    }

    final heading = Semantics(
      header: true,
      namesRoute: true,
      child: DefaultTextStyle.merge(style: titleStyle, child: title),
    );
    final body = DefaultTextStyle.merge(
      style: contentStyle,
      child: bodyContent,
    );

    final panel = Dialog(
      insetPadding: scrollable
          ? const EdgeInsets.symmetric(horizontal: 40, vertical: 12)
          : null,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: AppShape.all(_dialogCornerRadius),
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 560),
      child: modern.AdaptiveGlass(
        shape: const modern.LiquidRoundedSuperellipse(
          borderRadius: _dialogCornerRadius,
        ),
        settings: LiquidGlassScope.alertStyleOf(context).modernSettings
            .copyWith(shadow: menuShadows(scheme)),
        // 弹窗首帧即需呈现完整磨砂模糊：Impeller 下用 premium，Skia/Web 下用 minimal 避免冷启动首帧扁平闪烁。
        quality:
            LiquidGlassScope.modernQualityOf(context) ==
                modern.GlassQuality.premium
            ? modern.GlassQuality.premium
            : modern.GlassQuality.minimal,
        child: scrollable
            ? SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [heading, const SizedBox(height: 8), body],
                ),
              )
            : Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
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
                ),
              ),
      ),
    );

    return ElasticPress(
      enabled: !MediaQuery.disableAnimationsOf(context),
      pullPastEdges: true,
      maxGrowth: 4,
      maxPull: 3,
      child: panel,
    );
  }
}

/// 底部抽屉高度平滑伸缩包装：在动态切换「减少动态效果」时通过 [GlobalKey] 保留子树状态。
class _AdaptiveSheetBody extends StatefulWidget {
  const _AdaptiveSheetBody({required this.child});

  final Widget child;

  @override
  State<_AdaptiveSheetBody> createState() => _AdaptiveSheetBodyState();
}

class _AdaptiveSheetBodyState extends State<_AdaptiveSheetBody> {
  final _contentKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final sizeDuration = context.motionDuration(
      const Duration(milliseconds: 220),
      reduced: Duration.zero,
    );
    final keyedChild = KeyedSubtree(key: _contentKey, child: widget.child);
    if (sizeDuration == Duration.zero) return keyedChild;
    return AnimatedSize(
      duration: sizeDuration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      clipBehavior: Clip.hardEdge,
      child: keyedChild,
    );
  }
}
