import 'package:flutter/material.dart';

import '../domain/entities.dart';

/// 写卡预览与实际背诵共用布局数值，避免只改了一侧的间距或图片尺寸。
class CardReadingLayout {
  const CardReadingLayout({
    required this.compact,
    this.lineHeight = Preferences.defaultCardLineHeight,
    this.paragraphSpacing = Preferences.defaultCardParagraphSpacing,
    this.readingPreset = 'default',
  });
  final bool compact;
  final double lineHeight, paragraphSpacing;
  final String readingPreset;

  static CardReadingLayout of(BuildContext context, Preferences preferences) =>
      CardReadingLayout(
        compact:
            context
                .dependOnInheritedWidgetOfExactType<CardLayoutScope>()
                ?.layout
                .compact ??
            preferences.cardLayout != 'spacious',
        lineHeight: preferences.cardLineHeight,
        paragraphSpacing: preferences.cardParagraphSpacing,
        readingPreset: preferences.readingPreset,
      );

  double get maxWidth => compact ? 840 : 720;
  double get radius => compact ? 24 : 30;
  double get minimumHeight => compact ? 0 : 300;
  EdgeInsets get pagePadding => EdgeInsets.symmetric(
    horizontal: compact ? 10 : 16,
    vertical: compact ? 0 : 8,
  );
  EdgeInsets get contentPadding => EdgeInsets.all(compact ? 14 : 18);
  EdgeInsets get progressPadding => compact
      ? const EdgeInsets.fromLTRB(16, 4, 16, 10)
      : const EdgeInsets.fromLTRB(24, 12, 24, 20);
  EdgeInsets get actionPadding => EdgeInsets.symmetric(
    horizontal: compact ? 16 : 24,
    vertical: compact ? 8 : 20,
  );
  double get gap => compact ? 6 : 14;
}

/// 放在 Navigator 上方，让已打开的预览和学习页也能即时跟随设置。
class CardLayoutScope extends InheritedWidget {
  const CardLayoutScope({
    super.key,
    required this.layout,
    required super.child,
  });
  final CardReadingLayout layout;
  @override
  // 全局作用域在外观偏好更新时重新创建布局，即使紧凑状态相同也要刷新依赖方。
  bool updateShouldNotify(CardLayoutScope oldWidget) =>
      layout != oldWidget.layout;
}

class ReadingCardSurface extends StatelessWidget {
  const ReadingCardSurface({
    super.key,
    required this.layout,
    required this.child,
  });
  final CardReadingLayout layout;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final dark = c.brightness == Brightness.dark;
    final baseColor = dark ? c.surfaceContainer : c.surfaceContainerLowest;
    final (color, border) = switch (layout.readingPreset) {
      'warm_paper' => (
        dark ? const Color(0xff24201c) : const Color(0xfffaf4e8),
        BorderSide(
          color: dark ? const Color(0xff6d5948) : const Color(0xffe1cdb1),
        ),
      ),
      'deep_night' => (
        dark ? Colors.black : const Color(0xffedf0f6),
        BorderSide(
          color: dark ? const Color(0xff303039) : const Color(0xffc7cfdd),
        ),
      ),
      'high_contrast' => (
        c.surfaceContainerLowest,
        BorderSide(color: c.onSurface.withValues(alpha: .8), width: 1.6),
      ),
      _ => (baseColor, BorderSide.none),
    };
    return Material(
      color: color,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(layout.radius),
        side: border,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: double.infinity,
          minHeight: layout.minimumHeight,
        ),
        child: Padding(padding: layout.contentPadding, child: child),
      ),
    );
  }
}
