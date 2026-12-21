part of 'app.dart';

/// 全年 52 周学习热力图（GitHub 风格点阵），支持点击格子查看当日详情。
class _YearlyHeatmapCard extends StatefulWidget {
  const _YearlyHeatmapCard({required this.store, this.deckId});

  final AppStore store;
  final String? deckId;

  @override
  State<_YearlyHeatmapCard> createState() => _YearlyHeatmapCardState();
}

class _YearlyHeatmapCardState extends State<_YearlyHeatmapCard> {
  final ValueNotifier<String?> _selectedKey = ValueNotifier<String?>(null);
  late Future<AdvancedStatistics> _future = widget.store.advancedStatistics(
    deckId: widget.deckId,
  );
  late int _revision = widget.store.revision;

  @override
  void dispose() {
    _selectedKey.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_YearlyHeatmapCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deckId != widget.deckId ||
        _revision != widget.store.revision) {
      _revision = widget.store.revision;
      _future = widget.store.advancedStatistics(deckId: widget.deckId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final dark = c.brightness == Brightness.dark;
    return FutureBuilder<AdvancedStatistics>(
      future: _future,
      builder: (context, snapshot) {
        final stats = snapshot.data;
        final heatmap = stats?.heatmap ?? const {};
        final today = studyDate(
          DateTime.now(),
          widget.store.preferences.dayStartHour,
        );
        final todayKey = dayKey(today);
        // 对齐到周一，共展示 53 列（约 365 天）
        final startRaw = DateTime(today.year, today.month, today.day - 364);
        final start = DateTime(
          startRaw.year,
          startRaw.month,
          startRaw.day - (startRaw.weekday - 1),
        );
        final totalDays = today.difference(start).inDays + 1;
        final weeks = (totalDays + 6) ~/ 7;
        final maxCount = heatmap.values.isEmpty
            ? 1
            : heatmap.values
                  .map((e) => e.count)
                  .reduce((a, b) => a > b ? a : b);
        final activeDays = heatmap.length;

        // 预计算点阵每格的数据，交由单个 CustomPaint 绘制与 O(1) 坐标命中，消除 3000+ Widget 节点。
        const cellSize = 13.0;
        const cellPad = 1.5;
        const step = cellSize + cellPad * 2; // 16.0
        const monthBarHeight = 16.0;
        final totalCells = weeks * 7;
        final cellCounts = Int32List(totalCells);
        final cellFuture = Uint8List(totalCells);
        final cellKeys = List<String>.filled(totalCells, '');
        for (var w = 0; w < weeks; w++) {
          for (var d = 0; d < 7; d++) {
            final idx = w * 7 + d;
            final date = DateTime(start.year, start.month, start.day + idx);
            final key = dayKey(date);
            cellKeys[idx] = key;
            if (date.isAfter(today)) {
              cellFuture[idx] = 1;
            } else {
              cellCounts[idx] = heatmap[key]?.count ?? 0;
            }
          }
        }

        // 计算每周列顶部的月份提示（相邻标注至少间隔 3 列避免重叠）
        final monthLabels = List<String?>.filled(weeks, null);
        var lastMonth = -1;
        var lastLabeledWeek = -4;
        for (var w = 0; w < weeks; w++) {
          final weekStart = DateTime(
            start.year,
            start.month,
            start.day + w * 7,
          );
          final weekEnd = DateTime(
            start.year,
            start.month,
            start.day + w * 7 + 6,
          );
          final monthToMark = weekStart.month != weekEnd.month
              ? weekEnd.month
              : weekStart.month;
          if (monthToMark != lastMonth) {
            if (w - lastLabeledWeek >= 3) {
              monthLabels[w] = '$monthToMark月';
              lastLabeledWeek = w;
            }
            lastMonth = monthToMark;
          }
        }
        const weekdayLabels = ['一', '', '三', '', '五', '', ''];

        return _AppearanceCard(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.grid_view_rounded, size: 18, color: c.primary),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        '全年学习热力图',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      '近一年活跃 $activeDays 天',
                      style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(
                        top: monthBarHeight + 4,
                        right: 6,
                      ),
                      child: Column(
                        children: [
                          for (final label in weekdayLabels)
                            SizedBox(
                              height: step,
                              child: Center(
                                child: Text(
                                  label,
                                  textScaler: TextScaler.noScaling,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: c.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        reverse: true,
                        padding: const EdgeInsets.only(right: 2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              height: monthBarHeight,
                              width: weeks * step,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  for (var w = 0; w < weeks; w++)
                                    if (monthLabels[w] != null)
                                      // 最右侧两列右对齐，避免“12月”被右边缘裁去半字。
                                      Positioned(
                                        left: w >= weeks - 2
                                            ? null
                                            : w * step + cellPad,
                                        right: w >= weeks - 2 ? 0 : null,
                                        top: 0,
                                        child: Text(
                                          monthLabels[w]!,
                                          textScaler: TextScaler.noScaling,
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: c.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 4),
                            RepaintBoundary(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTapUp: (details) {
                                  final col = details.localPosition.dx ~/ step;
                                  final row = details.localPosition.dy ~/ step;
                                  if (col < 0 ||
                                      col >= weeks ||
                                      row < 0 ||
                                      row >= 7) {
                                    return;
                                  }
                                  final idx = col * 7 + row;
                                  if (cellFuture[idx] == 1) return;
                                  _selectedKey.value = cellKeys[idx];
                                },
                                child: CustomPaint(
                                  size: Size(weeks * step, 7 * step),
                                  painter: _HeatmapGridPainter(
                                    weeks: weeks,
                                    cellSize: cellSize,
                                    cellPad: cellPad,
                                    step: step,
                                    maxCount: maxCount,
                                    cellCounts: cellCounts,
                                    cellFuture: cellFuture,
                                    cellKeys: cellKeys,
                                    defaultKey: todayKey,
                                    selectedKey: _selectedKey,
                                    emptyColor: c.surfaceContainerHighest
                                        .withValues(alpha: dark ? .45 : .6),
                                    primaryColor: c.primary,
                                    borderColor: c.onSurface,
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
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ValueListenableBuilder<String?>(
                      valueListenable: _selectedKey,
                      builder: (_, chosen, _) {
                        final selectedKey = chosen ?? todayKey;
                        final selectedInfo = heatmap[selectedKey];
                        return Text(
                          selectedInfo == null
                              ? '$selectedKey · 当日暂无学习记录'
                              : '$selectedKey · 学习 ${selectedInfo.count} 次 · 用时 ${_studyTime(selectedInfo.elapsedMs)}',
                          style: TextStyle(
                            fontSize: 12,
                            color: c.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        );
                      },
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '少',
                          style: TextStyle(
                            fontSize: 10,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 4),
                        for (final level in [0.0, 0.28, 0.52, 0.76, 0.96]) ...[
                          Container(
                            width: 10,
                            height: 10,
                            margin: const EdgeInsets.symmetric(horizontal: 1.5),
                            decoration: BoxDecoration(
                              color: level == 0
                                  ? c.surfaceContainerHighest.withValues(
                                      alpha: dark ? .45 : .6,
                                    )
                                  : c.primary.withValues(alpha: level),
                              borderRadius: BorderRadius.circular(2.5),
                            ),
                          ),
                        ],
                        const SizedBox(width: 4),
                        Text(
                          '多',
                          style: TextStyle(
                            fontSize: 10,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 单画布绘制全年 53×7 热力图点阵与选中描边，仅在选中格或数据变更时重绘。
class _HeatmapGridPainter extends CustomPainter {
  _HeatmapGridPainter({
    required this.weeks,
    required this.cellSize,
    required this.cellPad,
    required this.step,
    required this.maxCount,
    required this.cellCounts,
    required this.cellFuture,
    required this.cellKeys,
    required this.defaultKey,
    required this.selectedKey,
    required this.emptyColor,
    required this.primaryColor,
    required this.borderColor,
  }) : super(repaint: selectedKey);

  final int weeks;
  final double cellSize;
  final double cellPad;
  final double step;
  final int maxCount;
  final Int32List cellCounts;
  final Uint8List cellFuture;
  final List<String> cellKeys;
  final String defaultKey;
  final ValueListenable<String?> selectedKey;
  final Color emptyColor;
  final Color primaryColor;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final activeKey = selectedKey.value ?? defaultKey;
    const radius = Radius.circular(3.5);
    final levelPaints = <Paint>[
      Paint()..color = emptyColor,
      Paint()..color = primaryColor.withValues(alpha: .28),
      Paint()..color = primaryColor.withValues(alpha: .52),
      Paint()..color = primaryColor.withValues(alpha: .76),
      Paint()..color = primaryColor.withValues(alpha: .96),
    ];
    final selectedBorderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    final denom = math.max(1, maxCount);

    for (var w = 0; w < weeks; w++) {
      final left = w * step + cellPad;
      for (var d = 0; d < 7; d++) {
        final idx = w * 7 + d;
        if (cellFuture[idx] == 1) continue;
        final top = d * step + cellPad;
        final rect = Rect.fromLTWH(left, top, cellSize, cellSize);
        final rrect = RRect.fromRectAndRadius(rect, radius);
        final count = cellCounts[idx];
        final Paint fill;
        if (count <= 0) {
          fill = levelPaints[0];
        } else {
          final ratio = count / denom;
          fill = ratio < 0.25
              ? levelPaints[1]
              : ratio < 0.5
              ? levelPaints[2]
              : ratio < 0.78
              ? levelPaints[3]
              : levelPaints[4];
        }
        canvas.drawRRect(rrect, fill);
        if (cellKeys[idx] == activeKey) {
          canvas.drawRRect(rrect.deflate(0.65), selectedBorderPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_HeatmapGridPainter old) =>
      old.weeks != weeks ||
      old.maxCount != maxCount ||
      old.defaultKey != defaultKey ||
      old.emptyColor != emptyColor ||
      old.primaryColor != primaryColor ||
      old.borderColor != borderColor ||
      !identical(old.cellCounts, cellCounts) ||
      !identical(old.cellFuture, cellFuture);
}

/// 深度多维记忆分析二级页：成熟度构成、FSRS 难度/稳定性分布、24小时时段效率与耗时分布。
class _DeepInsightsPage extends StatefulWidget {
  const _DeepInsightsPage({
    required this.store,
    this.deckId,
    required this.scopeLabel,
  });

  final AppStore store;
  final String? deckId;
  final String scopeLabel;

  @override
  State<_DeepInsightsPage> createState() => _DeepInsightsPageState();
}

class _DeepInsightsPageState extends State<_DeepInsightsPage> {
  late final Future<AdvancedStatistics> _future = widget.store
      .advancedStatistics(deckId: widget.deckId);

  Widget _barChart({
    required BuildContext context,
    required List<({String label, int value, String? badge})> items,
    required Color barColor,
  }) {
    final c = Theme.of(context).colorScheme;
    final textScale = MediaQuery.textScalerOf(context)
        .scale(1.0)
        .clamp(1.0, 1.8);
    final labelWidth = math.min(104.0, 60.0 * textScale);
    final badgeWidth = math.min(92.0, 58.0 * textScale);
    final maxVal = items.isEmpty
        ? 1
        : math.max(
            1,
            items.map((e) => e.value).reduce((a, b) => a > b ? a : b),
          );
    return Column(
      children: [
        for (final item in items) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                SizedBox(
                  width: labelWidth,
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: c.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      height: 12,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: ColoredBox(
                              color: c.surfaceContainerHighest.withValues(
                                alpha: .6,
                              ),
                            ),
                          ),
                          FractionallySizedBox(
                            widthFactor: (item.value / maxVal).clamp(0.0, 1.0),
                            child: ColoredBox(color: barColor),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: badgeWidth,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      item.badge ?? '${item.value}',
                      maxLines: 1,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final diagnosis = [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(
          '统计范围 · ${widget.scopeLabel}',
          style: TextStyle(color: c.onSurfaceVariant, fontSize: 12),
        ),
      ),
      _WeakTopicsPanel(store: widget.store, deckId: widget.deckId),
    ];
    return _SettingsDetail(
      title: '多维记忆分析',
      child: FutureBuilder<AdvancedStatistics>(
        future: _future,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...diagnosis,
                if (snapshot.hasError)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('暂时无法加载记忆分析图表。'),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.all(48),
                    child: Center(
                      child: AppProgress(
                        CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  ),
              ],
            );
          }
          final stats = snapshot.requireData;
          final m = stats.maturity;
          final activeHours = stats.hourly.where((h) => h.count > 0).toList();
          final bestHour = activeHours.where((h) => h.count >= 5).isEmpty
              ? null
              : activeHours
                    .where((h) => h.count >= 5)
                    .reduce(
                      (a, b) => (a.recalled / a.count) >= (b.recalled / b.count)
                          ? a
                          : b,
                    );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _Pill(
                    '统计范围 · ${widget.scopeLabel}',
                    icon: Icons.filter_center_focus_outlined,
                  ),
                ),
              ),
              _WeakTopicsPanel(store: widget.store, deckId: widget.deckId),
              const _AppearanceHeader(
                '记忆成熟度',
                Icons.pie_chart_outline_rounded,
                top: 8,
              ),
              // 1. 卡片成熟度构成
              _AppearanceCard(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              '卡片成熟度构成',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            '共 ${m.total} 张',
                            style: TextStyle(
                              fontSize: 12,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (m.total > 0)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            height: 14,
                            child: Row(
                              children: [
                                for (final seg in [
                                  (m.mature, const Color(0xFF16A34A)),
                                  (m.young, c.primary),
                                  (m.learning, const Color(0xFFF59E0B)),
                                  (m.unseen, c.outlineVariant),
                                  (m.paused, c.surfaceContainerHighest),
                                ])
                                  if (seg.$1 > 0)
                                    Expanded(
                                      flex: seg.$1,
                                      child: ColoredBox(color: seg.$2),
                                    ),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          _MaturityBadge(
                            '成熟 (≥21天)',
                            m.mature,
                            const Color(0xFF16A34A),
                          ),
                          _MaturityBadge('短期 (<21天)', m.young, c.primary),
                          _MaturityBadge(
                            '初学/新卡',
                            m.learning,
                            const Color(0xFFF59E0B),
                          ),
                          _MaturityBadge('未加入', m.unseen, c.outline),
                          _MaturityBadge('已暂停', m.paused, c.onSurfaceVariant),
                          if (m.leech > 0)
                            _MaturityBadge('反复遗忘', m.leech, c.error),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // 2. 记忆稳定性 S 分布
              _AppearanceCard(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        '记忆稳定性（S）分布',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '稳定性 S 代表回忆率跌至 90% 所需的天数，越大记忆越牢固。',
                        style: TextStyle(
                          fontSize: 12,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _barChart(
                        context: context,
                        barColor: c.primary,
                        items: [
                          for (final b in stats.stabilityBins)
                            (label: b.label, value: b.count, badge: null),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // 3. 记忆难度 D (1-10) 分布
              _AppearanceCard(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        '记忆难度（D）分布',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '1 为最简单，10 为极难；高难卡片过多时可拆细或补充记忆线索。',
                        style: TextStyle(
                          fontSize: 12,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _barChart(
                        context: context,
                        barColor: c.tertiary,
                        items: [
                          for (var i = 0; i < stats.difficultyBins.length; i++)
                            (
                              label: '难度 ${i + 1}',
                              value: stats.difficultyBins[i],
                              badge: null,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // 4. 分时段表现分析（0–23 时）
              _AppearanceCard(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        '全天时段学习表现',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        bestHour == null
                            ? '积累各时段正式复习记录后，将自动识别你的高效黄金时段。'
                            : '高效黄金时段：${bestHour.hour.toString().padLeft(2, '0')}:00 档（回忆率 ${(bestHour.recalled / bestHour.count * 100).round()}%，共 ${bestHour.count} 次）。',
                        style: TextStyle(
                          fontSize: 12,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (activeHours.isEmpty)
                        Text(
                          '暂无分时段正式复习记录。',
                          style: TextStyle(
                            fontSize: 13,
                            color: c.onSurfaceVariant,
                          ),
                        )
                      else
                        _barChart(
                          context: context,
                          barColor: c.secondary,
                          items: [
                            for (final h in activeHours)
                              (
                                label: '${h.hour.toString().padLeft(2, '0')}时',
                                value: h.count,
                                badge:
                                    '${h.count} · ${(h.recalled / h.count * 100).round()}%',
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // 5. 单卡作答耗时分布
              _AppearanceCard(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              '单卡作答耗时分布',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            '均耗时 ${stats.avgElapsedSeconds.toStringAsFixed(1)}s',
                            style: TextStyle(
                              fontSize: 12,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _barChart(
                        context: context,
                        barColor: c.primary.withValues(alpha: .8),
                        items: [
                          for (final b in stats.elapsedBins)
                            (label: b.label, value: b.count, badge: null),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// 与主统计使用同样的当前牌组关联，共享卡保留原属牌组的排期参数。
String _insightsScope(String cardId, String? deckId) => deckId == null
    ? '1'
    : 'EXISTS (SELECT 1 FROM card_decks cd WHERE cd.card_id=$cardId AND cd.deck_id=?)';

Future<List<StudyCard>> _readInsightsCards(
  AppStore store,
  String? deckId, {
  Set<String>? ids,
}) async {
  if (ids != null && ids.isEmpty) return [];
  final rows = await store.db.rows(
    "SELECT c.payload FROM cards c JOIN decks d ON d.id=c.deck_id "
    "WHERE c.plan!='paused' AND ${_insightsScope('c.id', deckId)}"
    "${ids == null ? '' : ' AND c.id IN (SELECT value FROM json_each(?))'}",
    [?deckId, if (ids != null) jsonEncode(ids.toList())],
  );
  return [
    for (final row in rows) StudyCard.fromJson(decodeObject(row['payload'])),
  ];
}

Future<List<WeakTopicStat>> loadWeakTopics(
  AppStore store, {
  required WeakTopicDimension dimension,
  String? deckId,
  DateTime? now,
}) async {
  final at = now ?? DateTime.now();
  final cards = await _readInsightsCards(store, deckId);
  final decks = await store.decks();
  final reviews = await store.db.rows(
    "SELECT r.card_id, count(*) FILTER (WHERE r.is_review=1) review_count, "
    "count(*) FILTER (WHERE r.grade=${RecallGrade.forgot.appCode} AND r.is_review=1) lapse_count "
    "FROM review_index r JOIN card_index c ON c.id=r.card_id "
    "WHERE c.plan!='paused' AND r.kind='formal' AND r.reviewed_at<=? "
    "AND ${_insightsScope('r.card_id', deckId)} GROUP BY r.card_id",
    [at.millisecondsSinceEpoch, ?deckId],
  );
  return computeWeakTopics(
    now: at,
    cards: cards,
    decks: decks,
    reviewRows: reviews,
    dimension: dimension,
  );
}

Future<StudyReviewReport> _loadStudyReport(
  AppStore store,
  StudyReportPeriod period,
  String? deckId,
) async {
  final now = DateTime.now();
  final dayStartHour = store.preferences.dayStartHour;
  final start = period.start(now, dayStartHour, previous: true);
  final currentStart = period.start(now, dayStartHour).millisecondsSinceEpoch;
  final bounds = [start.millisecondsSinceEpoch, now.millisecondsSinceEpoch];
  final reviews = await store.db.rows(
    "SELECT r.card_id,r.reviewed_at,r.grade,r.kind,r.elapsed_ms,r.is_review "
    "FROM review_index r "
    "WHERE r.kind IN ('formal','practice') AND r.reviewed_at BETWEEN ? AND ? "
    "AND ${_insightsScope('r.card_id', deckId)}",
    [...bounds, ?deckId],
  );
  final practice = await store.db.rows(
    "SELECT p.studied_at,p.elapsed_ms FROM practice_activity p "
    "WHERE p.studied_at BETWEEN ? AND ? AND ${_insightsScope('p.card_id', deckId)}",
    [...bounds, ?deckId],
  );
  final earlier = await store.db.rows(
    "SELECT r.card_id,count(*) lapses FROM review_index r "
    "WHERE r.kind='formal' AND r.grade=${RecallGrade.forgot.appCode} "
    "AND r.reviewed_at<? AND ${_insightsScope('r.card_id', deckId)} "
    "AND r.is_review=1 GROUP BY r.card_id",
    [bounds.first, ?deckId],
  );
  final decks = await store.decks();
  final earlierLapses = {
    for (final row in earlier) row['card_id'] as String: row['lapses'] as int,
  };
  final lapses = {...earlierLapses};
  final candidates = <String>{};
  for (final row in reviews) {
    if (row['kind'] != 'formal' ||
        row['is_review'] != 1 ||
        row['grade'] != RecallGrade.forgot.appCode) {
      continue;
    }
    final id = row['card_id'] as String;
    lapses.update(id, (count) => count + 1, ifAbsent: () => 1);
    if ((row['reviewed_at'] as int) >= currentStart) candidates.add(id);
  }
  for (final MapEntry(key: id, value: count) in lapses.entries) {
    if (count >= weakTopicLeechThreshold) candidates.add(id);
  }
  final cards = await _readInsightsCards(store, deckId, ids: candidates);
  return computeStudyReport(
    now: now,
    dayStartHour: dayStartHour,
    period: period,
    cards: cards,
    decks: decks,
    reviewRows: reviews,
    practiceRows: practice,
    earlierLapses: earlierLapses,
    deckName: deckId == null
        ? '全部牌组'
        : decks.where((deck) => deck.id == deckId).firstOrNull?.name ?? '所选牌组',
  );
}

Future<void> _startStatisticsPractice(
  BuildContext context,
  AppStore store,
  List<String> cardIds,
  String? deckId,
) async {
  final bool started;
  try {
    // 在同一事务内校验并写入队列，事务提交后再广播变更，避免监听器捕获已关闭的事务上下文。
    started = await store.db.transaction(() async {
      final cards = await _readInsightsCards(
        store,
        deckId,
        ids: cardIds.toSet(),
      );
      final validIds = cards.map((card) => card.id).toSet();
      final seen = <String>{};
      final queue = <String>[];
      for (final id in cardIds) {
        if (validIds.contains(id) && seen.add(id)) queue.add(id);
      }
      if (!context.mounted || queue.isEmpty) return false;
      final session = PracticeSession(
        deckId: deckId ?? '',
        queue: queue,
        total: queue.length,
      );
      await store.setSetting('practiceSession', jsonEncode(session.toJson()));
      return true;
    });
    if (started) store.changed();
  } on FormatException catch (error) {
    if (context.mounted) _toast(context, error.message);
    return;
  } catch (error, stack) {
    DiagnosticLog.instance.error('启动统计特训', error, stack);
    if (context.mounted) _toast(context, '暂时无法开始特训，请稍后再试。');
    return;
  }
  if (!context.mounted) return;
  if (!started) {
    _toast(context, '当前范围暂无可特训的卡片。');
    return;
  }
  await _push(context, _PracticePage(store: store));
}

String _insightsPercent(double value) => '${(value * 100).toStringAsFixed(1)}%';

ButtonStyle _statisticsOutlineStyle(BuildContext context) {
  final c = Theme.of(context).colorScheme;
  return OutlinedButton.styleFrom(
    minimumSize: const Size(0, 36),
    padding: const EdgeInsets.symmetric(horizontal: 14),
    side: BorderSide(color: c.primary.withValues(alpha: .35)),
    shape: const StadiumBorder(),
  ).merge(ElasticPress.buttonStyle);
}

class _WeakTopicsPanel extends StatefulWidget {
  const _WeakTopicsPanel({required this.store, this.deckId});

  final AppStore store;
  final String? deckId;

  @override
  State<_WeakTopicsPanel> createState() => _WeakTopicsPanelState();
}

class _WeakTopicsPanelState extends State<_WeakTopicsPanel> {
  static const _visibleCount = 8;
  WeakTopicDimension _dimension = WeakTopicDimension.tag;
  final _topics = <WeakTopicDimension, Future<List<WeakTopicStat>>>{};
  bool _expanded = false, _training = false;
  late int _revision;

  @override
  void initState() {
    super.initState();
    _revision = widget.store.revision;
    widget.store.dataRevision.addListener(_onStoreChanged);
  }

  @override
  void didUpdateWidget(_WeakTopicsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store || oldWidget.deckId != widget.deckId) {
      if (oldWidget.store != widget.store) {
        oldWidget.store.dataRevision.removeListener(_onStoreChanged);
        widget.store.dataRevision.addListener(_onStoreChanged);
      }
      _revision = widget.store.revision;
      _topics.clear();
      _expanded = false;
    }
  }

  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    final revision = widget.store.revision;
    if (_revision == revision) return;
    setState(() {
      _revision = revision;
      _topics.clear();
    });
  }

  Future<void> _train(WeakTopicStat topic) async {
    if (_training) return;
    setState(() => _training = true);
    await _startStatisticsPractice(
      context,
      widget.store,
      topic.cardIds,
      widget.deckId,
    );
    if (mounted) setState(() => _training = false);
  }

  Widget _topicRow(WeakTopicStat topic) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final detail = theme.textTheme.bodySmall!.copyWith(
      color: c.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final retention = topic.averageRetention;
    final lapseRate = topic.lapseRate;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  topic.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: _training ? null : () => _train(topic),
                child: const Text('特训'),
              ),
            ],
          ),
          Text(
            '${topic.cardCount} 张卡片 · 已学 ${topic.learnedCount} 张',
            style: TextStyle(color: c.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          Text(
            retention == null
                ? '记忆保留率暂无估计'
                : '平均记忆保留率 ${_insightsPercent(retention)}',
          ),
          if (retention != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: AppProgress(
                LinearProgressIndicator(
                  value: retention,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(999),
                  backgroundColor: c.surfaceContainerHighest,
                  color: c.primary,
                  trackGap: 0,
                  stopIndicatorRadius: 0,
                  semanticsLabel: '平均记忆保留率',
                ),
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                lapseRate == null
                    ? '遗忘率暂无数据'
                    : '遗忘率 ${_insightsPercent(lapseRate)}',
                style: detail,
              ),
              Text('难点卡 ${topic.leechCount} 张', style: detail),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final typeName = _dimension == WeakTopicDimension.tag ? '标签' : '章节';
    final future = _topics.putIfAbsent(
      _dimension,
      () => loadWeakTopics(
        widget.store,
        dimension: _dimension,
        deckId: widget.deckId,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _AppearanceHeader('薄弱知识点诊断', Icons.find_in_page_outlined),
        _AppearanceCard(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _StatsChoices<WeakTopicDimension>(
                  options: const {
                    WeakTopicDimension.tag: '按标签',
                    WeakTopicDimension.chapter: '按章节',
                  },
                  value: _dimension,
                  onChanged: (dimension) => setState(() {
                    _dimension = dimension;
                    _expanded = false;
                  }),
                ),
                const SizedBox(height: 12),
                FutureBuilder<List<WeakTopicStat>>(
                  future: future,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(
                        child: AppProgress(CircularProgressIndicator()),
                      );
                    }
                    if (snapshot.hasError) {
                      return TextButton(
                        onPressed: () =>
                            setState(() => _topics.remove(_dimension)),
                        child: const Text('诊断加载失败，点击重试'),
                      );
                    }
                    final topics = snapshot.requireData;
                    if (topics.isEmpty) {
                      return Text('当前范围还没有添加$typeName的卡片。');
                    }
                    if (!topics.any((topic) => topic.learnedCount > 0)) {
                      return Text('当前$typeName中的卡片还没有学习记录，学过后就能查看掌握情况。');
                    }
                    final shown = _expanded
                        ? topics
                        : topics.take(_visibleCount);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (index, topic) in shown.indexed) ...[
                          if (index > 0) _settingsDivider,
                          _topicRow(topic),
                        ],
                        if (topics.length > _visibleCount)
                          TextButton(
                            onPressed: () =>
                                setState(() => _expanded = !_expanded),
                            child: Text(
                              _expanded ? '收起' : '展开全部 ${topics.length} 项',
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _StudyReportPage extends StatefulWidget {
  const _StudyReportPage({required this.store, this.deckId});

  final AppStore store;
  final String? deckId;

  @override
  State<_StudyReportPage> createState() => _StudyReportPageState();
}

class _StudyReportPageState extends State<_StudyReportPage> {
  StudyReportPeriod _period = StudyReportPeriod.weekly;
  Future<StudyReviewReport>? _report;
  late int _revision;
  bool _training = false, _saving = false, _editing = false;

  @override
  void initState() {
    super.initState();
    _revision = widget.store.revision;
    widget.store.dataRevision.addListener(_onStoreChanged);
  }

  @override
  void didUpdateWidget(_StudyReportPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store || oldWidget.deckId != widget.deckId) {
      if (oldWidget.store != widget.store) {
        oldWidget.store.dataRevision.removeListener(_onStoreChanged);
        widget.store.dataRevision.addListener(_onStoreChanged);
      }
      _revision = widget.store.revision;
      _report = null;
    }
  }

  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    final revision = widget.store.revision;
    if (_revision == revision) return;
    setState(() {
      _revision = revision;
      _report = null;
    });
  }

  Future<void> _copy(StudyReviewReport report) async {
    try {
      await Clipboard.setData(
        ClipboardData(text: formatStudyReportMarkdown(report)),
      );
      if (mounted) _toast(context, '已复制 Markdown');
    } catch (error, stack) {
      DiagnosticLog.instance.error('复制学习报告', error, stack);
      if (mounted) _toast(context, '复制失败，可以试试导出文件。');
    }
  }

  Future<void> _save(StudyReviewReport report) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await file_export.saveBytes(
        '学习${report.period.label}_${dayKey(report.periodStart)}.md',
        utf8.encode(formatStudyReportMarkdown(report)),
      );
    } catch (error, stack) {
      DiagnosticLog.instance.error('导出学习报告', error, stack);
      if (mounted) _toast(context, '导出失败，可以试试复制 Markdown。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit(StubbornCardEntry entry) async {
    if (_editing) return;
    _editing = true;
    try {
      final card = await widget.store.card(entry.cardId);
      final deck = card == null ? null : await widget.store.deck(card.deckId);
      if (!mounted) return;
      if (card == null || deck == null) {
        _toast(context, '这张卡片已不在当前资料库中。');
        setState(() => _report = null);
      } else {
        await _push(
          context,
          _EditorPage(store: widget.store, deck: deck, card: card),
        );
      }
    } catch (error, stack) {
      DiagnosticLog.instance.error('打开难卡', error, stack);
      if (mounted) _toast(context, '暂时无法打开这张卡片。');
    } finally {
      _editing = false;
    }
  }

  Future<void> _train(StudyReviewReport report) async {
    if (_training) return;
    setState(() => _training = true);
    await _startStatisticsPractice(context, widget.store, [
      for (final card in report.topStubbornCards) card.cardId,
    ], widget.deckId);
    if (mounted) setState(() => _training = false);
  }

  Widget _overview(StudyReviewReport report) {
    final metrics = report.metrics;
    return Column(
      spacing: 8,
      children: [
        for (var index = 0; index < metrics.length; index += 2)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Expanded(child: _metricCard(metrics[index])),
                Expanded(child: _metricCard(metrics[index + 1])),
              ],
            ),
          ),
      ],
    );
  }

  Widget _metricCard(StudyReportMetric metric) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final detail = theme.textTheme.bodySmall!.copyWith(
      color: c.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final (background, foreground) = switch (metric.change) {
      final change when change.startsWith('↑') => (
        c.primaryContainer,
        c.onPrimaryContainer,
      ),
      final change when change.startsWith('↓') => (
        c.errorContainer,
        c.onErrorContainer,
      ),
      _ => (c.surfaceContainerHighest, c.onSurfaceVariant),
    };
    return _AppearanceCard(
      radius: 18,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(metric.label, style: detail),
            const SizedBox(height: 4),
            Text(
              metric.current,
              style: theme.textTheme.titleLarge!.copyWith(
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 4),
            Text('上期 ${metric.previous}', style: detail),
            const Spacer(),
            const SizedBox(height: 8),
            DecoratedBox(
              decoration: ShapeDecoration(
                color: background,
                shape: const StadiumBorder(),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Text(
                  metric.change,
                  style: detail.copyWith(color: foreground),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hours(StudyReviewReport report) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final best = report.bestHour;
    if (best == null) return const Text('本期暂无正式复习记录。');
    final detail = theme.textTheme.bodySmall!.copyWith(
      color: c.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final maximum = report.hourlyBreakdown
        .map((hour) => hour.reviewCount)
        .reduce(math.max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          best.timeLabel,
          style: TextStyle(
            color: c.primary,
            fontSize: 20,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            Text('复习 ${best.reviewCount} 次', style: detail),
            Text('正确率 ${_insightsPercent(best.passRate!)}', style: detail),
            Text('用时 ${_studyTime(best.totalDurationMs)}', style: detail),
          ],
        ),
        if (best.reviewCount < 3)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('样本较少，显示复习最集中的时段。', style: detail),
          ),
        const SizedBox(height: 12),
        SizedBox(
          height: 48,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final hour in report.hourlyBreakdown)
                Expanded(
                  child: Semantics(
                    label: '${hour.timeLabel}，复习 ${hour.reviewCount} 次',
                    selected: hour.hour == best.hour,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1),
                      child: Container(
                        height: 2 + 46 * hour.reviewCount / maximum,
                        decoration: BoxDecoration(
                          color: hour.hour == best.hour
                              ? c.primary
                              : c.primary.withValues(
                                  alpha: hour.reviewCount == 0 ? .20 : .72,
                                ),
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(3),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(child: Text('0', style: detail)),
            for (final hour in [6, 12, 18])
              Expanded(
                flex: 2,
                child: Text(
                  '$hour',
                  style: detail,
                  textAlign: TextAlign.center,
                ),
              ),
            Expanded(
              child: Text('24', style: detail, textAlign: TextAlign.end),
            ),
          ],
        ),
      ],
    );
  }

  Widget _stubbornCards(StudyReviewReport report) {
    final cards = report.topStubbornCards;
    if (cards.isEmpty) return const Text('暂无需要集中巩固的难卡。');
    final c = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, entry) in cards.indexed) ...[
          if (index > 0) _settingsDivider,
          _stubbornCardRow(entry, index + 1),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
          child: ElasticPress(
            enabled: !_training,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: c.primaryContainer,
                foregroundColor: c.onPrimaryContainer,
                minimumSize: const Size(0, 44),
                shape: const StadiumBorder(),
              ).merge(ElasticPress.buttonStyle),
              onPressed: _training ? null : () => _train(report),
              child: const Text('一键特训这几张难卡', textAlign: TextAlign.center),
            ),
          ),
        ),
      ],
    );
  }

  Widget _stubbornCardRow(StubbornCardEntry entry, int rank) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return InkWell(
      onTap: () => _edit(entry),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              constraints: const BoxConstraints(minWidth: 30),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
              decoration: ShapeDecoration(
                color: c.secondaryContainer,
                shape: const StadiumBorder(),
              ),
              child: Text(
                '$rank',
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium!.copyWith(
                  color: c.onSecondaryContainer,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entry.preview, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(
                    '${entry.deckName} · 本期忘记 ${entry.periodLapses} 次 · 累计 ${entry.lapses} 次',
                    style: theme.textTheme.bodySmall!.copyWith(
                      color: c.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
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
    );
  }

  @override
  Widget build(BuildContext context) => _SettingsDetail(
    title: '学习复盘报告',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StatsChoices<StudyReportPeriod>(
          options: const {
            StudyReportPeriod.weekly: '近 7 天周报',
            StudyReportPeriod.monthly: '近 30 天月报',
          },
          value: _period,
          onChanged: (value) {
            if (_period == value) return;
            setState(() {
              _period = value;
              _report = null;
            });
          },
        ),
        const SizedBox(height: 12),
        FutureBuilder<StudyReviewReport>(
          future: _report ??= _loadStudyReport(
            widget.store,
            _period,
            widget.deckId,
          ),
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done &&
                snapshot.data?.period != _period) {
              return const Center(
                child: AppProgress(CircularProgressIndicator()),
              );
            }
            if (snapshot.hasError) {
              return TextButton(
                onPressed: () => setState(() => _report = null),
                child: const Text('报告加载失败，点击重试'),
              );
            }
            final report = snapshot.requireData;
            final outlineStyle = _statisticsOutlineStyle(context);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(report.deckName),
                Text(report.dateRange),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    ElasticPress(
                      child: OutlinedButton(
                        style: outlineStyle,
                        onPressed: () => _copy(report),
                        child: const Text('复制 Markdown'),
                      ),
                    ),
                    ElasticPress(
                      enabled: !_saving,
                      child: OutlinedButton(
                        style: outlineStyle,
                        onPressed: _saving ? null : () => _save(report),
                        child: const Text('导出 .md 文件'),
                      ),
                    ),
                  ],
                ),
                const _AppearanceHeader('核心数据', Icons.analytics_outlined),
                _overview(report),
                const _AppearanceHeader('高效学习时段', Icons.schedule),
                _AppearanceCard(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: _hours(report),
                  ),
                ),
                const _AppearanceHeader('顽固难卡 · 最多 5 张', Icons.style_outlined),
                _AppearanceCard(
                  child: report.topStubbornCards.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(16),
                          child: _stubbornCards(report),
                        )
                      : _stubbornCards(report),
                ),
                const _AppearanceHeader('复盘建议', Icons.lightbulb_outline),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(report.suggestion),
                ),
              ],
            );
          },
        ),
      ],
    ),
  );
}

class _MaturityBadge extends StatelessWidget {
  const _MaturityBadge(this.label, this.count, this.color);
  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          '$label $count',
          style: TextStyle(
            fontSize: 12,
            color: c.onSurface,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// FSRS-6 长期复习负载模拟器与 CMRR（最小复习成本最优保留率）测算页。
class _FsrsSimulatorPage extends StatefulWidget {
  const _FsrsSimulatorPage({required this.store, this.initialDeckId});

  final AppStore store;
  final String? initialDeckId;

  @override
  State<_FsrsSimulatorPage> createState() => _FsrsSimulatorPageState();
}

class _FsrsSimulatorPageState extends State<_FsrsSimulatorPage> {
  List<DeckData> _decks = const [];
  String? _deckId;
  List<SimCardSeed> _seeds = const [];
  double _avgSeconds = 8.0;
  int _dailyNew = 20;
  double _retention = 0.90;
  int _days = 180;
  int _maxInterval = 36500;
  List<double> _params = kFsrs6DefaultParams;

  SimulationResult? _result;
  CmrrResult? _cmrr;
  bool _loading = true;
  bool _runningSim = false;
  bool _runningCmrr = false;

  @override
  void initState() {
    super.initState();
    _deckId = widget.initialDeckId;
    _init();
  }

  Future<void> _init() async {
    final decks = await widget.store.decks();
    if (!mounted) return;
    _decks = decks;
    if (_deckId != null && !decks.any((d) => d.id == _deckId)) {
      _deckId = null;
    }
    await _loadDeckSeeds();
  }

  DeckData? get _selectedDeck =>
      _deckId == null ? null : _decks.where((d) => d.id == _deckId).firstOrNull;

  int _seedGen = 0;
  int _simGen = 0;
  int _cmrrGen = 0;

  Future<void> _loadDeckSeeds() async {
    final gen = ++_seedGen;
    _cmrrGen++;
    setState(() {
      _loading = true;
      _cmrr = null;
      _runningCmrr = false;
    });
    try {
      final deck = _selectedDeck;
      final data = await widget.store.simulationSeeds(deckId: _deckId);
      if (!mounted || gen != _seedGen) return;
      setState(() {
        _seeds = data.seeds;
        _avgSeconds = data.avgSeconds;
        _dailyNew = (deck?.newLimit ?? 20).clamp(5, 100);
        _retention = (deck?.effectiveTargetRetention ?? 0.90).clamp(0.72, 0.96);
        _maxInterval = deck?.effectiveMaxInterval ?? 36500;
        _params = deck != null && Fsrs6.acceptsParams(deck.params)
            ? deck.params
            : kFsrs6DefaultParams;
      });
    } finally {
      if (mounted && gen == _seedGen) {
        setState(() => _loading = false);
      }
    }
    if (!mounted || gen != _seedGen) return;
    await _runSimulation();
  }

  SimulationConfig _currentConfig() => SimulationConfig(
    params: _params,
    targetRetention: _retention,
    maxInterval: _maxInterval,
    dailyNewLimit: _dailyNew,
    dailyReviewLimit: _selectedDeck?.reviewLimit ?? 300,
    days: _days,
    avgSecondsPerReview: _avgSeconds,
    // 若牌组剩余新卡少，也提供至少 365 天的新增假设池，方便评估长期负荷
    newCardPool: _seeds.isEmpty ? _dailyNew * _days : 0,
    existingCards: _seeds,
  );

  Future<void> _runSimulation() async {
    final gen = ++_simGen;
    setState(() => _runningSim = true);
    try {
      final cfg = _currentConfig();
      if (kIsWeb) await Future<void>.delayed(Duration.zero);
      if (!mounted || gen != _simGen) return;
      final res = kIsWeb
          ? simulateFsrs6(cfg)
          : await compute(simulateFsrs6, cfg);
      if (!mounted || gen != _simGen) return;
      setState(() => _result = res);
    } finally {
      if (mounted && gen == _simGen) {
        setState(() => _runningSim = false);
      }
    }
  }

  Future<void> _runCmrr() async {
    final gen = ++_cmrrGen;
    setState(() => _runningCmrr = true);
    try {
      final cfg = _currentConfig();
      if (kIsWeb) await Future<void>.delayed(Duration.zero);
      if (!mounted || gen != _cmrrGen) return;
      final res = kIsWeb
          ? computeRecommendedRetention(cfg)
          : await compute(computeRecommendedRetention, cfg);
      if (!mounted || gen != _cmrrGen) return;
      setState(() => _cmrr = res);
    } finally {
      if (mounted && gen == _cmrrGen) {
        setState(() => _runningCmrr = false);
      }
    }
  }

  Future<void> _applyRetentionToDeck(double target) async {
    final deck = _selectedDeck;
    if (deck == null) return;
    await _action(context, () async {
      final current = await widget.store.deck(deck.id);
      if (current == null) return;
      await widget.store.putDeck(
        DeckData.fromJson({...current.toJson(), 'targetRetention': target}),
      );
      if (mounted) {
        setState(() => _retention = target);
        _toast(
          context,
          '已将 ${current.name} 的目标保留率更新为 ${(target * 100).round()}%',
        );
      }
      await _runSimulation();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final res = _result;
    final deckOptions = <String?, String>{
      null: '全部牌组',
      for (final d in _decks) d.id: d.name,
    };

    return _SettingsDetail(
      title: 'FSRS 复习负载模拟器',
      child: _loading
          ? const Padding(
              padding: EdgeInsets.all(48),
              child: Center(
                child: AppProgress(CircularProgressIndicator(strokeWidth: 2)),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _AppearanceHeader('模拟参数', Icons.tune_rounded, top: 4),
                _AppearanceCard(
                  child: Column(
                    children: [
                      _AppearanceMenu<String?>(
                        title: '模拟范围',
                        value: _deckId,
                        options: deckOptions,
                        onChanged: (v) {
                          _deckId = v;
                          _loadDeckSeeds();
                        },
                      ),
                      _settingsDivider,
                      _AppearanceMenu<int>(
                        title: '模拟跨度',
                        value: _days,
                        options: const {
                          90: '未来 90 天（3 个月）',
                          180: '未来 180 天（半年）',
                          365: '未来 365 天（1 年）',
                        },
                        onChanged: (v) {
                          setState(() => _days = v);
                          _runSimulation();
                        },
                      ),
                      _settingsDivider,
                      _PreferenceSlider(
                        title: '每日新卡数',
                        value: _dailyNew.toDouble(),
                        min: 0,
                        max: 100,
                        divisions: 20,
                        label: '$_dailyNew 张/天',
                        onChanged: (v) => setState(() => _dailyNew = v.round()),
                        onChangeEnd: (_) => _runSimulation(),
                      ),
                      _settingsDivider,
                      _PreferenceSlider(
                        title: '目标保留率',
                        value: _retention,
                        min: 0.72,
                        max: 0.96,
                        divisions: 24,
                        label: '${(_retention * 100).round()}%',
                        onChanged: (v) => setState(() => _retention = v),
                        onChangeEnd: (_) => _runSimulation(),
                      ),
                      const SizedBox(height: 6),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                _settingsFootnote(
                  context,
                  '基于当前卡片的 FSRS-6 记忆状态与历史单卡均耗时（${_avgSeconds.toStringAsFixed(1)} 秒/张），推演未来每日复习量与时间压力。',
                ),
                if (res != null) ...[
                  const _AppearanceHeader(
                    '负荷预测',
                    Icons.trending_up_rounded,
                    top: 20,
                  ),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final values = [
                        res.avgDailyReviews.toStringAsFixed(0),
                        '${res.peakDailyReviews}',
                        res.avgDailyMinutes.toStringAsFixed(1),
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
                      final available = math.max(
                        24.0,
                        (constraints.maxWidth - 20) / 3 - 32,
                      );
                      final fontSize = widest <= 0
                          ? 27.0
                          : math.max(
                              14.0,
                              27.0 * math.min(1.0, available / widest),
                            );
                      return IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: _Metric(
                                label: '日均学习量',
                                value: values[0],
                                unit: '张/天',
                                fontSize: fontSize,
                                icon: Icons.layers_outlined,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _Metric(
                                label: '峰值日负荷',
                                value: values[1],
                                unit: '张',
                                fontSize: fontSize,
                                icon: Icons.trending_up_rounded,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _Metric(
                                label: '预计日耗时',
                                value: values[2],
                                unit: '分钟',
                                fontSize: fontSize,
                                icon: Icons.schedule_rounded,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  _AppearanceCard(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  '每日复习量趋势预测',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (_runningSim)
                                const SizedBox.square(
                                  dimension: 14,
                                  child: AppProgress(
                                    CircularProgressIndicator(strokeWidth: 2),
                                  ),
                                )
                              else
                                Text(
                                  '期末掌握约 ${res.finalMemorized.round()} 张',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: c.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          SizedBox(
                            height: 170,
                            child: CustomPaint(
                              painter: _SimLoadPainter(
                                points: res.daily,
                                lineColor: c.primary,
                                fillColor: c.primary.withValues(alpha: .16),
                                gridColor: c.outlineVariant.withValues(
                                  alpha: .5,
                                ),
                                textColor: c.onSurfaceVariant,
                                textScaler: MediaQuery.textScalerOf(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                const _AppearanceHeader(
                  '最优保留率（CMRR）',
                  Icons.auto_graph_rounded,
                  top: 20,
                ),
                _AppearanceCard(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          '推荐目标保留率测算（CMRR）',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '在 72%–95% 之间对比“每记住 1 张卡片所需的复习时间成本”，找出性价比最高的黄金保留率。',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.5,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 12),
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            shape: const StadiumBorder(),
                            minimumSize: const Size(0, 44),
                          ),
                          onPressed: _runningCmrr ? null : _runCmrr,
                          icon: _runningCmrr
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: AppProgress(
                                    CircularProgressIndicator(strokeWidth: 2),
                                  ),
                                )
                              : const Icon(Icons.auto_graph_rounded),
                          label: Text(
                            _runningCmrr ? '正在测算多档保留率…' : '测算最优保留率（CMRR）',
                          ),
                        ),
                        if (_cmrr != null) ...[
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: ShapeDecoration(
                              color: c.primaryContainer.withValues(alpha: .55),
                              shape: RoundedSuperellipseBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.recommend_rounded, color: c.primary),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    '推荐目标保留率：${(_cmrr!.recommendedRetention * 100).round()}%（复习时间成本最低）',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: c.onPrimaryContainer,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          for (final item in _cmrr!.candidates)
                            Builder(
                              builder: (context) {
                                final isRec =
                                    item.retention ==
                                    _cmrr!.recommendedRetention;
                                final isCurrent =
                                    (item.retention - _retention).abs() < 0.005;
                                return InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: () {
                                    setState(() => _retention = item.retention);
                                    _runSimulation();
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 6,
                                    ),
                                    decoration: isCurrent
                                        ? BoxDecoration(
                                            color: c.primary.withValues(
                                              alpha: .08,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          )
                                        : null,
                                    child: LayoutBuilder(
                                      builder: (context, box) {
                                        final pctText = Text(
                                          '${(item.retention * 100).round()}%',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: isRec || isCurrent
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: isRec || isCurrent
                                                ? c.primary
                                                : c.onSurface,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        );
                                        final loadText = Text(
                                          '日均 ${item.avgDailyReviews.toStringAsFixed(0)} 张 · ${item.avgDailyMinutes.toStringAsFixed(1)} 分/天',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: c.onSurfaceVariant,
                                          ),
                                        );
                                        final costText = Text(
                                          '成本 ${item.minutesPerMemorized.toStringAsFixed(2)} 分/张',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: isRec
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: isRec
                                                ? c.primary
                                                : c.onSurface,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        );
                                        final narrow =
                                            box.maxWidth < 290 ||
                                            MediaQuery.textScalerOf(context)
                                                    .scale(1.0) >
                                                1.25;
                                        if (narrow) {
                                          return Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              Row(
                                                children: [
                                                  pctText,
                                                  const SizedBox(width: 10),
                                                  Expanded(
                                                    child: Align(
                                                      alignment:
                                                          Alignment.centerRight,
                                                      child: costText,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 2),
                                              loadText,
                                            ],
                                          );
                                        }
                                        return Row(
                                          children: [
                                            SizedBox(width: 44, child: pctText),
                                            const SizedBox(width: 6),
                                            Expanded(child: loadText),
                                            const SizedBox(width: 8),
                                            costText,
                                          ],
                                        );
                                      },
                                    ),
                                  ),
                                );
                              },
                            ),
                          if (_selectedDeck != null) ...[
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: () => _applyRetentionToDeck(
                                _cmrr!.recommendedRetention,
                              ),
                              child: Text(
                                '将 ${(_cmrr!.recommendedRetention * 100).round()}% 应用到「${_selectedDeck!.name}」',
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _SimLoadPainter extends CustomPainter {
  const _SimLoadPainter({
    required this.points,
    required this.lineColor,
    required this.fillColor,
    required this.gridColor,
    required this.textColor,
    required this.textScaler,
  });

  final List<SimulationDayPoint> points;
  final Color lineColor;
  final Color fillColor;
  final Color gridColor;
  final Color textColor;
  final TextScaler textScaler;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty || size.width <= 32 || size.height <= 24) return;
    final maxY = math.max(
      10,
      points.map((p) => p.totalLoad).reduce((a, b) => a > b ? a : b),
    );
    final labelStyle = TextStyle(fontSize: 10, color: textColor);
    final maxLabelPainter = TextPainter(
      text: TextSpan(text: '$maxY', style: labelStyle),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout();
    final leftPad = math.max(36.0, maxLabelPainter.width + 10.0);
    final bottomPad = math.max(20.0, maxLabelPainter.height + 8.0);
    maxLabelPainter.dispose();

    const topPad = 8.0;
    final chartW = size.width - leftPad - 8;
    final chartH = size.height - bottomPad - topPad;
    if (chartW <= 12 || chartH <= 12) return;

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.7;
    for (var i = 0; i <= 3; i++) {
      final y = topPad + chartH * i / 3;
      canvas.drawLine(
        Offset(leftPad, y),
        Offset(leftPad + chartW, y),
        gridPaint,
      );
      final labelVal = ((1 - i / 3) * maxY).round();
      final tp = TextPainter(
        text: TextSpan(text: '$labelVal', style: labelStyle),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      tp.paint(canvas, Offset(leftPad - tp.width - 6, y - tp.height / 2));
      tp.dispose();
    }

    final linePath = Path();
    final fillPath = Path();
    final n = points.length;
    for (var i = 0; i < n; i++) {
      final x = leftPad + (n <= 1 ? 0 : chartW * i / (n - 1));
      final y = topPad + chartH * (1 - points[i].totalLoad / maxY);
      if (i == 0) {
        linePath.moveTo(x, y);
        fillPath.moveTo(x, topPad + chartH);
        fillPath.lineTo(x, y);
      } else {
        linePath.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }
    fillPath.lineTo(leftPad + chartW, topPad + chartH);
    fillPath.close();

    canvas.drawPath(fillPath, Paint()..color = fillColor);
    canvas.drawPath(
      linePath,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // X 轴首中尾标签
    for (final ratio in [0.0, 0.5, 1.0]) {
      final day = (ratio * (n - 1)).round() + 1;
      final tp = TextPainter(
        text: TextSpan(text: '第$day天', style: labelStyle),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      final x = (leftPad + chartW * ratio - tp.width / 2).clamp(
        leftPad,
        size.width - tp.width,
      );
      tp.paint(canvas, Offset(x, size.height - tp.height));
      tp.dispose();
    }
  }

  @override
  bool shouldRepaint(_SimLoadPainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.lineColor != lineColor ||
      oldDelegate.fillColor != fillColor ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.textColor != textColor ||
      oldDelegate.textScaler != textScaler;
}
