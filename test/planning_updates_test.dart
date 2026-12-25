import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/domain/recall_grade.dart';
import 'package:mecard/content/card_updates.dart';
import 'package:mecard/content/table_import.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/domain/planning.dart';

void main() {
  late AppStore store;
  final now = DateTime(2026, 10, 25, 9);
  setUp(() async {
    store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    await store.initialize(legacy: {});
    await store.putDeck(DeckData(id: 'd', name: '测试', newLimit: 20));
  });
  tearDown(() async {
    store.dispose();
    await store.db.close();
  });
  Future<void> add(String id, {String chapter = 'A'}) => store.putCard(
    StudyCard(
      id: id,
      deckId: 'd',
      source: '问题$id\n---\n答案',
      chapter: chapter,
      plan: 'active',
      enrolledAt: now,
      favorite: true,
      tags: ['a;b', 'long tag'],
    ),
  );

  Future<void> resetStore() async {
    store.dispose();
    await store.db.close();
    store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    await store.initialize(legacy: {});
    await store.putDeck(DeckData(id: 'd', name: '测试', newLimit: 20));
  }

  test('学习预算、积压恢复与 v4 升级：真实用时、禁用牌组隔离、清空恢复新卡与当日放行', () async {
    // 1. v4 练习数据库升级保留旧用时并支持记录卡片编号
    {
      final database = AppDatabase(
        NativeDatabase.memory(
          setup: (db) {
            db.execute(
              'CREATE TABLE practice_activity (id TEXT PRIMARY KEY, studied_at INTEGER NOT NULL, elapsed_ms INTEGER NOT NULL)',
            );
            db.execute("INSERT INTO practice_activity VALUES ('old',1,3000)");
            db.execute('PRAGMA user_version=4');
          },
        ),
      );
      try {
        expect(
          (await database.rows('SELECT * FROM practice_activity'))
              .single['elapsed_ms'],
          3000,
        );
        await database.customStatement(
          "INSERT INTO practice_activity VALUES ('new',2,1000,'a',3)",
        );
        final row = (await database.rows(
          "SELECT card_id, grade FROM practice_activity WHERE id='new'",
        )).single;
        expect(row['card_id'], 'a');
        expect(row['grade'], 3);
      } finally {
        await database.close();
      }
    }

    // 2. 预算和恢复建议按真实用时与剩余日期计算，未学习的到期日保持原样
    {
      for (var i = 0; i < 7; i++) {
        await store.putCard(
          StudyCard(
            id: 'r$i',
            deckId: 'd',
            source: '旧卡$i',
            plan: 'active',
            state: jsonEncode(
              MemoryState(difficulty: 5, stability: 10).toJson(),
            ),
            dueAt: now.subtract(Duration(days: i + 1)),
            firstLearned: now.subtract(const Duration(days: 20)),
          ),
        );
      }
      await store.saveLearningPlan(
        LearningPlanSettings(
          dailyMinutes: 10,
          recoveryUntil: dayStart(now).add(const Duration(days: 6)),
        ),
      );
      await store.putCard(
        StudyCard(id: 'new', deckId: 'd', source: '新卡', plan: 'active'),
      );
      final before = (await store.card('r6'))!.toJson();
      var plan = await store.learningPlan(at: now);
      expect(plan.overdue, 7);
      expect(plan.todayBatch, 1);
      expect(plan.heldBack, 6);
      expect(plan.recoveryDays, 7);
      expect(plan.estimatedMinutes, 1);
      // Only today's share of the backlog and no new cards enter the queue.
      expect((await store.session())!.queue.map((e) => e.cardId), ['r6']);
      await store.grade(RecallGrade.know, elapsedMs: 10000, at: now);
      plan = await store.learningPlan(at: now);
      expect(plan.recovering, true);
      expect(plan.todayBatch, 1);
      expect(plan.heldBack, 6);
      expect(plan.todayBatchLeft, 0);
      expect((await store.session())!.queue, isEmpty);
      await store.db.customStatement(
        'INSERT INTO practice_activity(id,studied_at,elapsed_ms) VALUES (?,?,?)',
        ['timing', now.millisecondsSinceEpoch, 60000],
      );
      plan = await store.learningPlan(at: now);
      expect(plan.samples, 2);
      expect(plan.budgetRemainingMs, 530000);
      expect((await store.card('r5'))!.toJson()['dueAt'], isNotNull);
      final later = now.add(const Duration(days: 5));
      plan = await store.learningPlan(at: later);
      expect(plan.recoveryDays, 2);
      expect(plan.todayBatch, (plan.overdue / 2).ceil());
      final queued = (await store.session())!.queue.map((e) => e.cardId);
      expect(queued.length, plan.todayBatch);
      // The oldest backlog goes first.
      expect(queued.first, 'r5');
      expect(
        (await store.card('r6'))!.toJson()['dueAt'],
        isNot(before['dueAt']),
      );
      // Past the target date the plan ends and the backlog and new cards return.
      plan = await store.learningPlan(at: now.add(const Duration(days: 7)));
      expect(plan.recovering, false);
      final session = (await store.session())!;
      expect(session.queue.where((e) => e.stage == 'new'), isNotEmpty);
      // r6 kept its pre-existing stability when reviewed without a log.
      expect(
        session.queue.where((e) => e.stage == 'review').map((e) => e.cardId),
        unorderedEquals([for (var i = 0; i < 6; i++) 'r$i']),
      );
    }

    // 3. 恢复跳过禁用牌组，全部禁用时结束，再开放后可正常复习
    await resetStore();
    {
      await store.putDeck(DeckData(id: 'closed', name: '零额度', reviewLimit: 0));
      for (final id in ['closed', 'd']) {
        await store.putCard(
          StudyCard(
            id: id,
            deckId: id,
            source: id,
            plan: 'active',
            firstLearned: now.subtract(const Duration(days: 10)),
            dueAt: now.subtract(Duration(days: id == 'closed' ? 5 : 3)),
          ),
        );
      }
      await store.saveLearningPlan(
        LearningPlanSettings(recoveryUntil: now.add(const Duration(days: 1))),
      );
      expect((await store.prepareSession(at: now)).queue.single.cardId, 'd');
      await store.putDeck(DeckData(id: 'd', name: '测试', reviewLimit: 0));
      final stopped = await store.learningPlan(at: now);
      expect(stopped.todayBatchLeft, 0);
      expect(stopped.recovering, false);
      await store.putDeck(DeckData(id: 'closed', name: '开放', reviewLimit: 1));
      expect(
        (await store.prepareSession(at: now)).queue.single.cardId,
        'closed',
      );
    }

    // 4. 清完全部积压当天结束恢复计划、清除批次缓存并恢复新卡
    await resetStore();
    {
      await store.putCard(
        StudyCard(
          id: 'old',
          deckId: 'd',
          source: '积压卡片',
          plan: 'active',
          state: jsonEncode(MemoryState(difficulty: 5, stability: 10).toJson()),
          dueAt: now.subtract(const Duration(days: 1)),
          firstLearned: now.subtract(const Duration(days: 20)),
        ),
      );
      await add('new');
      await store.saveLearningPlan(
        LearningPlanSettings(
          dailyMinutes: 10,
          recoveryUntil: now.add(const Duration(days: 2)),
        ),
      );
      await store.learningPlan(at: now);
      expect((await store.session())!.queue.single.cardId, 'old');
      expect(await store.setting('recoveryDay'), isNotNull);

      await store.grade(RecallGrade.know, elapsedMs: 10000, at: now);
      final plan = await store.learningPlan(at: now);
      expect(plan.overdue, 0);
      expect(plan.recovering, false);
      expect(plan.todayBatch, 0);
      expect(plan.settings.dailyMinutes, 10);
      expect(await store.setting('recoveryDay'), isNull);
      expect(await store.recoveryPausesNew(now), false);
      final entry = (await store.session())!.queue.single;
      expect(entry.cardId, 'new');
      expect(entry.stage, 'new');
    }

    // 5. 两天分完可复习的两张卡，零额度牌组的十张积压不扩大批次或锁住新卡
    await resetStore();
    {
      await store.putDeck(DeckData(id: 'closed', name: '零额度', reviewLimit: 0));
      await store.putDeck(DeckData(id: 'd', name: '开放', reviewLimit: 1));
      for (var i = 0; i < 12; i++) {
        await store.putCard(
          StudyCard(
            id: 'r$i',
            deckId: i < 10 ? 'closed' : 'd',
            source: '复习 $i',
            plan: 'active',
            firstLearned: now.subtract(const Duration(days: 10)),
            dueAt: now.subtract(const Duration(days: 3)),
          ),
        );
      }
      await add('new');
      final tomorrow = now.add(const Duration(days: 1));
      await store.saveLearningPlan(
        LearningPlanSettings(recoveryUntil: tomorrow),
      );
      // Unlimited on day one: an inflated target would admit both at once.
      await store.putDeck(DeckData(id: 'd', name: '开放'));
      final first = await store.learningPlan(at: now);
      expect(first.overdue, 2);
      expect(first.todayBatch, 1);
      expect(first.remaining, 1);
      await store.grade(RecallGrade.know, at: now, elapsedMs: 1);
      await store.putDeck(DeckData(id: 'd', name: '开放', reviewLimit: 1));
      final exhausted = await store.learningPlan(at: now);
      expect(exhausted.recovering, true);
      expect(exhausted.todayBatchLeft, 0);
      expect(
        (await store.prepareSession(at: tomorrow)).queue.single.stage,
        'review',
      );
      await store.grade(RecallGrade.know, at: tomorrow, elapsedMs: 1);
      final finished = await store.learningPlan(at: tomorrow);
      expect(finished.recovering, false);
      expect(finished.overdue, 0);
      expect((await store.session())!.queue.single.cardId, 'new');
    }

    // 6. 今天继续学习只对当天有效
    await resetStore();
    {
      expect(await store.budgetOverridden(at: now), false);
      await store.overrideBudget(at: now);
      expect(await store.budgetOverridden(at: now), true);
      expect(
        await store.budgetOverridden(at: now.add(const Duration(days: 1))),
        false,
      );
    }
  });

  test('考试计划覆盖、学习日切点与旧备份无卡片编号恢复一致', () async {
    // 1. 考试覆盖含正式评分及独立练习，尊重章节和创建时间，撤销与备份保持统计一致
    {
      await add('a');
      await add('b');
      await add('other', chapter: 'B');
      await store.startPractice('d', limit: 1, shuffle: false);
      await store.gradePractice(
        RecallGrade.know,
        at: now.subtract(const Duration(days: 1)),
      );
      await store.saveExamPlan(
        'd',
        ExamPlan(
          targetDate: now.add(const Duration(days: 1)),
          startedAt: now,
          chapter: 'A',
        ),
      );
      var progress = (await store.examProgress('d', at: now))!;
      expect(progress.total, 2);
      expect(progress.covered, 0);
      await store.saveExamPlan('d', progress.plan.copyWith(countHistory: true));
      expect((await store.examProgress('d', at: now))!.covered, 1);
      await store.saveExamPlan('d', progress.plan);
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 12000, at: now);
      expect((await store.examProgress('d', at: now))!.covered, 1);
      await store.undo();
      expect((await store.examProgress('d', at: now))!.covered, 0);
      final cardBefore = (await store.card('a'))!.toJson();
      var session = await store.startExamPractice('d', at: now);
      expect(session.queue, ['a']);
      await store.gradePractice(RecallGrade.forgot, elapsedMs: 9000, at: now);
      progress = (await store.examProgress('d', at: now))!;
      expect(progress.covered, 1);
      expect(progress.todayCovered, 1);
      expect(progress.todayRemaining, 0);
      expect((await store.card('a'))!.toJson(), cardBefore);
      expect(progress.weak, 1);
      session = await store.startExamPractice('d', weak: true, at: now);
      expect(session.queue, ['a']);
      final retry = now.add(const Duration(minutes: 1));
      await store.gradePractice(RecallGrade.know, elapsedMs: 9000, at: retry);
      expect((await store.examProgress('d', at: retry))!.weak, 0);
      session = await store.startExamPractice('d', limit: 10, at: now);
      expect(session.queue, ['b']);
      await store.restore(await store.backup());
      expect((await store.examProgress('d', at: now))!.covered, 1);
      expect(
        (await store.examProgress(
          'd',
          at: now.add(const Duration(days: 2)),
        ))!.overdue,
        true,
      );
    }

    // 2. 考试覆盖和剩余天数遵循设定的学习日切点
    await resetStore();
    {
      for (final id in ['a', 'b', 'c']) {
        await add(id);
      }
      await store.saveExamPlan(
        'd',
        ExamPlan(
          targetDate: now,
          startedAt: now.subtract(const Duration(days: 1)),
        ),
      );
      await store.startPractice('d', shuffle: false, limit: 3);
      for (final stamp in [
        DateTime(2026, 10, 25, 23),
        DateTime(2026, 10, 26, 1),
        DateTime(2026, 10, 26, 4),
      ]) {
        await store.gradePractice(RecallGrade.know, at: stamp);
      }
      var progress = (await store.examProgress(
        'd',
        at: DateTime(2026, 10, 26, 2),
      ))!;
      expect(progress.todayCovered, 2);
      expect(progress.covered, 2);
      expect(progress.daysLeft, 1);
      expect(progress.overdue, false);
      progress = (await store.examProgress(
        'd',
        at: DateTime(2026, 10, 26, 4),
      ))!;
      expect(progress.todayCovered, 1);
      expect(progress.overdue, true);
      store.preferences.dayStartHour = 6;
      expect(
        (await store.examProgress(
          'd',
          at: DateTime(2026, 10, 26, 5, 59),
        ))!.todayCovered,
        3,
      );
      expect(
        (await store.examProgress(
          'd',
          at: DateTime(2026, 10, 26, 6),
        ))!.todayCovered,
        0,
      );
    }

    // 3. 旧备份缺少练习卡片编号时可恢复用时，不虚构考试覆盖
    await resetStore();
    {
      await add('a');
      await store.saveExamPlan('d', ExamPlan(targetDate: now, startedAt: now));
      await store.startPractice('d', shuffle: false);
      await store.gradePractice(RecallGrade.know, elapsedMs: 3000, at: now);
      final backup = await store.backup();
      final data = decodeObject(
        utf8.decode(
          ZipDecoder().decodeBytes(backup).findFile('mecard.json')!.content,
        ),
      );
      for (final row in data['practice_activity']) {
        row.remove('card_id');
      }
      final json = utf8.encode(jsonEncode(data));
      final legacy = Uint8List.fromList(
        ZipEncoder().encode(
          Archive()..addFile(ArchiveFile('mecard.json', json.length, json)),
        ),
      );
      await store.restore(legacy);
      expect((await store.studySummary(at: now))['elapsed'], 3000);
      expect((await store.examProgress('d', at: now))!.covered, 0);
    }
  });

  test('考前冲刺只提前范围内已学卡，保留状态历史共享关系并进入正式队列', () async {
    final plan = ExamPlan(
      targetDate: now.add(const Duration(days: 3)),
      startedAt: now,
      chapter: 'A',
    );
    await store.saveExamPlan('d', plan);
    final memory = jsonEncode(
      MemoryState(difficulty: 5, stability: 10).toJson(),
    );
    final future = now.add(const Duration(days: 20));
    for (final id in [
      'eligible',
      'boundary',
      'otherChapter',
      'paused',
      'new',
      'beforeExam',
      'already',
    ]) {
      await store.putCard(
        StudyCard(
          id: id,
          deckId: 'd',
          source: id,
          chapter: id == 'otherChapter' ? 'B' : 'A',
          plan: id == 'paused' ? 'paused' : 'active',
          state: id == 'new' ? null : memory,
          firstLearned: id == 'new'
              ? null
              : now.subtract(const Duration(days: 20)),
          lastReview: id == 'new'
              ? null
              : now.subtract(const Duration(days: 2)),
          dueAt: id == 'already'
              ? now
              : id == 'beforeExam'
              ? plan.targetDate
              : id == 'boundary'
              ? DateTime(2026, 10, 29, 4)
              : future,
        ),
      );
    }
    await store.prepareSession(at: now);
    await store.grade(RecallGrade.know, elapsedMs: 1000, at: now);
    await store.putCard(
      (await store.card('already'))!
          .withValues({'dueAt': future.toIso8601String()}),
    );
    await store.putDeck(DeckData(id: 'shared', name: '共享来源'));
    await store.putCard(
      StudyCard(
        id: 'sharedCard',
        deckId: 'shared',
        chapter: 'A',
        source: '共享卡',
        plan: 'active',
        state: memory,
        firstLearned: now.subtract(const Duration(days: 20)),
        lastReview: now.subtract(const Duration(days: 2)),
        dueAt: future,
      ),
    );
    await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
      'sharedCard',
      'd',
    ]);
    final before = {
      for (final id in [
        'eligible',
        'boundary',
        'sharedCard',
        'paused',
        'new',
        'otherChapter',
        'beforeExam',
        'already',
      ])
        id: (await store.card(id))!.toJson(),
    };
    await store.saveExamPlan(
      'd',
      plan.copyWith(targetDate: now.add(const Duration(days: 8))),
    );
    expect(await store.startExamSprint('d', at: now), 0);
    await store.saveExamPlan('d', plan);
    expect(
      (await store.examSprintCards('d', at: now)).map((c) => c.id).toSet(),
      {'eligible', 'boundary', 'sharedCard'},
    );
    expect(await store.startExamSprint('d', at: now), 3);
    expect(await store.startExamSprint('d', at: now), 0);
    for (final entry in before.entries) {
      final sprinted = [
        'eligible',
        'boundary',
        'sharedCard',
      ].contains(entry.key);
      final actual = (await store.card(entry.key))!.toJson();
      if (sprinted) {
        expect(actual['updatedAt'], isNotNull);
        actual.remove('updatedAt');
      }
      expect(
        actual,
        {...entry.value, if (sprinted) 'dueAt': now.toIso8601String()}
          ..remove(sprinted ? 'updatedAt' : ''),
      );
    }
    expect((await store.db.rows('SELECT * FROM reviews')).length, 1);
    expect(
      (await store.db.rows('SELECT * FROM card_decks WHERE card_id=?', [
        'sharedCard',
      ])).length,
      2,
    );
    final session = await store.prepareSession(at: now);
    expect(session.queue.map((e) => e.cardId).toSet(), {
      'eligible',
      'boundary',
      'sharedCard',
      'new',
    });
    await store.restore(await store.backup());
    expect((await store.card('eligible'))!.dueAt, now);
    await store.grade(RecallGrade.know, elapsedMs: 1000, at: now);
    expect((await store.card('eligible'))!.dueAt!.isAfter(now), true);
    await store.undo();
    expect((await store.card('eligible'))!.dueAt, now);
  });

  test('卡片内容更新表：往返多行特殊标签、失败整批回滚与撤销恢复', () async {
    // 1. 更新表可往返多行引号与特殊标签，按 ID 更新并保留预览后的最新评分和共享关系
    {
      await add('a');
      var card = (await store.card('a'))!
          .withValues({'source': '问题,"引用"\n---\n答案\n第二行'});
      await store.putCard(card);
      var updates = readCardUpdates(
        readTableFile('update.csv', exportCardUpdates([card])),
      );
      expect(updates.single.source, card.source);
      expect(updates.single.tags, card.tags);
      final pasted = readCardUpdates(
        ImportTable(parseDelimited(cardUpdatesTable([card], delimiter: '\t'))),
      );
      expect(pasted.single.source, card.source);
      expect(pasted.single.tags, card.tags);
      expect((await store.previewCardUpdates('d', updates)).unchanged, 1);
      await store.putDeck(DeckData(id: 'shared', name: '共享'));
      await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
        'a',
        'shared',
      ]);
      updates = readCardUpdates(
        ImportTable([
          ['卡片ID', '卡片内容'],
          ['a', '新的问题\n---\n新的答案'],
          ['missing', '不应新建'],
        ]),
      );
      final preview = await store.previewCardUpdates('d', updates);
      expect(preview.unmatched, ['missing']);
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 10000, at: now);
      final scored = (await store.card('a'))!;
      expect(await store.applyCardUpdates('d', updates), 1);
      card = (await store.card('a'))!;
      expect(card.state, scored.state);
      expect(card.dueAt, scored.dueAt);
      expect(card.firstLearned, scored.firstLearned);
      expect(card.plan, scored.plan);
      expect(card.tags, scored.tags);
      expect(card.favorite, true);
      expect((await store.historyFor('a')).length, 1);
      expect(
        (await store.cards(deckId: 'shared', search: '新的答案')).single.id,
        'a',
      );
      expect(await store.card('missing'), isNull);
      expect(await store.setting('undo'), isNull);
      expect(await store.applyCardUpdates('d', updates), 0);
    }

    // 2. 更新失败整批回滚，重复 ID 和空内容不被静默覆盖
    await resetStore();
    {
      await add('a');
      await add('b');
      expect(
        () => readCardUpdates(
          ImportTable([
            ['id', 'source'],
            ['a', '一'],
            ['a', '二'],
          ]),
        ),
        throwsFormatException,
      );
      expect(
        () => readCardUpdates(
          ImportTable([
            ['id', 'source'],
            ['a', ''],
          ]),
        ),
        throwsFormatException,
      );
      final before = (await store.card('a'))!.toJson();
      await store.db.customStatement(
        "CREATE TRIGGER fail_batch BEFORE UPDATE ON cards WHEN NEW.id='b' BEGIN SELECT RAISE(ABORT,'test write failure'); END",
      );
      await expectLater(
        store.applyCardUpdates('d', [
          const CardContentUpdate(id: 'a', source: '改一'),
          const CardContentUpdate(id: 'b', source: '改二'),
        ]),
        throwsA(anything),
      );
      await store.db.customStatement('DROP TRIGGER fail_batch');
      expect((await store.card('a'))!.toJson(), before);
      expect(await store.cardUpdateUndo('d'), isNull);
    }

    // 3. 撤销批量更新恢复内容和图片，保留之后的评分并跳过再编辑的卡片
    await resetStore();
    {
      await add('a');
      await add('b');
      await store.putDeck(DeckData(id: 'other', name: '无关牌组'));
      final image = Uint8List.fromList([1, 2, 3]);
      final mediaId = await store.addMedia('original.png', image);
      final original = '问题a\n![](media:$mediaId)\n---\n答案';
      await store.putCard(
        (await store.card('a'))!.withValues({'source': original}),
      );
      await store.applyCardUpdates('d', [
        const CardContentUpdate(id: 'a', source: '改一', chapter: 'B', tags: []),
        const CardContentUpdate(id: 'b', source: '改二'),
      ]);
      expect((await store.cardUpdateUndo('d'))!.count, 2);
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 10000, at: now);
      final scored = (await store.card('a'))!;
      await store.putCard(
        (await store.card('b'))!.withValues({'source': '手动再改'}),
      );
      await store.deleteDeck('other');
      final result = await store.undoCardUpdates('d');
      expect(result.restored, 1);
      expect(result.skipped, 1);
      final a = (await store.card('a'))!;
      expect(a.source, original);
      expect(await store.media(mediaId), image);
      expect(a.chapter, 'A');
      expect(a.tags, ['a;b', 'long tag']);
      expect(a.dueAt, scored.dueAt);
      expect(a.state, scored.state);
      expect((await store.card('b'))!.source, '手动再改');
      expect(await store.cardUpdateUndo('d'), isNull);
    }
  });
}
