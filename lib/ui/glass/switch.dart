// ignore_for_file: prefer_initializing_formals
// Adapted from FlClash v0.9.2 (GPL-3.0). See third_party/GPL-3.0/NOTICE.md.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;

import 'compat.dart';
import 'haptics.dart';
import 'liquid_glass.dart';

/// The M3 switch's track and thumb, drawn here so no ripple or overlay rings
/// it, and filled solid while off rather than outlined. A press lifts the
/// thumb out past the track, white as iOS's solid thumb is; on Liquid Glass
/// the lifted thumb turns into a clear lens over the track, as iOS's does.
class CommonSwitch extends StatelessWidget {
  const CommonSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final isModern = LiquidGlassScope.modernOf(context);
    final control = isModern
        ? modern.GlassSwitch(
            key: const ValueKey('modern-switch'),
            activeColor: context.colorScheme.primary,
            value: value,
            onChanged: onChanged,
            enableHaptics: AppHapticsScope.of(context),
            semanticLabel: semanticLabel,
            quality:
                LiquidGlassScope.qualityOf(context) ==
                    LiquidGlassQuality.standard
                ? modern.GlassQuality.standard
                : null,
          )
        : _ClassicSwitch(
            key: const ValueKey('classic-switch'),
            value: value,
            onChanged: onChanged,
            semanticLabel: semanticLabel,
          );
    // modern.GlassSwitch 原生宽 63 dp（大于经典开关 60 dp）；槽位精确保持 63 dp，
    // 并且 Stack 必须保持 Clip.none，避免切掉滑块阴影及按压拖动时向轨道外膨胀的液态镜片。
    return SizedBox(
      width: math.max(_ClassicSwitch.trackWidth + 8, 63.0),
      height: 40,
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: AnimatedSwitcher(
          duration: context.motionDuration(
            const Duration(milliseconds: 240),
            reduced: const Duration(milliseconds: 110),
          ),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (current, previous) => Stack(
            alignment: AlignmentDirectional.centerEnd,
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

class _ClassicSwitch extends StatefulWidget {
  const _ClassicSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  static const trackWidth = 52.0;
  static const trackHeight = 32.0;

  @override
  State<_ClassicSwitch> createState() => _ClassicSwitchState();
}

class _ClassicSwitchState extends State<_ClassicSwitch>
    with TickerProviderStateMixin {
  // M3's layout: 4 dp either side of the track, as tall as a tap target.
  static const _inset = 4.0;
  static const _thumb = 24.0;
  static const _midThumb = Size(34, 22);
  static const _heldThumb = 40.0;
  static const _heldStretch = Offset(10, -2);
  static const _toggleDuration = Duration(milliseconds: 300);
  static const _reducedToggleDuration = Duration(milliseconds: 150);
  static const _pressDuration = Duration(milliseconds: 150);
  static const _tapLift = Duration(milliseconds: 200);

  late final _toggle = AnimationController(
    vsync: this,
    duration: _toggleDuration,
    value: widget.value ? 1 : 0,
  );
  late final _position = CurvedAnimation(
    parent: _toggle,
    curve: Curves.easeOutBack,
    reverseCurve: Curves.easeOutBack.flipped,
  );
  late final _pressController = AnimationController(
    vsync: this,
    duration: _pressDuration,
  );
  late final _press = CurvedAnimation(
    parent: _pressController,
    curve: Curves.easeOutCubic,
  );
  late final _motion = Listenable.merge([_position, _press]);

  Timer? _tapLiftTimer;
  var _dragging = false;
  var _dragSide = false;
  var _dragHapticFired = false;
  var _focused = false;
  var _reduceMotion = false;

  void _applyToggleCurves() {
    if (_reduceMotion) {
      _position
        ..curve = Curves.easeOutCubic
        ..reverseCurve = Curves.easeInCubic;
    } else {
      _position
        ..curve = Curves.easeOutBack
        ..reverseCurve = Curves.easeOutBack.flipped;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _toggle.duration = _reduceMotion ? _reducedToggleDuration : _toggleDuration;
    _pressController.duration = _reduceMotion ? Duration.zero : _pressDuration;
    if (!_dragging) {
      _applyToggleCurves();
    }
    if (_reduceMotion) {
      _tapLiftTimer?.cancel();
      _pressController.value = 0;
    }
  }

  @override
  void didUpdateWidget(_ClassicSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      if (_toggle.isDismissed || _toggle.isCompleted) {
        _applyToggleCurves();
      }
      // A drag hands over its flip with the thumb already past halfway.
      final across = (_toggle.value - (widget.value ? 1 : 0)).abs() > 0.5;
      if (across && widget.onChanged != null) {
        _liftAcross();
      }
      _settle();
    }
  }

  @override
  void dispose() {
    _tapLiftTimer?.cancel();
    _position.dispose();
    _press.dispose();
    _toggle.dispose();
    _pressController.dispose();
    super.dispose();
  }

  void _settle() => widget.value ? _toggle.forward() : _toggle.reverse();

  void _flip({bool emitHaptic = true}) {
    if (widget.onChanged == null) return;
    if (emitHaptic) AppHaptics.selection(context);
    widget.onChanged!(!widget.value);
  }

  void _handlePress() {
    if (MediaQuery.disableAnimationsOf(context)) return;
    _tapLiftTimer?.cancel();
    _pressController.forward();
  }

  void _liftAcross() {
    if (MediaQuery.disableAnimationsOf(context)) return;
    _handlePress();
    _tapLiftTimer = Timer(
      context.motionDuration(_tapLift),
      _pressController.reverse,
    );
  }

  void _handleDragStart() {
    _handlePress();
    _dragging = true;
    _dragSide = _toggle.value >= 0.5;
    _dragHapticFired = false;
    _position
      ..curve = Curves.linear
      ..reverseCurve = Curves.linear;
  }

  void _handleDrag(double dx) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    _toggle.value +=
        (rtl ? -dx : dx) /
        (_ClassicSwitch.trackWidth - _ClassicSwitch.trackHeight);
    final nextSide = _toggle.value >= 0.5;
    if (nextSide != _dragSide) {
      _dragSide = nextSide;
      _dragHapticFired = true;
      AppHaptics.selection(context);
    }
  }

  void _handleRelease() {
    if (!_dragging) {
      _flip();
      _liftAcross();
      return;
    }
    _pressController.reverse();
    final firedDuringDrag = _dragHapticFired;
    _dragging = false;
    _dragHapticFired = false;
    if (_toggle.value >= 0.5 == widget.value) {
      _settle();
      return;
    }
    _flip(emitHaptic: !firedDuringDrag);
    // The flipped value arrives with the next build, if the owner takes it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _settle();
      }
    });
  }

  void _handleCancel() {
    _pressController.reverse();
    if (_dragging) {
      _dragging = false;
      _dragHapticFired = false;
      _settle();
    }
  }

  Rect _thumbIn(Rect track, bool rtl) {
    final on = _toggle.value;
    final stretch = _reduceMotion
        ? 0.0
        : math.sin(math.pi * on.clamp(0.0, 1.0));
    final size = Size.lerp(
      Size.lerp(const Size.square(_thumb), _midThumb, stretch),
      const Size.square(_heldThumb) + _heldStretch * stretch,
      _press.value,
    )!;
    final along =
        track.height / 2 + (track.width - track.height) * _position.value;
    return Rect.fromCenter(
      center: Offset(
        rtl ? track.right - along : track.left + along,
        track.center.dy,
      ),
      width: size.width,
      height: size.height,
    );
  }

  Widget _buildParts(BuildContext context, Size size) {
    final colorScheme = context.colorScheme;
    final enabled = widget.onChanged != null;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final on = _toggle.value.clamp(0.0, 1.0);
    final lift = _press.value;
    final track = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: _ClassicSwitch.trackWidth,
      height: _ClassicSwitch.trackHeight,
    );
    final trackColor = enabled
        ? Color.lerp(
            colorScheme.surfaceContainerHighest,
            colorScheme.primary,
            on,
          )
        : Color.lerp(
            colorScheme.surfaceContainerHighest.withValues(alpha: 0.12),
            colorScheme.onSurface.withValues(alpha: 0.12),
            on,
          );
    final thumbColor = enabled
        ? Color.lerp(colorScheme.outline, colorScheme.onPrimary, on)!
        : Color.lerp(
            colorScheme.onSurface.withValues(alpha: 0.38),
            colorScheme.surface,
            on,
          )!;
    final shadows = [
      if (lift > 0)
        BoxShadow(
          color: colorScheme.shadow.withValues(alpha: 0.2 * lift),
          offset: const Offset(0, 2),
          blurRadius: 6,
        ),
    ];
    final lens = LiquidGlassScope.of(context) && lift > 0;
    final thumbFill = lens
        ? thumbColor.withValues(alpha: thumbColor.a * (1 - lift))
        : Color.lerp(thumbColor, Colors.white, lift)!;
    final thumb = DecoratedBox(
      decoration: ShapeDecoration(
        color: thumbFill,
        shape: AppShape.full,
        shadows: lens ? null : shadows,
      ),
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fromRect(
          rect: track,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: trackColor,
              shape: AppShape.full,
            ),
          ),
        ),
        Positioned.fromRect(
          rect: _thumbIn(track, rtl),
          child: lens
              ? LiquidGlass(
                  style: LiquidGlassStyle.lens(colorScheme).scale(lift),
                  shadows: shadows,
                  child: thumb,
                )
              : thumb,
        ),
        if (_focused)
          Positioned.fromRect(
            rect: track,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                shape: AppShape.full.copyWith(side: focusRingSide(colorScheme)),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    final size = Size(_ClassicSwitch.trackWidth + _inset * 2, switch (Theme.of(
      context,
    ).materialTapTargetSize) {
      MaterialTapTargetSize.padded => kMinInteractiveDimension,
      MaterialTapTargetSize.shrinkWrap => kMinInteractiveDimension - 8,
    });
    return Semantics(
      label: widget.semanticLabel,
      toggled: widget.value,
      enabled: enabled,
      onTap: enabled ? _flip : null,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onShowFocusHighlight: (value) => setState(() => _focused = value),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => _flip(),
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onHorizontalDragStart: enabled ? (_) => _handleDragStart() : null,
          onHorizontalDragUpdate: enabled
              ? (details) => _handleDrag(details.primaryDelta!)
              : null,
          onHorizontalDragEnd: enabled ? (_) => _handleRelease() : null,
          onHorizontalDragCancel: enabled ? _handleCancel : null,
          child: _buildTapTarget(
            enabled: enabled,
            child: SizedBox.fromSize(
              size: size,
              child: AnimatedBuilder(
                animation: _motion,
                builder: (context, _) => _buildParts(context, size),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Taps go through an invisible [InkResponse] because an InkWell around the
  /// switch skips its own press ink while one inside it is pressed.
  Widget _buildTapTarget({required bool enabled, required Widget child}) {
    if (!enabled) {
      return child;
    }
    if (Material.maybeOf(context) == null) {
      return GestureDetector(
        excludeFromSemantics: true,
        onTapDown: (_) => _handlePress(),
        onTap: _handleRelease,
        onTapCancel: _handleCancel,
        child: child,
      );
    }
    return InkResponse(
      onTapDown: (_) => _handlePress(),
      onTap: _handleRelease,
      onTapCancel: _handleCancel,
      excludeFromSemantics: true,
      canRequestFocus: false,
      enableFeedback: false,
      splashFactory: NoSplash.splashFactory,
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      child: child,
    );
  }
}

/// Keeps the app's grouped settings layout around the upstream switch.
class GlassSwitchListTile extends StatelessWidget {
  const GlassSwitchListTile({
    super.key,
    required this.value,
    required this.onChanged,
    this.title,
    this.subtitle,
    this.contentPadding,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? title, subtitle;
  final EdgeInsetsGeometry? contentPadding;
  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    // 新旧玻璃模式统一使用一致的 ListTile 行结构与稳定行高，避免切换玻璃组件时整行销毁重建和上下跳动。
    return MergeSemantics(
      child: ListTile(
        title: title,
        subtitle: subtitle,
        contentPadding:
            contentPadding ?? const EdgeInsets.symmetric(horizontal: 16),
        enabled: enabled,
        // 仅点击或拖动右侧开关控件本身才切换状态，避免点击文字或空白区误触。
        trailing: CommonSwitch(value: value, onChanged: onChanged),
      ),
    );
  }
}
