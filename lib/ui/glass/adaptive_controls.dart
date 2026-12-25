import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;

import 'compat.dart';
import 'haptics.dart';
import 'liquid_glass.dart';
import 'navigation_dock.dart' show NavigationDock;
import 'text_context_menu.dart';

class AppSlider extends StatefulWidget {
  const AppSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.label,
    this.semanticFormatterCallback,
    this.onChangeEnd,
    this.compact = false,
  });
  final double value, min, max;
  final int? divisions;
  final String? label;
  final SemanticFormatterCallback? semanticFormatterCallback;
  final ValueChanged<double>? onChanged, onChangeEnd;

  /// 紧凑模式用于图片校正等窄工具条（36dp 槽高），避免撑胖外层容器。
  final bool compact;

  @override
  State<AppSlider> createState() => _AppSliderState();
}

class _AppSliderState extends State<AppSlider> {
  int? _lastStep;

  int? _stepOf(double value) {
    final divisions = widget.divisions;
    final span = widget.max - widget.min;
    if (divisions == null || divisions <= 0 || span <= 0) return null;
    return (((value - widget.min) / span) * divisions).round().clamp(
      0,
      divisions,
    );
  }

  @override
  void initState() {
    super.initState();
    _lastStep = _stepOf(widget.value);
  }

  @override
  void didUpdateWidget(AppSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value ||
        oldWidget.min != widget.min ||
        oldWidget.max != widget.max ||
        oldWidget.divisions != widget.divisions) {
      _lastStep = _stepOf(widget.value);
    }
  }

  void _handleChanged(double next, {required bool triggerHaptics}) {
    final step = _stepOf(next);
    if (step != null && step != _lastStep) {
      _lastStep = step;
      if (triggerHaptics) {
        AppHaptics.selection(context);
      }
    }
    widget.onChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final glass = LiquidGlassScope.of(context);
    final control = glass
        ? modern.GlassSlider(
            key: const ValueKey('modern-slider'),
            value: widget.value,
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            label: widget.label,
            semanticFormatterCallback: widget.semanticFormatterCallback,
            onChanged: widget.onChanged == null
                ? null
                : (v) => _handleChanged(v, triggerHaptics: false),
            onChangeEnd: widget.onChangeEnd,
            activeColor: Theme.of(context).colorScheme.primary,
            trackHeight: widget.compact ? 4.0 : 6.0,
            thumbRadius: widget.compact ? 11.5 : 15.0,
            interactionBehavior: context.reduceMotion
                ? modern.GlassInteractionBehavior.none
                : modern.GlassInteractionBehavior.full,
            quality: LiquidGlassScope.modernQualityOf(context),
          )
        : Slider(
            key: const ValueKey('classic-slider'),
            value: widget.value,
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            label: widget.label,
            semanticFormatterCallback: widget.semanticFormatterCallback,
            onChanged: widget.onChanged == null
                ? null
                : (v) => _handleChanged(v, triggerHaptics: true),
            onChangeEnd: widget.onChangeEnd,
          );
    // 固定 48dp / 紧凑 36dp 槽位，切新旧玻璃原地渐变不跳动，
    // 且不额外添加水平内边距，避免音频/牌组设置/图片校正等已有内边距的调用点被双层缩窄。
    return SizedBox(
      height: widget.compact ? 36 : 48,
      child: Center(
        child: AnimatedSwitcher(
          duration: context.motionDuration(
            const Duration(milliseconds: 260),
            reduced: const Duration(milliseconds: 120),
          ),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              for (final child in previous)
                ExcludeFocus(
                  child: ExcludeSemantics(child: IgnorePointer(child: child)),
                ),
              ?current,
            ],
          ),
          transitionBuilder: (child, animation) =>
              LiquidGlassFade(opacity: animation, child: child),
          child: control,
        ),
      ),
    );
  }
}

/// 液态玻璃复选框：保持 22dp 超椭圆方帽与 44dp 居中触控区，静息与选中均有清透玻璃光泽与微弹性按压。
class AppCheckbox extends StatefulWidget {
  const AppCheckbox({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool?>? onChanged;
  final String? semanticLabel;

  @override
  State<AppCheckbox> createState() => _AppCheckboxState();
}

class _AppCheckboxState extends State<AppCheckbox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _checkController = AnimationController(
    vsync: this,
    value: widget.value ? 1.0 : 0.0,
    duration: const Duration(milliseconds: 220),
    reverseDuration: const Duration(milliseconds: 160),
  );
  bool _pressed = false;
  bool _focused = false;

  @override
  void didUpdateWidget(AppCheckbox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _checkController.value = widget.value ? 1.0 : 0.0;
      } else if (widget.value) {
        _checkController.forward();
      } else {
        _checkController.reverse();
      }
    }
  }

  @override
  void dispose() {
    _checkController.dispose();
    super.dispose();
  }

  void _toggle() {
    final cb = widget.onChanged;
    if (cb == null) return;
    AppHaptics.selection(context);
    cb(!widget.value);
  }

  @override
  Widget build(BuildContext context) {
    if (!LiquidGlassScope.of(context)) {
      return Checkbox(value: widget.value, onChanged: widget.onChanged);
    }
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final enabled = widget.onChanged != null;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final baseStyle = LiquidGlassScope.controlStyleOf(context);
    final activeStyle = LiquidGlassScope.tintedControlStyleOf(
      context,
      scheme.primary,
    );
    final quality = LiquidGlassScope.modernQualityOf(context);

    return Semantics(
      checked: widget.value,
      enabled: enabled,
      label: widget.semanticLabel,
      onTap: enabled ? _toggle : null,
      child: FocusableActionDetector(
        enabled: enabled,
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _toggle();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          onTapUp: enabled
              ? (_) {
                  setState(() => _pressed = false);
                  _toggle();
                }
              : null,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: AnimatedScale(
                scale: _pressed && !reduceMotion ? 0.88 : 1.0,
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                child: AnimatedBuilder(
                  animation: _checkController,
                  builder: (context, _) {
                    final t = Curves.easeOutCubic.transform(
                      _checkController.value,
                    );
                    final style = LiquidGlassStyle.lerp(
                      baseStyle,
                      activeStyle,
                      t,
                    );
                    final borderAlpha = enabled
                        ? (dark ? 0.52 : 0.42)
                        : (dark ? 0.24 : 0.20);
                    final borderColor = _focused
                        ? scheme.primary
                        : Color.lerp(
                            scheme.outline.withValues(alpha: borderAlpha),
                            scheme.primary.withValues(alpha: 0.25),
                            t,
                          )!;
                    return Container(
                      width: 22,
                      height: 22,
                      decoration: ShapeDecoration(
                        shape: RoundedSuperellipseBorder(
                          borderRadius: BorderRadius.circular(7),
                          side: BorderSide(
                            color: borderColor,
                            width: _focused ? 1.8 : 1.1,
                          ),
                        ),
                      ),
                      child: modern.AdaptiveGlass(
                        shape: const modern.LiquidRoundedSuperellipse(
                          borderRadius: 6.5,
                        ),
                        settings: style.modernSettings,
                        quality: quality == modern.GlassQuality.premium
                            ? modern.GlassQuality.premium
                            : modern.GlassQuality.minimal,
                        useOwnLayer: false,
                        child: CustomPaint(
                          painter: _GlassCheckPainter(
                            progress: t,
                            color: enabled
                                ? scheme.onPrimary
                                : scheme.onPrimary.withValues(alpha: 0.6),
                            dark: dark,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassCheckPainter extends CustomPainter {
  const _GlassCheckPainter({
    required this.progress,
    required this.color,
    required this.dark,
  });

  final double progress;
  final Color color;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    // 顶部柔和玻璃镜帽微光，静息态也有清透层次。
    final highlightRect = Rect.fromLTWH(
      2,
      1.5,
      size.width - 4,
      size.height * .42,
    );
    final highlightPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: dark ? 0.20 : 0.42),
          Colors.white.withValues(alpha: 0.0),
        ],
      ).createShader(highlightRect);
    canvas.drawRRect(
      RRect.fromRectAndRadius(highlightRect, const Radius.circular(4)),
      highlightPaint,
    );

    if (progress <= 0.01) return;
    final p1 = Offset(size.width * 0.26, size.height * 0.52);
    final p2 = Offset(size.width * 0.44, size.height * 0.70);
    final p3 = Offset(size.width * 0.76, size.height * 0.34);
    final path = Path()..moveTo(p1.dx, p1.dy);
    if (progress < 0.45) {
      final k = progress / 0.45;
      path.lineTo(
        ui.lerpDouble(p1.dx, p2.dx, k)!,
        ui.lerpDouble(p1.dy, p2.dy, k)!,
      );
    } else {
      final k = (progress - 0.45) / 0.55;
      path
        ..lineTo(p2.dx, p2.dy)
        ..lineTo(
          ui.lerpDouble(p2.dx, p3.dx, k)!,
          ui.lerpDouble(p2.dy, p3.dy, k)!,
        );
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: progress.clamp(0.0, 1.0))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.15
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_GlassCheckPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.dark != dark;
}

/// 与原生 CheckboxListTile 几何对齐的玻璃复选列表行（默认复选框在右侧，保持原有排版）。
class AppCheckboxListTile extends StatelessWidget {
  const AppCheckboxListTile({
    super.key,
    required this.value,
    required this.onChanged,
    this.title,
    this.subtitle,
    this.contentPadding,
    this.controlAffinity = ListTileControlAffinity.platform,
  });

  final bool value;
  final ValueChanged<bool?>? onChanged;
  final Widget? title;
  final Widget? subtitle;
  final EdgeInsetsGeometry? contentPadding;
  final ListTileControlAffinity controlAffinity;

  @override
  Widget build(BuildContext context) {
    if (!LiquidGlassScope.of(context)) {
      return CheckboxListTile(
        value: value,
        onChanged: onChanged,
        title: title,
        subtitle: subtitle,
        contentPadding: contentPadding,
        controlAffinity: controlAffinity,
      );
    }
    final leading = controlAffinity == ListTileControlAffinity.leading;
    final box = AppCheckbox(value: value, onChanged: onChanged);
    return ListTile(
      contentPadding: contentPadding,
      leading: leading ? box : null,
      trailing: leading ? null : box,
      title: title,
      subtitle: subtitle,
      onTap: onChanged == null
          ? null
          : () {
              AppHaptics.selection(context);
              onChanged!(!value);
            },
    );
  }
}

/// 与原生 ExpansionTile 几何对齐的液态玻璃折叠面板：平滑弹簧展开、轻模糊渐清且不叠双层边框。
class AppDisclosureTile extends StatefulWidget {
  const AppDisclosureTile({
    super.key,
    required this.title,
    this.subtitle,
    this.tilePadding,
    this.childrenPadding = EdgeInsets.zero,
    this.expandedAlignment,
    this.expandedCrossAxisAlignment = CrossAxisAlignment.center,
    this.initiallyExpanded = false,
    required this.children,
  });

  final Widget title;
  final Widget? subtitle;
  final EdgeInsetsGeometry? tilePadding;
  final EdgeInsetsGeometry childrenPadding;
  final Alignment? expandedAlignment;
  final CrossAxisAlignment expandedCrossAxisAlignment;
  final bool initiallyExpanded;
  final List<Widget> children;

  @override
  State<AppDisclosureTile> createState() => _AppDisclosureTileState();
}

class _AppDisclosureTileState extends State<AppDisclosureTile>
    with SingleTickerProviderStateMixin {
  late bool _expanded;
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    reverseDuration: const Duration(milliseconds: 210),
  );

  @override
  void initState() {
    super.initState();
    _expanded =
        PageStorage.maybeOf(context)?.readState(context) as bool? ??
        widget.initiallyExpanded;
    if (_expanded) {
      _controller.value = 1.0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggle() {
    AppHaptics.selection(context);
    setState(() {
      _expanded = !_expanded;
      PageStorage.maybeOf(context)?.writeState(context, _expanded);
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = _expanded ? 1.0 : 0.0;
      } else if (_expanded) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!LiquidGlassScope.of(context)) {
      return ExpansionTile(
        key: widget.key,
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: widget.tilePadding,
        childrenPadding: widget.childrenPadding,
        expandedAlignment: widget.expandedAlignment,
        expandedCrossAxisAlignment: widget.expandedCrossAxisAlignment,
        initiallyExpanded: widget.initiallyExpanded,
        title: widget.title,
        subtitle: widget.subtitle,
        children: widget.children,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final padding =
        widget.tilePadding ?? const EdgeInsets.symmetric(horizontal: 16);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _expanded,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: _toggle,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, child) {
                  final t = Curves.easeOutCubic.transform(_controller.value);
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.045 * t),
                    ),
                    child: Padding(
                      padding: padding.add(
                        const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                DefaultTextStyle.merge(
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w500,
                                    color: scheme.onSurface,
                                  ),
                                  child: widget.title,
                                ),
                                if (widget.subtitle != null) ...[
                                  const SizedBox(height: 2),
                                  DefaultTextStyle.merge(
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                    child: widget.subtitle!,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Transform.rotate(
                            angle: t * math.pi,
                            child: Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 22,
                              color: Color.lerp(
                                scheme.onSurfaceVariant,
                                scheme.primary,
                                t,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            final value = _controller.value;
            if (value == 0 && !_expanded) {
              return const SizedBox.shrink();
            }
            final curved = Curves.easeOutCubic.transform(value);
            final blurSigma = reduceMotion ? 0.0 : (1.0 - curved) * 2.5;
            final content = Opacity(
              opacity: curved.clamp(0.0, 1.0),
              child: Transform.translate(
                offset: Offset(0, reduceMotion ? 0 : (1.0 - curved) * -5.0),
                child: blurSigma > 0.08
                    ? ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: blurSigma,
                          sigmaY: blurSigma,
                        ),
                        child: child,
                      )
                    : child,
              ),
            );
            return ClipRect(
              child: Align(
                alignment: widget.expandedAlignment ?? Alignment.topCenter,
                heightFactor: curved,
                child: content,
              ),
            );
          },
          child: Padding(
            padding: widget.childrenPadding,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: widget.expandedCrossAxisAlignment,
              children: widget.children,
            ),
          ),
        ),
      ],
    );
  }
}

/// Keep each indicator's existing dimensions, semantics and progress source.
class AppProgress extends StatelessWidget {
  const AppProgress(this.indicator, {super.key});
  final ProgressIndicator indicator;
  @override
  Widget build(BuildContext context) {
    if (!LiquidGlassScope.of(context)) return indicator;
    final quality = LiquidGlassScope.modernQualityOf(context);
    if (indicator case final LinearProgressIndicator line) {
      final bar = modern.GlassProgressIndicator.linear(
        value: line.value,
        height: line.minHeight ?? 4,
        minWidth: 0,
        color: line.color,
        backgroundColor: line.backgroundColor,
        quality: quality,
        semanticLabel: line.semanticsLabel,
      );
      return SizedBox(width: double.infinity, child: bar);
    }
    final circle = indicator as CircularProgressIndicator;
    return modern.GlassProgressIndicator.circular(
      value: circle.value,
      strokeWidth: circle.strokeWidth,
      color: circle.color,
      backgroundColor: circle.backgroundColor,
      quality: quality,
      semanticLabel: circle.semanticsLabel,
    );
  }
}

enum GlassNoticeTone { neutral, success, warning, error }

/// Use the app messenger to keep the existing action lifetime and navigation clearance.
void showGlassNotice(
  BuildContext context,
  String text, {
  SnackBarAction? action,
  GlassNoticeTone tone = GlassNoticeTone.neutral,
}) {
  final messenger = ScaffoldMessenger.of(context);
  final scheme = Theme.of(context).colorScheme;
  final (toastType, iconData, iconColor) = switch (tone) {
    GlassNoticeTone.neutral => (
      modern.GlassToastType.neutral,
      Icons.info_outline_rounded,
      scheme.primary,
    ),
    GlassNoticeTone.success => (
      modern.GlassToastType.success,
      Icons.check_circle_outline_rounded,
      scheme.primary,
    ),
    GlassNoticeTone.warning => (
      modern.GlassToastType.warning,
      Icons.warning_amber_rounded,
      scheme.tertiary,
    ),
    GlassNoticeTone.error => (
      modern.GlassToastType.error,
      Icons.error_outline_rounded,
      scheme.error,
    ),
  };
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      padding: EdgeInsets.zero,
      behavior: SnackBarBehavior.floating,
      margin: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        MediaQuery.sizeOf(context).width < 720
            ? NavigationDock.insetOf(context) + 12
            : 20 + MediaQuery.paddingOf(context).bottom,
      ),
      persist: action != null && MediaQuery.accessibleNavigationOf(context),
      content: modern.GlassToast(
        message: text,
        icon: Icon(iconData, size: 20, color: iconColor),
        type: toastType,
        dismissible: true,
        onDismissed: () =>
            messenger.hideCurrentSnackBar(reason: SnackBarClosedReason.swipe),
        settings: LiquidGlassScope.menuStyleOf(context).modernSettings,
        quality: LiquidGlassScope.modernQualityOf(context),
        action: action == null
            ? null
            : modern.GlassToastAction(
                label: action.label,
                onPressed: () {
                  messenger.hideCurrentSnackBar(
                    reason: SnackBarClosedReason.action,
                  );
                  action.onPressed();
                },
              ),
      ),
    ),
  );
}

/// 统一表单输入框：保持 18dp 超椭圆几何与原内边距对齐，支持水滴缩放清除钮、校验微震与完整装饰透传。
class AppFormField extends StatefulWidget {
  const AppFormField(
    this.field, {
    super.key,
    this.inlineLabel = false,
    this.height,
    this.borderRadius = 18.0,
    this.showClearButton,
  });

  final TextField field;

  /// 为 true 时不额外在框顶渲染独立标签，将 labelText 直接用作框内占位，确保同行按钮严格等高对齐。
  final bool inlineLabel;

  /// 显式锁定单行高度（如编辑页标签行 44dp 对齐右侧章节选择胶囊）。
  final double? height;

  /// 超椭圆圆角半径，默认 18dp 与全局 InputDecorationTheme 完全一致。
  final double borderRadius;

  /// 是否显示单行水滴缩放清除钮；默认在单行、非密码、可编辑、无外部 suffixIcon 且带 controller 时自动启用。
  final bool? showClearButton;

  @override
  State<AppFormField> createState() => _AppFormFieldState();
}

class _AppFormFieldState extends State<AppFormField>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shakeController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );
  bool _hasText = false;

  TextEditingController? get _controller => widget.field.controller;

  void _syncHasText() {
    final next = _controller?.text.isNotEmpty ?? false;
    if (next != _hasText && mounted) {
      setState(() => _hasText = next);
    }
  }

  @override
  void initState() {
    super.initState();
    _hasText = _controller?.text.isNotEmpty ?? false;
    _controller?.addListener(_syncHasText);
  }

  @override
  void didUpdateWidget(AppFormField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.field.controller != widget.field.controller) {
      oldWidget.field.controller?.removeListener(_syncHasText);
      _hasText = _controller?.text.isNotEmpty ?? false;
      _controller?.addListener(_syncHasText);
    }
    final oldErr = oldWidget.field.decoration?.errorText;
    final newErr = widget.field.decoration?.errorText;
    if (newErr != null && newErr != oldErr) {
      if (!MediaQuery.disableAnimationsOf(context)) {
        _shakeController.forward(from: 0);
      }
      AppHaptics.light(context);
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_syncHasText);
    _shakeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final field = widget.field;
    if (!LiquidGlassScope.of(context)) return field;

    final decoration = field.decoration;
    final label = decoration?.labelText;
    final hint = decoration?.hintText;
    final errorText = decoration?.errorText;
    final helperText = decoration?.helperText;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = field.enabled ?? true;
    final readOnly = field.readOnly;
    final isMultiline = (field.maxLines ?? 1) > 1 || (field.minLines ?? 1) > 1;
    final inSolidGroup =
        modern.InheritedGlassSurfaceStyle.maybeOf(context) ==
            modern.GlassSurfaceStyle.solid ||
        context.findAncestorWidgetOfExactType<modern.GlassGroupedSection>() !=
            null;
    final quality = inSolidGroup
        ? null
        : LiquidGlassScope.modernQualityOf(context);
    final settings = inSolidGroup
        ? null
        : LiquidGlassScope.controlStyleOf(context).modernSettings;
    final solidFillColor = inSolidGroup
        ? (decoration?.fillColor ?? theme.inputDecorationTheme.fillColor)
        : null;
    final shape = modern.LiquidRoundedSuperellipse(
      borderRadius: widget.borderRadius,
    );
    final baseStyle = field.style ?? const TextStyle(fontSize: 15, height: 1.3);
    final textStyle = baseStyle.copyWith(
      color: enabled
          ? (baseStyle.color ?? scheme.onSurface)
          : scheme.onSurface.withValues(alpha: .38),
    );
    final placeholderStyle = textStyle.copyWith(
      color: scheme.onSurfaceVariant,
      fontWeight: FontWeight.w400,
    );
    final isDense = decoration?.isDense ?? false;
    final EdgeInsetsGeometry resolvedPadding;
    if (decoration?.contentPadding != null) {
      resolvedPadding = decoration!.contentPadding!;
    } else if (widget.height != null) {
      resolvedPadding = const EdgeInsets.symmetric(horizontal: 14, vertical: 0);
    } else if (isDense) {
      resolvedPadding = const EdgeInsets.symmetric(
        horizontal: 14,
        vertical: 10,
      );
    } else {
      resolvedPadding = const EdgeInsets.symmetric(
        horizontal: 18,
        vertical: 14,
      );
    }

    final placeholder = widget.inlineLabel ? (label ?? hint) : (hint ?? label);

    final enableClear =
        widget.showClearButton ??
        (!field.obscureText &&
            !isMultiline &&
            enabled &&
            !readOnly &&
            decoration?.suffixIcon == null &&
            _controller != null);

    Widget? suffixIcon = decoration?.suffixIcon;
    if (suffixIcon == null && enableClear) {
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      suffixIcon = AnimatedScale(
        scale: _hasText ? 1.0 : 0.0,
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: _hasText ? Curves.easeOutBack : Curves.easeInCubic,
        child: AnimatedOpacity(
          opacity: _hasText ? 1.0 : 0.0,
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 140),
          child: IgnorePointer(
            ignoring: !_hasText,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                AppHaptics.selection(context);
                _controller?.clear();
                field.onChanged?.call('');
              },
              child: Semantics(
                button: true,
                label: '清空输入',
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: Center(
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.16),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.close_rounded,
                        size: 13,
                        color: scheme.onSurfaceVariant,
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

    final prefixIcon = decoration?.prefixIcon == null
        ? null
        : IconTheme.merge(
            data: IconThemeData(size: 20, color: scheme.onSurfaceVariant),
            child: decoration!.prefixIcon!,
          );

    final input = field.obscureText
        ? modern.GlassPasswordField(
            key: field.key,
            controller: field.controller,
            focusNode: field.focusNode,
            placeholder: placeholder ?? '',
            textStyle: textStyle,
            placeholderStyle: placeholderStyle,
            padding: resolvedPadding,
            shape: shape,
            color: solidFillColor,
            settings: settings,
            onChanged: field.onChanged,
            onSubmitted: (value) {
              field.onEditingComplete?.call();
              field.onSubmitted?.call(value);
            },
            enabled: enabled,
            readOnly: readOnly,
            autofocus: field.autofocus,
            textInputAction: field.textInputAction,
            inputFormatters: field.inputFormatters,
            autocorrect: field.autocorrect ?? false,
            enableSuggestions: field.enableSuggestions,
            contextMenuBuilder:
                field.contextMenuBuilder ?? glassTextContextMenuBuilder,
            showPasswordSemanticLabel: '显示密码',
            hidePasswordSemanticLabel: '隐藏密码',
            pressScale: 1.015,
            quality: quality,
          )
        : modern.GlassTextField(
            key: field.key,
            controller: field.controller,
            focusNode: field.focusNode,
            placeholder: placeholder,
            prefixIcon: prefixIcon,
            suffixIcon: suffixIcon,
            textStyle: textStyle,
            placeholderStyle: placeholderStyle,
            padding: resolvedPadding,
            height: widget.height,
            maxLines: field.maxLines ?? (isMultiline ? 12 : 1),
            minLines: field.minLines,
            maxLength: field.maxLength,
            shape: shape,
            color: solidFillColor,
            settings: settings,
            onChanged: field.onChanged,
            onSubmitted: (value) {
              field.onEditingComplete?.call();
              field.onSubmitted?.call(value);
            },
            enabled: enabled,
            readOnly: readOnly,
            autofocus: field.autofocus,
            keyboardType: field.keyboardType,
            textInputAction: field.textInputAction,
            inputFormatters: field.inputFormatters,
            textCapitalization: field.textCapitalization,
            autocorrect: field.autocorrect ?? true,
            enableSuggestions: field.enableSuggestions,
            contextMenuBuilder:
                field.contextMenuBuilder ?? glassTextContextMenuBuilder,
            pressScale: 1.015,
            quality: quality,
          );

    final shakenInput = AnimatedBuilder(
      animation: _shakeController,
      builder: (context, child) {
        final v = _shakeController.value;
        final dx = v == 0 || v == 1
            ? 0.0
            : math.sin(v * math.pi * 4) * (1 - v) * 4.5;
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: input,
    );

    final showTopLabel = !widget.inlineLabel && label != null;
    final footerText = errorText ?? helperText;
    if (!showTopLabel && footerText == null) {
      return label == null
          ? shakenInput
          : Semantics(label: label, child: shakenInput);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showTopLabel) ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 5),
            child: Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: errorText != null
                    ? scheme.error
                    : scheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
        Semantics(label: label, child: shakenInput),
        AnimatedSize(
          duration: context.motionDuration(
            const Duration(milliseconds: 180),
            reduced: Duration.zero,
          ),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topLeft,
          child: footerText == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(left: 6, top: 5),
                  child: Text(
                    footerText,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: errorText != null
                          ? scheme.error
                          : scheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

/// 液态玻璃紧凑标签/胶囊：在新版玻璃下使用 modern.AdaptiveGlass 严守约 30–32dp 紧凑比例，
/// 且为删除按钮保留独立点击与无障碍语义；经典模式回退原 Chip。
class AppChip extends StatefulWidget {
  const AppChip({
    super.key,
    required this.label,
    required this.fallback,
    this.icon,
    this.selected = false,
    this.tinted = false,
    this.onPressed,
    this.onDeleted,
    this.deleteSemanticLabel,
  });

  final String label;
  final Widget fallback;
  final Widget? icon;
  final bool selected;

  /// 柔和提示胶囊（如“提示 / 助记口诀”），采用次级主题色微着色，保持视觉克制。
  final bool tinted;
  final VoidCallback? onPressed;
  final VoidCallback? onDeleted;
  final String? deleteSemanticLabel;

  @override
  State<AppChip> createState() => _AppChipState();
}

class _AppChipState extends State<AppChip> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    if (!LiquidGlassScope.of(context)) return widget.fallback;
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final inSolidGroup =
        modern.InheritedGlassSurfaceStyle.maybeOf(context) ==
            modern.GlassSurfaceStyle.solid ||
        context.findAncestorWidgetOfExactType<modern.GlassGroupedSection>() !=
            null;
    final highlighted = widget.selected || widget.tinted;
    final fg = widget.selected
        ? scheme.primary
        : widget.tinted
        ? scheme.onSecondaryContainer
        : scheme.onSurface;
    final tintBg = widget.selected
        ? scheme.primary.withValues(alpha: dark ? 0.30 : 0.15)
        : widget.tinted
        ? scheme.secondaryContainer.withValues(alpha: dark ? 0.45 : 0.62)
        : null;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final canTap = widget.onPressed != null;

    final body = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: canTap,
          selected: widget.selected ? true : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: canTap ? (_) => setState(() => _pressed = true) : null,
            onTapCancel: canTap ? () => setState(() => _pressed = false) : null,
            onTapUp: canTap
                ? (_) {
                    setState(() => _pressed = false);
                    AppHaptics.selection(context);
                    widget.onPressed!();
                  }
                : null,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                11,
                6,
                widget.onDeleted == null ? 11 : 4,
                6,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.icon != null) ...[
                    IconTheme(
                      data: IconThemeData(color: fg, size: 16),
                      child: widget.icon!,
                    ),
                    const SizedBox(width: 5),
                  ],
                  Flexible(
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.2,
                        fontWeight: highlighted
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (widget.onDeleted != null)
          Semantics(
            button: true,
            label: widget.deleteSemanticLabel ?? '删除',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                AppHaptics.selection(context);
                widget.onDeleted!();
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(2, 6, 8, 6),
                child: Icon(
                  Icons.close_rounded,
                  size: 14,
                  color: fg.withValues(alpha: 0.72),
                ),
              ),
            ),
          ),
      ],
    );

    final Widget surface;
    if (inSolidGroup) {
      surface = DecoratedBox(
        decoration: ShapeDecoration(
          color:
              tintBg ?? scheme.surfaceContainerHighest.withValues(alpha: 0.72),
          shape: StadiumBorder(
            side: BorderSide(
              color: highlighted
                  ? scheme.primary.withValues(alpha: dark ? 0.35 : 0.22)
                  : scheme.outlineVariant.withValues(alpha: 0.45),
              width: 0.8,
            ),
          ),
        ),
        child: body,
      );
    } else {
      final base = LiquidGlassScope.controlStyleOf(context);
      final style = tintBg != null
          ? base.copyWith(tintColor: tintBg, tintOpacity: tintBg.a)
          : base;
      final quality = LiquidGlassScope.modernQualityOf(context);
      surface = DecoratedBox(
        decoration: ShapeDecoration(
          shape: StadiumBorder(
            side: BorderSide(
              color: highlighted
                  ? scheme.primary.withValues(alpha: dark ? 0.35 : 0.24)
                  : scheme.outlineVariant.withValues(alpha: dark ? 0.35 : 0.28),
              width: 0.75,
            ),
          ),
        ),
        child: modern.AdaptiveGlass(
          shape: const modern.LiquidRoundedSuperellipse(borderRadius: 100),
          settings: style.modernSettings,
          quality: quality == modern.GlassQuality.premium
              ? modern.GlassQuality.premium
              : modern.GlassQuality.minimal,
          useOwnLayer: false,
          child: body,
        ),
      );
    }

    return AnimatedScale(
      scale: _pressed && !reduceMotion ? 0.96 : 1.0,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      child: surface,
    );
  }
}
