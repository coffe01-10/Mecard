import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/content/card_syntax.dart';
import 'package:mecard/content/card_updates.dart';
import 'package:mecard/content/external_import.dart';
import 'package:mecard/content/markdown_import.dart';
import 'package:mecard/content/markdown_media.dart';
import 'package:mecard/content/markdown_sync.dart';
import 'package:path/path.dart' as p;
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/domain/recall_grade.dart';
import 'package:mecard/ui/app.dart';

import 'support/apkg_fixture.dart' show apkgPng;

void main() {
  late AppStore store;

  setUp(() async {
    store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    await store.initialize(legacy: {});
    await store.putDeck(DeckData(id: 'd1', name: '笔记牌组'));
  });

  tearDown(() async {
    store.dispose();
    await store.db.close();
  });

  Future<void> resetStore() async {
    store.dispose();
    await store.db.close();
    store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    await store.initialize(legacy: {});
    await store.putDeck(DeckData(id: 'd1', name: '笔记牌组'));
  }

  group('Markdown / Obsidian 解析与来源兼容', () {
    test('noteSource 序列化往返、frontmatter/标签/全语法解析及本地与 Web 图片处理', () async {
      // 1. 无 noteSource 时不写入冗余键，有 noteSource 时完整往返并随备份保留
      {
        final legacyCard = StudyCard(id: 'c0', deckId: 'd1', source: '旧卡');
        expect(legacyCard.toJson().containsKey('noteSource'), isFalse);
        expect(StudyCard.fromJson(legacyCard.toJson()).noteSource, isNull);

        const source = NoteSource(
          file: '概率论.md',
          heading: '第一章 / 条件概率',
          anchorId: 'prob-01',
          path: '/vault/概率论.md',
          fingerprint: 'q_12345678_12',
        );
        final card = StudyCard(
          id: 'c1',
          deckId: 'd1',
          source: '贝叶斯公式\n---\nP(A|B)',
          noteSource: source,
        );
        final roundTrip = StudyCard.fromJson(card.toJson());
        expect(roundTrip.noteSource, source);
        expect(roundTrip.noteSource!.displayLocation, '概率论.md · 第一章 / 条件概率');

        await store.putCard(card);
        await store.restore(await store.backup());
        final restored = await store.card('c1');
        expect(restored?.noteSource, source);
      }

      // 2. 解析 YAML frontmatter、标题章节与行内标签，且不误判标题/色值/URL锚点
      {
        const md = '''---
title: 线性代数笔记
tags:
  - 数学
  - "#线代"
---

# 第一章 矩阵
## 1.1 特征值
### 定义

什么是特征值 :: 满足 \$A x = \\lambda x\$ 的标量，参考 https://example.com/doc#anchor 与 [链接](https://a.b#sec)，颜色 #ff00aa 和 #fff、语言 C#、编号 #123 不是标签 #重点/必考

## 1.2 相似矩阵
矩阵相似的性质
?
具有相同的特征值与行列式 #定理
''';

        final result = await parseMarkdownNotes(md, fileName: 'linalg.md');
        expect(result.title, '线性代数笔记');
        expect(result.entries.length, 2);

        final first = result.entries[0];
        expect(first.chapter, '第一章 矩阵 / 1.1 特征值 / 定义');
        expect(first.noteSource.file, 'linalg.md');
        expect(first.noteSource.heading, '第一章 矩阵 / 1.1 特征值 / 定义');
        expect(first.tags, ['数学', '线代', '重点/必考']);
        expect(first.source, contains('[E#inline#A x = \\lambda x]'));
        expect(first.source, contains('#ff00aa'));
        expect(first.source, contains('https://example.com/doc#anchor'));
        expect(CardSyntaxParser().parse(first.source).issues, isEmpty);

        final second = result.entries[1];
        expect(second.chapter, '第一章 矩阵 / 1.2 相似矩阵');
        expect(second.tags, ['数学', '线代', '定理']);
        expect(second.source, '矩阵相似的性质\n---\n具有相同的特征值与行列式');
        expect(CardSyntaxParser().parse(second.source).issues, isEmpty);
      }

      // 3. 支持 :: / :::、?、---、===CARD===、==挖空==、{{c1::}}、加粗斜体公式与代码块
      {
        const md = '''---
tags: [综合]
---

# 语法测试

单行双冒号 :: 答案一
单行三冒号 ::: 答案二

多行问号问题
?
多行 **加粗** 与 *斜体*，售价 \$50 和 \$100，公式 \$a^2+b^2=c^2\$
- 列表项一
- 列表项二

多行横线问题
---
块级公式：
\$\$
\\int_0^1 x^2\\,dx = \\frac{1}{3}
\$\$

```dart
final list = [1, 2, 3];
// --- 不应拆成答案线
```

===CARD===
显式分隔卡题面
---
显式分隔卡答案
===CARD===

记忆靠 ==主动回忆== 和 ==间隔重复==，也支持 {{c3::FSRS-6::算法}}。
''';

        final result = await parseMarkdownNotes(md, fileName: 'syntax.md');
        expect(result.entries.length, 6);

        expect(result.entries[0].source, '单行双冒号\n---\n答案一');
        expect(result.entries[1].source, '单行三冒号\n---\n答案二');

        final qMark = result.entries[2].source;
        expect(qMark, contains('[T#B#加粗]'));
        expect(qMark, contains('[T#I#斜体]'));
        expect(qMark, contains(r'售价 $50 和 $100'));
        expect(qMark, contains('[E#inline#a^2+b^2=c^2]'));
        expect(qMark, contains('- 列表项一'));

        final hrCard = result.entries[3].source;
        expect(hrCard, contains('[E##\\int_0^1 x^2\\,dx = \\frac{1}{3}]'));
        expect(hrCard, contains('final list = \\[1, 2, 3\\];'));
        // 只有一条真正的答案线
        expect(
          CardSyntaxParser()
              .parse(hrCard)
              .nodes
              .where((n) => n.kind == 'answer')
              .length,
          1,
        );

        expect(result.entries[4].source, '显式分隔卡题面\n---\n显式分隔卡答案');

        final cloze = result.entries[5].source;
        expect(cloze, contains('[F#1#主动回忆]'));
        expect(cloze, contains('[F#2#间隔重复]'));
        expect(cloze, contains('[F#3,hint/算法#FSRS-6]'));

        for (final entry in result.entries) {
          expect(
            CardSyntaxParser().parse(entry.source).issues,
            isEmpty,
            reason: entry.source,
          );
        }
      }

      // 4. 本地相对路径与 Obsidian Wiki 图片打包为 ImportMedia，缺失或 Web 端给出占位与警告
      {
        final tempDir = await Directory.systemTemp.createTemp(
          'mecard_md_test_',
        );
        try {
          final imgDir = Directory(
            '${tempDir.path}${Platform.pathSeparator}images',
          );
          await imgDir.create(recursive: true);
          final imgFile = File(
            '${imgDir.path}${Platform.pathSeparator}diagram.png',
          );
          await imgFile.writeAsBytes(apkgPng);
          final mdPath = '${tempDir.path}${Platform.pathSeparator}note.md';
          const md = '''
图片一 :: ![架构图](images/diagram.png)
图片二 :: ![[diagram.png|240]]
缺失图 :: ![缺少](images/missing.png)
''';

          // 原生端提供本地路径读取器
          final nativeResult = await parseMarkdownNotes(
            md,
            fileName: 'note.md',
            filePath: mdPath,
            localMediaReader: createLocalMarkdownMediaReader(mdPath),
          );
          final expectedKey = mediaKey(apkgPng);
          expect(nativeResult.media.length, 1);
          expect(nativeResult.media.single.id, expectedKey);
          expect(
            nativeResult.entries[0].source,
            '图片一\n---\n[Pic#ID/$expectedKey#]',
          );
          expect(
            nativeResult.entries[1].source,
            '图片二\n---\n[Pic#ID/$expectedKey#]',
          );
          expect(
            nativeResult.entries[2].source,
            contains(r'\[图片未找到：images/missing.png\]'),
          );
          expect(nativeResult.warnings.length, 1);
          expect(nativeResult.warnings.single, contains('images/missing.png'));

          final notes = await Directory('${tempDir.path}/vault/notes')
              .create(recursive: true);
          await Directory('${notes.parent.path}/.obsidian').create();
          final attachment = await File('${notes.parent.path}/diagram.png')
              .writeAsBytes(apkgPng);
          final reader = createLocalMarkdownMediaReader(
            '${notes.path}/note.md',
          )!;
          expect((await reader('../diagram.png'))?.bytes, apkgPng);
          expect((await reader(attachment.path))?.bytes, apkgPng);
          expect(await reader(imgFile.path), isNull);
          await File('${notes.path}/text.png').writeAsString('普通文本');
          expect(await reader('text.png'), isNull);

          // 模拟 Web 端（无本地读取器）
          final webResult = await parseMarkdownNotes(md, fileName: 'note.md');
          expect(webResult.media, isEmpty);
          expect(webResult.warnings.length, 3);
          for (final entry in webResult.entries) {
            expect(CardSyntaxParser().parse(entry.source).issues, isEmpty);
          }
        } finally {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });

  group('无侵入增量同步与保留 FSRS 状态及撤销', () {
    test('路径去重、同批勾选去重、三级匹配保留 FSRS 进度与撤销及排除项防错配', () async {
      // 1. 同名文件按路径匹配，手工卡只按源码去重
      {
        for (final course in ['物理', '数学', '物理']) {
          final parsed = await parseMarkdownNotes(
            '# 定义\n<!-- mecard-id: first -->\n第一题 :: $course\n\n第二题 :: $course',
            fileName: '复习.md',
            filePath: '/vault/$course/复习.md',
          );
          await store.syncMarkdownEntries('d1', parsed.entries);
        }
        final cards = await store.cards(deckId: 'd1');
        expect(cards, hasLength(4));
        for (final course in ['物理', '数学']) {
          expect(
            cards.where(
              (c) =>
                  c.noteSource?.path == '/vault/$course/复习.md' &&
                  c.source.endsWith(course),
            ),
            hasLength(2),
          );
        }
        final manual = StudyCard(
          id: 'manual',
          deckId: 'd1',
          source: 'Q\n---\nA',
          chapter: '期末',
          tags: ['重点'],
        );
        await store.putCard(manual);
        final parsed = await parseMarkdownNotes('Q :: A');
        expect(await store.syncMarkdownEntries('d1', parsed.entries), (
          added: 0,
          updated: 0,
          unchanged: 1,
        ));
        expect((await store.card(manual.id))!.toJson(), manual.toJson());
      }

      // 2. 同批源码去重随勾选变化，预览与写入一致
      await resetStore();
      {
        final parsed = await parseMarkdownNotes('# 甲\nQ :: A\n\n# 乙\nQ :: A');
        final entries = parsed.entries;
        final preview = await store.previewMarkdownSync('d1', entries);
        expect(preview.addedCount, 1);
        expect(preview.unchangedCount, 1);
        expect(
          (await store.previewMarkdownSync(
            'd1',
            entries,
            keepDuplicates: true,
          )).addedCount,
          2,
        );
        final selected = await store.previewMarkdownSync(
          'd1',
          entries,
          excludedIndices: {0},
        );
        expect(selected.items[1].kind, MarkdownSyncKind.added);
        expect(
          await store.syncMarkdownEntries('d1', entries, excludedIndices: {0}),
          (added: 1, updated: 0, unchanged: 0),
        );
        expect((await store.cards(deckId: 'd1')).single.chapter, '乙');
      }

      // 3. 按锚点、笔记位置、精确源码三级优先级匹配，修订保留 FSRS 进度且可撤销
      await resetStore();
      {
        const initialMd = '''---
tags: [物理]
---

# 力学
<!-- mecard-id: newton-2 -->
牛顿第二定律 :: F = ma

牛顿第一定律 :: 惯性定律

静止的物体 :: 合外力为零
''';

        final firstParse = await parseMarkdownNotes(
          initialMd,
          fileName: 'physics.md',
          filePath: '/vault/physics.md',
        );
        expect(firstParse.entries.length, 3);
        expect(firstParse.entries[0].noteSource.anchorId, 'newton-2');
        expect(firstParse.entries[0].source, isNot(contains('mecard-id')));

        final sync1 = await store.syncMarkdownEntries('d1', firstParse.entries);
        expect(sync1, (added: 3, updated: 0, unchanged: 0));

        final cardsAfterFirst = await store.cards(deckId: 'd1');
        expect(cardsAfterFirst.every((c) => c.plan == 'library'), isTrue);

        // 让锚点卡和无锚点卡都进入学习计划并产生真实 FSRS 学习记录与状态
        final anchorCard = cardsAfterFirst.firstWhere(
          (c) => c.noteSource?.anchorId == 'newton-2',
        );
        final locationCard = cardsAfterFirst.firstWhere(
          (c) => c.source.startsWith('牛顿第一定律'),
        );
        final studiedAt = DateTime(2026, 11, 20, 10);
        await store.enroll([anchorCard.id, locationCard.id], at: studiedAt);
        await store.prepareSession(at: studiedAt);
        await store.grade(RecallGrade.know, elapsedMs: 1200, at: studiedAt);
        await store.grade(RecallGrade.vague, elapsedMs: 1800, at: studiedAt);

        final studiedAnchorBefore = (await store.card(anchorCard.id))!;
        final studiedLocationBefore = (await store.card(locationCard.id))!;
        final historyAnchorBefore = await store.historyFor(anchorCard.id);
        expect(studiedAnchorBefore.state, isNotNull);
        expect(studiedAnchorBefore.dueAt, isNotNull);
        expect(historyAnchorBefore.length, 1);

        // 修改笔记：
        // 1) newton-2 改写题面且移动章节（依赖 ① anchorId 匹配）
        // 2) 牛顿第一定律 保持题面与标题不变、改写答案并加标签（依赖 ② file+heading+题面 匹配）
        // 3) 静止的物体 保持不变（命中 ③ 无变化）
        // 4) 新增一张卡
        const updatedMd = '''---
tags: [物理]
---

# 动力学
<!-- mecard-id: newton-2 -->
牛顿第二运动定律表达式 :: F = m a（矢量式）

# 力学
牛顿第一定律 :: 任何物体在不受外力时保持静止或匀速直线运动 #重要

静止的物体 :: 合外力为零

动能定理 :: 合外力做功等于动能变化量
''';

        final secondParse = await parseMarkdownNotes(
          updatedMd,
          fileName: 'physics.md',
          filePath: '/vault/physics.md',
        );
        final preview = await store.previewMarkdownSync(
          'd1',
          secondParse.entries,
        );
        expect(preview.addedCount, 1);
        expect(preview.updatedCount, 2);
        expect(preview.unchangedCount, 1);
        expect(preview.items[0].kind, MarkdownSyncKind.updated);
        expect(preview.items[0].matchedBy, MarkdownMatchBy.anchorId);
        expect(preview.items[1].kind, MarkdownSyncKind.updated);
        expect(preview.items[1].matchedBy, MarkdownMatchBy.noteLocation);
        expect(preview.items[2].kind, MarkdownSyncKind.unchanged);
        expect(preview.items[3].kind, MarkdownSyncKind.added);

        final sync2 = await store.syncMarkdownEntries(
          'd1',
          secondParse.entries,
        );
        expect(sync2, (added: 1, updated: 2, unchanged: 1));

        // 校验修订卡完整保留 FSRS 记忆状态、计划状态与复习历史
        final anchorAfter = (await store.card(anchorCard.id))!;
        expect(anchorAfter.source, '牛顿第二运动定律表达式\n---\nF = m a（矢量式）');
        expect(anchorAfter.chapter, '动力学');
        expect(anchorAfter.plan, studiedAnchorBefore.plan);
        expect(anchorAfter.state, studiedAnchorBefore.state);
        expect(anchorAfter.dueAt, studiedAnchorBefore.dueAt);
        expect(anchorAfter.lastReview, studiedAnchorBefore.lastReview);
        expect(anchorAfter.firstLearned, studiedAnchorBefore.firstLearned);
        expect((await store.historyFor(anchorCard.id)).length, 1);

        final locationAfter = (await store.card(locationCard.id))!;
        expect(locationAfter.tags, ['物理', '重要']);
        expect(locationAfter.state, studiedLocationBefore.state);
        expect(locationAfter.dueAt, studiedLocationBefore.dueAt);

        // 校验复用 cardUpdateUndo 撤销能力，撤销后恢复内容且继续保留学习状态
        final undoMeta = await store.cardUpdateUndo('d1');
        expect(undoMeta, isNotNull);
        expect(undoMeta!.count, 2);
        final undoResult = await store.undoCardUpdates('d1');
        expect(undoResult, (restored: 2, skipped: 0));

        final anchorRestored = (await store.card(anchorCard.id))!;
        expect(anchorRestored.source, studiedAnchorBefore.source);
        expect(anchorRestored.chapter, studiedAnchorBefore.chapter);
        expect(anchorRestored.noteSource, studiedAnchorBefore.noteSource);
        expect(anchorRestored.state, studiedAnchorBefore.state);
        expect(anchorRestored.dueAt, studiedAnchorBefore.dueAt);
      }

      // 4. 排除项与无变化项保留匹配占用，不会导致后续条目错配覆写原卡且统计准确
      await resetStore();
      {
        // 初始导入一张带锚点的已有卡 X
        final first = await parseMarkdownNotes(
          '# 第一章\n<!-- mecard-id: dup-1 -->\n原题 :: 原答案',
          fileName: 'dup.md',
        );
        expect(await store.syncMarkdownEntries('d1', first.entries), (
          added: 1,
          updated: 0,
          unchanged: 0,
        ));
        final originalCard = (await store.cards(deckId: 'd1')).single;

        // 场景 A：第 0 条无变化命中卡 X，第 1 条复用同锚点但在预览中应判为新增；
        // 执行时卡 X 不能被第 1 条覆写，且 result.unchanged 应为 1。
        final sameAndExtra = await parseMarkdownNotes(
          '# 第一章\n'
          '<!-- mecard-id: dup-1 -->\n'
          '原题 :: 原答案\n\n'
          '<!-- mecard-id: dup-1 -->\n'
          '新题 :: 新答案',
          fileName: 'dup.md',
        );
        final previewA = await store.previewMarkdownSync(
          'd1',
          sameAndExtra.entries,
        );
        expect(previewA.items[0].kind, MarkdownSyncKind.unchanged);
        expect(previewA.items[1].kind, MarkdownSyncKind.added);

        final resultA = await store.syncMarkdownEntries(
          'd1',
          sameAndExtra.entries,
        );
        expect(resultA, (added: 1, updated: 0, unchanged: 1));
        expect((await store.card(originalCard.id))!.source, '原题\n---\n原答案');
        expect((await store.cards(deckId: 'd1')).length, 2);

        // 场景 B：用户在预览中排除第 0 条修订（命中原卡），仅保留第 1 条（新卡）；
        // 原卡必须保持未修改，不能被第 1 条错配覆写。
        await store.putDeck(DeckData(id: 'd2', name: '排除测试'));
        await store.syncMarkdownEntries('d2', first.entries);
        final d2Original = (await store.cards(deckId: 'd2')).single;

        final excludeCase = await parseMarkdownNotes(
          '# 第一章\n'
          '<!-- mecard-id: dup-1 -->\n'
          '原题 :: 想排除的修订答案\n\n'
          '<!-- mecard-id: dup-1 -->\n'
          '独立新题 :: 独立新答案',
          fileName: 'dup.md',
        );
        final previewB = await store.previewMarkdownSync(
          'd2',
          excludeCase.entries,
        );
        expect(previewB.items[0].kind, MarkdownSyncKind.updated);
        expect(previewB.items[1].kind, MarkdownSyncKind.added);

        final resultB = await store.syncMarkdownEntries(
          'd2',
          excludeCase.entries,
          excludedIndices: const {0},
        );
        expect(resultB, (added: 1, updated: 0, unchanged: 0));
        expect((await store.card(d2Original.id))!.source, '原题\n---\n原答案');
        final d2Cards = await store.cards(deckId: 'd2');
        expect(d2Cards.length, 2);
        expect(d2Cards.any((c) => c.source == '独立新题\n---\n独立新答案'), isTrue);
      }
    });
  });

  group('UI 接入验证', () {
    testWidgets('导入页支持 Markdown 粘贴预览与增量同步，卡片详情展示来源笔记', (tester) async {
      await tester.pumpWidget(MecardApp(store: store));
      await tester.pumpAndSettle();

      // 进入导入页并切换到 Markdown 页签
      await tester.tap(find.text('牌组').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('笔记牌组').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入'));
      await tester.pumpAndSettle();

      await tester.drag(find.text('Markdown').first, const Offset(0, -60));
      await tester.pumpAndSettle();
      expect(find.text('选择 Markdown 文件（.md）'), findsNothing);
      await tester.ensureVisible(find.text('Markdown').first);
      await tester.tap(find.text('Markdown').first);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField).first,
        '# 第一章\n<!-- mecard-id: ui-1 -->\n光速是多少 :: 约 3×10^8 m/s',
      );
      await tester.tap(find.text('预览卡片'));
      await tester.pumpAndSettle();

      expect(find.text('新增 1 张'), findsOneWidget);
      expect(find.text('修订 0 张'), findsOneWidget);
      expect(find.text('导入 1 张卡片'), findsOneWidget);

      await tester.tap(find.text('导入 1 张卡片'));
      await tester.pumpAndSettle();

      final cards = await store.cards(deckId: 'd1');
      expect(cards.length, 1);
      expect(cards.single.noteSource?.anchorId, 'ui-1');
      expect(cards.single.noteSource?.heading, '第一章');

      // 再次通过 Markdown 页签同步同一锚点卡片，验证 Diff 预览与修订按钮
      await tester.tap(find.text('导入'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Markdown').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        '# 第一章\n<!-- mecard-id: ui-1 -->\n真空中的光速 :: 精确值 299792458 m/s',
      );
      await tester.tap(find.text('预览卡片'));
      await tester.pumpAndSettle();
      expect(find.text('修订 1 张'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('修改后'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('修改前'), findsOneWidget);
      expect(find.text('修改后'), findsOneWidget);
      expect(find.text('修订 1 张卡片'), findsOneWidget);
      await tester.tap(find.text('修订 1 张卡片'));
      await tester.pumpAndSettle();

      final updatedCards = await store.cards(deckId: 'd1');
      expect(updatedCards.length, 1);
      expect(updatedCards.single.source, '真空中的光速\n---\n精确值 299792458 m/s');

      // 点开卡片详情验证来源笔记区块及操作按钮
      await tester.tap(find.textContaining('真空中的光速').first);
      await tester.pumpAndSettle();

      expect(find.text('来源笔记'), findsOneWidget);
      expect(find.textContaining('来源笔记：第一章'), findsOneWidget);
      expect(find.text('锚点：ui-1'), findsOneWidget);
      expect(find.text('复制位置'), findsOneWidget);
      expect(find.text('打开笔记'), findsOneWidget);
    });
  });

  group('目录批量扫描与一键重同步', () {
    test('scanLocalMarkdownFolder 忽略隐藏与 .obsidian 目录，parseLocalMarkdownFiles 保留来源与相对图片', () async {
      final root = await Directory.systemTemp.createTemp('mecard_vault_');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      await Directory(p.join(root.path, '.obsidian')).create();
      await File(p.join(root.path, '.obsidian', 'ignored.md'))
          .writeAsString('忽略 :: 不应读取');
      await Directory(p.join(root.path, 'notes')).create();
      await File(p.join(root.path, 'notes', 'diagram.png'))
          .writeAsBytes(apkgPng);
      final noteA = File(p.join(root.path, 'a.md'));
      final noteB = File(p.join(root.path, 'notes', 'b.md'));
      await noteA.writeAsString('# 总论\n<!-- mecard-id: k-1 -->\n熵 :: 混乱度度量');
      await noteB.writeAsString('# 图示\n结构图 ![[diagram.png]] :: 见图');

      final scanned = await scanLocalMarkdownFolder(root.path);
      expect(scanned, [noteA.path, noteB.path]);

      final parsed = await parseLocalMarkdownFiles(scanned, title: '我的笔记库');
      expect(parsed.entries, hasLength(2));
      expect(parsed.media, hasLength(1));
      expect(parsed.entries[0].noteSource.path, noteA.path);
      expect(parsed.entries[0].noteSource.anchorId, 'k-1');
      expect(parsed.entries[1].noteSource.path, noteB.path);

      await store.syncMarkdownEntries(
        'd1',
        parsed.entries,
        media: parsed.media,
      );
      await store.setDeckNoteFolder('d1', root.path);
      expect((await store.deck('d1'))!.noteFolder, root.path);
      expect(await store.linkedMarkdownPaths('d1'), [noteA.path, noteB.path]);

      // 原笔记修改后重读，增量修订保留卡片 ID
      final beforeId = (await store.cards(deckId: 'd1'))
          .firstWhere((c) => c.noteSource?.anchorId == 'k-1')
          .id;
      await noteA.writeAsString(
        '# 总论\n<!-- mecard-id: k-1 -->\n熵 :: 系统无序度的状态函数',
      );
      final reread = await parseLocalMarkdownFiles(
        await store.linkedMarkdownPaths('d1'),
      );
      final res = await store.syncMarkdownEntries(
        'd1',
        reread.entries,
        media: reread.media,
      );
      expect(res, (added: 0, updated: 1, unchanged: 1));
      expect((await store.card(beforeId))!.source, contains('系统无序度的状态函数'));

      await store.setDeckNoteFolder('d1', '');
      expect((await store.deck('d1'))!.noteFolder, isEmpty);
    });
  });
}
