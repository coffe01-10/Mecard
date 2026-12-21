import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;

import 'compat.dart';
import 'haptics.dart';
import 'liquid_glass.dart';
import 'motion.dart';
import 'navigation_dock.dart' show ElasticPress;

/// 全应用统一的输入框与可选文本液态玻璃功能单构造器。
Widget glassTextContextMenuBuilder(
  BuildContext context,
  EditableTextState editableTextState,
) => GlassTextContextMenu.editableText(editableTextState: editableTextState);

/// 文本选择功能单中的单个操作项。
@immutable
class GlassTextContextMenuItem {
  const GlassTextContextMenuItem({
    required this.label,
    required this.onPressed,
    this.icon,
    this.type,
    this.isDestructive = false,
    this.semanticLabel,
  });

  /// 从 Flutter 标准 [ContextMenuButtonItem] 转换为统一中文化与图标化的功能项。
  factory GlassTextContextMenuItem.fromButtonItem(ContextMenuButtonItem item) {
    final explicit = item.label?.trim();
    final label = (explicit != null && explicit.isNotEmpty)
        ? explicit
        : _defaultLabelForType(item.type);
    return GlassTextContextMenuItem(
      label: label,
      onPressed: item.onPressed,
      icon: _defaultIconForType(item.type),
      type: item.type,
      isDestructive: item.type == ContextMenuButtonType.delete,
    );
  }

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final ContextMenuButtonType? type;
  final bool isDestructive;
  final String? semanticLabel;

  bool get isInteractive => onPressed != null;

  static String _defaultLabelForType(ContextMenuButtonType type) =>
      switch (type) {
        ContextMenuButtonType.cut => '剪切',
        ContextMenuButtonType.copy => '复制',
        ContextMenuButtonType.paste => '粘贴',
        ContextMenuButtonType.selectAll => '全选',
        ContextMenuButtonType.delete => '删除',
        ContextMenuButtonType.lookUp => '查询',
        ContextMenuButtonType.searchWeb => '搜索',
        ContextMenuButtonType.share => '分享',
        ContextMenuButtonType.liveTextInput => '扫描文本',
        ContextMenuButtonType.custom => '',
      };

  static IconData? _defaultIconForType(ContextMenuButtonType type) =>
      switch (type) {
        ContextMenuButtonType.cut => Icons.content_cut_rounded,
        ContextMenuButtonType.copy => Icons.content_copy_rounded,
        ContextMenuButtonType.paste => Icons.content_paste_rounded,
        ContextMenuButtonType.selectAll => Icons.select_all_rounded,
        ContextMenuButtonType.delete => Icons.delete_outline_rounded,
        ContextMenuButtonType.lookUp => Icons.menu_book_outlined,
        ContextMenuButtonType.searchWeb => Icons.search_rounded,
        ContextMenuButtonType.share => Icons.share_outlined,
        ContextMenuButtonType.liveTextInput => Icons.document_scanner_outlined,
        ContextMenuButtonType.custom => null,
      };
}

/// 符合当前应用主题（浅色/深色/纯黑/动态取色/全局玻璃材质）的液态玻璃文本选择功能单。
///
/// - 默认呈现紧凑悬浮胶囊，支持手指横向滑动切换并松手触发；
/// - 按钮过多或窄屏/大字号放不下时，点击末尾箭头在原玻璃表面上展开为竖向菜单；
/// - 严格跟随 `LiquidGlassScope`（经典液态玻璃 / 新版玻璃组件 / 关闭降级实体浮层）、
///   `AppHapticsScope`（适度触感反馈）与系统/应用减少动态效果设置。
class GlassTextContextMenu extends StatefulWidget {
  const GlassTextContextMenu({
    super.key,
    required this.anchors,
    required List<GlassTextContextMenuItem> this.items,
    this.maxPillWidth = 356,
    this.expandedMenuWidth = 236,
    this.verticalGapAbove = 12,
    this.verticalGapBelow = 22,
    this.edgePadding = 12,
    this.semanticLabel = '文本编辑菜单',
  }) : buttonItems = null,
       extraItems = const [];

  const GlassTextContextMenu.buttonItems({
    super.key,
    required this.anchors,
    required List<ContextMenuButtonItem> this.buttonItems,
    this.extraItems = const [],
    this.maxPillWidth = 356,
    this.expandedMenuWidth = 236,
    this.verticalGapAbove = 12,
    this.verticalGapBelow = 22,
    this.edgePadding = 12,
    this.semanticLabel = '文本编辑菜单',
  }) : items = null;

  GlassTextContextMenu.editableText({
    super.key,
    required EditableTextState editableTextState,
    this.extraItems = const [],
    this.maxPillWidth = 356,
    this.expandedMenuWidth = 236,
    this.verticalGapAbove = 12,
    this.verticalGapBelow = 22,
    this.edgePadding = 12,
    this.semanticLabel = '文本编辑菜单',
  }) : anchors = editableTextState.contextMenuAnchors,
       items = null,
       buttonItems = editableTextState.contextMenuButtonItems;

  final TextSelectionToolbarAnchors anchors;
  final List<GlassTextContextMenuItem>? items;
  final List<ContextMenuButtonItem>? buttonItems;
  final List<GlassTextContextMenuItem> extraItems;
  final double maxPillWidth;
  final double expandedMenuWidth;
  final double verticalGapAbove;
  final double verticalGapBelow;
  final double edgePadding;
  final String semanticLabel;

  @override
  State<GlassTextContextMenu> createState() => _GlassTextContextMenuState();
}

class _GlassTextContextMenuState extends State<GlassTextContextMenu>
    with TickerProviderStateMixin {
  static const _openDuration = Duration(milliseconds: 260);
  static const _reducedOpenDuration = Duration(milliseconds: 110);
  static const _expandDuration = Duration(milliseconds: 300);
  static const _reducedExpandDuration = Duration(milliseconds: 130);

  static const _pillOuterInset = 4.0;
  static const _itemHorizontalPadding = 14.0;
  static const _minItemWidth = 44.0;
  static const _chevronSlotWidth = 40.0;
  static const _chevronButtonSize = 32.0;
  static const _dividerWidth = 1.0;
  static const _expandedCornerRadius = 24.0;
  static const _verticalMenuPadding = 6.0;

  static final _openSpring = SpringCurve(
    SpringDescription.withDampingRatio(mass: 1, stiffness: 460, ratio: 0.84),
    seconds: _openDuration.inMicroseconds / Duration.microsecondsPerSecond,
  );
  static final _expandSpring = SpringCurve(
    SpringDescription.withDurationAndBounce(
      duration: const Duration(milliseconds: 280),
      bounce: 0.08,
    ),
    seconds: _expandDuration.inMicroseconds / Duration.microsecondsPerSecond,
  );

  late final AnimationController _openController = AnimationController(
    vsync: this,
    duration: _openDuration,
  );
  late final AnimationController _expandController = AnimationController(
    vsync: this,
    duration: _expandDuration,
  );

  bool _openedOnce = false;
  bool _expanded = false;
  int? _scrubSlot;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = context.reduceMotion;
    _openController.duration = reduced ? _reducedOpenDuration : _openDuration;
    _expandController.duration = reduced
        ? _reducedExpandDuration
        : _expandDuration;
    if (!_openedOnce) {
      _openedOnce = true;
      AppHaptics.selection(context);
      _openController.forward();
    }
  }

  @override
  void dispose() {
    _openController.dispose();
    _expandController.dispose();
    super.dispose();
  }

  List<GlassTextContextMenuItem> _resolveItems() {
    if (widget.items != null) {
      return [
        for (final item in widget.items!)
          if (item.label.isNotEmpty) item,
      ];
    }
    final raw = widget.buttonItems ?? const <ContextMenuButtonItem>[];
    final items = <GlassTextContextMenuItem>[];
    for (final button in raw) {
      final mapped = GlassTextContextMenuItem.fromButtonItem(button);
      if (mapped.label.isNotEmpty) items.add(mapped);
    }
    for (final extra in widget.extraItems) {
      if (extra.label.isNotEmpty) items.add(extra);
    }
    return items;
  }

  void _setExpanded(bool next) {
    if (_expanded == next) return;
    AppHaptics.selection(context);
    setState(() {
      _expanded = next;
      _scrubSlot = null;
    });
    if (next) {
      _expandController.forward();
    } else {
      _expandController.reverse();
    }
  }

  void _invoke(GlassTextContextMenuItem item) {
    if (!item.isInteractive) return;
    if (item.isDestructive) {
      AppHaptics.light(context);
    } else {
      AppHaptics.selection(context);
    }
    item.onPressed?.call();
  }

  List<double> _measureWidths(
    BuildContext context,
    List<GlassTextContextMenuItem> items,
    TextStyle labelStyle,
    double maxItemWidth,
  ) {
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(labelStyle);
    return [
      for (final item in items)
        () {
          final painter = TextPainter(
            text: TextSpan(text: item.label, style: effectiveStyle),
            maxLines: 1,
            textDirection: direction,
            textScaler: scaler,
          )..layout(maxWidth: maxItemWidth);
          final width =
              painter.width.ceilToDouble() + _itemHorizontalPadding * 2 + 2;
          painter.dispose();
          return width.clamp(_minItemWidth, maxItemWidth);
        }(),
    ];
  }

  ({List<int> visibleIndices, double pillWidth, bool hasOverflow}) _planPill({
    required List<GlassTextContextMenuItem> items,
    required List<double> widths,
    required double maxPillWidth,
  }) {
    final totalAll =
        _pillOuterInset * 2 +
        widths.fold<double>(0, (sum, w) => sum + w) +
        math.max(0, items.length - 1) * _dividerWidth;
    if (totalAll <= maxPillWidth || items.length <= 1) {
      return (
        visibleIndices: [for (var i = 0; i < items.length; i++) i],
        pillWidth: math.min(totalAll, maxPillWidth),
        hasOverflow: false,
      );
    }
    final budget = math.max(
      _minItemWidth,
      maxPillWidth - _pillOuterInset - _chevronSlotWidth,
    );
    final visible = <int>[];
    var used = 0.0;
    for (var i = 0; i < items.length; i++) {
      final divider = visible.isEmpty ? 0.0 : _dividerWidth;
      if (visible.isEmpty || used + divider + widths[i] <= budget) {
        visible.add(i);
        used += divider + widths[i];
      } else {
        break;
      }
    }
    return (
      visibleIndices: visible,
      pillWidth: math.min(
        maxPillWidth,
        _pillOuterInset + used + _chevronSlotWidth,
      ),
      hasOverflow: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _resolveItems();
    if (items.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final reduced = context.reduceMotion;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final mediaSize = MediaQuery.sizeOf(context);
    final mediaPadding = MediaQuery.paddingOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final scaler = MediaQuery.textScalerOf(context);

    final pillHeight = math
        .max(44.0, scaler.scale(14) * 1.35 + 22)
        .clamp(44.0, 62.0);
    final pillRadius = pillHeight / 2;
    final rowHeight = math
        .max(44.0, scaler.scale(15) * 1.35 + 20)
        .clamp(44.0, 62.0);

    final safeHorizontal = mediaPadding.left + mediaPadding.right;
    final availableWidth = math.max(
      _minItemWidth * 2,
      mediaSize.width - safeHorizontal - widget.edgePadding * 2,
    );
    final maxPillWidth = math.min(widget.maxPillWidth, availableWidth);
    final menuWidth = math.min(widget.expandedMenuWidth, availableWidth);

    final topLimit = mediaPadding.top + widget.edgePadding;
    final bottomLimit =
        mediaSize.height -
        math.max(mediaPadding.bottom, viewInsets.bottom) -
        widget.edgePadding;
    final maxMenuHeight = math.max(pillHeight, bottomLimit - topLimit);

    final labelColor = scheme.onSurface;
    final destructiveColor = scheme.error;
    final dividerColor = scheme.onSurface.withValues(alpha: dark ? .14 : .10);
    final highlightColor = Color.alphaBlend(
      scheme.primary.withValues(alpha: dark ? .14 : .09),
      scheme.onSurface.withValues(alpha: dark ? .12 : .06),
    );
    final chevronFillColor = scheme.onSurface.withValues(
      alpha: dark ? .11 : .06,
    );

    final pillLabelStyle = (theme.textTheme.labelLarge ?? const TextStyle())
        .copyWith(
          fontSize: 14,
          height: 1.25,
          fontWeight: FontWeight.w500,
          color: labelColor,
          decoration: TextDecoration.none,
        );

    final maxItemWidth = math.max(
      _minItemWidth,
      maxPillWidth - _chevronSlotWidth - _pillOuterInset,
    );
    final itemWidths = _measureWidths(
      context,
      items,
      pillLabelStyle,
      maxItemWidth,
    );
    final plan = _planPill(
      items: items,
      widths: itemWidths,
      maxPillWidth: maxPillWidth,
    );

    // 如果项目变化后已不再溢出，自动回到胶囊形态。
    if (!plan.hasOverflow && _expanded) {
      _expanded = false;
      _expandController.value = 0;
    }

    // 竖向菜单高度：包含顶部返回胶囊行 + 全部项目。
    final expandedHeight =
        (_verticalMenuPadding * 2 + (items.length + 1) * rowHeight).clamp(
          pillHeight,
          maxMenuHeight,
        );

    final pillContent = _buildPillContent(
      items: items,
      itemWidths: itemWidths,
      visibleIndices: plan.visibleIndices,
      pillWidth: plan.pillWidth,
      pillHeight: pillHeight,
      hasOverflow: plan.hasOverflow,
      labelStyle: pillLabelStyle,
      labelColor: labelColor,
      destructiveColor: destructiveColor,
      dividerColor: dividerColor,
      highlightColor: highlightColor,
      chevronFillColor: chevronFillColor,
      isRtl: isRtl,
      reduced: reduced,
    );

    final verticalContent = _buildExpandedContent(
      items: items,
      rowHeight: rowHeight,
      labelColor: labelColor,
      secondaryColor: scheme.onSurfaceVariant,
      destructiveColor: destructiveColor,
      dividerColor: dividerColor,
      highlightColor: highlightColor,
      isRtl: isRtl,
      reduced: reduced,
    );

    final openCurve = reduced ? Curves.easeOutCubic : _openSpring;
    final expandCurve = reduced ? Curves.easeOutCubic : _expandSpring;

    return CallbackShortcuts(
      bindings: {
        if (_expanded)
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _setExpanded(false),
      },
      child: AnimatedBuilder(
        animation: Listenable.merge([_openController, _expandController]),
        builder: (context, _) {
          final openT = openCurve.transform(_openController.value);
          final expandT = expandCurve
              .transform(_expandController.value)
              .clamp(0.0, 1.0);

          final width = lerpDouble(plan.pillWidth, menuWidth, expandT)!;
          final height = lerpDouble(pillHeight, expandedHeight, expandT)!;
          final radius = lerpDouble(
            pillRadius,
            _expandedCornerRadius,
            expandT,
          )!;
          final scale = reduced
              ? 1.0
              : lerpDouble(0.88, 1.0, openT)!.clamp(0.6, 1.08);

          final Widget body;
          if (expandT <= 0.001) {
            body = pillContent;
          } else if (expandT >= 0.999) {
            body = verticalContent;
          } else {
            final pillOpacity = (1.0 - expandT * 2.0).clamp(0.0, 1.0);
            final menuOpacity = ((expandT - 0.32) / 0.68).clamp(0.0, 1.0);
            final morphAlignment = isRtl
                ? Alignment.topLeft
                : Alignment.topRight;
            body = Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.hardEdge,
              children: [
                if (pillOpacity > 0)
                  Opacity(
                    opacity: pillOpacity,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: morphAlignment,
                        minWidth: plan.pillWidth,
                        maxWidth: plan.pillWidth,
                        minHeight: pillHeight,
                        maxHeight: pillHeight,
                        child: pillContent,
                      ),
                    ),
                  ),
                if (menuOpacity > 0)
                  Opacity(
                    opacity: menuOpacity,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: morphAlignment,
                        minWidth: menuWidth,
                        maxWidth: menuWidth,
                        minHeight: 0,
                        maxHeight: expandedHeight,
                        child: verticalContent,
                      ),
                    ),
                  ),
              ],
            );
          }

          final surface = SizedBox(
            width: width,
            height: height,
            child: _TextContextMenuGlassSurface(radius: radius, child: body),
          );

          final interactiveSurface = LiquidGlassScope.of(context) && !reduced
              ? ElasticPress(
                  enabled: true,
                  pullPastEdges: true,
                  maxGrowth: 3.5,
                  maxPull: 2.5,
                  child: surface,
                )
              : surface;

          return CustomSingleChildLayout(
            delegate: _TextContextMenuLayoutDelegate(
              anchors: widget.anchors,
              topLimit: topLimit,
              bottomLimit: bottomLimit,
              leftLimit: mediaPadding.left + widget.edgePadding,
              rightLimit:
                  mediaSize.width - mediaPadding.right - widget.edgePadding,
              edgePadding: widget.edgePadding,
              verticalGapAbove: widget.verticalGapAbove,
              verticalGapBelow: widget.verticalGapBelow,
              pillWidth: plan.pillWidth,
              expandT: expandT,
              isRtl: isRtl,
            ),
            child: TextFieldTapRegion(
              child: Semantics(
                container: true,
                explicitChildNodes: true,
                label: widget.semanticLabel,
                child: LiquidGlassFade(
                  opacity: _openController,
                  child: Transform.scale(
                    scale: scale,
                    child: KeyedSubtree(
                      key: const ValueKey('glass-text-context-menu'),
                      child: interactiveSurface,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPillContent({
    required List<GlassTextContextMenuItem> items,
    required List<double> itemWidths,
    required List<int> visibleIndices,
    required double pillWidth,
    required double pillHeight,
    required bool hasOverflow,
    required TextStyle labelStyle,
    required Color labelColor,
    required Color destructiveColor,
    required Color dividerColor,
    required Color highlightColor,
    required Color chevronFillColor,
    required bool isRtl,
    required bool reduced,
  }) {
    final slots =
        <({double width, bool enabled, bool isChevron, VoidCallback onTap})>[
          for (final index in visibleIndices)
            (
              width: itemWidths[index],
              enabled: items[index].isInteractive,
              isChevron: false,
              onTap: () => _invoke(items[index]),
            ),
          if (hasOverflow)
            (
              width: _chevronSlotWidth,
              enabled: true,
              isChevron: true,
              onTap: () => _setExpanded(true),
            ),
        ];

    const leadingInset = _pillOuterInset;
    final trailingInset = hasOverflow ? 0.0 : _pillOuterInset;
    final dividerTotal = math.max(0, visibleIndices.length - 1) * _dividerWidth;
    final rawSlotsWidth = slots.fold<double>(0, (sum, s) => sum + s.width);
    final availableForSlots = math.max(
      1.0,
      pillWidth - leadingInset - trailingInset - dividerTotal,
    );
    final widthScale = rawSlotsWidth > availableForSlots
        ? availableForSlots / rawSlotsWidth
        : 1.0;

    final slotRects = <({double left, double width})>[];
    var cursor = leadingInset;
    for (var i = 0; i < slots.length; i++) {
      final hasLeadingDivider = i > 0 && !slots[i].isChevron;
      if (hasLeadingDivider) cursor += _dividerWidth;
      final w = slots[i].width * widthScale;
      final visualLeft = isRtl ? math.max(0.0, pillWidth - cursor - w) : cursor;
      slotRects.add((left: visualLeft, width: w));
      cursor += w;
    }

    final suppressButtonHighlight = _scrubSlot != null;
    final children = <Widget>[const SizedBox(width: leadingInset)];
    for (var i = 0; i < visibleIndices.length; i++) {
      if (i > 0) {
        children.add(
          Container(width: _dividerWidth, height: 18, color: dividerColor),
        );
      }
      final item = items[visibleIndices[i]];
      final w = slots[i].width * widthScale;
      children.add(
        SizedBox(
          width: w,
          height: pillHeight,
          child: _PillActionButton(
            item: item,
            labelStyle: item.isDestructive
                ? labelStyle.copyWith(color: destructiveColor)
                : labelStyle,
            highlightColor: highlightColor,
            suppressHighlight: suppressButtonHighlight,
            reduced: reduced,
            onTap: () => _invoke(item),
          ),
        ),
      );
    }

    if (hasOverflow) {
      final w = slots.last.width * widthScale;
      children.add(
        SizedBox(
          width: w,
          height: pillHeight,
          child: _OverflowChevronButton(
            icon: isRtl
                ? Icons.chevron_left_rounded
                : Icons.chevron_right_rounded,
            color: labelColor,
            fillColor: chevronFillColor,
            highlightColor: highlightColor,
            semanticLabel: '更多文本操作',
            suppressHighlight: suppressButtonHighlight,
            reduced: reduced,
            onTap: () => _setExpanded(true),
          ),
        ),
      );
    } else {
      children.add(SizedBox(width: trailingInset));
    }

    int? hitSlot(Offset local) {
      if (local.dy < -24 ||
          local.dy > pillHeight + 24 ||
          local.dx < 0 ||
          local.dx > pillWidth) {
        return null;
      }
      for (var i = 0; i < slotRects.length; i++) {
        final r = slotRects[i];
        if (local.dx >= r.left &&
            local.dx <= r.left + r.width + _dividerWidth) {
          return slots[i].enabled ? i : null;
        }
      }
      return null;
    }

    void updateScrub(Offset local) {
      final next = hitSlot(local);
      if (next == _scrubSlot) return;
      if (next != null) AppHaptics.selection(context);
      setState(() => _scrubSlot = next);
    }

    final activeScrub = _scrubSlot != null && _scrubSlot! < slotRects.length
        ? slotRects[_scrubSlot!]
        : null;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (d) => updateScrub(d.localPosition),
      onHorizontalDragUpdate: (d) => updateScrub(d.localPosition),
      onHorizontalDragCancel: () {
        if (_scrubSlot != null) setState(() => _scrubSlot = null);
      },
      onHorizontalDragEnd: (_) {
        final idx = _scrubSlot;
        if (idx != null) setState(() => _scrubSlot = null);
        if (idx != null && idx < slots.length && slots[idx].enabled) {
          slots[idx].onTap();
        }
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (activeScrub != null)
            AnimatedPositioned(
              duration: reduced
                  ? Duration.zero
                  : const Duration(milliseconds: 110),
              curve: Curves.easeOutCubic,
              left: activeScrub.left + 3,
              width: math.max(0, activeScrub.width - 6),
              top: 3,
              bottom: 3,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: highlightColor,
                    borderRadius: BorderRadius.circular(pillHeight / 2 - 3),
                  ),
                ),
              ),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: children,
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedContent({
    required List<GlassTextContextMenuItem> items,
    required double rowHeight,
    required Color labelColor,
    required Color secondaryColor,
    required Color destructiveColor,
    required Color dividerColor,
    required Color highlightColor,
    required bool isRtl,
    required bool reduced,
  }) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(_verticalMenuPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _InteractiveMenuCell(
            enabled: true,
            semanticLabel: '收起更多操作',
            reduced: reduced,
            onTap: () => _setExpanded(false),
            builder: (context, highlighted) => Container(
              height: rowHeight,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: highlighted ? highlightColor : null,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  Icon(
                    isRtl
                        ? Icons.chevron_right_rounded
                        : Icons.chevron_left_rounded,
                    size: 18,
                    color: secondaryColor,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '返回',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: secondaryColor,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Divider(height: 1, thickness: 1, color: dividerColor),
          ),
          for (final item in items)
            _ExpandedMenuRow(
              item: item,
              rowHeight: rowHeight,
              labelColor: labelColor,
              destructiveColor: destructiveColor,
              highlightColor: highlightColor,
              reduced: reduced,
              onTap: () => _invoke(item),
            ),
        ],
      ),
    );
  }
}

/// 严格对齐 Mecard 主题与三种液态玻璃模式（经典着色器 / 新版组件 / 关闭实体浮层）的菜单表面。
class _TextContextMenuGlassSurface extends StatelessWidget {
  const _TextContextMenuGlassSurface({
    required this.radius,
    required this.child,
  });

  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final glass = LiquidGlassScope.of(context);
    final shape = AppShape.all(radius);

    final content = Material(
      color: glass
          ? Colors.transparent
          : SurfaceLevel.floatingOf(scheme).colorOf(scheme),
      surfaceTintColor: Colors.transparent,
      textStyle: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: scheme.onSurface, decoration: TextDecoration.none),
      shape: glass
          ? shape
          : RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(radius),
              side: BorderSide(
                color: scheme.outlineVariant.withValues(
                  alpha: dark ? .36 : .55,
                ),
                width: 0.8,
              ),
            ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );

    if (!glass) {
      return DecoratedBox(
        decoration: ShapeDecoration(shape: shape, shadows: menuShadows(scheme)),
        child: content,
      );
    }

    if (LiquidGlassScope.modernOf(context)) {
      final quality = LiquidGlassScope.modernQualityOf(context);
      return modern.AdaptiveGlass(
        shape: modern.LiquidRoundedSuperellipse(borderRadius: radius),
        settings: LiquidGlassScope.menuStyleOf(context).modernSettings,
        quality: quality == modern.GlassQuality.premium
            ? modern.GlassQuality.premium
            : modern.GlassQuality.minimal,
        useOwnLayer: true,
        child: content,
      );
    }

    return _ClassicMenuGlass(
      radius: radius,
      style: LiquidGlassScope.menuStyleOf(context),
      rim: LiquidGlassRim.menu(scheme),
      shadows: menuShadows(scheme),
      child: content,
    );
  }
}

class _ClassicMenuGlass extends SingleChildRenderObjectWidget {
  const _ClassicMenuGlass({
    required this.radius,
    required this.style,
    required this.rim,
    required this.shadows,
    required super.child,
  });

  final double radius;
  final LiquidGlassStyle style;
  final LiquidGlassRim rim;
  final List<BoxShadow> shadows;

  @override
  _RenderClassicMenuGlass createRenderObject(BuildContext context) =>
      _RenderClassicMenuGlass(radius, style, rim, shadows);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderClassicMenuGlass renderObject,
  ) {
    renderObject
      ..radius = radius
      ..style = style
      ..rim = rim
      ..shadows = shadows;
  }
}

class _RenderClassicMenuGlass extends RenderProxyBox {
  _RenderClassicMenuGlass(this._radius, this._style, this._rim, this._shadows);

  late final _pane = LiquidGlassPane(markNeedsPaint);

  double _radius;
  set radius(double value) {
    if (value == _radius) return;
    _radius = value;
    markNeedsPaint();
  }

  LiquidGlassStyle _style;
  set style(LiquidGlassStyle value) {
    if (value == _style) return;
    _style = value;
    markNeedsPaint();
  }

  LiquidGlassRim _rim;
  set rim(LiquidGlassRim value) {
    if (value == _rim) return;
    _rim = value;
    markNeedsPaint();
  }

  List<BoxShadow> _shadows;
  set shadows(List<BoxShadow> value) {
    if (listEquals(value, _shadows)) return;
    _shadows = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void dispose() {
    _pane.dispose();
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) {
      _pane.clear();
      return;
    }
    final rect = offset & size;
    final effectiveRadius = math.min(_radius, size.shortestSide / 2);
    _pane.paint(
      context,
      rect,
      shape: LiquidGlassCorners.circular(effectiveRadius),
      style: _style,
      shadows: _shadows,
      rim: _rim,
    );
    _rim.paintLine(context.canvas, rect, effectiveRadius);
    super.paint(context, offset);
  }
}

class _TextContextMenuLayoutDelegate extends SingleChildLayoutDelegate {
  const _TextContextMenuLayoutDelegate({
    required this.anchors,
    required this.topLimit,
    required this.bottomLimit,
    required this.leftLimit,
    required this.rightLimit,
    required this.edgePadding,
    required this.verticalGapAbove,
    required this.verticalGapBelow,
    required this.pillWidth,
    required this.expandT,
    required this.isRtl,
  });

  final TextSelectionToolbarAnchors anchors;
  final double topLimit;
  final double bottomLimit;
  final double leftLimit;
  final double rightLimit;
  final double edgePadding;
  final double verticalGapAbove;
  final double verticalGapBelow;
  final double pillWidth;
  final double expandT;
  final bool isRtl;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final effectiveBottom = math.min(bottomLimit, size.height - edgePadding);
    final effectiveRight = math.min(rightLimit, size.width - edgePadding);
    final primary = anchors.primaryAnchor;
    final secondary = anchors.secondaryAnchor ?? primary;

    final availableAbove = primary.dy - topLimit;
    final availableBelow = effectiveBottom - secondary.dy;
    final fitsAbove = childSize.height + verticalGapAbove <= availableAbove;
    final fitsBelow = childSize.height + verticalGapBelow <= availableBelow;

    final double rawY;
    if (fitsAbove) {
      rawY = primary.dy - verticalGapAbove - childSize.height;
    } else if (fitsBelow || availableBelow >= availableAbove) {
      rawY = secondary.dy + verticalGapBelow;
    } else {
      rawY = primary.dy - verticalGapAbove - childSize.height;
    }

    final maxY = math.max(topLimit, effectiveBottom - childSize.height);
    final y = rawY.clamp(topLimit, maxY);

    final anchorX = fitsAbove ? primary.dx : secondary.dx;
    final maxPillX = math.max(leftLimit, effectiveRight - pillWidth);
    final pillLeft = (anchorX - pillWidth / 2).clamp(leftLimit, maxPillX);
    final pillRight = pillLeft + pillWidth;

    final maxX = math.max(leftLimit, effectiveRight - childSize.width);
    final centeredX = (anchorX - childSize.width / 2).clamp(leftLimit, maxX);
    final trailingAlignedX = (isRtl ? pillLeft : pillRight - childSize.width)
        .clamp(leftLimit, maxX);
    final x = lerpDouble(centeredX, trailingAlignedX, expandT)!;

    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_TextContextMenuLayoutDelegate oldDelegate) =>
      anchors != oldDelegate.anchors ||
      topLimit != oldDelegate.topLimit ||
      bottomLimit != oldDelegate.bottomLimit ||
      leftLimit != oldDelegate.leftLimit ||
      rightLimit != oldDelegate.rightLimit ||
      edgePadding != oldDelegate.edgePadding ||
      verticalGapAbove != oldDelegate.verticalGapAbove ||
      verticalGapBelow != oldDelegate.verticalGapBelow ||
      pillWidth != oldDelegate.pillWidth ||
      expandT != oldDelegate.expandT ||
      isRtl != oldDelegate.isRtl;
}

class _InteractiveMenuCell extends StatefulWidget {
  const _InteractiveMenuCell({
    required this.enabled,
    required this.semanticLabel,
    required this.onTap,
    required this.builder,
    this.suppressHighlight = false,
    this.reduced = false,
  });

  final bool enabled;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool suppressHighlight;
  final bool reduced;
  final Widget Function(BuildContext context, bool highlighted) builder;

  @override
  State<_InteractiveMenuCell> createState() => _InteractiveMenuCellState();
}

class _InteractiveMenuCellState extends State<_InteractiveMenuCell> {
  bool _pressed = false;
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    final highlighted =
        enabled &&
        !widget.suppressHighlight &&
        (_pressed || _hovered || _focused);
    final scale =
        enabled && _pressed && !widget.suppressHighlight && !widget.reduced
        ? 0.96
        : 1.0;

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      excludeSemantics: true,
      onTap: enabled ? widget.onTap : null,
      child: FocusableActionDetector(
        enabled: enabled,
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        actions: enabled
            ? {
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    widget.onTap();
                    return null;
                  },
                ),
                ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
                  onInvoke: (_) {
                    widget.onTap();
                    return null;
                  },
                ),
              }
            : const {},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          onTap: enabled ? widget.onTap : null,
          child: AnimatedScale(
            scale: scale,
            duration: widget.reduced
                ? Duration.zero
                : const Duration(milliseconds: 90),
            curve: Curves.easeOutCubic,
            child: widget.builder(context, highlighted),
          ),
        ),
      ),
    );
  }
}

class _PillActionButton extends StatelessWidget {
  const _PillActionButton({
    required this.item,
    required this.labelStyle,
    required this.highlightColor,
    required this.onTap,
    required this.suppressHighlight,
    required this.reduced,
  });

  final GlassTextContextMenuItem item;
  final TextStyle labelStyle;
  final Color highlightColor;
  final VoidCallback onTap;
  final bool suppressHighlight;
  final bool reduced;

  @override
  Widget build(BuildContext context) {
    final interactive = item.isInteractive;
    return _InteractiveMenuCell(
      enabled: interactive,
      semanticLabel: item.semanticLabel ?? item.label,
      suppressHighlight: suppressHighlight,
      reduced: reduced,
      onTap: onTap,
      builder: (context, highlighted) => Padding(
        padding: const EdgeInsets.all(3),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: highlighted ? highlightColor : null,
            borderRadius: BorderRadius.circular(19),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11),
            child: Center(
              widthFactor: 1,
              child: Opacity(
                opacity: interactive ? 1 : 0.4,
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: labelStyle,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OverflowChevronButton extends StatelessWidget {
  const _OverflowChevronButton({
    required this.icon,
    required this.color,
    required this.fillColor,
    required this.highlightColor,
    required this.semanticLabel,
    required this.onTap,
    required this.suppressHighlight,
    required this.reduced,
  });

  final IconData icon;
  final Color color;
  final Color fillColor;
  final Color highlightColor;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool suppressHighlight;
  final bool reduced;

  @override
  Widget build(BuildContext context) {
    return _InteractiveMenuCell(
      enabled: true,
      semanticLabel: semanticLabel,
      suppressHighlight: suppressHighlight,
      reduced: reduced,
      onTap: onTap,
      builder: (context, highlighted) => Center(
        child: Container(
          width: _GlassTextContextMenuState._chevronButtonSize,
          height: _GlassTextContextMenuState._chevronButtonSize,
          decoration: BoxDecoration(
            color: highlighted ? highlightColor : fillColor,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }
}

class _ExpandedMenuRow extends StatelessWidget {
  const _ExpandedMenuRow({
    required this.item,
    required this.rowHeight,
    required this.labelColor,
    required this.destructiveColor,
    required this.highlightColor,
    required this.reduced,
    required this.onTap,
  });

  final GlassTextContextMenuItem item;
  final double rowHeight;
  final Color labelColor;
  final Color destructiveColor;
  final Color highlightColor;
  final bool reduced;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final interactive = item.isInteractive;
    final foreground = item.isDestructive ? destructiveColor : labelColor;
    return _InteractiveMenuCell(
      enabled: interactive,
      semanticLabel: item.semanticLabel ?? item.label,
      reduced: reduced,
      onTap: onTap,
      builder: (context, highlighted) => Container(
        height: rowHeight,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: highlighted ? highlightColor : null,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Opacity(
          opacity: interactive ? 1 : 0.4,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: foreground,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
              if (item.icon != null) ...[
                const SizedBox(width: 12),
                Icon(item.icon, size: 18, color: foreground),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
