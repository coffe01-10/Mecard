import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/algorithms/fsrs6_simulator.dart';
import 'package:mecard/content/card_syntax.dart';
import 'package:mecard/content/card_variants.dart';
import 'package:mecard/content/latex_mathml.dart';
import 'package:mecard/data/anki_import.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/data/deck_export.dart';
import 'package:mecard/data/e2ee.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/domain/recall_grade.dart';
import 'package:mecard/ui/app.dart';
import 'package:mecard/ui/scratchpad.dart';

Future<AppStore> _openMemoryStore() async {
  final store = AppStore(
    AppDatabase(NativeDatabase.memory()),
    loadOfficialDecks: false,
  );
  await store.initialize(legacy: const {});
  return store;
}

final _samplePng = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  ),
);

void main() {
  group('筛选牌组学习界面', () {
    const filteredName = '筛选练习：一个足以在窄屏大字号下省略的很长牌组名称';
    late AppStore store;
    setUp(() async {
      store = await _openMemoryStore();
      await store.putDeck(DeckData(id: 'filtered-ui', name: '词汇笔记'));
      for (final id in ['a', 'b', 'c']) {
        await store.putCard(
          StudyCard(
            id: id,
            deckId: 'filtered-ui',
            source: id == 'b'
                ? '问题 b\n\n[Type#d 2]\n---\n答案 b'
                : '问题 $id\n---\n答案 $id',
            state: '{"difficulty":5.0,"stability":12.0,"version":6}',
            dueAt: DateTime(2027, 1, 1),
            plan: 'active',
          ),
        );
      }
      await store.saveFilteredDeck(
        const FilteredDeck(
          id: 'filtered-ui-session',
          name: filteredName,
          query: 'deck:词汇笔记',
          sort: CardSort.original,
        ),
      );
    });
    tearDown(() async {
      store.dispose();
      await store.db.close();
    });

    testWidgets('草稿板按钮和 D 可显隐，切卡清屏，窄屏评分按认识、模糊、忘记排列', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final original = {
        for (final card in await store.cards(deckId: 'filtered-ui'))
          card.id: card,
      };

      await tester.pumpWidget(MecardApp(store: store));
      await tester.pumpAndSettle();
      await tester.tap(find.text('牌组').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('筛选牌组'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('筛选牌组'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(filteredName));
      await tester.pumpAndSettle();
      await tester.tap(find.text(filteredName));
      await tester.pumpAndSettle();
      expect(find.text('独立练习模式'), findsOneWidget);
      expect(find.text('问题 a'), findsOneWidget);

      final canvas = find.byKey(const ValueKey('scratchpad-canvas'));
      final toggle = find.byKey(const ValueKey('scratchpad-toggle'));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(canvas, findsNothing);
      await tester.tap(find.byTooltip('草稿板'));
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(toggle).isSelected, isTrue);
      final origin = tester.getTopLeft(canvas);
      await tester.dragFrom(
        origin + const Offset(40, 130),
        const Offset(100, 18),
      );
      await tester.pumpAndSettle();
      final scratchpad = tester
          .widget<ScratchpadOverlay>(find.byType(ScratchpadOverlay))
          .controller;
      expect(scratchpad.strokeCount, 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.pumpAndSettle();
      expect(canvas, findsNothing);
      expect(tester.widget<IconButton>(toggle).isSelected, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.pumpAndSettle();
      expect(canvas, findsOneWidget);
      expect(scratchpad.strokeCount, 1);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(canvas, findsNothing);

      await tester.tap(find.text('问题 a'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('答案 a'), findsOneWidget);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      store.preferences.cardLayout = 'spacious';
      await store.savePreferences();
      final mode = find.text('独立练习模式');
      final progress = find.text('0 / 3 · 剩余 3');
      final grades = [
        for (final label in ['认识', '模糊', '忘记'])
          find.widgetWithText(FilledButton, label),
      ];
      for (final viewport in [const Size(360, 640), const Size(320, 568)]) {
        tester.view.physicalSize = viewport;
        await tester.pumpAndSettle();
        final screen = Offset.zero & viewport;
        expect(
          tester.widget<Text>(find.text(filteredName)).overflow,
          TextOverflow.ellipsis,
        );
        for (final control in [toggle, mode, progress, ...grades]) {
          final rect = tester.getRect(control);
          expect(screen.intersect(rect), rect);
          expect(control.hitTestable(), findsOneWidget);
        }
        for (final label in ['独立练习模式', '0 / 3 · 剩余 3', '认识', '模糊', '忘记']) {
          expect(
            tester
                .renderObject<RenderParagraph>(find.text(label))
                .didExceedMaxLines,
            isFalse,
          );
        }
        expect(
          grades.map((button) => tester.getSize(button).height).toSet(),
          hasLength(1),
        );
        final leftEdges = grades
            .map((button) => tester.getRect(button).left)
            .toList();
        expect(leftEdges, [...leftEdges]..sort());
        expect(tester.takeException(), isNull);
      }

      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.pumpAndSettle();
      expect(find.text('问题 b'), findsOneWidget);
      expect(scratchpad.strokeCount, 0);
      await tester.enterText(find.byType(EditableText), 'd 2');
      for (final key in [
        LogicalKeyboardKey.keyD,
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.digit2,
      ]) {
        await tester.sendKeyEvent(key);
      }
      await tester.pumpAndSettle();
      expect(canvas, findsNothing);
      expect(find.byType(EditableText), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('答案 b'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpad2);
      await tester.pumpAndSettle();
      expect(find.text('问题 c'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('答案 b'), findsOneWidget);
      expect(
        await store.db.rows('SELECT grade FROM practice_activity'),
        hasLength(3),
      );
      final attempts = await store.db.rows(
        'SELECT card_id, grade FROM practice_activity ORDER BY rowid',
      );
      expect(attempts.map((row) => (row['card_id'], row['grade'])), [
        ('a', RecallGrade.know.appCode),
        ('b', RecallGrade.vague.appCode),
        ('c', RecallGrade.forgot.appCode),
      ]);
      for (final card in await store.cards(deckId: 'filtered-ui')) {
        expect(card.dueAt, original[card.id]!.dueAt);
        expect(card.state, original[card.id]!.state);
        expect(await store.historyFor(card.id), isEmpty);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('正式筛选学习按回车激活 Tab 聚焦的忘记按钮', (tester) async {
      await store.saveFilteredDeck(
        const FilteredDeck(
          id: 'filtered-ui-session',
          name: filteredName,
          query: 'deck:词汇笔记',
          sort: CardSort.original,
          reschedule: true,
        ),
      );
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MecardApp(store: store));
      await tester.pumpAndSettle();
      await tester.tap(find.text('牌组').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('筛选牌组'));
      await tester.tap(find.text('筛选牌组'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(filteredName));
      await tester.tap(find.text(filteredName));
      await tester.pumpAndSettle();
      expect(find.text('正式排期模式'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('答案 a'), findsOneWidget);
      final forgot = Focus.of(tester.element(find.text('忘记')));
      for (var i = 0; i < 10 && !forgot.hasPrimaryFocus; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(forgot.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      final reviews = await store.historyFor('a');
      expect(reviews.single['grade'], RecallGrade.forgot.appCode);
      expect(find.text('问题 b'), findsOneWidget);
    });
  });

  test('原生 Markdown 块级与行内语法解析且不误伤公式与乘号', () {
    final parser = CardSyntaxParser();
    final parsed = parser.parse(
      '# 一级标题\n'
      '> 引用段落第一行\n'
      '> 第二行\n'
      '- 无序条目 **粗体** 与 *斜体* 及 `code`\n'
      '1. 有序条目 ~~删除~~ 与 ==高亮== 与 [官网](https://example.com)\n'
      '表达式 a * b * c 保持原文\n'
      '---\n'
      '解答区',
    );
    expect(parsed.issues, isEmpty);
    expect(
      parsed.nodes.any((n) => n.kind == 'P' && n.params.contains('H1')),
      isTrue,
    );
    expect(parsed.nodes.any((n) => n.kind == 'Quote'), isTrue);
    expect(
      parsed.nodes.any((n) => n.kind == 'P' && n.params.contains('L')),
      isTrue,
    );
    expect(
      parsed.nodes.any((n) => n.kind == 'P' && n.param('OL/') == '1'),
      isTrue,
    );
    final plain = parsed.plainText;
    expect(plain, contains('一级标题'));
    expect(plain, contains('引用段落第一行'));
    expect(plain, contains('粗体'));
    expect(plain, contains('表达式 a * b * c 保持原文'));
  });

  test('嵌套子牌组、预设模板、反向卡/子卡、兄弟卡自动搁置、筛选牌组与查重替换', () async {
    final store = await _openMemoryStore();
    addTearDown(() async {
      await store.db.close();
      store.dispose();
    });

    // 1. 多级嵌套子牌组 + 防循环
    final root = DeckData(id: 'd_root', name: '英语');
    final child = DeckData(id: 'd_child', name: '雅思词汇', parentDeckId: 'd_root');
    await store.putDeck(root);
    await store.putDeck(child);
    expect(await store.canSetParentDeck('d_root', 'd_child'), isFalse);
    expect(await store.canSetParentDeck('d_child', 'd_root'), isTrue);
    expect(await store.descendantDeckIds('d_root'), {'d_root', 'd_child'});

    // 2. 牌组选项预设模板联动
    final preset = DeckPreset(
      id: 'preset_1',
      name: '高强度模板',
      newLimit: 35,
      reviewLimit: 150,
      targetRetention: 0.92,
      maxInterval: 180,
    );
    await store.putDeck(
      DeckData.fromJson({...child.toJson(), 'presetId': preset.id}),
    );
    final affected = await store.saveDeckPreset(preset);
    expect(affected, 1);
    final updatedChild = await store.deck('d_child');
    expect(updatedChild!.newLimit, 35);
    expect(updatedChild.effectiveTargetRetention, closeTo(0.92, 1e-6));
    expect(updatedChild.effectiveMaxInterval, 180);

    // 3. 写入卡片、反向卡、挖空拆子卡、反向链接
    final c1 = StudyCard(
      id: 'c1',
      deckId: 'd_child',
      source: 'apple\n---\n苹果',
      plan: 'active',
      tags: const ['英语/水果', '核心'],
      flag: 1,
    );
    final c2 = StudyCard(
      id: 'c2',
      deckId: 'd_child',
      source: '水分子由 [F#1#氢] 和 [F#2#氧] 组成 [Ref#ID/c1#关联词]',
      plan: 'active',
    );
    await store.putCard(c1);
    await store.putCard(c2);
    expect((await store.backlinksFor('c1')).map((c) => c.id), ['c2']);

    // 父牌组聚合能看到子牌组卡片
    expect((await store.cards(deckId: 'd_root')).length, 2);

    // 生成反向卡并验证同源兄弟卡同日自动搁置与撤销恢复
    final revCount = await store.createReverseCards(['c1']);
    expect(revCount, 1);
    final allAfterRev = await store.cards(deckId: 'd_child');
    final sibling = allAfterRev.firstWhere((c) => c.id != 'c1' && c.id != 'c2');
    expect(sibling.source, '苹果\n---\napple');
    expect(sibling.noteId, isNotNull);

    store.preferences.burySiblings = true;
    await store.savePreferences();
    final now = DateTime(2026, 6, 1, 10);
    final session = await store.prepareSession(at: now);
    final c1Entry = session.queue.firstWhere((e) => e.cardId == 'c1');
    await store.grade(
      RecallGrade.know,
      elapsedMs: 3000,
      at: now,
      displayed: c1Entry,
    );
    final buriedSibling = await store.card(sibling.id);
    expect(buriedSibling!.isBuriedAt(now), isTrue);

    await store.setCardFlag([sibling.id], 2);
    await store.undo();
    final restoredSibling = await store.card(sibling.id);
    expect(restoredSibling!.isBuriedAt(now), isFalse);
    expect(restoredSibling.flag, 2);

    // 挖空拆分独立子卡
    final splitResult = await store.splitCardsIntoSubcards(['c2']);
    expect(splitResult.createdSubcards, 2);
    expect(splitResult.sourceCards, 1);

    // 4. 结构化查询与筛选牌组
    final flagHit = await store.queryCardsBySearch('tag:英语 flag:red');
    expect(flagHit.map((c) => c.id), contains('c1'));
    final excludedHit = await store.queryCardsBySearch('tag:英语 -tag:核心');
    expect(excludedHit.any((c) => c.id == 'c1'), isFalse);

    final fDeck = FilteredDeck(
      id: 'f1',
      name: '红旗冲刺',
      query: 'flag:red',
      limit: 20,
      reschedule: false,
    );
    await store.saveFilteredDeck(fDeck);
    expect((await store.filteredDecks()).single.name, '红旗冲刺');

    // 5. 查重与查找替换
    final dupCard = StudyCard(
      id: 'c_dup',
      deckId: 'd_child',
      source: '  APPLE  \n---\n苹果（重复）',
      tags: const ['补充标签'],
    );
    await store.putCard(dupCard);
    final dupGroups = await store.findDeckDuplicates('d_child');
    expect(dupGroups.length, 1);
    final removed = await store.mergeDuplicateGroup('c1', ['c_dup']);
    expect(removed, 1);
    expect((await store.card('c1'))!.tags, contains('补充标签'));

    final preview = await store.previewFindReplace(
      'd_child',
      find: '苹果',
      replace: '红苹果',
    );
    expect(preview.updates, isNotEmpty);
    final applied = await store.applyCardUpdates('d_child', preview.updates);
    expect(applied, preview.updates.length);
    expect((await store.card('c1'))!.source, contains('红苹果'));

    // 6. 专项练习变式转换
    final autoChoice = transformCardForPracticeMode(
      'apple\n---\n苹果',
      'autoChoice',
      distractorAnswers: const ['香蕉', '橘子', '葡萄'],
      seed: 1,
    );
    expect(autoChoice, contains('[Choice##'));
    expect(autoChoice, contains('* 苹果'));
    final autoType = transformCardForPracticeMode('apple\n---\n苹果', 'autoType');
    expect(autoType, contains('[Type#苹果]'));

    // 7. 深度统计计算
    final stats = await store.advancedStatistics(deckId: 'd_root', at: now);
    expect(stats.maturity.total, greaterThan(0));
    expect(stats.difficultyBins.length, 10);
    expect(stats.hourly.length, 24);
  });

  test('查重区分媒体与公式，并拒绝合并确认后已编辑的卡片', () async {
    final store = await _openMemoryStore();
    addTearDown(() async {
      store.dispose();
      await store.db.close();
    });
    await store.putDeck(DeckData(id: 'd', name: '资料'));
    const sources = [
      '[Pic#ID/photo-1#]\n---\n猫',
      '[Pic#ID/photo-2#]\n---\n狗',
      '求 [E#inline#x+1=0] 的解\n---\n-1',
      '求 [E#inline#x-1=0] 的解\n---\n1',
    ];
    for (final (i, source) in sources.indexed) {
      await store.putCard(StudyCard(id: '$i', deckId: 'd', source: source));
    }
    expect(await store.findDeckDuplicates('d'), isEmpty);

    await store.putCard(
      StudyCard(id: 'dup', deckId: 'd', source: sources.first),
    );
    final group = (await store.findDeckDuplicates('d')).single;
    await store.putCard(
      (await store.card('dup'))!.withValues({'source': '${sources.first}的别名'}),
    );
    await expectLater(
      store.mergeDuplicateGroup(
        '0',
        ['dup'],
        expectedSources: {for (final card in group) card.id: card.source},
      ),
      throwsFormatException,
    );
    expect(await store.card('dup'), isNotNull);
  });

  test('筛选重学只记练习，筛选正式评分会清除旧撤销快照', () async {
    final store = await _openMemoryStore();
    addTearDown(() async {
      store.dispose();
      await store.db.close();
    });
    final today = DateTime(2026, 12, 4, 9);
    await store.putDeck(DeckData(id: 'd', name: '资料'));
    for (final id in ['ordinary', 'filtered']) {
      await store.putCard(
        StudyCard(
          id: id,
          deckId: 'd',
          source: id,
          plan: 'active',
          enrolledAt: today,
          createdAt: today,
        ),
      );
    }
    await store.prepareSession(at: today);
    await store.grade(RecallGrade.know, elapsedMs: 3, at: today);
    expect(await store.undoCount(), 1);

    Future<void> grade(
      String id,
      RecallGrade grade,
      DateTime at, {
      bool relearning = false,
    }) => store.gradeFilteredCard(
      id,
      grade,
      reschedule: true,
      relearning: relearning,
      elapsedMs: 3,
      at: at,
    );

    await grade('ordinary', RecallGrade.familiar, today);
    expect(await store.historyFor('ordinary'), hasLength(1));
    expect(await store.undoCount(), 1);
    final tomorrow = today.add(const Duration(days: 1));

    await grade('filtered', RecallGrade.forgot, today);
    final first = (await store.card('filtered'))!;
    await grade(
      'filtered',
      RecallGrade.know,
      today.add(const Duration(minutes: 1)),
    );
    await grade('filtered', RecallGrade.know, tomorrow, relearning: true);
    expect(await store.historyFor('filtered'), hasLength(1));
    final later = (await store.card('filtered'))!;
    expect(later.state, first.state);
    expect(later.dueAt, first.dueAt);
    expect(await store.undoCount(), 0);
    expect((await store.db.rows('SELECT * FROM practice_activity')).length, 3);
  });

  test('FSRS-6 长期负载模拟器与 CMRR 最优目标保留率测算', () {
    const baseCfg = SimulationConfig(
      dailyNewLimit: 15,
      dailyReviewLimit: 200,
      days: 120,
      newCardPool: 1800,
      seed: 7,
    );
    final r80 = simulateFsrs6(baseCfg.copyWith(targetRetention: 0.80));
    final r95 = simulateFsrs6(baseCfg.copyWith(targetRetention: 0.95));
    expect(r80.daily.length, 120);
    expect(r95.avgDailyReviews, greaterThan(r80.avgDailyReviews));

    final cmrr = computeRecommendedRetention(baseCfg);
    expect(cmrr.candidates.length, 10);
    expect(cmrr.recommendedRetention, inInclusiveRange(0.72, 0.95));
  });

  test('E2EE 认证加密往返、错口令/篡改拦截及明文向后兼容', () {
    final plain = Uint8List.fromList(utf8.encode('敏感卡片与复习记录内容 12345'));
    final enc1 = E2eeCipher.encrypt(plain, 'secret-pass', iterations: 1000);
    final enc2 = E2eeCipher.encrypt(plain, 'secret-pass', iterations: 1000);
    expect(E2eeCipher.isEncrypted(enc1), isTrue);
    expect(enc1, isNot(equals(enc2))); // 随机盐 + 随机 nonce 保证密文不重复

    final dec = E2eeCipher.decrypt(enc1, 'secret-pass', iterations: 1000);
    expect(dec, plain);

    // 口令错误拦截
    expect(
      () => E2eeCipher.decrypt(enc1, 'wrong-pass', iterations: 1000),
      throwsFormatException,
    );

    // 篡改密文最后 1 字节被 HMAC 拦截
    final tampered = Uint8List.fromList(enc1);
    tampered[tampered.length - 1] ^= 0x01;
    expect(
      () => E2eeCipher.decrypt(tampered, 'secret-pass', iterations: 1000),
      throwsFormatException,
    );

    // 未加密旧明文直接透传
    expect(E2eeCipher.isEncrypted(plain), isFalse);
    expect(E2eeCipher.decryptIfEncrypted(plain, ''), plain);
  });

  test('无锁定导出：Anki .apkg 往返重导入、Markdown .zip 与可打印讲义 .html', () async {
    final store = await _openMemoryStore();
    addTearDown(() async {
      await store.db.close();
      store.dispose();
    });

    final deck = DeckData(
      id: 'd_exp',
      name: '生物笔记',
      chapters: const ['细胞', '遗传'],
    );
    await store.putDeck(deck);
    final mediaId = await store.addMedia('cell.png', _samplePng);
    await store.putCard(
      StudyCard(
        id: 'c_qa',
        deckId: 'd_exp',
        chapter: '细胞',
        tags: const ['重点', '生物/基础'],
        favorite: true,
        source: '[T#B#线粒体]的作用？\n[Pic#ID/$mediaId#]\n---\n产生 ATP 与能量',
      ),
    );
    await store.putCard(
      StudyCard(
        id: 'c_cloze',
        deckId: 'd_exp',
        chapter: '遗传',
        source: 'DNA 由 [F#1#脱氧核苷酸] 构成\n---\n双螺旋结构',
      ),
    );

    // 1. 导出 .apkg 并用内置 readApkg 往返解析验证
    final apkgBytes = await exportDeckAsApkg(store, 'd_exp');
    final reimported = await readApkg(apkgBytes);
    expect(reimported.entries.length, 2);
    expect(reimported.media.length, 1);
    expect(
      reimported.entries.any((e) => e.source.contains('产生 ATP 与能量')),
      isTrue,
    );
    expect(reimported.entries.any((e) => e.source.contains('脱氧核苷酸')), isTrue);

    // 2. 导出 Markdown 笔记包 .zip
    final mdZipBytes = await exportDeckAsMarkdownZip(store, 'd_exp');
    final archive = ZipDecoder().decodeBytes(mdZipBytes);
    expect(archive.findFile('README.md'), isNotNull);
    expect(archive.findFile('细胞.md'), isNotNull);
    expect(archive.findFile('assets/cell.png'), isNotNull);

    // 3. 导出完整讲义与错题本 .html
    final fullHtml = utf8.decode(
      await exportDeckAsPrintableHtml(store, 'd_exp'),
    );
    expect(fullHtml, contains('@media print'));
    expect(fullHtml, contains('data:image/png;base64,'));
    expect(fullHtml, contains('线粒体'));
    expect(fullHtml, contains('脱氧核苷酸'));

    final favHtml = utf8.decode(
      await exportDeckAsPrintableHtml(
        store,
        'd_exp',
        onlyDifficultOrFavorite: true,
      ),
    );
    expect(favHtml, contains('线粒体'));
    expect(favHtml, isNot(contains('脱氧核苷酸')));
  });

  test('离线 LaTeX → MathML 转换引擎与新版可打印 HTML 讲义完整渲染公式/遮挡/题型/对齐表格', () async {
    // 1. 直接验证 MathML 转换覆盖分式、根号、上下限、矩阵、分段函数与 XSS 安全转义
    final quad = latexToMathMl(
      r'x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}',
      displayBlock: true,
    );
    expect(
      quad,
      contains(
        '<math xmlns="http://www.w3.org/1998/Math/MathML" display="block"',
      ),
    );
    expect(quad, contains('<mfrac>'));
    expect(quad, contains('<msqrt>'));
    expect(quad, contains('±'));

    final series = latexToMathMl(
      r'\sum_{i=1}^{n} \frac{1}{i^2} = \frac{\pi^2}{6}',
      displayBlock: true,
    );
    expect(series, contains('<munderover>'));
    expect(series, contains('∑'));
    expect(series, contains('π'));

    final matrix = latexToMathMl(
      r'\begin{pmatrix} 1 & \alpha \\ 0 & \sqrt[3]{x} \end{pmatrix}',
      displayBlock: true,
    );
    expect(matrix, contains('<mtable'));
    expect(matrix, contains('<mroot>'));
    expect(matrix, contains('α'));

    final safe = latexToMathMl(r'\text{<script>alert(1)</script>}');
    expect(safe, isNot(contains('<script>')));
    expect(safe, contains('&lt;script&gt;'));

    // 2. 验证导出 HTML 讲义包含 MathML、表格列对齐、图片遮挡框、单选/匹配/拼写题与交互控件
    final store = await _openMemoryStore();
    addTearDown(() async {
      await store.db.close();
      store.dispose();
    });
    await store.putDeck(
      DeckData(id: 'd_rich', name: '高等数学讲义', description: '含公式与综合题型'),
    );
    final imgId = await store.addMedia('graph.png', _samplePng);
    await store.putCard(
      StudyCard(
        id: 'c_rich',
        deckId: 'd_rich',
        chapter: '微积分',
        source: [
          r'求导公式：[E#inline#\frac{d}{dx}e^x = e^x]',
          r'[E##\int_0^1 x^2 \, dx = \frac{1}{3}]',
          '[Mask#ID/$imgId#1:0.1,0.2,0.3,0.25]',
          '| 符号 | 含义 | 备注 |\n| :--- | :---: | ---: |\n| α | 角度 | 弧度制 |',
          '[Choice##\n* 正确项\n- 干扰项\n]',
          '[Match##\n左一 => 右一\n左二 => 右二\n]',
          '[Type#hint/英文#derivative|导数]',
          '---\n详细推导过程',
        ].join('\n'),
      ),
    );
    final html = utf8.decode(await exportDeckAsPrintableHtml(store, 'd_rich'));
    expect(html, contains('<math xmlns="http://www.w3.org/1998/Math/MathML"'));
    expect(html, contains('<mfrac>'));
    expect(html, contains('∫'));
    expect(html, contains('class="mask-box"'));
    expect(html, contains('left:10.00%;top:20.00%;width:30.00%;height:25.00%'));
    expect(html, contains('style="text-align:center"'));
    expect(html, contains('style="text-align:right"'));
    expect(html, contains('class="q-box q-choice"'));
    expect(html, contains('class="q-box q-match"'));
    expect(html, contains('class="q-box q-type"'));
    expect(html, contains('toggleAnswers()'));
    expect(html, contains('toggleTheme()'));
    expect(html, contains('@media print'));
  });
}
