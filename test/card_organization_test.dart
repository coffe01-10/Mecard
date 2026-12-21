import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/domain/planning.dart';
import 'package:mecard/domain/recall_grade.dart';

void main() {
  late AppStore store;
  final now = DateTime(2026, 10, 31, 10);
  String memory(double difficulty) =>
      MemoryState(difficulty: difficulty, stability: 10).toJsonString();
  setUp(() async {
    store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    await store.initialize(legacy: {});
    await store.putDeck(DeckData(id: 'a', name: 'A', chapters: ['第一章', '第二章']));
    await store.putDeck(DeckData(id: 'b', name: 'B', chapters: ['第一章']));
  });
  tearDown(() async {
    store.dispose();
    await store.db.close();
  });

  Future<void> share(String id) => store.db.customStatement(
    'INSERT INTO card_decks VALUES (?,?)',
    [id, 'b'],
  );

  test('批量标签合并最新数据，不覆盖排期、历史和共享关联', () async {
    final card = StudyCard(
      id: 'one',
      deckId: 'a',
      source: '问题',
      tags: ['保留', '移除'],
      chapter: '第一章',
      state: memory(5),
      plan: 'active',
      dueAt: now,
      firstLearned: now.subtract(const Duration(days: 10)),
    );
    await store.putCard(card);
    await share('one');
    await store.putCard(
      StudyCard(id: 'two', deckId: 'a', source: '另一张', tags: ['独有']),
    );
    expect(
      await store.editTags(
        ['one', 'two', 'one'],
        add: ['新增', ' 新增 ', ''],
        remove: ['移除'],
      ),
      2,
    );
    final updatedOne = (await store.card('one'))!;
    expect(updatedOne.updatedAt, isNotNull);
    expect(
      updatedOne.toJson()..remove('updatedAt'),
      card.withValues({
        'tags': ['保留', '新增'],
      }).toJson()..remove('updatedAt'),
    );
    expect((await store.card('two'))!.tags, ['独有', '新增']);
    expect(await store.editTags(['one', 'two'], add: ['新增']), 0);
    expect(
      (await store.db.rows('SELECT * FROM card_decks WHERE card_id=?', [
        'one',
      ])).length,
      2,
    );
  });

  test('章节重命名同步共享菜单和考试范围，删除只移到未分类', () async {
    final card = StudyCard(
      id: 'one',
      deckId: 'a',
      chapter: '第一章',
      source: '问题',
      state: memory(5),
      dueAt: now,
      plan: 'active',
      tags: ['保留'],
    );
    await store.putCard(card);
    await share('one');
    final plan = ExamPlan(
      targetDate: now.add(const Duration(days: 3)),
      startedAt: now,
      chapter: '第一章',
    );
    await store.saveExamPlan('a', plan);
    await store.saveExamPlan('b', plan);
    expect(await store.changeChapter('a', '第一章', '新章'), 1);
    final renamedOne = (await store.card('one'))!;
    expect(renamedOne.updatedAt, isNotNull);
    expect(
      renamedOne.toJson()..remove('updatedAt'),
      card.withValues({'chapter': '新章'}).toJson()..remove('updatedAt'),
    );
    expect((await store.deck('a'))!.chapters, ['第二章', '新章']);
    expect((await store.deck('b'))!.chapters, ['新章']);
    expect((await store.examPlan('a'))!.chapter, '新章');
    expect((await store.examPlan('b'))!.chapter, '新章');
    expect(await store.changeChapter('a', '新章', ''), 1);
    final clearedOne = (await store.card('one'))!;
    expect(
      clearedOne.toJson()..remove('updatedAt'),
      card.withValues({'chapter': ''}).toJson()..remove('updatedAt'),
    );
    expect(await store.examPlan('a'), isNull);
    expect(await store.examPlan('b'), isNull);
    expect((await store.deck('b'))!.chapters, isEmpty);
  });

  test('共享牌组还有同名章节卡时保留它的章节和考试范围', () async {
    await store.putCard(
      StudyCard(id: 'one', deckId: 'a', chapter: '第一章', source: '共享'),
    );
    await share('one');
    await store.putCard(
      StudyCard(id: 'other', deckId: 'b', chapter: '第一章', source: '未选择'),
    );
    await store.saveExamPlan(
      'b',
      ExamPlan(targetDate: now, startedAt: now, chapter: '第一章'),
    );
    await store.changeChapter('a', '第一章', '改名');
    expect((await store.deck('b'))!.chapters, ['第一章', '改名']);
    expect((await store.examPlan('b'))!.chapter, '第一章');
    expect((await store.card('other'))!.chapter, '第一章');
  });

  test('排序处理未排期和未学卡，筛选、分页稳定且选择可随备份恢复', () async {
    for (final spec in [
      ('old', 8.0, 2, -10),
      ('new', 4.0, 1, -1),
      ('unlearned', 0.0, 0, -3),
    ]) {
      await store.putCard(
        StudyCard(
          id: spec.$1,
          deckId: 'a',
          source: '相同问题',
          state: spec.$2 == 0 ? null : memory(spec.$2),
          dueAt: spec.$3 == 0 ? null : now.add(Duration(days: spec.$3)),
          createdAt: now.add(Duration(days: spec.$4)),
        ),
      );
    }
    Future<List<String>> ids(
      CardSort sort, {
      int offset = 0,
      int limit = 60,
    }) async => (await store.cards(
      deckId: 'a',
      sort: sort,
      search: '问题',
      offset: offset,
      limit: limit,
    )).map((c) => c.id).toList();
    expect(await ids(CardSort.due), ['new', 'old', 'unlearned']);
    expect(await ids(CardSort.difficulty), ['old', 'new', 'unlearned']);
    expect(await ids(CardSort.created), ['new', 'unlearned', 'old']);
    expect(await ids(CardSort.due, offset: 1, limit: 1), ['old']);
    for (final record in [
      ('old', 3, 'formal', -2),
      ('new', 2, 'formal', -1),
      ('unlearned', 3, 'practice', 0),
    ]) {
      await store.db.customStatement(
        'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
        [
          record.$1,
          record.$1,
          'a',
          now.add(Duration(days: record.$4)).millisecondsSinceEpoch,
          record.$2,
          record.$3,
          0,
          '{}',
        ],
      );
    }
    expect(await ids(CardSort.mistake), ['new', 'old', 'unlearned']);
    await store.setCardSort('a', CardSort.difficulty);
    await store.restore(await store.backup());
    expect(await store.cardSort('a'), CardSort.difficulty);
    expect(await store.cardSort('b'), CardSort.original);
  });

  test('反复遗忘只计正式评分，重学不累计，跨阈值自动标记且撤销可还原', () async {
    store.preferences.leechThreshold = 2;
    await store.putCard(
      StudyCard(id: 'one', deckId: 'a', source: '问题', plan: 'active'),
    );
    await store.prepareSession(at: now);
    await store.grade(RecallGrade.forgot, elapsedMs: 1000, at: now);
    expect((await store.card('one'))!.tags, isEmpty);
    await store.grade(RecallGrade.forgot, elapsedMs: 1000, at: now);
    expect((await store.card('one'))!.tags, isEmpty);
    await store.grade(RecallGrade.know, elapsedMs: 1000, at: now);
    final next = (await store.card('one'))!.dueAt!;
    await store.prepareSession(at: next);
    await store.grade(RecallGrade.forgot, elapsedMs: 1000, at: next);
    expect((await store.card('one'))!.tags, [leechTag]);
    expect((await store.cards(deckId: 'a', focus: 'leech')).single.id, 'one');
    await store.undo();
    expect((await store.card('one'))!.tags, isEmpty);
    expect(await store.cards(deckId: 'a', focus: 'leech'), isEmpty);
    await store.grade(RecallGrade.forgot, elapsedMs: 1000, at: next);
    final tagged = (await store.card('one'))!;
    await store.editTags(['one'], remove: [leechTag]);
    expect(await store.tagExistingLeeches(), 1);
    expect((await store.card('one'))!.state, tagged.state);
    expect((await store.card('one'))!.dueAt, tagged.dueAt);
    store.preferences.leechThreshold = 0;
    await store.editTags(['one'], remove: [leechTag]);
    expect(await store.tagExistingLeeches(), 0);
    expect(Preferences.fromJson({}).leechThreshold, 8);
    expect(
      Preferences.fromJson(Preferences(leechThreshold: 4).toJson())
          .leechThreshold,
      4,
    );
  });
}
