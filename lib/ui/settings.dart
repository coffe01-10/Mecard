part of 'app.dart';

class _SettingsPage extends StatelessWidget {
  const _SettingsPage({required this.store});
  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entries = <({IconData icon, String title, Widget page})>[
      (
        icon: Icons.brush_outlined,
        title: '外观与阅读',
        page: _AppearancePage(store: store),
      ),
      (
        icon: Icons.auto_stories_outlined,
        title: '学习偏好',
        page: _StudyPrefsPage(store: store),
      ),
      (
        icon: Icons.cloud_outlined,
        title: '资料与备份',
        page: _BackupPage(store: store),
      ),
      (
        icon: Icons.notifications_active_outlined,
        title: '学习提醒',
        page: _StudyReminderPage(store: store),
      ),
      (
        icon: Icons.help_outline_rounded,
        title: '帮助与反馈',
        page: const _HelpPage(),
      ),
      (icon: Icons.info_outline, title: '关于', page: _AboutPage(store: store)),
    ];
    return ColoredBox(
      color: _settingsCanvas(scheme),
      child: _PinnedPage(
        backgroundColor: _settingsCanvas(scheme),
        title: '设置',
        maxWidth: 720,
        horizontalPadding: 16,
        children: [
          for (final group in [
            (title: '偏好设置', items: entries.take(entries.length - 1).toList()),
            (title: '更多', items: entries.skip(entries.length - 1).toList()),
          ]) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 28, 16, 12),
              child: Text(
                group.title,
                style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < group.items.length; i++)
                  _SettingsLink(
                    icon: group.items[i].icon,
                    title: group.items[i].title,
                    page: group.items[i].page,
                    radius: _settingsRowRadius(i, group.items.length),
                    divided: i != group.items.length - 1,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

Route<dynamic>? _topRoute(NavigatorState navigator) {
  Route<dynamic>? top;
  navigator.popUntil((route) {
    top = route;
    return true;
  });
  return top;
}

const _settingsCorner = 28.0;

Color _settingsCanvas(ColorScheme scheme) =>
    scheme.brightness == Brightness.light
    ? scheme.surfaceContainer
    : scheme.surface;

Color _settingsCard(ColorScheme scheme) => scheme.brightness == Brightness.light
    ? scheme.surfaceContainerLowest
    : scheme.surfaceContainerHigh;

BorderRadius _settingsRowRadius(int index, int length) {
  const corner = Radius.circular(_settingsCorner);
  if (length == 1) return const BorderRadius.all(corner);
  if (index == 0) return const BorderRadius.vertical(top: corner);
  if (index == length - 1) return const BorderRadius.vertical(bottom: corner);
  return BorderRadius.zero;
}

class _SettingsLink extends StatelessWidget {
  const _SettingsLink({
    required this.icon,
    required this.title,
    required this.page,
    required this.radius,
    required this.divided,
  });

  final IconData icon;
  final String title;
  final Widget page;
  final BorderRadius radius;
  final bool divided;

  @override
  Widget build(BuildContext context) => _SettingsPageLink(
    page: page,
    radius: radius,
    builder: (onTap) => _SettingsTile(
      icon: icon,
      title: title,
      radius: radius,
      divided: divided,
      onTap: onTap,
    ),
  );
}

/// 所有层级的设置入口共享同一段行展开与返回收回动画。
class _SettingsPageLink extends StatefulWidget {
  const _SettingsPageLink({
    super.key,
    required this.page,
    required this.radius,
    required this.builder,
    this.surface = true,
  });

  final Widget page;
  final BorderRadius radius;
  final Widget Function(VoidCallback? onTap) builder;
  final bool surface;

  Widget _wrapTile(BuildContext context, Widget child) => surface
      ? Material(
          color: _settingsCard(Theme.of(context).colorScheme),
          shape: RoundedSuperellipseBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          child: child,
        )
      : child;

  @override
  State<_SettingsPageLink> createState() => _SettingsPageLinkState();
}

class _SettingsPageLinkState extends State<_SettingsPageLink> {
  final _key = GlobalKey();
  Size? _holdSize;
  Animation<double>? _closing;
  _RowExpandRoute? _opening;
  Object? _heldBy;
  late final _restoreRow = _restoreCoveredRow;

  void _hold(Size size, Object owner) {
    if (!mounted || !identical(_heldBy, owner) || _holdSize != null) return;
    setState(() => _holdSize = size);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 二级页内刚开启减少动态效果时，返回改走纯淡出，立刻恢复原行避免淡出期空白洞。
    if (MediaQuery.disableAnimationsOf(context) && _holdSize != null) {
      _closing?.removeListener(_restoreRow);
      _closing = null;
      _holdSize = null;
    }
  }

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

  @override
  void dispose() {
    _closing?.removeListener(_restoreRow);
    super.dispose();
  }

  /// 收回接近原位时，卡片仍然盖住这一行。先放回真实行，
  /// 展开层卸掉的那一帧下面就有内容，不会露出空白。
  void _restoreCoveredRow() {
    final animation = _closing;
    if (animation == null ||
        animation.status != AnimationStatus.reverse ||
        animation.value > .08) {
      return;
    }
    animation.removeListener(_restoreRow);
    _closing = null;
    if (mounted && _holdSize != null) setState(() => _holdSize = null);
  }

  Rect? _measure([NavigatorState? nav]) {
    if (!mounted || !_active) return null;
    final rowContext = _key.currentContext;
    final navigator = nav ?? Navigator.maybeOf(context);
    final navContext = navigator?.context;
    if (rowContext == null ||
        !rowContext.mounted ||
        navContext == null ||
        !navContext.mounted) {
      return null;
    }
    final box = rowContext.findRenderObject();
    final navBox = navContext.findRenderObject();
    if (box is! RenderBox ||
        navBox is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        !navBox.attached) {
      return null;
    }
    return MatrixUtils.transformRect(
      box.getTransformTo(navBox),
      Offset.zero & box.size,
    );
  }

  Future<void> _open() async {
    if (_opening?.offstage == true) return;
    final rect = _measure();
    if (rect == null || rect.width <= 0 || rect.height <= 0) {
      await _push(context, widget.page);
      return;
    }
    AppHaptics.selection(context);
    // 快速切回同一行时，上一段动画不能再恢复或清除新的占位。
    _closing?.removeListener(_restoreRow);
    _closing = null;
    final owner = _heldBy = Object();
    final link = widget;
    final row = link.builder(() {});
    // 入口与其外层材质跟随转场所在位置的实时主题。
    final closed = Builder(builder: (context) => link._wrapTile(context, row));
    final disabled = MediaQuery.disableAnimationsOf(context);
    final size = (_key.currentContext!.findRenderObject() as RenderBox).size;
    final navigator = Navigator.of(context);
    // 同一帧里先 pop 再 push 会让 Flutter 丢掉正在进行的过渡。
    // 延后一帧再展开下一行，上一段才能反向收回并与新的展开重叠。
    final top = _topRoute(navigator);
    final transitioning =
        top is _RowExpandRoute && top.animation?.isCompleted == false;
    if (transitioning && top.animation?.status == AnimationStatus.forward) {
      navigator.pop();
    }
    if (transitioning) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !identical(_heldBy, owner)) return;
        _pushExpand(navigator, closed, rect, size, disabled, owner);
      });
      return;
    }
    await _pushExpand(navigator, closed, rect, size, disabled, owner);
  }

  Future<void> _pushExpand(
    NavigatorState navigator,
    Widget closed,
    Rect rect,
    Size size,
    bool disabled,
    Object owner,
  ) async {
    final route = _RowExpandRoute(
      source: rect,
      sourceOf: () => _measure(navigator),
      closedRadius: widget.radius,
      closed: closed,
      page: widget.page,
      transition: disabled
          ? const Duration(milliseconds: 160)
          : const Duration(milliseconds: 300),
      reduceMotion: disabled,
      // 减少动态效果改走纯淡入淡出，不需要把原行藏成空白占位；
      // 正常展开时待上屏同一帧再切占位，避免点击瞬间闪白。
      onStageVisible: disabled ? null : () => _hold(size, owner),
    );
    _opening = route;
    final pushed = navigator.push(route);
    if (!disabled && !route.offstage) _hold(size, owner);
    await pushed;
    if (identical(_opening, route)) _opening = null;
    if (!mounted || !identical(_heldBy, owner)) {
      await route.completed;
      return;
    }
    if (!disabled && _holdSize != null) {
      _closing = route.animation?..addListener(_restoreRow);
    }
    // push 的 Future 在开始返回时完成；此时动画中的行仍然可见。
    await route.completed;
    if (!mounted || !identical(_heldBy, owner)) return;
    _closing?.removeListener(_restoreRow);
    _closing = null;
    if (mounted && _holdSize != null) setState(() => _holdSize = null);
  }

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(
      key: _key,
      child: _holdSize == null
          ? widget._wrapTile(context, widget.builder(_open))
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (_closing?.status == AnimationStatus.reverse) _open();
              },
              child: SizedBox.fromSize(size: _holdSize),
            ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    required this.icon,
    required this.title,
    required this.radius,
    required this.divided,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final BorderRadius radius;
  final bool divided;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = RoundedSuperellipseBorder(borderRadius: radius);
    if (LiquidGlassScope.modernOf(context)) {
      return Stack(
        children: [
          modern.GlassListTile(
            leading: Icon(icon, size: 22, color: scheme.onSurfaceVariant),
            title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
            titleStyle: TextStyle(
              fontSize: 16,
              height: 1.25,
              fontWeight: FontWeight.w500,
              color: scheme.onSurface,
            ),
            trailing: Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
            onTap: onTap,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 18,
            ),
          ),
          if (divided)
            Positioned(
              left: 54,
              right: 16,
              bottom: 0,
              child: ColoredBox(
                color: scheme.outlineVariant.withValues(alpha: .55),
                child: const SizedBox(height: 0.6),
              ),
            ),
        ],
      );
    }
    return Material(
      color: _settingsCard(scheme),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: shape,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              child: Row(
                children: [
                  Icon(icon, size: 22, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.25,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
                ],
              ),
            ),
            if (divided)
              Positioned(
                left: 54,
                right: 16,
                bottom: 0,
                child: ColoredBox(
                  color: scheme.outlineVariant.withValues(alpha: .55),
                  child: const SizedBox(height: 0.6),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 行矩形展开到整页。沿用 GPL-3.0 上游 `_OpenContainerRoute` 的节奏：300ms，
/// fastOutSlowIn；打开页在进入的 0.2-0.4 淡入，返回时在 0.8-0.6 淡出。
/// 连续点另一行时，旧路由反向收起和新路由正向展开同时进行。
class _RowExpandRoute extends PageRoute<void> {
  _RowExpandRoute({
    required this.source,
    this.sourceOf,
    required this.closedRadius,
    required this.closed,
    required this.page,
    required this.transition,
    this.reduceMotion = false,
    this.onStageVisible,
  }) : _snapshot = SnapshotController(
         allowSnapshotting: !reduceMotion && transition > Duration.zero,
       ),
       super(settings: RouteSettings(name: _pageName(page)));

  final Rect source;
  final Rect? Function()? sourceOf;
  final BorderRadius closedRadius;
  final Widget closed;
  final Widget page;
  final Duration transition;
  final bool reduceMotion;
  final VoidCallback? onStageVisible;
  late final SnapshotController _snapshot;

  static const _reducedReverse = Duration(milliseconds: 140);

  @override
  set offstage(bool value) {
    final wasOffstage = offstage;
    super.offstage = value;
    if (wasOffstage && !value) onStageVisible?.call();
  }

  /// 进场第一帧路由会把代理动画临时标成完成，用来离屏排版。
  /// 快照要跟控制器的真实进度走，不能跟这个临时状态走。
  void _syncSnapshot() {
    final nav = navigator;
    final reduced =
        reduceMotion ||
        (nav != null && MediaQuery.disableAnimationsOf(nav.context));
    final controller = super.animation;
    final moving =
        !reduced &&
        transition > Duration.zero &&
        controller != null &&
        controller.status.isAnimating &&
        controller.value > 0 &&
        controller.value < 1;
    _snapshot.allowSnapshotting = moving;
  }

  /// 上一段动画的方向。中途被反向打断时，曲线要沿用打断前的方向，
  /// 沿用上游 `_transitionWasInterrupted`：只有完整走完再折返才换曲线。
  AnimationStatus? _lastStatus;
  AnimationStatus? _currentStatus;

  bool get closing {
    final animation = this.animation;
    if (animation == null) return false;
    final interrupted =
        (_lastStatus?.isAnimating ?? false) &&
        (_currentStatus?.isAnimating ?? false);
    return animation.status == AnimationStatus.reverse && !interrupted;
  }

  @override
  Duration get transitionDuration => transition;

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? _reducedReverse : transition;

  @override
  bool get opaque => true;

  @override
  TickerFuture didPush() {
    animation!.addStatusListener((status) {
      _lastStatus = _currentStatus;
      _currentStatus = status;
    });
    super.animation!.addListener(_syncSnapshot);
    // 监听要先于首次 forward，中途折返才能认出上一段仍在播放。
    return super.didPush();
  }

  @override
  bool didPop(void result) {
    final nav = navigator;
    if (nav != null && MediaQuery.disableAnimationsOf(nav.context)) {
      controller?.reverseDuration = _reducedReverse;
    }
    return super.didPop(result);
  }

  @override
  void dispose() {
    super.animation?.removeListener(_syncSnapshot);
    _snapshot.dispose();
    super.dispose();
  }

  @override
  bool get barrierDismissible => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  /// 默认遮罩会铺满整页并吃掉点击。展开途中只由卡片本身接点击。
  @override
  Widget buildModalBarrier() => const SizedBox.shrink();

  @override
  bool get maintainState => true;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => page;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduceMotion || MediaQuery.disableAnimationsOf(context)) {
      final eased = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return IgnorePointer(
        ignoring: animation.status == AnimationStatus.reverse,
        child: FadeTransition(opacity: eased, child: child),
      );
    }
    return _RowExpandTransition(
      route: this,
      animation: animation,
      // 展开完成后入口可能已被懒列表移出树；此时无需再测量返回位置。
      source: animation.isCompleted ? source : sourceOf?.call() ?? source,
      closedRadius: closedRadius,
      closed: closed,
      open: SnapshotWidget(controller: _snapshot, child: child),
    );
  }
}

class _RowExpandTransition extends StatelessWidget {
  const _RowExpandTransition({
    required this.route,
    required this.animation,
    required this.source,
    required this.closedRadius,
    required this.closed,
    required this.open,
  });

  final _RowExpandRoute route;
  final Animation<double> animation;
  final Rect source;
  final BorderRadius closedRadius;
  final Widget closed;
  final Widget open;

  double _progress() {
    final t = animation.value;
    if (t == 0 || t == 1) return t;
    final curve = route.closing
        ? Curves.fastOutSlowIn.flipped
        : Curves.fastOutSlowIn;
    return curve.transform(t);
  }

  double _fade() {
    if (animation.value == 1 && !route.closing) return 1;
    final start = route.closing ? 0.5 : 0.15;
    return ((animation.value - start) / 0.35).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final defaultTextStyle = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurface,
      decoration: TextDecoration.none,
    );
    return AnimatedBuilder(
      animation: animation,
      child: RepaintBoundary(child: open),
      builder: (context, openPage) {
        return LayoutBuilder(
          builder: (context, constraints) {
            if (!constraints.hasBoundedWidth || !constraints.hasBoundedHeight) {
              return openPage!;
            }
            final full = Offset.zero & constraints.biggest;
            final progress = _progress();
            final rect = Rect.lerp(source, full, progress)!;
            final radius = BorderRadius.lerp(
              closedRadius,
              BorderRadius.zero,
              progress,
            )!;
            final fade = _fade();
            final shape = RoundedSuperellipseBorder(borderRadius: radius);
            // 仅当入口本身是紧凑小按钮（宽度不足整屏一半）时限制放大倍率，避免畸变拉伸；
            // 整行设置卡片或宽卡片仍按原比例平滑铺展。
            final rawScale = source.width == 0
                ? 1.0
                : rect.width / source.width;
            final scale = source.width < full.width * 0.5
                ? rawScale.clamp(1.0, 1.18)
                : rawScale;
            final surfaceColor = Color.lerp(
              _settingsCard(scheme),
              _settingsCanvas(scheme),
              progress,
            )!;
            // 卡片还没铺满时不接点击，下面被盖住的行仍能点到。
            return IgnorePointer(
              ignoring: progress < 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // 保持 Positioned 槽位稳定，避免 progress 跨越 1 时重建 closed 与 open 子树。
                  if (progress >= 1)
                    const Positioned.fill(
                      key: ValueKey('row-expand-barrier'),
                      child: ModalBarrier(
                        color: Colors.transparent,
                        dismissible: false,
                      ),
                    ),
                  Positioned.fromRect(
                    key: const ValueKey('row-expand-card'),
                    rect: rect,
                    child: ClipPath(
                      clipBehavior: progress == 1 ? Clip.none : Clip.antiAlias,
                      clipper: ShapeBorderClipper(shape: shape),
                      child: ColoredBox(
                        color: surfaceColor,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            const Positioned.fill(
                              child: AbsorbPointer(child: SizedBox.expand()),
                            ),
                            OverflowBox(
                              alignment: Alignment.topLeft,
                              minWidth: source.width,
                              maxWidth: source.width,
                              minHeight: source.height,
                              maxHeight: source.height,
                              child: Transform.scale(
                                alignment: Alignment.topLeft,
                                scale: scale,
                                child: ExcludeFocus(
                                  child: ExcludeSemantics(
                                    child: Offstage(
                                      offstage: fade == 1,
                                      child: Opacity(
                                        opacity: (1 - fade).clamp(0.0, 1.0),
                                        child: RepaintBoundary(
                                          child: Material(
                                            color: Colors.transparent,
                                            surfaceTintColor:
                                                Colors.transparent,
                                            textStyle: defaultTextStyle,
                                            child: IgnorePointer(child: closed),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            OverflowBox(
                              alignment: Alignment.topLeft,
                              minWidth: full.width,
                              maxWidth: full.width,
                              minHeight: full.height,
                              maxHeight: full.height,
                              child: IgnorePointer(
                                ignoring: fade == 0,
                                child: Opacity(opacity: fade, child: openPage),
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
    );
  }
}

class _SettingsScaffold extends StatelessWidget {
  const _SettingsScaffold({
    required this.title,
    required this.body,
    this.actions,
    this.bottomNavigationBar,
    this.showBack = true,
  });
  final String title;
  final Widget body;
  final List<Widget>? actions;
  final Widget? bottomNavigationBar;
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    final background = _settingsCanvas(Theme.of(context).colorScheme);
    return Scaffold(
      backgroundColor: background,
      extendBodyBehindAppBar: true,
      extendBody: bottomNavigationBar != null,
      appBar: AppBar(
        clipBehavior: Clip.none,
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        flexibleSpace: FloatingHeader(
          backgroundColor: background,
          overhang: 16,
          child: const SizedBox.expand(),
        ),
        title: Text(title),
        leadingWidth: showBack ? 76 : 0,
        titleSpacing: showBack ? 0 : 16,
        leading: showBack ? _appearanceBack(context) : null,
        actions: actions,
      ),
      body: body,
      bottomNavigationBar: bottomNavigationBar,
    );
  }
}

const _settingsDivider = Divider(height: 1, indent: 16, endIndent: 16);

Widget _settingsFootnote(BuildContext context, String text) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
  child: Text(
    text,
    style: TextStyle(
      fontSize: 12,
      height: 1.6,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  ),
);

EdgeInsets _settingsContentPadding(BuildContext context) => EdgeInsets.fromLTRB(
  16,
  MediaQuery.paddingOf(context).top + kToolbarHeight + 8,
  16,
  40 + MediaQuery.paddingOf(context).bottom,
);

class _SettingsDetail extends StatelessWidget {
  const _SettingsDetail({
    required this.title,
    required this.child,
    this.actions,
  });
  final String title;
  final Widget child;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    return _SettingsScaffold(
      title: title,
      actions: actions,
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: _settingsContentPadding(context),
            children: [child],
          ),
        ),
      ),
    );
  }
}

class _StudyPrefsPage extends StatefulWidget {
  const _StudyPrefsPage({required this.store});
  final AppStore store;
  @override
  State<_StudyPrefsPage> createState() => _StudyPrefsPageState();
}

class _StudyPrefsPageState extends State<_StudyPrefsPage> {
  @override
  void initState() {
    super.initState();
    widget.store.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.store.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.store.preferences;
    final c = Theme.of(context).colorScheme;
    const divider = Divider(height: 1, indent: 16, endIndent: 16);

    Widget trailingValue(String label, {bool enabled = true}) {
      final color = enabled
          ? c.onSurfaceVariant
          : c.onSurface.withValues(alpha: .38);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 14,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right_rounded, size: 18, color: color),
        ],
      );
    }

    return _SettingsDetail(
      title: '学习偏好',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _AppearanceHeader('计划与模板', Icons.tune_rounded, top: 4),
          _AppearanceCard(
            child: Column(
              children: [
                _LearningPlanLink(
                  store: widget.store,
                  embedded: true,
                  radius: const BorderRadius.vertical(top: Radius.circular(24)),
                ),
                _settingsDivider,
                _SettingsPageLink(
                  page: _DeckPresetsPage(store: widget.store),
                  radius: const BorderRadius.vertical(
                    bottom: Radius.circular(24),
                  ),
                  builder: (open) => _StatusEntryTile(
                    icon: Icons.tune_rounded,
                    title: '牌组选项预设',
                    subtitle: '跨牌组复用学习设置',
                    onTap: open,
                  ),
                ),
              ],
            ),
          ),
          _AlgorithmPlanSection(store: widget.store),
          _AppearanceCard(
            child: Column(
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  title: const Text('新牌组每日新学上限'),
                  trailing: trailingValue('${p.defaultLimit} 张'),
                  onTap: () => _action(context, () async {
                    final value = await _textPrompt(
                      context,
                      '默认每日新学上限',
                      initial: '${p.defaultLimit}',
                    );
                    if (value == null) return;
                    final n = int.tryParse(value);
                    if (n == null || n < 0) {
                      throw const FormatException('请输入非负整数');
                    }
                    p.defaultLimit = n;
                    await widget.store.savePreferences();
                  }),
                ),
                divider,
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  title: const Text('新牌组每日复习上限'),
                  trailing: trailingValue(
                    p.defaultReviewLimit == null
                        ? '不限'
                        : '${p.defaultReviewLimit} 张',
                  ),
                  onTap: () => _action(context, () async {
                    final value = await _textPrompt(
                      context,
                      '默认每日复习上限',
                      initial: '${p.defaultReviewLimit ?? ''}',
                      hint: '留空不限，0 为不安排',
                    );
                    if (value == null) return;
                    final n = int.tryParse(value);
                    if (value.isNotEmpty && (n == null || n < 0)) {
                      throw const FormatException('请输入非负整数，或留空表示不限');
                    }
                    p.defaultReviewLimit = n;
                    await widget.store.savePreferences();
                  }),
                ),
                divider,
                _AppearanceMenu(
                  title: '巩固重学间隔',
                  value: '${p.relearnGap}',
                  options: const {
                    '1': '间隔 1 张',
                    '3': '间隔 3 张',
                    '5': '间隔 5 张',
                    '10': '间隔 10 张',
                  },
                  onChanged: (v) => _action(context, () async {
                    p.relearnGap = int.parse(v);
                    await widget.store.savePreferences();
                  }),
                ),
                divider,
                _AppearanceMenu<String>(
                  title: '新卡穿插方式',
                  value: p.newCardOrder,
                  options: const {
                    'reviewFirst': '先复习',
                    'mixed': '穿插',
                    'newFirst': '先新学',
                  },
                  onChanged: (value) => _action(context, () async {
                    p.newCardOrder = value;
                    await widget.store.savePreferences();
                  }),
                ),
                divider,
                _AppearanceMenu(
                  title: '新的一天开始于',
                  value: p.dayStartHour,
                  options: const {0: '0:00', 2: '2:00', 4: '4:00', 6: '6:00'},
                  onChanged: (v) => _action(context, () async {
                    p.dayStartHour = v;
                    await widget.store.savePreferences();
                  }),
                ),
                divider,
                GlassSwitchListTile(
                  title: const Text('复习间隔错峰（Fuzz）'),
                  value: p.enableFuzz,
                  onChanged: (v) => _action(context, () async {
                    p.enableFuzz = v;
                    await widget.store.savePreferences();
                  }),
                ),
                divider,
                GlassSwitchListTile(
                  title: const Text('同源兄弟卡同日自动搁置'),
                  value: p.burySiblings,
                  onChanged: (v) => _action(context, () async {
                    p.burySiblings = v;
                    await widget.store.savePreferences();
                  }),
                ),
                divider,
                _AppearanceMenu<int>(
                  title: '单卡计时上限',
                  value: p.maxAnswerSeconds,
                  options: {
                    30: '30 秒',
                    60: '60 秒',
                    120: '2 分钟',
                    300: '5 分钟',
                    0: '不限制',
                    if (![0, 30, 60, 120, 300].contains(p.maxAnswerSeconds))
                      p.maxAnswerSeconds: '${p.maxAnswerSeconds} 秒',
                  },
                  onChanged: (v) => _action(context, () async {
                    p.maxAnswerSeconds = v;
                    await widget.store.savePreferences();
                  }),
                ),
              ],
            ),
          ),
          _AppearanceHeader('反复遗忘标记', Icons.label_outline_rounded),
          _AppearanceCard(
            child: Column(
              children: [
                _AppearanceMenu<int>(
                  title: '反复遗忘自动标记',
                  value: p.leechThreshold,
                  options: {
                    0: '关闭',
                    4: '忘记 4 次',
                    8: '忘记 8 次',
                    12: '忘记 12 次',
                    16: '忘记 16 次',
                    if (![0, 4, 8, 12, 16].contains(p.leechThreshold))
                      p.leechThreshold: '忘记 ${p.leechThreshold} 次',
                  },
                  onChanged: (v) => _action(context, () async {
                    p.leechThreshold = v;
                    await widget.store.savePreferences();
                    final count = await widget.store.tagExistingLeeches();
                    if (context.mounted && count > 0) {
                      _toast(context, '已标记 $count 张反复遗忘卡片');
                    }
                  }),
                ),
                divider,
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  title: const Text('标记已有反复遗忘卡片'),
                  trailing: trailingValue(
                    p.leechThreshold == 0 ? '未开启' : '立即检查',
                    enabled: p.leechThreshold != 0,
                  ),
                  enabled: p.leechThreshold != 0,
                  onTap: p.leechThreshold == 0
                      ? null
                      : () => _action(context, () async {
                          final count = await widget.store.tagExistingLeeches();
                          if (context.mounted) {
                            _toast(context, '新增标记 $count 张卡片');
                          }
                        }),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              '累计正式复习“忘记”达阈值时自动加标，不暂停学习。',
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: c.onSurfaceVariant,
              ),
            ),
          ),
          _AppearanceHeader('卡片与交互', Icons.touch_app_outlined),
          _AppearanceCard(
            child: Column(
              children: [
                GlassSwitchListTile(
                  title: const Text('触感反馈'),
                  subtitle: const Text('在翻卡评分、开关菜单与关键操作时轻触震动'),
                  value: p.studyHaptics,
                  onChanged: (v) => _action(context, () async {
                    p.studyHaptics = v;
                    if (v) AppHaptics.lightIf(true);
                    await widget.store.savePreferences();
                  }),
                ),
                divider,
                GlassSwitchListTile(
                  title: const Text('显示学习进度'),
                  value: p.showStudyProgress,
                  onChanged: (v) => _action(context, () async {
                    p.showStudyProgress = v;
                    await widget.store.savePreferences();
                  }),
                ),
                divider,
                GlassSwitchListTile(
                  title: const Text('显示回忆提示'),
                  value: p.showRecallHint,
                  onChanged: (v) => _action(context, () async {
                    p.showRecallHint = v;
                    await widget.store.savePreferences();
                  }),
                ),
                divider,
                GlassSwitchListTile(
                  title: const Text('显示单卡实时计时器'),
                  value: p.showCardTimer,
                  onChanged: (v) => _action(context, () async {
                    p.showCardTimer = v;
                    await widget.store.savePreferences();
                  }),
                ),
                divider,
                _AppearanceMenu<int>(
                  title: '自动揭晓倒计时',
                  value: p.autoRevealSeconds,
                  options: const {
                    0: '关闭',
                    10: '10 秒',
                    20: '20 秒',
                    30: '30 秒',
                    60: '60 秒',
                  },
                  onChanged: (v) => _action(context, () async {
                    p.autoRevealSeconds = v;
                    await widget.store.savePreferences();
                  }),
                ),
              ],
            ),
          ),
          _AppearanceHeader('专项练习默认值', Icons.school_outlined),
          _AppearanceCard(
            child: Column(
              children: [
                _AppearanceMenu<String>(
                  title: '每轮练习数量',
                  value: '${p.practiceLimit}',
                  options: {
                    '10': '10 张',
                    '20': '20 张',
                    '30': '30 张',
                    '50': '50 张',
                    if (!const [10, 20, 30, 50].contains(p.practiceLimit))
                      '${p.practiceLimit}': '${p.practiceLimit} 张',
                    'custom': '自定义…',
                  },
                  onChanged: (value) => _action(context, () async {
                    if (value == 'custom') {
                      final raw = await _textPrompt(
                        context,
                        '自定义每轮练习数量',
                        initial: '${p.practiceLimit}',
                        hint: '输入 1–500 之间的整数',
                      );
                      if (raw == null || raw.trim().isEmpty) return;
                      final n = int.tryParse(raw.trim());
                      if (n == null || n < 1 || n > 500) {
                        throw const FormatException('请输入 1–500 之间的整数');
                      }
                      p.practiceLimit = n;
                    } else {
                      p.practiceLimit = int.parse(value);
                    }
                    await widget.store.savePreferences();
                  }),
                ),
                divider,
                GlassSwitchListTile(
                  title: const Text('默认随机顺序'),
                  value: p.practiceShuffle,
                  onChanged: (value) => _action(context, () async {
                    p.practiceShuffle = value;
                    await widget.store.savePreferences();
                  }),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String _formatDateTime(DateTime? value) {
  if (value == null) return '无记录';
  final local = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
}

/// 恢复备份前的摘要对比防呆弹窗，本地与 WebDAV 恢复共用。
Future<bool> _confirmRestoreWithSummary(
  BuildContext context,
  AppStore store,
  Uint8List bytes, {
  required String title,
  String? sourceName,
}) async {
  final remote = await store.inspectBackup(bytes);
  final local = await store.localSummary();
  if (!context.mounted) return false;

  final olderStudy =
      remote.lastStudiedAt != null &&
      local.lastStudiedAt != null &&
      remote.lastStudiedAt!.isBefore(local.lastStudiedAt!);
  final remoteEmptyButLocalStudied =
      remote.lastStudiedAt == null && local.lastStudiedAt != null;
  final fewerCards = remote.cardCount < local.cardCount;
  final fewerReviews = remote.reviewCount < local.reviewCount;
  final hasWarning =
      olderStudy || remoteEmptyButLocalStudied || fewerCards || fewerReviews;

  final warnings = <String>[
    if (olderStudy || remoteEmptyButLocalStudied)
      '备份中的最近学习时间早于本机，恢复后会覆盖本机较新的学习进度。',
    if (fewerCards) '备份卡片数（${remote.cardCount}）少于本机（${local.cardCount}）。',
    if (fewerReviews)
      '备份复习记录数（${remote.reviewCount}）少于本机（${local.reviewCount}）。',
  ];

  Widget row(String label, String incoming, String current, ColorScheme c) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              flex: 4,
              child: Text(
                label,
                style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
              ),
            ),
            Expanded(
              flex: 4,
              child: Text(
                incoming,
                textAlign: TextAlign.end,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Expanded(
              flex: 4,
              child: Text(
                current,
                textAlign: TextAlign.end,
                style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );

  final confirmed = await showGlassDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final c = Theme.of(dialogContext).colorScheme;
      return GlassAlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 320,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (sourceName != null && sourceName.isNotEmpty) ...[
                  Text(
                    sourceName,
                    style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  '格式 v${remote.version}${remote.createdAt == null ? '' : ' · 备份于 ${_formatDateTime(remote.createdAt)}'}',
                  style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Expanded(
                      flex: 4,
                      child: Text(
                        '项目',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 4,
                      child: Text(
                        '待恢复备份',
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: c.primary,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 4,
                      child: Text(
                        '当前本机',
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const Divider(height: 12),
                row('牌组数', '${remote.deckCount}', '${local.deckCount}', c),
                row('卡片总数', '${remote.cardCount}', '${local.cardCount}', c),
                row('复习记录', '${remote.reviewCount}', '${local.reviewCount}', c),
                row('媒体文件', '${remote.mediaCount}', '${local.mediaCount}', c),
                const SizedBox(height: 8),
                Text(
                  '备份最近学习：${_formatDateTime(remote.lastStudiedAt)}\n'
                  '本机最近学习：${_formatDateTime(local.lastStudiedAt)}',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: c.onSurfaceVariant,
                  ),
                ),
                if (hasWarning) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: ShapeDecoration(
                      color: c.errorContainer.withValues(alpha: .55),
                      shape: RoundedSuperellipseBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: c.error.withValues(alpha: .4)),
                      ),
                    ),
                    child: Text(
                      warnings.join('\n'),
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: c.onErrorContainer,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  '恢复前的数据会自动保留在“导出恢复前的资料”中。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: c.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          _dialogActions(
            dialogContext,
            confirmLabel: hasWarning ? '仍要覆盖恢复' : '确认恢复',
            destructive: hasWarning,
            onCancel: () => Navigator.pop(dialogContext, false),
            onConfirm: () => Navigator.pop(dialogContext, true),
          ),
        ],
      );
    },
  );
  return confirmed == true;
}

class _BackupPage extends StatefulWidget {
  const _BackupPage({required this.store});
  final AppStore store;
  @override
  State<_BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<_BackupPage> {
  bool _working = false;
  late Future<bool> _hasRecoveryBackup = widget.store.hasRecoveryBackup();
  late Future<StorageUsage> _storageUsage = widget.store.storageUsage();

  void _refreshRecoveryState() {
    _hasRecoveryBackup = widget.store.hasRecoveryBackup();
    _storageUsage = widget.store.storageUsage();
  }

  Future<void> _backupTask(Future<void> Function() callback) async {
    if (_working) return;
    setState(() => _working = true);
    await _action(context, callback);
    if (mounted) {
      setState(() {
        _working = false;
        _refreshRecoveryState();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return _SettingsDetail(
      title: '资料与备份',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _AppearanceHeader('备份与同步', Icons.backup_outlined, top: 4),
          _AppearanceCard(
            child: Column(
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  enabled: !_working,
                  leading: const Icon(Icons.save_alt_rounded),
                  title: const Text('导出完整备份'),
                  subtitle: const Text('Backup v2 · 媒体独立打包'),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: () => _backupTask(() async {
                    await _saveBytes(
                      'mecard-${dayKey(DateTime.now())}.zip',
                      await widget.store.backup(),
                    );
                  }),
                ),
                _settingsDivider,
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  enabled: !_working,
                  leading: const Icon(Icons.restore_page_outlined),
                  title: const Text('从备份恢复'),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: () => _backupTask(() async {
                    final result = await FilePicker.platform.pickFiles(
                      type: FileType.custom,
                      allowedExtensions: ['zip'],
                      withData: true,
                    );
                    final file = result?.files.firstOrNull;
                    final bytes = file?.bytes;
                    if (bytes == null || !context.mounted) return;
                    if (!await _confirmRestoreWithSummary(
                      context,
                      widget.store,
                      bytes,
                      title: '恢复这份备份？',
                      sourceName: file?.name,
                    )) {
                      return;
                    }
                    await widget.store.restore(bytes);
                    await StudyReminders.sync();
                    if (context.mounted) _toast(context, '已恢复资料、图片和学习进度');
                  }),
                ),
                FutureBuilder<bool>(
                  future: _hasRecoveryBackup,
                  builder: (context, snapshot) {
                    if (snapshot.data != true) return const SizedBox.shrink();
                    return Column(
                      children: [
                        _settingsDivider,
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                          ),
                          enabled: !_working,
                          leading: const Icon(Icons.history_rounded),
                          title: const Text('导出恢复前的资料'),
                          trailing: IconButton(
                            tooltip: '清除恢复前资料',
                            onPressed: _working
                                ? null
                                : () async {
                                    if (!await _confirm(
                                      context,
                                      '清除恢复前的资料？',
                                      '将删除恢复前保留的临时备份，当前资料与学习记录不受影响。',
                                      destructive: true,
                                    )) {
                                      return;
                                    }
                                    if (!context.mounted) return;
                                    await _backupTask(() async {
                                      await widget.store.clearRecoveryBackup();
                                      if (context.mounted) {
                                        _toast(context, '已清除恢复前资料');
                                      }
                                    });
                                  },
                            icon: const Icon(Icons.delete_outline_rounded),
                          ),
                          onTap: () => _backupTask(() async {
                            final saved = await widget.store
                                .readRecoveryBackupBytes();
                            if (saved != null) {
                              await _saveBytes(
                                'mecard-before-restore.zip',
                                saved,
                              );
                            }
                          }),
                        ),
                      ],
                    );
                  },
                ),
                _Reveal(
                  visible: _working,
                  child: const Padding(
                    padding: EdgeInsets.all(16),
                    child: AppProgress(LinearProgressIndicator()),
                  ),
                ),
                _settingsDivider,
                _SettingsPageLink(
                  page: _WebDavPage(store: widget.store),
                  radius: const BorderRadius.vertical(
                    bottom: Radius.circular(24),
                  ),
                  builder: (onTap) => ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    enabled: !_working,
                    leading: const Icon(Icons.cloud_outlined),
                    title: const Text('WebDAV 备份'),
                    subtitle: const Text('增量同步、自动同步与端到端加密'),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                    onTap: _working ? null : onTap,
                  ),
                ),
              ],
            ),
          ),
          const _AppearanceHeader('存储与维护', Icons.storage_outlined, top: 20),
          FutureBuilder<StorageUsage>(
            future: _storageUsage,
            builder: (context, snapshot) {
              final usage = snapshot.data;
              return _AppearanceCard(
                child: Column(
                  children: [
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                      ),
                      leading: const Icon(Icons.storage_outlined),
                      title: const Text('本地存储占用'),
                      subtitle: Text(
                        usage == null
                            ? '正在统计空间占用…'
                            : '数据库 ${_formatBytes(usage.databaseBytes)} · 媒体 ${_formatBytes(usage.mediaBytes)}（${usage.mediaCount} 个）'
                                  '${usage.recoveryBackupBytes > 0 ? '\n恢复前临时备份 ${_formatBytes(usage.recoveryBackupBytes)}' : ''}'
                                  '${usage.orphanMediaCount > 0 ? '\n可回收孤立媒体 ${usage.orphanMediaCount} 个（${_formatBytes(usage.orphanMediaBytes)}）' : ''}',
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                    _settingsDivider,
                    _LibraryHealthEntry(
                      store: widget.store,
                      enabled: !_working,
                      onRepaired: () {
                        if (mounted) setState(_refreshRecoveryState);
                      },
                    ),
                    _settingsDivider,
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                      ),
                      enabled: !_working,
                      leading: const Icon(Icons.cleaning_services_outlined),
                      title: const Text('清除缓存'),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                      ),
                      onTap: () => _maintenance(reset: false),
                    ),
                    _settingsDivider,
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                      ),
                      enabled: !_working,
                      leading: Icon(Icons.restart_alt_rounded, color: c.error),
                      title: Text('重置数据', style: TextStyle(color: c.error)),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                      ),
                      onTap: () => _maintenance(reset: true),
                    ),
                  ],
                ),
              );
            },
          ),
          const _AppearanceHeader(
            '多资料空间',
            Icons.switch_account_outlined,
            top: 20,
          ),
          _AppearanceCard(
            child: _SettingsPageLink(
              page: const _ProfilesPage(),
              radius: BorderRadius.circular(24),
              builder: (onTap) => ListenableBuilder(
                listenable: ProfileManager.instance,
                builder: (_, _) => _StatusEntryTile(
                  icon: Icons.switch_account_outlined,
                  title: '资料档案（Profiles）',
                  badge: ProfileManager.instance.activeProfile.name,
                  subtitle: '隔离多套学习空间、进度与设置',
                  onTap: _working ? null : onTap,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _maintenance({required bool reset}) async {
    final done = await showGlassDialog<bool>(
      context: context,
      builder: (_) => _DataMaintenanceDialog(store: widget.store, reset: reset),
    );
    if (done == true && mounted) {
      setState(_refreshRecoveryState);
      _toast(context, reset ? '已重置本机数据' : '缓存与孤立媒体已清理');
    }
  }
}

/// 多配置文件 / 多资料档案管理页：新建、重命名、切换与删除独立 SQLite 资料库。
class _ProfilesPage extends StatefulWidget {
  const _ProfilesPage();

  @override
  State<_ProfilesPage> createState() => _ProfilesPageState();
}

class _ProfilesPageState extends State<_ProfilesPage> {
  @override
  void initState() {
    super.initState();
    unawaited(ProfileManager.instance.load());
  }

  Future<void> _createProfile(BuildContext context, ProfileManager manager) =>
      _action(context, () async {
        final name = await _textPrompt(
          context,
          '新建资料档案',
          hint: '例如：考研冲刺 / 英语精读 / 家人档案',
        );
        if (name == null || name.trim().isEmpty) return;
        final created = await manager.createProfile(name);
        if (!context.mounted) return;
        final switchNow = await _confirm(
          context,
          '档案「${created.name}」已创建',
          '是否立即切换到新档案开始使用？',
        );
        if (switchNow) {
          await manager.switchProfile(created.id);
        }
      });

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final manager = ProfileManager.instance;
    return _SettingsDetail(
      title: '资料档案',
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: _GlassToolbar(
            children: [
              IconButton(
                tooltip: '新建资料档案',
                icon: const Icon(Icons.add_rounded),
                onPressed: () => _createProfile(context, manager),
              ),
            ],
          ),
        ),
      ],
      child: ListenableBuilder(
        listenable: manager,
        builder: (context, _) {
          final items = manager.profiles;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _AppearanceHeader(
                '全部资料档案',
                Icons.switch_account_outlined,
                top: 4,
              ),
              _AppearanceCard(
                child: Column(
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) _settingsDivider,
                      Builder(
                        builder: (context) {
                          final profile = items[i];
                          final active = profile.id == manager.activeId;
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            leading: Icon(
                              active
                                  ? Icons.check_circle_rounded
                                  : Icons.account_circle_outlined,
                              color: active ? c.primary : c.onSurfaceVariant,
                            ),
                            title: Text(
                              profile.name,
                              style: TextStyle(
                                fontWeight: active
                                    ? FontWeight.w700
                                    : FontWeight.normal,
                              ),
                            ),
                            subtitle: Text(
                              active
                                  ? '当前正在使用'
                                  : profile.isDefault
                                  ? '主资料库 · 点击切换'
                                  : '独立资料库 · 点击切换',
                              style: TextStyle(
                                fontSize: 12,
                                color: active ? c.primary : c.onSurfaceVariant,
                              ),
                            ),
                            onTap: active
                                ? null
                                : () => _action(context, () async {
                                    await manager.switchProfile(profile.id);
                                  }),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: '重命名档案',
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 20,
                                  ),
                                  onPressed: () => _action(context, () async {
                                    final next = await _textPrompt(
                                      context,
                                      '重命名资料档案',
                                      initial: profile.name,
                                    );
                                    if (next == null || next.trim().isEmpty) {
                                      return;
                                    }
                                    await manager.renameProfile(
                                      profile.id,
                                      next,
                                    );
                                  }),
                                ),
                                if (!profile.isDefault)
                                  IconButton(
                                    tooltip: '删除档案',
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 20,
                                    ),
                                    onPressed: () => _action(context, () async {
                                      if (!await _confirm(
                                        context,
                                        '删除档案「${profile.name}」？',
                                        '该档案下的所有牌组、卡片和学习记录将被永久删除且无法恢复。',
                                        destructive: true,
                                      )) {
                                        return;
                                      }
                                      await manager.deleteProfile(profile.id);
                                    }),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              _settingsFootnote(
                context,
                '每个档案拥有完全独立的牌组、卡片、学习进度与外观设置，适合区分个人考研、语言学习或家庭共用设备。点击右上角 + 可新增档案。',
              ),
            ],
          );
        },
      ),
    );
  }
}
