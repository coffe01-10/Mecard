part of 'app_store.dart';

/// 检测当前本地时区在近两年是否存在夏令时切换：
/// 无夏令时（如东八区/日本/新加坡等）返回恒定 UTC 偏移毫秒数，用于 SQLite 纯整数天/小时分桶，
/// 彻底消除数万次 OS `localtime` 系统调用；有夏令时地区返回 null，自动回退 `strftime(..., 'localtime')`。
int? _fixedLocalOffsetMs(DateTime now) {
  final cur = now.timeZoneOffset;
  final y = now.year;
  if (DateTime(y, 1, 1).timeZoneOffset != cur ||
      DateTime(y, 7, 1).timeZoneOffset != cur ||
      DateTime(y - 1, 1, 1).timeZoneOffset != cur ||
      DateTime(y - 1, 7, 1).timeZoneOffset != cur) {
    return null;
  }
  return cur.inMilliseconds;
}

String _dayKeyFromEpochDay(int dayNum) =>
    dayKey(DateTime.utc(1970, 1, 1).add(Duration(days: dayNum)));

typedef _DeckCounts = ({
  Map<String, Map<String, int>> byDeck,
  Map<String, int> totals,
});

mixin _AppStoreStatisticsMixin on _AppStoreBase, _AppStoreStudyMixin {
  final _retentionCache =
      <(String, int, String?), Future<Map<String, dynamic>>>{};
  final _learningCache =
      <(String, StatisticsPeriod, String?), Future<List<LearningBucket>>>{};
  final _advancedStatsCache = <(String, String?), Future<AdvancedStatistics>>{};
  final _simSeedsCache =
      <
        (String, String?),
        Future<({List<SimCardSeed> seeds, double avgSeconds, int unseenCount})>
      >{};

  @override
  void _clearStatisticsCaches() {
    _retentionCache.clear();
    _learningCache.clear();
    _advancedStatsCache.clear();
    _simSeedsCache.clear();
  }

  Future<({int planned, double dailyNew, double dailyReview})> learningLoad({
    int days = 30,
    DateTime? at,
  }) async {
    final now = at ?? DateTime.now();
    final today = studyDate(now, preferences.dayStartHour);
    final start = DateTime(
      today.year,
      today.month,
      today.day - days + 1,
      preferences.dayStartHour,
    ).millisecondsSinceEpoch;
    final end = studyDayEnd(now).millisecondsSinceEpoch;
    final cards = (await db.rows(
      "SELECT count(*) planned FROM card_index WHERE plan='active'",
    )).first;
    final reviews = (await db.rows(
      "SELECT count(*) attempts, count(*) FILTER (WHERE r.is_review=1) reviewed "
      "FROM review_index r JOIN card_index c ON c.id=r.card_id "
      "WHERE c.plan='active' AND r.kind='formal' AND r.reviewed_at>=? AND r.reviewed_at<?",
      [start, end],
    )).first;
    return (
      planned: cards['planned'] as int,
      dailyNew:
          ((reviews['attempts'] as int) - (reviews['reviewed'] as int)) / days,
      dailyReview: (reviews['reviewed'] as int) / days,
    );
  }

  static const _emptyCounts = <String, int>{
    'total': 0,
    'active': 0,
    'library': 0,
    'paused': 0,
    'learned': 0,
  };

  Future<Map<String, Map<String, int>>> countsByDeck() async =>
      (await (_countsByDeckCache ??= _readCountsByDeck())).byDeck;

  Future<_DeckCounts> _readCountsByDeck() {
    late final Future<_DeckCounts> pending;
    pending = _aggregateCounts().then(
      (value) {
        if (identical(_countsByDeckCache, pending)) {
          _resolvedCountsByDeck = value.byDeck;
        }
        return value;
      },
      onError: (Object error, StackTrace stack) {
        if (identical(_countsByDeckCache, pending)) {
          _countsByDeckCache = null;
          _resolvedCountsByDeck = null;
        }
        Error.throwWithStackTrace(error, stack);
      },
    );
    return pending;
  }

  Future<_DeckCounts> _aggregateCounts() async {
    // 主归属只扫 cards_new 覆盖索引。共享关系由触发器维护，单独累加，
    // 这样全库总数和牌组数来自同一快照，共享卡在全库只计一次。
    final rows = await db.rows("""
      SELECT deck_id, plan, count(*) n, count(first_learned) learned, 0 shared
        FROM cards GROUP BY deck_id, plan
      UNION ALL
      SELECT s.deck_id, c.plan, count(*), count(c.first_learned), 1
        FROM card_shared_decks s CROSS JOIN cards c ON c.id=s.card_id
        GROUP BY s.deck_id, c.plan
    """);
    final byDeck = <String, Map<String, int>>{};
    final totals = {..._emptyCounts};
    for (final row in rows) {
      final plan = row['plan'] as String;
      final count = row['n'] as int;
      void add(Map<String, int> counts) {
        counts['total'] = counts['total']! + count;
        if (plan == 'active' || plan == 'library' || plan == 'paused') {
          counts[plan] = counts[plan]! + count;
        }
        if (plan == 'active') {
          counts['learned'] = counts['learned']! + (row['learned'] as int);
        }
      }

      add(
        byDeck.putIfAbsent(row['deck_id'] as String, () => {..._emptyCounts}),
      );
      if (row['shared'] == 0) add(totals);
    }
    return (byDeck: byDeck, totals: totals);
  }

  Future<Map<String, int>> counts(String deckId) async {
    final cached = _countsByDeckCache;
    if (cached != null) {
      return Map<String, int>.from(
        (await cached).byDeck[deckId] ?? _emptyCounts,
      );
    }
    final r = (await db.rows(
      "SELECT count(*) total, sum(plan='active') active, sum(plan='library') library, sum(plan='paused') paused, sum(plan='active' AND first_learned IS NOT NULL) learned FROM cards JOIN card_decks ON card_decks.card_id=cards.id WHERE card_decks.deck_id=?",
      [deckId],
    )).first;
    return r.map((k, v) => MapEntry(k, (v as num? ?? 0).toInt()));
  }

  /// 全局去重卡片规划统计；跨牌组共享的卡片只统计一次。
  Future<Map<String, int>> totalCounts() {
    final aggregate = _countsByDeckCache;
    if (aggregate != null) return aggregate.then((value) => value.totals);
    final cached = _totalCountsCache;
    if (cached != null) return cached;
    late final Future<Map<String, int>> pending;
    pending = _readTotalCounts().then(
      (value) => value,
      onError: (Object error, StackTrace stack) {
        if (identical(_totalCountsCache, pending)) _totalCountsCache = null;
        Error.throwWithStackTrace(error, stack);
      },
    );
    _totalCountsCache = pending;
    return pending;
  }

  Future<Map<String, int>> _readTotalCounts() async {
    final r = (await db.rows(
      "SELECT count(*) total, sum(plan='active') active, sum(plan='library') library, sum(plan='paused') paused, sum(plan='active' AND first_learned IS NOT NULL) learned FROM cards",
    )).first;
    return r.map((k, v) => MapEntry(k, (v as num? ?? 0).toInt()));
  }

  Future<Map<String, dynamic>> overview({DateTime? at}) {
    if (at != null) return _readOverview(at);
    final now = DateTime.now();
    final day = studyDayKey(now);
    if (_overviewCache == null || _overviewDay != day) {
      _overviewDay = day;
      late final Future<Map<String, dynamic>> pending;
      pending = _readOverview(now).then(
        (value) => value,
        onError: (Object error, StackTrace stack) {
          if (identical(_overviewCache, pending)) {
            _overviewCache = null;
            _overviewDay = null;
          }
          Error.throwWithStackTrace(error, stack);
        },
      );
      _overviewCache = pending;
    }
    return _overviewCache!;
  }

  Future<Map<String, dynamic>> _readOverview(DateTime now) async {
    final s = await prepareSession(at: now);
    final row = await studySummary(at: now);
    final timing = await _store._answerTiming(now);
    final plan = await _store.learningPlanSettings();
    final totals = await totalCounts();
    return {
      ...row,
      'averageMs': timing.averageMs,
      'samples': timing.samples,
      'dailyMinutes': plan.dailyMinutes,
      'budgetOverridden': await _store.budgetOverridden(at: now),
      'review': s.queue.where((e) => e.stage == 'review').length,
      'new': s.queue.where((e) => e.stage == 'new').length,
      'relearn': s.queue.where((e) => e.stage == 'relearn').length,
      'remaining': s.queue.length,
      'completed': s.completed,
      'started': s.started,
      'decks': await _queueByDeck(s),
      'totalCards': totals['total']!,
      'plannedCards': totals['active']!,
      'learnedCards': totals['learned']!,
    };
  }

  // 按当前牌组关联统计；使用 EXISTS，使共享卡在全局只计算一次。
  Future<Map<String, dynamic>> studySummary({
    DateTime? at,
    String? deckId,
  }) async {
    final now = at ?? DateTime.now();
    final start = studyDayStart(now).millisecondsSinceEpoch,
        end = studyDayEnd(now).millisecondsSinceEpoch;
    final row = (await db.rows(
      "SELECT count(*) attempts, coalesce(sum(kind='formal'),0) formal, coalesce(sum(kind='practice'),0) practice, coalesce(sum(elapsed_ms),0)+(SELECT coalesce(sum(elapsed_ms),0) FROM practice_activity p WHERE studied_at>=? AND studied_at<? AND ${_statisticsScope('p.card_id', deckId)}) elapsed, coalesce(sum(kind='formal' AND grade IN (1,4)),0) recalled FROM reviews r WHERE kind IN ('formal','practice') AND reviewed_at>=? AND reviewed_at<? AND ${_statisticsScope('r.card_id', deckId)}",
      [start, end, ?deckId, start, end, ?deckId],
    )).first;
    return row;
  }

  Future<List<Map<String, dynamic>>> activity({
    String? deckId,
    DateTime? at,
  }) async {
    final now = at ?? DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;
    final fixedTzMs = _fixedLocalOffsetMs(now);
    if (fixedTzMs != null) {
      final dayShiftMs =
          fixedTzMs - preferences.dayStartHour * Duration.millisecondsPerHour;
      // 分别按 day_num 聚合后再在内存合并，避免 UNION ALL 阻塞 SQLite 下推 GROUP BY 造成整表临时物化。
      final revRows = await db.rows(
        "SELECT CASE WHEN (r.reviewed_at + ?)>=0 THEN (r.reviewed_at + ?)/86400000 "
        "ELSE ((r.reviewed_at + ?) - 86399999)/86400000 END AS day_num, "
        "sum(r.kind='formal') formal, sum(r.kind='practice') practice, sum(r.elapsed_ms) elapsed "
        "FROM review_index r WHERE r.kind IN ('formal','practice') AND r.reviewed_at<=? "
        "AND ${_statisticsScope('r.card_id', deckId)} GROUP BY day_num",
        [dayShiftMs, dayShiftMs, dayShiftMs, nowMs, ?deckId],
      );
      final pracRows = await db.rows(
        "SELECT CASE WHEN (p.studied_at + ?)>=0 THEN (p.studied_at + ?)/86400000 "
        "ELSE ((p.studied_at + ?) - 86399999)/86400000 END AS day_num, "
        "count(*) independent, sum(p.elapsed_ms) elapsed "
        "FROM practice_activity p WHERE p.studied_at<=? "
        "AND ${_statisticsScope('p.card_id', deckId)} GROUP BY day_num",
        [dayShiftMs, dayShiftMs, dayShiftMs, nowMs, ?deckId],
      );
      final byDay =
          <int, ({int formal, int practice, int independent, int elapsed})>{};
      for (final row in revRows) {
        final d = (row['day_num'] as num).toInt();
        byDay[d] = (
          formal: (row['formal'] as num? ?? 0).toInt(),
          practice: (row['practice'] as num? ?? 0).toInt(),
          independent: 0,
          elapsed: (row['elapsed'] as num? ?? 0).toInt(),
        );
      }
      for (final row in pracRows) {
        final d = (row['day_num'] as num).toInt();
        final prev = byDay[d];
        final ind = (row['independent'] as num? ?? 0).toInt();
        final el = (row['elapsed'] as num? ?? 0).toInt();
        byDay[d] = prev == null
            ? (formal: 0, practice: 0, independent: ind, elapsed: el)
            : (
                formal: prev.formal,
                practice: prev.practice,
                independent: prev.independent + ind,
                elapsed: prev.elapsed + el,
              );
      }
      final sortedDays = byDay.keys.toList()..sort((a, b) => b.compareTo(a));
      return [
        for (final d in sortedDays)
          {
            'day': _dayKeyFromEpochDay(d),
            'formal': byDay[d]!.formal,
            'practice': byDay[d]!.practice,
            'independent': byDay[d]!.independent,
            'elapsed': byDay[d]!.elapsed,
          },
      ];
    }
    return db.rows(
      "SELECT strftime('%Y-%m-%d',stamp/1000,'unixepoch','localtime',?) day, sum(formal) formal, sum(practice) practice, sum(independent) independent, sum(elapsed_ms) elapsed FROM (SELECT reviewed_at stamp,kind='formal' formal,kind='practice' practice,0 independent,elapsed_ms FROM review_index r WHERE kind IN ('formal','practice') AND reviewed_at<=? AND ${_statisticsScope('r.card_id', deckId)} UNION ALL SELECT studied_at,0,0,1,elapsed_ms FROM practice_activity p WHERE studied_at<=? AND ${_statisticsScope('p.card_id', deckId)}) GROUP BY day ORDER BY day DESC",
      ['-${preferences.dayStartHour} hours', nowMs, ?deckId, nowMs, ?deckId],
    );
  }

  Future<int> totalStudyTime({String? deckId}) async =>
      (await db.rows(
            "SELECT (SELECT coalesce(sum(elapsed_ms),0) FROM reviews r WHERE kind IN ('formal','practice') AND ${_statisticsScope('r.card_id', deckId)})+(SELECT coalesce(sum(elapsed_ms),0) FROM practice_activity p WHERE ${_statisticsScope('p.card_id', deckId)}) elapsed",
            [?deckId, ?deckId],
          )).single['elapsed']
          as int;

  Future<Map<String, dynamic>> studyInsights({
    String? deckId,
    DateTime? at,
  }) async {
    final now = at ?? DateTime.now();
    final history = await activity(deckId: deckId, at: now);
    final observed = (await db.rows(
      "SELECT count(*) samples, coalesce(sum(grade IN (1,4)),0) recalled "
      "FROM review_index r WHERE kind='formal' AND is_review=1 AND reviewed_at<=? "
      "AND ${_statisticsScope('r.card_id', deckId)}",
      [now.millisecondsSinceEpoch, ?deckId],
    )).single;
    var run = 0, longest = 0;
    DateTime? previous;
    for (final row in history.reversed) {
      final date = DateTime.parse(row['day'] as String);
      final yesterday = DateTime(date.year, date.month, date.day - 1);
      run = previous == yesterday ? run + 1 : 1;
      longest = math.max(longest, run);
      previous = date;
    }
    final today = studyDate(now, preferences.dayStartHour);
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final samples = observed['samples'] as int;
    return {
      'activity': history,
      'samples': samples,
      'retention': samples == 0
          ? null
          : (observed['recalled'] as int) / samples * 100,
      'currentStreak': previous == today || previous == yesterday ? run : 0,
      'latestStreak': run,
      'longestStreak': longest,
      'totalDays': history.length,
      'lastDay': previous == null ? null : dayKey(previous),
    };
  }

  Future<List<int>> forecast({DateTime? at, String? deckId}) async {
    final now = at ?? DateTime.now();
    final hour = preferences.dayStartHour;
    final day = studyDate(now, hour);
    final bounds = [
      for (var i = 0; i <= 15; i++)
        DateTime(day.year, day.month, day.day + i, hour).millisecondsSinceEpoch,
    ];
    // 单条 SQL 内用 15 个覆盖索引 count(*) 标量子查询：兼顾 1 次查询往返与
    // SQLite 原生无表达式范围计数，避免逐行回传或 15 列条件求值开销。
    final scope = _statisticsScope('c.id', deckId);
    final cols = [
      for (var i = 0; i < 15; i++)
        "(SELECT count(*) FROM cards c WHERE c.plan='active' AND c.due_at>=? AND c.due_at<? AND $scope) d$i",
    ].join(',');
    final row = (await db.rows('SELECT $cols', [
      for (var i = 0; i < 15; i++) ...[bounds[i], bounds[i + 1], ?deckId],
    ])).single;
    return [for (var i = 0; i < 15; i++) (row['d$i'] as num).toInt()];
  }

  /// 已读取的统计在数据变更或跨日后重新计算。
  /// [days] 为 0 时使用全部学习记录的时间跨度。
  Future<Map<String, dynamic>> retentionStats({
    int days = 14,
    DateTime? at,
    String? deckId,
  }) {
    if (at != null) return _readRetention(days, at, deckId);
    final now = DateTime.now();
    final key = (studyDayKey(now), days, deckId);
    final cached = _retentionCache[key];
    if (cached != null) return cached;
    late final Future<Map<String, dynamic>> pending;
    pending = _readRetention(days, now, deckId).then(
      (value) => value,
      onError: (Object error, StackTrace stack) {
        if (identical(_retentionCache[key], pending)) {
          _retentionCache.remove(key);
        }
        Error.throwWithStackTrace(error, stack);
      },
    );
    _retentionCache[key] = pending;
    return pending;
  }

  Future<Map<String, dynamic>> _readRetention(
    int days,
    DateTime now,
    String? deckId,
  ) async {
    final day = studyDate(now, preferences.dayStartHour);
    final start = DateTime(
      day.year,
      day.month,
      day.day - days,
      preferences.dayStartHour,
    );
    final reviews = await db.rows(
      "SELECT reviewed_at, grade, is_review FROM review_index r "
      "WHERE kind='formal' ${days == 0 ? '' : 'AND reviewed_at>=?'} AND reviewed_at<=? "
      "AND ${_statisticsScope('r.card_id', deckId)}",
      [
        if (days != 0) start.millisecondsSinceEpoch,
        now.millisecondsSinceEpoch,
        ?deckId,
      ],
    );
    // 直接走 card_index 覆盖索引提取标量，完全不碰 cards.payload 与 JSON 反序列化。
    final cards = await db.rows(
      "SELECT ci.deck_id, ci.first_learned, ci.stability, ci.last_review "
      "FROM card_index ci JOIN decks d ON d.id=ci.deck_id "
      "WHERE ci.plan='active' AND ci.difficulty IS NOT NULL "
      "AND ci.awaiting_review=0 AND ci.last_review IS NOT NULL "
      "AND ${_statisticsScope('ci.id', deckId)}",
      [?deckId],
    );
    final decks = await db.rows('SELECT id, payload FROM decks');
    final input = (
      now: now,
      days: days,
      dayStartHour: preferences.dayStartHour,
      reviews: reviews,
      cards: cards,
      decks: decks,
    );
    // 空图只需生成日期和零值，不为它启动后台 isolate。
    return cards.isEmpty && reviews.isEmpty
        ? calculateRetention(input)
        : compute(calculateRetention, input);
  }

  Future<List<LearningBucket>> learningStatistics({
    StatisticsPeriod period = StatisticsPeriod.day,
    DateTime? at,
    String? deckId,
  }) {
    if (at != null) return _readLearning(period, at, deckId);
    final now = DateTime.now();
    final key = (studyDayKey(now), period, deckId);
    final cached = _learningCache[key];
    if (cached != null) return cached;
    late final Future<List<LearningBucket>> pending;
    pending = _readLearning(period, now, deckId).then(
      (value) => value,
      onError: (Object error, StackTrace stack) {
        if (identical(_learningCache[key], pending)) {
          _learningCache.remove(key);
        }
        Error.throwWithStackTrace(error, stack);
      },
    );
    _learningCache[key] = pending;
    return pending;
  }

  Future<List<LearningBucket>> _readLearning(
    StatisticsPeriod period,
    DateTime now,
    String? deckId,
  ) async {
    final past = switch (period) {
      StatisticsPeriod.day => 14,
      StatisticsPeriod.week => 8,
      StatisticsPeriod.month => 5,
    };
    final windowStartMs = period
        .start(now, -past, preferences.dayStartHour)
        .millisecondsSinceEpoch;
    final nowMs = now.millisecondsSinceEpoch;
    final scopeR = _statisticsScope('r.card_id', deckId);
    final scopeP = _statisticsScope('p.card_id', deckId);
    final scopeC = _statisticsScope('ci.id', deckId);

    // 窗口前利用 SQLite Bare-Column MAX(reviewed_at) 沿 review_index_card_time 索引直接取每卡最后 1 条 formal 基线，
    // 彻底消除窗口前数万条记录的 ROW_NUMBER() 全排序；窗口内仅读时间段内标量列。
    // SQLite 单连接串行执行，避免 Record.wait 将并发异常包装为非 Exception 的 ParallelWaitError。
    final priorReviews = await db.rows(
      "SELECT r.card_id, MAX(r.reviewed_at) AS reviewed_at, r.grade, r.kind, "
      "r.elapsed_ms, r.scheduled_interval_days, r.sr_state_after, r.is_review "
      "FROM review_index r "
      "WHERE r.kind='formal' AND r.reviewed_at<? AND $scopeR "
      "GROUP BY r.card_id",
      [windowStartMs, ?deckId],
    );
    final windowReviews = await db.rows(
      "SELECT r.card_id, r.reviewed_at, r.grade, r.kind, r.elapsed_ms, "
      "r.scheduled_interval_days, r.sr_state_after, r.is_review "
      "FROM review_index r "
      "WHERE r.kind IN ('formal','practice') AND r.reviewed_at>=? AND r.reviewed_at<=? "
      "AND $scopeR ORDER BY r.reviewed_at, r.rid",
      [windowStartMs, nowMs, ?deckId],
    );
    final practice = await db.rows(
      'SELECT p.studied_at, p.elapsed_ms FROM practice_activity p '
      'WHERE p.studied_at>=? AND p.studied_at<=? AND $scopeP',
      [windowStartMs, nowMs, ?deckId],
    );
    final cards = await db.rows(
      "SELECT ci.id, ci.deck_id, ci.plan, ci.due_at, ci.enrolled_at, "
      "ci.stability, ci.awaiting_review, ci.last_review "
      "FROM card_index ci JOIN decks d ON d.id=ci.deck_id "
      "WHERE ci.plan IN ('active','paused') AND $scopeC",
      [?deckId],
    );
    final decks = await db.rows('SELECT id, payload FROM decks');
    final reviews = priorReviews.isEmpty
        ? windowReviews
        : [...priorReviews, ...windowReviews];
    final input = (
      now: now,
      dayStartHour: preferences.dayStartHour,
      period: period,
      reviews: reviews,
      practice: practice,
      cards: cards,
      decks: decks,
    );
    // 常规卡库（<10万行）的纯标量遍历仅需数毫秒，避免跨 Isolate 拷贝数万个 Map 带来的百毫秒级序列化负优化。
    final totalRows = reviews.length + practice.length + cards.length;
    return totalRows < 100000 || kIsWeb
        ? calculateLearning(input)
        : compute(calculateLearning, input);
  }

  /// 复习评分统计：返回各评级的数量
  Future<Map<String, int>> reviewGradeStats({
    int days = 30,
    DateTime? at,
    String? deckId,
  }) async {
    final now = at ?? DateTime.now();
    final today = studyDate(now, preferences.dayStartHour);
    final since = DateTime(
      today.year,
      today.month,
      today.day - days,
      preferences.dayStartHour,
    );
    final rows = await db.rows(
      "SELECT grade, count(*) n FROM reviews r WHERE kind='formal' AND reviewed_at>=? AND reviewed_at<=? AND ${_statisticsScope('r.card_id', deckId)} GROUP BY grade",
      [since.millisecondsSinceEpoch, now.millisecondsSinceEpoch, ?deckId],
    );
    final result = <String, int>{
      'know': 0,
      'vague': 0,
      'forgot': 0,
      'familiar': 0,
    };
    for (final row in rows) {
      final grade = row['grade'] as int;
      final n = row['n'] as int;
      switch (grade) {
        case 1:
          result['know'] = n;
          break;
        case 2:
          result['vague'] = n;
          break;
        case 3:
          result['forgot'] = n;
          break;
        case 4:
          result['familiar'] = n;
          break;
      }
    }
    return result;
  }
}
