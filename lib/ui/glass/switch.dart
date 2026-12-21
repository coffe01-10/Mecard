import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;

import 'compat.dart';
import 'haptics.dart';
import 'liquid_glass.dart';

/// 通用开关控件。
///
/// - 开启液态玻璃时直接采用纯 MIT 的 [modern.GlassSwitch]；
/// - 关闭液态玻璃时降级为干净的纯色圆角胶囊开关，支持轻点、横向拖动与触感反馈。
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

  static const _slotWidth = 63.0;
  static const _slotHeight = 40.0;

  @override
  Widget build(BuildContext context) {
    final glass = LiquidGlassScope.of(context);
    final control = glass
        ? modern.GlassSwitch(
            key: const ValueKey('glass-switch'),
            activeColor: context.colorScheme.primary,
            value: value,
            onChanged: onChanged == null
                ? null
                : (next) {
                    AppHaptics.selection(context);
                    onChanged!(next);
                  },
            enableHaptics: false,
            semanticLabel: semanticLabel,
            quality:
                LiquidGlassScope.qualityOf(context) ==
                    LiquidGlassQuality.standard
                ? modern.GlassQuality.standard
                : null,
          )
        : _SolidSwitch(
            key: const ValueKey('solid-switch'),
            value: value,
            onChanged: onChanged,
            semanticLabel: semanticLabel,
          );

    // 固定 63×40 dp 槽位并保持 Clip.none，避免裁切液态玻璃开关按压时的滑块阴影与镜片膨胀。
    return SizedBox(
      width: _slotWidth,
      height: _slotHeight,
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: AnimatedSwitcher(
          duration: context.motionDuration(
            const Duration(milliseconds: 220),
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

/// 关闭液态玻璃时的轻量纯色圆角胶囊开关。
class _SolidSwitch extends StatefulWidget {
  const _SolidSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  @override
  State<_SolidSwitch> createState() => _SolidSwitchState();
}

class _SolidSwitchState extends State<_SolidSwitch> {
  static const _trackWidth = 52.0;
  static const _trackHeight = 32.0;
  static const _thumbDiameter = 24.0;
  static const _thumbMargin = 4.0;
  static const _travelSpan = _trackWidth - _thumbDiameter - _thumbMargin * 2;

  bool _pressed = false;
  bool _focused = false;
  double? _dragProgress;
  bool _crossedMidpoint = false;

  void _toggle({bool haptic = true}) {
    final callback = widget.onChanged;
    if (callback == null) return;
    if (haptic) AppHaptics.selection(context);
    callback(!widget.value);
  }

  void _onDragStart(DragStartDetails details) {
    setState(() {
      _pressed = true;
      _dragProgress = widget.value ? 1.0 : 0.0;
      _crossedMidpoint = false;
    });
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final current = _dragProgress;
    if (current == null) return;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final delta = (rtl ? -details.delta.dx : details.delta.dx) / _travelSpan;
    final next = (current + delta).clamp(0.0, 1.0);
    if ((next >= 0.5) != (current >= 0.5)) {
      _crossedMidpoint = true;
      AppHaptics.selection(context);
    }
    setState(() => _dragProgress = next);
  }

  void _onDragEnd(DragEndDetails details) {
    final progress = _dragProgress;
    final crossed = _crossedMidpoint;
    setState(() {
      _pressed = false;
      _dragProgress = null;
      _crossedMidpoint = false;
    });
    if (progress != null && (progress >= 0.5) != widget.value) {
      _toggle(haptic: !crossed);
    }
  }

  void _onDragCancel() {
    setState(() {
      _pressed = false;
      _dragProgress = null;
      _crossedMidpoint = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final enabled = widget.onChanged != null;
    final reduceMotion = context.reduceMotion;
    final progress = (_dragProgress ?? (widget.value ? 1.0 : 0.0)).clamp(
      0.0,
      1.0,
    );
    final duration = _dragProgress != null
        ? Duration.zero
        : context.motionDuration(
            const Duration(milliseconds: 220),
            reduced: const Duration(milliseconds: 110),
          );

    final trackColor = enabled
        ? Color.lerp(scheme.surfaceContainerHighest, scheme.primary, progress)!
        : Color.lerp(
            scheme.surfaceContainerHighest.withValues(alpha: 0.24),
            scheme.onSurface.withValues(alpha: 0.16),
            progress,
          )!;
    final thumbColor = enabled
        ? Color.lerp(scheme.outline, scheme.onPrimary, progress)!
        : Color.lerp(
            scheme.onSurface.withValues(alpha: 0.38),
            scheme.surface,
            progress,
          )!;
    final thumbWidth = _pressed && !reduceMotion
        ? _thumbDiameter + 4
        : _thumbDiameter;
    final thumbAlignX = progress * 2 - 1;

    return Semantics(
      label: widget.semanticLabel,
      toggled: widget.value,
      enabled: enabled,
      onTap: enabled ? _toggle : null,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onShowFocusHighlight: (focused) => setState(() => _focused = focused),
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
          excludeFromSemantics: true,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          onTap: enabled ? _toggle : null,
          onHorizontalDragStart: enabled ? _onDragStart : null,
          onHorizontalDragUpdate: enabled ? _onDragUpdate : null,
          onHorizontalDragEnd: enabled ? _onDragEnd : null,
          onHorizontalDragCancel: enabled ? _onDragCancel : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: AnimatedContainer(
              duration: duration,
              curve: Curves.easeOutCubic,
              width: _trackWidth,
              height: _trackHeight,
              padding: const EdgeInsets.all(_thumbMargin),
              decoration: ShapeDecoration(
                color: trackColor,
                shape: AppShape.full.copyWith(
                  side: _focused ? focusRingSide(scheme) : BorderSide.none,
                ),
              ),
              child: AnimatedAlign(
                duration: duration,
                curve: Curves.easeOutCubic,
                alignment: AlignmentDirectional(thumbAlignX, 0),
                child: AnimatedContainer(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  width: thumbWidth,
                  height: _thumbDiameter,
                  decoration: ShapeDecoration(
                    color: thumbColor,
                    shape: AppShape.full,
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

/// 分组设置卡片内统一的开关行容器：仅点击或拖动右侧开关本身触发切换，避免误触整行。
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
  final Widget? title;
  final Widget? subtitle;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: ListTile(
      title: title,
      subtitle: subtitle,
      contentPadding:
          contentPadding ?? const EdgeInsets.symmetric(horizontal: 16),
      enabled: onChanged != null,
      trailing: CommonSwitch(value: value, onChanged: onChanged),
    ),
  );
}
