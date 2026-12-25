import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/ui/app.dart';
import 'package:mecard/ui/glass/adaptive_controls.dart';
import 'package:mecard/ui/glass/goo.dart';
import 'package:mecard/ui/glass/liquid_glass.dart';
import 'package:mecard/ui/glass/popup.dart';
import 'package:mecard/ui/glass/upstream/glass_menu.dart' as upstream;

import 'support/ui_test_harness.dart';

void main() {
  final harness = UiStoreHarness();
  late AppStore store;
  setUp(() async {
    store = await harness.openDefault();
  });
  tearDown(() async {
    await harness.close();
  });

  Future<InteractionStore> observedStore() async =>
      store = await harness.openObserved();

  testWidgets('加入计划在玻璃按钮内收缩加载、打勾再展开，刷新不清空列表，失败保留选择', (tester) async {
    tester.view.physicalSize = const Size(390, 668);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final observed = await observedStore();
    await store.putDeck(DeckData(id: 'enroll', name: '加入测试'));
    await store.putCard(
      StudyCard(id: 'enroll-1', deckId: 'enroll', source: '待加入卡片\n---\n答案'),
    );
    await tester.pumpWidget(MecardApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('牌组').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入测试'));
    await tester.pumpAndSettle();
    expect(
      find.ancestor(
        of: find.text('全选筛选结果'),
        matching: find.byType(LiquidGlass),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('全选筛选结果'));
    await tester.pumpAndSettle();
    expect(
      find.ancestor(of: find.text('取消 1'), matching: find.byType(GooSurface)),
      findsOneWidget,
    );
    final progress = find.byKey(const ValueKey('enroll-progress'));
    final original = tester.getRect(progress);
    final cardRect = tester.getRect(find.byKey(const ValueKey('enroll-1')));
    observed.bulkGate = Completer<void>();
    observed.cardsGate = Completer<void>();
    addTearDown(() {
      if (!observed.bulkGate!.isCompleted) observed.bulkGate!.complete();
      if (!observed.cardsGate!.isCompleted) observed.cardsGate!.complete();
    });
    await tester.tap(find.text('加入计划'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    expect(
      tester.getSize(progress).width,
      inExclusiveRange(44, original.width),
    );
    await tester.pump(const Duration(milliseconds: 260));
    expect(tester.getSize(progress), const Size(44, 44));
    expect(tester.getRect(find.byKey(const ValueKey('enroll-1'))), cardRect);
    expect(find.byType(AppProgress), findsOneWidget);
    expect(
      find.ancestor(of: find.byType(AppProgress), matching: progress),
      findsOneWidget,
    );
    await tester.tapAt(original.center);
    await tester.pump();
    expect(observed.bulkCalls, 1);
    observed.bulkGate!.complete();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(find.byKey(const ValueKey('enroll-1'))), cardRect);
      expect(find.byKey(const ValueKey('enroll-success')), findsNothing);
      expect(find.byType(AppProgress), findsOneWidget);
    }
    observed.cardsGate!.complete();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byKey(const ValueKey('enroll-success')), findsOneWidget);
    expect(tester.getSize(progress), const Size(44, 44));
    expect(find.byType(AppProgress), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 130));
    expect(tester.getRect(progress).width, greaterThan(44));
    await tester.pumpAndSettle();
    expect(find.text('取消 1'), findsOneWidget);
    expect((await store.card('enroll-1'))!.plan, 'active');
    // 写入失败不能显示成功勾，必须保留所选卡片供重试。
    observed.failBulk = true;
    await tester.tap(find.text('加入计划'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('enroll-success')), findsNothing);
    expect(find.text('取消 1'), findsOneWidget);
    expect(find.text('加入计划'), findsOneWidget);
    observed.failBulk = false;
    observed.bulkGate = Completer<void>();
    final batch = find.byKey(const ValueKey('batch-progress'));
    final batchRect = tester.getRect(batch);
    final calls = observed.bulkCalls;
    await tester.tap(find.byTooltip('批量操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('暂停学习'));
    await tester.pump(const Duration(milliseconds: 140));
    expect(observed.bulkCalls, calls, reason: '菜单收回前不能开始写入和加载');
    expect(find.byKey(const ValueKey('batch-loading')), findsNothing);
    await tester.pump(const Duration(milliseconds: 240));
    await tester.pump(const Duration(milliseconds: 380));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 380));
    expect(observed.bulkCalls, calls + 1);
    expect(find.byType(CommonPopupMenu), findsNothing);
    expect(find.byKey(const ValueKey('batch-loading')), findsOneWidget);
    expect(tester.getRect(batch), batchRect);
    await tester.tap(find.text('加入计划'));
    await tester.pump();
    expect(observed.bulkCalls, calls + 1, reason: '批量处理期间不能重复操作');
    observed.bulkGate!.complete();
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byKey(const ValueKey('batch-success')), findsOneWidget);
    expect(find.text('取消 1'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('全选筛选结果'), findsOneWidget);
    expect((await store.card('enroll-1'))!.plan, 'paused');

    // 验证「设为未加入」退回未选态时由液态玻璃淡入淡出平滑衔接，淡出期间保留原数量不闪成「取消 0」。
    await tester.tap(find.text('全选筛选结果'));
    await tester.pumpAndSettle();
    observed.bulkGate = Completer<void>();
    await tester.tap(find.byTooltip('批量操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设为未加入'));
    for (var i = 0; i < 45; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.byKey(const ValueKey('batch-loading')), findsOneWidget);
    observed.bulkGate!.complete();
    // 推进至对勾停留结束刚进入底栏退场过渡的中点。
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 660));
    await tester.pump(const Duration(milliseconds: 100));
    expect((await store.card('enroll-1'))!.plan, 'library');
    expect(find.text('取消 1'), findsOneWidget);
    expect(find.text('取消 0'), findsNothing);
    expect(find.text('全选筛选结果'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('全选筛选结果'),
        matching: find.byType(LiquidGlassFade),
      ),
      findsOneWidget,
    );
    // 退场过渡中途立刻重新勾选卡片，应平滑反向回到选择态、复位批量按钮且不抛出异常。
    await tester.tap(find.byType(AppCheckbox).first);
    await tester.pumpAndSettle();
    expect(find.text('取消 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('batch-success')), findsNothing);
    await tester.tap(find.text('取消 1'));
    await tester.pumpAndSettle();
    expect(find.text('全选筛选结果'), findsOneWidget);
    expect(find.text('取消 1'), findsNothing);

    // 在「未加入」筛选标签下把卡片加入计划后卡片离表，自动退出选择态不留幽灵选中。
    await tester.tap(find.text('未加入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选筛选结果'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入计划'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect((await store.card('enroll-1'))!.plan, 'active');
    expect(find.text('全选筛选结果'), findsOneWidget);
    expect(find.text('取消 1'), findsNothing);

    tester.view.physicalSize = const Size(320, 668);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏章节标签保持单行，筛选等待保留列表，长名称和大字不挤动入口', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final observed = await observedStore();
    const chapter = '统计学的基本概念与数据分类';
    const tag = '需要反复巩固的重点知识';
    await store.putDeck(
      DeckData(id: 'filters', name: '筛选测试', chapters: [chapter]),
    );
    await store.putCard(
      StudyCard(
        id: 'filter-a',
        deckId: 'filters',
        source: '章节内卡片',
        chapter: chapter,
        tags: [tag],
      ),
    );
    await store.putCard(
      StudyCard(id: 'filter-b', deckId: 'filters', source: '其他卡片'),
    );
    await tester.pumpWidget(MecardApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('牌组').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('筛选测试'));
    await tester.pumpAndSettle();
    final chapterButton = find.byTooltip('按章节筛选');
    final tagButton = find.byTooltip('按标签筛选');
    RenderParagraph valueParagraph(Finder button) =>
        tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.descendant(
              of: button,
              matching: find.byType(PopupValueText),
            ),
            matching: find.byType(RichText),
          ),
        );
    void expectVisibleCharacters(
      Finder button,
      int count, {
      bool full = false,
    }) {
      final paragraph = valueParagraph(button);
      if (full) expect(paragraph.didExceedMaxLines, isFalse);
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: count),
      );
      expect(boxes, isNotEmpty);
      expect(
        boxes.fold<double>(0, (sum, box) => sum + (box.right - box.left)),
        greaterThan(0),
      );
    }

    final tagRect = tester.getRect(tagButton);
    for (final control in [find.text('收藏'), find.text('难卡'), chapterButton]) {
      expect(tester.getCenter(control).dy, closeTo(tagRect.center.dy, 1));
    }
    expect(tagRect.right, lessThanOrEqualTo(340));
    expectVisibleCharacters(chapterButton, 2, full: true);
    expectVisibleCharacters(tagButton, 2, full: true);

    await tester.tap(chapterButton);
    await tester.pumpAndSettle();
    final gate = observed.cardsGate = Completer<void>();
    await tester.tap(find.text(chapter));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('filter-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('filter-b')), findsOneWidget);
    expect(
      tester
          .widget<SliverIgnorePointer>(find.byType(SliverIgnorePointer))
          .ignoring,
      isTrue,
    );
    expect(tester.getRect(tagButton), tagRect);
    expectVisibleCharacters(chapterButton, 1);
    observed.cardsGate = null;
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('filter-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('filter-b')), findsNothing);
    expect(find.text('筛选出 1 张'), findsOneWidget);

    await tester.tap(tagButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text(tag));
    await tester.pumpAndSettle();
    expect(tester.getRect(tagButton), tagRect);
    expect(find.text(tag), findsOneWidget);
    expectVisibleCharacters(tagButton, 1);

    store.updatePreferences((p) {
      p.textScale = 1.6;
      p.reduceMotion = true;
    });
    await tester.pumpAndSettle();
    final bar = find.ancestor(
      of: tagButton,
      matching: find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_DeckFilterBar',
      ),
    );
    final horizontal = find.descendant(
      of: bar,
      matching: find.byType(SingleChildScrollView),
    );
    await tester.drag(horizontal, const Offset(-200, 0));
    await tester.pumpAndSettle();
    expectVisibleCharacters(tagButton, 1);
    await tester.tap(tagButton);
    await tester.pump();
    final popupHost = tester.widget<upstream.GlassMenu>(
      find.ancestor(of: tagButton, matching: find.byType(upstream.GlassMenu)),
    );
    expect(popupHost.controller?.isOpen, isTrue);
    await tester.pumpAndSettle();
    expect(find.text(tag), findsNWidgets(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(popupHost.controller?.isOpen, isFalse);
    expect(find.text(tag), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('收藏筛选里取消一张，不串改下一张的星标', (tester) async {
    await store.putDeck(DeckData(id: 'f', name: '收藏测试'));
    for (final id in ['fa', 'fb']) {
      await store.putCard(
        StudyCard(id: id, deckId: 'f', source: '问题$id', favorite: true),
      );
    }
    await tester.pumpWidget(MecardApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('牌组').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏测试'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('取消收藏').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('取消收藏'), findsOneWidget);
    expect(find.byTooltip('收藏卡片'), findsNothing);
    expect((await store.card('fa'))!.favorite, isFalse);
    expect((await store.card('fb'))!.favorite, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('今日页、牌组列表与牌组详情展示已规划和已学数，加入计划后返回动画同步更新', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final futureDue = DateTime.now().add(const Duration(days: 5));
    await store.putDeck(DeckData(id: 'plan-deck', name: '规划测试'));
    await store.putCard(
      StudyCard(
        id: 'p1',
        deckId: 'plan-deck',
        source: '已学卡片\n---\n答案',
        plan: 'active',
        enrolledAt: DateTime(2026, 10, 20),
        firstLearned: DateTime(2026, 10, 20),
        dueAt: futureDue,
        state: '{"s":5,"d":5}',
      ),
    );
    await store.putCard(
      StudyCard(
        id: 'p2',
        deckId: 'plan-deck',
        source: '待加入卡片\n---\n答案',
        plan: 'library',
      ),
    );

    await tester.pumpWidget(MecardApp(store: store));
    await tester.pumpAndSettle();
    expect(find.text('2 张卡片 · 已规划 1'), findsOneWidget);

    await tester.tap(find.text('牌组').last);
    await tester.pumpAndSettle();
    expect(find.text('1 副牌组 · 已规划 1 / 2'), findsOneWidget);
    expect(find.text('2 张卡片 · 已规划 1'), findsOneWidget);

    await tester.tap(find.text('规划测试'));
    await tester.pumpAndSettle();
    expect(find.text('已规划 1 / 2 张'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('p2')),
        matching: find.byType(AppCheckbox),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入计划'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(find.text('已规划 1 / 2 张'), findsNothing);
    await tester.tap(find.text('取消 1'));
    await tester.pumpAndSettle();
    expect(find.text('已规划 2 / 2 张'), findsOneWidget);

    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.textContaining('已规划 1'), findsNothing);
    expect(find.text('2 张卡片 · 已规划 2'), findsNWidgets(2));
    await tester.pumpAndSettle();
    expect(find.text('1 副牌组 · 已规划 2 / 2'), findsOneWidget);
    expect(find.text('2 张卡片 · 已规划 2'), findsOneWidget);

    await tester.tap(find.text('今日').last);
    await tester.pumpAndSettle();
    expect(find.text('2 张卡片 · 已规划 2'), findsOneWidget);

    store.updatePreferences((p) {
      p.textScale = 1.6;
      p.reduceMotion = true;
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('牌组').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('规划测试'));
    await tester.pumpAndSettle();
    expect(find.text('已规划 2 / 2 张'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('清除筛选规划比例口径一致，列表刷新期间打开牌组返回动画不回显旧数字', (tester) async {
    tester.view.physicalSize = const Size(390, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final observed = await observedStore();
    await store.putDeck(DeckData(id: 'ratio', name: '口径测试'));
    for (var i = 1; i <= 4; i++) {
      await store.putCard(
        StudyCard(
          id: 'r-$i',
          deckId: 'ratio',
          source: '卡片 $i\n---\n答案 $i',
          plan: i <= 3 ? 'active' : 'library',
        ),
      );
    }

    await tester.pumpWidget(MecardApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('牌组').last);
    await tester.pumpAndSettle();
    expect(find.text('4 张卡片 · 已规划 3'), findsOneWidget);

    // 1. 从「未加入」切回「全部」期间，底栏不能短暂出现「已规划 3 / 1 张」。
    await tester.tap(find.text('口径测试'));
    await tester.pumpAndSettle();
    expect(find.text('已规划 3 / 4 张'), findsOneWidget);

    await tester.tap(find.text('未加入'));
    await tester.pumpAndSettle();
    expect(find.text('筛选出 1 张'), findsOneWidget);

    observed.cardsGate = Completer<void>();
    addTearDown(() {
      if (observed.cardsGate != null && !observed.cardsGate!.isCompleted) {
        observed.cardsGate!.complete();
      }
    });
    await tester.tap(find.text('全部'));
    await tester.pump();
    expect(
      find.text('已规划 3 / 1 张'),
      findsNothing,
      reason: '清除筛选时分子与分母必须取自同一口径，不能混用整副牌组分子与旧筛选分母',
    );
    expect(find.text('已规划 3 / 4 张'), findsOneWidget);
    observed.cardsGate!.complete();
    observed.cardsGate = null;
    await tester.pumpAndSettle();
    expect(find.text('已规划 3 / 4 张'), findsOneWidget);

    // 2. 返回牌组列表后，在列表刷新挂起期间打开牌组，返回动画中途不应回显旧计数。
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('4 张卡片 · 已规划 3'), findsOneWidget);

    observed.countGate = Completer<void>();
    addTearDown(() {
      if (observed.countGate != null && !observed.countGate!.isCompleted) {
        observed.countGate!.complete();
      }
    });
    await store.putCard(
      StudyCard(
        id: 'r-4',
        deckId: 'ratio',
        source: '卡片 4\n---\n答案 4',
        plan: 'active',
      ),
    );
    await tester.pump();
    expect(find.text('4 张卡片 · 已规划 3'), findsOneWidget);

    await tester.tap(find.text('口径测试'));
    await tester.pump();
    observed.countGate!.complete();
    observed.countGate = null;
    await tester.pumpAndSettle();
    expect(find.text('已规划 4 / 4 张'), findsOneWidget);

    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      find.textContaining('已规划 3'),
      findsNothing,
      reason: '列表刷新期间打开牌组，返回动画副本也应同步到最新计数而非回显旧数字',
    );
    expect(find.text('4 张卡片 · 已规划 4'), findsNWidgets(2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
