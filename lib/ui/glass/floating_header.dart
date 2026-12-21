// Adapted from the GPL-3.0 upstream lib/ui/sheet_header.dart.
// Source and modification notices: third_party/GPL-3.0/NOTICE.md.
import 'package:flutter/material.dart';

/// Fades the surface behind [child] toward its foot so content reads through,
/// easing out over [overhang] past the foot so the fade shows no edge.
class FloatingHeader extends StatelessWidget {
  const FloatingHeader({
    super.key,
    required this.backgroundColor,
    this.fadeStart = 0.5,
    this.overhang = 0,
    this.reverse = false,
    required this.child,
  });

  static const _alpha = 0.9;
  static const _fadeSteps = 8;
  static final List<double> _fadeAlphas = List<double>.unmodifiable([
    for (var i = 0; i <= _fadeSteps; i++)
      _alpha * (1 - Curves.easeInOut.transform(i / _fadeSteps)),
  ]);

  final Color backgroundColor;
  final double fadeStart;
  final double overhang;

  /// Fade upward from a bottom overlay instead of downward from a header.
  final bool reverse;
  final Widget child;

  Gradient _scrimOf(double height) {
    if (height <= 0) {
      return const LinearGradient(
        colors: [Colors.transparent, Colors.transparent],
      );
    }
    final start = ((height - overhang) * fadeStart / height).clamp(0.0, 1.0);
    final span = 1 - start;
    final stops = <double>[0];
    final colors = <Color>[backgroundColor.withValues(alpha: _alpha)];
    for (var i = 0; i <= _fadeSteps; i++) {
      stops.add(start + span * (i / _fadeSteps));
      colors.add(backgroundColor.withValues(alpha: _fadeAlphas[i]));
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
                gradient: _scrimOf(constraints.maxHeight),
              ),
            ),
          ),
        ),
      ),
      child,
    ],
  );
}
