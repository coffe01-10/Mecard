import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/domain/recall_grade.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/domain/entities.dart';

void main() {
  late AppStore store;
  final now = DateTime(2026, 10, 22, 9);
  setUp(() async {
    store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    await store.initialize(legacy: {});
  });
  tearDown(() async {
    store.dispose();
    await store.db.close();
  });

  test('旧版备份恢复后保留到期日，正式评分使用新模型重放历史', () async {
    await store.putDeck(DeckData(id: 'd', name: '旧牌组'));
    await store.putCard(
      StudyCard(id: 'c', deckId: 'd', source: '问题', plan: 'active'),
    );
    await store.prepareSession(at: now);
    await store.grade(RecallGrade.know, elapsedMs: 1000, at: now);

    // 旧版 21 项参数虽与当前格式等长，仍应回到公开模型的默认权重。
    final deck = (await store.deck('d'))!;
    final previous = (await store.card('c'))!;
    await store.db.customStatement('UPDATE decks SET payload=? WHERE id=?', [
      jsonEncode({
        ...deck.toJson(),
        'algorithm': 6,
        'params': [...kFsrs6DefaultParams]..[20] = 0.4,
      }),
      deck.id,
    ]);
    await store.putCard(
      previous.withValues({
        'algorithm': 6,
        'state': jsonEncode({'version': 6, 'difficulty': 10, 'stability': 99}),
      }),
    );
    final backup = await store.backup();
    await store.restore(backup);
    expect((await store.deck('d'))!.params, isEmpty);
    expect((await store.card('c'))!.dueAt, previous.dueAt);
    expect(await store.historyFor('c'), hasLength(1));

    final later = now.add(const Duration(days: 60));
    await store.prepareSession(at: later);
    await store.grade(RecallGrade.vague, elapsedMs: 1000, at: later);
    const model = Fsrs6();
    final expected = model.review(
      model.review(null, RecallGrade.know, 0),
      RecallGrade.vague,
      60,
    );
    final updated = (await store.card('c'))!;
    expect(updated.algorithm, fsrs6Version);
    expect(updated.state, expected.toJsonString());
    expect(
      updated.dueAt,
      later.add(Duration(days: model.nextInterval(expected.stability))),
    );
    expect(await store.historyFor('c'), hasLength(2));
  });

  test('修改参数、移动及移除主牌组时，用新参数重放但保留现有到期日', () async {
    DeckData deck(String id, double initial) => DeckData(
      id: id,
      name: id,
      params: [...kFsrs6DefaultParams]..[2] = initial,
    );
    await store.putDeck(deck('d', 2));
    await store.putCard(
      StudyCard(id: 'a', deckId: 'd', source: 'A', plan: 'active'),
    );
    await store.prepareSession(at: now);
    await store.grade(RecallGrade.know, at: now, elapsedMs: 1);
    final due = (await store.card('a'))!.dueAt;
    Future<void> check(double initial) async {
      final card = (await store.card('a'))!;
      expect(MemoryState.read(card.state)!.stability, initial);
      expect(card.dueAt, due);
      expect(await store.historyFor('a'), hasLength(1));
    }

    await store.putDeck(deck('d', 5));
    await check(5);
    await store.putDeck(deck('other', 8));
    await store.moveCards(['a'], fromDeckId: 'd', toDeckId: 'other');
    await check(8);
    await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
      'a',
      'd',
    ]);
    await store.deleteDeck('other');
    await check(5);
  });

  test('计划学习量按学习日平均，排除暂停卡、首次评分和当日重学', () async {
    await store.putDeck(DeckData(id: 'd', name: '学习量'));
    final inside = now.subtract(const Duration(days: 6));
    final outside = now.subtract(const Duration(days: 20));
    for (final item in [
      ('new', 'active', inside),
      ('old', 'active', outside),
      ('paused', 'paused', inside),
      ('anki', 'active', inside),
    ]) {
      await store.putCard(
        StudyCard(
          id: item.$1,
          deckId: 'd',
          source: item.$1,
          plan: item.$2,
          firstLearned: item.$3,
        ),
      );
    }
    await store.putCard(
      StudyCard(id: 'waiting', deckId: 'd', source: '未学', plan: 'active'),
    );
    Future<void> log(String id, String cardId, String kind, DateTime when) =>
        store.db.customStatement(
          'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
          [id, cardId, 'd', when.millisecondsSinceEpoch, 1, kind, 1000, '{}'],
        );
    await log('initial', 'new', 'formal', inside);
    await log('olderInitial', 'old', 'formal', outside);
    await log('importedInitial', 'anki', 'import', inside);
    await log('review', 'old', 'formal', now);
    await log('repeat', 'old', 'practice', now);
    await log('paused', 'paused', 'formal', now);
    final load = await store.learningLoad(days: 7, at: now);
    expect(load.planned, 4);
    expect(load.dailyNew, closeTo(1 / 7, .00001));
    expect(load.dailyReview, closeTo(1 / 7, .00001));
    final today = await store.learningLoad(days: 1, at: now);
    expect(today.dailyNew, 0);
    expect(today.dailyReview, 1);
    expect(
      (await store.learningLoad(days: 30, at: now)).dailyNew,
      closeTo(2 / 30, .00001),
    );
  });

  test('计划学习量遵循日切点 dayStartHour 边界', () async {
    await store.putDeck(DeckData(id: 'd', name: '日切'));
    final beforeCutoff = DateTime(2026, 10, 22, 3);
    final afterCutoff = DateTime(2026, 10, 22, 5);
    await store.putCard(
      StudyCard(
        id: 'early',
        deckId: 'd',
        source: '凌晨卡',
        plan: 'active',
        firstLearned: beforeCutoff,
      ),
    );
    await store.putCard(
      StudyCard(
        id: 'morning',
        deckId: 'd',
        source: '晨间卡',
        plan: 'active',
        firstLearned: afterCutoff,
      ),
    );
    for (final (id, time) in [
      ('early', beforeCutoff),
      ('morning', afterCutoff),
    ]) {
      await store.db.customStatement(
        'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
        [
          id,
          id,
          'd',
          time.millisecondsSinceEpoch,
          1,
          'formal',
          1,
          '{"stage":"new"}',
        ],
      );
    }
    // 默认 dayStartHour=4：3:00 归属前一个学习日（10-21），5:00 归属当天学习日（10-22）
    final atDay = await store.learningLoad(
      days: 1,
      at: DateTime(2026, 10, 22, 9),
    );
    expect(atDay.dailyNew, 1);
    final beforeDawn = await store.learningLoad(
      days: 1,
      at: DateTime(2026, 10, 22, 3, 30),
    );
    expect(beforeDawn.dailyNew, 1);
  });
}
