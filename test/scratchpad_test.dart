import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/ui/app.dart';
import 'package:mecard/ui/scratchpad.dart';

void main() {
  late AppStore store;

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

  Future<void> seedDeckAndCards({
    int count = 2,
    bool longText = false,
    bool withCloze = false,
  }) async {
    final now = DateTime.now();
    await store.putDeck(DeckData(id: 'math', name: '高等数学', newLimit: 20));
    for (var i = 1; i <= count; i++) {
      final prefix = withCloze ? '第$i卡题目：{{c1::核心公式}}\n\n' : '';
      final body = longText
          ? '$prefix${List.generate(30, (n) => '第$i卡长题面段落 $n：推导过程与验算步骤').join('\n\n')}'
          : withCloze
          ? '第$i卡题目：{{c1::核心公式}}\n---\n第$i卡答案'
          : '第$i卡题目：求解方程 x + $i = 10\n---\n第$i卡答案：x = ${10 - i}';
      await store.putCard(
        StudyCard(
          id: 'c$i',
          deckId: 'math',
          source: body,
          plan: 'active',
          enrolledAt: now,
        ),
      );
    }
  }

  /// 在指定画布坐标上模拟手指或触控笔绘制一条笔迹。
  Future<void> drawStroke(
    WidgetTester tester,
    Finder canvasFinder,
    Offset startDelta,
    Offset endDelta, {
    PointerDeviceKind kind = PointerDeviceKind.touch,
  }) async {
    final origin = tester.getTopLeft(canvasFinder);
    final gesture = await tester.startGesture(origin + startDelta, kind: kind);
    await tester.pump();
    await gesture.moveTo(origin + (startDelta + endDelta) / 2);
    await tester.pump();
    await gesture.moveTo(origin + endDelta);
    await tester.pump();
    await gesture.up();
    await tester.pump();
  }

  group('ScratchpadOverlay 独立组件', () {
    testWidgets('支持绘制、切换颜色与笔宽、按笔划擦除、撤销、清空与窄屏无溢出', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = ScratchpadController();
      addTearDown(controller.dispose);
      var open = true;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: true,
              textScaler: const TextScaler.linear(1.6),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => ScratchpadOverlay(
                controller: controller,
                active: open,
                onClose: () => setState(() => open = false),
                child: const Center(child: Text('底层卡片')),
              ),
            ),
          ),
        ),
      );

      final canvas = find.byKey(const ValueKey('scratchpad-canvas'));
      expect(canvas, findsOneWidget);
      expect(find.byKey(const ValueKey('scratchpad-toolbar')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 第一笔：默认颜色、中笔宽（手指输入）
      await drawStroke(
        tester,
        canvas,
        const Offset(40, 120),
        const Offset(180, 120),
      );
      expect(controller.strokeCount, 1);
      expect(controller.strokes.first.ink, ScratchpadInk.neutral);
      expect(
        controller.strokes.first.width,
        ScratchpadWidth.medium.strokeWidth,
      );

      // 切换红色 + 粗笔宽并用触控笔绘制第二笔
      await tester.tap(find.byKey(const ValueKey('scratchpad-color-red')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('scratchpad-width-thick')));
      await tester.pump();
      await drawStroke(
        tester,
        canvas,
        const Offset(40, 200),
        const Offset(180, 200),
        kind: PointerDeviceKind.stylus,
      );
      expect(controller.strokeCount, 2);
      expect(controller.strokes.last.ink, ScratchpadInk.red);
      expect(controller.strokes.last.width, ScratchpadWidth.thick.strokeWidth);

      // 按笔划橡皮擦：划过第一笔将其整条擦除，第二笔保留
      await tester.tap(find.byKey(const ValueKey('scratchpad-eraser')));
      await tester.pump();
      expect(controller.isErasing, isTrue);
      await drawStroke(
        tester,
        canvas,
        const Offset(110, 95),
        const Offset(110, 145),
      );
      expect(controller.strokeCount, 1);
      expect(controller.strokes.single.ink, ScratchpadInk.red);

      // 撤销上一次擦除 -> 恢复第一笔
      await tester.tap(find.byKey(const ValueKey('scratchpad-undo')));
      await tester.pump();
      expect(controller.strokeCount, 2);

      // 再撤销上一笔 -> 移除第二笔
      await tester.tap(find.byKey(const ValueKey('scratchpad-undo')));
      await tester.pump();
      expect(controller.strokeCount, 1);

      // 清空画布
      await tester.tap(find.byKey(const ValueKey('scratchpad-clear')));
      await tester.pump();
      expect(controller.hasStrokes, isFalse);
      expect(controller.canUndo, isFalse);

      // 收起按钮关闭草稿板（减少动态效果仍保留短时纯淡出过渡）
      await tester.tap(find.byKey(const ValueKey('scratchpad-close')));
      await tester.pump();
      expect(open, isFalse);
      await tester.pumpAndSettle();
      expect(canvas, findsNothing);
    });
  });

  group('学习页悬浮草稿板', () {
    testWidgets('开关显示、同卡收起保留笔迹、开启时底部揭晓与评分仍可点、切卡与撤销自动清屏', (tester) async {
      await seedDeckAndCards(count: 2);
      await tester.pumpWidget(MecardApp(store: store));
      await tester.pumpAndSettle();

      await tester.tap(find.text('开始今日学习'));
      await tester.pumpAndSettle();

      final toggle = find.byKey(const ValueKey('scratchpad-toggle'));
      final canvas = find.byKey(const ValueKey('scratchpad-canvas'));
      expect(toggle, findsOneWidget);
      expect(tester.widget<IconButton>(toggle).isSelected, isFalse);
      expect(canvas, findsNothing);

      // 点击顶栏开关打开草稿板
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(toggle).isSelected, isTrue);
      expect(canvas, findsOneWidget);

      // 工具条应位于进度条区域上方，不遮挡题面正文
      final toolbarRect = tester.getRect(
        find.byKey(const ValueKey('scratchpad-toolbar')),
      );
      final questionRect = tester.getRect(find.textContaining('第1卡题目'));
      expect(
        toolbarRect.bottom,
        lessThanOrEqualTo(questionRect.top),
        reason: '草稿板工具条应上移覆盖进度条区域，不遮挡题目内容',
      );

      final overlay = tester.widget<ScratchpadOverlay>(
        find.byType(ScratchpadOverlay),
      );
      final controller = overlay.controller;

      // 在草稿板上绘制一笔
      await drawStroke(
        tester,
        canvas,
        const Offset(40, 120),
        const Offset(180, 180),
      );
      expect(controller.strokeCount, 1);

      // 同卡临时收起再打开，保留原有笔迹并显示留痕角标
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(canvas, findsNothing);
      expect(controller.strokeCount, 1);
      expect(
        find.byKey(const ValueKey('scratchpad-toggle-badge')),
        findsOneWidget,
      );

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(canvas, findsOneWidget);
      expect(controller.strokeCount, 1);

      // 草稿板开启状态下，底部「揭晓答案」按钮位于画布之外且可正常点击
      final canvasRect = tester.getRect(canvas);
      final revealRect = tester.getRect(find.text('揭晓答案'));
      expect(canvasRect.bottom, lessThanOrEqualTo(revealRect.top));

      await tester.tap(find.text('揭晓答案'));
      await tester.pumpAndSettle();
      expect(find.text('第1卡答案：x = 9'), findsOneWidget);
      // 揭晓同卡答案不会清空草稿笔迹，方便对照核对
      expect(controller.strokeCount, 1);

      // 草稿板开启状态下，底部「认识」评分按钮可正常点击，切到第2卡后自动清屏
      await tester.tap(find.text('认识'));
      await tester.pumpAndSettle();
      expect(find.textContaining('第2卡题目'), findsOneWidget);
      expect(controller.hasStrokes, isFalse);

      // 在第2卡书写后，开启草稿板时右滑手势不会触发撤销（且撤销后也会自动清屏）
      await drawStroke(
        tester,
        canvas,
        const Offset(30, 150),
        const Offset(240, 150),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('第2卡题目'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('study-swipe-undo-indicator')),
        findsNothing,
      );
      expect(controller.strokeCount, 1);

      // 点顶栏撤销按钮回到第1卡，自动清空第2卡的笔迹
      await tester.tap(find.byKey(const ValueKey('study-undo-action')));
      await tester.pumpAndSettle();
      expect(find.textContaining('第1卡题目'), findsOneWidget);
      expect(controller.hasStrokes, isFalse);

      // 收起草稿板后，先完成第1卡再右滑，验证右滑撤销恢复可用
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(find.text('揭晓答案'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('认识'));
      await tester.pumpAndSettle();
      expect(find.textContaining('第2卡题目'), findsOneWidget);

      await tester.drag(find.textContaining('第2卡题目'), const Offset(160, 0));
      await tester.pumpAndSettle();
      expect(find.textContaining('第1卡题目'), findsOneWidget);
    });

    testWidgets('开启时拦截卡片滚动与挖空点击，收起后立刻恢复', (tester) async {
      tester.view.physicalSize = const Size(390, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await seedDeckAndCards(count: 1, longText: true, withCloze: true);
      await tester.pumpWidget(MecardApp(store: store));
      await tester.pumpAndSettle();

      await tester.tap(find.text('开始今日学习'));
      await tester.pumpAndSettle();

      final toggle = find.byKey(const ValueKey('scratchpad-toggle'));
      final cloze = find.text('  ··· 1  ');
      expect(cloze, findsOneWidget);
      final clozeCenter = tester.getCenter(cloze);
      final scrollable = find.descendant(
        of: find.byType(ScratchpadOverlay),
        matching: find.byType(Scrollable),
      );
      ScrollPosition position() =>
          tester.state<ScrollableState>(scrollable.first).position;

      // 打开草稿板后，点击挖空位置和上下拖动均被画布拦截
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tapAt(clozeCenter);
      await tester.pumpAndSettle();
      expect(find.text('核心公式'), findsNothing);
      expect(position().pixels, 0);
      await tester.drag(
        find.byKey(const ValueKey('scratchpad-canvas')),
        const Offset(0, -240),
      );
      await tester.pumpAndSettle();
      expect(position().pixels, 0);

      // 收起后立刻恢复挖空点击与卡片滚动
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(cloze);
      await tester.pumpAndSettle();
      expect(find.text('核心公式'), findsOneWidget);
      await tester.drag(scrollable.first, const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(position().pixels, greaterThan(0));
    });

    testWidgets('学习页支持快捷键 D 开关草稿板，并在打开帮助弹窗时遵守守卫逻辑', (tester) async {
      await seedDeckAndCards(count: 1);
      await tester.pumpWidget(MecardApp(store: store));
      await tester.pumpAndSettle();

      await tester.tap(find.text('开始今日学习'));
      await tester.pumpAndSettle();

      final canvas = find.byKey(const ValueKey('scratchpad-canvas'));
      expect(canvas, findsNothing);

      // 按 D 展开草稿板
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyD);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyD);
      await tester.pumpAndSettle();
      expect(canvas, findsOneWidget);

      // 再次按 D 收起草稿板
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyD);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyD);
      await tester.pumpAndSettle();
      expect(canvas, findsNothing);

      // 打开操作提示弹窗，确认文案包含 D 快捷键说明，且弹窗打开时按 D 不触发草稿板
      await tester.tap(find.byTooltip('当前卡片操作'));
      await tester.pumpAndSettle();
      final helpItem = find.text('操作提示与快捷键');
      await tester.ensureVisible(helpItem);
      await tester.pumpAndSettle();
      await tester.tap(helpItem);
      await tester.pumpAndSettle();
      expect(find.textContaining('D 开关草稿板'), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyD);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyD);
      await tester.pumpAndSettle();
      expect(canvas, findsNothing);

      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();

      // 完成最后一张卡进入完成页时自动清屏并收起
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyD);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyD);
      await tester.pumpAndSettle();
      await drawStroke(
        tester,
        canvas,
        const Offset(50, 120),
        const Offset(160, 160),
      );
      await tester.tap(find.text('揭晓答案'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('认识'));
      await tester.pumpAndSettle();
      expect(find.text('今日完成'), findsOneWidget);
      expect(canvas, findsNothing);
    });
  });

  group('专项练习页悬浮草稿板', () {
    testWidgets('顶栏开关、绘制、底部操作可点且切卡自动清屏', (tester) async {
      await seedDeckAndCards(count: 2);
      await store.startPractice('math', limit: 10, shuffle: false);
      await tester.pumpWidget(MecardApp(store: store));
      await tester.pumpAndSettle();

      final resumePractice = find.text('继续专项练习');
      await tester.ensureVisible(resumePractice);
      await tester.pumpAndSettle();
      await tester.tap(resumePractice);
      await tester.pumpAndSettle();

      final toggle = find.byKey(const ValueKey('scratchpad-toggle'));
      final canvas = find.byKey(const ValueKey('scratchpad-canvas'));
      expect(toggle, findsOneWidget);
      expect(canvas, findsNothing);

      // 打开草稿板并绘制
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(canvas, findsOneWidget);
      final practiceToolbarRect = tester.getRect(
        find.byKey(const ValueKey('scratchpad-toolbar')),
      );
      final practiceQuestionRect = tester.getRect(find.textContaining('第1卡题目'));
      expect(
        practiceToolbarRect.bottom,
        lessThanOrEqualTo(practiceQuestionRect.top),
        reason: '专项练习页草稿板工具条也应位于进度条区域，不遮挡题目',
      );
      final controller = tester
          .widget<ScratchpadOverlay>(find.byType(ScratchpadOverlay))
          .controller;
      await drawStroke(
        tester,
        canvas,
        const Offset(40, 120),
        const Offset(180, 160),
      );
      expect(controller.strokeCount, 1);

      // 开启草稿板时底部「揭晓答案」与「认识」可直接点击，切到第2卡后自动清屏
      await tester.tap(find.text('揭晓答案'));
      await tester.pumpAndSettle();
      expect(find.text('第1卡答案：x = 9'), findsOneWidget);
      expect(controller.strokeCount, 1);

      await tester.tap(find.text('认识'));
      await tester.pumpAndSettle();
      expect(find.textContaining('第2卡题目'), findsOneWidget);
      expect(controller.hasStrokes, isFalse);

      // 完成练习进入完成页时自动收起
      await tester.tap(find.text('揭晓答案'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('认识'));
      await tester.pumpAndSettle();
      expect(find.text('练习完成'), findsOneWidget);
      expect(canvas, findsNothing);
    });
  });
}
