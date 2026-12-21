import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/statistics_compute.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/ui/app.dart';
import 'package:mecard/ui/glass/adaptive_controls.dart';

import 'support/ui_test_harness.dart';

final _decks = [
  DeckData(id: 'a', name: '统计学'),
  DeckData(
    id: 'b',
    name: '高等数学',
    params: [...kFsrs6DefaultParams.take(20), .4],
  ),
];

StudyCard _card(
  String id,
  DateTime now, {
  String deckId = 'a',
  String? source,
  String chapter = '',
  List<String> tags = const [],
  double difficulty = 5,
  double stability = 2,
  bool learned = true,
  String plan = 'active',
}) => StudyCard(
  id: id,
  deckId: deckId,
  source: source ?? '题面 $id',
  chapter: chapter,
  tags: tags,
  plan: plan,
  state: learned
      ? MemoryState(difficulty: difficulty, stability: stability).toJsonString()
      : null,
  firstLearned: learned ? now.subtract(const Duration(days: 30)) : null,
  lastReview: learned ? now.subtract(const Duration(days: 10)) : null,
  dueAt: learned ? now.add(const Duration(days: 2)) : null,
  createdAt: now.subtract(const Duration(days: 30)),
);

Map<String, dynamic> _review(
  String id,
  DateTime at, {
  int grade = 1,
  String kind = 'formal',
  bool isReview = true,
}) => {
  'card_id': id,
  'reviewed_at': at.millisecondsSinceEpoch,
  'grade': grade,
  'kind': kind,
  'is_review': isReview ? 1 : 0,
  'elapsed_ms': 1000,
};

Map<String, dynamic> _practice(DateTime at, int elapsedMs) => {
  'studied_at': at.millisecondsSinceEpoch,
  'elapsed_ms': elapsedMs,
};

void main() {
  test('薄弱知识点按标签与章节聚合，保留按牌组的预测参数与练习顺序', () {
    final now = DateTime(2026, 12, 9, 20);
    final past = now.subtract(const Duration(days: 1));
    final cards = [
      _card(
        'weak',
        now,
        chapter: '估计',
        tags: ['区间', ' 区间 ', ''],
        difficulty: 9,
      ),
      _card('steady', now, chapter: '检验', tags: ['检验'], stability: 80),
      _card('new', now, chapter: '估计', tags: ['区间'], learned: false),
      _card('unseen', now, tags: ['未学'], learned: false),
      _card('paused', now, chapter: '估计', tags: ['区间'], plan: 'paused'),
      _card('another', now, deckId: 'b', chapter: '估计', tags: ['区间']),
    ];
    final rows = [
      for (var i = 0; i < 4; i++) _review('weak', past, grade: 3),
      _review('weak', past),
      _review('weak', past, grade: 3, isReview: false),
      _review('weak', past, grade: 3, kind: 'practice'),
      _review('weak', now.add(const Duration(hours: 1)), grade: 3),
      _review('paused', past, grade: 3),
      _review('deleted', past, grade: 3),
      _review('steady', past),
      _review('another', past, grade: 2),
    ];
    List<WeakTopicStat> compute(
      WeakTopicDimension dimension, {
      String? deckId,
      int minCards = 1,
    }) => computeWeakTopics(
      now: now,
      cards: cards,
      decks: _decks,
      reviewRows: rows,
      dimension: dimension,
      deckId: deckId,
      minCards: minCards,
    );

    final tags = compute(WeakTopicDimension.tag);
    expect(tags.map((topic) => topic.name), ['区间', '检验', '未学']);
    final weak = tags.first;
    expect(weak.cardCount, 3);
    expect(weak.learnedCount, 2);
    expect(weak.leechCount, 1);
    expect(weak.averageDifficulty, 7);
    expect(weak.lapseRate, closeTo(4 / 6, .0001));
    expect(
      weak.averageRetention,
      closeTo(
        (algorithmForDeck(_decks.first).forgettingCurve(10, 2) +
                algorithmForDeck(_decks.last).forgettingCurve(10, 2)) /
            2,
        .0001,
      ),
    );
    expect(weak.cardIds, ['weak', 'another', 'new']);
    expect(tags.last.weaknessScore, 0);
    expect(tags.last.averageRetention, isNull);
    final chapter = compute(
      WeakTopicDimension.chapter,
      deckId: 'a',
      minCards: 2,
    ).single;
    expect(chapter.name, '估计');
    expect(chapter.cardIds, ['weak', 'new']);
    expect(chapter.learnedCount, 1);
    expect(chapter.lapseRate, .8);
  });

  test('周报与月报按日切计算环比、最佳时段及难卡排行', () {
    final now = DateTime(2026, 12, 9, 3, 30);
    final cards = [
      _card('a', now, source: '估计量的方差 <题面>'),
      _card('b', now),
      _card('c', now, difficulty: 9),
      _card('d', now, difficulty: 8),
      _card('e', now, difficulty: 7),
      _card('f', now, difficulty: 6),
    ];
    final morning = DateTime(2026, 12, 3, 9);
    final evening = DateTime(2026, 12, 3, 20);
    final rows = [
      _review('b', DateTime(2026, 10, 11), grade: 3),
      _review('b', DateTime(2026, 10, 12), grade: 2),
      _review('b', DateTime(2026, 11, 10), grade: 3),
      _review('a', DateTime(2026, 11, 25, 3, 59), grade: 3),
      _review('old-new', DateTime(2026, 11, 25, 4), isReview: false),
      _review('a', DateTime(2026, 11, 25, 5), grade: 2),
      _review('a', DateTime(2026, 12, 2, 3, 59), grade: 3),
      _review('new', DateTime(2026, 12, 2, 4), grade: 3, isReview: false),
      _review('new', DateTime(2026, 12, 2, 5), isReview: false),
      for (final id in ['a', 'a', 'b', 'c', 'd', 'e', 'f'])
        _review(id, morning, grade: 3),
      _review('a', morning),
      for (final grade in [1, 2, 4]) _review('a', evening, grade: grade),
      for (var i = 0; i < 2; i++) _review('a', DateTime(2026, 12, 3, 22)),
      _review('a', DateTime(2026, 12, 5, 5), kind: 'practice', grade: 3),
      _review('a', DateTime(2026, 12, 6), kind: 'import', grade: 3),
      _review('a', DateTime(2026, 12, 9, 3, 31), grade: 3),
    ];
    final practice = [
      _practice(DateTime(2026, 12, 2, 3, 59), 4000),
      _practice(DateTime(2026, 12, 2, 4), 2000),
      _practice(now, 3000),
      _practice(DateTime(2026, 12, 9, 4), 7000),
    ];
    StudyReviewReport compute(StudyReportPeriod period) => computeStudyReport(
      now: now,
      dayStartHour: 4,
      period: period,
      cards: cards,
      decks: _decks,
      reviewRows: rows,
      practiceRows: practice,
      deckName: '统计学',
    );

    final week = compute(StudyReportPeriod.weekly);
    expect(week.periodStart, DateTime(2026, 12, 2, 4));
    expect(week.periodEnd, DateTime(2026, 12, 9, 4));
    expect(week.dateRange, '2026-12-02 至 2026-12-08');
    expect([week.totalReviews, week.previousTotalReviews], [13, 2]);
    expect([week.practiceCount, week.previousPracticeCount], [2, 1]);
    expect([week.newCardsLearned, week.previousNewCardsLearned], [1, 1]);
    expect([week.activeDays, week.previousActiveDays], [4, 2]);
    expect([week.totalStudyMs, week.previousTotalStudyMs], [21000, 7000]);
    expect(week.passRate, closeTo(5 / 13, .0001));
    expect(week.previousPassRate, 0);
    expect(week.hourlyBreakdown, hasLength(24));
    expect(week.hourlyBreakdown[9].reviewCount, 8);
    expect(week.hourlyBreakdown[20].passRate, closeTo(2 / 3, .0001));
    expect(week.bestHour?.hour, 20);
    expect(week.bestHour?.totalDurationMs, 3000);
    expect(week.topStubbornCards.map((card) => card.cardId), [
      'a',
      'b',
      'c',
      'd',
      'e',
    ]);
    expect(week.topStubbornCards.first.lapses, 4);
    expect(week.topStubbornCards.first.periodLapses, 2);

    final month = compute(StudyReportPeriod.monthly);
    expect(month.periodStart, DateTime(2026, 11, 9, 4));
    expect([month.totalReviews, month.previousTotalReviews], [17, 2]);
    expect([month.practiceCount, month.previousPracticeCount], [3, 0]);
    expect([month.newCardsLearned, month.previousNewCardsLearned], [2, 0]);
    expect(month.passRate, closeTo(5 / 17, .0001));
    expect(month.previousPassRate, 0);
    expect(month.bestHour?.hour, 20);
    final markdown = formatStudyReportMarkdown(week);
    expect(markdown, startsWith('# 学习周报\n'));
    expect(markdown, contains('| 正式复习 | 13 次 | 2 次 | ↑ 11 次 |'));
    expect(markdown, contains('| 复习正确率 | 38.5% | 0.0% | ↑ 38.5 个百分点 |'));
    expect(markdown, contains('| 新学卡片 | 1 张 | 1 张 | 持平 |'));
    expect(markdown, contains('20:00–21:00'));
    expect(markdown, contains(r'估计量的方差 \<题面\>'));
    expect(markdown, contains('## 复盘建议'));
    expect(markdown, isNot(contains(RegExp('NaN|null|Infinity'))));
  });

  test('小样本显示复习量最多的时段，空周正确率保持缺测', () {
    final now = DateTime(2026, 12, 9, 23);
    StudyReviewReport compute(StatisticsRows rows) => computeStudyReport(
      now: now,
      dayStartHour: 4,
      period: StudyReportPeriod.weekly,
      cards: [],
      decks: [],
      reviewRows: rows,
      practiceRows: [],
    );
    final small = compute([
      _review('x', DateTime(2026, 12, 9, 8)),
      _review('x', DateTime(2026, 12, 9, 9), grade: 3),
      _review('x', DateTime(2026, 12, 9, 9), grade: 3),
    ]);
    expect(small.bestHour?.hour, 9);
    expect(formatStudyReportMarkdown(small), contains('样本较少'));
    final empty = compute([]);
    expect(empty.bestHour, isNull);
    expect(empty.passRate, isNull);
    expect(empty.topStubbornCards, isEmpty);
    expect(formatStudyReportMarkdown(empty), contains('暂无环比'));
    expect(
      formatStudyReportMarkdown(empty),
      isNot(contains(RegExp('NaN|null|Infinity'))),
    );
  });

  group('统计页诊断与复盘', () {
    final harness = UiStoreHarness();
    late AppStore store;
    Future<void> recordLapses(
      String cardId,
      String deckId,
      DateTime now,
    ) async {
      for (var i = 0; i < 4; i++) {
        await store.db.customStatement(
          'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
          [
            'forget-$cardId-$i',
            cardId,
            deckId,
            now.subtract(Duration(minutes: i + 1)).millisecondsSinceEpoch,
            3,
            'formal',
            860,
            jsonEncode({'stage': 'review'}),
          ],
        );
      }
    }

    setUp(() async {
      store = await harness.openDefault();
      final now = DateTime.now();
      await store.putDeck(_decks.first);
      await store.putCard(
        _card(
          'weak',
          now,
          source: '估计量是什么\n---\n由样本确定的统计量',
          tags: ['抽样估计'],
          chapter: '参数估计',
        ),
      );
      await store.putCard(
        _card(
          'steady',
          now,
          source: '显著性水平是什么',
          tags: ['统计推断'],
          chapter: '假设检验',
        ),
      );
      for (var i = 0; i < 4; i++) {
        await store.db.customStatement(
          'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
          [
            'forget-$i',
            'weak',
            'a',
            now.subtract(Duration(minutes: i + 1)).millisecondsSinceEpoch,
            3,
            'formal',
            860,
            jsonEncode({'stage': 'review'}),
          ],
        );
      }
    });
    tearDown(harness.close);

    test('牌组诊断包含共享卡，保留其原属牌组的记忆模型', () async {
      await store.putDeck(_decks.last);
      final card = (await store.card('weak'))!;
      await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
        card.id,
        _decks.last.id,
      ]);
      final topics = await loadWeakTopics(
        store,
        dimension: WeakTopicDimension.tag,
        deckId: _decks.last.id,
        now: card.lastReview!.add(const Duration(days: 10)),
      );
      expect(topics.single.cardIds, [card.id]);
      expect(
        topics.single.averageRetention,
        closeTo(algorithmForDeck(_decks.first).forgettingCurve(10, 2), .0001),
      );
      expect(topics.single.leechCount, 1);
    });

    Future<void> waitAsyncSettled(WidgetTester tester) async {
      await tester.pump();
      var idleRounds = 0;
      for (var i = 0; i < 80; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        final hasIndeterminateLoading = find
            .byWidgetPredicate(
              (w) =>
                  (w is ProgressIndicator && w.value == null) ||
                  (w is AppProgress && w.indicator.value == null),
            )
            .evaluate()
            .isNotEmpty;
        if (!hasIndeterminateLoading && !tester.binding.hasScheduledFrame) {
          idleRounds++;
          if (idleRounds >= 2) break;
        } else {
          idleRounds = 0;
        }
      }
      await tester.pumpAndSettle();
    }

    Future<void> openStatistics(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(MecardApp(store: store));
      await waitAsyncSettled(tester);
      await tester.tap(find.text('统计').last);
      await waitAsyncSettled(tester);
    }

    Future<List<Map<String, Object?>>> scheduling() async => [
      for (final card in await store.cards(deckId: 'a'))
        {
          'id': card.id,
          'dueAt': card.dueAt?.toIso8601String(),
          'lastReview': card.lastReview?.toIso8601String(),
          'state': card.state,
        },
    ];

    Future<void> select(WidgetTester tester, Finder finder) async {
      await centerInView(tester, finder);
      await tester.tap(finder);
      await waitAsyncSettled(tester);
    }

    testWidgets('诊断随暂停刷新，旧入口不会启动空特训', (tester) async {
      await openStatistics(tester, const Size(430, 850));
      await select(tester, find.text('多维记忆分析'));
      final topic = find.text('抽样估计');
      final train = find.widgetWithText(OutlinedButton, '特训').first;
      await centerInView(tester, train);
      expect(topic, findsOneWidget);

      await store.bulkUpdate(['weak'], {'plan': 'paused'});
      // 下一帧刷新前，旧按钮仍可被点击。
      expect(topic, findsOneWidget);
      await tester.tap(train);
      await tester.pumpAndSettle();

      expect(await store.practiceSession(), isNull);
      expect(find.text('当前范围暂无可特训的卡片。'), findsOneWidget);
      expect(topic, findsNothing);
      expect(find.text('统计推断'), findsOneWidget);
    });

    testWidgets('复盘随暂停刷新，特训过滤已移出的卡片并保留共享卡顺序', (tester) async {
      final now = DateTime.now();
      await store.putDeck(_decks.last);
      await store.putCard(_card('paused', now, source: '即将暂停的难卡'));
      await store.putCard(
        _card('shared', now, deckId: 'b', source: '共享难卡', difficulty: 9),
      );
      await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
        'shared',
        'a',
      ]);
      await recordLapses('steady', 'a', now);
      await recordLapses('paused', 'a', now);
      await recordLapses('shared', 'b', now);

      await openStatistics(tester, const Size(430, 850));
      await select(tester, find.text('全部牌组'));
      await tester.tap(find.text('统计学'));
      await waitAsyncSettled(tester);
      await select(tester, find.text('学习复盘报告'));
      expect(find.text('统计学'), findsOneWidget);
      expect(find.text('即将暂停的难卡'), findsOneWidget);
      expect(find.text('共享难卡'), findsOneWidget);
      await store.bulkUpdate(['paused'], {'plan': 'paused'});
      await tester.pumpAndSettle();
      expect(find.text('即将暂停的难卡'), findsNothing);

      final train = find.widgetWithText(FilledButton, '一键特训这几张难卡');
      await centerInView(tester, train);
      await store.moveCards(['weak'], fromDeckId: 'a', toDeckId: 'b');
      expect(find.text('估计量是什么'), findsOneWidget);
      await tester.tap(train);
      await tester.pumpAndSettle();
      final session = (await store.practiceSession())!;
      expect(session.deckId, 'a');
      expect(session.queue, ['shared', 'steady']);
    });

    for (final size in [const Size(360, 640), const Size(320, 568)]) {
      testWidgets('${size.width.toInt()} 宽大字号诊断可切换和独立特训', (tester) async {
        final before = await scheduling();
        await openStatistics(tester, size);
        await select(tester, find.text('多维记忆分析'));
        expect(find.text('薄弱知识点诊断'), findsOneWidget);
        expect(find.text('抽样估计'), findsOneWidget);
        expect(find.text('难点卡 1 张'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('抽样估计')).dy,
          lessThan(tester.getTopLeft(find.text('统计推断')).dy),
        );
        await select(tester, find.text('按章节'));
        expect(find.text('参数估计'), findsOneWidget);
        expect(find.text('抽样估计'), findsNothing);
        expect(tester.takeException(), isNull);
        await select(tester, find.widgetWithText(OutlinedButton, '特训').first);
        expect((await store.practiceSession())!.queue, ['weak']);
        await select(tester, find.text('揭晓答案'));
        await select(tester, find.widgetWithText(FilledButton, '认识'));
        expect((await store.practiceSession())!.completed, 1);
        expect(await scheduling(), before);
        expect(tester.takeException(), isNull);
      });

      testWidgets('${size.width.toInt()} 宽大字号复盘可切换周期和复制 Markdown', (
        tester,
      ) async {
        String? clipboard;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        await openStatistics(tester, size);
        await select(tester, find.text('学习复盘报告'));
        expect(find.text('近 7 天周报'), findsOneWidget);
        expect(find.text('高效学习时段'), findsOneWidget);
        expect(find.text('估计量是什么'), findsOneWidget);
        await select(tester, find.text('近 30 天月报'));
        await select(
          tester,
          find.widgetWithText(OutlinedButton, '复制 Markdown'),
        );
        expect(clipboard, startsWith('# 学习月报\n'));
        expect(clipboard, contains('| 正式复习 | 4 次 |'));
        expect(clipboard, contains('## 顽固难卡'));
        expect(tester.takeException(), isNull);
      });
    }
  });
}
