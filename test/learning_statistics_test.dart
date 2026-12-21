import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/domain/statistics.dart';

void main() {
  late AppStore store;
  final now = DateTime(2026, 10, 22, 12);
  setUp(() async {
    store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    await store.initialize(legacy: {});
    await store.putDeck(DeckData(id: 'd', name: '统计'));
  });
  tearDown(() async {
    store.dispose();
    await store.db.close();
  });
  Future<void> review(
    String id,
    DateTime at, {
    int grade = 1,
    String kind = 'formal',
    double interval = 1,
    int? scheduled,
  }) =>
      store.db.customStatement('INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)', [
        id,
        'a',
        'd',
        at.millisecondsSinceEpoch,
        grade,
        kind,
        1000,
        jsonEncode({
          'interval_days': interval,
          'scheduled_interval_days': ?scheduled,
        }),
      ]);

  test('日周月按自然周期合并，重学只计用时，未来不伪造评级', () async {
    await review('initial', now, interval: 0);
    await review('review', now, grade: 3);
    await review('practice', now, grade: 1, kind: 'practice');
    await review('week', DateTime(2026, 10, 19, 10), grade: 2);
    await review('previousWeek', DateTime(2026, 10, 18, 10), grade: 4);
    await review('previousMonth', DateTime(2026, 9, 30, 10));
    for (final period in StatisticsPeriod.values) {
      final stats = await store.learningStatistics(period: period, at: now);
      final bucket = stats.singleWhere(
        (b) => !now.isBefore(b.start) && now.isBefore(b.end),
      );
      expect(bucket.grades, switch (period) {
        StatisticsPeriod.day => [1, 0, 1, 0],
        StatisticsPeriod.week => [1, 1, 1, 0],
        StatisticsPeriod.month => [1, 1, 1, 1],
      });
      expect(bucket.newCards, 1);
      expect(bucket.reviewCards, switch (period) {
        StatisticsPeriod.day => 1,
        StatisticsPeriod.week => 2,
        StatisticsPeriod.month => 3,
      });
      expect(bucket.elapsedMs, switch (period) {
        StatisticsPeriod.day => 3000,
        StatisticsPeriod.week => 4000,
        StatisticsPeriod.month => 5000,
      });
      expect(stats.last.grades, [0, 0, 0, 0]);
    }
    expect(
      StatisticsPeriod.month.start(DateTime(2026, 1, 15), -1),
      DateTime(2025, 12),
    );
    expect(
      StatisticsPeriod.week.start(DateTime(2026, 10, 18)),
      DateTime(2026, 10, 12),
    );
  });

  test('持久度使用历史排期间隔，不把当前状态倒灌历史，分档累计包含', () async {
    await store.putCard(
      StudyCard(
        id: 'a',
        deckId: 'd',
        source: 'A',
        plan: 'active',
        enrolledAt: DateTime(2026, 10, 18, 10),
        firstLearned: DateTime(2026, 10, 19, 10),
        lastReview: DateTime(2026, 10, 21, 10),
        dueAt: DateTime(2026, 10, 26, 10),
      ),
    );
    await store.putCard(
      StudyCard(
        id: 'b',
        deckId: 'd',
        source: 'B',
        plan: 'paused',
        enrolledAt: DateTime(2026, 10, 22, 10),
        firstLearned: now,
        lastReview: now,
        state: const MemoryState(difficulty: 5, stability: 20).toJsonString(),
        dueAt: now.add(const Duration(days: 100)),
      ),
    );
    await store.putCard(
      StudyCard(
        id: 'c',
        deckId: 'd',
        source: 'C',
        plan: 'active',
        enrolledAt: now,
      ),
    );
    await review(
      'old',
      DateTime(2026, 10, 19, 10),
      scheduled: 100,
      interval: 0,
    );
    await review('next', DateTime(2026, 10, 21, 10), scheduled: 5);
    await store.putCard(
      StudyCard(
        id: 'unmodeled',
        deckId: 'd',
        source: '缺少可重放历史',
        plan: 'active',
        enrolledAt: DateTime(2026, 10, 18),
        firstLearned: DateTime(2026, 10, 19),
        lastReview: DateTime(2026, 10, 19),
        state: jsonEncode({
          ...const MemoryState(difficulty: 5, stability: 100).toJson(),
          'awaitingReview': true,
        }),
      ),
    );
    final stats = await store.learningStatistics(at: now);
    final old = stats.singleWhere(
      (b) => b.start == store.studyDayStart(DateTime(2026, 10, 19, 10)),
    );
    expect(old.enrolled, 2);
    expect(old.durability, [1, 1, 1, 1]);
    final current = stats.singleWhere(
      (b) => b.start == store.studyDayStart(now),
    );
    expect(current.enrolled, 4);
    expect(current.durability, [1, 1, 0, 0]);
    expect(stats.first.enrolled, 0);
  });

  test('逾期待学计入今天，未来排期保留日期，暂停不计待学', () async {
    for (final entry in [
      ('late', -3, 'active'),
      ('later', 2, 'active'),
      ('paused', 0, 'paused'),
    ]) {
      await store.putCard(
        StudyCard(
          id: entry.$1,
          deckId: 'd',
          source: entry.$1,
          plan: entry.$3,
          dueAt: now.add(Duration(days: entry.$2)),
        ),
      );
    }
    final stats = await store.learningStatistics(at: now);
    expect(
      stats.singleWhere((b) => b.start == store.studyDayStart(now)).pending,
      1,
    );
    expect(
      stats
          .singleWhere(
            (b) => b.start == store.studyDayStart(DateTime(2026, 10, 24, 12)),
          )
          .pending,
      1,
    );
  });

  test('专项练习用时计入对应时间桶 elapsedMs 并按牌组隔离', () async {
    await store.putDeck(DeckData(id: 'other', name: '其他'));
    await store.putCard(StudyCard(id: 'a', deckId: 'd', source: 'A'));
    await store.putCard(StudyCard(id: 'b', deckId: 'other', source: 'B'));
    await store.db.customStatement(
      'INSERT INTO practice_activity(id,studied_at,elapsed_ms,card_id) VALUES (?,?,?,?)',
      ['p1', now.millisecondsSinceEpoch, 2500, 'a'],
    );
    await store.db.customStatement(
      'INSERT INTO practice_activity(id,studied_at,elapsed_ms,card_id) VALUES (?,?,?,?)',
      ['p2', now.millisecondsSinceEpoch, 4000, 'b'],
    );
    await store.db.customStatement(
      'INSERT INTO practice_activity(id,studied_at,elapsed_ms,card_id) VALUES (?,?,?,?)',
      ['p3', now.millisecondsSinceEpoch, 1500, null],
    );
    final all = (await store.learningStatistics(at: now))
        .singleWhere((b) => !now.isBefore(b.start) && now.isBefore(b.end));
    final onlyD = (await store.learningStatistics(
      at: now,
      deckId: 'd',
    )).singleWhere((b) => !now.isBefore(b.start) && now.isBefore(b.end));
    expect(all.elapsedMs, 8000);
    expect(onlyD.elapsedMs, 2500);
  });

  test(
    'learningStatistics、forecast 与 reviewGradeStats 遵循 dayStartHour 日切点',
    () async {
      final dawn = DateTime(2026, 10, 22, 3);
      await store.putCard(
        StudyCard(
          id: 'a',
          deckId: 'd',
          source: 'A',
          plan: 'active',
          dueAt: DateTime(2026, 10, 22, 2, 30),
        ),
      );
      await review('night', DateTime(2026, 10, 22, 2), grade: 1);
      await review('morning', DateTime(2026, 10, 22, 5), grade: 3);

      expect((await store.forecast(at: dawn)).first, 1);
      final dawnBucket = (await store.learningStatistics(at: dawn))
          .singleWhere((b) => !dawn.isBefore(b.start) && dawn.isBefore(b.end));
      expect(dawnBucket.start, DateTime(2026, 10, 21, 4));
      expect(dawnBucket.grades, [1, 0, 0, 0]);

      expect(await store.reviewGradeStats(days: 0, at: dawn), {
        'know': 1,
        'vague': 0,
        'forgot': 0,
        'familiar': 0,
      });
      expect(
        await store.reviewGradeStats(days: 0, at: DateTime(2026, 10, 22, 6)),
        {'know': 0, 'vague': 0, 'forgot': 1, 'familiar': 0},
      );
    },
  );
}
