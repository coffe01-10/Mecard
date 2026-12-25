part of 'app.dart';

typedef _TodayData = ({
  Map<String, dynamic> overview,
  List<DeckData> decks,
  Map<String, Map<String, int>> countsByDeck,
  PracticeSession? practice,
  bool webDavConfigured,
  LearningPlanSummary learningPlan,
  List<({DeckData deck, ExamProgress progress})> examPlans,
  int revision,
});

class _TodayPage extends StatefulWidget {
  const _TodayPage({
    required this.store,
    required this.onLibrary,
    this.active = true,
  });
  final AppStore store;
  final VoidCallback onLibrary;
  final bool active;

  @override
  State<_TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends State<_TodayPage> {
  Future<_TodayData>? _future;
  int? _loadedRevision;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    widget.store.dataRevision.addListener(_onDataChanged);
    _refresh();
  }

  @override
  void didUpdateWidget(_TodayPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.dataRevision.removeListener(_onDataChanged);
      widget.store.dataRevision.addListener(_onDataChanged);
      _loadedRevision = null;
      _dirty = true;
    }
    if (widget.active &&
        (_dirty ||
            _loadedRevision != widget.store.revision ||
            _future == null)) {
      _refresh();
    }
  }

  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (!widget.active) {
      _dirty = true;
      return;
    }
    if (_loadedRevision == widget.store.revision) return;
    setState(_refresh);
  }

  void _refresh() {
    _dirty = false;
    final revision = widget.store.revision;
    _loadedRevision = revision;
    _future = () async {
      final results = await Future.wait([
        widget.store.overview(),
        widget.store.decks(),
        widget.store.countsByDeck(),
        widget.store.practiceSession(),
        widget.store.setting(AppStore.webDavSetting),
        widget.store.learningPlan(),
        widget.store.examPlans(),
      ]);
      final webDavRaw = results[4] as String?;
      return (
        overview: results[0] as Map<String, dynamic>,
        decks: results[1] as List<DeckData>,
        countsByDeck: results[2] as Map<String, Map<String, int>>,
        practice: results[3] as PracticeSession?,
        webDavConfigured: webDavRaw != null && webDavRaw.isNotEmpty,
        learningPlan: results[5] as LearningPlanSummary,
        examPlans: results[6] as List<({DeckData deck, ExamProgress progress})>,
        revision: revision,
      );
    }();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final onLibrary = widget.onLibrary;
    final now = DateTime.now();
    final c = Theme.of(context).colorScheme;
    return _Load<_TodayData>(
      future: _future!,
      indicator: const StartupIndicator(),
      builder: (today) {
        final data = today.overview;
        final decks = today.decks;
        final session = today.practice;
        final remaining = data['remaining'] as int,
            completed = data['completed'] as int;
        final hasCards = (data['totalCards'] as int) > 0;
        final started = data['started'] as int;
        final firstPassTotal =
            started + (data['review'] as int) + (data['new'] as int);
        return _Page(
          navigationTitle: '今日',
          title: '让记忆，慢慢生长',
          subtitle:
              '${now.month} 月 ${now.day} 日  ·  星期${['一', '二', '三', '四', '五', '六', '日'][now.weekday - 1]}',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (today.webDavConfigured) ...[
                ValueListenableBuilder<bool>(
                  valueListenable: WebDavSyncService.syncingFor(store),
                  builder: (context, syncing, _) => _GlassToolbar(
                    children: [
                      IconButton(
                        tooltip: syncing ? '正在增量同步…' : '立即 WebDAV 增量同步',
                        onPressed: syncing
                            ? null
                            : () => _action(context, () async {
                                final report =
                                    await WebDavSyncService.tryAutoSync(
                                      store,
                                      trigger: 'manual',
                                    );
                                if (context.mounted && report != null) {
                                  _toast(context, report.summary());
                                }
                              }),
                        icon: syncing
                            ? const SizedBox.square(
                                dimension: 18,
                                child: AppProgress(
                                  CircularProgressIndicator(strokeWidth: 2),
                                ),
                              )
                            : const Icon(Icons.cloud_sync_outlined),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
              ],
              const _BrandMark(),
            ],
          ),
          secondaryTitle: '我的学习空间',
          children: [
            _AdaptiveColumns(
              stackedSecondaryHeading: const _SectionLabel('我的学习空间'),
              primary: [
                _TouchTiltCard(
                  child: Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(32),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          c.primaryContainer,
                          c.secondaryContainer.withValues(alpha: .65),
                        ],
                      ),
                    ),
                    child: Stack(
                      children: [
                        Positioned(
                          right: -48,
                          top: -54,
                          child: IgnorePointer(
                            child: CustomPaint(
                              size: const Size(270, 270),
                              painter: _OrbitPainter(
                                c.primary.withValues(alpha: .11),
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(26),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.auto_awesome_outlined,
                                    size: 17,
                                    color: c.onPrimaryContainer,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '今日焦点',
                                      style: TextStyle(
                                        fontSize: 12,
                                        letterSpacing: 1.2,
                                        fontWeight: FontWeight.w600,
                                        color: c.onPrimaryContainer,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 24),
                              Text(
                                remaining > 0
                                    ? '$remaining'
                                    : completed > 0
                                    ? '做得很好'
                                    : '从一张卡开始',
                                style: TextStyle(
                                  fontSize: remaining > 0 ? 64 : 32,
                                  height: 1.15,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -2,
                                  color: c.onPrimaryContainer,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                remaining > 0
                                    ? '张卡片，等待今天的你'
                                    : completed > 0
                                    ? '今天的任务已完成，让知识沉淀一下。'
                                    : '给值得记住的知识，一个留下来的地方。',
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.6,
                                  color: c.onPrimaryContainer.withValues(
                                    alpha: .8,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 26),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.icon(
                                  onPressed: remaining > 0
                                      ? () => _push(
                                          context,
                                          _StudyPage(store: store),
                                        )
                                      : onLibrary,
                                  icon: Icon(
                                    remaining > 0
                                        ? Icons.play_arrow_rounded
                                        : Icons.add_rounded,
                                  ),
                                  label: Text(
                                    remaining > 0
                                        ? _budgetSpent(data)
                                              ? '预算已用完，继续学习'
                                              : completed > 0 ||
                                                    (data['formal'] as int) > 0
                                              ? '继续学习'
                                              : '开始今日学习'
                                        : hasCards
                                        ? '去牌组选择学习内容'
                                        : '建立我的第一副牌组',
                                  ),
                                ),
                              ),
                              if (firstPassTotal > 0) ...[
                                const SizedBox(height: 18),
                                ExcludeSemantics(
                                  child: _SmoothProgress(
                                    value: started / firstPassTotal,
                                    backgroundColor: c.onPrimaryContainer
                                        .withValues(alpha: .08),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  '首轮 $started / $firstPassTotal 张',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: c.onPrimaryContainer.withValues(
                                      alpha: .86,
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 12,
                                runSpacing: 4,
                                children: [
                                  Text(
                                    '今日已学 ${_studyTime(data['elapsed'] as int)}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: c.onPrimaryContainer.withValues(
                                        alpha: .78,
                                      ),
                                    ),
                                  ),
                                  if (_todayEstimateLabel(data) != null)
                                    Text(
                                      _todayEstimateLabel(data)!,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: c.onPrimaryContainer.withValues(
                                          alpha: .78,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                _ExamPlanLinks(store: store, initialPlans: today.examPlans),
                _LearningPlanLink(
                  store: store,
                  whenRelevant: true,
                  initialPlan: today.learningPlan,
                ),
                if (session != null && session.queue.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: _SettingsPageLink(
                      page: _PracticePage(store: store),
                      radius: BorderRadius.circular(24),
                      builder: (open) => _StatusEntryTile(
                        icon: Icons.school_outlined,
                        title: '继续专项练习',
                        badge: '${session.completed} / ${session.total} 张',
                        subtitle: '独立练习，不改变长期排期',
                        onTap: open,
                      ),
                    ),
                  ),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _Metric(
                          label: '待复习',
                          value: '${data['review']}',
                          icon: Icons.history_rounded,
                          fitValue: true,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _Metric(
                          label: '待新学',
                          value: '${data['new']}',
                          icon: Icons.auto_stories_outlined,
                          fitValue: true,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _Metric(
                          label: '待重学',
                          value: '${data['relearn']}',
                          icon: Icons.refresh_rounded,
                          fitValue: true,
                        ),
                      ),
                    ],
                  ),
                ),
                _DeckQueueLinks(
                  store: store,
                  decks: decks,
                  counts: (data['decks'] as Map).cast<String, int>(),
                ),
              ],
              secondary: [
                decks.isEmpty
                    ? _Empty(
                        icon: Icons.spa_outlined,
                        title: '先种下一颗知识的种子',
                        detail: '新建牌组、导入本地资料或添加示例卡片。\n选入计划后，我们会安排每天的复习。',
                        action: Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _SettingsPageLink(
                              page: _DeckSettingsPage(store: store),
                              radius: BorderRadius.circular(24),
                              surface: false,
                              builder: (open) => FilledButton.tonalIcon(
                                onPressed: open,
                                icon: const Icon(Icons.add_rounded),
                                label: const Text('新建牌组'),
                              ),
                            ),
                            _SettingsPageLink(
                              page: _ImportPage(store: store),
                              radius: BorderRadius.circular(24),
                              surface: false,
                              builder: (open) => TextButton.icon(
                                onPressed: open,
                                icon: const Icon(Icons.file_download_outlined),
                                label: const Text('导入本地资料'),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () =>
                                  _action(context, store.addExamples),
                              icon: const Icon(Icons.auto_stories_outlined),
                              label: const Text('添加示例卡片'),
                            ),
                          ],
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final d in decks.take(4))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _DeckTile(
                                store: store,
                                deck: d,
                                counts:
                                    today.countsByDeck[d.id] ??
                                    const {
                                      'total': 0,
                                      'active': 0,
                                      'library': 0,
                                      'paused': 0,
                                      'learned': 0,
                                    },
                                countsRevision: today.revision,
                              ),
                            ),
                          if (decks.length > 4)
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: onLibrary,
                                iconAlignment: IconAlignment.end,
                                icon: const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                ),
                                label: Text('查看全部牌组（共 ${decks.length} 副）'),
                              ),
                            ),
                        ],
                      ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// 今日任务涉及多副牌组时，可以只学其中一副；其余牌组保留在今日队列。
class _DeckQueueLinks extends StatefulWidget {
  const _DeckQueueLinks({
    required this.store,
    required this.counts,
    this.decks,
  });
  final AppStore store;
  final Map<String, int> counts;
  final List<DeckData>? decks;

  @override
  State<_DeckQueueLinks> createState() => _DeckQueueLinksState();
}

class _DeckQueueLinksState extends State<_DeckQueueLinks> {
  late final _counts = ValueNotifier(widget.counts);

  @override
  void didUpdateWidget(_DeckQueueLinks oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 展开层在另一条 Overlay 分支，不能在本页构建时通知它重建。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _counts.value = widget.counts;
    });
  }

  @override
  void dispose() {
    _counts.dispose();
    super.dispose();
  }

  Widget _buildLinks(List<DeckData> allDecks) {
    final decks = [
      for (final d in allDecks)
        if ((widget.counts[d.id] ?? 0) > 0) d,
    ];
    return decks.length < 2
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 16),
            child: _AppearanceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 14, 16, 2),
                    child: Text(
                      '按牌组学习',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  for (final (i, d) in decks.indexed) ...[
                    if (i > 0)
                      const Divider(height: 1, indent: 68, endIndent: 16),
                    _SettingsPageLink(
                      key: ValueKey(d.id),
                      page: _StudyPage(store: widget.store, deckId: d.id),
                      radius: i == decks.length - 1
                          ? const BorderRadius.vertical(
                              bottom: Radius.circular(24),
                            )
                          : BorderRadius.zero,
                      builder: (open) => ValueListenableBuilder(
                        valueListenable: _counts,
                        builder: (context, counts, _) => _StatusEntryTile(
                          icon: Icons.style_outlined,
                          title: d.name,
                          badge: '剩 ${counts[d.id] ?? 0} 张',
                          onTap: open,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.counts.length < 2) return const SizedBox.shrink();
    final preloaded = widget.decks;
    if (preloaded != null) return _buildLinks(preloaded);
    return FutureBuilder<List<DeckData>>(
      future: widget.store.decks(),
      builder: (context, snapshot) =>
          _buildLinks(snapshot.data ?? const <DeckData>[]),
    );
  }
}

/// 监听原始触点，不参与手势竞争，保留卡片按钮和页面滚动。
class _TouchTiltCard extends StatefulWidget {
  const _TouchTiltCard({required this.child});
  final Widget child;

  @override
  State<_TouchTiltCard> createState() => _TouchTiltCardState();
}

class _TouchTiltCardState extends State<_TouchTiltCard>
    with SingleTickerProviderStateMixin {
  late final _return = AnimationController.unbounded(vsync: this);
  final _touch = ValueNotifier<Offset>(Offset.zero);
  late final _repaintListenable = Listenable.merge([_return, _touch]);
  int? _pointer;
  bool _reducedMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (_reducedMotion) {
      _pointer = null;
      _return.value = 0;
    }
  }

  void _follow(PointerEvent event) {
    final box = context.findRenderObject()! as RenderBox;
    final position = box.globalToLocal(event.position);
    _touch.value = Offset(
      (position.dx / box.size.width * 2 - 1).clamp(-1.0, 1.0),
      (position.dy / box.size.height * 2 - 1).clamp(-1.0, 1.0),
    );
  }

  void _release(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _return.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 260, damping: 23),
        1,
        0,
        0,
      ),
    );
  }

  @override
  void dispose() {
    _touch.dispose();
    _return.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) {
      if (_reducedMotion || _pointer != null) return;
      _pointer = event.pointer;
      _return.value = 1;
      _follow(event);
    },
    onPointerMove: (event) {
      if (event.pointer == _pointer) _follow(event);
    },
    onPointerUp: _release,
    onPointerCancel: _release,
    child: AnimatedBuilder(
      animation: _repaintListenable,
      child: RepaintBoundary(child: widget.child),
      builder: (context, child) {
        final amount = _return.value;
        final touch = _touch.value;
        final light = amount.clamp(0.0, 1.0);
        final dark = Theme.of(context).brightness == Brightness.dark;
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, .001)
            ..rotateX(touch.dy * .10 * amount)
            ..rotateY(-touch.dx * .10 * amount),
          child: Stack(
            children: [
              child!,
              if (light > 0)
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(32),
                        gradient: RadialGradient(
                          center: Alignment(touch.dx, touch.dy),
                          radius: .85,
                          colors: [
                            Colors.white.withValues(
                              alpha: (dark ? .20 : .36) * light,
                            ),
                            Colors.white.withValues(alpha: .08 * light),
                            Colors.white.withValues(alpha: 0),
                          ],
                          stops: const [0, .35, 1],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}

class _OrbitPainter extends CustomPainter {
  _OrbitPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    for (var i = 0; i < 5; i++) {
      canvas.drawCircle(
        Offset(size.width / 2, size.height / 2),
        35 + i * 24,
        p,
      );
    }
    final dot = Paint()..color = color.withValues(alpha: .3);
    canvas.drawCircle(
      Offset(size.width / 2 + 82, size.height / 2 - 48),
      9,
      dot,
    );
  }

  @override
  bool shouldRepaint(_OrbitPainter oldDelegate) => oldDelegate.color != color;
}

bool _budgetSpent(Map<String, dynamic> data) {
  final budget = (data['dailyMinutes'] as int) * 60000;
  return budget > 0 &&
      (data['elapsed'] as int) >= budget &&
      data['budgetOverridden'] != true;
}

/// Remaining-time hint after today's study time; budget state comes first.
String? _todayEstimateLabel(Map<String, dynamic> data) {
  final remaining = data['remaining'] as int;
  if (remaining == 0) return null;
  if (_budgetSpent(data)) return '今日预算已用完';
  final minutes = (remaining * (data['averageMs'] as double) / 60000).ceil();
  return '预计还需 $minutes 分钟';
}

String _studyTime(int milliseconds) {
  final seconds = (milliseconds / 1000).ceil();
  if (seconds < 60) return '$seconds 秒';
  final minutes = seconds ~/ 60;
  if (minutes < 60) return '$minutes 分 ${seconds % 60} 秒';
  return '${minutes ~/ 60} 小时 ${minutes % 60} 分';
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    required this.icon,
    this.fontSize = 27,
    this.unit,
    this.fitValue = false,
  });
  final String label, value;
  final IconData icon;
  final double fontSize;
  final String? unit;
  final bool fitValue;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    final valueText = Text(
      value,
      maxLines: 1,
      overflow: fitValue ? TextOverflow.visible : TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: fontSize,
        height: 1.2,
        fontWeight: FontWeight.w600,
        letterSpacing: -1,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    return _Panel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: math.max(19, scaler.scale(10) * 1.2),
            child: Row(
              children: [
                Icon(icon, size: 19, color: c.primary),
                if (unit != null) ...[
                  const SizedBox(width: 4),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        unit!,
                        style: TextStyle(
                          fontSize: 10,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 15),
          SizedBox(
            height: scaler.scale(27) * 1.3,
            width: double.infinity,
            child: fitValue
                ? FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.bottomLeft,
                    child: valueText,
                  )
                : Align(alignment: Alignment.bottomLeft, child: valueText),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: c.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _DeckTile extends StatelessWidget {
  const _DeckTile({
    required this.store,
    required this.deck,
    this.onTap,
    this.selected = false,
    this.counts,
    this.countsRevision,
    this.parentLabel,
  });
  final AppStore store;
  final DeckData deck;
  final VoidCallback? onTap;
  final bool selected;
  final Map<String, int>? counts;
  final int? countsRevision;
  final String? parentLabel;
  Future<({int revision, Map<String, int> counts})> _loadCounts() async {
    final revision = store.revision;
    return (revision: revision, counts: await store.counts(deck.id));
  }

  @override
  Widget build(BuildContext context) => counts != null
      ? _card(context, counts, countsRevision)
      : FutureBuilder<({int revision, Map<String, int> counts})>(
          future: _loadCounts(),
          builder: (context, snapshot) =>
              _card(context, snapshot.data?.counts, snapshot.data?.revision),
        );

  Widget _card(BuildContext context, Map<String, int>? count, int? revision) {
    final c = Theme.of(context).colorScheme;
    final total = count?['total'] ?? 0;
    final active = count?['active'] ?? 0;
    final learned = count?['learned'] ?? 0;
    final paused = count?['paused'] ?? 0;
    late final Widget card;
    card = Material(
      color: selected ? c.secondaryContainer : _settingsCard(c),
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(Radius.circular(24)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap:
            onTap ??
            () => _openDeckCard(
              context,
              store: store,
              deck: deck,
              initialCounts: count,
              initialRevision: revision,
              selected: selected,
            ),
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 54,
                decoration: BoxDecoration(
                  color: c.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(Icons.style_outlined, color: c.onPrimaryContainer),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      deck.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (parentLabel != null && parentLabel!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        '上级：$parentLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Text(
                      count == null
                          ? '正在统计卡片…'
                          : total == 0
                          ? '0 张卡片'
                          : '$total 张卡片 · 已规划 $active${paused > 0 ? ' · 暂停 $paused' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
                    ),
                    const SizedBox(height: 10),
                    _PlannedProgressBar(
                      total: total,
                      planned: active,
                      learned: learned,
                      minHeight: 4,
                      backgroundColor: selected
                          ? c.onSecondaryContainer.withValues(alpha: .12)
                          : c.surfaceContainerHighest,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: c.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
    return card;
  }
}

/// 动画闭合态随仓库数据刷新，避免二级页修改计划后返回途中回显旧数字。
class _LiveDeckTile extends StatefulWidget {
  const _LiveDeckTile({
    required this.store,
    required this.deck,
    required this.initialCounts,
    required this.initialRevision,
    required this.selected,
  });
  final AppStore store;
  final DeckData deck;
  final Map<String, int>? initialCounts;
  final int? initialRevision;
  final bool selected;

  @override
  State<_LiveDeckTile> createState() => _LiveDeckTileState();
}

class _LiveDeckTileState extends State<_LiveDeckTile> {
  late int? _revision = widget.initialRevision;
  late DeckData _deck = widget.deck;
  late Map<String, int>? _counts = widget.initialCounts;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    widget.store.dataRevision.addListener(_sync);
    if (_counts == null || _revision != widget.store.revision) {
      _sync(force: true);
    }
  }

  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_sync);
    super.dispose();
  }

  void _sync({bool force = false}) {
    if (!force && _revision == widget.store.revision) return;
    _revision = widget.store.revision;
    final gen = ++_generation;
    Future.wait([
      widget.store.deck(widget.deck.id),
      widget.store.counts(widget.deck.id),
    ]).then((values) {
      if (!mounted || gen != _generation) return;
      setState(() {
        final nextDeck = values[0] as DeckData?;
        if (nextDeck != null) _deck = nextDeck;
        _counts = values[1] as Map<String, int>;
      });
    });
  }

  @override
  Widget build(BuildContext context) => _DeckTile(
    store: widget.store,
    deck: _deck,
    counts: _counts,
    selected: widget.selected,
    onTap: () {},
  );
}

Future<void> _openDeckCard(
  BuildContext context, {
  required AppStore store,
  required DeckData deck,
  Map<String, int>? initialCounts,
  int? initialRevision,
  bool selected = false,
}) {
  final navigator = Navigator.of(context);
  final cardBox = context.findRenderObject()! as RenderBox;
  final navigatorBox = navigator.context.findRenderObject()! as RenderBox;
  final origin = cardBox.localToGlobal(Offset.zero, ancestor: navigatorBox);
  final source = origin & cardBox.size;
  final reduced = MediaQuery.disableAnimationsOf(context);
  return navigator.push<void>(
    _RowExpandRoute(
      source: source,
      closedRadius: BorderRadius.circular(24),
      closed: _LiveDeckTile(
        store: store,
        deck: deck,
        initialCounts: initialCounts,
        initialRevision: initialRevision,
        selected: selected,
      ),
      page: _DeckPage(
        store: store,
        deckId: deck.id,
        initialDeck: deck,
        initialCounts: initialCounts,
      ),
      transition: _duration(context, 300, reducedMs: 160),
      reduceMotion: reduced,
    ),
  );
}

class _StudyCalendar extends StatefulWidget {
  const _StudyCalendar({required this.activity});
  final List<Map<String, dynamic>> activity;
  @override
  State<_StudyCalendar> createState() => _StudyCalendarState();
}

class _StudyCalendarState extends State<_StudyCalendar> {
  late DateTime _month;
  DateTime _selected = dayStart(DateTime.now());
  late Map<String, Map<String, dynamic>> _activityByDay;

  @override
  void initState() {
    super.initState();
    _month = DateTime(_selected.year, _selected.month);
    _rebuildActivityIndex();
  }

  @override
  void didUpdateWidget(_StudyCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.activity, widget.activity)) {
      _rebuildActivityIndex();
    }
  }

  void _rebuildActivityIndex() {
    _activityByDay = {
      for (final row in widget.activity) row['day'] as String: row,
    };
  }

  void _move(int months) => setState(() {
    _month = DateTime(_month.year, _month.month + months);
    _selected = _month;
  });

  void _jumpToday() {
    final now = dayStart(DateTime.now());
    setState(() {
      _selected = now;
      _month = DateTime(now.year, now.month);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final activity = _activityByDay;
    final leading = _month.weekday - 1;
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final weeks = (leading + days + 6) ~/ 7;
    final cellHeight = math.max(
      44.0,
      MediaQuery.textScalerOf(context).scale(14) * 1.3 + 20,
    );
    final now = dayStart(DateTime.now());
    final today = dayKey(now);
    final isToday =
        dayKey(_selected) == today &&
        _month.year == now.year &&
        _month.month == now.month;
    final selected = activity[dayKey(_selected)];
    final count = selected == null
        ? 0
        : (selected['formal'] as int) +
              (selected['practice'] as int) +
              (selected['independent'] as int? ?? 0);
    return _Panel(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              _GlassToolbar(
                children: [
                  IconButton(
                    tooltip: '上个月',
                    onPressed: () => _move(-1),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                ],
              ),
              Expanded(
                child: Center(
                  child: _ContentTransition(
                    child: Text(
                      '${_month.year}年${_month.month}月',
                      key: ValueKey(_month),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
              _GlassToolbar(
                children: [
                  IconButton(
                    tooltip: '下个月',
                    onPressed: () => _move(1),
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              for (final weekday in ['一', '二', '三', '四', '五', '六', '日'])
                Expanded(
                  child: Center(
                    child: Text(
                      weekday,
                      style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _ContentTransition(
            resize: true,
            child: Column(
              key: ValueKey(_month),
              children: [
                for (var week = 0; week < weeks; week++)
                  Row(
                    children: [
                      for (var column = 0; column < 7; column++)
                        Expanded(
                          child: Builder(
                            builder: (context) {
                              final day = week * 7 + column - leading + 1;
                              if (day < 1 || day > days) {
                                return SizedBox(height: cellHeight + 4);
                              }
                              final date = DateTime(
                                _month.year,
                                _month.month,
                                day,
                              );
                              final key = dayKey(date);
                              final row = activity[key];
                              final total = row == null
                                  ? 0
                                  : (row['formal'] as int) +
                                        (row['practice'] as int) +
                                        (row['independent'] as int? ?? 0);
                              final isSelected = dayKey(_selected) == key;
                              return Semantics(
                                label:
                                    '$key，$total 次回忆${key == today ? '，今天' : ''}',
                                selected: isSelected,
                                button: true,
                                child: ExcludeSemantics(
                                  child: Tooltip(
                                    message: '$key · $total 次回忆',
                                    child: Padding(
                                      padding: const EdgeInsets.all(2),
                                      child: Material(
                                        animationDuration: _duration(
                                          context,
                                          180,
                                        ),
                                        color: isSelected
                                            ? c.primaryContainer
                                            : total > 0
                                            ? c.primary.withValues(
                                                alpha:
                                                    .08 +
                                                    math.min(total, 20) /
                                                        20 *
                                                        .15,
                                              )
                                            : Colors.transparent,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                          side: key == today
                                              ? BorderSide(color: c.primary)
                                              : BorderSide.none,
                                        ),
                                        clipBehavior: Clip.antiAlias,
                                        child: InkWell(
                                          onTap: () =>
                                              setState(() => _selected = date),
                                          child: SizedBox(
                                            height: cellHeight,
                                            child: Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  child: Text(
                                                    '$day',
                                                    maxLines: 1,
                                                    style: TextStyle(
                                                      fontSize: 14,
                                                      height: 1.2,
                                                      fontWeight:
                                                          key == today ||
                                                              isSelected
                                                          ? FontWeight.w700
                                                          : FontWeight.w400,
                                                      color: isSelected
                                                          ? c.onPrimaryContainer
                                                          : c.onSurface,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(height: 3),
                                                Container(
                                                  width: 4,
                                                  height: 4,
                                                  decoration: BoxDecoration(
                                                    shape: BoxShape.circle,
                                                    color: total > 0
                                                        ? c.primary
                                                        : Colors.transparent,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          Divider(
            height: 20,
            indent: 2,
            endIndent: 2,
            color: c.outlineVariant.withValues(alpha: .45),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: SizedBox(
              height: math.max(
                44.0,
                MediaQuery.textScalerOf(context).scale(12) * 1.6 * 2,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _ContentTransition(
                      child: Align(
                        key: ValueKey((_selected, count, selected?['elapsed'])),
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          '${_selected.month}月${_selected.day}日 · $count 次回忆 · ${_studyTime(selected?['elapsed'] as int? ?? 0)}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.start,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.6,
                            color: c.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ExcludeFocus(
                    excluding: isToday,
                    child: ExcludeSemantics(
                      excluding: isToday,
                      child: IgnorePointer(
                        ignoring: isToday,
                        child: TweenAnimationBuilder<double>(
                          tween: Tween<double>(end: isToday ? 0 : 1),
                          duration: _duration(context, 180),
                          curve: Curves.easeOutCubic,
                          builder: (context, opacity, child) => LiquidGlassFade(
                            opacity: AlwaysStoppedAnimation(opacity),
                            child: child,
                          ),
                          child: _GlassChoice(
                            compact: true,
                            label: '今天',
                            onPressed: _jumpToday,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

typedef _StatsPageData = ({List<Object> values, String? deckId});

class _StatsPage extends StatefulWidget {
  const _StatsPage({required this.store, this.active = true});
  final AppStore store;
  final bool active;
  @override
  State<_StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<_StatsPage> {
  AppStore get store => widget.store;
  String? _deckId;
  Future<_StatsPageData>? _future;
  int? _loadedRevision;
  String? _loadedDeckId;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    store.dataRevision.addListener(_onDataChanged);
    _refresh();
  }

  @override
  void didUpdateWidget(_StatsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.dataRevision.removeListener(_onDataChanged);
      widget.store.dataRevision.addListener(_onDataChanged);
      _loadedRevision = null;
      _dirty = true;
    }
    if (widget.active &&
        (_dirty || _loadedRevision != store.revision || _future == null)) {
      _refresh();
    }
  }

  @override
  void dispose() {
    store.dataRevision.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (!widget.active) {
      _dirty = true;
      return;
    }
    if (_loadedRevision == store.revision && _loadedDeckId == _deckId) return;
    setState(_refresh);
  }

  void _refresh() {
    _dirty = false;
    final requestedDeckId = _deckId;
    _loadedRevision = store.revision;
    _loadedDeckId = requestedDeckId;
    _future = () async {
      final decks = await store.decks();
      // 在其他页面删除了筛选牌组后，返回统计时恢复为全部牌组。
      final deckId = decks.any((d) => d.id == requestedDeckId)
          ? requestedDeckId
          : null;
      final values = await Future.wait([
        store.studySummary(deckId: deckId),
        store.studyInsights(deckId: deckId),
        store.totalStudyTime(deckId: deckId),
      ]);
      return (values: <Object>[...values, decks], deckId: deckId);
    }();
  }

  @override
  Widget build(BuildContext context) => _Load<_StatsPageData>(
    future: _future!,
    builder: (result) {
      final data = result.values, deckId = result.deckId;
      final insights = data[1] as Map<String, dynamic>;
      final overview = data[0] as Map<String, dynamic>,
          activity = insights['activity'] as List<Map<String, dynamic>>;
      final decks = data[3] as List<DeckData>;
      final deckNames = <String?, String>{
        null: '全部牌组',
        for (final d in decks) d.id: d.name,
      };
      final formal = overview['formal'] as int;
      return _Page(
        navigationTitle: '统计',
        title: '',
        subtitle: '',
        showHeading: false,
        children: [
          _AppearanceCard(
            child: _AppearanceMenu<String?>(
              title: '统计范围',
              value: deckId,
              options: deckNames,
              onChanged: (value) => setState(() {
                _deckId = value;
                _refresh();
              }),
            ),
          ),
          const SizedBox(height: 16),
          _AdaptiveColumns(
            primary: [
              _StatisticsViews(store: store, deckId: deckId),
              const SizedBox(height: 24),
              _StudyInsightsPanel(insights: insights),
              const SizedBox(height: 24),
              LayoutBuilder(
                builder: (context, constraints) {
                  final seconds = ((data[2] as int) / 1000).ceil();
                  final time = seconds < 60
                      ? ('$seconds', '秒')
                      : seconds < 3600
                      ? (
                          '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
                          '分:秒',
                        )
                      : (
                          '${seconds ~/ 3600}:${(seconds ~/ 60 % 60).toString().padLeft(2, '0')}',
                          '小时:分',
                        );
                  final values = [
                    '$formal',
                    formal == 0
                        ? '—'
                        : '${((overview['recalled'] as int) / formal * 100).round()}%',
                    time.$1,
                  ];
                  const numberStyle = TextStyle(
                    fontSize: 27,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -1,
                  );
                  final painter = TextPainter(
                    textDirection: Directionality.of(context),
                    textScaler: MediaQuery.textScalerOf(context),
                    maxLines: 1,
                  );
                  var widest = 0.0;
                  for (final value in values) {
                    painter.text = TextSpan(
                      text: value,
                      style: DefaultTextStyle.of(context).style
                          .merge(numberStyle),
                    );
                    painter.layout();
                    widest = math.max(widest, painter.width);
                  }
                  painter.dispose();
                  final fontSize =
                      27.0 *
                      math.min(
                        1.0,
                        ((constraints.maxWidth - 20) / 3 - 32) / widest,
                      );
                  return IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _Metric(
                            label: '今日正式评分',
                            value: values[0],
                            fontSize: fontSize,
                            icon: Icons.check_circle_outline,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _Metric(
                            label: '认识与熟知',
                            value: values[1],
                            fontSize: fontSize,
                            icon: Icons.psychology_outlined,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _Metric(
                            label: '累计学习时间',
                            value: values[2],
                            fontSize: fontSize,
                            unit: time.$2,
                            icon: Icons.timelapse_rounded,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
            secondary: [
              _YearlyHeatmapCard(store: store, deckId: deckId),
              const SizedBox(height: 16),
              _AppearanceCard(
                child: Column(
                  children: [
                    _SettingsPageLink(
                      page: _DeepInsightsPage(
                        store: store,
                        deckId: deckId,
                        scopeLabel: deckNames[deckId] ?? '全部牌组',
                      ),
                      radius: const BorderRadius.vertical(
                        top: Radius.circular(24),
                      ),
                      builder: (open) => _StatusEntryTile(
                        icon: Icons.insights_rounded,
                        title: '多维记忆分析',
                        subtitle: '成熟度构成、FSRS 难度/稳定性、时段效率与耗时',
                        onTap: open,
                      ),
                    ),
                    _settingsDivider,
                    _SettingsPageLink(
                      page: _StudyReportPage(store: store, deckId: deckId),
                      radius: BorderRadius.zero,
                      builder: (open) => _StatusEntryTile(
                        icon: Icons.summarize_rounded,
                        title: '学习复盘报告',
                        subtitle: '查看周报、月报与难卡，支持 Markdown 导出',
                        onTap: open,
                      ),
                    ),
                    _settingsDivider,
                    _SettingsPageLink(
                      page: _FsrsSimulatorPage(
                        store: store,
                        initialDeckId: deckId,
                      ),
                      radius: const BorderRadius.vertical(
                        bottom: Radius.circular(24),
                      ),
                      builder: (open) => _StatusEntryTile(
                        icon: Icons.auto_graph_rounded,
                        title: 'FSRS 复习负载模拟器',
                        subtitle: '预测未来每日负荷，测算最优目标保留率（CMRR）',
                        onTap: open,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _SectionLabel('学习日历 · ${store.preferences.dayStartHour}:00 日切'),
              _StudyCalendar(activity: activity),
              const _SectionLabel('最近学习'),
              if (activity.isEmpty)
                const _Empty(
                  icon: Icons.show_chart_rounded,
                  title: '成长会留下痕迹',
                  detail: '完成第一次学习后，回忆表现与学习用时会出现在这里。',
                )
              else
                _RecentActivityCard(
                  store: store,
                  deckId: deckId,
                  scopeLabel: deckNames[deckId] ?? '全部牌组',
                  activity: activity,
                ),
            ],
          ),
        ],
      );
    },
  );
}

Widget _activityRow(BuildContext context, Map<String, dynamic> row) {
  final c = Theme.of(context).colorScheme;
  final independent = row['independent'] as int? ?? 0;
  return ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
    title: Text(
      row['day'] as String,
      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
    ),
    subtitle: Text(
      '首次 ${row['formal']} 次 · 重学 ${row['practice']} 次${independent > 0 ? ' · 专项 $independent 次' : ''}',
      style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
    ),
    trailing: Text(
      _studyTime(row['elapsed'] as int),
      style: TextStyle(
        fontSize: 12,
        color: c.onSurfaceVariant,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );
}

/// 统计页“最近学习”收纳卡：默认只展示最近 2 天，更多记录通过共享行展开动效进入二级页查看。
class _RecentActivityCard extends StatefulWidget {
  const _RecentActivityCard({
    required this.store,
    required this.deckId,
    required this.scopeLabel,
    required this.activity,
  });

  final AppStore store;
  final String? deckId;
  final String scopeLabel;
  final List<Map<String, dynamic>> activity;

  static const _previewLimit = 2;

  @override
  State<_RecentActivityCard> createState() => _RecentActivityCardState();
}

class _RecentActivityCardState extends State<_RecentActivityCard> {
  late final _totalDays = ValueNotifier(widget.activity.length);

  @override
  void didUpdateWidget(_RecentActivityCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activity.length != widget.activity.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _totalDays.value = widget.activity.length;
      });
    }
  }

  @override
  void dispose() {
    _totalDays.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final preview = widget.activity.take(_RecentActivityCard._previewLimit);
    final hasMore = widget.activity.length > _RecentActivityCard._previewLimit;
    return _AppearanceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, row) in preview.indexed) ...[
            if (i > 0) _settingsDivider,
            _activityRow(context, row),
          ],
          if (hasMore) ...[
            _settingsDivider,
            _SettingsPageLink(
              page: _StudyHistoryPage(
                store: widget.store,
                deckId: widget.deckId,
                scopeLabel: widget.scopeLabel,
                initialActivity: widget.activity,
              ),
              radius: const BorderRadius.vertical(bottom: Radius.circular(24)),
              builder: (open) => ValueListenableBuilder<int>(
                valueListenable: _totalDays,
                builder: (context, total, _) => ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  title: Text(
                    '查看全部学习记录',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: c.primary,
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '共 $total 天',
                        style: TextStyle(
                          fontSize: 12,
                          color: c.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: c.onSurfaceVariant,
                      ),
                    ],
                  ),
                  onTap: open,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 全部每日学习记录二级页：复用全应用二级设置页骨架与按月分组卡片。
class _StudyHistoryPage extends StatefulWidget {
  const _StudyHistoryPage({
    required this.store,
    required this.deckId,
    required this.scopeLabel,
    this.initialActivity,
  });

  final AppStore store;
  final String? deckId;
  final String scopeLabel;

  /// 上一级统计页已经持有的每日记录快照；传入后首帧即可完整渲染卡片，
  /// 避免展开动画期间 SnapshotWidget 拍到纯灰底加载态、结束瞬间突然变亮。
  final List<Map<String, dynamic>>? initialActivity;

  static String _monthHeading(String day) {
    final parts = day.split('-');
    if (parts.length < 2) return day;
    final month = int.tryParse(parts[1]);
    return month == null ? day : '${parts[0]}年$month月';
  }

  @override
  State<_StudyHistoryPage> createState() => _StudyHistoryPageState();
}

class _StudyHistoryPageState extends State<_StudyHistoryPage> {
  List<Map<String, dynamic>>? _activity;
  int _totalReviews = 0;
  int _totalElapsed = 0;
  List<MapEntry<String, List<Map<String, dynamic>>>> _monthGroups = const [];
  Object? _error;
  int _loadTicket = 0;

  @override
  void initState() {
    super.initState();
    _setActivity(widget.initialActivity);
    widget.store.dataRevision.addListener(_onStoreChanged);
    if (_activity == null) {
      _reload();
    }
  }

  @override
  void didUpdateWidget(_StudyHistoryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.dataRevision.removeListener(_onStoreChanged);
      widget.store.dataRevision.addListener(_onStoreChanged);
    }
    if (oldWidget.store != widget.store || oldWidget.deckId != widget.deckId) {
      _setActivity(widget.initialActivity);
      _reload();
    }
  }

  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _setActivity(List<Map<String, dynamic>>? rows) {
    _activity = rows;
    if (rows == null || rows.isEmpty) {
      _totalReviews = 0;
      _totalElapsed = 0;
      _monthGroups = const [];
      return;
    }
    var reviews = 0;
    var elapsed = 0;
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final row in rows) {
      reviews +=
          (row['formal'] as int) +
          (row['practice'] as int) +
          (row['independent'] as int? ?? 0);
      elapsed += row['elapsed'] as int;
      final key = _StudyHistoryPage._monthHeading(row['day'] as String);
      groups.putIfAbsent(key, () => []).add(row);
    }
    _totalReviews = reviews;
    _totalElapsed = elapsed;
    _monthGroups = groups.entries.toList();
  }

  void _onStoreChanged() {
    _reload();
  }

  Future<void> _reload() async {
    final ticket = ++_loadTicket;
    try {
      final rows = await widget.store.activity(deckId: widget.deckId);
      if (!mounted || ticket != _loadTicket) return;
      setState(() {
        _setActivity(rows);
        _error = null;
      });
    } catch (e) {
      if (!mounted || ticket != _loadTicket) return;
      setState(() => _error = e);
    }
  }

  Widget _buildBody(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final insetSurface = c.surfaceContainerHigh.withValues(alpha: .55);
    if (_error != null && _activity == null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text('加载失败：$_error'),
      );
    }
    final activity = _activity;
    if (activity == null) {
      return const Padding(
        padding: EdgeInsets.all(40),
        child: Center(
          child: AppProgress(CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
    }
    if (activity.isEmpty) {
      return ListView(
        padding: _settingsContentPadding(context),
        children: const [
          _Empty(
            icon: Icons.show_chart_rounded,
            title: '还没有学习记录',
            detail: '完成第一次学习后，每天的回忆表现与学习用时会记录在这里。',
          ),
        ],
      );
    }
    return ListView.builder(
      padding: _settingsContentPadding(context),
      itemCount: 1 + _monthGroups.length,
      itemBuilder: (context, index) {
        if (index == 0) {
          return _AppearanceCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.history_rounded, size: 18, color: c.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.scopeLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _InsightStatCell(
                            label: '累计学习',
                            value: '${activity.length}',
                            unit: '天',
                            background: insetSurface,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _InsightStatCell(
                            label: '总回忆次数',
                            value: '$_totalReviews',
                            unit: '次',
                            background: insetSurface,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _InsightStatCell(
                            label: '累计用时',
                            value: _studyTime(_totalElapsed),
                            unit: '',
                            background: insetSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        final entry = _monthGroups[index - 1];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _AppearanceHeader(entry.key, Icons.calendar_month_outlined),
            _AppearanceCard(
              child: Column(
                children: [
                  for (final (i, row) in entry.value.indexed) ...[
                    if (i > 0) _settingsDivider,
                    _activityRow(context, row),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => _SettingsScaffold(
    title: '学习记录',
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: _buildBody(context),
      ),
    ),
  );
}

class _StudyInsightsPanel extends StatelessWidget {
  const _StudyInsightsPanel({required this.insights});
  final Map<String, dynamic> insights;

  static const _targetRetention = 85.0;
  static const _minReliableSamples = 20;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final retention = insights['retention'] as double?;
    final samples = insights['samples'] as int;
    final current = insights['currentStreak'] as int;
    final latest = insights['latestStreak'] as int;
    final longest = insights['longestStreak'] as int;
    final total = insights['totalDays'] as int;

    final bool lowSamples = samples > 0 && samples < _minReliableSamples;
    final bool belowTarget =
        retention != null && !lowSamples && retention < 80.0;
    final bool aboveTarget =
        retention != null && !lowSamples && retention > 92.0;

    final String statusLabel;
    final Color statusBg;
    final Color statusFg;
    final Color accentColor;
    final String guidance;
    if (retention == null || samples == 0) {
      statusLabel = '待积累';
      statusBg = c.surfaceContainerHigh;
      statusFg = c.onSurfaceVariant;
      accentColor = c.primary;
      guidance = '用来检验到期复习是否跟上 FSRS-6 的 85% 记忆目标（不含新学与当日重学）。完成到期复习后自动开始对照。';
    } else if (lowSamples) {
      statusLabel = '样本偏少';
      statusBg = c.secondaryContainer;
      statusFg = c.onSecondaryContainer;
      accentColor = c.primary;
      guidance =
          '用来检验到期复习是否跟上 FSRS-6 的 85% 记忆目标（不含新学与当日重学）。当前仅 $samples 次记录，满 $_minReliableSamples 次后参考更稳。';
    } else if (belowTarget) {
      statusLabel = '低于目标';
      statusBg = c.errorContainer;
      statusFg = c.onErrorContainer;
      accentColor = c.error;
      guidance = '到期复习遗忘偏快（低于 85% 目标），建议放慢每日新卡增速，或拆分容易混淆的难卡。';
    } else if (aboveTarget) {
      statusLabel = '高于目标';
      statusBg = c.primaryContainer;
      statusFg = c.onPrimaryContainer;
      accentColor = c.primary;
      guidance = '到期记忆保持很稳（高于 85% 目标）；若精力充裕，可适当提高每日新卡量。';
    } else {
      statusLabel = '贴近目标';
      statusBg = c.primaryContainer;
      statusFg = c.onPrimaryContainer;
      accentColor = c.primary;
      guidance = '到期复习回忆率贴近 FSRS-6 的 85% 目标，当前复习间隔与新卡节奏刚刚好。';
    }

    final delta = retention == null ? null : retention - _targetRetention;
    final deltaText = delta == null
        ? null
        : '${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(1)}%';
    final insetSurface = c.surfaceContainerHigh.withValues(alpha: .55);

    return _Panel(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.auto_graph_rounded, size: 18, color: c.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '真实留存率',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: ShapeDecoration(
                  color: statusBg,
                  shape: const StadiumBorder(),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: statusFg,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: retention == null
                          ? '—'
                          : retention.toStringAsFixed(1),
                      style: TextStyle(
                        fontSize: 36,
                        height: 1.05,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -1.4,
                        color: retention == null
                            ? c.onSurfaceVariant
                            : belowTarget
                            ? c.error
                            : c.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (retention != null)
                      TextSpan(
                        text: '%',
                        style: TextStyle(
                          fontSize: 17,
                          height: 1.1,
                          fontWeight: FontWeight.w600,
                          color: belowTarget ? c.error : c.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '目标 85%',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                        if (deltaText != null)
                          Text(
                            deltaText,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: belowTarget ? c.error : c.primary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      samples == 0 ? '尚无到期复习记录' : '基于 $samples 次到期复习 · 认识与熟知',
                      style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Semantics(
            label: retention == null
                ? '真实留存率尚无数据，目标 85%'
                : '真实留存率 ${retention.toStringAsFixed(1)}%，目标 85%',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 14,
                  child: CustomPaint(
                    painter: _RetentionGaugePainter(
                      value: retention == null
                          ? null
                          : (retention / 100).clamp(0.0, 1.0),
                      target: _targetRetention / 100,
                      trackColor: c.surfaceContainerHigh,
                      idealZoneColor: c.primary.withValues(alpha: .16),
                      fillColor: lowSamples
                          ? accentColor.withValues(alpha: .65)
                          : accentColor,
                      markerColor: c.onSurface.withValues(alpha: .82),
                      haloColor: c.brightness == Brightness.light
                          ? c.surfaceContainerLowest
                          : c.surfaceContainer,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final scaler = MediaQuery.textScalerOf(context);
                    final mutedStyle = TextStyle(
                      fontSize: 11,
                      color: c.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    );
                    final targetStyle = TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: c.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    );
                    double measure(String text, TextStyle style) {
                      final painter = TextPainter(
                        text: TextSpan(text: text, style: style),
                        textDirection: Directionality.of(context),
                        textScaler: scaler,
                        maxLines: 1,
                      )..layout();
                      final w = painter.width;
                      painter.dispose();
                      return w;
                    }

                    final zeroW = measure('0%', mutedStyle);
                    final hundredW = measure('100%', mutedStyle);
                    final targetW = measure('目标 85%', targetStyle);
                    final minLeft = zeroW + 6;
                    final maxLeft = math.max(
                      minLeft,
                      width - hundredW - 6 - targetW,
                    );
                    final targetLeft =
                        (width * (_targetRetention / 100) - targetW / 2)
                            .clamp(minLeft, maxLeft)
                            .toDouble();
                    final showTarget = width > zeroW + hundredW + targetW + 12;
                    return SizedBox(
                      height: scaler.scale(11) * 1.4,
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          Positioned(
                            left: 0,
                            child: Text('0%', style: mutedStyle),
                          ),
                          if (showTarget)
                            Positioned(
                              left: targetLeft,
                              child: Text('目标 85%', style: targetStyle),
                            ),
                          Positioned(
                            right: 0,
                            child: Text('100%', style: mutedStyle),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: ShapeDecoration(
              color: insetSurface,
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    belowTarget
                        ? Icons.info_outline_rounded
                        : Icons.tips_and_updates_outlined,
                    size: 16,
                    color: accentColor,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    guidance,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: c.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (total > 0)
            Row(
              children: [
                Expanded(
                  child: _InsightStatCell(
                    label: current > 0 ? '连续学习' : '最近连续',
                    value: '${current > 0 ? current : latest}',
                    unit: '天',
                    background: insetSurface,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _InsightStatCell(
                    label: '最长连续',
                    value: '$longest',
                    unit: '天',
                    background: insetSurface,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _InsightStatCell(
                    label: '累计学习',
                    value: '$total',
                    unit: '天',
                    background: insetSurface,
                  ),
                ),
              ],
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: ShapeDecoration(
                color: insetSurface,
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              child: Text(
                '从第一次学习开始，这里会累计你的连续与总学习天数。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: c.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _InsightStatCell extends StatelessWidget {
  const _InsightStatCell({
    required this.label,
    required this.value,
    required this.unit,
    required this.background,
  });

  final String label, value, unit;
  final Color background;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: ShapeDecoration(
        color: background,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: value,
                    style: const TextStyle(
                      fontSize: 18,
                      height: 1.15,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (unit.isNotEmpty)
                    TextSpan(
                      text: ' $unit',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.15,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              maxLines: 1,
            ),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              label,
              maxLines: 1,
              style: TextStyle(fontSize: 11, color: c.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

/// 真实留存率横向标尺：展示底轨、80%–92% 理想区间、当前留存进度与 85% 目标刻度。
class _RetentionGaugePainter extends CustomPainter {
  const _RetentionGaugePainter({
    required this.value,
    required this.target,
    required this.trackColor,
    required this.idealZoneColor,
    required this.fillColor,
    required this.markerColor,
    required this.haloColor,
  });

  final double? value;
  final double target;
  final Color trackColor, idealZoneColor, fillColor, markerColor, haloColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    const barHeight = 8.0;
    final top = (size.height - barHeight) / 2;
    final trackRect = Rect.fromLTWH(0, top, size.width, barHeight);
    const trackRadius = Radius.circular(barHeight / 2);
    final trackRRect = RRect.fromRectAndRadius(trackRect, trackRadius);

    canvas.drawRRect(trackRRect, Paint()..color = trackColor);

    // 80% ~ 92% 为围绕 85% 目标的理想区间。
    canvas.save();
    canvas.clipRRect(trackRRect);
    canvas.drawRect(
      Rect.fromLTRB(size.width * 0.80, top, size.width * 0.92, top + barHeight),
      Paint()..color = idealZoneColor,
    );
    if (value case final ratio? when ratio > 0) {
      final fillWidth = math.max(barHeight, size.width * ratio.clamp(0.0, 1.0));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, top, math.min(fillWidth, size.width), barHeight),
          trackRadius,
        ),
        Paint()..color = fillColor,
      );
    }
    canvas.restore();

    final markerX = (size.width * target).clamp(2.5, size.width - 2.5);
    // 先绘卡片底色外描边，确保进度条越过 85% 后目标刻度仍清晰可辨。
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(markerX, size.height / 2),
          width: 4.5,
          height: size.height,
        ),
        const Radius.circular(2.25),
      ),
      Paint()..color = haloColor,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(markerX, size.height / 2),
          width: 2.2,
          height: size.height - 2,
        ),
        const Radius.circular(1.1),
      ),
      Paint()..color = markerColor,
    );
  }

  @override
  bool shouldRepaint(_RetentionGaugePainter oldDelegate) =>
      oldDelegate.value != value ||
      oldDelegate.target != target ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.idealZoneColor != idealZoneColor ||
      oldDelegate.fillColor != fillColor ||
      oldDelegate.markerColor != markerColor ||
      oldDelegate.haloColor != haloColor;
}
