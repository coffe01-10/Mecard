import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/domain/entities.dart';

void main() {
  late AppStore store;
  final now = DateTime(2026, 10, 22, 12);
  setUp(() async {
    store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    await store.initialize(legacy: {});
    await store.putDeck(DeckData(id: 'd', name: '测试'));
  });
  tearDown(() async {
    store.dispose();
    await store.db.close();
  });

  test('空白历史与未学卡片不产生虚假的零值或默认预测', () async {
    await store.putCard(
      StudyCard(id: 'new', deckId: 'd', source: '新卡', plan: 'active'),
    );
    final stats = await store.retentionStats(at: now);
    expect(stats['actual'], everyElement(isNull));
    expect(stats['forecast'], everyElement(isNull));
    expect(stats['counts'], everyElement(0));
    expect(stats['modeledCards'], 0);
  });

  test('无记录留空，真实忘记保留零值，首次学习和当日重学不混入', () async {
    Future<void> review(
      String id,
      DateTime date,
      int grade, {
      String kind = 'formal',
      double interval = 1,
    }) async {
      await store.db.customStatement(
        'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
        [
          id,
          'a',
          'd',
          date.millisecondsSinceEpoch,
          grade,
          kind,
          1000,
          jsonEncode({'interval_days': interval}),
        ],
      );
    }

    await review('initial', DateTime(2026, 10, 19, 10), 1, interval: 0);
    await review('forgot', DateTime(2026, 10, 20, 10), 3);
    await review('know', now, 1);
    await review('vague', now, 2);
    await review('relearn', now, 1, kind: 'practice');
    await review('future', now.add(const Duration(hours: 1)), 1);
    final stats = await store.retentionStats(days: 3, at: now);
    expect(stats['actual'], [null, 0.0, null, 50.0]);
    expect(stats['counts'], [0, 1, 0, 2]);
    expect(stats['dates'], [
      for (var d = 19; d <= 22; d++) DateTime(2026, 10, d),
    ]);
  });

  test('正式复习间隔为零时仍计入留存和复习次数', () async {
    await store.putCard(
      StudyCard(
        id: 'a',
        deckId: 'd',
        source: 'A',
        plan: 'active',
        firstLearned: now,
      ),
    );
    Future<void> record(String id, DateTime at, Map<String, dynamic> log) =>
        store.db.customStatement(
          'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
          [
            id,
            'a',
            'd',
            at.millisecondsSinceEpoch,
            1,
            'formal',
            1000,
            jsonEncode(log),
          ],
        );
    await record('initial', now, {'stage': 'new', 'interval_days': 0});
    await record('legacy', now.subtract(const Duration(minutes: 1)), {
      'interval_days': 0,
    });
    await store.db.customStatement(
      'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
      [
        'review',
        'a',
        'd',
        now.millisecondsSinceEpoch,
        1,
        'formal',
        1000,
        jsonEncode({'stage': 'review', 'interval_days': 0}),
      ],
    );
    expect((await store.retentionStats(at: now))['counts'].last, 2);
    expect((await store.studyInsights(at: now))['samples'], 2);
    final today = (await store.learningStatistics(at: now))
        .singleWhere((b) => !now.isBefore(b.start) && now.isBefore(b.end));
    expect(today.newCards, 1);
    expect(today.reviewCards, 2);
    final load = await store.learningLoad(days: 1, at: now);
    expect(load.dailyNew, 1);
    expect(load.dailyReview, 2);
  });

  test('预测使用当前状态，并跳过旧状态和未加入的卡片', () async {
    final params = [...kFsrs6DefaultParams]..[20] = .3;
    await store.putDeck(DeckData(id: 'd', name: '自定义参数', params: params));

    Future<void> card(
      String id,
      double stability,
      int elapsed, {
      String plan = 'active',
      int version = fsrs6Version,
    }) => store.putCard(
      StudyCard(
        id: id,
        deckId: 'd',
        source: id,
        plan: plan,
        state: jsonEncode({
          'difficulty': 5,
          'stability': stability,
          'version': version,
        }),
        lastReview: now.subtract(Duration(days: elapsed)),
      ),
    );
    await card('a', 2, 1);
    await card('b', 8, 3);
    await card('legacy', 100, 4, version: 22);
    await card('library', 100, 0, plan: 'library');

    final stats = await store.retentionStats(days: 14, at: now);
    final values = (stats['forecast'] as List).cast<double>();
    final model = Fsrs6(params);
    expect(stats['modeledCards'], 2);
    for (var d = 0; d <= 14; d++) {
      final expected =
          (model.forgettingCurve(1.0 + d, 2) +
              model.forgettingCurve(3.0 + d, 8)) *
          50;
      expect(values[d], closeTo(expected, 1e-8));
      if (d > 0) expect(values[d], lessThan(values[d - 1]));
    }
    final learning = (stats['learningCurve'] as List).cast<double>();
    expect(learning.first, closeTo(100, 1e-8));
    expect(
      learning[1],
      closeTo(
        (model.forgettingCurve(1, 2) + model.forgettingCurve(1, 8)) * 50,
        1e-8,
      ),
    );
  });
}
