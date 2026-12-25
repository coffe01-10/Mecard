import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;

import 'compat.dart';
import 'liquid_glass.dart';
import 'motion.dart';
import 'submenu_geometry.dart';
import 'upstream/glass_menu.dart' as upstream;

typedef PopupAnchorResolver = Rect? Function();
typedef PopupOpen = void Function();

/// 弹出菜单相对触发锚点的对齐意图。
enum PopupPlacement { overAnchorEnd, overAnchorStart, belowPoint }

const _screenMargin = 16.0;
const _cardInset = SubmenuGeometry.inset;
const _itemRadius = 16.0;
const _cardRadius = _itemRadius + _cardInset;
const _itemIconSize = 20.0;
const _submenuArrowSize = 16.0;
const _itemPadding = EdgeInsets.symmetric(horizontal: 12, vertical: 12);
const _itemArrowPadding = EdgeInsets.only(
  left: 12,
  top: 12,
  bottom: 12,
  right: 8,
);
const _dividerHeight = _cardInset * 2 + 1;
const _menuMinWidth = 160.0;
const _menuMaxWidth = 280.0;
const _defaultMaxVisibleItems = 7;

/// 弹出菜单分组分隔描述。
class CommonPopupMenuSection {
  const CommonPopupMenuSection({this.title});

  final String? title;
}

/// 弹出菜单单项配置（支持图标、副标题、勾选态、危险操作色与子菜单）。
class CommonPopupMenuItem {
  const CommonPopupMenuItem({
    required this.label,
    this.subtitle,
    this.glyph,
    this.onPressed,
    this.danger = false,
    this.checked,
    this.section,
    this.subItems = const [],
  });

  final String label;
  final String? subtitle;
  final Glyph? glyph;
  final VoidCallback? onPressed;
  final bool danger;
  final bool? checked;
  final CommonPopupMenuSection? section;
  final List<CommonPopupMenuItem> subItems;
}

/// 弹出菜单数据描述容器，供 [CommonPopupBox.popupBuilder] 返回。
class CommonPopupMenu extends StatelessWidget {
  const CommonPopupMenu({super.key, required this.items, this.maxVisibleItems});

  final List<CommonPopupMenuItem> items;
  final int? maxVisibleItems;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// 统一的液态玻璃弹出菜单宿主，直接复用纯 MIT 的 [upstream.GlassMenu]。
///
/// - 保留从触发按钮展开、滑选、多级子菜单与收回衔接；
/// - 开启液态玻璃时渲染半透明液态玻璃菜单，关闭时降级为干净的纯色圆角菜单；
/// - 联动系统返回栈（[LocalHistoryEntry]）与减少动态效果设置。
class CommonPopupBox extends StatelessWidget {
  const CommonPopupBox({
    super.key,
    required this.targetBuilder,
    required this.popupBuilder,
    this.menuListenable,
    this.enabled = true,
    this.placement = PopupPlacement.overAnchorEnd,
  });

  final Widget Function(PopupOpen open) targetBuilder;
  final CommonPopupMenu Function(BuildContext) popupBuilder;
  final Listenable? menuListenable;
  final bool enabled;
  final PopupPlacement placement;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return targetBuilder(() {});
    Widget buildHost(BuildContext context) => _GlassPopupHost(
      targetBuilder: targetBuilder,
      menu: popupBuilder(context),
      placement: placement,
    );
    final listenable = menuListenable;
    if (listenable == null) return buildHost(context);
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) => buildHost(context),
    );
  }
}

class _GlassPopupHost extends StatefulWidget {
  const _GlassPopupHost({
    required this.targetBuilder,
    required this.menu,
    required this.placement,
  });

  final Widget Function(PopupOpen) targetBuilder;
  final CommonPopupMenu menu;
  final PopupPlacement placement;

  @override
  State<_GlassPopupHost> createState() => _GlassPopupHostState();
}

class _GlassPopupHostState extends State<_GlassPopupHost> {
  final _controller = upstream.GlassMenuController();
  LocalHistoryEntry? _historyEntry;

  void _attachHistory() {
    final route = ModalRoute.of(context);
    if (_historyEntry != null || route == null) return;
    final entry = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        if (_historyEntry != null) {
          _historyEntry = null;
          _controller.dismissLevel();
        }
      },
    );
    _historyEntry = entry;
    route.addLocalHistoryEntry(entry);
  }

  void _detachHistory() {
    final entry = _historyEntry;
    _historyEntry = null;
    entry?.remove();
  }

  Widget _edgeIcon(IconData glyph, double size, AlignmentGeometry alignment) =>
      SizedBox(
        width: size - 8,
        height: size,
        child: OverflowBox(
          alignment: alignment,
          minWidth: size,
          maxWidth: size,
          child: Icon(glyph, size: size),
        ),
      );

  double _computeMenuWidth(
    BuildContext context,
    List<CommonPopupMenuItem> items,
    TextStyle title,
    TextStyle subtitle,
  ) {
    double width = _menuMinWidth;
    for (final item in items) {
      final hasTrailing = item.checked == true || item.subItems.isNotEmpty;
      final textWidth = math.max(
        textWidthOf(context, item.label, title),
        item.subtitle == null
            ? 0.0
            : textWidthOf(context, item.subtitle!, subtitle),
      );
      final paddedInsets =
          2 * _cardInset +
          (hasTrailing ? _itemArrowPadding : _itemPadding).horizontal;
      final content =
          textWidth +
          (item.glyph == null ? 0 : _itemIconSize + 12) +
          (hasTrailing ? _submenuArrowSize + 8 : 0);
      final nativeInsets =
          56.0 - (item.glyph == null ? 0 : 8) - (hasTrailing ? 16 : 0);
      width = math.max(width, math.max(paddedInsets, nativeInsets) + content);
      if (item.section?.title case final heading?) {
        width = math.max(
          width,
          2 * _cardInset +
              _itemPadding.horizontal +
              textWidthOf(context, heading, subtitle),
        );
      }
    }
    return width.ceilToDouble().clamp(_menuMinWidth, _menuMaxWidth);
  }

  List<Widget> _buildMenuItems(
    List<CommonPopupMenuItem> items,
    double rowHeight,
    TextStyle titleStyle,
    TextStyle subtitleStyle,
  ) => [
    for (final item in items) ...[
      if (item.section != null && item != items.first)
        const modern.GlassMenuDivider(height: _dividerHeight - 4),
      if (item.section?.title case final title?)
        modern.GlassMenuLabel(title: title),
      modern.GlassMenuItem(
        title: item.label,
        enablePressScale: !context.reduceMotion,
        subtitle: item.subtitle,
        titleStyle: titleStyle.copyWith(
          color: item.danger
              ? context.colorScheme.error
              : context.colorScheme.onSurface,
        ),
        subtitleStyle: subtitleStyle.copyWith(
          color: context.colorScheme.onSurfaceVariant,
        ),
        height:
            rowHeight -
            2 +
            (item.subtitle == null
                ? 0
                : MediaQuery.textScalerOf(context)
                          .scale(AppTextStyle.footnote.leading) +
                      2),
        icon: item.glyph == null
            ? null
            : _edgeIcon(
                item.glyph!,
                _itemIconSize,
                AlignmentDirectional.centerEnd,
              ),
        isDestructive: item.danger,
        semanticsSelected: item.checked,
        trailing: item.checked == true || item.subItems.isNotEmpty
            ? _edgeIcon(
                item.subItems.isNotEmpty
                    ? Icons.chevron_right_rounded
                    : Icons.check,
                _submenuArrowSize,
                AlignmentDirectional.centerStart,
              )
            : null,
        enabled: item.onPressed != null || item.subItems.isNotEmpty,
        onTap: item.onPressed ?? () {},
        submenu: item.subItems.isEmpty
            ? null
            : _buildMenuItems(
                item.subItems,
                rowHeight,
                titleStyle,
                subtitleStyle,
              ),
      ),
    ],
  ];

  upstream.GlassMenuAlignment? _resolveAlignment() =>
      switch (widget.placement) {
        PopupPlacement.overAnchorEnd => null,
        PopupPlacement.overAnchorStart => upstream.GlassMenuAlignment.topLeft,
        PopupPlacement.belowPoint => upstream.GlassMenuAlignment.topCenter,
      };

  @override
  void dispose() {
    _detachHistory();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final glass = LiquidGlassScope.of(context);
    final screen = MediaQuery.of(context);
    final base = DefaultTextStyle.of(context).style;
    final title = base.merge(AppTextStyle.subheadline.of(context));
    final subtitle = base.merge(AppTextStyle.footnote.of(context));
    final rowHeight =
        _itemPadding.vertical +
        screen.textScaler.scale(AppTextStyle.subheadline.leading);
    final width = _computeMenuWidth(
      context,
      widget.menu.items,
      title,
      subtitle,
    );
    final maxWidth = math.max(
      1.0,
      screen.size.width - screen.padding.horizontal - 2 * _screenMargin,
    );
    final maxHeight = math.max(
      1.0,
      math.min(
        screen.size.height -
            screen.padding.vertical -
            screen.viewInsets.bottom -
            24,
        2 * _cardInset +
            ((widget.menu.maxVisibleItems ?? _defaultMaxVisibleItems) + 0.5) *
                rowHeight,
      ),
    );

    return upstream.GlassMenu(
      openSpring: menuOpenSpring,
      closeSpring: menuCloseSpring,
      reducedSpring: menuReducedSpring,
      controller: _controller,
      menuAlignment: _resolveAlignment(),
      triggerBuilder: (_, toggle) => widget.targetBuilder(toggle),
      enableContinuousSwipe: Scrollable.maybeOf(context) == null,
      menuSemanticLabel: MaterialLocalizations.of(context).popupMenuLabel,
      autoAdjustToScreen: true,
      menuWidth: math.min(width, maxWidth),
      maxStackHeight: maxHeight,
      opaqueColor: glass
          ? null
          : SurfaceLevel.floatingOf(scheme).colorOf(scheme),
      border: BorderSide(
        color: glass
            ? scheme.onSurface.withValues(alpha: dark ? 0.36 : 0.24)
            : scheme.outlineVariant.withValues(alpha: dark ? 0.45 : 0.65),
        width: glass ? 0.9 : 0.8,
      ),
      settings: LiquidGlassScope.menuStyleOf(context).modernSettings,
      // Impeller 下启用完整 premium 折射与水滴融合；Skia/Web 下使用 minimal，
      // 避免 OverlayPortal 每次开合异步新建/销毁 Web 着色器引起首尾帧闪烁与掉帧。
      quality:
          glass &&
              LiquidGlassScope.modernQualityOf(context) ==
                  modern.GlassQuality.premium
          ? modern.GlassQuality.premium
          : modern.GlassQuality.minimal,
      morphSpeed: screen.disableAnimations
          ? modern.MorphSpeed.instant
          : modern.MorphSpeed.normal,
      menuBorderRadius: _cardRadius,
      itemBorderRadius: _itemRadius,
      items: _buildMenuItems(
        widget.menu.items,
        rowHeight,
        AppTextStyle.subheadline.of(context),
        AppTextStyle.footnote.of(context),
      ),
      onLevelChanged: (_, _) => _attachHistory(),
      onClose: _detachHistory,
    );
  }
}

/// 选项值切换时的平滑宽度伸缩与柔和淡换文字组件。
class PopupValueText extends StatelessWidget {
  const PopupValueText(
    this.text, {
    super.key,
    this.alignment = AlignmentDirectional.center,
  });

  static const _blurPeak = 3.5;

  final String text;
  final AlignmentGeometry alignment;

  static Widget _blurFade(Widget child, Animation<double> animation) =>
      FadeTransition(
        opacity: animation,
        child: AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (_, child) {
            final sigma = _blurPeak * (1.0 - animation.value);
            return ImageFiltered(
              enabled: sigma > 0.05,
              imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
              child: child,
            );
          },
        ),
      );

  static Widget _plainFade(Widget child, Animation<double> animation) =>
      FadeTransition(opacity: animation, child: child);

  @override
  Widget build(BuildContext context) {
    final reduceMotion = context.reduceMotion;
    final duration = context.motionDuration(const Duration(milliseconds: 260));
    final label = Text(
      text,
      key: ValueKey(text),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (duration == Duration.zero) {
      return Align(
        alignment: alignment,
        widthFactor: 1,
        heightFactor: 1,
        child: label,
      );
    }
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeOutCubic,
      alignment: alignment,
      clipBehavior: Clip.none,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: reduceMotion
            ? Curves.easeOutCubic
            : const Interval(0.25, 1.0, curve: Curves.easeOutCubic),
        switchOutCurve: reduceMotion
            ? Curves.easeInCubic
            : const Interval(0.55, 1.0, curve: Curves.easeInCubic),
        transitionBuilder: reduceMotion ? _plainFade : _blurFade,
        layoutBuilder: (current, previous) => Stack(
          alignment: alignment,
          clipBehavior: Clip.none,
          children: [
            for (final child in previous)
              SizedOverflowBox(
                size: Size.zero,
                alignment: alignment,
                child: child,
              ),
            ?current,
          ],
        ),
        child: label,
      ),
    );
  }
}
