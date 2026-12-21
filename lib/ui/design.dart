part of 'app.dart';

const _tabletWidth = 600.0;
const _splitWidth = 1000.0;

/// 内容替换时保留离场画面；高度以新内容为准，避免淡出结束后再跳一下。
/// 离场控件不能继续接收点击、焦点或读屏访问。
class _ContentTransition extends StatelessWidget {
  const _ContentTransition({required this.child, this.resize = false});
  final Widget child;
  final bool resize;

  @override
  Widget build(BuildContext context) {
    final content = AnimatedSwitcher(
      duration: _duration(context, 240),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) =>
          LiquidGlassFade(opacity: animation, child: child),
      layoutBuilder: (current, previous) => LayoutBuilder(
        builder: (context, constraints) => Stack(
          alignment: Alignment.topCenter,
          fit: constraints.hasBoundedHeight ? StackFit.expand : StackFit.loose,
          children: [
            for (final child in previous)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                bottom: constraints.hasBoundedHeight ? 0 : null,
                child: ExcludeFocus(
                  child: ExcludeSemantics(child: IgnorePointer(child: child)),
                ),
              ),
            ?current,
          ],
        ),
      ),
      child: child,
    );
    return resize
        ? AnimatedSize(
            duration: _duration(context, 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: content,
          )
        : content;
  }
}

/// 展开／收起仍复用同一个子树，输入框和滚动状态不因动画重建；
/// 展开静止后解除裁切，避免内部液态玻璃按压放大与阴影被硬边切掉。
class _Reveal extends StatefulWidget {
  const _Reveal({required this.visible, required this.child});
  final bool visible;
  final Widget child;

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    value: widget.visible ? 1 : 0,
  );

  @override
  void didUpdateWidget(_Reveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible == widget.visible) return;
    final duration = _duration(context, 240);
    if (duration == Duration.zero) {
      _controller.value = widget.visible ? 1 : 0;
    } else if (widget.visible) {
      _controller.animateTo(1, duration: duration, curve: Curves.easeOutCubic);
    } else {
      _controller.animateTo(0, duration: duration, curve: Curves.easeInCubic);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeFocus(
    excluding: !widget.visible,
    child: ExcludeSemantics(
      excluding: !widget.visible,
      child: IgnorePointer(
        ignoring: !widget.visible,
        child: AnimatedBuilder(
          animation: _controller,
          child: TickerMode(enabled: widget.visible, child: widget.child),
          builder: (context, child) {
            final value = _controller.value;
            return LiquidGlassFade(
              opacity: _controller,
              child: ClipRect(
                clipBehavior: value == 1 ? Clip.none : Clip.hardEdge,
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: value,
                  child: child,
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

/// Reparent the two sections during rotation without resetting their controls.
class _AdaptiveColumns extends StatefulWidget {
  const _AdaptiveColumns({
    required this.primary,
    required this.secondary,
    this.stackedSecondaryHeading,
  });
  final List<Widget> primary, secondary;
  final Widget? stackedSecondaryHeading;

  @override
  State<_AdaptiveColumns> createState() => _AdaptiveColumnsState();
}

class _AdaptiveColumnsState extends State<_AdaptiveColumns> {
  final _primary = GlobalKey(), _secondary = GlobalKey();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 940;
      final primary = KeyedSubtree(
        key: _primary,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: widget.primary,
        ),
      );
      final secondary = KeyedSubtree(
        key: _secondary,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: widget.secondary,
        ),
      );
      return wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: primary),
                const SizedBox(width: 24),
                Expanded(flex: 2, child: secondary),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                primary,
                if (widget.stackedSecondaryHeading != null)
                  widget.stackedSecondaryHeading!
                else
                  const SizedBox(height: 16),
                secondary,
              ],
            );
    },
  );
}

class _GlassSurface extends StatelessWidget {
  const _GlassSurface({
    required this.child,
    this.pressed = false,
    this.pill = false,
    this.widePill = false,
    this.tintColor,
    this.tintStrength = 1,
  });
  final Widget child;
  final bool pressed;
  final bool pill;

  /// 独立宽胶囊（如整行搜索框）沿用导航胶囊材质，避免左右两端出现括号状深色侧边线。
  final bool widePill;
  final Color? tintColor;
  final double tintStrength;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final ShapeBorder shape = pill
        ? const StadiumBorder()
        : const RoundedSuperellipseBorder(
            borderRadius: BorderRadius.all(Radius.circular(28)),
          );
    final glass = LiquidGlassScope.of(context);
    // 共享搜索/菜单表面统一接管底色与液态融合轮廓；
    // 保持面板位于 ElasticPress 内部，让 GooSurface 跟随按压拖动。
    // Modern controls paint the tint and the press highlight in one glass pane.
    if (pill && GooSurface.of(context) && !LiquidGlassScope.modernOf(context)) {
      final overlayColor = tintColor == null
          ? Colors.transparent
          : glass
          ? tintColor!.withValues(
              alpha: LiquidGlassScope.tintedControlStyleOf(
                context,
                tintColor!,
              ).tint.a,
            )
          : tintColor!;
      return GooPane(
        child: Material(
          color: overlayColor,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      );
    }
    final material = Material(
      color: glass
          ? Colors.transparent
          : tintColor ?? SurfaceLevel.floatingOf(c).colorOf(c),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: child,
    );
    if (!glass) return material;
    final style = tintColor != null
        ? LiquidGlassScope.tintedControlStyleOf(context, tintColor!)
        : widePill
        ? LiquidGlassScope.dockStyleOf(context)
        : LiquidGlassScope.controlStyleOf(context);
    // Selection animates independently of direct blur and opacity adjustments.
    final materialStyle = tintStrength == 1
        ? style
        : LiquidGlassStyle.lerp(
            LiquidGlassScope.controlStyleOf(context),
            style,
            tintStrength,
          );
    return LiquidGlass(
      style: materialStyle,
      borderRadius: pill ? null : BorderRadius.circular(28),
      pressed: pressed,
      child: material,
    );
  }
}

/// 同行相邻液态玻璃胶囊的统一相容表面：按压拖近时产生液态水桥融合。
/// 超过底层着色器单组 6 枚胶囊上限时自动回退到 LiquidGlassGroup。
class _GlassGooSurface extends StatelessWidget {
  const _GlassGooSurface({required this.child, this.enabled = true});
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return LiquidGlassGroup(child: child);
    final c = Theme.of(context).colorScheme;
    return GooSurface(
      glass: LiquidGlassScope.of(context)
          ? LiquidGlassScope.controlStyleOf(context)
          : null,
      color: SurfaceLevel.floatingOf(c).colorOf(c),
      child: child,
    );
  }
}

/// 仅沿水平视口边界裁切，上下保留充足溢出空间，让液态玻璃按压放大和拖拽不丢边框。
class _HorizontalGlassClipper extends CustomClipper<Rect> {
  const _HorizontalGlassClipper();
  static const _verticalOverflow = 96.0;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
    0,
    -_verticalOverflow,
    size.width,
    size.height + _verticalOverflow,
  );

  @override
  bool shouldReclip(_HorizontalGlassClipper oldClipper) => false;
}

/// 横向液态玻璃滚动条：纵向不裁切按压弹性形变，左右仅在滚动溢出时呈现与顶栏一致的缓动羽化。
class _HorizontalGlassScroll extends StatefulWidget {
  const _HorizontalGlassScroll({
    required this.backgroundColor,
    required this.child,
    this.padding = EdgeInsets.zero,
  });

  final Color backgroundColor;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  State<_HorizontalGlassScroll> createState() => _HorizontalGlassScrollState();
}

class _HorizontalGlassScrollState extends State<_HorizontalGlassScroll> {
  static const _fadeSteps = 8;
  static const _fadeWidth = 22.0;
  static const _fadeVerticalOverhang = 10.0;
  static final List<double> _fadeStops = List<double>.unmodifiable([
    for (var i = 0; i <= _fadeSteps; i++) i / _fadeSteps,
  ]);
  static final List<double> _fadeWeights = List<double>.unmodifiable([
    for (var i = 0; i <= _fadeSteps; i++)
      0.96 * (1 - Curves.easeInOut.transform(i / _fadeSteps)),
  ]);
  final _scroll = ScrollController();
  final _fades = ValueNotifier<({double leading, double trailing})>((
    leading: 0,
    trailing: 0,
  ));

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_syncFromController);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncFromController());
  }

  @override
  void dispose() {
    _scroll.removeListener(_syncFromController);
    _scroll.dispose();
    _fades.dispose();
    super.dispose();
  }

  void _syncFromController() {
    if (!mounted || !_scroll.hasClients) return;
    _syncFades(_scroll.position);
  }

  void _syncFades(ScrollMetrics metrics) {
    final max = metrics.maxScrollExtent;
    final leading = max <= 0.5 ? 0.0 : (metrics.pixels / 16.0).clamp(0.0, 1.0);
    final trailing = max <= 0.5
        ? 0.0
        : ((max - metrics.pixels) / 16.0).clamp(0.0, 1.0);
    final current = _fades.value;
    if ((leading - current.leading).abs() < 0.01 &&
        (trailing - current.trailing).abs() < 0.01) {
      return;
    }
    _fades.value = (leading: leading, trailing: trailing);
  }

  Gradient _edgeGradient(double strength, {required bool leading}) {
    final colors = <Color>[
      for (var i = 0; i <= _fadeSteps; i++)
        widget.backgroundColor.withValues(alpha: _fadeWeights[i] * strength),
    ];
    return LinearGradient(
      begin: leading ? Alignment.centerLeft : Alignment.centerRight,
      end: leading ? Alignment.centerRight : Alignment.centerLeft,
      stops: _fadeStops,
      colors: colors,
    );
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        ClipRect(
          clipper: const _HorizontalGlassClipper(),
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (notification) {
              if (notification.depth == 0) _syncFades(notification.metrics);
              return false;
            },
            child: SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: widget.padding,
              child: widget.child,
            ),
          ),
        ),
        Positioned(
          left: 0,
          top: -_fadeVerticalOverhang,
          bottom: -_fadeVerticalOverhang,
          width: _fadeWidth,
          child: IgnorePointer(
            child: ValueListenableBuilder<({double leading, double trailing})>(
              valueListenable: _fades,
              builder: (context, fades, _) {
                final leftFade = rtl ? fades.trailing : fades.leading;
                if (leftFade <= 0) return const SizedBox.shrink();
                return DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: _edgeGradient(leftFade, leading: true),
                  ),
                );
              },
            ),
          ),
        ),
        Positioned(
          right: 0,
          top: -_fadeVerticalOverhang,
          bottom: -_fadeVerticalOverhang,
          width: _fadeWidth,
          child: IgnorePointer(
            child: ValueListenableBuilder<({double leading, double trailing})>(
              valueListenable: _fades,
              builder: (context, fades, _) {
                final rightFade = rtl ? fades.leading : fades.trailing;
                if (rightFade <= 0) return const SizedBox.shrink();
                return DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: _edgeGradient(rightFade, leading: false),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// GPL-3.0 上游 TonalButtonGroup 的按压结构：整块玻璃共用一个弹性变换。
class _GlassGroup extends StatefulWidget {
  const _GlassGroup({
    required this.child,
    this.pill = false,
    this.hover = true,
    this.tintColor,
    this.tintStrength = 1,
  });
  final Widget child;
  final bool pill;
  final bool hover;
  final Color? tintColor;
  final double tintStrength;
  @override
  State<_GlassGroup> createState() => _GlassGroupState();
}

class _GlassGroupState extends State<_GlassGroup> {
  int? _pointer;

  void _end(PointerEvent event) {
    if (event.pointer == _pointer) setState(() => _pointer = null);
  }

  @override
  Widget build(BuildContext context) {
    final glass = LiquidGlassScope.of(context);
    final surface = _GlassSurface(
      pressed: _pointer != null,
      pill: widget.pill,
      tintColor: widget.tintColor,
      tintStrength: widget.tintStrength,
      child: widget.hover && glass
          ? ElasticHover(child: widget.child)
          : widget.child,
    );
    if (!glass) return surface;
    return ElasticButton(
      enabled: !MediaQuery.disableAnimationsOf(context),
      child: Listener(
        onPointerDown: (event) {
          if (_pointer == null && event.buttons & kPrimaryButton != 0) {
            setState(() => _pointer = event.pointer);
          }
        },
        onPointerUp: _end,
        onPointerCancel: _end,
        child: surface,
      ),
    );
  }
}

/// 工具栏按钮的 44 dp 胶囊；组内没有额外边距或分隔线。
class _GlassToolbar extends StatelessWidget {
  const _GlassToolbar({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final glass = LiquidGlassScope.of(context);
    final buttonTheme = IconButtonThemeData(
      style: IconButton.styleFrom(
        fixedSize: const Size.square(44),
        minimumSize: const Size.square(44),
        padding: EdgeInsets.zero,
        iconSize: 24,
        foregroundColor: Theme.of(context).colorScheme.onSurface,
        backgroundColor: Colors.transparent,
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ).merge(glass ? ElasticPress.buttonStyle : null),
    );
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: children,
    );
    // AppBar.actions 默认以 CrossAxisAlignment.stretch 将子项拉满至 56 dp；
    // 统一居中并约束为 44 dp，使所有顶栏工具胶囊与左侧 44 dp 返回按钮严格等高对齐。
    return Center(
      widthFactor: 1,
      child: SizedBox(
        height: 44,
        child: _GlassGroup(
          pill: true,
          hover: false,
          child: IconButtonTheme(
            data: buttonTheme,
            child: glass
                ? GlassHoverGroup(grouped: children.length > 1, child: row)
                : row,
          ),
        ),
      ),
    );
  }
}

class _DeckRefreshButton extends StatefulWidget {
  const _DeckRefreshButton({required this.onRefresh});
  final Future<void> Function() onRefresh;

  @override
  State<_DeckRefreshButton> createState() => _DeckRefreshButtonState();
}

class _DeckRefreshButtonState extends State<_DeckRefreshButton>
    with TickerProviderStateMixin {
  late final _rotation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );
  late final _feedback = AnimationController(vsync: this);
  late final _animation = Listenable.merge([_rotation, _feedback]);
  bool _busy = false, _success = false;

  @override
  void dispose() {
    _rotation.dispose();
    _feedback.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final reduced = MediaQuery.disableAnimationsOf(context);
    setState(() => _busy = true);
    if (!reduced) _rotation.repeat();
    try {
      await widget.onRefresh();
      if (!mounted) return;
      if (!reduced) {
        // Finish the current revolution before its strokes gather into a check.
        await _rotation.animateTo(1, curve: Curves.easeOutCubic).orCancel;
        if (!mounted) return;
      }
      setState(() => _success = true);
      AppHaptics.light(context);
      if (reduced) {
        // 减少动态效果时不做旋转，用柔和淡入/淡出展示完成对勾再复原。
        await _feedback
            .animateTo(
              .5,
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
            )
            .orCancel;
        await Future<void>.delayed(const Duration(milliseconds: 350));
        if (!mounted) return;
        await _feedback
            .animateTo(
              1,
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeInCubic,
            )
            .orCancel;
      } else {
        _feedback.duration = const Duration(milliseconds: 1050);
        await _feedback.forward(from: 0).orCancel;
      }
    } on TickerCanceled {
      // Leaving the page disposes the animation with its button.
    } finally {
      if (mounted) {
        _rotation.stop();
        _rotation.value = 0;
        _feedback.value = 0;
        setState(() {
          _busy = false;
          _success = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    value: _busy ? (_success ? '已刷新' : '刷新中') : null,
    child: IconButton(
      tooltip: '刷新牌组',
      onPressed: _busy ? null : () => _action(context, _refresh),
      style: IconButton.styleFrom(
        disabledForegroundColor: Theme.of(context).colorScheme.onSurface,
      ),
      icon: CustomPaint(
        size: const Size.square(24),
        painter: _RefreshCheckPainter(
          rotation: _rotation,
          feedback: _feedback,
          animation: _animation,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    ),
  );
}

class _RefreshCheckPainter extends CustomPainter {
  _RefreshCheckPainter({
    required this.rotation,
    required this.feedback,
    required Listenable animation,
    required this.color,
  }) : super(repaint: animation);
  static const _samples = 40;
  static final List<Offset> _arcPoints = List<Offset>.unmodifiable([
    for (var i = 0; i <= _samples; i++)
      Offset(
        12 + 8 * math.cos(math.pi * (.15 + 1.65 * (i / _samples))),
        12 + 8 * math.sin(math.pi * (.15 + 1.65 * (i / _samples))),
      ),
  ]);
  static final List<Offset> _checkPoints = List<Offset>.unmodifiable([
    for (var i = 0; i <= _samples; i++)
      (i / _samples) < .35
          ? Offset.lerp(
              const Offset(6, 12),
              const Offset(10, 16),
              (i / _samples) / .35,
            )!
          : Offset.lerp(
              const Offset(10, 16),
              const Offset(18, 7),
              ((i / _samples) - .35) / .65,
            )!,
  ]);
  final Animation<double> rotation, feedback;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final t = feedback.value;
    final morph = Curves.easeInOutCubic.transform(
      t < .38
          ? t / .38
          : t > .68
          ? (1 - t) / .32
          : 1,
    );
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    canvas.translate(12, 12);
    canvas.rotate(rotation.value * math.pi * 2);
    canvas.translate(-12, -12);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    for (var i = 0; i <= _samples; i++) {
      final a = _arcPoints[i];
      final b = _checkPoints[i];
      final x = a.dx + (b.dx - a.dx) * morph;
      final y = a.dy + (b.dy - a.dy) * morph;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, paint);
    final tip = Offset.lerp(_arcPoints.last, _checkPoints.last, morph)!;
    final arm = 4.5 * (1 - morph);
    canvas.drawPath(
      Path()
        ..moveTo(tip.dx - arm, tip.dy)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(tip.dx, tip.dy - arm),
      paint..color = color.withValues(alpha: 1 - morph),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RefreshCheckPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Shared capsule for filter toggles and menus. The caller owns selection or navigation.
class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.onPressed,
    required this.child,
    this.highlighted = false,
    this.compact = false,
  });
  final VoidCallback? onPressed;
  final Widget child;
  final bool highlighted, compact;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final button = TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 44),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: compact
            ? const EdgeInsetsDirectional.fromSTEB(10, 10, 6, 10)
            : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        foregroundColor: highlighted
            ? colors.onPrimaryContainer
            : colors.onSurface,
      ).merge(LiquidGlassScope.of(context) ? ElasticPress.buttonStyle : null),
      onPressed: onPressed,
      child: child,
    );
    if (!LiquidGlassScope.modernOf(context)) {
      return _GlassGroup(
        pill: true,
        tintColor: highlighted ? colors.primaryContainer : null,
        child: button,
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(end: highlighted ? 1 : 0),
      duration: _duration(context, 160, reducedMs: 110),
      curve: Curves.easeOutCubic,
      child: button,
      builder: (context, selection, child) => _GlassGroup(
        pill: true,
        tintColor: colors.primaryContainer,
        tintStrength: selection,
        child: child!,
      ),
    );
  }
}

class _GlassChoice extends StatelessWidget {
  const _GlassChoice({
    required this.label,
    required this.onPressed,
    this.icon,
    this.selected = false,
    this.compact = false,
  }) : filter = false;
  const _GlassChoice.filter({
    required this.label,
    required this.onPressed,
    this.icon,
    this.selected = false,
  }) : compact = true,
       filter = true;
  final bool filter;
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool selected;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final glass = LiquidGlassScope.of(context);
    final selectedTint = selected ? c.primary : null;
    // 用户把透明度拉到极低时自动改用主色文字，避免浅底白字或深底暗字失真。
    final tintedAlpha = selected && glass
        ? LiquidGlassScope.tintedControlStyleOf(context, c.primary).tint.a
        : 1.0;
    final foreground = !selected
        ? c.onSurface
        : tintedAlpha >= .45
        ? c.onPrimary
        : c.primary;
    final contents = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 18),
          SizedBox(width: compact ? 4 : 8),
        ],
        Flexible(
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
    final handlePress = onPressed == null
        ? null
        : () {
            AppHaptics.selection(context);
            onPressed!();
          };
    if (filter && LiquidGlassScope.modernOf(context)) {
      return Semantics(
        selected: selected,
        child: _FilterPill(
          onPressed: handlePress,
          compact: compact,
          highlighted: selected,
          child: contents,
        ),
      );
    }
    final button = TextButton(
      style: TextButton.styleFrom(
        foregroundColor: foreground,
        minimumSize: const Size(44, 44),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 16,
          vertical: 10,
        ),
      ).merge(glass ? ElasticPress.buttonStyle : null),
      onPressed: handlePress,
      child: contents,
    );
    if (!LiquidGlassScope.modernOf(context)) {
      return Semantics(
        selected: selected,
        child: _GlassGroup(pill: true, tintColor: selectedTint, child: button),
      );
    }
    return Semantics(
      selected: selected,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: selected ? 1 : 0),
        duration: _duration(context, 170, reducedMs: 110),
        curve: Curves.easeOutCubic,
        child: button,
        builder: (context, selection, child) => _GlassGroup(
          pill: true,
          tintColor: c.primary,
          tintStrength: selection,
          child: child!,
        ),
      ),
    );
  }
}

enum _ProgressPhase { idle, loading, success }

/// 保持同一块玻璃，从文字胶囊收缩为进度圆，再恢复宽度。
class _GlassProgressButton extends StatefulWidget {
  const _GlassProgressButton({
    super.key,
    required this.label,
    this.onPressed,
    required this.onComplete,
    this.onIdlePressed,
    this.idleIcon,
    this.progressId = 'enroll',
    this.successLabel = '已加入计划',
    this.enabled = true,
    this.keepSuccessOnComplete = false,
    this.active = true,
  });
  final String label;
  final Future<bool> Function()? onPressed;
  final ValueChanged<bool> onComplete;
  final VoidCallback? onIdlePressed;
  final IconData? idleIcon;
  final String progressId, successLabel;
  final bool enabled;

  /// 成功反馈后若外层将立即切换离场（如退出批量选择栏），保留对勾态随容器一同淡出，
  /// 避免先变回空闲图标闪现一帧再消失。
  final bool keepSuccessOnComplete;

  /// 宿主容器是否处于激活可见态；从淡出中被中途打断重新激活时自动复位对勾态。
  final bool active;
  @override
  State<_GlassProgressButton> createState() => _GlassProgressButtonState();
}

class _GlassProgressButtonState extends State<_GlassProgressButton>
    with SingleTickerProviderStateMixin {
  _ProgressPhase _phase = _ProgressPhase.idle;
  late final _morph = AnimationController(vsync: this);

  @override
  void didUpdateWidget(_GlassProgressButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active &&
        widget.active &&
        _phase == _ProgressPhase.success) {
      _morph.stop();
      _morph.value = 0;
      _phase = _ProgressPhase.idle;
    }
  }

  @override
  void dispose() {
    _morph.dispose();
    super.dispose();
  }

  Future<void> run([Future<bool> Function()? action]) async {
    if (_phase != _ProgressPhase.idle) return;
    _morph.duration = _duration(context, 340);
    _morph.reverseDuration = _duration(context, 420);
    setState(() => _phase = _ProgressPhase.loading);
    try {
      final operation = (action ?? widget.onPressed!)();
      await _morph.forward().orCancel;
      final success = await operation;
      if (!mounted) return;
      if (success) {
        setState(() => _phase = _ProgressPhase.success);
        AppHaptics.light(context);
        await Future<void>.delayed(
          MediaQuery.disableAnimationsOf(context)
              ? const Duration(milliseconds: 450)
              : const Duration(milliseconds: 650),
        );
        if (!mounted) return;
        if (widget.keepSuccessOnComplete) {
          widget.onComplete(true);
          return;
        }
      }
      await _morph.reverse().orCancel;
      if (!mounted) return;
      setState(() => _phase = _ProgressPhase.idle);
      widget.onComplete(success);
    } on TickerCanceled {
      // 页面退出时随按钮一起结束反馈动画。
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final textStyle = Theme.of(context).textTheme.labelLarge!;
    final text = TextPainter(
      text: TextSpan(text: widget.label, style: textStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = widget.idleIcon == null
        ? math.max(44.0, text.width + 32)
        : 44.0;
    text.dispose();
    return Semantics(
      liveRegion: true,
      label: switch (_phase) {
        _ProgressPhase.loading => '正在${widget.label}',
        _ProgressPhase.success => widget.successLabel,
        _ => widget.label,
      },
      child: _GlassGroup(
        pill: true,
        child: AnimatedBuilder(
          animation: _morph,
          builder: (context, child) {
            final shape = Curves.easeInOutCubic.transform(_morph.value);
            return SizedBox(
              key: ValueKey('${widget.progressId}-progress'),
              width: width + (44 - width) * shape,
              height: 44,
              child: TextButton(
                onPressed: _phase == _ProgressPhase.idle && widget.enabled
                    ? widget.onIdlePressed ??
                          (widget.onPressed == null ? null : run)
                    : null,
                style:
                    TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      foregroundColor: c.onSurface,
                      disabledForegroundColor: c.onSurface,
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ).merge(
                      LiquidGlassScope.of(context)
                          ? ElasticPress.buttonStyle
                          : null,
                    ),
                child: ClipRect(
                  child: OverflowBox(
                    minWidth: width,
                    maxWidth: width,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Opacity(
                          opacity: (1 - shape * 3).clamp(0.0, 1.0),
                          child: widget.idleIcon == null
                              ? Text(widget.label, style: textStyle)
                              : Icon(widget.idleIcon),
                        ),
                        if (_phase != _ProgressPhase.idle)
                          Opacity(
                            opacity: ((shape - .5) * 2).clamp(0.0, 1.0),
                            child: AnimatedSwitcher(
                              duration: _duration(context, 280),
                              reverseDuration: _duration(context, 140),
                              transitionBuilder: (child, animation) =>
                                  FadeTransition(
                                    opacity: animation,
                                    child:
                                        !MediaQuery.disableAnimationsOf(
                                              context,
                                            ) &&
                                            child.key ==
                                                ValueKey(
                                                  '${widget.progressId}-success',
                                                )
                                        ? ScaleTransition(
                                            scale: animation.drive(
                                              Tween<double>(
                                                begin: .55,
                                                end: 1,
                                              ).chain(
                                                CurveTween(
                                                  curve: Curves.easeOutBack,
                                                ),
                                              ),
                                            ),
                                            child: child,
                                          )
                                        : child,
                                  ),
                              child: _phase == _ProgressPhase.loading
                                  ? SizedBox.square(
                                      key: ValueKey(
                                        '${widget.progressId}-loading',
                                      ),
                                      dimension: 20,
                                      child: AppProgress(
                                        CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: c.primary,
                                        ),
                                      ),
                                    )
                                  : Icon(
                                      Icons.check_rounded,
                                      key: ValueKey(
                                        '${widget.progressId}-success',
                                      ),
                                      size: 24,
                                    ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 分段栏直接复用导航的玻璃透镜、按住滑动和回弹。
class _GlassSegments<T> extends StatelessWidget {
  const _GlassSegments({
    required this.options,
    required this.value,
    required this.onChanged,
    this.stretch = false,
  });
  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onChanged;
  final bool stretch;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final entries = options.entries.toList();
      const style = TextStyle(
        fontSize: 14,
        height: 1.4,
        fontWeight: FontWeight.w500,
      );
      var widest = 0.0;
      var lineHeight = 0.0;
      for (final entry in entries) {
        final painter = TextPainter(
          text: TextSpan(text: entry.value, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        widest = math.max(widest, painter.width);
        lineHeight = math.max(lineHeight, painter.height);
        painter.dispose();
      }
      final cellWidth = math.max(48.0, widest + 28);
      final available = constraints.hasBoundedWidth
          ? constraints.maxWidth
          : cellWidth * entries.length + 8;
      final columns = ((available - 8) / cellWidth).floor().clamp(
        1,
        entries.length,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var start = 0; start < entries.length; start += columns)
            Padding(
              padding: EdgeInsets.only(top: start == 0 ? 0 : 8),
              child: SizedBox(
                width: stretch
                    ? available
                    : math.min(
                        available,
                        cellWidth * math.min(columns, entries.length - start) +
                            8,
                      ),
                height: math.max(44, lineHeight + 20) + 8,
                child: Builder(
                  builder: (context) {
                    final row = entries.sublist(
                      start,
                      math.min(start + columns, entries.length),
                    );
                    return FloatingNavigationBar(
                      key: ValueKey(row.first.key),
                      labelsOnly: true,
                      destinations: [
                        for (final entry in row)
                          NavigationDockDestination(
                            glyph: Icons.circle,
                            label: entry.value,
                          ),
                      ],
                      selectedIndex: row.indexWhere(
                        (entry) => entry.key == value,
                      ),
                      onSelected: (index) => onChanged(row[index].key),
                    );
                  },
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// 参照 FlClash 的 SearchField：完整胶囊形态、44 dp 基准高度、弹性按压与液态玻璃底面。
class _GlassSearchField extends StatefulWidget {
  const _GlassSearchField({
    required this.hint,
    required this.onChanged,
    this.dense = false,
  });
  final String hint;
  final ValueChanged<String> onChanged;
  final bool dense;
  @override
  State<_GlassSearchField> createState() => _GlassSearchFieldState();
}

class _GlassSearchFieldState extends State<_GlassSearchField> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _empty = true;
  @override
  void initState() {
    super.initState();
    _focus.addListener(_refresh);
  }

  void _refresh() {
    setState(() {});
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.removeListener(_refresh);
    _focus.dispose();
    super.dispose();
  }

  void _changed(String value) {
    final nextEmpty = value.isEmpty;
    if (nextEmpty != _empty) {
      setState(() => _empty = nextEmpty);
    }
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final empty = _controller.text.isEmpty;
    final fontSize = widget.dense ? 14.0 : 15.0;
    final textStyle = TextStyle(
      fontSize: fontSize,
      height: 1.2,
      leadingDistribution: TextLeadingDistribution.even,
    );
    final strutStyle = StrutStyle(
      fontSize: fontSize,
      height: 1.2,
      leadingDistribution: TextLeadingDistribution.even,
      forceStrutHeight: true,
    );
    final height = math.max(
      widget.dense ? 44.0 : 48.0,
      MediaQuery.textScalerOf(context).scale(fontSize) * 1.35 + 20,
    );
    if (LiquidGlassScope.modernOf(context)) {
      return modern.GlassSearchBar(
        controller: _controller,
        focusNode: _focus,
        placeholder: widget.hint,
        onChanged: _changed,
        textStyle: textStyle.copyWith(color: c.onSurface),
        placeholderStyle: textStyle.copyWith(color: c.onSurfaceVariant),
        searchIconColor: c.onSurfaceVariant,
        clearIconColor: c.onSurfaceVariant,
        height: height,
        settings: LiquidGlassScope.dockStyleOf(context).modernSettings,
        clearButtonSemanticLabel: '清除搜索',
        contextMenuBuilder: glassTextContextMenuBuilder,
        quality: LiquidGlassScope.modernQualityOf(context),
      );
    }
    final field = TextFieldTapRegion(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _focus.requestFocus,
        child: SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 14, end: 8),
                child: Icon(
                  Icons.search_rounded,
                  size: 20,
                  color: _focus.hasFocus ? c.primary : c.onSurfaceVariant,
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focus,
                  onChanged: _changed,
                  maxLines: 1,
                  contextMenuBuilder: glassTextContextMenuBuilder,
                  textAlignVertical: TextAlignVertical.center,
                  textInputAction: TextInputAction.search,
                  style: textStyle,
                  strutStyle: strutStyle,
                  decoration: InputDecoration(
                    isCollapsed: true,
                    floatingLabelBehavior: FloatingLabelBehavior.never,
                    hintText: widget.hint,
                    hintStyle: textStyle.copyWith(color: c.onSurfaceVariant),
                    filled: false,
                    contentPadding: EdgeInsets.zero,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
              if (empty)
                const SizedBox(width: 16)
              else
                SizedBox(
                  width: 44,
                  height: height,
                  child: IconButton(
                    tooltip: '清除搜索',
                    style:
                        IconButton.styleFrom(
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.standard,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ).merge(
                          LiquidGlassScope.of(context)
                              ? ElasticPress.buttonStyle
                              : null,
                        ),
                    onPressed: () {
                      _controller.clear();
                      _changed('');
                    },
                    icon: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: c.onSurfaceVariant.withValues(alpha: .16),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.close_rounded,
                        size: 14,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    final glass = LiquidGlassScope.of(context);
    final surface = _GlassSurface(
      pill: true,
      widePill: true,
      child: glass ? ElasticHover(child: field) : field,
    );
    if (!glass) return surface;
    return ElasticPress(
      enabled: !MediaQuery.disableAnimationsOf(context),
      child: surface,
    );
  }
}

class _ActionMenu<T> extends StatefulWidget {
  const _ActionMenu({
    required this.options,
    required this.onSelected,
    this.selected,
    this.icons = const {},
    this.child,
    this.tooltip = '更多操作',
    this.destructive = const {},
    this.targetBuilder,
    this.pages = const {},
    this.compact = false,
    this.highlighted = false,
  });
  final Map<T, String> options;
  final ValueChanged<T> onSelected;
  final T? selected;
  final Map<T, IconData> icons;
  final Widget? child;
  final String tooltip;
  final Set<T> destructive;
  final Widget Function(VoidCallback open)? targetBuilder;
  final Map<T, Widget> pages;
  final bool compact;
  final bool highlighted;
  @override
  State<_ActionMenu<T>> createState() => _ActionMenuState<T>();
}

class _ActionMenuState<T> extends State<_ActionMenu<T>> {
  final _anchorKey = GlobalKey();
  bool _active = true;

  @override
  void deactivate() {
    _active = false;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
  }

  Rect? _measureAnchor([NavigatorState? nav]) {
    if (!mounted || !_active) return null;
    final anchorContext = _anchorKey.currentContext;
    final navigator = nav ?? Navigator.maybeOf(context);
    final overlayContext = navigator?.context;
    if (anchorContext == null ||
        !anchorContext.mounted ||
        overlayContext == null ||
        !overlayContext.mounted) {
      return null;
    }
    final box = anchorContext.findRenderObject();
    final overlay = overlayContext.findRenderObject();
    if (box is! RenderBox ||
        overlay is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        !overlay.attached) {
      return null;
    }
    return MatrixUtils.transformRect(
      box.getTransformTo(overlay),
      Offset.zero & box.size,
    );
  }

  Widget _button(VoidCallback open) {
    return widget.targetBuilder?.call(open) ??
        (widget.child == null
            ? _GlassToolbar(
                children: [
                  IconButton(
                    tooltip: widget.tooltip,
                    onPressed: open,
                    icon: const Icon(Icons.more_vert_rounded),
                  ),
                ],
              )
            : Tooltip(
                message: widget.tooltip,
                child: _FilterPill(
                  compact: widget.compact,
                  highlighted: widget.highlighted,
                  onPressed: open,
                  child: widget.child!,
                ),
              ));
  }

  Future<void> _select(T value) async {
    final page = widget.pages[value];
    if (page == null) {
      widget.onSelected(value);
      return;
    }
    // The glass menu invokes this after its return animation. Start the same
    // expansion used by settings from the restored toolbar control.
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final navigator = Navigator.of(context);
    final source = _measureAnchor(navigator);
    if (source == null || source.width <= 0 || source.height <= 0) {
      await _push(context, page);
      return;
    }
    final reduced = MediaQuery.disableAnimationsOf(context);
    final closed = InheritedTheme.captureAll(context, _button(() {}));
    await navigator.push(
      _RowExpandRoute(
        source: source,
        sourceOf: () => _measureAnchor(navigator),
        closedRadius: BorderRadius.circular(source.shortestSide / 2),
        closed: closed,
        page: page,
        transition: _duration(context, 300, reducedMs: 160),
        reduceMotion: reduced,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => KeyedSubtree(
    key: _anchorKey,
    child: CommonPopupBox(
      popupBuilder: (_) => CommonPopupMenu(
        items: [
          for (final entry in widget.options.entries)
            CommonPopupMenuItem(
              label: entry.value,
              glyph: widget.icons[entry.key],
              checked: widget.selected == null
                  ? null
                  : widget.selected == entry.key,
              danger: widget.destructive.contains(entry.key),
              onPressed: () => _select(entry.key),
            ),
        ],
      ),
      targetBuilder: _button,
    ),
  );
}

class _BrandMark extends StatelessWidget {
  const _BrandMark({this.size = 36});
  final double size;
  @override
  Widget build(BuildContext context) {
    final cachePx = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return Image.asset(
      'assets/logo/app_icon.png',
      width: size,
      height: size,
      cacheWidth: cachePx > 0 ? cachePx : null,
      semanticLabel: 'Mecard 应用图标',
    );
  }
}

/// 标题浮于内容之上；复用 GPL-3.0 上游顶栏的无硬边渐变遮罩。
class _PinnedPage extends StatefulWidget {
  const _PinnedPage({
    required this.title,
    this.children = const [],
    this.slivers,
    this.toolbar,
    this.backgroundColor,
    this.maxWidth = 1120,
    this.horizontalPadding = 24,
  });
  final String title;
  final List<Widget> children;
  final List<Widget>? slivers;
  final Widget? toolbar;
  final Color? backgroundColor;
  final double maxWidth, horizontalPadding;
  @override
  State<_PinnedPage> createState() => _PinnedPageState();
}

class _PinnedPageState extends State<_PinnedPage> {
  final _scroll = ScrollController();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final rowHeight = math.max(52.0, scaler.scale(28) * 1.15);
    final topInset = MediaQuery.paddingOf(context).top;
    final headerHeight = topInset + rowHeight + 24;
    final bottomInset = MediaQuery.sizeOf(context).width >= _tabletWidth
        ? 32.0 + MediaQuery.paddingOf(context).bottom
        : 132.0;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.maxWidth),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (widget.slivers != null)
              CustomScrollView(
                key: PageStorageKey('page-${widget.title}'),
                controller: _scroll,
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      widget.horizontalPadding,
                      headerHeight + 16,
                      widget.horizontalPadding,
                      bottomInset,
                    ),
                    sliver: SliverMainAxisGroup(slivers: widget.slivers!),
                  ),
                ],
              )
            else
              ListView(
                key: PageStorageKey('page-${widget.title}'),
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(
                  widget.horizontalPadding,
                  headerHeight + 16,
                  widget.horizontalPadding,
                  bottomInset,
                ),
                children: widget.children,
              ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: FloatingHeader(
                key: ValueKey('pinned-backdrop-${widget.title}'),
                backgroundColor:
                    widget.backgroundColor ??
                    Theme.of(context).scaffoldBackgroundColor,
                fadeStart: 0.78,
                overhang: 20,
                child: SizedBox(
                  height: headerHeight,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      widget.horizontalPadding,
                      topInset + 12,
                      widget.horizontalPadding,
                      12,
                    ),
                    child: Column(
                      children: [
                        SizedBox(
                          height: rowHeight,
                          child:
                              widget.toolbar ??
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      widget.title,
                                      key: ValueKey(
                                        'pinned-heading-${widget.title}',
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 28,
                                        height: 1.15,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -.5,
                                      ),
                                    ),
                                  ),
                                ],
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
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({
    required this.title,
    required this.subtitle,
    required this.children,
    this.trailing,
    this.showHeading = true,
    this.navigationTitle,
    this.secondaryTitle,
  });
  final String title, subtitle;
  final List<Widget> children;
  final Widget? trailing;
  final bool showHeading;
  final String? navigationTitle;
  final String? secondaryTitle;
  @override
  Widget build(BuildContext context) => _PinnedPage(
    title: navigationTitle ?? title,
    // These overview pages have a bounded number of sections. Keep their
    // asynchronous content mounted even above the viewport, otherwise a fresh
    // loading placeholder repeatedly changes the scroll extent at the bottom.
    children: [
      Semantics(
        explicitChildNodes: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final splitHeading =
                secondaryTitle != null && constraints.maxWidth >= 940;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showHeading) ...[
                  Row(
                    crossAxisAlignment: splitHeading
                        ? CrossAxisAlignment.end
                        : CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        flex: splitHeading ? 3 : 1,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              subtitle,
                              style: TextStyle(
                                fontSize: 12,
                                letterSpacing: 1,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              title,
                              style: const TextStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -1,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (splitHeading) ...[
                        const SizedBox(width: 24),
                        Expanded(
                          flex: 2,
                          child: SizedBox(
                            height: math.max(
                              40,
                              MediaQuery.textScalerOf(context).scale(32) * 1.4,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    secondaryTitle!,
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                ?trailing,
                              ],
                            ),
                          ),
                        ),
                      ] else
                        ?trailing,
                    ],
                  ),
                  const SizedBox(height: 28),
                ],
                ...children,
              ],
            );
          },
        ),
      ),
    ],
  );
}

class _Panel extends StatelessWidget {
  const _Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(22),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Material(
      color: _settingsCard(c),
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(Radius.circular(24)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.title);
  final String title;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 14),
    child: Text(
      title,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.icon,
    required this.title,
    required this.detail,
    this.action,
  });
  final IconData icon;
  final String title, detail;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return _Panel(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: c.secondaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 34, color: c.onSecondaryContainer),
            ),
            const SizedBox(height: 22),
            Text(
              title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.onSurfaceVariant, height: 1.7),
            ),
            if (action != null) ...[const SizedBox(height: 22), action!],
          ],
        ),
      ),
    );
  }
}

class _Load<T> extends StatelessWidget {
  const _Load({
    required this.future,
    required this.builder,
    this.initialData,
    this.indicator = const AppProgress(
      CircularProgressIndicator(strokeWidth: 2),
    ),
  });
  final Widget indicator;
  final Future<T> future;
  final T? initialData;
  final Widget Function(T data) builder;
  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
    future: future,
    initialData: initialData,
    builder: (context, snap) {
      Widget content() {
        if (snap.hasError) {
          return Padding(
            key: const ValueKey('error'),
            padding: const EdgeInsets.all(24),
            child: Text('加载失败：${snap.error}'),
          );
        }
        if (!snap.hasData && snap.connectionState != ConnectionState.done) {
          return Padding(
            key: const ValueKey('loading'),
            padding: const EdgeInsets.all(40),
            child: Center(child: indicator),
          );
        }
        return KeyedSubtree(
          key: const ValueKey('data'),
          child: builder(snap.data as T),
        );
      }

      return _ContentTransition(child: content());
    },
  );
}

/// 保持当前显示的进度，在数值变化时平滑过渡到新值。
class _SmoothProgress extends StatelessWidget {
  const _SmoothProgress({
    required this.value,
    this.minHeight = 5,
    this.backgroundColor,
  });
  final double value;
  final double minHeight;
  final Color? backgroundColor;
  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: value, end: value),
        duration: _duration(context, 420),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) => AppProgress(
          LinearProgressIndicator(
            value: v,
            minHeight: minHeight,
            backgroundColor: backgroundColor,
          ),
        ),
      ),
    ),
  );
}

/// 双层进度条：底轨展示总卡片范围，中层为已规划比例，顶层为已学比例。
class _PlannedProgressBar extends StatelessWidget {
  const _PlannedProgressBar({
    required this.total,
    required this.planned,
    required this.learned,
    this.minHeight = 4,
    this.backgroundColor,
  });

  final int total, planned, learned;
  final double minHeight;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final plannedRatio = total <= 0 ? 0.0 : (planned / total).clamp(0.0, 1.0);
    final learnedRatio = total <= 0 ? 0.0 : (learned / total).clamp(0.0, 1.0);
    final duration = _duration(context, 420);
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(minHeight),
        child: SizedBox(
          height: minHeight,
          width: double.infinity,
          child: ColoredBox(
            color: backgroundColor ?? c.surfaceContainerHighest,
            child: LayoutBuilder(
              builder: (context, constraints) => Stack(
                children: [
                  _bar(
                    constraints.maxWidth,
                    plannedRatio,
                    duration,
                    c.primary.withValues(alpha: .28),
                  ),
                  _bar(constraints.maxWidth, learnedRatio, duration, c.primary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bar(double maxWidth, double ratio, Duration duration, Color color) =>
      TweenAnimationBuilder<double>(
        tween: Tween(begin: ratio, end: ratio),
        duration: duration,
        curve: Curves.easeOutCubic,
        builder: (context, v, _) => Align(
          alignment: AlignmentDirectional.centerStart,
          child: SizedBox(
            width: maxWidth * v,
            height: minHeight,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(minHeight),
              ),
            ),
          ),
        ),
      );
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, {this.icon});
  final String text;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: c.secondaryContainer.withValues(alpha: .6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: c.onSecondaryContainer),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: TextStyle(fontSize: 11, color: c.onSecondaryContainer),
          ),
        ],
      ),
    );
  }
}

Future<DateTime?> _pickGlassDate(
  BuildContext context, {
  required String title,
  required DateTime initial,
  required DateTime first,
  required DateTime last,
}) {
  var picked = DateUtils.dateOnly(initial);
  return showGlassDialog<DateTime>(
    context: context,
    builder: (context) => GlassAlertDialog(
      title: Text(title),
      scrollable: true,
      content: modern.GlassDatePicker.graphical(
        initialDateTime: DateUtils.dateOnly(initial),
        minimumDate: first,
        maximumDate: last,
        onDateTimeChanged: (day) => picked = day,
        tintColor: Theme.of(context).colorScheme.primary,
        monthNames: [for (var i = 1; i <= 12; i++) '$i月'],
        weekdayNames: const ['日', '一', '二', '三', '四', '五', '六'],
        quality: LiquidGlassScope.modernQualityOf(context),
      ),
      actions: [
        _dialogCloseAction(context),
        TextButton(
          onPressed: () => Navigator.pop(context, picked),
          child: const Text('保存'),
        ),
      ],
    ),
  );
}
