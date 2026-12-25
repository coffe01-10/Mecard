import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;
import 'package:mecard/domain/entities.dart';
import 'package:mecard/ui/app.dart';
import 'package:mecard/ui/glass/adaptive_controls.dart';
import 'package:mecard/ui/glass/compat.dart';
import 'package:mecard/ui/glass/dialog.dart';
import 'package:mecard/ui/glass/haptics.dart';
import 'package:mecard/ui/glass/liquid_glass.dart';
import 'package:mecard/ui/glass/navigation_dock.dart';
import 'package:mecard/ui/glass/switch.dart';
import 'package:mecard/ui/glass/text_context_menu.dart';

import 'support/ui_test_harness.dart';

void main() {
  final hapticsLog = <String>[];

  setUp(() {
    hapticsLog.clear();
    AppHaptics.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            hapticsLog.add('${call.arguments}');
          }
          if (call.method == 'Clipboard.getData') {
            return const <String, dynamic>{'text': '剪贴板示例'};
          }
          if (call.method == 'Clipboard.hasStrings') {
            return const <String, dynamic>{'value': true};
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Widget wrapHost({
    required Widget child,
    bool hapticsEnabled = true,
    bool glassEnabled = true,
    Brightness brightness = Brightness.light,
    bool pureBlack = false,
    bool disableAnimations = false,
    double textScale = 1.0,
    Color seed = const Color(0xff5479bc),
  }) {
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
    ).withGlassSurfaces(pureBlack: pureBlack);
    return MaterialApp(
      theme: ThemeData(useMaterial3: true, colorScheme: scheme),
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
          textScaler: TextScaler.linear(textScale),
        ),
        child: AppHapticsScope(
          enabled: hapticsEnabled,
          child: LiquidGlassScope(
            enabled: glassEnabled,
            child: modern.LiquidGlassWidgets.wrap(
              brightnessResolver: Theme.maybeBrightnessOf,
              child: inner!,
            ),
          ),
        ),
      ),
      home: Scaffold(body: child),
    );
  }

  /// 遍历当前渲染树中的所有文字段落，断言绝不存在脱离 DefaultTextStyle 时
  /// 产生的 Flutter 调试红字（0xD0FF0000）或亮黄双下划线（0xFFFFFF00）。
  void assertNoDebugFallbackText(WidgetTester tester, {required String scene}) {
    void inspectSpan(InlineSpan span) {
      if (span is TextSpan) {
        final style = span.style;
        final text = (span.text ?? '').trim();
        if (style != null && text.isNotEmpty) {
          final color = style.color;
          final isDebugRed = color != null && color.toARGB32() == 0xD0FF0000;
          final isDebugYellowDoubleUnderline =
              style.decorationStyle == TextDecorationStyle.double &&
              style.decorationColor?.toARGB32() == 0xFFFFFF00;
          expect(
            isDebugRed || isDebugYellowDoubleUnderline,
            isFalse,
            reason:
                '[$scene] 检测到缺失 DefaultTextStyle 的调试样式文字: "$text" '
                '(color=${color?.toARGB32().toRadixString(16)}, '
                'decoration=${style.decoration}, '
                'decorationStyle=${style.decorationStyle})',
          );
        }
        span.children?.forEach(inspectSpan);
      }
    }

    for (final renderObject in tester.allRenderObjects) {
      if (renderObject is RenderParagraph) {
        inspectSpan(renderObject.text);
      }
    }
  }

  group('全局适度触感反馈', () {
    testWidgets('按强度分级触发，关闭开关后完全静默，并具备短窗口防叠震', (tester) async {
      late BuildContext enabledContext;
      await tester.pumpWidget(
        wrapHost(
          hapticsEnabled: true,
          child: Builder(
            builder: (context) {
              enabledContext = context;
              return const SizedBox();
            },
          ),
        ),
      );

      AppHaptics.selection(enabledContext);
      // 同一短窗口内重复 selection 被合并防叠震。
      AppHaptics.selection(enabledContext);
      expect(hapticsLog, ['HapticFeedbackType.selectionClick']);

      // 更高优先级 light 允许升级触发。
      AppHaptics.light(enabledContext);
      expect(hapticsLog, [
        'HapticFeedbackType.selectionClick',
        'HapticFeedbackType.lightImpact',
      ]);

      AppHaptics.medium(enabledContext);
      expect(hapticsLog, [
        'HapticFeedbackType.selectionClick',
        'HapticFeedbackType.lightImpact',
        'HapticFeedbackType.mediumImpact',
      ]);

      // 关闭触感反馈作用域后应彻底静默。
      hapticsLog.clear();
      AppHaptics.resetForTest();
      late BuildContext disabledContext;
      await tester.pumpWidget(
        wrapHost(
          hapticsEnabled: false,
          child: Builder(
            builder: (context) {
              disabledContext = context;
              return const SizedBox();
            },
          ),
        ),
      );
      AppHaptics.selection(disabledContext);
      AppHaptics.light(disabledContext);
      AppHaptics.medium(disabledContext);
      expect(hapticsLog, isEmpty);
    });

    testWidgets('CommonSwitch 点击切换与 AppSlider 跨刻度遵循触感开关', (tester) async {
      var switched = false;
      var sliderValue = 0.0;
      await tester.pumpWidget(
        wrapHost(
          hapticsEnabled: true,
          child: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                CommonSwitch(
                  value: switched,
                  onChanged: (v) => setState(() => switched = v),
                ),
                AppSlider(
                  value: sliderValue,
                  min: 0,
                  max: 4,
                  divisions: 4,
                  onChanged: (v) => setState(() => sliderValue = v),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.byType(CommonSwitch));
      await tester.pumpAndSettle();
      expect(switched, isTrue);
      expect(hapticsLog, contains('HapticFeedbackType.selectionClick'));

      hapticsLog.clear();
      AppHaptics.resetForTest();
      final sliderRect = tester.getRect(find.byType(AppSlider));
      await tester.dragFrom(
        Offset(sliderRect.left + sliderRect.width * 0.1, sliderRect.center.dy),
        Offset(sliderRect.width * 0.65, 0),
      );
      await tester.pumpAndSettle();
      expect(sliderValue, greaterThan(0));
      expect(hapticsLog, contains('HapticFeedbackType.selectionClick'));
    });
  });

  group('主题液态玻璃文本选择功能单', () {
    testWidgets('TextField 长按选中文本弹出中文液态玻璃功能单，支持点击操作与触感反馈', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final controller = TextEditingController(text: 'Hello Mecard');
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        wrapHost(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: TextField(
                controller: controller,
                contextMenuBuilder: glassTextContextMenuBuilder,
              ),
            ),
          ),
        ),
      );

      // 长按首词位置选中文字，唤起液态玻璃功能单。
      final fieldRect = tester.getRect(find.byType(TextField));
      await tester.longPressAt(
        Offset(fieldRect.left + 24, fieldRect.center.dy),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('glass-text-context-menu')),
        findsOneWidget,
      );
      expect(find.text('剪切'), findsOneWidget);
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('粘贴'), findsOneWidget);
      expect(find.text('全选'), findsOneWidget);

      hapticsLog.clear();
      AppHaptics.resetForTest();
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(controller.selection.start, 0);
      expect(controller.selection.end, controller.text.length);
      expect(hapticsLog, contains('HapticFeedbackType.selectionClick'));
    });

    testWidgets('窄屏与大字号下自动折叠溢出项，点击箭头可展开竖向液态玻璃菜单并返回', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var customTriggered = false;
      final items = [
        GlassTextContextMenuItem(label: '剪切', onPressed: () {}),
        GlassTextContextMenuItem(label: '复制', onPressed: () {}),
        GlassTextContextMenuItem(label: '粘贴', onPressed: () {}),
        GlassTextContextMenuItem(label: '全选', onPressed: () {}),
        GlassTextContextMenuItem(
          label: '粘贴图片',
          icon: Icons.image_outlined,
          onPressed: () => customTriggered = true,
        ),
        GlassTextContextMenuItem(
          label: '删除',
          icon: Icons.delete_outline_rounded,
          isDestructive: true,
          onPressed: () {},
        ),
      ];

      await tester.pumpWidget(
        wrapHost(
          textScale: 1.35,
          child: Stack(
            children: [
              GlassTextContextMenu(
                anchors: const TextSelectionToolbarAnchors(
                  primaryAnchor: Offset(195, 360),
                  secondaryAnchor: Offset(195, 390),
                ),
                items: items,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final moreButton = find.bySemanticsLabel('更多文本操作');
      expect(moreButton, findsOneWidget);

      await tester.tap(moreButton);
      await tester.pumpAndSettle();

      expect(find.text('返回'), findsOneWidget);
      expect(find.text('粘贴图片'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);

      await tester.tap(find.text('粘贴图片'));
      await tester.pumpAndSettle();
      expect(customTriggered, isTrue);

      await tester.tap(find.text('返回'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('更多文本操作'), findsOneWidget);
    });

    testWidgets('兼容深色/纯黑主题、液态玻璃、无玻璃降级及减少动态效果模式', (tester) async {
      final scenarios = [
        (
          glass: true,
          brightness: Brightness.dark,
          pureBlack: true,
          reduced: false,
        ),
        (
          glass: true,
          brightness: Brightness.light,
          pureBlack: false,
          reduced: false,
        ),
        (
          glass: false,
          brightness: Brightness.dark,
          pureBlack: false,
          reduced: true,
        ),
      ];

      for (final s in scenarios) {
        await tester.pumpWidget(
          wrapHost(
            glassEnabled: s.glass,
            brightness: s.brightness,
            pureBlack: s.pureBlack,
            disableAnimations: s.reduced,
            child: Stack(
              children: [
                GlassTextContextMenu.buttonItems(
                  anchors: const TextSelectionToolbarAnchors(
                    primaryAnchor: Offset(180, 260),
                  ),
                  buttonItems: [
                    ContextMenuButtonItem(
                      type: ContextMenuButtonType.copy,
                      onPressed: () {},
                    ),
                    ContextMenuButtonItem(
                      type: ContextMenuButtonType.paste,
                      onPressed: () {},
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('glass-text-context-menu')),
          findsOneWidget,
        );
        expect(find.text('复制'), findsOneWidget);
        expect(find.text('粘贴'), findsOneWidget);
      }
    });
  });

  group('新版玻璃与设置页 UI 完整性回归', () {
    testWidgets(
      '新版玻璃模式下设置各二级页无重复开关、无 ListTile 遮挡异常且 showGlassSheet 兼容 Material 表单',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final harness = UiStoreHarness();
        addTearDown(harness.close);
        final store = await harness.openDefault();
        await store.finishDeckOnboarding();
        store.preferences
          ..theme = 'light'
          ..liquidGlass = 'ultra';
        await store.savePreferences();

        await tester.pumpWidget(MecardApp(store: store));
        await tester.pumpAndSettle();

        // 切换到设置页并依次检查外观与阅读、学习偏好、资料与备份（含 WebDAV 表单）
        final settingsRect = tester.getRect(find.text('设置').last);
        await tester.tapAt(settingsRect.center);
        await tester.pumpAndSettle();

        for (final pageTitle in ['外观与阅读', '学习偏好', '资料与备份']) {
          await centerInView(tester, find.text(pageTitle).first);
          await tester.tap(find.text(pageTitle).first);
          // 检验 _RowExpandTransition 过渡中帧也绝不出现红字黄双下划线。
          await tester.pump(const Duration(milliseconds: 80));
          assertNoDebugFallbackText(tester, scene: '$pageTitle 展开过渡中');
          await tester.pumpAndSettle();
          assertNoDebugFallbackText(tester, scene: pageTitle);

          final scrollables = find.byType(Scrollable);
          if (scrollables.evaluate().isNotEmpty) {
            final pos = tester
                .state<ScrollableState>(scrollables.first)
                .position;
            final steps = pos.maxScrollExtent <= 0
                ? 0
                : (pos.maxScrollExtent / 260).ceil().clamp(1, 12);
            for (var i = 0; i <= steps; i++) {
              if (steps > 0) {
                pos.jumpTo(pos.maxScrollExtent * i / steps);
                await tester.pumpAndSettle();
              }
              final seenTitles = <String>{};
              for (final el in find.byType(GlassSwitchListTile).evaluate()) {
                final tile = el.widget as GlassSwitchListTile;
                if (tile.title case final Text text when text.data != null) {
                  expect(
                    seenTitles.add(text.data!.trim()),
                    isTrue,
                    reason: '[$pageTitle] 存在重复开关: ${text.data}',
                  );
                }
              }
            }
            if (steps > 0) {
              pos.jumpTo(0);
              await tester.pumpAndSettle();
            }
          }
          expect(tester.takeException(), isNull, reason: '[$pageTitle] 抛出异常');

          await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
          await tester.pumpAndSettle();
        }

        // 验证新版玻璃模式下 showGlassSheet 可安全承载无显式颜色的标题、TextField 与 ListTile
        final navContext = tester.element(find.byType(Navigator).first);
        final sheetFuture = showGlassSheet<void>(
          context: navContext,
          builder: (sheetContext) => Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '弹窗标题',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                const TextField(
                  contextMenuBuilder: glassTextContextMenuBuilder,
                  decoration: InputDecoration(labelText: '测试输入框'),
                ),
                ListTile(
                  title: const Text('关闭面板'),
                  onTap: () => Navigator.pop(sheetContext),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        assertNoDebugFallbackText(tester, scene: '新版玻璃 showGlassSheet');
        await tester.tap(find.text('关闭面板'));
        await tester.pumpAndSettle();
        await sheetFuture;
      },
    );

    testWidgets('新版玻璃编辑卡片页：插入挖空底部弹窗与模板库零调试红字黄线', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final harness = UiStoreHarness();
      addTearDown(harness.close);
      final store = await harness.openDefault();
      await store.finishDeckOnboarding();
      await store.putDeck(
        DeckData(id: 'ui-audit-deck', name: '对齐验收牌组', chapters: ['第一章']),
      );
      store.preferences
        ..theme = 'light'
        ..liquidGlass = 'ultra';
      await store.savePreferences();

      await tester.pumpWidget(MecardApp(store: store));
      await tester.pumpAndSettle();

      // 进入牌组并新建卡片进入编辑页。
      final deckTabRect = tester.getRect(find.text('牌组').last);
      await tester.tapAt(deckTabRect.center);
      await tester.pumpAndSettle();
      await centerInView(tester, find.text('对齐验收牌组'));
      await tester.tap(find.text('对齐验收牌组'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('写卡片'));
      await tester.pumpAndSettle();
      assertNoDebugFallbackText(tester, scene: '新版玻璃编辑卡片页');

      // 断言顶栏左侧返回按钮与右侧保存玻璃胶囊严格等高（44dp）且垂直居中对齐。
      final backRect = tester.getRect(
        find.ancestor(
          of: find.byIcon(Icons.arrow_back_rounded).first,
          matching: find.byType(IconButton),
        ),
      );
      final saveGlassRect = tester.getRect(
        find
            .ancestor(of: find.text('保存'), matching: find.byType(LiquidGlass))
            .first,
      );
      expect(
        saveGlassRect.height,
        closeTo(44.0, 1.0),
        reason: '顶栏保存玻璃胶囊高度应锁定在 44dp，不能被 AppBar.actions 拉伸至 56dp',
      );
      expect(
        (backRect.height - saveGlassRect.height).abs(),
        lessThanOrEqualTo(1.0),
        reason: '顶栏返回按钮(${backRect.height})与保存胶囊(${saveGlassRect.height})应等高对齐',
      );
      expect(
        (backRect.center.dy - saveGlassRect.center.dy).abs(),
        lessThanOrEqualTo(1.0),
        reason: '顶栏返回按钮与保存胶囊垂直中心应一致',
      );

      // 断言编辑页「标签」液态玻璃输入框与右侧「选择章节」胶囊严格等高（44dp）且垂直中心对齐。
      final tagFieldRect = tester.getRect(find.byType(AppFormField).first);
      final chapterRect = tester.getRect(find.byTooltip('选择章节'));
      expect(
        tagFieldRect.height,
        closeTo(44.0, 1.0),
        reason: '编辑页标签玻璃输入框高度应锁定 44dp',
      );
      expect(
        (tagFieldRect.height - chapterRect.height).abs(),
        lessThanOrEqualTo(1.0),
        reason:
            '标签输入框(${tagFieldRect.height})与章节胶囊(${chapterRect.height})应等高对齐',
      );
      expect(
        (tagFieldRect.center.dy - chapterRect.center.dy).abs(),
        lessThanOrEqualTo(1.0),
        reason: '标签输入框与章节胶囊垂直中心应一致',
      );

      // 打开「插入挖空」底部玻璃弹窗，锁定复现并验证绝无红字+双黄下划线。
      await tester.tap(find.byTooltip('挖空'));
      await tester.pumpAndSettle();
      expect(find.text('插入挖空'), findsWidgets);
      expect(find.text('挖空组号'), findsOneWidget);
      assertNoDebugFallbackText(tester, scene: '新版玻璃插入挖空弹窗');
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      // 打开「卡片模板库」底部玻璃弹窗并检验文字样式。
      await tester.tap(find.byTooltip('卡片模板库'));
      await tester.pumpAndSettle();
      expect(find.text('卡片模板库'), findsOneWidget);
      assertNoDebugFallbackText(tester, scene: '新版玻璃卡片模板库弹窗');
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('关闭模板库'));
      await tester.pumpAndSettle();
    });

    testWidgets('外观与阅读页切换液态玻璃开关：过渡零异常、不闪红字且滑块位置稳定', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 校验旧版本持久化 JSON 含 useModernGlass 字段时可兼容读取不报错。
      final legacyPrefs = Preferences.fromJson(const {
        'useModernGlass': false,
        'liquidGlass': 'ultra',
      });
      expect(legacyPrefs.liquidGlass, 'ultra');

      final harness = UiStoreHarness();
      addTearDown(harness.close);
      final store = await harness.openDefault();
      await store.finishDeckOnboarding();
      store.preferences
        ..theme = 'light'
        ..liquidGlass = 'ultra';
      await store.savePreferences();

      await tester.pumpWidget(MecardApp(store: store));
      await tester.pumpAndSettle();

      await tester.tapAt(tester.getRect(find.text('设置').last).center);
      await tester.pumpAndSettle();
      await centerInView(tester, find.text('外观与阅读').first);
      await tester.tap(find.text('外观与阅读').first);
      await tester.pumpAndSettle();

      // 确认已彻底移除双轨“使用新版玻璃组件”开关。
      expect(find.text('使用新版玻璃组件'), findsNothing);

      // 校验纯黑开关在液态玻璃下保持 63dp 原生宽度且处于实心卡片作用域中。
      final pureBlackTile = find.widgetWithText(
        GlassSwitchListTile,
        '深色模式使用纯黑',
      );
      await tester.scrollUntilVisible(
        pureBlackTile,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final pureBlackSwitch = find.descendant(
        of: pureBlackTile,
        matching: find.byType(CommonSwitch),
      );
      final modernSwitchSize = tester.getSize(
        find.descendant(
          of: pureBlackSwitch,
          matching: find.byType(modern.GlassSwitch),
        ),
      );
      expect(
        modernSwitchSize.width,
        closeTo(63.0, 0.5),
        reason: 'modern.GlassSwitch 应保持原生 63dp 宽度，不能被外层槽位压窄变形',
      );
      expect(
        modern.InheritedGlassSurfaceStyle.maybeOf(
          tester.element(pureBlackSwitch),
        ),
        modern.GlassSurfaceStyle.solid,
      );

      // 滚动到液态玻璃档位选择与质感预览区域。
      await tester.scrollUntilVisible(
        find.text('透明度'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await centerInView(tester, find.byTooltip('预览下一项'));
      await tester.tap(find.byTooltip('预览下一项'));
      await tester.pumpAndSettle();

      // 校验开关、滑块与底栏外层 AnimatedSwitcher 的 Stack 均保持 Clip.none。
      for (final host in [
        find.byType(AppSlider).first,
        find.byType(FloatingNavigationBar).first,
      ]) {
        final switcher = find.descendant(
          of: host,
          matching: find.byType(AnimatedSwitcher),
        );
        final stack = tester.widget<Stack>(
          find.descendant(of: switcher, matching: find.byType(Stack)).first,
        );
        expect(stack.clipBehavior, Clip.none);
      }

      final opacityLabelBefore = tester.getRect(find.text('透明度'));

      // 切换液态玻璃：超高 -> 关闭 -> 超高，检验过渡中帧无异常、无红字且下方滑块位置稳定。
      final offOption = find.bySemanticsLabel('液态玻璃：关闭');
      await tester.scrollUntilVisible(
        offOption,
        -160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(offOption);
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.takeException(), isNull);
      assertNoDebugFallbackText(tester, scene: '液态玻璃切关闭过渡中');
      await tester.pumpAndSettle();
      expect(store.preferences.liquidGlass, 'none');

      final ultraOption = find.bySemanticsLabel('液态玻璃：超高');
      await tester.tap(ultraOption);
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.takeException(), isNull);
      assertNoDebugFallbackText(tester, scene: '液态玻璃切超高过渡中');
      await tester.pumpAndSettle();
      expect(store.preferences.liquidGlass, 'ultra');

      await tester.scrollUntilVisible(
        find.text('透明度'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final opacityLabelAfter = tester.getRect(find.text('透明度'));
      expect(opacityLabelAfter.height, closeTo(opacityLabelBefore.height, 1.0));
    });

    testWidgets('LiquidGlassFade 仅在半透明过渡期推送离屏合成层，静止满不透明直通绘制', (tester) async {
      final opacity = ValueNotifier<double>(1.0);
      addTearDown(opacity.dispose);
      final animation = ProxyAnimation(AlwaysStoppedAnimation<double>(1.0));
      void sync() =>
          animation.parent = AlwaysStoppedAnimation<double>(opacity.value);
      opacity.addListener(sync);
      addTearDown(() => opacity.removeListener(sync));

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LiquidGlassFade(
            opacity: animation,
            child: const SizedBox.square(dimension: 24),
          ),
        ),
      );
      final render = tester.renderObject(find.byType(LiquidGlassFade));
      expect(render.needsCompositing, isFalse);

      opacity.value = 0.5;
      await tester.pump();
      expect(render.needsCompositing, isTrue);

      opacity.value = 1.0;
      await tester.pump();
      expect(render.needsCompositing, isFalse);
    });

    testWidgets('液态玻璃全套补充控件（复选框、折叠面板、芯片、紧凑滑块与表单清除/报错）对齐且交互正常', (tester) async {
      var checked = false;
      var selectedChip = false;
      var chipDeleted = false;
      var sliderVal = 0.0;
      String? errorText;
      final ctrl = TextEditingController(text: '初始文本');
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        wrapHost(
          child: StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      AppCheckbox(
                        value: checked,
                        semanticLabel: '选择卡片',
                        onChanged: (v) => setState(() => checked = v!),
                      ),
                      const SizedBox(width: 8),
                      AppChip(
                        label: '数学',
                        selected: selectedChip,
                        onPressed: () =>
                            setState(() => selectedChip = !selectedChip),
                        onDeleted: () => setState(() => chipDeleted = true),
                        deleteSemanticLabel: '删除标签',
                        fallback: const SizedBox.shrink(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  AppSlider(
                    value: sliderVal,
                    min: -15,
                    max: 15,
                    compact: true,
                    onChanged: (v) => setState(() => sliderVal = v),
                  ),
                  const SizedBox(height: 12),
                  AppFormField(
                    TextField(
                      controller: ctrl,
                      decoration: InputDecoration(
                        labelText: '牌组名称',
                        hintText: '请输入名称',
                        errorText: errorText,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  AppDisclosureTile(
                    title: const Text('展开规则'),
                    children: const [Text('详细规则正文内容')],
                  ),
                  TextButton(
                    onPressed: () => setState(() => errorText = '名称不能为空'),
                    child: const Text('触发校验'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 复选框几何锁定 44×44 触控区且点击可切换。
      expect(tester.getSize(find.byType(AppCheckbox)), const Size(44, 44));
      await tester.tap(find.byType(AppCheckbox));
      await tester.pumpAndSettle();
      expect(checked, isTrue);

      // 2. 紧凑滑块槽高精准保持 36dp，不撑胖窄工具栏。
      expect(tester.getSize(find.byType(AppSlider)).height, closeTo(36.0, 0.5));

      // 3. 玻璃芯片严守紧凑高度（<= 34dp），点击与删除回调均正常。
      expect(
        tester.getSize(find.byType(AppChip)).height,
        lessThanOrEqualTo(34),
      );
      await tester.tap(find.text('数学'));
      await tester.pumpAndSettle();
      expect(selectedChip, isTrue);
      await tester.tap(find.bySemanticsLabel('删除标签'));
      await tester.pumpAndSettle();
      expect(chipDeleted, isTrue);

      // 4. 表单水滴清除按钮清空文本，校验错误提示浮现零异常。
      expect(ctrl.text, '初始文本');
      await tester.tap(find.bySemanticsLabel('清空输入'));
      await tester.pumpAndSettle();
      expect(ctrl.text, isEmpty);
      await tester.tap(find.text('触发校验'));
      await tester.pumpAndSettle();
      expect(find.text('名称不能为空'), findsOneWidget);

      // 5. 玻璃折叠面板点击展开并显示正文。
      expect(find.text('详细规则正文内容'), findsNothing);
      await tester.tap(find.text('展开规则'));
      await tester.pumpAndSettle();
      expect(find.text('详细规则正文内容'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
