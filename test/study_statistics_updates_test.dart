import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/content/card_syntax.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/domain/entities.dart';

void main() {
  late AppStore store;
  final now = DateTime(2026, 10, 31, 12);
  setUp(() async {
    store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    await store.initialize(legacy: {});
    for (final id in ['a', 'b', 'c']) {
      await store.putDeck(DeckData(id: id, name: id));
    }
  });
  tearDown(() async {
    store.dispose();
    await store.db.close();
  });

  Future<void> card(String id, String deckId, {DateTime? firstLearned}) =>
      store.putCard(
        StudyCard(
          id: id,
          deckId: deckId,
          source: id,
          plan: 'active',
          state: const MemoryState(difficulty: 5, stability: 10).toJsonString(),
          firstLearned: firstLearned ?? now.subtract(const Duration(days: 2)),
          lastReview: now.subtract(const Duration(days: 1)),
          dueAt: now,
        ),
      );
  Future<void> review(
    String id,
    String cardId,
    DateTime time, {
    int grade = 1,
    String kind = 'formal',
    double interval = 1,
    int elapsed = 1000,
  }) async {
    final owner = (await store.card(cardId))!.deckId;
    await store.db.customStatement(
      'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
      [
        id,
        cardId,
        owner,
        time.millisecondsSinceEpoch,
        grade,
        kind,
        elapsed,
        jsonEncode({'interval_days': interval}),
      ],
    );
  }

  Future<void> practice(
    String id,
    String? cardId,
    DateTime time,
    int elapsed,
  ) => store.db.customStatement(
    'INSERT INTO practice_activity(id,studied_at,elapsed_ms,card_id) VALUES (?,?,?,?)',
    [id, time.millisecondsSinceEpoch, elapsed, cardId],
  );

  test('导入对共享卡和本批条目去重，显式保留重复仍生效', () async {
    await store.putCard(StudyCard(id: 'shared', deckId: 'a', source: '共享题目'));
    await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
      'shared',
      'b',
    ]);
    final result = await store.importEntries('b', [
      const ImportEntry('共享题目'),
      const ImportEntry('新题目'),
      const ImportEntry('新题目'),
    ]);
    expect(result, (added: 1, skipped: 2));
    expect(await store.cardIds(deckId: 'b'), contains('shared'));
    expect((await store.cardIds(deckId: 'b')).length, 2);
    expect(
      await store.importEntries('b', [
        const ImportEntry('共享题目'),
      ], keepDuplicates: true),
      (added: 1, skipped: 0),
    );
    expect((await store.cardIds(deckId: 'b')).length, 3);
  });

  test('分牌组统计包含共享卡，全局不重复，旧专项用时不错误归属', () async {
    await card('shared', 'a');
    await card('private-a', 'a');
    await card('private-b', 'b');
    await card('private-c', 'c');
    await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
      'shared',
      'b',
    ]);
    await review('know', 'shared', now);
    await review('forgot', 'private-a', now, grade: 3);
    await review('familiar', 'private-b', now, grade: 4);
    await review('vague', 'private-c', now, grade: 2);
    await review('relearn', 'shared', now, kind: 'practice');
    await review('import', 'shared', now, kind: 'import', elapsed: 2000);
    await practice('shared-practice', 'shared', now, 3000);
    await practice('private-practice', 'private-a', now, 4000);
    await practice('legacy', null, now, 5000);
    final global = await store.studySummary(at: now);
    final a = await store.studySummary(at: now, deckId: 'a');
    final b = await store.studySummary(at: now, deckId: 'b');
    expect(global['formal'], 4);
    expect(global['practice'], 1);
    expect(global['elapsed'], 17000);
    expect(a['formal'], 2);
    expect(a['elapsed'], 10000);
    expect(b['formal'], 2);
    expect(b['elapsed'], 6000);
    expect(await store.totalStudyTime(), 17000);
    expect(await store.totalStudyTime(deckId: 'b'), 6000);
    final insights = await store.studyInsights(deckId: 'b', at: now);
    expect(insights['samples'], 2);
    expect(insights['retention'], 100.0);
    expect((insights['activity'] as List).single['elapsed'], 6000);
    expect((await store.studyInsights(at: now))['retention'], 50.0);
    final buckets = await store.learningStatistics(at: now, deckId: 'b');
    final today = buckets.singleWhere(
      (b) => !now.isBefore(b.start) && now.isBefore(b.end),
    );
    expect(today.grades, [1, 0, 0, 1]);
    expect(today.reviewCards, 2);
    expect((await store.forecast(at: now, deckId: 'b')).first, 2);
    expect(
      (await store.retentionStats(at: now, deckId: 'b'))['modeledCards'],
      2,
    );
    // 缓存也必须区分筛选范围。
    expect((await store.retentionStats())['modeledCards'], 4);
    expect((await store.retentionStats(deckId: 'b'))['modeledCards'], 2);
    expect((await store.retentionStats(deckId: 'c'))['modeledCards'], 1);
    final cachedAll = await store.learningStatistics();
    final cachedC = await store.learningStatistics(deckId: 'c');
    expect(cachedAll.where((b) => b.enrolled > 0).first.enrolled, 4);
    expect(cachedC.where((b) => b.enrolled > 0).first.enrolled, 1);
  });

  test('真实留存率按复习次数加权，排除首次、重学、专项、导入与未来评分', () async {
    await card('one', 'a');
    await review(
      'initial',
      'one',
      now.subtract(const Duration(days: 2)),
      interval: 0,
    );
    await review('one-know', 'one', now.subtract(const Duration(days: 1)));
    await review('two-know', 'one', now, grade: 4);
    await review('vague', 'one', now, grade: 2);
    await review('forgot', 'one', now, grade: 3);
    await review('relearn', 'one', now, kind: 'practice');
    await review('import', 'one', now, kind: 'import');
    await review('future', 'one', now.add(const Duration(hours: 1)));
    await practice('independent', 'one', now, 5000);
    final insights = await store.studyInsights(at: now);
    expect(insights['samples'], 4);
    expect(insights['retention'], 50.0);
    expect(
      (await store.studyInsights(deckId: 'c', at: now))['retention'],
      isNull,
    );
  });

  test('连续记录按日切合并，今天尚未学习与休息后都保留已有积累', () async {
    await card('one', 'a');
    for (final day in [20, 21, 22]) {
      await review('old-$day', 'one', DateTime(2026, 10, day, 5));
    }
    await review('start', 'one', DateTime(2026, 10, 29, 4));
    await review('same-day', 'one', DateTime(2026, 10, 30, 3));
    await review('next-day', 'one', DateTime(2026, 10, 30, 4));
    await practice('night', 'one', DateTime(2026, 10, 31, 3), 1000);
    await review('future', 'one', DateTime(2026, 11, 3, 5));
    final dawn = await store.studyInsights(at: DateTime(2026, 10, 31, 3, 30));
    expect(dawn['currentStreak'], 2);
    expect(dawn['longestStreak'], 3);
    expect(dawn['totalDays'], 5);
    expect(dawn['lastDay'], '2026-10-30');
    final beforeStudy = await store.studyInsights(
      at: DateTime(2026, 10, 31, 5),
    );
    expect(beforeStudy['currentStreak'], 2);
    final rested = await store.studyInsights(at: DateTime(2026, 11, 2, 12));
    expect(rested['currentStreak'], 0);
    expect(rested['latestStreak'], 2);
    expect(rested['longestStreak'], 3);
    expect(rested['totalDays'], 5);
    store.preferences.dayStartHour = 6;
    final shifted = await store.studyInsights(at: DateTime(2026, 10, 31, 5));
    expect(shifted['currentStreak'], 3);
    expect(shifted['lastDay'], '2026-10-30');
  });

  test('凌晨的实际留存分组与查询起点使用同一日切', () async {
    await card('one', 'a');
    await review('outside', 'one', DateTime(2026, 10, 29, 3));
    await review('previous', 'one', DateTime(2026, 10, 30, 3));
    await review('boundary', 'one', DateTime(2026, 10, 30, 4), grade: 3);
    await review('night', 'one', DateTime(2026, 10, 31, 2));
    final stats = await store.retentionStats(
      days: 1,
      at: DateTime(2026, 10, 31, 3),
    );
    expect(stats['dates'], [DateTime(2026, 10, 29), DateTime(2026, 10, 30)]);
    expect(stats['counts'], [1, 2]);
    expect(stats['actual'], [100.0, 50.0]);
  });

  test('7天、90天及全部预测保留首尾跨度，长历史采样不丢实际评分', () async {
    final first = now.subtract(const Duration(days: 1000));
    await card('one', 'a', firstLearned: first);
    await review('old', 'one', now.subtract(const Duration(days: 500)));
    await review('recent', 'one', now);
    for (final days in [7, 90]) {
      final stats = await store.retentionStats(days: days, at: now);
      expect((stats['days'] as List).length, days + 1);
      expect((stats['days'] as List).last, days);
      expect((stats['counts'] as List<int>).reduce((a, b) => a + b), 1);
    }
    final all = await store.retentionStats(days: 0, at: now);
    final offsets = all['days'] as List<int>;
    expect(offsets.length, 121);
    expect(offsets.first, 0);
    expect(offsets.last, 1000);
    expect((all['counts'] as List<int>).reduce((a, b) => a + b), 2);
    expect((all['learningCurve'] as List).length, offsets.length);
    expect((all['forecast'] as List).length, offsets.length);
    expect(
      (all['learningCurve'] as List).last,
      lessThan((all['learningCurve'] as List).first as num),
    );
  });
}
