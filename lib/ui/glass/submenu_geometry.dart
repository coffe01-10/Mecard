import 'dart:math' as math;
import 'dart:ui';

/// Shared by both menu materials so a submenu unfolds from the selected row.
abstract final class SubmenuGeometry {
  static const inset = 8.0;
  static double top(double rowTop, double height, double roomBelowParentTop) =>
      (rowTop - inset).clamp(0.0, math.max(0.0, roomBelowParentTop - height));

  static Rect sourceRow(Rect panel, double rowTop, double rowHeight) =>
      Rect.fromLTWH(
        panel.left + inset,
        rowTop,
        panel.width - 2 * inset,
        rowHeight,
      );

  static Rect reveal(
    Rect panel,
    double rowTop,
    double rowHeight,
    double progress,
  ) {
    return Rect.lerp(sourceRow(panel, rowTop, rowHeight), panel, progress)!;
  }

  static double parentScale(double levels) => math.max(0.0, 1 - .05 * levels);
}
