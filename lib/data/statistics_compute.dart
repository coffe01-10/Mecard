import 'dart:math' as math;

import '../algorithms/fsrs6.dart';
import '../content/card_syntax.dart';
import '../domain/entities.dart';
import '../domain/recall_grade.dart';
import '../domain/statistics.dart';

typedef StatisticsRows = List<Map<String, dynamic>>;
typedef RetentionInput = ({
  DateTime now,
  int days,
  int dayStartHour,
  StatisticsRows reviews,
  StatisticsRows cards,
  StatisticsRows decks,
});
typedef LearningInput = ({
  DateTime now,
  int dayStartHour,
  StatisticsPeriod period,
  StatisticsRows reviews,
  StatisticsRows practice,
  StatisticsRows cards,
  StatisticsRows decks,
});

Fsrs6 algorithmForDeck(DeckData deck) => Fsrs6(
  Fsrs6.acceptsParams(deck.params) ? deck.params : kFsrs6DefaultParams,
  deck.effectiveTargetRetention,
  deck.effectiveMaxInterval,
);

enum WeakTopicDimension { tag, chapter }

class WeakTopicStat {
  WeakTopicStat({
    required this.name,
    required this.dimension,
    required this.cardCount,
    required this.learnedCount,
    required this.averageRetention,
    required this.averageDifficulty,
    required this.lapseRate,
    required this.leechCount,
    required this.weaknessScore,
    required List<String> cardIds,
  }) : cardIds = List.unmodifiable(cardIds);

  final String name;
  final WeakTopicDimension dimension;
  final int cardCount, learnedCount, leechCount;
  final double? averageRetention, averageDifficulty, lapseRate;
  final double weaknessScore;
  final List<String> cardIds;
}

const weakTopicLeechThreshold = 4;

class _ReviewTally {
  int reviews = 0;
  int lapses = 0;
}

bool _isFormal(Map<String, dynamic> row) =>
    (row['kind'] ?? 'formal') == 'formal';

bool _isReview(Map<String, dynamic> row) {
  final flag = row['is_review'];
  if (flag != null) return flag == 1 || flag == true;
  final stage =
      row['stage'] ??
      switch (row['payload']) {
        final String payload => decodeObject(payload)['stage'],
        final Map payload => payload['stage'],
        _ => null,
      };
  return stage == null || stage == 'review';
}

bool _isLapse(Map<String, dynamic> row) =>
    row['grade'] == RecallGrade.forgot.appCode;

bool _isFullRecall(Object? grade) =>
    grade == RecallGrade.know.appCode || grade == RecallGrade.familiar.appCode;

bool _canTrain(StudyCard card) =>
    card.plan != 'paused' && card.plan != 'deleted';

class _InsightMemory {
  _InsightMemory(this.now, List<DeckData> decks)
    : _decks = {for (final deck in decks) deck.id: deck};

  final DateTime now;
  final Map<String, DeckData> _decks;
  final _models = <String, Fsrs6Prepared>{};

  double? retention(StudyCard card, MemoryState? state) {
    final last = card.lastReview;
    if (state == null || last == null) return null;
    final model = _models.putIfAbsent(card.deckId, () {
      final deck = _decks[card.deckId];
      return (deck == null ? const Fsrs6() : algorithmForDeck(deck)).prepare();
    });
    return model.forgettingCurve(
      now.difference(last).inMilliseconds / Duration.millisecondsPerDay,
      state.stability,
    );
  }
}

double? _average(Iterable<double?> values) {
  var sum = 0.0, count = 0;
  for (final value in values.nonNulls) {
    sum += value;
    count++;
  }
  return count == 0 ? null : sum / count;
}

double _weakness(
  double? retention,
  double? lapseRate,
  double? difficulty,
  double leechShare,
) =>
    45 * (retention == null ? 0 : 1 - retention) +
    30 * (lapseRate ?? 0) +
    15 * (difficulty == null ? 0 : (difficulty - 1) / 9) +
    10 * leechShare;

typedef _TopicCard = ({
  String id,
  bool learned,
  double? retention,
  double? difficulty,
  int reviews,
  int lapses,
  double score,
});

List<WeakTopicStat> computeWeakTopics({
  required DateTime now,
  required List<StudyCard> cards,
  required List<DeckData> decks,
  required StatisticsRows reviewRows,
  required WeakTopicDimension dimension,
  String? deckId,
  int minCards = 1,
}) {
  final history = <String, _ReviewTally>{};
  final nowMs = now.millisecondsSinceEpoch;
  for (final row in reviewRows) {
    if (!_isFormal(row) || (row['reviewed_at'] as int? ?? nowMs) > nowMs) {
      continue;
    }
    final tally = history.putIfAbsent(
      row['card_id'] as String,
      _ReviewTally.new,
    );
    if (!_isReview(row)) continue;
    // 数据库读取使用按卡聚合的计数，纯计算也接受逐条复习日志。
    tally.reviews += row['review_count'] as int? ?? 1;
    tally.lapses += row['lapse_count'] as int? ?? (_isLapse(row) ? 1 : 0);
  }
  final memory = _InsightMemory(now, decks);
  final groups = <String, List<_TopicCard>>{};
  for (final card in cards) {
    if (!_canTrain(card) || (deckId != null && card.deckId != deckId)) {
      continue;
    }
    final names = switch (dimension) {
      WeakTopicDimension.tag => {
        for (final tag in card.tags)
          if (tag.trim().isNotEmpty) tag.trim(),
      },
      WeakTopicDimension.chapter => {
        if (card.chapter.trim().isNotEmpty) card.chapter.trim(),
      },
    };
    if (names.isEmpty) continue;
    final tally = history[card.id];
    final reviews = tally?.reviews ?? 0;
    final lapses = tally?.lapses ?? 0;
    final state = MemoryState.read(card.state, forPrediction: true);
    final observedState = state ?? MemoryState.read(card.state);
    final learned =
        observedState != null ||
        card.firstLearned != null ||
        card.lastReview != null ||
        tally != null;
    final retention = memory.retention(card, state);
    final entry = (
      id: card.id,
      learned: learned,
      retention: retention,
      difficulty: observedState?.difficulty,
      reviews: reviews,
      lapses: lapses,
      score: _weakness(
        retention,
        reviews == 0 ? null : lapses / reviews,
        observedState?.difficulty,
        lapses >= weakTopicLeechThreshold ? 1 : 0,
      ),
    );
    for (final name in names) {
      groups.putIfAbsent(name, () => []).add(entry);
    }
  }

  final result = <WeakTopicStat>[];
  for (final MapEntry(key: name, value: group) in groups.entries) {
    if (group.length < minCards) continue;
    var learned = 0, reviews = 0, lapses = 0, leeches = 0;
    for (final card in group) {
      if (card.learned) learned++;
      if (card.lapses >= weakTopicLeechThreshold) leeches++;
      reviews += card.reviews;
      lapses += card.lapses;
    }
    final retention = _average(group.map((card) => card.retention));
    final difficulty = _average(group.map((card) => card.difficulty));
    final lapseRate = reviews == 0 ? null : lapses / reviews;
    group.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      if (a.learned != b.learned) return a.learned ? -1 : 1;
      return a.id.compareTo(b.id);
    });
    result.add(
      WeakTopicStat(
        name: name,
        dimension: dimension,
        cardCount: group.length,
        learnedCount: learned,
        averageRetention: retention,
        averageDifficulty: difficulty,
        lapseRate: lapseRate,
        leechCount: leeches,
        weaknessScore: _weakness(
          retention,
          lapseRate,
          difficulty,
          learned == 0 ? 0 : leeches / learned,
        ),
        cardIds: group.map((card) => card.id).toList(),
      ),
    );
  }
  return result..sort((a, b) {
    final byScore = b.weaknessScore.compareTo(a.weaknessScore);
    if (byScore != 0) return byScore;
    final byLearned = b.learnedCount.compareTo(a.learnedCount);
    return byLearned != 0 ? byLearned : a.name.compareTo(b.name);
  });
}

enum StudyReportPeriod {
  weekly(7, '周报'),
  monthly(30, '月报');

  const StudyReportPeriod(this.days, this.label);
  final int days;
  final String label;

  DateTime start(DateTime now, int dayStartHour, {bool previous = false}) =>
      StatisticsPeriod.day.start(
        now,
        1 - days * (previous ? 2 : 1),
        dayStartHour,
      );
}

class HourlyPerformance {
  const HourlyPerformance({
    required this.hour,
    required this.reviewCount,
    required this.passRate,
    required this.totalDurationMs,
  });

  final int hour, reviewCount, totalDurationMs;
  final double? passRate;

  String get timeLabel =>
      '${hour.toString().padLeft(2, '0')}:00–${(hour + 1).toString().padLeft(2, '0')}:00';
}

class StubbornCardEntry {
  const StubbornCardEntry({
    required this.cardId,
    required this.deckId,
    required this.deckName,
    required this.preview,
    required this.lapses,
    required this.difficulty,
    required this.retention,
    required this.periodLapses,
  });

  final String cardId, deckId, deckName, preview;
  final int lapses, periodLapses;
  final double? difficulty, retention;
}

typedef StudyReportMetric = ({
  String label,
  String current,
  String previous,
  String change,
});

class StudyReviewReport {
  StudyReviewReport({
    required this.period,
    required this.periodStart,
    required this.periodEnd,
    required this.deckName,
    required this.totalReviews,
    required this.previousTotalReviews,
    required this.practiceCount,
    required this.previousPracticeCount,
    required this.newCardsLearned,
    required this.previousNewCardsLearned,
    required this.activeDays,
    required this.previousActiveDays,
    required this.passRate,
    required this.previousPassRate,
    required this.totalStudyMs,
    required this.previousTotalStudyMs,
    required List<HourlyPerformance> hourlyBreakdown,
    required this.bestHour,
    required List<StubbornCardEntry> topStubbornCards,
  }) : hourlyBreakdown = List.unmodifiable(hourlyBreakdown),
       topStubbornCards = List.unmodifiable(topStubbornCards);

  final StudyReportPeriod period;

  /// 学习日边界，起点包含、终点不包含。当天只统计到生成报告的时间。
  final DateTime periodStart, periodEnd;
  final String deckName;
  final int totalReviews, previousTotalReviews;
  final int practiceCount, previousPracticeCount;
  final int newCardsLearned, previousNewCardsLearned;
  final int activeDays, previousActiveDays;
  final double? passRate, previousPassRate;
  final int totalStudyMs, previousTotalStudyMs;
  final List<HourlyPerformance> hourlyBreakdown;
  final HourlyPerformance? bestHour;
  final List<StubbornCardEntry> topStubbornCards;

  String get dateRange =>
      '${dayKey(periodStart)} 至 '
      '${dayKey(DateTime(periodEnd.year, periodEnd.month, periodEnd.day - 1))}';

  List<StudyReportMetric> get metrics {
    final rate = passRate, previousRate = previousPassRate;
    return [
      _countMetric('正式复习', totalReviews, previousTotalReviews, '次'),
      _countMetric('独立练习', practiceCount, previousPracticeCount, '次'),
      _countMetric('新学卡片', newCardsLearned, previousNewCardsLearned, '张'),
      _countMetric('活跃天数', activeDays, previousActiveDays, '天'),
      if (rate != null && previousRate != null)
        _reportMetric(
          '复习正确率',
          (rate * 1000).round(),
          (previousRate * 1000).round(),
          (tenths) => '${(tenths / 10).toStringAsFixed(1)}%',
          formatChange: (tenths) => '${(tenths / 10).toStringAsFixed(1)} 个百分点',
        )
      else
        (
          label: '复习正确率',
          current: _reportPercent(rate),
          previous: _reportPercent(previousRate),
          change: '暂无环比',
        ),
      _reportMetric('学习时长', totalStudyMs, previousTotalStudyMs, _reportTime),
    ];
  }

  String get suggestion {
    if (activeDays == 0) return '有空时挑几张想记住的卡片，从一小轮开始。';
    if (topStubbornCards.isNotEmpty) {
      return '从难卡里挑几张，先试着说出答案，再对照卡片补上遗漏的部分。';
    }
    return '回想这段时间记得最牢的内容，保留适合自己的学习节奏。';
  }
}

StudyReportMetric _countMetric(
  String label,
  int current,
  int previous,
  String unit,
) => _reportMetric(label, current, previous, (value) => '$value $unit');

StudyReportMetric _reportMetric(
  String label,
  int current,
  int previous,
  String Function(int) format, {
  String Function(int)? formatChange,
}) {
  final delta = current - previous;
  return (
    label: label,
    current: format(current),
    previous: format(previous),
    change: delta == 0
        ? '持平'
        : '${delta > 0 ? '↑' : '↓'} ${(formatChange ?? format)(delta.abs())}',
  );
}

String _reportPercent(double? ratio) =>
    ratio == null ? '暂无数据' : '${(ratio * 100).toStringAsFixed(1)}%';

String _reportTime(int ms) {
  if (ms > 0 && ms < 1000) return '不足 1 秒';
  final seconds = ms ~/ 1000;
  return [
    if (seconds >= 3600) '${seconds ~/ 3600} 小时',
    if (seconds >= 60) '${seconds ~/ 60 % 60} 分',
    '${seconds % 60} 秒',
  ].join(' ');
}

class _ReportTally {
  final days = <String>{};
  final newCards = <String>{};
  int reviews = 0, passed = 0, practice = 0, elapsed = 0;
  double? get passRate => reviews == 0 ? null : passed / reviews;
}

/// 传入完整历史，或两个周期的流水及此前已经聚合的遗忘次数。
StudyReviewReport computeStudyReport({
  required DateTime now,
  required int dayStartHour,
  required StudyReportPeriod period,
  required List<StudyCard> cards,
  required List<DeckData> decks,
  required StatisticsRows reviewRows,
  required StatisticsRows practiceRows,
  Map<String, int> earlierLapses = const {},
  String deckName = '全部牌组',
}) {
  final start = period.start(now, dayStartHour);
  final previousStart = period.start(now, dayStartHour, previous: true);
  final end = StatisticsPeriod.day.start(now, 1, dayStartHour);
  final current = _ReportTally(), previous = _ReportTally();
  final hourlyReviews = List.filled(24, 0);
  final hourlyPassed = List.filled(24, 0);
  final hourlyElapsed = List.filled(24, 0);
  final lapses = {...earlierLapses};
  final periodLapses = <String, int>{};

  for (final row in reviewRows) {
    final formal = _isFormal(row);
    if (!formal && row['kind'] != 'practice') continue;
    final stamp = DateTime.fromMillisecondsSinceEpoch(
      row['reviewed_at'] as int,
    );
    if (stamp.isAfter(now)) continue;
    final cardId = row['card_id'] as String;
    final isReview = formal && _isReview(row);
    final forgot = isReview && _isLapse(row);
    if (forgot) lapses.update(cardId, (n) => n + 1, ifAbsent: () => 1);
    if (stamp.isBefore(previousStart)) continue;
    final tally = stamp.isBefore(start) ? previous : current;
    final elapsed = math.max(0, row['elapsed_ms'] as int? ?? 0);
    tally.elapsed += elapsed;
    tally.days.add(dayKey(studyDate(stamp, dayStartHour)));
    if (!formal) continue;
    if (!isReview) {
      tally.newCards.add(cardId);
      continue;
    }
    tally.reviews++;
    final recalled = _isFullRecall(row['grade']);
    if (recalled) tally.passed++;
    if (tally == current) {
      hourlyReviews[stamp.hour]++;
      hourlyElapsed[stamp.hour] += elapsed;
      if (recalled) hourlyPassed[stamp.hour]++;
      if (forgot) {
        periodLapses.update(cardId, (n) => n + 1, ifAbsent: () => 1);
      }
    }
  }

  for (final row in practiceRows) {
    final stamp = DateTime.fromMillisecondsSinceEpoch(row['studied_at'] as int);
    if (stamp.isBefore(previousStart) || stamp.isAfter(now)) continue;
    final tally = stamp.isBefore(start) ? previous : current;
    tally.practice++;
    tally.elapsed += math.max(0, row['elapsed_ms'] as int? ?? 0);
    tally.days.add(dayKey(studyDate(stamp, dayStartHour)));
  }

  final hourly = [
    for (var i = 0; i < 24; i++)
      HourlyPerformance(
        hour: i,
        reviewCount: hourlyReviews[i],
        passRate: hourlyReviews[i] == 0
            ? null
            : hourlyPassed[i] / hourlyReviews[i],
        totalDurationMs: hourlyElapsed[i],
      ),
  ];
  final usedHours = hourly.where((hour) => hour.reviewCount > 0).toList();
  final enoughReviews = usedHours.any((hour) => hour.reviewCount >= 3);
  if (enoughReviews) usedHours.removeWhere((hour) => hour.reviewCount < 3);
  usedHours.sort((a, b) {
    if (enoughReviews) {
      final byRate = b.passRate!.compareTo(a.passRate!);
      if (byRate != 0) return byRate;
    }
    final byCount = b.reviewCount.compareTo(a.reviewCount);
    return byCount != 0 ? byCount : a.hour.compareTo(b.hour);
  });

  final memory = _InsightMemory(now, decks);
  final names = {for (final deck in decks) deck.id: deck.name};
  final ranked =
      <({StudyCard card, MemoryState? state, int past, int recent})>[];
  for (final card in cards) {
    final past = lapses[card.id] ?? 0;
    final recent = periodLapses[card.id] ?? 0;
    if (!_canTrain(card) || (recent == 0 && past < weakTopicLeechThreshold)) {
      continue;
    }
    ranked.add((
      card: card,
      state: MemoryState.read(card.state, forPrediction: true),
      past: past,
      recent: recent,
    ));
  }
  ranked.sort((a, b) {
    final byPeriod = b.recent.compareTo(a.recent);
    if (byPeriod != 0) return byPeriod;
    final byLifetime = b.past.compareTo(a.past);
    if (byLifetime != 0) return byLifetime;
    final byDifficulty = (b.state?.difficulty ?? 0).compareTo(
      a.state?.difficulty ?? 0,
    );
    return byDifficulty != 0 ? byDifficulty : a.card.id.compareTo(b.card.id);
  });

  final parser = CardSyntaxParser();
  return StudyReviewReport(
    period: period,
    periodStart: start,
    periodEnd: end,
    deckName: deckName,
    totalReviews: current.reviews,
    previousTotalReviews: previous.reviews,
    practiceCount: current.practice,
    previousPracticeCount: previous.practice,
    newCardsLearned: current.newCards.length,
    previousNewCardsLearned: previous.newCards.length,
    activeDays: current.days.length,
    previousActiveDays: previous.days.length,
    passRate: current.passRate,
    previousPassRate: previous.passRate,
    totalStudyMs: current.elapsed,
    previousTotalStudyMs: previous.elapsed,
    hourlyBreakdown: hourly,
    bestHour: usedHours.firstOrNull,
    topStubbornCards: [
      for (final entry in ranked.take(5))
        StubbornCardEntry(
          cardId: entry.card.id,
          deckId: entry.card.deckId,
          deckName: names[entry.card.deckId] ?? '未知牌组',
          preview: _cardExcerpt(parser.parse(entry.card.source).questionText),
          lapses: entry.past,
          difficulty: entry.state?.difficulty,
          retention: memory.retention(entry.card, entry.state),
          periodLapses: entry.recent,
        ),
    ],
  );
}

String _oneLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

String _cardExcerpt(String text) {
  final line = _oneLine(text);
  if (line.isEmpty) return '未填写题面';
  final runes = line.runes.take(81).toList();
  return runes.length <= 80 ? line : '${String.fromCharCodes(runes.take(80))}…';
}

String _escapeReportText(String value) => _oneLine(value).replaceAllMapped(
  RegExp(r'[\\`*_{}\[\]<>()#+.!|~&$=-]'),
  (match) => '\\${match[0]}',
);

String formatStudyReportMarkdown(StudyReviewReport report) {
  final output = StringBuffer()
    ..writeln('# 学习${report.period.label}')
    ..writeln()
    ..writeln('${report.dateRange} · ${_escapeReportText(report.deckName)}')
    ..writeln()
    ..writeln('| 核心指标 | 本期 | 上期 | 环比 |')
    ..writeln('| --- | ---: | ---: | ---: |');
  for (final metric in report.metrics) {
    output.writeln(
      '| ${metric.label} | ${metric.current} | ${metric.previous} | ${metric.change} |',
    );
  }
  output
    ..writeln()
    ..writeln('## 高效学习时段')
    ..writeln();
  final best = report.bestHour;
  output.writeln(
    best == null
        ? '本期暂无正式复习记录。'
        : '${best.timeLabel} · 复习 ${best.reviewCount} 次 · '
              '正确率 ${_reportPercent(best.passRate)}'
              '${best.reviewCount < 3 ? ' · 样本较少，显示复习最集中的时段' : ''}',
  );
  output
    ..writeln()
    ..writeln('## 顽固难卡')
    ..writeln();
  if (report.topStubbornCards.isEmpty) {
    output.writeln('暂无需要集中巩固的难卡。');
  }
  var index = 0;
  for (final card in report.topStubbornCards) {
    output.writeln(
      '${++index}. ${_escapeReportText(card.preview)}'
      '（${_escapeReportText(card.deckName)}，本期忘记 ${card.periodLapses} 次，'
      '累计 ${card.lapses} 次）',
    );
  }
  output
    ..writeln()
    ..writeln('## 复盘建议')
    ..writeln()
    ..writeln(report.suggestion);
  return output.toString();
}

const _durabilityDays = [10, 30, 60, 90];

int _findBucketIndex(List<LearningBucket> buckets, int stampMs) {
  var lo = 0;
  var hi = buckets.length - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    final b = buckets[mid];
    if (stampMs < b.start.millisecondsSinceEpoch) {
      hi = mid - 1;
    } else if (stampMs >= b.end.millisecondsSinceEpoch) {
      lo = mid + 1;
    } else {
      return mid;
    }
  }
  return -1;
}

typedef _RetentionCardLite = ({
  String deckId,
  DateTime? firstLearned,
  DateTime? lastReview,
  String? state,
  double? stability,
});

_RetentionCardLite _parseRetentionCard(Map<String, dynamic> row) {
  if (row.containsKey('card_payload')) {
    final card = StudyCard.fromJson(decodeObject(row['card_payload']));
    return (
      deckId: row['deck_id'] as String,
      firstLearned: card.firstLearned,
      lastReview: card.lastReview,
      state: card.state,
      stability: null,
    );
  }
  final firstMs = row['first_learned'] as int?;
  final lastRaw = row['last_review'] as String?;
  final stab = (row['stability'] as num?)?.toDouble();
  return (
    deckId: row['deck_id'] as String,
    firstLearned: firstMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(firstMs),
    lastReview: lastRaw == null ? null : DateTime.tryParse(lastRaw),
    state: row['state'] as String?,
    stability: stab != null && stab.isFinite && stab > 0 ? stab : null,
  );
}

typedef _LearningCardLite = ({
  String id,
  String deckId,
  String plan,
  int? dueMs,
  int enrolledMs,
  int? lastReviewMs,
  String? lastReviewRaw,
  String? state,
  double? stability,
});

_LearningCardLite _parseLearningCard(Map<String, dynamic> row, int fallbackMs) {
  if (row.containsKey('card_payload')) {
    final card = StudyCard.fromJson(decodeObject(row['card_payload']));
    return (
      id: card.id,
      deckId: row['deck_id'] as String,
      plan: card.plan,
      dueMs: card.dueAt?.millisecondsSinceEpoch,
      enrolledMs: (card.enrolledAt ?? card.createdAt).millisecondsSinceEpoch,
      lastReviewMs: card.lastReview?.millisecondsSinceEpoch,
      lastReviewRaw: null,
      state: card.state,
      stability: null,
    );
  }
  final dueMs = row['due_at'] as int?;
  final enrolledMs = row['enrolled_at'] as int?;
  final createdRaw = enrolledMs == null ? row['created_at'] as String? : null;
  final awaiting = row['awaiting_review'] == 1;
  final rawStab = awaiting ? null : (row['stability'] as num?)?.toDouble();
  return (
    id: row['id'] as String,
    deckId: row['deck_id'] as String,
    plan: row['plan'] as String,
    dueMs: dueMs,
    enrolledMs:
        enrolledMs ??
        (createdRaw != null
            ? DateTime.parse(createdRaw).millisecondsSinceEpoch
            : fallbackMs),
    lastReviewMs: null,
    lastReviewRaw: row['last_review'] as String?,
    state: row['state'] as String?,
    stability: rawStab != null && rawStab.isFinite && rawStab > 0
        ? rawStab
        : null,
  );
}

// 只接收查询结果，不捕获 AppStore 或数据库连接，便于交给原生后台 isolate。
Map<String, dynamic> calculateRetention(RetentionInput input) {
  final models = <String, Fsrs6Prepared>{
    for (final row in input.decks)
      row['id'] as String: algorithmForDeck(
        DeckData.fromJson(decodeObject(row['payload'])),
      ).prepare(),
  };
  final parsedCards = [for (final row in input.cards) _parseRetentionCard(row)];
  final now = input.now;
  final today = studyDate(now, input.dayStartHour);
  var days = input.days;
  if (days == 0) {
    var first = today;
    for (final row in input.reviews) {
      final date = studyDate(
        DateTime.fromMillisecondsSinceEpoch(row['reviewed_at'] as int),
        input.dayStartHour,
      );
      if (date.isBefore(first)) first = date;
    }
    for (final card in parsedCards) {
      final stamp = card.firstLearned ?? card.lastReview;
      if (stamp == null) continue;
      final date = studyDate(stamp, input.dayStartHour);
      if (date.isBefore(first)) first = date;
    }
    days = DateTime.utc(
      today.year,
      today.month,
      today.day,
    ).difference(DateTime.utc(first.year, first.month, first.day)).inDays;
  }
  final dayList = List<int>.generate(days + 1, (i) => i);
  // 长跨度均匀绘制 121 个预测点，避免大牌组按「卡片数 × 历史天数」重复求值。
  // 实际评分仍逐条计入每天的观测，首尾预测点保留完整跨度。
  final curveDays = days <= 120
      ? dayList
      : List<int>.generate(121, (i) => (i * days / 120).round());
  final dates = [
    for (final d in dayList)
      DateTime(today.year, today.month, today.day - days + d),
  ];
  final counts = List.filled(days + 1, 0);
  final remembered = List.filled(days + 1, 0);
  final indices = {for (var i = 0; i < dates.length; i++) dayKey(dates[i]): i};
  final reviews = input.reviews;
  for (final row in reviews) {
    if (row['is_review'] != 1) continue;
    final date = studyDate(
      DateTime.fromMillisecondsSinceEpoch(row['reviewed_at'] as int),
      input.dayStartHour,
    );
    final i = indices[dayKey(date)];
    if (i == null) continue;
    counts[i]++;
    if (_isFullRecall(row['grade'])) remembered[i]++;
  }
  final actual = <double?>[
    for (final i in dayList)
      counts[i] == 0 ? null : remembered[i] / counts[i] * 100,
  ];

  // 只用本模型计算出的状态做预测，旧排期继续用于实际到期统计。
  final forecast = List<double>.filled(curveDays.length, 0);
  final learningCurve = List<double>.filled(curveDays.length, 0);
  var modeledCards = 0;
  final defaultModel = const Fsrs6().prepare();
  for (final c in parsedCards) {
    final stability =
        c.stability ??
        MemoryState.read(c.state, forPrediction: true)?.stability;
    if (stability == null || c.lastReview == null) continue;
    final model = models[c.deckId] ?? defaultModel;
    final elapsed = math.max(
      0.0,
      now.difference(c.lastReview!).inMilliseconds /
          Duration.millisecondsPerDay,
    );
    for (var i = 0; i < curveDays.length; i++) {
      final d = curveDays[i];
      forecast[i] += model.forgettingCurve(elapsed + d, stability) * 100;
      learningCurve[i] += model.forgettingCurve(d.toDouble(), stability) * 100;
    }
    modeledCards++;
  }

  return {
    'actual': actual,
    'counts': counts,
    'dates': dates,
    'forecast': <double?>[
      for (final value in forecast)
        modeledCards == 0 ? null : value / modeledCards,
    ],
    'modeledCards': modeledCards,
    'learningCurve': <double?>[
      for (final value in learningCurve)
        modeledCards == 0 ? null : value / modeledCards,
    ],
    'days': curveDays,
  };
}

typedef _FormalReviewLite = ({
  int timeMs,
  double? scheduledInterval,
  String? stateAfter,
});

List<LearningBucket> calculateLearning(LearningInput input) {
  final models = <String, Fsrs6Prepared>{
    for (final row in input.decks)
      row['id'] as String: algorithmForDeck(
        DeckData.fromJson(decodeObject(row['payload'])),
      ).prepare(),
  };
  final now = input.now;
  final nowMs = now.millisecondsSinceEpoch;
  final dayStartHour = input.dayStartHour;
  final period = input.period;
  final past = switch (period) {
    StatisticsPeriod.day => 14,
    StatisticsPeriod.week => 8,
    StatisticsPeriod.month => 5,
  };
  final future = switch (period) {
    StatisticsPeriod.day => 15,
    StatisticsPeriod.week => 8,
    StatisticsPeriod.month => 5,
  };
  final buckets = [
    for (var i = -past; i <= future; i++)
      LearningBucket(
        period.start(now, i, dayStartHour),
        period.start(now, i + 1, dayStartHour),
      ),
  ];
  final bucketStartsMs = [
    for (final b in buckets) b.start.millisecondsSinceEpoch,
  ];
  final bucketEndsMs = [for (final b in buckets) b.end.millisecondsSinceEpoch];
  final reviews = input.reviews;
  final formal = <String, List<_FormalReviewLite>>{};
  // reviews 按 reviewed_at 升序排列，使用单调指针均摊 O(1) 定位分组桶。
  var bucketCursor = 0;
  for (final row in reviews) {
    final stampMs = row['reviewed_at'] as int;
    final kind = row['kind'];
    if (kind == 'formal') {
      double? scheduled;
      String? stateAfter;
      if (row.containsKey('payload')) {
        final log = decodeObject(row['payload']);
        scheduled = (log['scheduled_interval_days'] as num?)?.toDouble();
        stateAfter = log['sr_state_after'] as String?;
      } else {
        scheduled = (row['scheduled_interval_days'] as num?)?.toDouble();
        stateAfter = row['sr_state_after'] as String?;
      }
      formal.putIfAbsent(row['card_id'] as String, () => []).add((
        timeMs: stampMs,
        scheduledInterval: scheduled,
        stateAfter: stateAfter,
      ));
    }
    while (bucketCursor < buckets.length &&
        stampMs >= bucketEndsMs[bucketCursor]) {
      bucketCursor++;
    }
    final int bIndex;
    if (bucketCursor < buckets.length &&
        stampMs >= bucketStartsMs[bucketCursor]) {
      bIndex = bucketCursor;
    } else if (bucketCursor > 0 && stampMs < bucketStartsMs[bucketCursor]) {
      // 兼容外部手动构造的无序输入。
      bIndex = _findBucketIndex(buckets, stampMs);
    } else {
      bIndex = -1;
    }
    if (bIndex < 0) continue;
    final bucket = buckets[bIndex];
    bucket.elapsedMs += row['elapsed_ms'] as int;
    if (kind != 'formal') continue;
    final gradeIdx = (row['grade'] as int? ?? 0) - 1;
    if (gradeIdx >= 0 && gradeIdx < bucket.grades.length) {
      bucket.grades[gradeIdx]++;
    }
    if (row['is_review'] != 1) {
      bucket.newCards++;
    } else {
      bucket.reviewCards++;
    }
  }
  for (final row in input.practice) {
    final bIndex = _findBucketIndex(buckets, row['studied_at'] as int);
    if (bIndex < 0) continue;
    buckets[bIndex].elapsedMs += row['elapsed_ms'] as int;
  }
  final todayAnchorMs = StatisticsPeriod.day
      .start(now, 0, dayStartHour)
      .millisecondsSinceEpoch;
  final defaultModel = const Fsrs6().prepare();
  // 预计算历史/当前桶上界，跳过未来桶的无意义循环判断。
  var maxHistoryBucket = -1;
  var currentBucketIdx = -1;
  for (var bi = 0; bi < buckets.length; bi++) {
    if (bucketStartsMs[bi] <= nowMs) {
      maxHistoryBucket = bi;
      if (nowMs < bucketEndsMs[bi]) currentBucketIdx = bi;
    }
  }
  final firstBucketStart = bucketStartsMs.first;
  final lastBucketEnd = bucketEndsMs.last;
  for (final row in input.cards) {
    final card = _parseLearningCard(row, nowMs);
    final dueMs = card.dueMs;
    if (card.plan == 'active' && dueMs != null) {
      final clampedDueMs = dueMs < todayAnchorMs ? todayAnchorMs : dueMs;
      if (clampedDueMs >= firstBucketStart && clampedDueMs < lastBucketEnd) {
        final dueBi = _findBucketIndex(buckets, clampedDueMs);
        if (dueBi >= 0) buckets[dueBi].pending++;
      }
    }
    final enrolledMs = card.enrolledMs;
    if (maxHistoryBucket < 0 || enrolledMs >= bucketEndsMs[maxHistoryBucket]) {
      continue;
    }
    final model = models[card.deckId] ?? defaultModel;
    final history = formal[card.id] ?? const <_FormalReviewLite>[];
    var historyIndex = 0;
    _FormalReviewLite? log;
    // 优先使用 SQLite 标量 stability，仅旧结构输入时惰性解析一次 card.state JSON。
    double? cardStability = card.stability;
    var cardStateChecked = cardStability != null || card.state == null;
    double? readCardStability() {
      if (!cardStateChecked) {
        cardStateChecked = true;
        cardStability = MemoryState.read(
          card.state,
          forPrediction: true,
        )?.stability;
      }
      return cardStability;
    }

    int? parsedLastReviewMs = card.lastReviewMs;
    var lastReviewParsed =
        parsedLastReviewMs != null || card.lastReviewRaw == null;
    int? readLastReviewMs() {
      if (!lastReviewParsed) {
        lastReviewParsed = true;
        parsedLastReviewMs = DateTime.tryParse(card.lastReviewRaw!)
            ?.millisecondsSinceEpoch;
      }
      return parsedLastReviewMs;
    }

    _FormalReviewLite? cachedLog;
    double? cachedLogInterval;
    var cachedLogValid = false;

    for (var bi = 0; bi <= maxHistoryBucket; bi++) {
      final bEndMs = bucketEndsMs[bi];
      if (enrolledMs >= bEndMs) continue;
      final b = buckets[bi];
      b.enrolled++;
      // 当前分组采用最新记忆状态，历史分组保留当时正式评分的排期间隔。
      final current = bi == currentBucketIdx;
      while (historyIndex < history.length &&
          history[historyIndex].timeMs < bEndMs) {
        log = history[historyIndex++];
      }
      double? interval;
      final currentStab = current ? readCardStability() : null;
      if (currentStab != null) {
        interval = model.nextInterval(currentStab).toDouble();
      } else if (log != null && log.scheduledInterval != null) {
        interval = log.scheduledInterval;
      } else if (log != null && log.stateAfter != null) {
        if (!cachedLogValid || !identical(cachedLog, log)) {
          cachedLog = log;
          cachedLogValid = true;
          final state = MemoryState.read(log.stateAfter, forPrediction: true);
          cachedLogInterval = state == null
              ? null
              : model.nextInterval(state.stability).toDouble();
        }
        interval = cachedLogInterval;
      } else {
        final lastMs = readLastReviewMs();
        if (lastMs != null && lastMs < bEndMs) {
          final stab = readCardStability();
          if (stab != null) {
            interval = model.nextInterval(stab).toDouble();
          }
        }
      }
      if (interval != null) {
        if (interval >= _durabilityDays[0]) b.durability[0]++;
        if (interval >= _durabilityDays[1]) b.durability[1]++;
        if (interval >= _durabilityDays[2]) b.durability[2]++;
        if (interval >= _durabilityDays[3]) b.durability[3]++;
      }
    }
  }
  return buckets;
}

typedef AdvancedStatsInput = ({
  DateTime now,
  int dayStartHour,
  StatisticsRows cards,
  StatisticsRows reviews,
  StatisticsRows practice,
});

/// 计算全年热力图、卡片成熟度、FSRS D/S 分布、24 小时时段准确率与耗时分布。
AdvancedStatistics calculateAdvancedStatistics(AdvancedStatsInput input) {
  final today = studyDate(input.now, input.dayStartHour);
  final heatmapStart = DateTime(today.year, today.month, today.day - 364);
  final heatmap = <String, ({int count, int elapsedMs})>{};

  final hourlyCount = List<int>.filled(24, 0);
  final hourlyRecalled = List<int>.filled(24, 0);
  final elapsedCounts = List<int>.filled(5, 0);
  var elapsedSumMs = 0;
  var elapsedSamples = 0;

  void addHeatmapDay(DateTime stamp, int elapsedMs) {
    final d = studyDate(stamp, input.dayStartHour);
    if (d.isBefore(heatmapStart) || d.isAfter(today)) return;
    final key = dayKey(d);
    final prev = heatmap[key];
    heatmap[key] = (
      count: (prev?.count ?? 0) + 1,
      elapsedMs: (prev?.elapsedMs ?? 0) + math.max(0, elapsedMs),
    );
  }

  for (final row in input.reviews) {
    final ms = row['reviewed_at'] as int? ?? 0;
    final elapsed = row['elapsed_ms'] as int? ?? 0;
    final grade = row['grade'] as int? ?? 0;
    final kind = row['kind'] as String? ?? 'formal';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    addHeatmapDay(dt, elapsed);

    if (kind == 'formal') {
      final h = dt.hour.clamp(0, 23);
      hourlyCount[h]++;
      if (_isFullRecall(grade)) {
        hourlyRecalled[h]++;
      }
    }

    if (elapsed > 0) {
      final sec = elapsed / 1000.0;
      elapsedSumMs += elapsed;
      elapsedSamples++;
      if (sec < 5) {
        elapsedCounts[0]++;
      } else if (sec < 10) {
        elapsedCounts[1]++;
      } else if (sec < 20) {
        elapsedCounts[2]++;
      } else if (sec < 40) {
        elapsedCounts[3]++;
      } else {
        elapsedCounts[4]++;
      }
    }
  }

  for (final row in input.practice) {
    final ms = row['studied_at'] as int? ?? 0;
    final elapsed = row['elapsed_ms'] as int? ?? 0;
    addHeatmapDay(DateTime.fromMillisecondsSinceEpoch(ms), elapsed);
  }

  var unseen = 0, learning = 0, young = 0, mature = 0, paused = 0, leech = 0;
  final dBins = List<int>.filled(10, 0);
  final sBins = List<int>.filled(6, 0);

  for (final row in input.cards) {
    final String plan;
    final bool hasFirstLearned;
    final String? rawState;
    final bool isLeech;
    if (row.containsKey('payload')) {
      final card = StudyCard.fromJson(decodeObject(row['payload']));
      plan = card.plan;
      hasFirstLearned = card.firstLearned != null;
      rawState = card.state;
      isLeech = card.tags.contains(leechTag);
    } else {
      plan = row['plan'] as String? ?? 'library';
      hasFirstLearned = row['first_learned'] != null;
      rawState = row['state'] as String?;
      isLeech = row['is_leech'] == 1;
    }
    if (isLeech) leech++;
    if (plan == 'paused') {
      paused++;
      continue;
    }
    if (plan == 'library' || plan == 'unseen') {
      unseen++;
      continue;
    }
    final state = MemoryState.read(rawState, forPrediction: true);
    if (!hasFirstLearned || state == null) {
      learning++;
      continue;
    }
    final s = state.stability;
    if (s >= 21.0) {
      mature++;
    } else {
      young++;
    }
    final dIdx = (state.difficulty.round() - 1).clamp(0, 9);
    dBins[dIdx]++;
    if (s < 1.0) {
      sBins[0]++;
    } else if (s < 7.0) {
      sBins[1]++;
    } else if (s < 21.0) {
      sBins[2]++;
    } else if (s < 90.0) {
      sBins[3]++;
    } else if (s < 365.0) {
      sBins[4]++;
    } else {
      sBins[5]++;
    }
  }

  return AdvancedStatistics(
    heatmap: heatmap,
    maturity: MaturityBreakdown(
      unseen: unseen,
      learning: learning,
      young: young,
      mature: mature,
      paused: paused,
      leech: leech,
    ),
    difficultyBins: dBins,
    stabilityBins: [
      (label: '<1天', count: sBins[0]),
      (label: '1–7天', count: sBins[1]),
      (label: '7–21天', count: sBins[2]),
      (label: '21–90天', count: sBins[3]),
      (label: '3–12月', count: sBins[4]),
      (label: '≥1年', count: sBins[5]),
    ],
    hourly: [
      for (var h = 0; h < 24; h++)
        (hour: h, count: hourlyCount[h], recalled: hourlyRecalled[h]),
    ],
    elapsedBins: [
      (label: '0–5s', count: elapsedCounts[0]),
      (label: '5–10s', count: elapsedCounts[1]),
      (label: '10–20s', count: elapsedCounts[2]),
      (label: '20–40s', count: elapsedCounts[3]),
      (label: '40s+', count: elapsedCounts[4]),
    ],
    avgElapsedSeconds: elapsedSamples == 0
        ? 8.0
        : (elapsedSumMs / elapsedSamples / 1000.0).clamp(2.0, 60.0),
  );
}
