// mecard adapters for the GPL-3.0 components in this directory.
// Color/surface helpers adapted from FlClash v0.9.2 (GPL-3.0); see NOTICE.md.
import 'package:flutter/material.dart';
import 'package:material_color_utilities/material_color_utilities.dart'
    show Hct;

const _reducedMotionMinMs = 100;
const _reducedMotionMaxMs = 170;

/// 减少动态效果时不再暴力归零，而是压缩为短促柔和的过渡时长，
/// 配合去位移、去弹跳的淡入淡出或线性缓动，避免一帧瞬切造成僵硬感。
Duration reducedMotionDuration(Duration duration) {
  if (duration <= Duration.zero) return Duration.zero;
  final ms = (duration.inMilliseconds * 0.55).round();
  return Duration(
    milliseconds: ms < duration.inMilliseconds
        ? ms.clamp(_reducedMotionMinMs, _reducedMotionMaxMs)
        : duration.inMilliseconds,
  );
}

extension GlassContext on BuildContext {
  ColorScheme get colorScheme => Theme.of(this).colorScheme;
  bool get reduceMotion => MediaQuery.disableAnimationsOf(this);
  Duration motionDuration(Duration duration, {Duration? reduced}) =>
      reduceMotion ? (reduced ?? reducedMotionDuration(duration)) : duration;
}

abstract final class AppShape {
  static const full = StadiumBorder();
  static RoundedSuperellipseBorder all(double radius) =>
      of(BorderRadius.circular(radius));
  static RoundedSuperellipseBorder of(BorderRadius corners) =>
      RoundedSuperellipseBorder(borderRadius: corners);
}

enum SurfaceLevel {
  card,
  block,
  inset;

  SurfaceLevel get next => this == card ? block : inset;
  static SurfaceLevel floatingOf(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark ? block : card;
  Color colorOf(ColorScheme scheme) => switch (this) {
    card =>
      scheme.brightness == Brightness.dark
          ? scheme.surfaceContainer
          : scheme.surfaceBright,
    block =>
      scheme.brightness == Brightness.dark
          ? scheme.surfaceContainerHigh
          : scheme.surfaceContainer,
    inset => scheme.surfaceContainerHighest,
  };
}

abstract final class AppRadius {
  static BorderRadius all(double radius) => BorderRadius.circular(radius);
}

typedef Glyph = IconData;

class GlyphIcon extends StatelessWidget {
  const GlyphIcon(this.glyph, {super.key, this.size, this.color, this.fill});
  final IconData glyph;
  final double? size, fill;
  final Color? color;
  @override
  Widget build(BuildContext context) =>
      Icon(glyph, size: size, color: color, fill: fill);
}

abstract final class AppTextStyle {
  static const subheadline = _AppTextStyle(15, 22);
  static const footnote = _AppTextStyle(13, 18);
  static TextStyle custom(
    BuildContext context, {
    required double size,
    required double leading,
    required FontWeight weight,
  }) => TextStyle(fontSize: size, height: leading / size, fontWeight: weight);
}

class _AppTextStyle {
  const _AppTextStyle(this.size, this.leading);
  final double size, leading;
  TextStyle of(BuildContext context) =>
      TextStyle(fontSize: size, height: leading / size);
}

double textWidthOf(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

BorderSide focusRingSide(ColorScheme scheme) =>
    BorderSide(color: scheme.primary, width: 2);

extension GlassColor on Color {
  double get tone => Hct.fromInt(toARGB32()).tone;
  Color atTone(double tone) {
    final hct = Hct.fromInt(toARGB32());
    return Color(Hct.from(hct.hue, hct.chroma, tone.clamp(0, 100)).toInt());
  }

  Color shiftTone(double delta) {
    return atTone(tone + delta);
  }
}

/// FlClash v0.9.2's dark surface levels, preserving the selected seed's hue.
extension GlassColorScheme on ColorScheme {
  ColorScheme withGlassSurfaces({required bool pureBlack}) {
    if (brightness != Brightness.dark) return this;
    final scheme = copyWith(
      onSurface: onSurface.atTone(97),
      surfaceContainer: surfaceContainer.atTone(15),
      surfaceContainerHigh: surfaceContainerHigh.atTone(21),
      surfaceContainerHighest: surfaceContainerHighest.atTone(27),
    );
    if (!pureBlack) return scheme;
    final shift = scheme.surface.tone;
    Color lower(Color color) => color.shiftTone(-shift);
    return scheme.copyWith(
      surface: Colors.black,
      surfaceDim: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: lower(scheme.surfaceContainerLow),
      surfaceContainer: lower(scheme.surfaceContainer),
      surfaceContainerHigh: lower(scheme.surfaceContainerHigh),
      surfaceContainerHighest: lower(scheme.surfaceContainerHighest),
      surfaceBright: lower(scheme.surfaceBright),
    );
  }
}
