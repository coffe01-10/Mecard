import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/content/card_syntax.dart';
import 'package:mecard/content/image_mask.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/data/library_health.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/domain/recall_grade.dart';
import 'package:mecard/ui/app.dart';
import 'package:mecard/ui/glass/dialog.dart';

import 'support/ui_test_harness.dart';

class _PausedReadDatabase extends AppDatabase {
  _PausedReadDatabase() : super(NativeDatabase.memory());

  final emptyCardsRead = Completer<void>();
  final resumeDeletion = Completer<void>();

  @override
  Future<List<Map<String, dynamic>>> rows(
    String sql, [
    List<Object> args = const [],
  ]) async {
    final result = await super.rows(sql, args);
    if (sql.startsWith('SELECT id, source, json_extract')) {
      emptyCardsRead.complete();
      await resumeDeletion.future;
    }
    return result;
  }
}

Future<AppStore> _openLibrary() async {
  final harness = UiStoreHarness();
  addTearDown(harness.close);
  final store = await harness.openDefault();
  await store.putDeck(DeckData(id: 'health', name: '体检测试牌组'));
  return store;
}

Future<void> _put(
  AppStore store,
  String id,
  String source, {
  String mnemonic = '',
}) => store.putCard(
  StudyCard(id: id, deckId: 'health', source: source, mnemonic: mnemonic),
);

void main() {
  test('五类健康隐患批量扫描与悬空引用修复（含排期保留、选择题保护与表格转义 ID）', () async {
    // 1. 批量识别五类问题，准确定位嵌套媒体并排除正常卡
    {
      final store = await _openLibrary();
      await _put(store, 'normal', '地理知识\n---\n卡片答案');
      await _put(store, 'deleted', '将被删除的目标');
      await store.deleteCards(['deleted']);
      await _put(store, 'syntax', '拼写练习\n{{type::}}');
      const mask = ImageMaskData(
        mediaId: 'missing-mask',
        rects: [ImageMaskRect(group: '1', x: .1, y: .1, width: .3, height: .3)],
      );
      await _put(
        store,
        'media',
        ':::center\n![](media:missing-image)\n:::\n'
            '![旁白](audio:missing-audio)\n${mask.toMarkup()}',
      );
      await _put(
        store,
        'reference',
        '[有效引用](card:normal) [已删目标](card:deleted) [未知目标](card:unknown)',
      );
      await _put(store, 'empty', ' \n\t ');
      await store.addMedia('未引用图片.png', Uint8List(7), id: 'orphan');
      await store.addMedia('在用图片.png', onePixelPng, id: 'used');
      await _put(
        store,
        'used',
        r'\![](media:示例) 和 `[说明](card:示例)`'
            '\n![](media:used)\n---\n{{type::地图}}',
      );

      final started = DateTime.now();
      final report = await scanLibraryHealth(store);
      expect(report.scannedCardCount, 6);
      expect(report.scannedAt.isBefore(started), isFalse);
      expect(report.isHealthy, isFalse);
      expect(report.totalIssues, 5);
      expect(report.syntaxIssues.single.cardId, 'syntax');
      expect(report.syntaxIssues.single.deckName, '体检测试牌组');
      expect(report.syntaxIssues.single.preview, contains('拼写练习'));
      expect(report.syntaxIssues.single.issues, hasLength(1));
      expect(report.missingMediaCards.single.cardId, 'media');
      expect(report.missingMediaCards.single.mediaIds, [
        'missing-image',
        'missing-audio',
        'missing-mask',
      ]);
      expect(report.brokenReferenceCards.single.cardId, 'reference');
      expect(report.brokenReferenceCards.single.targetIds, [
        'deleted',
        'unknown',
      ]);
      expect(report.emptyCards.single.cardId, 'empty');
      expect(report.orphanMediaCount, 1);
      expect(report.orphanMediaBytes, 7);
    }

    // 2. 去除悬空标记保留显示文本、换行、有效标记和字面示例
    {
      const examples = r'\[转义示例](card:absent) `[代码示例](card:absent)` $[a]$';
      const source =
          '$examples\r\n'
          ':::center\n[有效引用](card:exists)、[保留\\[说明\\]](card:absent)[](card:absent)\n:::\r\n'
          '> [引文](card:absent)\r\n'
          '| [表头](card:absent) | 标题 |\r\n'
          '| --- | --- |\r\n'
          '| [正文](card:exists) | [表格](card:absent) |';
      const expected =
          '$examples\r\n'
          ':::center\n[有效引用](card:exists)、保留\\[说明\\]\n:::\r\n'
          '> 引文\r\n'
          '| 表头 | 标题 |\r\n'
          '| --- | --- |\r\n'
          '| [正文](card:exists) | 表格 |';
      expect(stripBrokenReferences(source, {'exists'}), expected);
      expect(stripBrokenReferences(expected, {'exists'}), expected);
    }

    // 3. 修复保留到期时间、稳定度、复习次数和扫描后恢复的引用
    {
      final store = await _openLibrary();
      await _put(store, 'valid', '有效目标');
      const state = MemoryState(difficulty: 4, stability: 12);
      final reviewedAt = DateTime(2026, 7, 1);
      final due = DateTime(2026, 7, 13);
      final card = StudyCard(
        id: 'repair',
        deckId: 'health',
        source:
            '[有效](card:valid) [后来恢复](card:restore) '
            '[保留文字](card:absent)\n---\n{{c1::答案}}',
        state: state.toJsonString(),
        dueAt: due,
        lastReview: reviewedAt,
        firstLearned: reviewedAt,
        plan: 'active',
      );
      await store.putCard(card);
      await store.db.customStatement(
        'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
        [
          'review',
          card.id,
          card.deckId,
          reviewedAt.millisecondsSinceEpoch,
          RecallGrade.know.appCode,
          'formal',
          800,
          '{}',
        ],
      );
      final history = await store.historyFor(card.id);
      final report = await scanLibraryHealth(store);
      await _put(store, 'restore', '已恢复的目标');
      expect(await fixBrokenReferences(store, report), 1);
      final fixed = (await store.card(card.id))!;
      expect(
        fixed.source,
        '[有效](card:valid) [后来恢复](card:restore) 保留文字\n---\n{{c1::答案}}',
      );
      expect(fixed.dueAt, due);
      expect(fixed.state, card.state);
      expect(MemoryState.read(fixed.state)?.stability, 12);
      expect(fixed.lastReview, reviewedAt);
      expect(history, hasLength(1));
      expect(await store.historyFor(card.id), history);
      expect(await fixBrokenReferences(store, report), 0);
      expect((await scanLibraryHealth(store)).isHealthy, isTrue);
    }

    // 4. 悬空引用显示的分隔线保留为文字，自动修复跳过会损坏的选择题
    {
      final store = await _openLibrary();
      const separator = '[---](card:gone)\n---\n真正的答案';
      const choice = '判断题\n:::choice\n* [](card:gone)\n- 另一个选项\n:::';
      await _put(store, 'separator', separator);
      await _put(store, 'choice', choice);

      final report = await scanLibraryHealth(store);
      expect(report.brokenReferenceCards, hasLength(2));
      expect(await fixBrokenReferences(store, report), 1);
      final fixed = (await store.card('separator'))!.source;
      expect(fixed, isNot(contains('(card:')));
      final parsed = CardSyntaxParser().parse(fixed);
      expect(parsed.issues, isEmpty);
      expect(parsed.nodes.where((node) => node.kind == 'answer'), hasLength(1));
      expect(parsed.questionText.trim(), '---');
      expect(parsed.answerText.trim(), '真正的答案');
      final fixedChoice = (await store.card('choice'))!.source;
      expect(fixedChoice, choice);
      final parsedChoice = CardSyntaxParser().parse(fixedChoice);
      expect(parsedChoice.issues, isEmpty);
      expect(
        parsedChoice.questionChoices.single.choice!.options.first.correct,
        isTrue,
      );
    }

    // 5. 表格修复按单元格解析出的 ID 保留有效引用
    {
      final store = await _openLibrary();
      await _put(store, 'a|b', '有效目标');
      const source =
          '| 左列 | 右列 |\n'
          '| --- | --- |\n'
          r'| [有效](card:a\|b) | [失效](card:missing) |';
      await _put(store, 'table', source);

      final report = await scanLibraryHealth(store);
      expect(report.brokenReferenceCards.single.targetIds, ['missing']);
      expect(await fixBrokenReferences(store, report), 1);
      expect(
        (await store.card('table'))!.source,
        source.replaceFirst('[失效](card:missing)', '失效'),
      );
      expect((await scanLibraryHealth(store)).isHealthy, isTrue);
    }
  });

  test('孤立媒体回收（含模板/草稿/撤销/遮挡空格 ID）与空卡复查删除', () async {
    // 1. 回收孤立媒体，保留卡片、模板、草稿和撤销记录引用的媒体
    {
      final store = await _openLibrary();
      const retained = ['used', 'template', 'draft', 'undo', 'update-undo'];
      for (final id in [...retained, 'orphan']) {
        await store.addMedia('图片.png', onePixelPng, id: id);
      }
      await _put(store, 'image', '![](media:used)');
      await store.saveCustomCardTemplate(
        name: '含图模板',
        content: '![](media:template)',
      );
      await store.setSetting(
        'draft:health',
        jsonEncode({'source': '![](media:draft)'}),
      );
      await store.setSetting(
        'undo',
        jsonEncode({
          'card': {'source': '![](media:undo)'},
        }),
      );
      await store.setSetting(
        'cardUpdateUndo:health',
        jsonEncode({
          'cards': [
            {
              'before': {'source': '![](media:update-undo)'},
            },
          ],
        }),
      );
      expect((await scanLibraryHealth(store)).orphanMediaCount, 1);
      expect(await cleanOrphanMedia(store), 1);
      expect(await store.media('orphan'), isNull);
      for (final id in retained) {
        expect(await store.media(id), onePixelPng);
      }
      final report = await scanLibraryHealth(store);
      expect(report.orphanMediaCount, 0);
      expect(report.orphanMediaBytes, 0);
    }

    // 2. 孤立媒体扫描与回收保留普通图片和遮挡实际使用的 ID
    {
      final store = await _openLibrary();
      await store.addMedia('配图.png', onePixelPng, id: 'photo');
      await store.addMedia('遮挡.png', onePixelPng, id: 'mask');
      await store.addMedia('未引用.png', Uint8List(9), id: ' mask ');
      const mask = ImageMaskData(
        mediaId: ' mask ',
        rects: [ImageMaskRect(group: '1', x: .1, y: .1, width: .3, height: .3)],
      );
      const image = '![](media: photo )';
      await _put(store, 'picture', image);
      await _put(store, 'masked', mask.toMarkup());
      expect(remapMediaIds(image, {'photo': 'new'}), '![](media:new)');

      final report = await scanLibraryHealth(store);
      expect(report.missingMediaCards, isEmpty);
      expect(report.orphanMediaCount, 1);
      expect(report.orphanMediaBytes, 9);
      expect(await cleanOrphanMedia(store), 1);
      expect(await store.media('photo'), onePixelPng);
      expect(await store.media('mask'), onePixelPng);
    }

    // 3. 删除空卡前重查正文，保留后来补全的卡和只有交互或引用的卡
    {
      final store = await _openLibrary();
      await _put(store, 'blank', ' \t\n');
      await _put(store, 'formatting', ':::center\n \n:::\n---\n');
      await _put(store, 'edited', '');
      await _put(store, 'mnemonic', ' \n ', mnemonic: '  山高月小  ');
      await _put(store, 'new-mnemonic', '', mnemonic: ' \t ');
      await _put(store, 'text', '有效正文');
      await _put(store, 'quiz', '{{type::地图}}');
      await _put(store, 'link', '[](card:text)');
      final report = await scanLibraryHealth(store);
      final ids = [for (final card in report.emptyCards) card.cardId];
      expect(ids, ['blank', 'formatting', 'edited', 'new-mnemonic']);
      await _put(store, 'edited', '确认删除前补充的内容');
      await _put(store, 'new-mnemonic', '', mnemonic: '确认删除前补充的口诀');
      expect(
        await deleteEmptyCards(store, [
          ...ids,
          'text',
          'quiz',
          'link',
          'mnemonic',
          'missing',
        ]),
        2,
      );
      expect(await store.card('blank'), isNull);
      expect(await store.card('formatting'), isNull);
      expect((await store.card('edited'))?.source, '确认删除前补充的内容');
      expect((await store.card('mnemonic'))?.mnemonic.trim(), '山高月小');
      expect((await store.card('new-mnemonic'))?.mnemonic, '确认删除前补充的口诀');
      expect((await scanLibraryHealth(store)).isHealthy, isTrue);
    }
  });

  test('空卡复查与删除之间不会穿插另一笔卡片写入', () async {
    final db = _PausedReadDatabase();
    final store = AppStore(db, loadOfficialDecks: false);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await store.initialize(legacy: const {});
    await store.putDeck(DeckData(id: 'health', name: '体检测试牌组'));
    await _put(store, 'blank', '');

    final deletion = deleteEmptyCards(store, ['blank']);
    await db.emptyCardsRead.future;
    final edit = _put(store, 'blank', '并发补充的内容');
    final editBeforeDeletion = await Future.any([
      edit.then((_) => true),
      Future.delayed(Duration.zero, () => false),
    ]);
    db.resumeDeletion.complete();
    expect(await deletion, 1);
    await edit;

    expect(editBeforeDeletion, isFalse);
    expect((await store.card('blank'))?.source, '并发补充的内容');
    expect(await db.rows('SELECT entity_id FROM deleted_entities'), isEmpty);
  });

  testWidgets('360×640 与 320×568 大字号下可逐项修复，返回入口即时刷新', (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    for (final size in [const Size(360, 640), const Size(320, 568)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;

      final store = await _openLibrary();
      final reducedMotion = size.width == 320;
      store.updatePreferences((preferences) {
        preferences.theme = reducedMotion ? 'dark' : 'light';
        preferences.reduceMotion = reducedMotion;
      });
      await _put(store, 'broken', '[保留这段正文](card:absent)');
      await _put(store, 'blank', '\n---\n');
      await store.addMedia('未用图片.png', onePixelPng, id: 'orphan');

      Future<void> tapVisible(Finder finder) async {
        await centerInView(tester, finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      final entry = find.text('资料库健康体检');
      final back = find.byIcon(Icons.arrow_back_rounded).last;
      final oldSummary = find.text('已发现 3 项待处理');
      await tester.pumpWidget(MecardApp(key: ValueKey(size), store: store));
      await tester.pumpAndSettle();
      await tester.tap(find.text('设置').last);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('资料与备份'), 120);
      await tapVisible(find.text('资料与备份'));
      expect(find.text('检查语法、断链与空卡'), findsOneWidget);
      await tapVisible(entry);
      expect(find.text('发现 3 项隐患'), findsOneWidget);
      await tapVisible(back);
      expect(oldSummary, findsOneWidget);
      await tapVisible(entry);

      await tapVisible(find.text('一键清理悬空引用（保留文本）'));
      expect(find.text('发现 2 项隐患'), findsOneWidget);
      expect((await store.card('broken'))?.source, '保留这段正文');
      await tapVisible(find.text('一键回收空间'));
      expect(find.text('发现 1 项隐患'), findsOneWidget);
      expect(await store.media('orphan'), isNull);

      final clear = find.text('清理全部空卡');
      final dialog = find.byType(GlassAlertDialog);
      Finder dialogAction(String label) =>
          find.descendant(of: dialog, matching: find.text(label));
      await tapVisible(clear);
      expect(dialog, findsOneWidget);
      await tapVisible(dialogAction('取消'));
      expect(await store.card('blank'), isNotNull);
      await tapVisible(clear);
      await tapVisible(dialogAction('确认删除'));
      expect(await store.card('blank'), isNull);
      expect(find.text('全部健康'), findsOneWidget);
      expect(find.text('资料库很健康'), findsOneWidget);

      final healthy = find.text('资料库状态健康');
      await tester.tap(back);
      await tester.pump();
      for (var frame = 0; frame <= 3; frame++) {
        if (frame > 0) await tester.pump(const Duration(milliseconds: 60));
        for (final count in [3, 2, 1]) {
          expect(
            find.text('已发现 $count 项待处理', skipOffstage: false),
            findsNothing,
          );
        }
      }
      if (!reducedMotion) {
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('row-expand-card')),
            matching: healthy,
          ),
          findsOneWidget,
        );
      }
      await tester.pumpAndSettle();
      expect(healthy, findsOneWidget);
      await _put(store, 'external-change', '[新增断链](card:absent)');
      await tester.pumpAndSettle();
      expect(healthy, findsNothing);
      expect(find.text('检查语法、断链与空卡'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
