import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;
import 'package:mecard/data/app_store.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/ui/app.dart';
import 'package:mecard/ui/card_layout.dart';
import 'package:mecard/ui/content_view.dart';
import 'package:mecard/ui/glass/adaptive_controls.dart';

import 'support/ui_test_harness.dart';

void main() {
  test('阅读场景偏好兼容、行高段距边界钳制与四套场景一键应用往返', () {
    // 1. 旧偏好沿用原有外观与卡面排版
    {
      final p = Preferences.fromJson({
        'theme': 'dark',
        'dynamicColor': true,
        'cardLayout': 'spacious',
      });
      expect(p.theme, 'dark');
      expect(p.dynamicColor, isTrue);
      expect(p.cardLayout, 'spacious');
      expect(p.readingPreset, 'default');
      expect(p.cardLineHeight, 1.55);
      expect(p.cardParagraphSpacing, 6.0);
    }

    // 2. 未知场景回退默认，行高和段距限制在合法范围内
    {
      final low = Preferences.fromJson({
        'readingPreset': '未知场景',
        'cardLineHeight': .5,
        'cardParagraphSpacing': -1,
      });
      expect(low.readingPreset, 'default');
      expect(low.cardLineHeight, 1.25);
      expect(low.cardParagraphSpacing, 2.0);

      final high = Preferences.fromJson({
        'readingPreset': 'custom',
        'cardLineHeight': 3,
        'cardParagraphSpacing': 40,
      });
      expect(high.readingPreset, 'custom');
      expect(high.cardLineHeight, 2.0);
      expect(high.cardParagraphSpacing, 16.0);
    }

    // 3. 四套场景一键应用后可无损往返，微调保留场景材质
    {
      const expected = {
        'default': (
          'system',
          0xff5479bc,
          'tonalSpot',
          'ultra',
          false,
          1.55,
          6.0,
        ),
        'warm_paper': (
          'light',
          0xff986a45,
          'tonalSpot',
          'ultra',
          false,
          1.7,
          9.0,
        ),
        'deep_night': (
          'dark',
          0xff6e819d,
          'tonalSpot',
          'ultra',
          true,
          1.65,
          8.0,
        ),
        'high_contrast': (
          'system',
          0xff405366,
          'neutral',
          'none',
          false,
          1.65,
          8.0,
        ),
      };
      final p = Preferences(fontSize: 22, reduceMotion: true);
      expect(
        kReadingPresets.map((spec) => spec.id),
        orderedEquals(expected.keys),
      );
      for (final spec in kReadingPresets.reversed) {
        applyReadingPreset(p, spec.id);
        expect(p.readingPreset, spec.id);
        expect((
          p.theme,
          p.color,
          p.colorStyle,
          p.liquidGlass,
          p.pureBlack,
          p.cardLineHeight,
          p.cardParagraphSpacing,
        ), expected[spec.id]);
        expect(p.dynamicColor, isFalse);
        expect(p.fontSize, 22);
        expect(p.reduceMotion, isTrue);
        expect(spec.matches(p), isTrue);
        expect(Preferences.fromJson(p.toJson()).toJson(), p.toJson());
        p.cardLineHeight = 2.0;
        expect(spec.matches(p), isFalse);
        expect(p.readingPreset, spec.id);
      }
    }
  });

  group('外观与阅读', () {
    final harness = UiStoreHarness();
    late AppStore store;
    setUp(() async {
      store = await harness.openDefault();
    });
    tearDown(harness.close);

    Future<void> resetReadingStore(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await harness.close();
      store = await harness.openDefault();
    }

    testWidgets('排版实时联动、深邃夜读返回主题同步、场景材质切换与滑块微调重置', (tester) async {
      // 1. 正文单换行随行高变化，空行与显式段落各自使用段距
      {
        const lineBreak = ValueKey('单换行');
        const blankLine = ValueKey('空行分段');
        const explicit = ValueKey('显式段落');
        store.updatePreferences((p) {
          p.cardLineHeight = 1.25;
          p.cardParagraphSpacing = 2;
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  ContentView(key: lineBreak, source: '甲\n乙', store: store),
                  ContentView(key: blankLine, source: '甲\n\n乙', store: store),
                  ContentView(
                    key: explicit,
                    source: ':::center\n甲\n:::\n:::center\n乙\n:::',
                    store: store,
                  ),
                ],
              ),
            ),
          ),
        );

        Finder textIn(Key key, String text) =>
            find.descendant(of: find.byKey(key), matching: find.text(text));
        double gap(Key key) =>
            tester.getTopLeft(textIn(key, '乙')).dy -
            tester.getBottomLeft(textIn(key, '甲')).dy;
        final wrapped = textIn(lineBreak, '甲\n乙');
        final shortLines = tester.getSize(wrapped).height;
        expect(gap(blankLine), 2);
        expect(gap(explicit), 4);

        store.updatePreferences((p) => p.cardParagraphSpacing = 16);
        await tester.pump();
        expect(tester.getSize(wrapped).height, shortLines);
        expect(gap(blankLine), 16);
        expect(gap(explicit), 32);

        store.updatePreferences((p) => p.cardLineHeight = 2);
        await tester.pump();
        expect(tester.getSize(wrapped).height, greaterThan(shortLines));
        expect(gap(blankLine), 16);
        expect(gap(explicit), 32);
        for (final text in [
          wrapped,
          textIn(blankLine, '甲'),
          textIn(explicit, '甲'),
        ]) {
          expect(_paragraphStyle(tester, text).height, 2);
        }
      }

      // 2. 从深邃夜读返回时，收回中的设置入口已使用深色主题
      await resetReadingStore(tester);
      {
        _setViewport(tester, const Size(430, 850));
        store.updatePreferences((p) => applyReadingPreset(p, 'warm_paper'));
        await _openAppearance(tester, store);
        final back = find.byIcon(Icons.arrow_back_rounded);
        expect(Theme.of(tester.element(back)).brightness, Brightness.light);

        final preset = find.text('深邃夜读');
        await _showSetting(tester, preset);
        await tester.tap(preset);
        await tester.pumpAndSettle();
        expect(Theme.of(tester.element(back)).brightness, Brightness.dark);

        await tester.pageBack();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        final entry = find.descendant(
          of: find.byKey(const ValueKey('row-expand-card')),
          matching: find.widgetWithText(modern.GlassListTile, '外观与阅读'),
        );
        expect(entry, findsOneWidget);
        final context = tester.element(entry);
        final scheme = Theme.of(context).colorScheme;
        expect(scheme.brightness, Brightness.dark);
        expect(
          context.findAncestorWidgetOfExactType<Material>()!.color,
          scheme.surfaceContainerHigh,
        );
        await tester.pumpAndSettle();
        expect(entry, findsNothing);
        expect(find.text('外观与阅读'), findsOneWidget);
      }

      // 3. 通过设置应用阅读场景，保存后预览呈现对应材质
      await resetReadingStore(tester);
      {
        _setViewport(tester, const Size(430, 850));
        await _openAppearance(tester, store);

        var scrollToPreset = 160.0;
        for (final preset in [
          kReadingPresets[1],
          kReadingPresets[2],
          kReadingPresets[3],
          kReadingPresets[0],
        ]) {
          final option = find.text(preset.label);
          await _showSetting(tester, option, delta: scrollToPreset);
          await tester.tap(option);
          await tester.pumpAndSettle();

          expect(store.preferences.readingPreset, preset.id);
          final saved = await _savedPreferences(store);
          expect(saved.readingPreset, preset.id);
          expect(preset.matches(saved), isTrue);

          await _showSetting(tester, find.text('卡面预览'));
          final surface = _cardSurface(tester);
          final scheme = Theme.of(
            tester.element(find.byType(ReadingCardSurface)),
          ).colorScheme;
          final side = (surface.shape! as RoundedSuperellipseBorder).side;
          switch (preset.id) {
            case 'warm_paper':
              expect(surface.color, const Color(0xfffaf4e8));
              expect(side.color, const Color(0xffe1cdb1));
            case 'deep_night':
              expect(scheme.brightness, Brightness.dark);
              expect(surface.color, Colors.black);
              expect(side.color, const Color(0xff303039));
            case 'high_contrast':
              expect(side.width, 1.6);
              expect(side.color, scheme.onSurface.withValues(alpha: .8));
            case 'default':
              expect(surface.color, scheme.surfaceContainerLowest);
              expect(side, BorderSide.none);
          }
          scrollToPreset = -160;
          expect(tester.takeException(), isNull);
        }
      }

      // 4. 滑动时更新真实卡面正文，结束后保存，重置时保留暖纸
      await resetReadingStore(tester);
      {
        _setViewport(tester, const Size(430, 850));
        store.updatePreferences((p) => applyReadingPreset(p, 'warm_paper'));
        await store.savePreferences();
        await _openAppearance(tester, store);
        final paragraph = _previewParagraph();
        final line = find.byWidgetPredicate(
          (widget) =>
              widget is AppSlider &&
              widget.min == Preferences.minCardLineHeight,
        );
        await _showSetting(tester, find.text('正文行高'));
        final lineTrack = tester.getRect(line);
        final gesture = await tester.startGesture(lineTrack.center);
        await gesture.moveTo(
          Offset(lineTrack.center.dx + 12, lineTrack.center.dy),
        );
        await gesture.moveTo(Offset(lineTrack.right - 2, lineTrack.center.dy));
        await tester.pump();
        expect(store.preferences.cardLineHeight, 2.0);
        expect(_paragraphStyle(tester, paragraph).height, 2.0);
        expect((await _savedPreferences(store)).cardLineHeight, 1.7);
        await gesture.up();
        await tester.pumpAndSettle();

        final spacing = find.byWidgetPredicate(
          (widget) =>
              widget is AppSlider &&
              widget.min == Preferences.minCardParagraphSpacing,
        );
        await _showSetting(tester, find.text('段落间距'));
        final spacingTrack = tester.getRect(spacing);
        await tester.dragFrom(
          spacingTrack.center,
          Offset(spacingTrack.width * 0.5, 0),
        );
        await tester.pumpAndSettle();
        final saved = await _savedPreferences(store);
        expect(saved.cardLineHeight, 2.0);
        expect(saved.cardParagraphSpacing, 16.0);
        double previewParagraphGap() =>
            tester.getTopLeft(paragraph).dy -
            tester
                .getBottomLeft(
                  find.descendant(
                    of: find.byType(ContentView),
                    matching: find.textContaining('顶点和开口'),
                  ),
                )
                .dy;
        expect(previewParagraphGap(), 16.0);

        final reset = find.text('恢复默认排版');
        await _showSetting(tester, reset);
        await tester.tap(reset);
        await tester.pumpAndSettle();
        expect(store.preferences.readingPreset, 'warm_paper');
        expect(_cardSurface(tester).color, const Color(0xfffaf4e8));
        expect(_paragraphStyle(tester, paragraph).height, 1.55);
        expect(previewParagraphGap(), 6.0);
        final resetSaved = await _savedPreferences(store);
        expect(resetSaved.cardLineHeight, 1.55);
        expect(resetSaved.cardParagraphSpacing, 6.0);
        final modified = find.textContaining('已微调');
        await _showSetting(tester, modified, delta: -160);
        expect(modified.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('360×640 与 320×568 大字号设置与学习页可滚动', (tester) async {
      for (final viewport in [const Size(360, 640), const Size(320, 568)]) {
        if (viewport.width == 320) await resetReadingStore(tester);
        _setViewport(tester, viewport, textScale: 1.6);
        store.updatePreferences((p) {
          applyReadingPreset(p, 'warm_paper');
          p.reduceMotion = true;
          p.cardLineHeight = 2.0;
          p.cardParagraphSpacing = 16.0;
        });
        await store.putDeck(DeckData(id: 'reading', name: '阅读练习'));
        await store.putCard(
          StudyCard(
            id: 'reading-card',
            deckId: 'reading',
            plan: 'active',
            source: r'''这是一段用于检验窄屏换行的卡片正文，完整显示每一句内容。
## 解题步骤
> 先观察条件与已知量，再确定需要求解的未知量。
- 列出所有可用的关系式。
$$a^2 + b^2 = c^2$$
---
:::center
解答可以在内容区内完整滚动。
:::''',
          ),
        );

        await _openAppearance(tester, store);
        await _showSetting(tester, find.text('高对比专注'));
        await _showSetting(tester, find.text('正文行高'));
        await _showSetting(tester, find.text('段落间距'));
        await _showSetting(tester, find.text('卡面预览'));
        expect(_paragraphStyle(tester, _previewParagraph()).height, 2.0);
        await _showSetting(tester, find.text('恢复默认排版'));
        await _showSetting(tester, find.text('动态效果'));
        expect(tester.takeException(), isNull);

        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(find.text('今日').last);
        await tester.pumpAndSettle();
        final start = find.text('开始今日学习');
        await _showSetting(tester, start);
        await tester.tap(start);
        await tester.pumpAndSettle();
        final content = find.byType(ContentView);
        expect(content, findsOneWidget);
        expect(MediaQuery.textScalerOf(tester.element(content)).scale(10), 16);
        final readingSurface = tester.widget<ReadingCardSurface>(
          find.byType(ReadingCardSurface),
        );
        expect(readingSurface.layout.lineHeight, 2.0);
        expect(readingSurface.layout.paragraphSpacing, 16.0);
        expect(
          _paragraphStyle(tester, find.textContaining('窄屏换行')).height,
          2.0,
        );
        expect(_paragraphStyle(tester, find.text('解题步骤')).height, 2.0);
        expect(
          _paragraphStyle(tester, find.textContaining('先观察条件')).height,
          2.0,
        );
        expect(
          _paragraphStyle(tester, find.textContaining('列出所有')).height,
          2.0,
        );

        await tester.tap(find.text('揭晓答案'));
        await tester.pumpAndSettle();
        final answer = find.text('解答可以在内容区内完整滚动。');
        await centerInView(tester, answer);
        expect(answer.hitTestable(), findsOneWidget);
        expect(_paragraphStyle(tester, answer).height, 2.0);
        expect(
          _paragraphPadding(tester, answer),
          const EdgeInsets.symmetric(vertical: 16),
        );

        store.updatePreferences((p) {
          p.readingPreset = 'custom';
          p.cardLineHeight = 1.75;
        });
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ReadingCardSurface>(find.byType(ReadingCardSurface))
              .layout
              .readingPreset,
          'custom',
        );
        expect(_paragraphStyle(tester, answer).height, 1.75);
        expect(
          (_cardSurface(tester).shape! as RoundedSuperellipseBorder).side,
          BorderSide.none,
        );
        expect(tester.takeException(), isNull);
      }
    });
  });
}

void _setViewport(WidgetTester tester, Size size, {double textScale = 1}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
}

Future<void> _openAppearance(WidgetTester tester, AppStore store) async {
  await tester.pumpWidget(MecardApp(store: store));
  await tester.pumpAndSettle();
  await tester.tap(find.text('设置').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text('外观与阅读'));
  await tester.pumpAndSettle();
}

Future<void> _showSetting(
  WidgetTester tester,
  Finder target, {
  double delta = 150,
}) async {
  await tester.scrollUntilVisible(
    target,
    delta,
    scrollable: find.byType(Scrollable).first,
  );
  await centerInView(tester, target);
}

Future<Preferences> _savedPreferences(AppStore store) async =>
    Preferences.fromJson(decodeObject((await store.setting('preferences'))!));

Material _cardSurface(WidgetTester tester) => tester.widget<Material>(
  find
      .descendant(
        of: find.byType(ReadingCardSurface),
        matching: find.byType(Material),
      )
      .first,
);

Finder _previewParagraph() => find.descendant(
  of: find.byType(ContentView),
  matching: find.textContaining('抛物线的开口方向由'),
);

TextStyle _paragraphStyle(WidgetTester tester, Finder text) =>
    tester.widget<Text>(text).style!;

EdgeInsetsGeometry _paragraphPadding(WidgetTester tester, Finder text) =>
    tester.element(text).findAncestorWidgetOfExactType<Padding>()!.padding;
