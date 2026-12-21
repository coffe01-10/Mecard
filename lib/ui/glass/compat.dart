import 'package:flutter/material.dart';
import 'package:material_color_utilities/material_color_utilities.dart'
    show Hct;

const _reducedMotionMinMs = 100;
const _reducedMotionMaxMs = 170;

/// 减少动态效果时将时长压缩为短促柔和区间，配合去位移与去弹跳曲线，
/// 避免直接归零造成画面硬切闪断。
Duration reducedMotionDuration(Duration duration) {
  if (duration <= Duration.zero) return Duration.zero;
  final scaled = (duration.inMilliseconds * 0.55).round();
  return Duration(
    milliseconds: scaled < duration.inMilliseconds
        ? scaled.clamp(_reducedMotionMinMs, _reducedMotionMaxMs)
        : duration.inMilliseconds,
  );
}

/// 玻璃组件常用的上下文便捷读取扩展。
extension GlassContext on BuildContext {
  ColorScheme get colorScheme => Theme.of(this).colorScheme;
  bool get reduceMotion => MediaQuery.disableAnimationsOf(this);

  Duration motionDuration(Duration duration, {Duration? reduced}) =>
      reduceMotion ? (reduced ?? reducedMotionDuration(duration)) : duration;
}

/// 统一超椭圆与胶囊几何描述。
abstract final class AppShape {
  static const full = StadiumBorder();

  static RoundedSuperellipseBorder all(double radius) =>
      of(BorderRadius.circular(radius));

  static RoundedSuperellipseBorder of(BorderRadius corners) =>
      RoundedSuperellipseBorder(borderRadius: corners);
}

/// 统一圆角半径构造函数。
abstract final class AppRadius {
  static BorderRadius all(double radius) => BorderRadius.circular(radius);
}

/// 分层表面高度语义，用于非玻璃降级底面及浮层实体底色。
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

typedef Glyph = IconData;

/// 通用图标包装，便于传递尺寸、颜色与填充权重。
class GlyphIcon extends StatelessWidget {
  const GlyphIcon(this.glyph, {super.key, this.size, this.color, this.fill});

  final IconData glyph;
  final double? size;
  final double? fill;
  final Color? color;

  @override
  Widget build(BuildContext context) =>
      Icon(glyph, size: size, color: color, fill: fill);
}

/// 菜单与分段栏常用的字号行高令牌。
abstract final class AppTextStyle {
  static const subheadline = _TextMetric(15, 22);
  static const footnote = _TextMetric(13, 18);

  static TextStyle custom(
    BuildContext context, {
    required double size,
    required double leading,
    required FontWeight weight,
  }) => TextStyle(fontSize: size, height: leading / size, fontWeight: weight);
}

class _TextMetric {
  const _TextMetric(this.size, this.leading);

  final double size;
  final double leading;

  TextStyle of(BuildContext context) =>
      TextStyle(fontSize: size, height: leading / size);
}

/// 测量单行文本在当前文字缩放倍率下的排版宽度。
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

/// 键盘焦点高亮描边。
BorderSide focusRingSide(ColorScheme scheme) =>
    BorderSide(color: scheme.primary, width: 2);

/// 基于 Material HCT 色彩空间的亮度阶梯调整工具。
extension GlassColor on Color {
  double get tone => Hct.fromInt(toARGB32()).tone;

  Color atTone(double targetTone) {
    final hct = Hct.fromInt(toARGB32());
    return Color(
      Hct.from(hct.hue, hct.chroma, targetTone.clamp(0, 100)).toInt(),
    );
  }

  Color shiftTone(double delta) => atTone(tone + delta);
}

/// 在保留主题色相的前提下优化深色模式与纯黑 OLED 的表面层级对比度。
extension GlassColorScheme on ColorScheme {
  ColorScheme withGlassSurfaces({required bool pureBlack}) {
    if (brightness != Brightness.dark) return this;
    final tuned = copyWith(
      onSurface: onSurface.atTone(97),
      surfaceContainer: surfaceContainer.atTone(15),
      surfaceContainerHigh: surfaceContainerHigh.atTone(21),
      surfaceContainerHighest: surfaceContainerHighest.atTone(27),
    );
    if (!pureBlack) return tuned;
    final baseTone = tuned.surface.tone;
    Color drop(Color color) => color.shiftTone(-baseTone);
    return tuned.copyWith(
      surface: Colors.black,
      surfaceDim: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: drop(tuned.surfaceContainerLow),
      surfaceContainer: drop(tuned.surfaceContainer),
      surfaceContainerHigh: drop(tuned.surfaceContainerHigh),
      surfaceContainerHighest: drop(tuned.surfaceContainerHighest),
      surfaceBright: drop(tuned.surfaceBright),
    );
  }
}
