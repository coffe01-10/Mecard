import 'package:flutter/material.dart';

/// 顶部或底部悬浮区域的无硬边渐变淡出底衬。
///
/// 滚动内容经过标题栏下方或操作栏上方时，通过三次平滑阶梯（smoothstep）
/// 采样渐变实现柔和虚化，消除生硬分割线。
class FloatingHeader extends StatelessWidget {
  const FloatingHeader({
    super.key,
    required this.backgroundColor,
    this.fadeStart = 0.5,
    this.overhang = 0,
    this.reverse = false,
    required this.child,
  });

  static const _peakAlpha = 0.92;
  static const _samples = 10;

  static final List<double> _alphaRamp = List<double>.unmodifiable([
    for (var i = 0; i <= _samples; i++) _smoothFade(i / _samples),
  ]);

  static double _smoothFade(double t) {
    final eased = t * t * (3 - 2 * t);
    return _peakAlpha * (1 - eased);
  }

  final Color backgroundColor;
  final double fadeStart;
  final double overhang;

  /// 为 true 时从底部向上淡出，用于底部悬浮操作栏。
  final bool reverse;
  final Widget child;

  LinearGradient _buildGradient(double totalHeight) {
    if (totalHeight <= 0) {
      return const LinearGradient(
        colors: [Colors.transparent, Colors.transparent],
      );
    }
    final solidPortion = ((totalHeight - overhang) * fadeStart / totalHeight)
        .clamp(0.0, 1.0);
    final fadeSpan = 1.0 - solidPortion;
    final stops = <double>[0.0];
    final colors = <Color>[backgroundColor.withValues(alpha: _peakAlpha)];
    for (var i = 0; i <= _samples; i++) {
      stops.add(solidPortion + fadeSpan * (i / _samples));
      colors.add(backgroundColor.withValues(alpha: _alphaRamp[i]));
    }
    return LinearGradient(
      begin: reverse ? Alignment.bottomCenter : Alignment.topCenter,
      end: reverse ? Alignment.topCenter : Alignment.bottomCenter,
      stops: stops,
      colors: colors,
    );
  }

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned(
        top: reverse ? -overhang : 0,
        left: 0,
        right: 0,
        bottom: reverse ? 0 : -overhang,
        child: IgnorePointer(
          child: LayoutBuilder(
            builder: (_, constraints) => DecoratedBox(
              decoration: BoxDecoration(
                gradient: _buildGradient(constraints.maxHeight),
              ),
            ),
          ),
        ),
      ),
      child,
    ],
  );
}
