part of 'app_store.dart';

// 旧卡上的 due_at 可能由导入等流程写入，仅手动改期的新卡用它决定首次入队日期。
const _scheduledAsNewSql =
    r"COALESCE(json_extract(payload,'$.scheduledAsNew'),0)=1";

mixin _AppStoreStudyMixin on _AppStoreBase {
  bool _submitting = false;

  /// 按学习偏好对单卡作答耗时封顶，防止亮屏分心拉偏统计与时间预算估计。
  int _capElapsedMs(int elapsedMs) {
    final nonNegative = elapsedMs < 0 ? 0 : elapsedMs;
    final limitSec = preferences.maxAnswerSeconds;
    if (limitSec <= 0) return nonNegative;
    return math.min(nonNegative, limitSec * 1000);
  }

  /// 读取多步撤销栈，同时向后兼容旧版单步 JSON 对象格式。
  Future<List<Map<String, dynamic>>> _readUndoStack() async {
    final raw = await setting('undo');
    if (raw == null) return [];
    try {
      final parsed = jsonDecode(raw);
      if (parsed is Map) {
        final stack = parsed['stack'];
        if (stack is List) {
          return [
            for (final item in stack)
              if (item is Map) Map<String, dynamic>.from(item),
          ];
        }
        return [Map<String, dynamic>.from(parsed)];
      }
    } catch (_) {}
    return [];
  }

  Future<void> _writeUndoStack(List<Map<String, dynamic>> stack) async {
    if (stack.isEmpty) {
      await clearSetting('undo');
      _cachedUndoCount = 0;
      return;
    }
    final trimmed = stack.length > AppStore.maxUndoSteps
        ? stack.sublist(stack.length - AppStore.maxUndoSteps)
        : stack;
    await setSetting('undo', jsonEncode({'stack': trimmed}));
    _cachedUndoCount = trimmed.length;
  }

  Future<void> _pushUndo(Map<String, dynamic> entry) async {
    final stack = await _readUndoStack();
    stack.add(entry);
    await _writeUndoStack(stack);
  }

  /// 当前可连续撤销的步数（优先命中内存缓存，未命中时用 SQLite `json_array_length` O(1) 读取，避免反序列化 20 步完整快照）。
  Future<int> undoCount() async {
    final cached = _cachedUndoCount;
    if (cached != null) return cached;
    final rows = await db.rows(
      r"SELECT json_array_length(value, '$.stack') AS n, value FROM settings WHERE key='undo'",
    );
    if (rows.isEmpty) return _cachedUndoCount = 0;
    final n = rows.first['n'];
    if (n is num) return _cachedUndoCount = n.toInt();
    // 兼容旧版单步 JSON 对象格式
    return _cachedUndoCount = (await _readUndoStack()).length;
  }

  @override
  Future<void> _refreshMemoriesInTx(
    List<StudyCard> cards,
    DeckData deck,
  ) async {
    if (cards.isEmpty) return;
    final model = algorithmForDeck(deck);
    final ids = [for (final c in cards) c.id];
    final historyRows = await db.rows(
      "SELECT card_id, reviewed_at, grade, payload FROM reviews "
      "WHERE card_id IN (SELECT value FROM json_each(?)) AND kind IN ('formal','import') "
      "ORDER BY card_id, reviewed_at, rowid",
      [jsonEncode(ids)],
    );
    final byCard = <String, List<Map<String, dynamic>>>{};
    String? currentCardId;
    DateTime? previous;
    for (final row in historyRows) {
      final cardId = row['card_id'] as String;
      if (cardId != currentCardId) {
        currentCardId = cardId;
        previous = null;
      }
      final log = decodeObject(row['payload']);
      final time = DateTime.fromMillisecondsSinceEpoch(
        row['reviewed_at'] as int,
      );
      if (log['interval_days'] == null ||
          (previous != null && log['study_day'] == null)) {
        log['interval_days'] = _studyInterval(previous, time);
      }
      log['grade'] = row['grade'];
      log['reviewed_at'] = time.toIso8601String();
      byCard.putIfAbsent(cardId, () => []).add(log);
      previous = time;
    }
    final updates = <(String, String)>[];
    for (final card in cards) {
      final history = byCard[card.id] ?? const <Map<String, dynamic>>[];
      final state = _replayReviews(model, history, card);
      if (state == null) continue;
      // Keep the only available scheduling seed. Forecasts resume once an
      // observation has updated it under the new deck parameters.
      final payload = {
        ...state.toJson(),
        if (history.isEmpty) 'awaitingReview': true,
      };
      updates.add((card.id, jsonEncode(payload)));
    }
    if (updates.isEmpty) return;
    await db.batch((batch) {
      for (final (id, payload) in updates) {
        batch.customStatement(
          r"UPDATE cards SET payload=json_set(payload,'$.state',?,'$.algorithm',?) WHERE id=?",
          [payload, fsrs6Version, id],
        );
      }
    });
  }

  Future<PracticeSession?> practiceSession() async {
    final raw = await setting('practiceSession');
    return raw == null ? null : PracticeSession.fromJson(decodeObject(raw));
  }

  Future<PracticeSession> startPractice(
    String deckId, {
    String? focus,
    String? chapter,
    String? tag,
    String mode = 'standard',
    int limit = 20,
    bool shuffle = true,
  }) async {
    final pool = await cards(
      deckId: deckId,
      focus: focus,
      chapter: chapter,
      tag: tag,
      limit: limit,
      randomOrder: shuffle,
    );
    final ids = pool.take(limit).map((c) => c.id).toList();
    DiagnosticLog.instance.event(
      '专项练习',
      '准备：scope=$focus chapter=$chapter tag=$tag mode=$mode limit=$limit shuffle=$shuffle matched=${ids.length}',
    );
    if (ids.isEmpty) throw const FormatException('当前范围没有可练习的卡片');
    final session = PracticeSession(
      deckId: deckId,
      mode: mode,
      queue: ids,
      total: ids.length,
    );
    await setSetting('practiceSession', jsonEncode(session.toJson()));
    changed();
    return session;
  }

  /// 查询当前学习日正式作答中评为“忘记”或“模糊”的卡片 ID（去重、排除已删除）。
  Future<List<String>> todayMistakeCardIds({
    String? deckId,
    DateTime? at,
  }) async {
    final now = at ?? DateTime.now();
    final start = studyDayStart(now).millisecondsSinceEpoch;
    final end = studyDayEnd(now).millisecondsSinceEpoch;
    final rows = await db.rows(
      "SELECT DISTINCT r.card_id FROM reviews r JOIN cards c ON c.id=r.card_id "
      "WHERE r.kind='formal' AND r.grade IN (2,3) AND r.reviewed_at>=? AND r.reviewed_at<? "
      "AND ${_statisticsScope('r.card_id', deckId)} ORDER BY r.reviewed_at, r.rowid",
      [start, end, ?deckId],
    );
    return [for (final r in rows) r['card_id'] as String];
  }

  /// 使用指定卡片编号列表开启一轮独立专项练习（不改变长期排期）。
  Future<PracticeSession> startCardIdsPractice(
    List<String> cardIds, {
    String deckId = '',
    bool shuffle = false,
  }) async {
    final deduped = <String>[];
    final seen = <String>{};
    for (final id in cardIds) {
      if (seen.add(id)) deduped.add(id);
    }
    final existing = deduped.isEmpty
        ? const <String>{}
        : (await db.rows(
            'SELECT id FROM cards WHERE id IN (SELECT value FROM json_each(?))',
            [jsonEncode(deduped)],
          )).map((r) => r['id'] as String).toSet();
    final unique = [
      for (final id in deduped)
        if (existing.contains(id)) id,
    ];
    if (unique.isEmpty) throw const FormatException('没有可练习的卡片');
    if (shuffle) unique.shuffle();
    final session = PracticeSession(
      deckId: deckId,
      queue: unique,
      total: unique.length,
    );
    await setSetting('practiceSession', jsonEncode(session.toJson()));
    changed();
    return session;
  }

  Future<PracticeSession?> preparePractice() => db.transaction(() async {
    final session = await practiceSession();
    if (session == null) return null;
    final existing = session.queue.isEmpty
        ? const <String>{}
        : (await db.rows(
            'SELECT id FROM cards WHERE id IN (SELECT value FROM json_each(?))',
            [jsonEncode(session.queue)],
          )).map((r) => r['id'] as String).toSet();
    final queue = [
      for (final id in session.queue)
        if (existing.contains(id)) id,
    ];
    final next = PracticeSession.fromJson({
      ...session.toJson(),
      'queue': queue,
      'skipped': session.skipped + session.queue.length - queue.length,
    });
    await setSetting('practiceSession', jsonEncode(next.toJson()));
    return next;
  });

  Future<void> gradePractice(
    RecallGrade grade, {
    int elapsedMs = 0,
    DateTime? at,
  }) async {
    await db.transaction(() async {
      final session = await practiceSession();
      if (session == null || session.queue.isEmpty) return;
      final id = session.queue.first;
      final recalled =
          grade == RecallGrade.know || grade == RecallGrade.familiar;
      final first = !session.answered.contains(id);
      final queue = [...session.queue]..removeAt(0);
      if (!recalled) {
        queue.insert(math.min(preferences.relearnGap, queue.length), id);
      }
      final next = PracticeSession.fromJson({
        ...session.toJson(),
        'queue': queue,
        'completed': session.completed + (recalled ? 1 : 0),
        'attempts': session.attempts + 1,
        'firstRecalled': session.firstRecalled + (first && recalled ? 1 : 0),
        'answered': {...session.answered, id}.toList(),
        'mistakes': {...session.mistakes, if (!recalled) id}.toList(),
      });
      await setSetting('practiceSession', jsonEncode(next.toJson()));
      await db.customStatement(
        'INSERT INTO practice_activity(id,studied_at,elapsed_ms,card_id,grade) VALUES (?,?,?,?,?)',
        [
          newId(),
          (at ?? DateTime.now()).millisecondsSinceEpoch,
          _capElapsedMs(elapsedMs),
          id,
          grade.appCode,
        ],
      );
    });
    changed();
  }

  Future<StudySession?> session() async {
    final raw = await setting('session');
    return raw == null ? null : StudySession.fromJson(decodeObject(raw));
  }

  // A shared card is admitted when at least one of its decks has room.
  Set<String> _withinReviewLimits(
    Iterable<Map<String, dynamic>> due,
    Map<String, int?> limits,
  ) {
    final remaining = {...limits};
    final ids = <String>{};
    for (final row in due) {
      final deck = row['deck_id'] as String;
      if (!remaining.containsKey(deck) || remaining[deck] == 0) continue;
      ids.add(row['id'] as String);
      final limit = remaining[deck];
      if (limit != null) remaining[deck] = limit - 1;
    }
    return ids;
  }

  Future<StudySession> prepareSession({
    DateTime? at,
  }) => db.transaction(() async {
    final now = at ?? DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;
    final today = studyDayKey(now);
    final old = await session();
    DiagnosticLog.instance.event(
      '学习任务',
      '准备：day=$today previous=${old?.queue.length ?? 0}',
    );
    final queue = <QueueEntry>[];
    final seen = <String>{};
    final active = old == null || old.queue.isEmpty
        ? <String>{}
        : (await db.rows(
            // 从上次队列出发按唯一索引查紧凑标量表 card_index，避免回表读大 payload。
            "SELECT ci.id FROM json_each(?) q CROSS JOIN card_index ci ON ci.id=q.value "
            "WHERE ci.plan='active' AND ci.buried_until<=?",
            [
              jsonEncode(old.queue.map((entry) => entry.cardId).toList()),
              nowMs,
            ],
          )).map((r) => r['id'] as String).toSet();
    if (old != null) {
      for (final e in old.queue) {
        if (active.contains(e.cardId) &&
            (old.day == today || e.hasRelearning) &&
            seen.add(e.cardId)) {
          queue.add(e);
        }
      }
    }
    final dailyDecks = await _readDecks();
    final start = studyDayStart(now).millisecondsSinceEpoch;
    final end = studyDayEnd(now).millisecondsSinceEpoch;
    // 一次性拉取极小的共享边表（无共享卡时为空，O(1)），用于消除后续逐卡 JOIN card_decks 与 NOT EXISTS。
    final sharedDecksByCard = <String, List<String>>{};
    for (final row in await db.rows(
      'SELECT card_id, deck_id FROM card_shared_decks',
    )) {
      (sharedDecksByCard[row['card_id'] as String] ??= []).add(
        row['deck_id'] as String,
      );
    }
    // 仅拉取今日 formal 复习记录（通常 0~数百条），一次同时计算今日已学集合及各牌组已消耗额度。
    final todayFormalIds = <String>{};
    final reviewedSetsByDeck = <String, Set<String>>{};
    final newSetsByDeck = <String, Set<String>>{};
    for (final row in await db.rows(
      "SELECT r.card_id, ci.deck_id, r.is_review "
      "FROM review_index r LEFT JOIN card_index ci ON ci.id=r.card_id "
      "WHERE r.kind='formal' AND r.reviewed_at>=? AND r.reviewed_at<?",
      [start, end],
    )) {
      final cid = row['card_id'] as String;
      todayFormalIds.add(cid);
      final targetMap = row['is_review'] == 1
          ? reviewedSetsByDeck
          : newSetsByDeck;
      final primaryDeck = row['deck_id'] as String?;
      if (primaryDeck != null) {
        (targetMap[primaryDeck] ??= <String>{}).add(cid);
      }
      final sharedDecks = sharedDecksByCard[cid];
      if (sharedDecks != null) {
        for (final sd in sharedDecks) {
          (targetMap[sd] ??= <String>{}).add(cid);
        }
      }
    }
    final reviewRemaining = <String, int?>{};
    for (final d in dailyDecks) {
      if (d.reviewLimit == 0) continue;
      if (d.reviewLimit == null) {
        reviewRemaining[d.id] = null;
      } else {
        final studied = reviewedSetsByDeck[d.id]?.length ?? 0;
        reviewRemaining[d.id] = math.max(0, d.reviewLimit! - studied);
      }
    }
    // 单表沿 card_index_due 覆盖索引扫描到期卡（零 JOIN card_decks、零逐卡 NOT EXISTS），
    // 在内存中排除今日已正式复习卡并补齐少量共享牌组归属，顺序与 SQL JOIN 严格一致。
    final dueBase = await db.rows(
      "SELECT id, due_at, deck_id FROM card_index "
      "WHERE plan='active' AND scheduled_as_new=0 AND due_at IS NOT NULL "
      "AND due_at<? AND buried_until<=? "
      "ORDER BY due_at, rid",
      [end, nowMs],
    );
    final due = <Map<String, dynamic>>[];
    for (final r in dueBase) {
      final cid = r['id'] as String;
      if (todayFormalIds.contains(cid)) continue;
      due.add(r);
      final sharedDecks = sharedDecksByCard[cid];
      if (sharedDecks != null) {
        final dueAt = r['due_at'];
        for (final sd in sharedDecks) {
          due.add({'id': cid, 'due_at': dueAt, 'deck_id': sd});
        }
      }
    }
    // A recovery plan admits only today's share of the backlog; the rest keeps
    // its due date and waits for a later day.
    // 当天已经单独巩固的卡，即使稍后提高额度，也留到下个学习日正式考查。
    final practiced = (await db.rows(
      "SELECT DISTINCT card_id FROM review_index WHERE kind='practice' AND reviewed_at>=? AND reviewed_at<?",
      [start, end],
    )).map((r) => r['card_id'] as String).toSet();
    final batch = await _store._recoveryBatch(
      now,
      due.where((r) => (r['due_at'] as int) < start),
      reviewRemaining,
      practiced,
    );
    final allowedReviews = _withinReviewLimits(
      due.where(
        (r) =>
            !practiced.contains(r['id']) &&
            (batch == null ||
                (r['due_at'] as int) >= start ||
                batch.contains(r['id'])),
      ),
      reviewRemaining,
    );
    for (var i = 0; i < queue.length; i++) {
      final entry = queue[i];
      if (entry.hasRelearning) {
        queue[i] = QueueEntry(
          entry.cardId,
          'relearn',
          reviewPending: allowedReviews.contains(entry.cardId),
        );
      }
    }
    queue.removeWhere(
      (e) => e.stage == 'review' && !allowedReviews.contains(e.cardId),
    );
    final reviews = <QueueEntry>[];
    for (final id in allowedReviews) {
      if (seen.add(id)) {
        reviews.add(QueueEntry(id, 'review'));
      }
    }
    // Due reviews precede unstarted new material; existing relearning order is preserved.
    final firstNew = queue.indexWhere((e) => e.stage == 'new');
    queue.insertAll(firstNew < 0 ? 0 : firstNew, reviews);
    final allowedNew = <String>{};
    final pauseNew = await _store.recoveryPausesNew(now);
    final newQuotas = <(int ord, String deckId, int quota)>[];
    if (!pauseNew) {
      for (var i = 0; i < dailyDecks.length; i++) {
        final d = dailyDecks[i];
        final quota = math.max(
          0,
          d.newLimit - (newSetsByDeck[d.id]?.length ?? 0),
        );
        if (quota > 0) newQuotas.add((i, d.id, quota));
      }
    }
    if (newQuotas.isNotEmpty) {
      // 强制先扫极小的 card_shared_decks（无共享卡时为空表，O(1) 返回），
      // 配合 card_index 标量过滤消除大表 JSON 解析。
      final sharedByDeck =
          <String, List<(String id, int enrolledAt, int rid)>>{};
      for (final r in await db.rows(
        'SELECT s.deck_id, ci.id, ci.enrolled_at, ci.rid '
        'FROM card_shared_decks s '
        'CROSS JOIN card_index ci ON ci.id=s.card_id '
        "WHERE ci.deck_id!=s.deck_id AND ci.plan='active' AND ci.first_learned IS NULL "
        '  AND (ci.scheduled_as_new=0 OR ci.due_at<?) '
        '  AND ci.buried_until<=?',
        [end, nowMs],
      )) {
        (sharedByDeck[r['deck_id'] as String] ??= []).add((
          r['id'] as String,
          r['enrolled_at'] as int,
          r['rid'] as int,
        ));
      }
      final buckets = List<List<(String id, int enrolledAt, int rid)>>.generate(
        newQuotas.length,
        (_) => [],
      );
      if (newQuotas.length == 1) {
        final (_, deckId, quota) = newQuotas.first;
        for (final r in await db.rows(
          'SELECT ci.id, ci.enrolled_at, ci.rid FROM card_index ci '
          "WHERE ci.deck_id=? AND ci.plan='active' AND ci.first_learned IS NULL "
          '  AND (ci.scheduled_as_new=0 OR ci.due_at<?) '
          '  AND ci.buried_until<=? '
          '  AND EXISTS (SELECT 1 FROM card_decks WHERE card_id=ci.id AND deck_id=?) '
          'ORDER BY ci.enrolled_at, ci.rid LIMIT ?',
          [deckId, end, nowMs, deckId, quota],
        )) {
          buckets[0].add((
            r['id'] as String,
            r['enrolled_at'] as int,
            r['rid'] as int,
          ));
        }
      } else {
        // SQLite compound select 上限默认 500，按 64 个牌组分批沿 card_index_new 索引精确 LIMIT 早停。
        const batchSize = 64;
        for (var start = 0; start < newQuotas.length; start += batchSize) {
          final batchEnd = math.min(start + batchSize, newQuotas.length);
          final parts = <String>[];
          final args = <Object>[];
          for (var j = start; j < batchEnd; j++) {
            final (_, deckId, quota) = newQuotas[j];
            parts.add(
              'SELECT ? ord, id, enrolled_at, rid FROM ('
              '  SELECT ci.id, ci.enrolled_at, ci.rid FROM card_index ci '
              "  WHERE ci.deck_id=? AND ci.plan='active' AND ci.first_learned IS NULL "
              '    AND (ci.scheduled_as_new=0 OR ci.due_at<?) '
              '    AND ci.buried_until<=? '
              '    AND EXISTS (SELECT 1 FROM card_decks WHERE card_id=ci.id AND deck_id=?) '
              '  ORDER BY ci.enrolled_at, ci.rid LIMIT ?'
              ')',
            );
            args.addAll([j, deckId, end, nowMs, deckId, quota]);
          }
          for (final r in await db.rows(parts.join(' UNION ALL '), args)) {
            buckets[r['ord'] as int].add((
              r['id'] as String,
              r['enrolled_at'] as int,
              r['rid'] as int,
            ));
          }
        }
      }
      for (var i = 0; i < newQuotas.length; i++) {
        final (_, deckId, quota) = newQuotas[i];
        final bucket = buckets[i];
        final shared = sharedByDeck[deckId];
        final needSort = shared != null || newQuotas.length > 1;
        if (shared != null) bucket.addAll(shared);
        if (needSort && bucket.length > 1) {
          bucket.sort((a, b) {
            final byTime = a.$2.compareTo(b.$2);
            return byTime != 0 ? byTime : a.$3.compareTo(b.$3);
          });
        }
        final limit = math.min(quota, bucket.length);
        for (var k = 0; k < limit; k++) {
          allowedNew.add(bucket[k].$1);
        }
      }
    }
    // 共享卡片只需满足一个牌组的额度，不能被另一个牌组从任务中删掉。
    queue.removeWhere(
      (e) => e.stage == 'new' && !allowedNew.contains(e.cardId),
    );
    for (final id in allowedNew) {
      if (seen.add(id)) queue.add(QueueEntry(id, 'new'));
    }
    // 只在新增任务或切换偏好时重排正式任务。每次评分后的加载必须保留
    // 穿插的下一张，以及已经插好的巩固重学位置。
    final admitted =
        reviews.isNotEmpty || allowedNew.any((id) => !active.contains(id));
    if (old?.day != today ||
        old?.newCardOrder != preferences.newCardOrder ||
        admitted) {
      final dueCards = queue.where((e) => e.stage == 'review').toList();
      final newCards = queue.where((e) => e.stage == 'new').toList();
      final ordered = <QueueEntry>[];
      if (preferences.newCardOrder == 'mixed') {
        for (var i = 0; i < math.max(dueCards.length, newCards.length); i++) {
          if (i < dueCards.length) ordered.add(dueCards[i]);
          if (i < newCards.length) ordered.add(newCards[i]);
        }
      } else if (preferences.newCardOrder == 'newFirst') {
        ordered.addAll([...newCards, ...dueCards]);
      } else {
        ordered.addAll([...dueCards, ...newCards]);
      }
      var index = 0;
      for (var i = 0; i < queue.length; i++) {
        if (queue[i].stage != 'relearn') queue[i] = ordered[index++];
      }
    }
    final next = StudySession(
      day: today,
      queue: queue,
      completed: await _completedCards(now, queue),
      started: await _startedCards(now),
      newCardOrder: preferences.newCardOrder,
    );
    await setSetting('session', jsonEncode(next.toJson()));
    DiagnosticLog.instance.event(
      '学习任务',
      '就绪：new=${queue.where((e) => e.stage == 'new').length} review=${queue.where((e) => e.stage == 'review').length} relearn=${queue.where((e) => e.stage == 'relearn').length} completed=${next.completed}',
    );
    if (old?.day != today) await clearSetting('undo');
    return next;
  });

  double _studyInterval(DateTime? previous, DateTime now) {
    if (previous == null) return 0;
    DateTime calendarDay(DateTime time) {
      final date = studyDate(time.toLocal(), preferences.dayStartHour);
      return DateTime.utc(date.year, date.month, date.day);
    }

    return math
        .max(0, calendarDay(now).difference(calendarDay(previous)).inDays)
        .toDouble();
  }

  DateTime _nextDue(DateTime reviewed, int days) {
    final time = reviewed.toLocal();
    final due = DateTime(
      time.year,
      time.month,
      time.day + days,
      time.hour,
      time.minute,
      time.second,
      time.millisecond,
      time.microsecond,
    );
    // A nonexistent local hour can roll forward across the study-day cutoff.
    if (_studyInterval(time, due) == days) return due;
    final start = studyDayStart(time);
    return DateTime(
      start.year,
      start.month,
      start.day + days,
      preferences.dayStartHour,
    );
  }

  MemoryState? _replayReviews(
    Fsrs6 model,
    List<Map<String, dynamic>> history,
    StudyCard card,
  ) {
    final resetCutoff = card.resetAt;
    final effective = resetCutoff == null
        ? history
        : [
            for (final r in history)
              if (DateTime.parse(r['reviewed_at'] as String)
                  .isAfter(resetCutoff))
                r,
          ];
    // Replay also handles a change in the deck's custom parameters.
    if (effective.isEmpty) return MemoryState.read(card.state);
    MemoryState? state = resetCutoff == null
        ? MemoryState.read(effective.first['sr_state_before'] as String?)
        : null;
    for (final review in effective) {
      final rating = RecallGrade.fromAppCode(review['grade'] as int);
      if (rating == null) continue;
      final interval = resetCutoff != null && state == null
          ? 0.0
          : (review['interval_days'] as num? ?? 0).toDouble();
      state = model.review(state, rating, math.max(0.0, interval));
    }
    return state;
  }

  Map<RecallGrade, int> _scheduledIntervals(
    Fsrs6 model,
    StudyCard card,
    MemoryState? previous,
    double elapsedDays,
    DateTime now,
  ) {
    final raw = {
      for (final grade in RecallGrade.values)
        grade: model.nextInterval(
          model.review(previous, grade, elapsedDays).stability,
        ),
    };
    if (!preferences.enableFuzz) return raw;
    final seed = intervalFuzzSeed('${card.id}|${studyDayKey(now)}');
    return fuzzIntervals(raw, maxInterval: model.maxInterval, baseSeed: seed);
  }

  /// 不写入卡片、队列或日志；与正式评分使用同一个排期计算（含最大间隔与 Fuzz 错峰）。
  Future<Map<RecallGrade, int>> reviewIntervals(
    StudyCard card, {
    DateTime? at,
  }) async {
    final now = at ?? DateTime.now();
    final current = await this.card(card.id) ?? card;
    final d = (await deck(current.deckId))!;
    final model = algorithmForDeck(d);
    final previous = await _memoryForReview(model, current);
    final interval = _studyInterval(current.lastReview, now);
    return _scheduledIntervals(model, current, previous, interval, now);
  }

  Future<MemoryState?> _memoryForReview(Fsrs6 model, StudyCard card) async =>
      MemoryState.read(card.state) ??
      _replayReviews(model, await historyFor(card.id), card);

  /// Cards of [deckId] (and its nested subdecks) among [ids].
  Future<Set<String>> _inDeck(String deckId, Iterable<String> ids) async {
    final idList = ids.toList();
    if (idList.isEmpty) return const <String>{};
    final scope = await _store.descendantDeckIds(deckId);
    return (await db.rows(
      'SELECT DISTINCT card_id FROM card_decks WHERE deck_id IN (SELECT value FROM json_each(?)) AND card_id IN (SELECT value FROM json_each(?))',
      [jsonEncode(scope.toList()), jsonEncode(idList)],
    )).map((r) => r['card_id'] as String).toSet();
  }

  // Count a card once when its final task succeeds. A carried relearn can
  // finish a card by itself, or hand it to a formal review due today.
  Future<int> _completedCards(
    DateTime now,
    List<QueueEntry> queue, {
    String? deckId,
  }) async =>
      (await db.rows(
            """
            SELECT count(*) n FROM (
              SELECT r.grade, row_number() OVER (PARTITION BY r.card_id ORDER BY r.rowid DESC) AS latest
              FROM reviews r WHERE r.kind IN ('formal','practice')
                AND r.reviewed_at>=? AND r.reviewed_at<? AND ${_statisticsScope('r.card_id', deckId)}
                AND r.card_id NOT IN (SELECT value FROM json_each(?))
            ) WHERE latest=1 AND grade IN (1,4)
            """,
            [
              studyDayStart(now).millisecondsSinceEpoch,
              studyDayEnd(now).millisecondsSinceEpoch,
              ?deckId,
              jsonEncode(queue.map((e) => e.cardId).toList()),
            ],
          )).single['n']
          as int;

  Future<int> _startedCards(DateTime now, {String? deckId}) async =>
      (await db.rows(
            "SELECT count(DISTINCT r.card_id) n FROM reviews r WHERE r.kind='formal' AND r.reviewed_at>=? AND r.reviewed_at<? AND ${_statisticsScope('r.card_id', deckId)}",
            [
              studyDayStart(now).millisecondsSinceEpoch,
              studyDayEnd(now).millisecondsSinceEpoch,
              ?deckId,
            ],
          )).single['n']
          as int;

  /// Today's session narrowed to one deck.
  Future<StudySession> deckSession(String deckId, {DateTime? at}) async {
    final now = at ?? DateTime.now();
    final s = await prepareSession(at: now);
    return _narrowSessionToDeck(s, deckId, now);
  }

  Future<StudySession> _narrowSessionToDeck(
    StudySession s,
    String deckId,
    DateTime now,
  ) async {
    final members = await _inDeck(deckId, s.queue.map((e) => e.cardId));
    final queue = [
      for (final e in s.queue)
        if (members.contains(e.cardId)) e,
    ];
    final done = await _completedCards(now, queue, deckId: deckId);
    return StudySession(
      day: s.day,
      queue: queue,
      completed: done,
      started: await _startedCards(now, deckId: deckId),
      newCardOrder: s.newCardOrder,
    );
  }

  /// 读取最新学习会话：紧接在 [grade] / [undo] 后的同修订号加载直接复用刚落库的队列，
  /// 跳过第二次写事务与整套 `prepareSession()` 扫描。
  Future<StudySession> activeSession({String? deckId, DateTime? at}) async {
    if (at == null &&
        _freshSession != null &&
        _freshSessionRevision == revision &&
        _freshSession!.day == studyDayKey(DateTime.now())) {
      final cached = _freshSession!;
      if (deckId == null) return cached;
      return _narrowSessionToDeck(cached, deckId, DateTime.now());
    }
    return deckId == null
        ? prepareSession(at: at)
        : deckSession(deckId, at: at);
  }

  /// Remaining queue entries per deck, for studying one deck at a time.
  Future<Map<String, int>> _queueByDeck(StudySession s) async {
    final rows = await db.rows(
      'SELECT card_id, deck_id FROM card_decks WHERE card_id IN (SELECT value FROM json_each(?))',
      [jsonEncode(s.queue.map((e) => e.cardId).toList())],
    );
    final decks = <String, List<String>>{};
    for (final r in rows) {
      decks.putIfAbsent(r['card_id'] as String, () => []).add(r['deck_id']);
    }
    final counts = <String, int>{};
    for (final e in s.queue) {
      for (final d in decks[e.cardId] ?? const <String>[]) {
        counts[d] = (counts[d] ?? 0) + 1;
      }
    }
    return counts;
  }

  // Resolve the displayed card across rollover before taking the undo snapshot.
  Future<({StudySession session, int index, Set<String>? members})?>
  _queuedTarget(DateTime now, String? deckId, QueueEntry? displayed) async {
    var current = await session();
    if (current == null || current.queue.isEmpty) return null;
    Future<Set<String>?> membersOf(StudySession s) async =>
        deckId == null ? null : _inDeck(deckId, s.queue.map((e) => e.cardId));
    var members = await membersOf(current);
    final target =
        displayed ??
        current.queue
            .where((e) => members == null || members.contains(e.cardId))
            .firstOrNull;
    if (target == null) return null;
    if (current.day != studyDayKey(now)) {
      current = await prepareSession(at: now);
      members = await membersOf(current);
    }
    if (members != null && !members.contains(target.cardId)) return null;
    final index = current.queue.indexWhere(
      (e) =>
          e.cardId == target.cardId &&
          (e.stage == target.stage ||
              (target.stage == 'relearn' && e.hasRelearning)),
    );
    return index < 0
        ? null
        : (session: current, index: index, members: members);
  }

  /// Grades the first queued card, or with [deckId] the first card of that
  /// deck; other decks keep their place in today's queue.
  Future<bool> grade(
    RecallGrade grade, {
    required int elapsedMs,
    DateTime? at,
    String? deckId,
    QueueEntry? displayed,
  }) async {
    if (_submitting) return false;
    DiagnosticLog.instance.event('学习评分', '${grade.name} elapsedMs=$elapsedMs');
    _submitting = true;
    try {
      final now = at ?? DateTime.now();
      StudySession? gradedNextSession;
      final graded = await db.transaction(() async {
        final target = await _queuedTarget(now, deckId, displayed);
        if (target == null) return false;
        final (session: current, :index, :members) = target;
        final entry = current.queue[index];
        final c = await card(entry.cardId);
        if (c == null || c.plan != 'active') {
          throw StateError('卡片已不在计划内，请返回今日刷新任务');
        }
        final d = await deck(c.deckId);
        if (d == null) {
          throw StateError('卡片所属牌组已不存在，请返回刷新任务');
        }
        final logId = newId();
        var updated = c;
        // 跨日时仍按屏幕上已展示的「巩固」收下这次回答。
        final stage = displayed?.stage == 'relearn' ? 'relearn' : entry.stage;
        final formal = stage != 'relearn';
        final cappedElapsedMs = _capElapsedMs(elapsedMs);
        Map<String, dynamic> log = {
          'card_id': c.id,
          'grade': grade.appCode,
          'reviewed_at': now.toIso8601String(),
          'elapsed_ms': cappedElapsedMs,
          'algo_version': fsrs6Version,
          'stage': stage,
        };
        if (formal) {
          final model = algorithmForDeck(d);
          final interval = _studyInterval(c.lastReview, now);
          final previous = await _memoryForReview(model, c);
          final state = model.review(previous, grade, interval);
          final intervals = _scheduledIntervals(
            model,
            c,
            previous,
            interval,
            now,
          );
          final days = intervals[grade] ?? model.nextInterval(state.stability);
          updated = c.copyWith(
            state: state.toJsonString(),
            dueAt: _nextDue(now, days),
            scheduledAsNew: false,
            lastReview: now,
            firstLearned: c.firstLearned ?? now,
            updatedAt: _nextUpdatedAt(c.effectiveUpdatedAt, now),
            buriedUntil: null,
            algorithm: fsrs6Version,
          );
          // 缺少原始历史的卡，保留第一次本地评分前的种子供以后换参数重算。
          if (previous != null &&
              (await db.rows(
                "SELECT 1 FROM reviews WHERE card_id=? AND kind IN ('formal','import') LIMIT 1",
                [c.id],
              )).isEmpty) {
            log['sr_state_before'] = previous.toJsonString();
          }
          log = {
            ...log,
            'interval_days': interval,
            'study_day': studyDayKey(now),
            'sr_state_after': updated.state,
            'scheduled_interval_days': days,
          };
          // 正式评分仅更新排期与记忆状态，不改动文本与标签，跳过语法重解析与 FTS5 触发。
          await db.customStatement(
            'UPDATE cards SET due_at=?, first_learned=?, payload=? WHERE id=?',
            [
              updated.dueAt?.millisecondsSinceEpoch,
              updated.firstLearned?.millisecondsSinceEpoch,
              jsonEncode(updated.toJson()),
              updated.id,
            ],
          );
        }
        await db.customStatement(
          'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
          [
            logId,
            c.id,
            c.deckId,
            now.millisecondsSinceEpoch,
            grade.appCode,
            formal ? 'formal' : 'practice',
            cappedElapsedMs,
            jsonEncode(log),
          ],
        );
        if (formal && grade == RecallGrade.forgot) {
          await _store._tagLeech(c.id);
        }
        final queue = [...current.queue]..removeAt(index);
        // 同源兄弟卡自动搁置到明天，避免拆分的挖空/遮挡子卡或反向卡同日互相提示。
        final buriedSiblingSnapshots = <Map<String, dynamic>>[];
        if (formal &&
            preferences.burySiblings &&
            c.noteId != null &&
            c.noteId!.isNotEmpty) {
          final until = studyDayEnd(now);
          final siblingRows = await db.rows(
            r"SELECT payload FROM cards WHERE id!=? AND plan='active' AND json_extract(payload,'$.noteId')=? AND COALESCE(json_extract(payload,'$.buriedUntilMs'),0)<=?",
            [c.id, c.noteId!, now.millisecondsSinceEpoch],
          );
          if (siblingRows.isNotEmpty) {
            final siblingIds = <String>{};
            final siblingUpdates = <StudyCard>[];
            for (final r in siblingRows) {
              final sib = StudyCard.fromJson(decodeObject(r['payload']));
              buriedSiblingSnapshots.add(sib.toJson());
              siblingIds.add(sib.id);
              siblingUpdates.add(
                sib.copyWith(
                  buriedUntil: until,
                  updatedAt: _nextUpdatedAt(sib.effectiveUpdatedAt, now),
                ),
              );
            }
            await _updateCardsMetadataBatch(siblingUpdates);
            queue.removeWhere((e) => siblingIds.contains(e.cardId));
          }
        }
        final needsPractice =
            grade == RecallGrade.forgot || grade == RecallGrade.vague;
        if (needsPractice) {
          // Relearning waits for the configured number of cards from the same
          // scope: the whole queue, or only the focused deck.
          final gap = preferences.relearnGap;
          var at = math.min(index + gap, queue.length);
          if (members != null) {
            var seen = 0;
            at = queue.length;
            for (var i = index; i < queue.length; i++) {
              if (members.contains(queue[i].cardId) && ++seen == gap) {
                at = i + 1;
                break;
              }
            }
          }
          queue.insert(at, QueueEntry(c.id, 'relearn'));
        }
        final next = StudySession(
          day: current.day,
          queue: queue,
          completed: await _completedCards(now, queue),
          started: current.started + (formal ? 1 : 0),
          newCardOrder: current.newCardOrder,
        );
        await _pushUndo({
          'card': c.toJson(),
          'session': current.toJson(),
          'logId': logId,
          if (buriedSiblingSnapshots.isNotEmpty)
            'buriedSiblings': buriedSiblingSnapshots,
        });
        await setSetting('session', jsonEncode(next.toJson()));
        gradedNextSession = next;
        return true;
      });
      // 在 changed() 同步广播前预置 _freshSession 与目标 revision+1，避免监听器重入读到旧会话。
      if (graded && gradedNextSession != null && at == null && !_disposed) {
        _freshSession = gradedNextSession;
        _freshSessionRevision = revision + 1;
      }
      changed();
      return graded;
    } finally {
      _submitting = false;
    }
  }

  /// Pauses the card [grade] would answer next and keeps an undo snapshot, so
  /// the study page's undo restores both the card and its place in the queue.
  Future<bool> pauseQueued({
    String? deckId,
    DateTime? at,
    QueueEntry? displayed,
  }) async {
    if (_submitting) return false;
    _submitting = true;
    try {
      final now = at ?? DateTime.now();
      StudySession? nextSession;
      final paused = await db.transaction(() async {
        final target = await _queuedTarget(now, deckId, displayed);
        if (target == null) return false;
        final current = target.session;
        final entry = current.queue[target.index];
        final c = await card(entry.cardId);
        if (c == null || c.plan != 'active') return false;
        final queue = [...current.queue]..removeAt(target.index);
        final pausedCard = c.copyWith(
          plan: 'paused',
          updatedAt: _nextUpdatedAt(c.effectiveUpdatedAt),
        );
        await db.customStatement(
          'UPDATE cards SET plan=?, payload=? WHERE id=?',
          [pausedCard.plan, jsonEncode(pausedCard.toJson()), pausedCard.id],
        );
        await _pushUndo({'card': c.toJson(), 'session': current.toJson()});
        final next = StudySession(
          day: current.day,
          queue: queue,
          completed: await _completedCards(now, queue),
          started: current.started,
          newCardOrder: current.newCardOrder,
        );
        await setSetting('session', jsonEncode(next.toJson()));
        nextSession = next;
        return true;
      });
      if (paused) {
        if (nextSession != null && at == null && !_disposed) {
          _freshSession = nextSession;
          _freshSessionRevision = revision + 1;
        }
        changed();
      }
      return paused;
    } finally {
      _submitting = false;
    }
  }

  /// 将当前排队卡片搁置到下个学习日切点（不改长期记忆状态，支持多步撤销）。
  Future<bool> buryQueued({
    String? deckId,
    DateTime? at,
    QueueEntry? displayed,
  }) async {
    if (_submitting) return false;
    _submitting = true;
    try {
      final now = at ?? DateTime.now();
      StudySession? nextSession;
      final buried = await db.transaction(() async {
        final target = await _queuedTarget(now, deckId, displayed);
        if (target == null) return false;
        final current = target.session;
        final entry = current.queue[target.index];
        final c = await card(entry.cardId);
        if (c == null || c.plan != 'active') return false;
        final queue = [...current.queue]..removeAt(target.index);
        final until = studyDayEnd(now);
        final buriedCard = c.copyWith(
          buriedUntil: until,
          updatedAt: _nextUpdatedAt(c.effectiveUpdatedAt),
        );
        await db.customStatement('UPDATE cards SET payload=? WHERE id=?', [
          jsonEncode(buriedCard.toJson()),
          buriedCard.id,
        ]);
        await _pushUndo({'card': c.toJson(), 'session': current.toJson()});
        final next = StudySession(
          day: current.day,
          queue: queue,
          completed: await _completedCards(now, queue),
          started: current.started,
          newCardOrder: current.newCardOrder,
        );
        await setSetting('session', jsonEncode(next.toJson()));
        nextSession = next;
        return true;
      });
      if (buried) {
        if (nextSession != null && at == null && !_disposed) {
          _freshSession = nextSession;
          _freshSessionRevision = revision + 1;
        }
        changed();
      }
      return buried;
    } finally {
      _submitting = false;
    }
  }

  /// 解除卡片的临时搁置状态。
  Future<void> unburyCards(Iterable<String> ids) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return;
    await db.transaction(() async {
      final rows = await db.rows(
        'SELECT payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
        [jsonEncode(list)],
      );
      final updated = <StudyCard>[];
      for (final r in rows) {
        final c = StudyCard.fromJson(decodeObject(r['payload']));
        if (c.buriedUntil == null) continue;
        updated.add(
          c.withValues({
            'buriedUntil': null,
            'buriedUntilMs': null,
            'updatedAt': _nextUpdatedAt(c.effectiveUpdatedAt).toIso8601String(),
          }),
        );
      }
      if (updated.isNotEmpty) {
        await _updateCardsMetadataBatch(updated);
      }
    });
    changed();
  }

  /// 重置指定卡片的学习进度（恢复为新卡，保留过往累计统计并通过 resetAt 截断旧 FSRS 重放）。
  Future<int> resetCardsProgress(Iterable<String> ids, {DateTime? at}) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return 0;
    final now = at ?? DateTime.now();
    var count = 0;
    await db.transaction(() async {
      final rows = await db.rows(
        'SELECT payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
        [jsonEncode(list)],
      );
      final updated = <StudyCard>[];
      for (final r in rows) {
        final c = StudyCard.fromJson(decodeObject(r['payload']));
        final nextUpdated = _nextUpdatedAt(c.effectiveUpdatedAt, now);
        updated.add(
          c.withValues({
            'state': null,
            'dueAt': null,
            'scheduledAsNew': false,
            'lastReview': null,
            'firstLearned': null,
            'buriedUntil': null,
            'buriedUntilMs': null,
            'resetAt': now.toIso8601String(),
            if (c.plan == 'active') 'enrolledAt': now.toIso8601String(),
            'updatedAt': nextUpdated.toIso8601String(),
          }),
        );
      }
      count = updated.length;
      if (updated.isNotEmpty) {
        await _updateCardsMetadataBatch(updated);
      }
      final currentSession = await session();
      if (currentSession != null) {
        final resetSet = list.toSet();
        final filtered = [
          for (final e in currentSession.queue)
            if (!resetSet.contains(e.cardId)) e,
        ];
        if (filtered.length != currentSession.queue.length) {
          await setSetting(
            'session',
            jsonEncode(
              StudySession(
                day: currentSession.day,
                queue: filtered,
                completed: currentSession.completed,
                started: currentSession.started,
                newCardOrder: currentSession.newCardOrder,
              ).toJson(),
            ),
          );
        }
      }
      await clearSetting('undo');
    });
    if (count > 0) changed();
    return count;
  }

  /// 手动调整卡片的下次到期日期（不改写已有 FSRS 稳定性/难度；解除搁置并可选设为计划内）。
  Future<int> rescheduleCards(
    Iterable<String> ids,
    DateTime dueAt, {
    bool activate = true,
    DateTime? at,
  }) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return 0;
    final now = at ?? DateTime.now();
    var count = 0;
    await db.transaction(() async {
      final rows = await db.rows(
        'SELECT payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
        [jsonEncode(list)],
      );
      final updated = <StudyCard>[];
      for (final r in rows) {
        final c = StudyCard.fromJson(decodeObject(r['payload']));
        final nextUpdated = _nextUpdatedAt(c.effectiveUpdatedAt, now);
        final nextPlan = activate ? 'active' : c.plan;
        updated.add(
          c.withValues({
            'plan': nextPlan,
            'dueAt': dueAt.toIso8601String(),
            'scheduledAsNew':
                c.firstLearned == null &&
                c.lastReview == null &&
                c.state == null,
            'buriedUntil': null,
            'buriedUntilMs': null,
            if (nextPlan == 'active' && c.enrolledAt == null)
              'enrolledAt': now.toIso8601String(),
            'updatedAt': nextUpdated.toIso8601String(),
          }),
        );
      }
      count = updated.length;
      if (updated.isNotEmpty) {
        await _updateCardsMetadataBatch(updated);
      }
      final currentSession = await session();
      if (currentSession != null) {
        final set = list.toSet();
        final filtered = [
          for (final e in currentSession.queue)
            if (!set.contains(e.cardId)) e,
        ];
        if (filtered.length != currentSession.queue.length) {
          await setSetting(
            'session',
            jsonEncode(
              StudySession(
                day: currentSession.day,
                queue: filtered,
                completed: currentSession.completed,
                started: currentSession.started,
                newCardOrder: currentSession.newCardOrder,
              ).toJson(),
            ),
          );
        }
      }
      await clearSetting('undo');
    });
    if (count > 0) changed();
    return count;
  }

  Future<bool> undo() async {
    if (_submitting) return false;
    _submitting = true;
    try {
      StudySession? restoredSession;
      final undone = await db.transaction<bool>(() async {
        final stack = await _readUndoStack();
        if (stack.isEmpty) return false;
        final snapshot = stack.removeLast();
        final current = await card(snapshot['card']['id']);
        final restoredBase = StudyCard.fromJson(
          Map<String, dynamic>.from(snapshot['card']),
        );
        await putCard(
          restoredBase.copyWith(
            favorite: current?.favorite ?? restoredBase.favorite,
            flag: current?.flag ?? restoredBase.flag,
            mnemonic: current?.mnemonic ?? restoredBase.mnemonic,
            updatedAt: _nextUpdatedAt(
              current?.effectiveUpdatedAt ?? restoredBase.effectiveUpdatedAt,
            ),
          ),
          announce: false,
        );
        if (snapshot['logId'] != null) {
          final logId = snapshot['logId'] as String;
          await db.customStatement('DELETE FROM reviews WHERE id=?', [logId]);
          await _recordDeletion('review', logId);
        }
        final siblings = snapshot['buriedSiblings'];
        if (siblings is List) {
          final restored = <StudyCard>[];
          for (final item in siblings) {
            if (item is! Map) continue;
            final before = StudyCard.fromJson(Map<String, dynamic>.from(item));
            final sibling = await card(before.id);
            if (sibling == null || sibling.buriedUntil == before.buriedUntil) {
              continue;
            }
            restored.add(
              sibling.copyWith(
                buriedUntil: before.buriedUntil,
                updatedAt: _nextUpdatedAt(sibling.effectiveUpdatedAt),
              ),
            );
          }
          await _updateCardsMetadataBatch(restored);
        }
        final sessionMap = Map<String, dynamic>.from(
          snapshot['session'] as Map,
        );
        restoredSession = StudySession.fromJson(sessionMap);
        await setSetting('session', jsonEncode(sessionMap));
        await _writeUndoStack(stack);
        return true;
      });
      if (undone) {
        if (restoredSession != null && !_disposed) {
          _freshSession = restoredSession;
          _freshSessionRevision = revision + 1;
        }
        changed();
      }
      return undone;
    } finally {
      _submitting = false;
    }
  }

  Future<List<Map<String, dynamic>>> historyFor(String cardId) async {
    final rows = await db.rows(
      "SELECT reviewed_at, grade, elapsed_ms, payload FROM reviews WHERE card_id=? AND kind IN ('formal','import') ORDER BY reviewed_at,rowid",
      [cardId],
    );
    DateTime? previous;
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      final log = decodeObject(row['payload']);
      final time = DateTime.fromMillisecondsSinceEpoch(
        row['reviewed_at'] as int,
      );
      if (log['interval_days'] == null ||
          (previous != null && log['study_day'] == null)) {
        log['interval_days'] = _studyInterval(previous, time);
      }
      log['grade'] = row['grade'];
      log['elapsed_ms'] = row['elapsed_ms'] ?? log['elapsed_ms'] ?? 0;
      log['reviewed_at'] = time.toIso8601String();
      result.add(log);
      previous = time;
    }
    return result;
  }

  /// 提取牌组内所有正式与导入复习序列（按统一学习日切点计算间隔，遇 resetAt 自动分段），供离线校准与参数拟合使用。
  Future<List<FsrsReviewSequence>> deckReviewSequences(String deckId) async {
    final rows = await db.rows(
      r"SELECT r.card_id, r.reviewed_at, r.grade, "
      r"json_extract(r.payload,'$.interval_days') AS interval_days, "
      r"json_extract(r.payload,'$.study_day') AS study_day, "
      r"json_extract(c.payload,'$.resetAt') AS reset_at "
      "FROM reviews r "
      "JOIN card_decks cd ON cd.card_id=r.card_id "
      "LEFT JOIN cards c ON c.id=r.card_id "
      "WHERE cd.deck_id=? AND r.kind IN ('formal','import') "
      "ORDER BY r.card_id, r.reviewed_at, r.rowid",
      [deckId],
    );
    final sequences = <FsrsReviewSequence>[];
    String? currentCard;
    DateTime? previous;
    DateTime? resetAt;
    var crossedReset = false;
    var current = <FsrsReviewStep>[];

    for (final row in rows) {
      final cardId = row['card_id'] as String;
      final rating = RecallGrade.fromAppCode(row['grade'] as int);
      if (rating == null) continue;
      if (cardId != currentCard) {
        if (current.isNotEmpty) sequences.add(current);
        currentCard = cardId;
        previous = null;
        final rawReset = row['reset_at'];
        resetAt = rawReset is String ? DateTime.tryParse(rawReset) : null;
        crossedReset = false;
        current = <FsrsReviewStep>[];
      }
      final time = DateTime.fromMillisecondsSinceEpoch(
        row['reviewed_at'] as int,
      );
      if (resetAt != null && !crossedReset && time.isAfter(resetAt)) {
        if (current.isNotEmpty) {
          sequences.add(current);
          current = <FsrsReviewStep>[];
        }
        previous = null;
        crossedReset = true;
      }
      final rawInterval = row['interval_days'];
      final delta =
          (rawInterval is num && row['study_day'] != null && previous != null)
          ? math.max(0.0, rawInterval.toDouble())
          : _studyInterval(previous, time);
      current.add((deltaDays: delta, gradeScore: rating.score));
      previous = time;
    }
    if (current.isNotEmpty) sequences.add(current);
    return sequences;
  }

  /// 离线评估当前参数与默认参数在牌组历史上的预测校准误差（LogLoss / RMSE）。
  Future<({FsrsEvaluation current, FsrsEvaluation baseline})> evaluateDeckFsrs(
    String deckId, {
    List<double>? params,
  }) async {
    final d = await deck(deckId);
    final weights = params != null && Fsrs6.acceptsParams(params)
        ? params
        : (d != null && Fsrs6.acceptsParams(d.params)
              ? d.params
              : kFsrs6DefaultParams);
    final sequences = await deckReviewSequences(deckId);
    final currentEval = kIsWeb || sequences.length < 32
        ? evaluateFsrs6((params: weights, sequences: sequences))
        : await compute(evaluateFsrs6, (params: weights, sequences: sequences));
    final baselineEval = listEquals(weights, kFsrs6DefaultParams)
        ? currentEval
        : (kIsWeb || sequences.length < 32
              ? evaluateFsrs6((
                  params: kFsrs6DefaultParams,
                  sequences: sequences,
                ))
              : await compute(evaluateFsrs6, (
                  params: kFsrs6DefaultParams,
                  sequences: sequences,
                )));
    return (current: currentEval, baseline: baselineEval);
  }

  /// 在后台 Isolate 中离线拟合该牌组的个人 FSRS-6 参数（21 个权重）。
  Future<FsrsOptimizationResult> optimizeDeckFsrs(
    String deckId, {
    List<double>? initialParams,
    int iterations = 42,
  }) async {
    final d = await deck(deckId);
    final initial = initialParams != null && Fsrs6.acceptsParams(initialParams)
        ? initialParams
        : (d != null && Fsrs6.acceptsParams(d.params)
              ? d.params
              : kFsrs6DefaultParams);
    final sequences = await deckReviewSequences(deckId);
    final input = (
      initialParams: initial,
      sequences: sequences,
      iterations: iterations,
    );
    return kIsWeb ? optimizeFsrs6(input) : compute(optimizeFsrs6, input);
  }
}
