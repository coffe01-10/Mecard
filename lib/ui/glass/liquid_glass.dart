import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;
import 'package:liquid_glass_widgets/widgets/effects/shared/glass_materialize_effect.dart'
    show GlassMaterializeEffect, GlassMaterializeProfile;

import 'compat.dart';

const _pressGlowIn = Duration(milliseconds: 110);
const _pressGlowOut = Duration(milliseconds: 280);

/// 液态玻璃渲染质量档位。
enum LiquidGlassQuality { standard, ultra }

/// 全应用液态玻璃开关、质量、透明度与背景模糊的作用域。
///
/// - 开启时统一使用纯 MIT 的 `liquid_glass_widgets` 渲染管线；
/// - 关闭时降级为干净的纯色超椭圆/胶囊样式。
class LiquidGlassScope extends InheritedWidget {
  const LiquidGlassScope({
    super.key,
    required this.enabled,
    this.quality = LiquidGlassQuality.ultra,
    this.dockOpacity = defaultDockOpacity,
    this.dockBlur = defaultDockBlur,
    required super.child,
  });

  /// 默认不透明度与默认背景模糊基准值。
  static const defaultDockOpacity = 0.58;
  static const defaultDockBlur = 16.0;

  final bool enabled;
  final LiquidGlassQuality quality;
  final double dockOpacity;
  final double dockBlur;

  /// 当前作用域是否启用液态玻璃。
  static bool of(BuildContext context) => _of(context)?.enabled ?? false;

  /// 当前作用域的质量档位。
  static LiquidGlassQuality qualityOf(BuildContext context) =>
      _of(context)?.quality ?? LiquidGlassQuality.ultra;

  /// 映射到 `liquid_glass_widgets` 对应的渲染质量（非 Impeller 环境自动回退为 standard）。
  static modern.GlassQuality modernQualityOf(BuildContext context) =>
      qualityOf(context) == LiquidGlassQuality.standard ||
          !ui.ImageFilter.isShaderFilterSupported
      ? modern.GlassQuality.standard
      : modern.GlassQuality.premium;

  static LiquidGlassStyle dockStyleOf(BuildContext context) => _applyUserTuning(
    context,
    LiquidGlassStyle.pill(Theme.of(context).colorScheme),
  );

  static LiquidGlassStyle controlStyleOf(BuildContext context) =>
      _applyUserTuning(
        context,
        LiquidGlassStyle.regular(Theme.of(context).colorScheme),
      );

  static LiquidGlassStyle tintedControlStyleOf(
    BuildContext context,
    Color color,
  ) => _applyUserTuning(
    context,
    LiquidGlassStyle.tinted(Theme.of(context).colorScheme, color),
  );

  static LiquidGlassStyle menuStyleOf(BuildContext context) => _applyUserTuning(
    context,
    LiquidGlassStyle.menu(Theme.of(context).colorScheme),
  );

  static LiquidGlassStyle alertStyleOf(BuildContext context) =>
      _applyUserTuning(
        context,
        LiquidGlassStyle.alert(Theme.of(context).colorScheme),
      );

  static LiquidGlassStyle _applyUserTuning(
    BuildContext context,
    LiquidGlassStyle base,
  ) {
    final scope = _of(context);
    final opacity = (scope?.dockOpacity ?? defaultDockOpacity).clamp(0.0, 1.0);
    final blurSetting = math.max(0.0, scope?.dockBlur ?? defaultDockBlur);
    final blurRatio = blurSetting / defaultDockBlur;
    return base.copyWith(
      tintOpacity: _mapOpacity(base.tint.a, opacity),
      blur: base.blur * blurRatio,
    );
  }

  /// 以默认不透明度为锚点做分段线性缩放，默认档保持各材质原值，两端仍能覆盖 0%~100%。
  static double _mapOpacity(double baseAlpha, double setting) {
    if ((setting - defaultDockOpacity).abs() < 1e-6) return baseAlpha;
    if (setting <= defaultDockOpacity) {
      return (baseAlpha * (setting / defaultDockOpacity)).clamp(0.0, 1.0);
    }
    final t = (setting - defaultDockOpacity) / (1.0 - defaultDockOpacity);
    return (baseAlpha + (1.0 - baseAlpha) * t).clamp(0.0, 1.0);
  }

  static LiquidGlassScope? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LiquidGlassScope>();

  @override
  bool updateShouldNotify(LiquidGlassScope oldWidget) =>
      enabled != oldWidget.enabled ||
      quality != oldWidget.quality ||
      dockOpacity != oldWidget.dockOpacity ||
      dockBlur != oldWidget.dockBlur;
}

/// 液态玻璃分组占位容器，保持业务页面调用结构兼容。
class LiquidGlassGroup extends StatelessWidget {
  const LiquidGlassGroup({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// 液态玻璃材质描述，直接驱动 `liquid_glass_widgets` 的 `LiquidGlassSettings`。
@immutable
class LiquidGlassStyle {
  const LiquidGlassStyle({
    required this.tint,
    this.blur = 5.0,
    this.saturation = 1.5,
    this.bodyMode = modern.GlassBodyMode.adaptive,
  });

  factory LiquidGlassStyle.regular(ColorScheme colorScheme) {
    final dark = colorScheme.brightness == Brightness.dark;
    return dark
        ? LiquidGlassStyle(
            tint: _darkGlassSurface(colorScheme).withValues(alpha: 0.62),
            blur: 5.0,
            saturation: 2.0,
          )
        : const LiquidGlassStyle(
            tint: Color(0x8AFDFDFD),
            blur: 5.0,
            saturation: 1.9,
          );
  }

  factory LiquidGlassStyle.pill(ColorScheme colorScheme) {
    final dark = colorScheme.brightness == Brightness.dark;
    return dark
        ? LiquidGlassStyle(
            tint: _darkGlassSurface(colorScheme).withValues(alpha: 0.52),
            blur: 12.0,
            saturation: 1.85,
          )
        : const LiquidGlassStyle(
            tint: Color(0x94F5F6FA),
            blur: 12.0,
            saturation: 1.95,
          );
  }

  factory LiquidGlassStyle.menu(ColorScheme colorScheme) {
    final dark = colorScheme.brightness == Brightness.dark;
    return dark
        ? LiquidGlassStyle(
            tint: _darkGlassSurface(colorScheme).withValues(alpha: 0.63),
            blur: 12.0,
            saturation: 1.75,
          )
        : LiquidGlassStyle(
            tint: colorScheme.surfaceBright.withValues(alpha: 0.55),
            blur: 12.0,
            saturation: 2.0,
          );
  }

  factory LiquidGlassStyle.alert(ColorScheme colorScheme) =>
      LiquidGlassStyle.menu(colorScheme).copyWith(blur: 16.0);

  factory LiquidGlassStyle.tinted(ColorScheme colorScheme, Color color) =>
      LiquidGlassStyle(
        tint: color.withValues(alpha: 0.82),
        blur: 5.0,
        saturation: 1.2,
        bodyMode: modern.GlassBodyMode.clear,
      );

  final Color tint;
  final double blur;
  final double saturation;
  final modern.GlassBodyMode bodyMode;

  /// 转换为 `liquid_glass_widgets` 渲染配置，其余光学参数保持上游默认校准值。
  modern.LiquidGlassSettings get modernSettings => modern.LiquidGlassSettings(
    glassColor: tint,
    blur: blur,
    saturation: saturation,
    bodyMode: bodyMode,
  );

  LiquidGlassStyle scale(double t) {
    final k = t.clamp(0.0, 1.0);
    return LiquidGlassStyle(
      tint: tint.withValues(alpha: tint.a * k),
      blur: blur * k,
      saturation: 1.0 + (saturation - 1.0) * k,
      bodyMode: bodyMode,
    );
  }

  LiquidGlassStyle copyWith({
    Color? tintColor,
    double? tintOpacity,
    double? blur,
    double? saturation,
    modern.GlassBodyMode? bodyMode,
  }) => LiquidGlassStyle(
    tint: (tintColor ?? tint).withValues(alpha: tintOpacity ?? tint.a),
    blur: blur ?? this.blur,
    saturation: saturation ?? this.saturation,
    bodyMode: bodyMode ?? this.bodyMode,
  );

  static LiquidGlassStyle lerp(
    LiquidGlassStyle a,
    LiquidGlassStyle b,
    double t,
  ) => LiquidGlassStyle(
    tint: Color.lerp(a.tint, b.tint, t)!,
    blur: ui.lerpDouble(a.blur, b.blur, t)!,
    saturation: ui.lerpDouble(a.saturation, b.saturation, t)!,
    bodyMode: t >= 0.5 ? b.bodyMode : a.bodyMode,
  );

  @override
  bool operator ==(Object other) =>
      other is LiquidGlassStyle &&
      other.tint == tint &&
      other.blur == blur &&
      other.saturation == saturation &&
      other.bodyMode == bodyMode;

  @override
  int get hashCode => Object.hash(tint, blur, saturation, bodyMode);
}

final _darkSurfaceCache = <Color, Color>{};

Color _darkGlassSurface(ColorScheme colorScheme) {
  final base = colorScheme.surfaceContainer;
  if (_darkSurfaceCache.length > 8) {
    _darkSurfaceCache.clear();
  }
  return _darkSurfaceCache.putIfAbsent(base, () => base.shiftTone(7.0));
}

/// 浮层菜单与弹窗外侧柔和阴影。
List<BoxShadow> menuShadows(ColorScheme colorScheme, [double depth = 1]) {
  final factor = colorScheme.brightness == Brightness.dark ? 1.45 : 1.0;
  return [
    BoxShadow(
      color: colorScheme.shadow.withValues(alpha: 0.12 * factor * depth),
      blurRadius: 28,
      offset: const Offset(0, 8),
    ),
  ];
}

/// 玻璃表面内部次级按钮的柔和半透明底色。
Color glassFillOf(ColorScheme colorScheme) =>
    (colorScheme.brightness == Brightness.dark ? Colors.white : Colors.black)
        .withValues(alpha: 0.12);

/// 弹窗与悬浮控件的玻璃材质显隐过渡封装。
class GlassReveal extends StatelessWidget {
  const GlassReveal({
    super.key,
    required this.animation,
    required this.child,
    this.plain = false,
  });

  final Animation<double> animation;
  final Widget child;
  final bool plain;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (context, child) => GlassMaterializeEffect(
      progress: animation.value,
      plain: plain,
      profile: GlassMaterializeProfile.entrance,
      contentSigma: 0,
      child: child!,
    ),
  );
}

/// 仅在半透明过渡期推送离屏 `OpacityLayer` 的淡入淡出组件。
///
/// 当不透明度处于 `1.0` 静止状态时直通绘制，避免多余的离屏合成层隔断
/// 子树中液态玻璃的 `BackdropFilter` 背景采样；当为 `0.0` 时跳过绘制与语义。
class LiquidGlassFade extends SingleChildRenderObjectWidget {
  const LiquidGlassFade({super.key, required this.opacity, super.child});

  final Animation<double> opacity;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderLiquidGlassFade(opacity);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderLiquidGlassFade).opacity = opacity;
  }
}

class _RenderLiquidGlassFade extends RenderProxyBox {
  _RenderLiquidGlassFade(this._opacity);

  final _opacityLayer = LayerHandle<OpacityLayer>();
  Animation<double> _opacity;

  set opacity(Animation<double> value) {
    if (identical(value, _opacity)) return;
    if (attached) {
      _opacity.removeListener(_onOpacityChanged);
      value.addListener(_onOpacityChanged);
    }
    _opacity = value;
    _onOpacityChanged();
  }

  int get _alpha =>
      ui.Color.getAlphaFromOpacity(_opacity.value.clamp(0.0, 1.0));

  late bool _isVisible = _alpha > 0;
  late bool _isTranslucent = _alpha > 0 && _alpha < 255;

  void _onOpacityChanged() {
    final alpha = _alpha;
    final visible = alpha > 0;
    final translucent = alpha > 0 && alpha < 255;
    if (translucent != _isTranslucent) {
      _isTranslucent = translucent;
      markNeedsCompositingBitsUpdate();
    }
    markNeedsPaint();
    if (visible != _isVisible) {
      _isVisible = visible;
      markNeedsSemanticsUpdate();
    }
  }

  @override
  bool get alwaysNeedsCompositing => child != null && _isTranslucent;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _opacity.addListener(_onOpacityChanged);
    _onOpacityChanged();
  }

  @override
  void detach() {
    _opacity.removeListener(_onOpacityChanged);
    super.detach();
  }

  @override
  void dispose() {
    _opacityLayer.layer = null;
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final alpha = _alpha;
    if (child == null || alpha == 0) {
      _opacityLayer.layer = null;
      return;
    }
    if (alpha == 255) {
      _opacityLayer.layer = null;
      super.paint(context, offset);
      return;
    }
    _opacityLayer.layer = context.pushOpacity(
      offset,
      alpha,
      super.paint,
      oldLayer: _opacityLayer.layer,
    );
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (_isVisible) {
      super.visitChildrenForSemantics(visitor);
    }
  }
}

/// 统一的液态玻璃表面容器。
///
/// - 在 [LiquidGlassScope] 开启时基于 `liquid_glass_widgets` 的 `AdaptiveGlass` 绘制；
/// - 在关闭时自动降级为干净的纯色圆角/胶囊容器。
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    super.key,
    required this.style,
    this.borderRadius,
    this.clipper,
    this.shadows = const [],
    this.pressed = false,
    this.child,
  });

  final LiquidGlassStyle style;
  final BorderRadius? borderRadius;
  final CustomClipper<Path>? clipper;
  final List<BoxShadow> shadows;
  final bool pressed;
  final Widget? child;

  /// 为 Material 按钮提供液态玻璃底面背景构造器。
  static ButtonStyle buttonStyle(
    LiquidGlassStyle Function(Set<WidgetState> states) styleOf,
  ) => ButtonStyle(
    backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
    backgroundBuilder: (context, states, child) => LiquidGlass(
      style: styleOf(states),
      pressed: states.contains(WidgetState.pressed),
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!LiquidGlassScope.of(context)) {
      final scheme = context.colorScheme;
      final shape = borderRadius == null
          ? AppShape.full
          : AppShape.of(borderRadius!);
      final fallbackColor = style.bodyMode == modern.GlassBodyMode.clear
          ? style.tint.withValues(alpha: 1.0)
          : SurfaceLevel.floatingOf(scheme).colorOf(scheme);
      final box = DecoratedBox(
        decoration: ShapeDecoration(
          color: fallbackColor,
          shape: shape,
          shadows: shadows,
        ),
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: shape),
          child: child ?? const SizedBox.shrink(),
        ),
      );
      return clipper == null ? box : ClipPath(clipper: clipper, child: box);
    }

    final quality = LiquidGlassScope.modernQualityOf(context);
    final shape = modern.LiquidRoundedSuperellipse(
      borderRadius: borderRadius?.topLeft.x ?? 999,
    );
    final settings = shadows.isEmpty
        ? style.modernSettings
        : style.modernSettings.copyWith(shadow: shadows);

    Widget buildSurface(
      BuildContext context,
      double glowIntensity,
      Widget? content,
    ) {
      final pane = modern.AdaptiveGlass(
        shape: shape,
        settings: settings,
        quality: quality,
        glowIntensity: glowIntensity,
        child: content ?? const SizedBox.shrink(),
      );
      return clipper == null ? pane : ClipPath(clipper: clipper, child: pane);
    }

    if (quality == modern.GlassQuality.premium) {
      return buildSurface(
        context,
        0,
        modern.GlassGlow(
          clipper: ShapeBorderClipper(shape: shape),
          hitTestBehavior: HitTestBehavior.deferToChild,
          glowOnTapOnly: MediaQuery.disableAnimationsOf(context),
          child: child ?? const SizedBox.shrink(),
        ),
      );
    }

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: pressed ? 1.0 : 0.0),
      duration: context.motionDuration(pressed ? _pressGlowIn : _pressGlowOut),
      curve: Curves.easeOutCubic,
      builder: buildSurface,
      child: child,
    );
  }
}
