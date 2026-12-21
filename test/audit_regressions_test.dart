import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/algorithms/fsrs6_simulator.dart';
import 'package:mecard/content/card_search.dart';
import 'package:mecard/content/card_syntax.dart';
import 'package:mecard/content/card_updates.dart';
import 'package:mecard/content/card_variants.dart';
import 'package:mecard/content/markdown_import.dart';
import 'package:mecard/content/table_import.dart';
import 'package:mecard/data/anki_import.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/data/deck_export.dart';
import 'package:mecard/data/e2ee.dart';
import 'package:mecard/data/statistics_compute.dart';
import 'package:mecard/data/webdav.dart';
import 'package:mecard/data/webdav_sync.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/domain/recall_grade.dart';
import 'package:mecard/domain/statistics.dart';

Future<AppStore> _openMemoryStore() async {
  final store = AppStore(
    AppDatabase(NativeDatabase.memory()),
    loadOfficialDecks: false,
  );
  await store.initialize(legacy: {});
  return store;
}

void main() {
  test('FSRS-6 极端数值不溢出 Infinity/NaN，序列化与模拟器安全', () {
    const model = Fsrs6();
    const extreme = MemoryState(difficulty: double.nan, stability: 1e308);
    expect(() => jsonEncode(extreme.toJson()), returnsNormally);

    final next = model.review(extreme, RecallGrade.familiar, 36500);
    expect(next.stability.isFinite, isTrue);
    expect(next.stability, lessThanOrEqualTo(Fsrs6.maxStability));
    expect(next.difficulty.isFinite, isTrue);
    expect(next.difficulty, inInclusiveRange(1.0, 10.0));
    expect(
      model.nextInterval(double.nan, targetRetention: double.nan),
      inInclusiveRange(1, Fsrs6.defaultMaxInterval),
    );
    expect(model.nextInterval(double.infinity), Fsrs6.defaultMaxInterval);

    final sim = simulateFsrs6(
      const SimulationConfig(
        targetRetention: double.nan,
        avgSecondsPerReview: double.nan,
        days: 30,
        dailyNewLimit: 5,
        newCardPool: 50,
        existingCards: [
          SimCardSeed(
            stability: double.infinity,
            difficulty: double.nan,
            dueDayOffset: -5,
          ),
          SimCardSeed(stability: 10.0, difficulty: 5.0, dueDayOffset: -2),
        ],
      ),
    );
    expect(sim.daily, hasLength(30));
    expect(sim.finalMemorized.isFinite, isTrue);
    expect(sim.avgDailyMinutes.isFinite, isTrue);
  });

  test('解析器递归深度上限、超长拼写题防 OOM、选择题越界防护与挖空拆卡嵌套', () {
    // 1. 200 层深嵌套不栈溢出
    final deep = '${'[T#B#' * 200}核心${']' * 200}';
    final parsed = CardSyntaxParser().parse(deep);
    expect(parsed.plainText, contains('核心'));

    // 2. 超长拼写题（m * n > 250000）退化为线性前后缀比对不 OOM
    final longExpected = 'a' * 600;
    final longInput = '${'a' * 599}b';
    final eval = TypeQuestion(answers: [longExpected]).evaluate(longInput);
    expect(eval.exactMatch, isFalse);
    expect(eval.similarity, greaterThan(0.95));

    // 3. 选择题越界索引安全返回 incorrect
    const choice = ChoiceQuestion(
      [
        ChoiceOption(correct: true, nodes: [ContentNode('text', 'A', 0)]),
        ChoiceOption(correct: false, nodes: [ContentNode('text', 'B', 0)]),
      ],
      multi: false,
      fixed: true,
    );
    expect(choice.evaluate({-1}), ChoiceOutcome.incorrect);
    expect(choice.evaluate({99}), ChoiceOutcome.incorrect);

    // 4. 挖空拆分正确处理嵌套语法并跳过围栏代码块
    const clozeSource = '结论：[F#1#[T#B#氢]] 与 [F#2#氧]\n```\n[F#3#代码内不拆]\n```';
    final parts = splitClozeSubcards(clozeSource);
    expect(parts.map((e) => e.group).toList(), ['1', '2']);
    expect(parts[0].source, contains('[F#1#[T#B#氢]]'));
    expect(parts[0].source, contains('与 氧'));
    expect(parts[0].source, contains('[F#3#代码内不拆]'));
    expect(parts[1].source, contains('[T#B#氢] 与 [F#2#氧]'));

    // 5. ReDoS 嵌套量词正则被拦截
    expect(
      () =>
          replaceCardText('aaaaaaaaaaaaaaaaaaaa!', '(a+)+b', 'x', regex: true),
      throwsFormatException,
    );
  });

  test('搜索边界：added 超大值钳制、is:due 排除未学改期卡、SQL LIKE 通配符转义与标签更新容错', () async {
    final store = await _openMemoryStore();
    addTearDown(() async {
      store.dispose();
      await store.db.close();
    });
    final now = DateTime(2026, 12, 5, 10);
    await store.putDeck(DeckData(id: 'd1', name: '测试'));
    await store.putCard(
      StudyCard(
        id: 'c_sched_new',
        deckId: 'd1',
        source: '未学改期卡\n---\n答案',
        plan: 'active',
        dueAt: now.subtract(const Duration(hours: 1)),
        scheduledAsNew: true,
        tags: const ['100%/数学'],
        createdAt: now,
      ),
    );
    await store.putCard(
      StudyCard(
        id: 'c_other',
        deckId: 'd1',
        source: '普通到期卡\n---\n答案',
        plan: 'active',
        dueAt: now.subtract(const Duration(hours: 1)),
        firstLearned: now.subtract(const Duration(days: 2)),
        tags: const ['1000/物理'],
        createdAt: now,
      ),
    );

    // added 超大值不溢出
    final hugeAdded = parseSearchQuery('added:999999999999');
    expect(hugeAdded.addedWithinDays, 36500);
    final foundAll = await store.queryCardsBySearch(
      'added:999999999999',
      at: now,
    );
    expect(foundAll, hasLength(2));

    // is:due 排除 scheduledAsNew 的未学卡
    final due = await store.queryCardsBySearch('is:due', at: now);
    expect(due.map((c) => c.id), ['c_other']);

    // LIKE 通配符 `%` 不误匹配 `1000/物理`
    final pctTag = await store.cards(deckId: 'd1', tag: '100%');
    expect(pctTag.map((c) => c.id), ['c_sched_new']);

    // 更新表允许 `[重点]` 普通标签，仍拦截非文字 JSON 数组 `[123]`
    final okUpdates = readCardUpdates(
      ImportTable(const [
        ['卡片ID', '卡片内容', '标签'],
        ['c_other', '新内容', '[重点];数学'],
      ]),
    );
    expect(okUpdates.single.tags, ['[重点]', '数学']);
    expect(
      () => readCardUpdates(
        ImportTable(const [
          ['卡片ID', '卡片内容', '标签'],
          ['c_other', '新内容', '[123]'],
        ]),
      ),
      throwsFormatException,
    );
  });

  test('Markdown 私有区哨兵冲突与 Anki 伪造 mtts/越界实体安全防护', () async {
    final md = await parseMarkdownNotes(
      '# 标题\n含私有区字符 \uE000999\uE001 与 \uE0000\uE001 的问题 :: **回答**',
    );
    expect(md.entries, hasLength(1));
    expect(md.entries.single.source, contains('\uE000999\uE001'));
    expect(md.entries.single.source, contains('\uE0000\uE001'));
    expect(md.entries.single.source, contains('[T#B#回答]'));

    final html = AnkiHtml((_) => null);
    final safe = html.convert(
      '正常文本 <mtts data="!!!"> <mtts data="W1BpYyNJRC9zdG9sZW4jXQ=="> &#x110000; &#xD800; &#65;',
    );
    expect(safe, contains('正常文本'));
    expect(safe, contains('A'));
    expect(safe, isNot(contains('[Pic#ID/stolen#]')));
  });

  test('核心数据层：共享牌组索引列序、反向链接索引、删父去悬空、移共享卡不抢主归属与成熟度统计', () async {
    final store = await _openMemoryStore();
    addTearDown(() async {
      store.dispose();
      await store.db.close();
    });
    final now = DateTime(2026, 12, 5, 10);

    await store.putDeck(DeckData(id: 'parent', name: '父牌组'));
    await store.putDeck(
      DeckData(id: 'child', name: '子牌组', parentDeckId: 'parent'),
    );
    await store.putDeck(DeckData(id: 'other', name: '另一牌组'));

    // 1. 共享卡后 card_shared_decks 列序必须是 (deck_id, card_id)
    await store.putCard(
      StudyCard(
        id: 'card_a',
        deckId: 'child',
        source: '问题 A\n---\n答案 A',
        plan: 'library',
        tags: const ['子标签'],
      ),
    );
    await store.putCard(
      StudyCard(
        id: 'card_b',
        deckId: 'child',
        source: '引用了 [Ref#ID/card_a#卡片A]\n---\n解析',
        plan: 'active',
        enrolledAt: now,
      ),
    );
    await store.shareCardsToDeck(['card_a'], 'other');
    final sharedRows = await store.db.rows(
      'SELECT deck_id, card_id FROM card_shared_decks',
    );
    expect(sharedRows, [
      {'deck_id': 'other', 'card_id': 'card_a'},
    ]);

    // 2. 反向链接索引 card_links 正常工作
    expect((await store.backlinksFor('card_a')).map((c) => c.id), ['card_b']);

    // 3. 父牌组 tags() 聚合子牌组标签
    expect(await store.tags('parent'), contains('子标签'));

    // 4. 移动共享引用（other -> parent）保留原主 deckId='child'
    await store.moveCards(['card_a'], fromDeckId: 'other', toDeckId: 'parent');
    expect((await store.card('card_a'))!.deckId, 'child');

    // 5. 高级统计与模拟器将 plan=='library' 正确计入 unseen
    final stats = await store.advancedStatistics(deckId: 'child', at: now);
    expect(stats.maturity.unseen, 1);
    expect(stats.maturity.learning, 1);
    final seeds = await store.simulationSeeds(deckId: 'child', at: now);
    expect(seeds.unseenCount, 2);

    // 6. 统计容忍孤立已删牌组 ID 与越界 grade
    final buckets = calculateLearning((
      now: now,
      dayStartHour: 4,
      period: StatisticsPeriod.day,
      decks: const [],
      cards: [
        {
          'id': 'orphan',
          'deck_id': 'deleted_deck',
          'plan': 'active',
          'enrolled_at': now.millisecondsSinceEpoch,
          'due_at': now.millisecondsSinceEpoch,
          'state': null,
          'last_review': null,
        },
      ],
      reviews: [
        {
          'card_id': 'orphan',
          'reviewed_at': now.millisecondsSinceEpoch,
          'elapsed_ms': 1000,
          'grade': 99,
          'kind': 'formal',
          'is_review': 0,
        },
      ],
      practice: const [],
    ));
    expect(buckets, isNotEmpty);

    // 7. 删除父牌组自动清除子牌组悬空 parentDeckId
    await store.deleteDeck('parent');
    expect((await store.deck('child'))!.parentDeckId, isNull);
  });

  test('导出防 XSS、章节名防覆盖、文件名清洗与 E2EE 防明文降级', () async {
    final store = await _openMemoryStore();
    addTearDown(() async {
      store.dispose();
      await store.db.close();
    });
    await store.putDeck(DeckData(id: 'd_sec', name: '安全:测试/牌组'));
    await store.putCard(
      StudyCard(
        id: 'c_xss',
        deckId: 'd_sec',
        chapter: 'README',
        source:
            '[P#OL/<img src=x onerror=alert(1)>#条目]\n'
            '[T#link/javascript:alert(1)#恶意链接] '
            '[T#link/https://example.com#正常链接]',
      ),
    );
    await store.putCard(
      StudyCard(id: 'c_dup1', deckId: 'd_sec', chapter: '第一章:概论', source: '卡1'),
    );
    await store.putCard(
      StudyCard(id: 'c_dup2', deckId: 'd_sec', chapter: '第一章/概论', source: '卡2'),
    );

    // 1. HTML 转义 OL 编号并剥离 javascript: 协议
    final html = utf8.decode(await exportDeckAsPrintableHtml(store, 'd_sec'));
    expect(html, isNot(contains('<img src=x onerror=alert(1)>')));
    expect(html, contains('&lt;img src=x onerror=alert(1)&gt;'));
    expect(html, isNot(contains('javascript:alert(1)')));
    expect(html, contains('恶意链接'));
    expect(html, contains('href="https://example.com"'));

    // 2. Markdown ZIP 保护 README.md 且清洗撞车章节不互相覆盖
    final mdZip = ZipDecoder().decodeBytes(
      await exportDeckAsMarkdownZip(store, 'd_sec'),
    );
    final names = mdZip.files.map((f) => f.name).toSet();
    expect(names, contains('README.md'));
    expect(names, contains('README_2.md'));
    expect(names, contains('第一章_概论.md'));
    expect(names, contains('第一章_概论_2.md'));

    // 3. 文件名清洗拦截非法字符与 Windows 保留名
    expect(sanitizeExportFileName('CON'), '_CON');
    expect(sanitizeExportFileName('..'), 'untitled');
    expect(sanitizeExportFileName('a/b:c*d?e'), 'a_b_c_d_e');

    // 4. 开启 E2EE 后拒绝读取未加密的远端明文数据（防明文降级攻击）
    final client = WebDavClient(
      const WebDavConfig(
        address: 'https://dav.example.com/dav/',
        username: 'u',
        password: 'p',
        e2eeEnabled: true,
        e2eePassphrase: 'secret',
      ),
      client: MockClient(
        (_) async =>
            http.Response.bytes(utf8.encode('{"plain":"injected"}'), 200),
      ),
    );
    addTearDown(client.close);
    await expectLater(
      client.getRelative(['sync', 'state.json.gz']),
      throwsA(isA<WebDavException>()),
    );
    E2eeCipher.clearKeyCache();
  });

  test('WebDAV 同步：评分推进 updatedAt、撤销墓碑防复生、跨端父子断环与完整字段比对', () async {
    final store = await _openMemoryStore();
    addTearDown(() async {
      store.dispose();
      await store.db.close();
    });
    final t1 = DateTime(2026, 12, 1, 10);
    final t2 = DateTime(2026, 12, 2, 10);
    final t3 = DateTime(2026, 12, 3, 10);

    await store.putDeck(DeckData(id: 'd1', name: '牌组1', updatedAt: t1));
    await store.putCard(
      StudyCard(
        id: 'c1',
        deckId: 'd1',
        source: '问题\n---\n答案',
        plan: 'active',
        enrolledAt: t1,
        createdAt: t1,
        updatedAt: t1,
      ),
    );
    await store.prepareSession(at: t3);
    await store.grade(RecallGrade.know, elapsedMs: 2000, at: t3);
    final graded = (await store.card('c1'))!;
    expect(graded.updatedAt, isNotNull);
    expect(graded.effectiveUpdatedAt.isAfter(t2), isTrue);

    // 撤销后写入 review 墓碑，跨端合并不会复活被撤销的复习记录
    final revId =
        (await store.db.rows('SELECT id FROM reviews')).single['id'] as String;
    final snapBeforeUndo = await WebDavSyncService.readLocalSnapshot(store);
    await store.undo();
    final snapAfterUndo = await WebDavSyncService.readLocalSnapshot(store);
    expect(snapAfterUndo.tombstones.containsKey('review:$revId'), isTrue);

    final mergedUndo = mergeSyncSnapshots(
      snapAfterUndo,
      snapBeforeUndo,
      now: t3,
    );
    expect(mergedUndo.merged.reviews.containsKey(revId), isFalse);

    // 跨端互设父牌组（dA -> dB 与 dB -> dA）合并后自动断环
    final localCycle = SyncSnapshot(
      updatedAt: t3.toIso8601String(),
      decks: {
        'dA': DeckData(
          id: 'dA',
          name: 'A',
          parentDeckId: 'dB',
          presetId: 'p1',
          maxInterval: 180,
          updatedAt: t3,
        ),
        'dB': DeckData(id: 'dB', name: 'B', updatedAt: t1),
      },
      cards: const {},
      cardDecks: const {},
      reviews: const {},
      practiceActivity: const {},
      tombstones: const {},
      mediaIndex: const {},
    );
    final remoteCycle = SyncSnapshot(
      updatedAt: t3.toIso8601String(),
      decks: {
        'dA': DeckData(id: 'dA', name: 'A', updatedAt: t1),
        'dB': DeckData(id: 'dB', name: 'B', parentDeckId: 'dA', updatedAt: t3),
      },
      cards: const {},
      cardDecks: const {},
      reviews: const {},
      practiceActivity: const {},
      tombstones: const {},
      mediaIndex: const {},
    );
    final mergedCycle = mergeSyncSnapshots(localCycle, remoteCycle, now: t3);
    expect(mergedCycle.merged.decks['dA']!.parentDeckId, 'dB');
    expect(mergedCycle.merged.decks['dB']!.parentDeckId, isNull);
    expect(mergedCycle.merged.decks['dA']!.presetId, 'p1');
    expect(mergedCycle.merged.decks['dA']!.maxInterval, 180);
  });
}
