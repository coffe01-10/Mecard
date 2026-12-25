import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;

import 'compat.dart';
import 'liquid_glass.dart';

/// 相邻液态玻璃胶囊的共享融合容器。
///
/// - 开启液态玻璃且底层支持 Impeller 高质量渲染时，直接通过 `liquid_glass_widgets`
///   原生的 [modern.AdaptiveLiquidGlassLayer] + [modern.LiquidGlassBlendGroup]
///   实现相邻胶囊的液态融合；
/// - 在 Skia / Web 标准模式下平滑回退到统一材质的独立玻璃胶囊；
/// - 在关闭液态玻璃时渲染干净的纯色圆角胶囊与阴影。
class GooSurface extends StatelessWidget {
  const GooSurface({
    super.key,
    this.glass,
    required this.color,
    this.shadows = const [],
    this.blendAmount = 14.0,
    required this.child,
  });

  final LiquidGlassStyle? glass;
  final Color color;
  final List<BoxShadow> shadows;
  final double blendAmount;
  final Widget child;

  /// 当前上下文是否位于 [GooSurface] 内部。
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GooSurfaceScope>() != null;

  /// 兼容旧调用的可见性变更通知入口（原生混合组自动追踪子节点可见性）。
  static void notifyVisibilityChanged(BuildContext context) {}

  /// 为 Material 按钮注入 [GooPane] 背景。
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
    final glassStyle = glass;
    final useGlass = glassStyle != null && LiquidGlassScope.of(context);
    if (!useGlass) {
      return _GooSurfaceScope(
        glassStyle: null,
        fallbackColor: color,
        shadows: shadows,
        groupedPremium: false,
        child: child,
      );
    }

    final quality = LiquidGlassScope.modernQualityOf(context);
    final groupedPremium = quality == modern.GlassQuality.premium;
    final scope = _GooSurfaceScope(
      glassStyle: glassStyle,
      fallbackColor: color,
      shadows: shadows,
      groupedPremium: groupedPremium,
      child: child,
    );

    if (!groupedPremium) return scope;

    final layerSettings = shadows.isEmpty
        ? glassStyle.modernSettings
        : glassStyle.modernSettings.copyWith(shadow: shadows);
    return modern.AdaptiveLiquidGlassLayer(
      settings: layerSettings,
      quality: quality,
      blendAmount: blendAmount,
      clipExpansion: const EdgeInsets.all(14),
      child: scope,
    );
  }
}

class _GooSurfaceScope extends InheritedWidget {
  const _GooSurfaceScope({
    required this.glassStyle,
    required this.fallbackColor,
    required this.shadows,
    required this.groupedPremium,
    required super.child,
  });

  final LiquidGlassStyle? glassStyle;
  final Color fallbackColor;
  final List<BoxShadow> shadows;
  final bool groupedPremium;

  @override
  bool updateShouldNotify(_GooSurfaceScope oldWidget) =>
      glassStyle != oldWidget.glassStyle ||
      fallbackColor != oldWidget.fallbackColor ||
      groupedPremium != oldWidget.groupedPremium;
}

/// 位于 [GooSurface] 中的单个液态胶囊单元。
class GooPane extends StatelessWidget {
  const GooPane({super.key, this.pressed = false, this.child});

  final bool pressed;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_GooSurfaceScope>();
    final glassStyle = scope?.glassStyle;
    if (glassStyle == null || !LiquidGlassScope.of(context)) {
      final scheme = context.colorScheme;
      final fill =
          scope?.fallbackColor ??
          SurfaceLevel.floatingOf(scheme).colorOf(scheme);
      return DecoratedBox(
        decoration: ShapeDecoration(
          color: fill,
          shape: AppShape.full,
          shadows: scope?.shadows ?? const [],
        ),
        child: child,
      );
    }

    if (scope!.groupedPremium) {
      return modern.AdaptiveGlass.grouped(
        shape: const modern.LiquidRoundedSuperellipse(borderRadius: 999),
        quality: modern.GlassQuality.premium,
        child: child ?? const SizedBox.shrink(),
      );
    }

    return LiquidGlass(style: glassStyle, pressed: pressed, child: child);
  }
}
