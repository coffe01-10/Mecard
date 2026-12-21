part of 'app_store.dart';

extension LearningPlans on AppStore {
  Future<LearningPlanSettings> learningPlanSettings() async =>
      LearningPlanSettings.fromJson(
        decodeObject(await setting('learningPlan') ?? '{}'),
      );

  Future<void> saveLearningPlan(LearningPlanSettings value) async {
    await setSetting('learningPlan', jsonEncode(value.toJson()));
    changed();
  }

  /// Picks today's share of the backlog once per day so the batch stays stable
  /// while cards are reviewed. Returns null when no recovery plan is active.
  /// Held-back cards keep their due dates; only their place in the queue waits.
  Future<Set<String>?> _recoveryBatch(
    DateTime now,
    Iterable<Map<String, dynamic>> overdue,
    Map<String, int?> limits,
    Set<String> practiced,
  ) async {
    final settings = await learningPlanSettings();
    final until = settings.recoveryUntil;
    if (until == null) return null;
    final start = studyDayStart(now).millisecondsSinceEpoch;
    final end = studyDayEnd(now).millisecondsSinceEpoch;
    Future<Set<String>?> finish() async {
      await setSetting(
        'learningPlan',
        jsonEncode(settings.copyWith(recoveryUntil: () => null).toJson()),
      );
      await clearSetting('recoveryDay');
      return null;
    }

    if (dayStart(until).isBefore(studyDate(now, preferences.dayStartHour))) {
      return finish();
    }
    // A zero configured limit excludes the deck from recovery. A deck that
    // merely exhausted today's quota still has work for later days.
    final backlog = overdue
        .where((row) => limits.containsKey(row['deck_id']))
        .toList();
    // Completing the backlog ends recovery even when today's batch is cached.
    if (backlog.isEmpty) return finish();
    final raw = await setting('recoveryDay');
    final saved = raw == null ? null : decodeObject(raw);
    final sameBatch =
        saved != null &&
        saved['day'] == studyDayKey(now) &&
        saved['until'] == until.toIso8601String();
    final prior = sameBatch
        ? (saved['ids'] as List).cast<String>().toSet()
        : <String>{};
    final done = prior.isEmpty
        ? <String>{}
        : (await db.rows(
            "SELECT DISTINCT card_id FROM reviews WHERE kind='formal' AND reviewed_at>=? AND reviewed_at<? AND card_id IN (SELECT value FROM json_each(?))",
            [start, end, jsonEncode(prior.toList())],
          )).map((r) => r['card_id'] as String).toSet();
    final days = _daysThrough(studyDate(now, preferences.dayStartHour), until);
    final target =
        ((backlog.map((r) => r['id']).toSet().length + done.length) / days)
            .ceil();
    final ready = backlog.where((r) => !practiced.contains(r['id']));
    final eligible = _withinReviewLimits([
      ...ready.where((r) => prior.contains(r['id'])),
      ...ready.where((r) => !prior.contains(r['id'])),
    ], limits);
    final ids = [...done, ...eligible.take(math.max(0, target - done.length))];
    await setSetting(
      'recoveryDay',
      jsonEncode({
        'day': studyDayKey(now),
        'until': until.toIso8601String(),
        'ids': ids,
      }),
    );
    return ids.toSet();
  }

  Future<bool> recoveryPausesNew(DateTime now) async {
    final settings = await learningPlanSettings();
    return settings.pauseNew &&
        settings.recoveryUntil != null &&
        !dayStart(settings.recoveryUntil!)
            .isBefore(studyDate(now, preferences.dayStartHour));
  }

  Future<bool> budgetOverridden({DateTime? at}) async =>
      await setting('budgetOverride') == studyDayKey(at ?? DateTime.now());

  /// Lets today's study continue past the budget without asking again.
  Future<void> overrideBudget({DateTime? at}) async {
    await setSetting('budgetOverride', studyDayKey(at ?? DateTime.now()));
    changed();
  }

  /// Average timed answer over the last 30 days; 20 seconds until there is data.
  Future<({double averageMs, int samples})> _answerTiming(DateTime now) async {
    // 将时间与耗时谓词下推至 UNION ALL 各分支，直接命中 reviews_time 与 practice_activity_day_cover 索引。
    final since = now.subtract(const Duration(days: 30)).millisecondsSinceEpoch;
    final until = now.millisecondsSinceEpoch;
    final row = (await db.rows(
      'SELECT count(*) n, avg(elapsed_ms) average FROM ('
      'SELECT elapsed_ms FROM reviews WHERE reviewed_at>=? AND reviewed_at<=? AND elapsed_ms>0 '
      'UNION ALL '
      'SELECT elapsed_ms FROM practice_activity WHERE studied_at>=? AND studied_at<=? AND elapsed_ms>0'
      ')',
      [since, until, since, until],
    )).single;
    return (
      averageMs: (row['average'] as num?)?.toDouble() ?? 20000,
      samples: row['n'] as int,
    );
  }

  Future<LearningPlanSummary> learningPlan({DateTime? at}) {
    if (at != null) return _readLearningPlan(at: at);
    final now = DateTime.now();
    final day = studyDayKey(now);
    if (_learningPlanCache == null || _learningPlanDay != day) {
      _learningPlanDay = day;
      late final Future<LearningPlanSummary> pending;
      pending = _readLearningPlan().then(
        (value) => value,
        onError: (Object error, StackTrace stack) {
          if (identical(_learningPlanCache, pending)) {
            _learningPlanCache = null;
            _learningPlanDay = null;
          }
          Error.throwWithStackTrace(error, stack);
        },
      );
      _learningPlanCache = pending;
    }
    return _learningPlanCache!;
  }

  Future<LearningPlanSummary> _readLearningPlan({DateTime? at}) async {
    final now = at ?? DateTime.now();
    // Shares the cached overview so pages do not prepare the session twice.
    final overview = await this.overview(at: at);
    final settings = await learningPlanSettings();
    final start = studyDayStart(now).millisecondsSinceEpoch;
    final end = studyDayEnd(now).millisecondsSinceEpoch;
    const unreviewed =
        "NOT EXISTS (SELECT 1 FROM reviews WHERE card_id=cards.id AND kind='formal' AND reviewed_at>=? AND reviewed_at<?)";
    final overdue =
        (await db.rows(
              "SELECT count(*) n FROM cards WHERE plan='active' AND due_at<? AND NOT ($_scheduledAsNewSql) AND $unreviewed "
              "AND EXISTS (SELECT 1 FROM card_decks cd JOIN decks d ON d.id=cd.deck_id WHERE cd.card_id=cards.id AND coalesce(json_extract(d.payload,'\$.reviewLimit'),1)>0)",
              [start, start, end],
            )).single['n']
            as int;
    final raw = await setting('recoveryDay');
    final saved = raw == null || settings.recoveryUntil == null
        ? null
        : decodeObject(raw);
    final ids = saved != null && saved['day'] == studyDayKey(now)
        ? (saved['ids'] as List).cast<String>()
        : const <String>[];
    final left = ids.isEmpty
        ? 0
        : (await db.rows(
                "SELECT count(*) n FROM cards WHERE plan='active' AND id IN (SELECT value FROM json_each(?)) AND $unreviewed",
                [jsonEncode(ids), start, end],
              )).single['n']
              as int;
    return LearningPlanSummary(
      settings: settings,
      remaining: overview['remaining'] as int,
      overdue: overdue,
      recoveryDays: _daysThrough(
        studyDate(now, preferences.dayStartHour),
        settings.recoveryUntil ?? now,
      ),
      todayBatch: ids.length,
      todayBatchLeft: left,
      elapsedMs: overview['elapsed'] as int,
      averageMs: overview['averageMs'] as double,
      samples: overview['samples'] as int,
      budgetOverridden: await budgetOverridden(at: now),
    );
  }

  Future<List<String>> planningChapters(String deckId) async => {
    ...?(await deck(deckId))?.chapters,
    for (final row in await db.rows(
      'SELECT DISTINCT cards.chapter FROM cards JOIN card_decks ON cards.id=card_decks.card_id WHERE card_decks.deck_id=? AND cards.chapter!=?',
      [deckId, ''],
    ))
      row['chapter'] as String,
  }.toList();

  Future<ExamPlan?> examPlan(String deckId) async {
    final raw = await setting('examPlan:$deckId');
    return raw == null ? null : ExamPlan.fromJson(decodeObject(raw));
  }

  /// Every deck with an exam plan, nearest exam first.
  Future<List<({DeckData deck, ExamProgress progress})>> examPlans({
    DateTime? at,
  }) {
    if (at != null) return _readExamPlans(at, cacheProgress: false);
    final now = DateTime.now();
    final day = studyDayKey(now);
    if (_examPlansCache == null || _examPlansDay != day) {
      _examPlansDay = day;
      late final Future<List<({DeckData deck, ExamProgress progress})>> pending;
      pending = _readExamPlans(now, cacheProgress: true).then(
        (value) => value,
        onError: (Object error, StackTrace stack) {
          if (identical(_examPlansCache, pending)) {
            _examPlansCache = null;
            _examPlansDay = null;
          }
          Error.throwWithStackTrace(error, stack);
        },
      );
      _examPlansCache = pending;
    }
    return _examPlansCache!;
  }

  Future<List<({DeckData deck, ExamProgress progress})>> _readExamPlans(
    DateTime now, {
    required bool cacheProgress,
  }) async {
    final startRevision = revision;
    final planRows = await db.rows(
      "SELECT key, value FROM settings WHERE key LIKE 'examPlan:%'",
    );
    if (planRows.isEmpty) return const [];
    final allDecks = {for (final d in await decks()) d.id: d};
    final result = <({DeckData deck, ExamProgress progress})>[];
    for (final row in planRows) {
      final id = (row['key'] as String).substring('examPlan:'.length);
      final d = allDecks[id];
      if (d == null) continue;
      final plan = ExamPlan.fromJson(decodeObject(row['value'] as String));
      final progress = _progressFromCoverage(
        plan,
        await _examCoverage(id, plan, now),
        now,
      );
      // 仅在实时查询且期间未发生数据写入时回填缓存，防止历史时间或并发写入毒化当日进度。
      if (cacheProgress && revision == startRevision) {
        _examProgressCache[(studyDayKey(now), id)] = Future.value(progress);
      }
      result.add((deck: d, progress: progress));
    }
    result.sort(
      (a, b) =>
          a.progress.plan.targetDate.compareTo(b.progress.plan.targetDate),
    );
    return result;
  }

  Future<void> saveExamPlan(String deckId, ExamPlan? value) async {
    if (value == null) {
      await clearSetting('examPlan:$deckId');
    } else {
      await setSetting('examPlan:$deckId', jsonEncode(value.toJson()));
    }
    changed();
  }

  /// Per card in range: the first attempt since the plan began, and the grade
  /// of the latest attempt, formal or practice.
  /// 使用单次 CTE + 窗口函数聚合，消除逐卡 4× 相关子查询风暴。
  Future<List<Map<String, dynamic>>> _examCoverage(
    String deckId,
    ExamPlan plan,
    DateTime now,
  ) {
    final since = plan.countHistory ? 0 : plan.startedAt.millisecondsSinceEpoch;
    final until = now.millisecondsSinceEpoch;
    final chapterClause = plan.chapter == null ? '' : 'AND cards.chapter=?';
    return db.rows(
      'WITH scoped AS ('
      '  SELECT cards.id, cards.rowid AS rid '
      '  FROM cards JOIN card_decks ON cards.id=card_decks.card_id '
      '  WHERE card_decks.deck_id=? $chapterClause'
      '), '
      'attempts AS ('
      "  SELECT r.card_id, r.reviewed_at AS stamp, r.grade, r.rowid AS tie "
      "  FROM reviews r JOIN scoped s ON s.id=r.card_id "
      "  WHERE r.kind='formal' AND r.reviewed_at>=? AND r.reviewed_at<=? "
      '  UNION ALL '
      '  SELECT p.card_id, p.studied_at AS stamp, p.grade, p.rowid AS tie '
      '  FROM practice_activity p JOIN scoped s ON s.id=p.card_id '
      '  WHERE p.studied_at>=? AND p.studied_at<=?'
      '), '
      'ranked AS ('
      '  SELECT card_id, grade, '
      '    MIN(stamp) OVER (PARTITION BY card_id) AS first_attempt, '
      '    ROW_NUMBER() OVER (PARTITION BY card_id ORDER BY stamp DESC, tie DESC) AS rn '
      '  FROM attempts'
      ') '
      'SELECT s.id, r.first_attempt, r.grade AS last_grade '
      'FROM scoped s '
      'LEFT JOIN ranked r ON r.card_id=s.id AND r.rn=1 '
      'ORDER BY s.rid',
      [
        deckId,
        if (plan.chapter != null) plan.chapter!,
        since,
        until,
        since,
        until,
      ],
    );
  }

  ExamProgress _progressFromCoverage(
    ExamPlan plan,
    List<Map<String, dynamic>> rows,
    DateTime now,
  ) {
    final dayStartMs = studyDayStart(now).millisecondsSinceEpoch;
    var covered = 0;
    var todayCovered = 0;
    var weak = 0;
    for (final r in rows) {
      final first = r['first_attempt'] as int?;
      if (first != null) {
        covered++;
        if (first >= dayStartMs) todayCovered++;
      }
      if (_weakGrades.contains(r['last_grade'])) weak++;
    }
    return ExamProgress(
      plan: plan,
      total: rows.length,
      covered: covered,
      todayCovered: todayCovered,
      weak: weak,
      at: studyDate(now, preferences.dayStartHour),
    );
  }

  Future<ExamProgress?> examProgress(String deckId, {DateTime? at}) {
    if (at != null) return _readExamProgress(deckId, at);
    final now = DateTime.now();
    final key = (studyDayKey(now), deckId);
    final cached = _examProgressCache[key];
    if (cached != null) return cached;
    late final Future<ExamProgress?> pending;
    pending = _readExamProgress(deckId, now).then(
      (value) => value,
      onError: (Object error, StackTrace stack) {
        if (identical(_examProgressCache[key], pending)) {
          _examProgressCache.remove(key);
        }
        Error.throwWithStackTrace(error, stack);
      },
    );
    _examProgressCache[key] = pending;
    return pending;
  }

  Future<ExamProgress?> _readExamProgress(String deckId, DateTime now) async {
    final plan = await examPlan(deckId);
    if (plan == null) return null;
    final rows = await _examCoverage(deckId, plan, now);
    return _progressFromCoverage(plan, rows, now);
  }

  /// Learned, active cards due after the exam's study day. Today's formal
  /// answers already cover the sprint and cannot be admitted twice that day.
  Future<List<StudyCard>> examSprintCards(String deckId, {DateTime? at}) async {
    final now = at ?? DateTime.now();
    final progress = await examProgress(deckId, at: now);
    if (progress == null || progress.overdue || progress.daysLeft > 8) {
      return [];
    }
    final plan = progress.plan;
    final end = DateTime(
      plan.targetDate.year,
      plan.targetDate.month,
      plan.targetDate.day + 1,
      preferences.dayStartHour,
    );
    return (await db.rows(
      "SELECT cards.payload FROM cards JOIN card_decks ON cards.id=card_decks.card_id "
      "WHERE card_decks.deck_id=? AND cards.plan='active' AND cards.due_at>=? "
      "AND json_extract(cards.payload,'\$.state') IS NOT NULL "
      "AND NOT EXISTS (SELECT 1 FROM reviews WHERE card_id=cards.id AND kind='formal' AND reviewed_at>=? AND reviewed_at<?) "
      "${plan.chapter == null ? '' : 'AND cards.chapter=?'} ORDER BY cards.due_at,cards.rowid",
      [
        deckId,
        end.millisecondsSinceEpoch,
        studyDayStart(now).millisecondsSinceEpoch,
        studyDayEnd(now).millisecondsSinceEpoch,
        if (plan.chapter != null) plan.chapter!,
      ],
    )).map((r) => StudyCard.fromJson(decodeObject(r['payload']))).toList();
  }

  /// Explicitly brings these cards into formal review; memory and history stay
  /// intact until the next answer. Re-query in the transaction after preview.
  Future<int> startExamSprint(String deckId, {DateTime? at}) async {
    final count = await db.transaction(() async {
      final now = at ?? DateTime.now();
      final cards = await examSprintCards(deckId, at: now);
      if (cards.isEmpty) return 0;
      await _updateCardsMetadataBatch([
        for (final card in cards)
          card.withValues({
            'dueAt': now.toIso8601String(),
            'updatedAt': _nextUpdatedAt(card.effectiveUpdatedAt)
                .toIso8601String(),
          }),
      ]);
      // Undo's older card snapshot would otherwise restore the old due date.
      await clearSetting('undo');
      return cards.length;
    });
    if (count > 0) changed();
    return count;
  }

  /// Starts practice on uncovered cards, or on [weak] cards whose latest
  /// answer in range was 模糊 or 忘记. Long-term scheduling is never touched.
  Future<PracticeSession> startExamPractice(
    String deckId, {
    int? limit,
    bool weak = false,
    DateTime? at,
  }) async {
    final session = await db.transaction(() async {
      final now = at ?? DateTime.now();
      final plan = await examPlan(deckId);
      if (plan == null) throw StateError('请先设置考试计划');
      // 复用单次覆盖扫描结果，同时计算进度与练习队列，避免重复扫描。
      final rows = await _examCoverage(deckId, plan, now);
      final progress = _progressFromCoverage(plan, rows, now);
      final ids = rows
          .where(
            (r) => weak
                ? _weakGrades.contains(r['last_grade'])
                : r['first_attempt'] == null,
          )
          .take(limit ?? math.max(1, progress.todayRemaining))
          .map((r) => r['id'] as String)
          .toList();
      if (ids.isEmpty) {
        throw FormatException(weak ? '当前范围没有需要巩固的卡片' : '当前范围已经全部练过');
      }
      final next = PracticeSession(
        deckId: deckId,
        queue: ids,
        total: ids.length,
      );
      await setSetting('practiceSession', jsonEncode(next.toJson()));
      return next;
    });
    changed();
    return session;
  }
}

const _weakGrades = {2, 3};

int _daysThrough(DateTime now, DateTime until) => math.max(
  1,
  DateTime.utc(
        until.year,
        until.month,
        until.day,
      ).difference(DateTime.utc(now.year, now.month, now.day)).inDays +
      1,
);
