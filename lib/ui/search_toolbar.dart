part of 'app.dart';

/// 牌组页顶栏：右侧搜索按钮平滑展开为液态玻璃胶囊输入框，并与关闭按钮共享融合表面。
class _LibraryToolbar extends StatefulWidget {
  const _LibraryToolbar({required this.actions, required this.onChanged});

  final Widget actions;
  final ValueChanged<String> onChanged;

  @override
  State<_LibraryToolbar> createState() => _LibraryToolbarState();
}

class _LibraryToolbarState extends State<_LibraryToolbar>
    with SingleTickerProviderStateMixin {
  late final SearchMotion _motion = SearchMotion(this)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed && _open) {
        _focus.requestFocus();
      } else if (status == AnimationStatus.dismissed && !_open) {
        if (_text.text.isNotEmpty) _text.clear();
      }
    });
  late final Animation<double> _actionsOpacity = _motion.drive(
    (f) => f.actionsOpacity,
  );
  late final Animation<double> _fieldOpacity = _motion.drive(
    (f) => f.fieldOpacity,
  );
  late final Animation<double> _cancelOpacity = _motion.drive(
    (f) => f.cancelOpacity,
  );

  final _focus = FocusNode();
  final _text = TextEditingController();
  final _actionsKey = GlobalKey();
  bool _open = false;

  void _activate() {
    if (_open) {
      _focus.requestFocus();
      return;
    }
    if (_motion.isAnimating) _text.clear();
    setState(() => _open = true);
    _animate(open: true);
  }

  void _close() {
    if (!_open) return;
    _focus.unfocus();
    widget.onChanged('');
    setState(() => _open = false);
    _animate(open: false);
  }

  void _animate({required bool open}) {
    _motion.moveTo(
      open: open,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) && _motion.isAnimating) {
      _animate(open: _open);
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
    child: LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final start = Rect.fromLTWH(width - 140, (height - 44) / 2, 44, 44);
        final fieldHeight = math.max(
          44.0,
          MediaQuery.textScalerOf(context).scale(14) * 1.2 + 16,
        );
        final end = Rect.fromLTWH(
          0,
          (height - fieldHeight) / 2,
          math.max(44.0, width - 56),
          fieldHeight,
        );
        final cancelRest = Rect.fromLTWH(width - 44, (height - 44) / 2, 44, 44);
        final c = Theme.of(context).colorScheme;
        final glass = LiquidGlassScope.of(context);

        return AnimatedBuilder(
          animation: _motion.listenable,
          builder: (context, _) {
            final reduced = MediaQuery.disableAnimationsOf(context);
            final frame = _motion.frame;
            final t = frame.fieldGrowth.clamp(0.0, 1.0);
            final active = _open || _motion.isAnimating;
            final fieldRect = reduced && active
                ? end
                : Rect.lerp(start, end, t)!;
            final hideActions = active && (_open || frame.actionsOpacity < 0.5);
            final cancelShiftX = reduced ? 0.0 : (1.0 - t) * -18.0;
            final cancelScale = reduced ? 1.0 : frame.cancelScale;

            return LiquidGlassGroup(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    right: 152,
                    child: ExcludeSemantics(
                      excluding: active,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '牌组',
                          key: const ValueKey('pinned-heading-牌组'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 28,
                            height: 1.15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.5,
                            color:
                                (DefaultTextStyle.of(context).style.color ??
                                        c.onSurface)
                                    .withValues(alpha: frame.titleOpacity),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    top: (height - 44) / 2,
                    child: ExcludeSemantics(
                      excluding: hideActions,
                      child: IgnorePointer(
                        ignoring: hideActions,
                        child: _ToolbarFade(
                          opacity: _actionsOpacity,
                          child: KeyedSubtree(
                            key: _actionsKey,
                            child: widget.actions,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (active && reduced && frame.actionsOpacity > 0)
                    Positioned.fromRect(
                      rect: start,
                      child: ExcludeSemantics(
                        excluding: true,
                        child: IgnorePointer(
                          ignoring: true,
                          child: _ToolbarFade(
                            opacity: _actionsOpacity,
                            child: _GlassToolbar(
                              children: [
                                IconButton(
                                  onPressed: null,
                                  style: IconButton.styleFrom(
                                    disabledForegroundColor: c.onSurface,
                                  ),
                                  icon: const Icon(Icons.search_rounded),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  Positioned.fill(
                    child: TextFieldTapRegion(
                      child: GooSurface(
                        key: const ValueKey('search-goo-surface'),
                        glass: glass
                            ? LiquidGlassScope.controlStyleOf(context)
                            : null,
                        color: SurfaceLevel.floatingOf(c).colorOf(c),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned.fromRect(
                              rect: fieldRect,
                              child: _ToolbarFade(
                                opacity: reduced && active
                                    ? _fieldOpacity
                                    : kAlwaysCompleteAnimation,
                                child: SizedBox.expand(
                                  key: const ValueKey('search-morph-pane'),
                                  child: _GlassGroup(
                                    pill: true,
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        if (active)
                                          ExcludeSemantics(
                                            excluding: !_open,
                                            child: IgnorePointer(
                                              ignoring: !_open,
                                              child: Opacity(
                                                opacity: frame.contentOpacity,
                                                child: OverflowBox(
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  minWidth: end.width,
                                                  maxWidth: end.width,
                                                  child: Row(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .center,
                                                    children: [
                                                      const SizedBox(width: 44),
                                                      Expanded(
                                                        child: TextField(
                                                          controller: _text,
                                                          focusNode: _focus,
                                                          maxLines: 1,
                                                          contextMenuBuilder:
                                                              glassTextContextMenuBuilder,
                                                          style: const TextStyle(
                                                            fontSize: 14,
                                                            height: 1.2,
                                                            leadingDistribution:
                                                                TextLeadingDistribution
                                                                    .even,
                                                          ),
                                                          strutStyle: const StrutStyle(
                                                            fontSize: 14,
                                                            height: 1.2,
                                                            leadingDistribution:
                                                                TextLeadingDistribution
                                                                    .even,
                                                            forceStrutHeight:
                                                                true,
                                                          ),
                                                          textAlignVertical:
                                                              TextAlignVertical
                                                                  .center,
                                                          onChanged:
                                                              widget.onChanged,
                                                          decoration: InputDecoration(
                                                            isCollapsed: true,
                                                            hintText: '搜索牌组或卡片',
                                                            hintStyle: TextStyle(
                                                              fontSize: 14,
                                                              height: 1.2,
                                                              leadingDistribution:
                                                                  TextLeadingDistribution
                                                                      .even,
                                                              color: c
                                                                  .onSurfaceVariant,
                                                            ),
                                                            filled: false,
                                                            contentPadding:
                                                                EdgeInsets.zero,
                                                            border: InputBorder
                                                                .none,
                                                            enabledBorder:
                                                                InputBorder
                                                                    .none,
                                                            focusedBorder:
                                                                InputBorder
                                                                    .none,
                                                          ),
                                                        ),
                                                      ),
                                                      ValueListenableBuilder<
                                                        TextEditingValue
                                                      >(
                                                        valueListenable: _text,
                                                        builder: (context, value, _) {
                                                          if (value
                                                              .text
                                                              .isEmpty) {
                                                            return const SizedBox(
                                                              width: 14,
                                                            );
                                                          }
                                                          return SizedBox(
                                                            width: 44,
                                                            height: fieldHeight,
                                                            child: IconButton(
                                                              tooltip: '清除搜索',
                                                              style: IconButton.styleFrom(
                                                                padding:
                                                                    EdgeInsets
                                                                        .zero,
                                                                visualDensity:
                                                                    VisualDensity
                                                                        .standard,
                                                                tapTargetSize:
                                                                    MaterialTapTargetSize
                                                                        .shrinkWrap,
                                                              ).merge(ElasticPress.buttonStyle),
                                                              onPressed: () {
                                                                _text.clear();
                                                                widget
                                                                    .onChanged(
                                                                      '',
                                                                    );
                                                              },
                                                              icon: Container(
                                                                width: 22,
                                                                height: 22,
                                                                decoration: BoxDecoration(
                                                                  color: c
                                                                      .onSurfaceVariant
                                                                      .withValues(
                                                                        alpha:
                                                                            0.16,
                                                                      ),
                                                                  shape: BoxShape
                                                                      .circle,
                                                                ),
                                                                child: Icon(
                                                                  Icons
                                                                      .close_rounded,
                                                                  size: 14,
                                                                  color: c
                                                                      .onSurfaceVariant,
                                                                ),
                                                              ),
                                                            ),
                                                          );
                                                        },
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        Positioned(
                                          left: 0,
                                          top: 0,
                                          bottom: 0,
                                          width: 44,
                                          child: IconButton(
                                            tooltip: '搜索牌组或卡片',
                                            style:
                                                IconButton.styleFrom(
                                                  foregroundColor: c.onSurface,
                                                  padding: EdgeInsets.zero,
                                                  visualDensity:
                                                      VisualDensity.standard,
                                                  tapTargetSize:
                                                      MaterialTapTargetSize
                                                          .shrinkWrap,
                                                ).merge(
                                                  glass
                                                      ? ElasticPress.buttonStyle
                                                      : null,
                                                ),
                                            onPressed: _activate,
                                            icon: Icon(
                                              Icons.search_rounded,
                                              size: 24 - 4 * t,
                                              color: c.onSurface.withValues(
                                                alpha: math.max(
                                                  frame.glyphOpacity,
                                                  frame.contentOpacity,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (active)
                              Positioned.fromRect(
                                rect: cancelRest,
                                child: _ToolbarFade(
                                  opacity: _cancelOpacity,
                                  child: Transform.translate(
                                    offset: Offset(cancelShiftX, 0),
                                    child: Transform.scale(
                                      scale: cancelScale,
                                      child: _GlassToolbar(
                                        children: [
                                          IconButton(
                                            tooltip: '关闭搜索',
                                            onPressed: _close,
                                            icon: Icon(
                                              Icons.close_rounded,
                                              color: c.onSurface,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    ),
  );
}

/// 顶栏玻璃控件整体显隐过渡：开启玻璃时通过材质显隐避免额外离屏层隔离背景，关闭时平滑淡入淡出。
class _ToolbarFade extends StatelessWidget {
  const _ToolbarFade({required this.opacity, required this.child});

  final Animation<double> opacity;
  final Widget child;

  @override
  Widget build(BuildContext context) => LiquidGlassScope.of(context)
      ? GlassReveal(animation: opacity, plain: true, child: child)
      : LiquidGlassFade(opacity: opacity, child: child);
}
