import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart' show Math;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/ui/app.dart';
import 'package:mecard/ui/content_view.dart';
import 'package:mecard/ui/glass/dialog.dart';
import 'package:mecard/ui/glass/switch.dart';
import 'package:mecard/ui/image_mask_view.dart';
import 'package:mecard/ui/scratchpad.dart';

import 'support/ui_test_harness.dart';

void main() {
  final harness = UiStoreHarness();
  late InteractionStore store;
  final deck = DeckData(id: 'exam', name: '模考测试牌组');

  setUp(() async {
    store = await harness.openObserved();
    await store.putDeck(deck);
  });
  tearDown(harness.close);

  Future<void> put(
    String id,
    String source, {
    String chapter = '',
    List<String> tags = const [],
    bool favorite = false,
    String plan = 'library',
  }) => store.putCard(
    StudyCard(
      id: id,
      deckId: deck.id,
      source: source,
      chapter: chapter,
      tags: tags,
      favorite: favorite,
      plan: plan,
      state: const MemoryState(difficulty: 4, stability: 7).toJsonString(),
      dueAt: DateTime(2027, 1, 10),
    ),
  );

  Future<void> openSetup(WidgetTester tester, {Duration? timeLimit}) async {
    await tester.pumpWidget(MecardApp(store: store));
    await tester.pumpAndSettle();
    if (timeLimit == null) {
      await _openFromPalette(tester, 'exam');
    } else {
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push<void>(
            MaterialPageRoute<void>(
              builder: (_) => examQuizSetupForTesting(
                store: store,
                deck: deck,
                customDuration: timeLimit,
              ),
            ),
          );
      await tester.pumpAndSettle();
    }
  }

  Future<void> resetExamStore(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await harness.close();
    store = await harness.openObserved();
    await store.putDeck(deck);
  }

  testWidgets('专项练习条件沿用、Ctrl+K 入口与开始防重入', (tester) async {
    // 1. 专项练习沿用范围、章节和标签，命中为零时禁用开始
    {
      await put(
        'picked',
        '选中的卡片',
        chapter: '第一章',
        tags: ['重点'],
        favorite: true,
      );
      await put(
        'other-chapter',
        '另一章',
        chapter: '第二章',
        tags: ['重点'],
        favorite: true,
      );
      await put(
        'other-tag',
        '另一标签',
        chapter: '第一章',
        tags: ['拓展'],
        favorite: true,
      );
      await put('other-focus', '未收藏', chapter: '第一章', tags: ['重点']);

      await tester.pumpWidget(MecardApp(store: store));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('牌组').last);
      await _tap(tester, find.text(deck.name));
      await _tap(tester, find.byTooltip('专项练习'));
      await _choose(tester, '全部卡片', '收藏卡片');
      await _choose(tester, '所有章节', '第一章');
      await _choose(tester, '所有标签', '重点');
      await _tap(tester, find.text('限时模考'), scroll: true);

      expect(find.text('收藏卡片'), findsOneWidget);
      expect(find.text('第一章'), findsOneWidget);
      expect(find.text('重点'), findsOneWidget);
      expect(find.text('当前条件共命中 1 张卡片'), findsOneWidget);
      await _choose(tester, '重点', '拓展');
      expect(find.text('当前条件共命中 1 张卡片'), findsOneWidget);
      await _choose(tester, '第一章', '第二章');
      expect(find.text('当前条件共命中 0 张卡片'), findsOneWidget);
      final start = find.widgetWithText(FilledButton, '开始模考');
      expect(tester.widget<FilledButton>(start).onPressed, isNull);
    }

    // 2. Ctrl+K 支持五个模考关键词并可选择牌组
    await resetExamStore(tester);
    {
      await put('card', '题面\n---\n标准答案');
      final other = DeckData(id: 'other', name: '另一套试卷');
      await store.putDeck(other);
      await tester.pumpWidget(MecardApp(store: store));
      await tester.pumpAndSettle();

      await _showPalette(tester);
      for (final word in ['模考', '考试', '测验', 'exam', 'quiz']) {
        await tester.enterText(_paletteSearch, word);
        await tester.pump(const Duration(milliseconds: 180));
        await tester.pumpAndSettle();
        expect(find.text('限时模考'), findsOneWidget, reason: word);
      }
      await _tap(tester, find.text('限时模考'));
      expect(find.text('选择模考牌组'), findsOneWidget);
      await _tap(tester, _inDialog(deck.name));
      expect(find.text('当前条件共命中 1 张卡片'), findsOneWidget);
    }

    // 3. 开始模考同步防重入，退出配置后不再推入考场
    await resetExamStore(tester);
    {
      await put('card', '题面\n---\n答案');
      await openSetup(tester, timeLimit: const Duration(minutes: 10));
      final gate = Completer<void>();
      store.cardsGate = gate;
      final queries = store.cardQueries;
      final start = tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '开始模考'))
          .onPressed!;
      start();
      start();
      expect(store.cardQueries, queries + 1);

      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      navigator.pop();
      gate.complete();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('第 1 / 1 题'), findsNothing);
      expect(find.byType(ContentView), findsNothing);
    }
  });

  testWidgets('混合模考保活作答并通过答题卡交卷、复盘、纳入计划和重考', (tester) async {
    await put(
      'choice',
      '选择天体 [Ref#ID/choice#参考卡]\n'
          '[Choice#fixed,multi#\n* 水星\n- 月球\n* 火星\n]\n---\n选择题解析',
    );
    await put('type', '拼写题题干\n[Type#hint/英语单词#quartz]\n---\n拼写题解析');
    await put('subjective', '主观题题干\n---\n主观标准答案');
    await put('blank', '保留未答题\n---\n未答题标准答案');
    await put(
      'match',
      '连线题题干\n[Match#fixed#\n甲类 => 一组\n乙类 => 二组\n]\n---\n匹配题解析',
      plan: 'active',
    );
    final cards = await store.cards(deckId: deck.id);
    Future<Map<String, (DateTime?, double?, double?, int)>> scheduling() async {
      final snapshots = <String, (DateTime?, double?, double?, int)>{};
      for (final initial in cards) {
        final card = (await store.card(initial.id))!;
        final memory = MemoryState.read(card.state);
        // 本项目以正式/导入复习历史条数表示累计复习次数。
        final reps = (await store.historyFor(card.id)).length;
        snapshots[card.id] = (
          card.dueAt,
          memory?.stability,
          memory?.difficulty,
          reps,
        );
      }
      return snapshots;
    }

    final before = await scheduling();

    await openSetup(tester);
    await _start(tester);
    expect(find.text('第 1 / 5 题'), findsOneWidget);
    expect(find.byType(ContentView, skipOffstage: false), findsOneWidget);
    expect(
      tester.widget<ContentView>(find.byType(ContentView)).revealed,
      isFalse,
    );
    expect(find.byTooltip('预览引用卡片'), findsNothing);
    expect(find.text('选择题解析', findRichText: true), findsNothing);

    await _tap(tester, find.text('水星'));
    expect(find.text('答题卡 1 / 5'), findsOneWidget);
    expect(find.text('正确答案：A、C'), findsNothing);
    await _tap(tester, find.text('火星'));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pumpAndSettle();
    expect(find.byTooltip('取消待复查 · 按 M'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.pumpAndSettle();
    final canvas = find.byKey(const ValueKey('scratchpad-canvas'));
    await tester.drag(canvas, const Offset(50, 35));
    await tester.pumpAndSettle();
    ScratchpadOverlay scratchpad() =>
        tester.widget<ScratchpadOverlay>(find.byType(ScratchpadOverlay));
    expect(scratchpad().controller.hasStrokes, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.pumpAndSettle();
    expect(canvas, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('第 2 / 5 题'), findsOneWidget);
    expect(scratchpad().controller.hasStrokes, isFalse);
    expect(find.text('quartz', findRichText: true), findsNothing);

    final input = find.widgetWithText(TextField, '英语单词');
    await tester.enterText(input, 'wrong');
    await tester.pumpAndSettle();
    expect(find.text('答题卡 2 / 5'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('第 2 / 5 题'), findsOneWidget, reason: '输入框优先处理方向键');
    await _tap(tester, find.text('上一题'));
    for (final option in ['水星', '火星']) {
      expect(
        find.ancestor(
          of: find.text(option),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.selected == true,
          ),
        ),
        findsWidgets,
      );
    }

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('退出模考？'), findsOneWidget);
    await _tap(tester, find.text('取消'));

    await _tap(tester, find.text('下一题'));
    expect(tester.widget<TextField>(input).controller!.text, 'wrong');
    await _tap(tester, find.text('下一题'));
    expect(find.text('主观标准答案', findRichText: true), findsNothing);
    await _tap(tester, find.text('模糊').hitTestable());
    expect(find.text('答题卡 3 / 5'), findsOneWidget);
    await _tap(tester, find.text('模糊').hitTestable());
    expect(find.text('答题卡 2 / 5'), findsOneWidget);
    await _tap(tester, find.text('模糊').hitTestable());

    await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == '第 1 题，已答，待复查',
      ),
      findsOneWidget,
    );
    await _tap(tester, _inDialog('5'));
    expect(find.text('第 5 / 5 题'), findsOneWidget);
    for (final option in ['甲类', '二组', '乙类', '一组']) {
      await _tap(tester, find.text(option));
    }
    expect(find.text('选项匹配 · 已配对 2 / 2'), findsOneWidget);
    await _tap(tester, find.text('上一题'));
    await _tap(tester, find.text('下一题'));
    expect(find.text('选项匹配 · 已配对 2 / 2'), findsOneWidget);
    expect(find.text('匹配题解析', findRichText: true), findsNothing);
    expect(await scheduling(), before);

    await _tap(tester, find.text('答题卡 4 / 5'));
    await _tap(tester, _inDialog('提前交卷'));
    expect(find.text('还有 1 题未作答，确认交卷？'), findsOneWidget);
    await _tap(tester, _inDialog('交卷'));
    expect(find.text('模考成绩单'), findsOneWidget);
    for (final label in ['得分率 20%', '答对 1', '模糊 1', '答错 2', '未答 1']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('答对 · 待复查'), findsOneWidget);
    expect(find.text('主观标准答案', findRichText: true), findsNothing);
    await _tap(tester, find.text('仅错题与待巩固'), scroll: true);
    expect(find.text('第 1 题'), findsNothing);
    await _tap(tester, find.text('第 3 题'), scroll: true);
    expect(
      tester.widget<ContentView>(find.byType(ContentView)).revealed,
      isTrue,
    );
    expect(find.text('主观标准答案', findRichText: true), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await _tap(tester, find.text('加入学习计划'), scroll: true);
    expect(find.text('已将 1 张错题加入学习计划'), findsOneWidget);
    expect((await store.card('type'))!.plan, 'active');
    expect((await store.card('match'))!.plan, 'active');
    expect((await store.card('subjective'))!.plan, 'library');
    expect((await store.card('blank'))!.plan, 'library');
    expect(store.bulkCalls, 1);

    await _tap(tester, find.text('错题重考'), scroll: true);
    expect(find.text('第 1 / 4 题'), findsOneWidget);
    expect(find.text('答题卡 0 / 4'), findsOneWidget);
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    expect(store.gradeCalls, 0);
    expect(await scheduling(), before);
  });

  testWidgets('原生/Anki 挖空、公式/表格嵌套挖空与图片遮挡在考场保持隐藏并在复盘核对', (tester) async {
    // 1. 原生和 Anki 挖空、图片遮挡在考场中保持隐藏，复盘时可核对
    {
      final image = await store.addMedia('mask.png', onePixelPng);
      await put(
        'hidden',
        '原生挖空：[F#1,hint/线索#原生隐藏答案]\n'
            'Anki 挖空：{{c2::Anki隐藏答案::提示词}}\n'
            '[Mask#ID/$image#1:0.1,0.1,0.5,0.5]',
      );
      await openSetup(tester);
      await _start(tester);
      expect(find.textContaining('线索', findRichText: true), findsOneWidget);
      expect(find.textContaining('提示词', findRichText: true), findsOneWidget);
      await _tap(tester, find.textContaining('线索'), scroll: true);
      await _tap(tester, find.textContaining('提示词'), scroll: true);
      expect(find.textContaining('隐藏答案', findRichText: true), findsNothing);
      final mask = find.byType(ImageMaskView);
      final view = tester.widget<ImageMaskView>(mask);
      expect(view.revealed, isFalse);
      expect(view.interactive, isFalse);
      await _tap(tester, find.byTooltip('放大查看图片遮挡'), scroll: true);
      expect(find.text('图片遮挡预览'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == '揭开第 1 组图片遮挡',
        ),
        findsNothing,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tap(tester, find.text('不会'), scroll: true);
      await _tap(tester, find.text('交卷'));
      expect(find.textContaining('隐藏答案', findRichText: true), findsNothing);
      await _tap(tester, find.text('第 1 题'), scroll: true);
      expect(find.text('原生隐藏答案', findRichText: true), findsOneWidget);
      expect(find.text('Anki隐藏答案', findRichText: true), findsOneWidget);
      expect(tester.widget<ImageMaskView>(mask).revealed, isTrue);
    }

    // 2. 公式和 Markdown 表格中的挖空点击后仍保持遮盖
    await resetExamStore(tester);
    {
      const source =
          '公式 [E#inline#x=[F#1#12345]]\n\n'
          '| 定义 | 作答 |\n'
          '| --- | --- |\n'
          '| 第一项 | [F#2,hint/表格线索#表格保密答案] |';
      await put('nested-cloze', source);
      await openSetup(tester);
      await _start(tester);
      final view = find.byType(ContentView);
      expect(tester.widget<ContentView>(view).source, source);
      final formula = find.byType(Math);
      final hiddenFormula = tester.widget<Math>(formula).ast;
      expect(hiddenFormula, isNotNull);
      await _tap(tester, formula, scroll: true);
      expect(tester.widget<Math>(formula).ast, same(hiddenFormula));
      final tableCloze = find.textContaining('表格线索');
      await _tap(tester, tableCloze, scroll: true);
      expect(tableCloze, findsOneWidget);
      expect(find.text('表格保密答案', findRichText: true), findsNothing);

      await _tap(tester, find.text('有把握'), scroll: true);
      await _tap(tester, find.text('交卷'));
      expect(find.textContaining('12345'), findsNothing);
      expect(find.textContaining('表格保密答案'), findsNothing);
    }
  });

  testWidgets('倒计时帧末边界计分、双大字号顶栏与后台停表恢复自动交卷', (tester) async {
    // 1. 倒计时在首次选择与最后一组配对的渲染帧之前到期仍计入成绩
    for (final matching in [false, true]) {
      if (matching) await resetExamStore(tester);
      await put(
        'at-deadline',
        matching
            ? '[Match#fixed#\n甲类 => 一组\n乙类 => 二组\n]'
            : '[Choice#fixed#\n* 水星\n- 月球\n]',
      );
      await openSetup(tester, timeLimit: const Duration(seconds: 10));
      await _start(tester);
      if (matching) {
        for (final label in ['甲类', '一组', '乙类']) {
          await _tap(tester, find.text(label));
        }
      }
      final answer = find.text(matching ? '二组' : '水星');
      await centerInView(tester, answer);
      for (var i = 0; i < 9 && find.text('00:01').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('00:01'), findsOneWidget);
      final content = tester.state<ContentViewState>(find.byType(ContentView));
      expect(content.objectiveAnswerProgress, (
        started: matching,
        complete: false,
      ));
      await tester.tap(answer);
      expect(content.objectiveAnswerProgress, (started: true, complete: true));
      if (matching) {
        expect(find.text('选项匹配 · 已配对 1 / 2'), findsOneWidget);
      } else {
        expect(find.text('答题卡 0 / 1'), findsOneWidget);
      }
      // pump 先推进倒计时，再绘制下一帧。
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('模考成绩单'), findsOneWidget);
      expect(find.text('答对 1'), findsOneWidget);
      expect(find.text('得分率 100%'), findsOneWidget);
    }

    // 2. 系统大字叠加应用大字时模考顶栏容纳题号与倒计时
    await resetExamStore(tester);
    {
      await put('timed', '计时题面\n---\n计时答案');
      await openSetup(tester, timeLimit: const Duration(minutes: 10));
      await _start(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2.4;
      store.updatePreferences((p) => p.textScale = 1.4);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(
        tester.widget<AppBar>(find.byType(AppBar)).toolbarHeight,
        greaterThan(72),
      );
      expect(find.text('第 1 / 1 题').hitTestable(), findsOneWidget);
      expect(
        find.textContaining(RegExp(r'^\d{2}:\d{2}$')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    }

    // 3. 两秒倒计时后台停表，恢复后关闭答题卡并自动交卷
    await resetExamStore(tester);
    {
      await put('timed', '计时题面\n---\n计时答案');
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(
        () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      await openSetup(tester, timeLimit: const Duration(seconds: 2));
      await _start(tester);
      expect(find.text('00:02'), findsOneWidget);
      await _tap(tester, find.text('答题卡 0 / 1'));
      expect(_inDialog('提前交卷'), findsOneWidget);

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        binding.handleAppLifecycleStateChanged(state);
        await tester.pump(const Duration(seconds: 3));
        expect(find.text('模考成绩单'), findsNothing, reason: state.name);
      }
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(_inDialog('提前交卷'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byType(GlassAlertDialog), findsNothing);
      expect(find.byKey(const ValueKey('exam-answer-sheet')), findsNothing);
      expect(find.text('模考成绩单'), findsOneWidget);
      expect(find.text('总用时 00:02'), findsOneWidget);
      expect(find.text('平均每题 00:02'), findsOneWidget);
      expect(find.text('未答 1'), findsOneWidget);
      expect(store.gradeCalls, 0);
    }
  });

  testWidgets('360×640 与 320×568 大字号模考四个界面', (tester) async {
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    for (final size in [const Size(360, 640), const Size(320, 568)]) {
      if (size.width == 320) await resetExamStore(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      store.updatePreferences((p) {
        p.theme = size.width == 320 ? 'dark' : 'light';
        p.reduceMotion = size.width == 320;
      });
      for (var i = 1; i <= 12; i++) {
        await put('card$i', '第 $i 张卡片的题面\n---\n标准答案');
      }
      await openSetup(tester);
      expect(find.text('当前条件共命中 12 张卡片'), findsOneWidget);
      await _choose(tester, '20 题', '10 题');
      await _choose(tester, '不限时', '10 分钟');
      expect(tester.takeException(), isNull, reason: '配置页');

      await _start(tester);
      expect(find.text('第 1 / 10 题'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '限时答题页');
      await _tap(tester, find.text('有把握').hitTestable());
      await _tap(tester, find.text('答题卡 1 / 10'));
      expect(_inDialog('待复查'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '答题卡');
      await _tap(tester, _inDialog('提前交卷'));
      expect(find.text('还有 9 题未作答，确认交卷？'), findsOneWidget);
      await _tap(tester, _inDialog('交卷'));
      expect(find.text('得分率 10%'), findsOneWidget);
      await _tap(tester, find.text('仅错题与待巩固'), scroll: true);
      expect(tester.takeException(), isNull, reason: '成绩单');
    }
  });
}

final _paletteSearch = find.byKey(const ValueKey('command-palette-search'));

Future<void> _showPalette(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

Future<void> _openFromPalette(WidgetTester tester, String keyword) async {
  await _showPalette(tester);
  await tester.enterText(_paletteSearch, keyword);
  await tester.pump(const Duration(milliseconds: 180));
  await tester.pumpAndSettle();
  await _tap(tester, find.text('限时模考'));
}

Future<void> _start(WidgetTester tester) async {
  final shuffleTile = find.widgetWithText(GlassSwitchListTile, '随机打乱顺序');
  final shuffleSwitch = find.descendant(
    of: shuffleTile,
    matching: find.byType(CommonSwitch),
  );
  // 点击左侧文字不应误切换开关状态，仅点击右侧开关控件才生效。
  await _tap(tester, find.text('随机打乱顺序'), scroll: true);
  expect(tester.widget<CommonSwitch>(shuffleSwitch).value, isTrue);
  await _tap(tester, shuffleSwitch, scroll: true);
  expect(tester.widget<CommonSwitch>(shuffleSwitch).value, isFalse);
  await _tap(tester, find.text('开始模考'), scroll: true);
}

Finder _inDialog(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) =>
        widget is GlassAlertDialog ||
        widget.key == const ValueKey('exam-answer-sheet'),
  ),
  matching: find.text(label),
);

Future<void> _choose(WidgetTester tester, String old, String next) async {
  await _tap(tester, find.text(old).last, scroll: true);
  await _tap(tester, find.text(next).last);
}

Future<void> _tap(
  WidgetTester tester,
  Finder finder, {
  bool scroll = false,
}) async {
  if (scroll) await centerInView(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}
