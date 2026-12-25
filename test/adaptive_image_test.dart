import 'dart:io' show zlib;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/content/image_mask.dart';
import 'package:mecard/ui/adaptive_image.dart';
import 'package:mecard/ui/content_view.dart';
import 'package:mecard/ui/glass/goo.dart';
import 'package:mecard/ui/glass/liquid_glass.dart';
import 'package:mecard/ui/image_mask_view.dart' show boundedMaskCacheHeight;

import 'support/ui_test_harness.dart';

/// 构造包含指定尺寸与 EXIF Orientation（可选大端/小端）的最小合法 JPEG 头。
Uint8List _makeJpegHeaderWithExif({
  required int sofWidth,
  required int sofHeight,
  required int orientation,
  required bool bigEndian,
}) {
  final out = BytesBuilder();
  // 图像起始标记（SOI）。
  out.add(const [0xFF, 0xD8]);

  // APP1 段的 EXIF 数据。
  final tiff = ByteData(26);
  final endian = bigEndian ? Endian.big : Endian.little;
  if (bigEndian) {
    tiff.setUint8(0, 0x4D); // 'M'
    tiff.setUint8(1, 0x4D); // 'M'
  } else {
    tiff.setUint8(0, 0x49); // 'I'
    tiff.setUint8(1, 0x49); // 'I'
  }
  tiff.setUint16(2, 0x002A, endian);
  tiff.setUint32(4, 8, endian); // IFD0 offset
  tiff.setUint16(8, 1, endian); // 1 entry
  tiff.setUint16(10, 0x0112, endian); // Orientation tag
  tiff.setUint16(12, 3, endian); // SHORT
  tiff.setUint32(14, 1, endian); // count = 1
  tiff.setUint16(18, orientation, endian); // value
  tiff.setUint32(22, 0, endian); // next IFD

  final app1Payload = BytesBuilder()
    ..add(const [0x45, 0x78, 0x69, 0x66, 0x00, 0x00])
    ..add(tiff.buffer.asUint8List());
  final app1Bytes = app1Payload.toBytes();
  final app1Len = app1Bytes.length + 2;
  out.add([0xFF, 0xE1, (app1Len >> 8) & 0xFF, app1Len & 0xFF]);
  out.add(app1Bytes);

  // 基线帧起始标记（SOF0）。
  out.add([
    0xFF,
    0xC0,
    0x00,
    0x0B, // length = 11
    0x08, // precision
    (sofHeight >> 8) & 0xFF,
    sofHeight & 0xFF,
    (sofWidth >> 8) & 0xFF,
    sofWidth & 0xFF,
    0x01,
    0x01,
    0x11,
    0x00,
  ]);
  // 图像结束标记（EOI）。
  out.add(const [0xFF, 0xD9]);
  return out.toBytes();
}

int _crc32(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final b in bytes) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
    }
  }
  return crc ^ 0xFFFFFFFF;
}

void _writePngChunk(BytesBuilder out, String type, List<int> data) {
  final header = ByteData(4)..setUint32(0, data.length, Endian.big);
  out.add(header.buffer.asUint8List());
  final typeAndData = <int>[...type.codeUnits, ...data];
  out.add(typeAndData);
  final crc = ByteData(4)..setUint32(0, _crc32(typeAndData), Endian.big);
  out.add(crc.buffer.asUint8List());
}

/// 纯 Dart 同步生成任意尺寸的合法 RGBA PNG（避免在 widget 测试中反复走引擎异步编码阻塞）。
Uint8List _makeSolidPng(int width, int height, Color color) {
  final out = BytesBuilder()
    ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  final ihdr = ByteData(13)
    ..setUint32(0, width, Endian.big)
    ..setUint32(4, height, Endian.big)
    ..setUint8(8, 8) // 位深度。
    ..setUint8(9, 6) // RGBA 颜色类型。
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  _writePngChunk(out, 'IHDR', ihdr.buffer.asUint8List());

  final r = (color.r * 255).round();
  final g = (color.g * 255).round();
  final b = (color.b * 255).round();
  final a = (color.a * 255).round();
  final rowLen = 1 + width * 4;
  final raw = Uint8List(rowLen * height);
  for (var y = 0; y < height; y++) {
    final rowStart = y * rowLen;
    raw[rowStart] = 0; // filter None
    for (var x = 0; x < width; x++) {
      final p = rowStart + 1 + x * 4;
      raw[p] = r;
      raw[p + 1] = g;
      raw[p + 2] = b;
      raw[p + 3] = a;
    }
  }
  _writePngChunk(out, 'IDAT', zlib.encode(raw));
  _writePngChunk(out, 'IEND', const []);
  return out.toBytes();
}

Future<void> _openFullscreenViewer(
  WidgetTester tester, {
  List<Size> sizes = const [Size(96, 96)],
  int initialIndex = 0,
  bool reducedMotion = false,
}) async {
  final items = [
    for (final size in sizes)
      FullscreenImageItem(
        bytes: _makeSolidPng(
          size.width.toInt(),
          size.height.toInt(),
          const Color(0xFF3B82F6),
        ),
        knownSize: size,
      ),
  ];
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAdaptiveFullscreenImage(
              context: context,
              bytes: items.first.bytes,
              gallery: items,
              initialIndex: initialIndex,
            ),
            child: const Text('打开预览'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开预览'));
  await tester.pumpAndSettle();
}

void main() {
  test('probeImageSize 识别 JPEG EXIF 方向，自适应布局准确处理小图、超宽图、竖拍图与超长竖图', () {
    // 1. JPEG EXIF Orientation 6 (小端/大端) 正确交换宽高，Orientation 1 保持不变。
    final portraitLe = _makeJpegHeaderWithExif(
      sofWidth: 4000,
      sofHeight: 3000,
      orientation: 6,
      bigEndian: false,
    );
    expect(probeImageSize(portraitLe), const Size(3000, 4000));

    final portraitBe = _makeJpegHeaderWithExif(
      sofWidth: 4000,
      sofHeight: 3000,
      orientation: 8,
      bigEndian: true,
    );
    expect(probeImageSize(portraitBe), const Size(3000, 4000));

    final normalLandscape = _makeJpegHeaderWithExif(
      sofWidth: 4000,
      sofHeight: 3000,
      orientation: 1,
      bigEndian: false,
    );
    expect(probeImageSize(normalLandscape), const Size(4000, 3000));

    // 2. 小图（64×64）：不强行拉伸成大块糊图，且缓存不反向放大。
    final small = computeAdaptiveImageLayout(
      imageSize: const Size(64, 64),
      maxWidth: 340,
      viewportHeight: 800,
      dpr: 2,
    );
    expect(small.isSmallImage, isTrue);
    expect(small.displaySize.width, lessThanOrEqualTo(64));
    expect(small.displaySize.height, lessThanOrEqualTo(64));
    expect(small.cacheBounds.cacheWidth, isNull);
    expect(small.cacheBounds.cacheHeight, isNull);

    // 3. 超宽图（3000×120）：保持完整不裁切、提供最小可点框高、绝不触发反向放大。
    final ultraWide = computeAdaptiveImageLayout(
      imageSize: const Size(3000, 120),
      maxWidth: 340,
      viewportHeight: 800,
      dpr: 2,
    );
    expect(ultraWide.isUltraWide, isTrue);
    expect(ultraWide.fit, BoxFit.contain);
    expect(ultraWide.minFrameHeight, greaterThanOrEqualTo(48));
    expect(ultraWide.cacheBounds.cacheHeight, isNull);
    expect(ultraWide.cacheBounds.cacheWidth, isNotNull);
    expect(ultraWide.cacheBounds.cacheWidth!, lessThan(3000));
    expect(boundedMaskCacheHeight(const Size(3000, 120), 200, 2), isNull);

    // 4. 常规竖拍照片（1200×1800）：高度舒展大于旧 260px 限高，保持完整展示。
    final portrait = computeAdaptiveImageLayout(
      imageSize: const Size(1200, 1800),
      maxWidth: 340,
      viewportHeight: 800,
      dpr: 2,
    );
    expect(portrait.isLongPortrait, isFalse);
    expect(portrait.fit, BoxFit.contain);
    expect(portrait.displaySize.height, greaterThan(320));

    // 5. 超长竖图（1080×4800）：普通图采用顶部铺宽预览，遮挡图（allowLongCrop=false）不裁切。
    final longImg = computeAdaptiveImageLayout(
      imageSize: const Size(1080, 4800),
      maxWidth: 340,
      viewportHeight: 800,
      dpr: 2,
      allowLongCrop: true,
    );
    expect(longImg.isLongPortrait, isTrue);
    expect(longImg.fit, BoxFit.cover);
    expect(longImg.alignment, Alignment.topCenter);
    expect(longImg.displaySize.width, closeTo(340, 0.5));

    final longMask = computeAdaptiveImageLayout(
      imageSize: const Size(1080, 4800),
      maxWidth: 340,
      viewportHeight: 800,
      dpr: 2,
      allowLongCrop: false,
    );
    expect(longMask.isLongPortrait, isFalse);
    expect(longMask.fit, BoxFit.contain);

    // 6. 极端超长截图解码边长不超过硬件纹理封顶 4096。
    final extremeCache = computeImageCacheBounds(
      imageSize: const Size(1000, 12000),
      renderedWidth: 340,
      renderedHeight: 4080,
      dpr: 2,
    );
    expect(
      (extremeCache.cacheHeight ?? extremeCache.cacheWidth)!,
      lessThanOrEqualTo(4096),
    );

    // 7. 智能多图并排算法：2 张竖图双列等高并排、4 张 2×2、超宽图独立满宽、小图标自然并排。
    final twoPortrait = computeImageGalleryRows(
      imageSizes: const [Size(400, 720), Size(400, 720)],
      maxWidth: 340,
      viewportHeight: 800,
      dpr: 2,
      gap: 8,
    );
    expect(twoPortrait.length, 1);
    expect(twoPortrait.first.tiles.length, 2);
    expect(
      twoPortrait.first.tiles[0].size.width +
          twoPortrait.first.tiles[1].size.width +
          8,
      closeTo(340, 0.5),
    );
    expect(
      twoPortrait.first.tiles[0].size.height,
      closeTo(twoPortrait.first.tiles[1].size.height, 0.1),
    );

    final fourGrid = computeImageGalleryRows(
      imageSizes: const [
        Size(600, 800),
        Size(600, 800),
        Size(600, 800),
        Size(600, 800),
      ],
      maxWidth: 340,
      viewportHeight: 800,
      dpr: 2,
    );
    expect(fourGrid.length, 2);
    expect(fourGrid[0].tiles.length, 2);
    expect(fourGrid[1].tiles.length, 2);

    final mixedWide = computeImageGalleryRows(
      imageSizes: const [
        Size(1200, 300), // 超宽横幅独占整行
        Size(400, 700),
        Size(400, 700),
      ],
      maxWidth: 340,
      viewportHeight: 800,
      dpr: 2,
    );
    expect(mixedWide.length, 2);
    expect(mixedWide[0].tiles.length, 1);
    expect(mixedWide[1].tiles.length, 2);
  });

  testWidgets('多形态卡片自适应并排展示、长图查看、底色旋转与窄屏大字零溢出', (tester) async {
    // 1. 连续多张竖图自动水平并排且全屏相册支持左右切换
    {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final harness = UiStoreHarness();
      final store = await tester.runAsync(() => harness.openDefault());
      addTearDown(() => tester.runAsync(() => harness.close()));

      final p1 = _makeSolidPng(360, 640, const Color(0xFF6366F1));
      final p2 = _makeSolidPng(360, 640, const Color(0xFFEC4899));
      final id1 = await tester.runAsync(() => store!.addMedia('p1.png', p1));
      final id2 = await tester.runAsync(() => store!.addMedia('p2.png', p2));

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, brightness: Brightness.light),
          home: LiquidGlassScope(
            enabled: false,
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ContentView(
                  source: '![](media:$id1)\n\n![](media:$id2)',
                  store: store!,
                  revealed: true,
                  pendingMedia: {id1!: p1, id2!: p2},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final imgs = find.byType(Image);
      expect(imgs, findsNWidgets(2));
      final r1 = tester.getRect(imgs.at(0));
      final r2 = tester.getRect(imgs.at(1));
      // 两张图应水平并排在同一行，而非上下堆叠。
      expect((r1.center.dy - r2.center.dy).abs(), lessThan(2.0));
      expect(r2.left, greaterThan(r1.right));
      expect(r1.height, closeTo(r2.height, 1.0));

      // 点击第 1 张图打开全屏相册，支持翻到第 2 张。
      await tester.tap(imgs.at(0));
      await tester.pumpAndSettle();
      expect(find.text('图片预览 · 1/2'), findsOneWidget);

      final dock = find.byType(GooSurface);
      final pills = find.descendant(of: dock, matching: find.byType(GooPane));
      final dockScroll = find.ancestor(
        of: dock,
        matching: find.byType(Scrollable),
      );
      final navBack = find.byTooltip('上一张');
      final navForward = find.byTooltip('下一张');
      final fit = find.widgetWithText(TextButton, '适应宽度');
      final backdrop = find.widgetWithText(TextButton, '暗底');
      final rotate = find.widgetWithText(TextButton, '旋转');

      void expectDockFits(double width, double margin) {
        final dockRect = tester.getRect(dock);
        expect(dockRect.width, lessThanOrEqualTo(285));
        expect(dockRect.left, greaterThanOrEqualTo(margin));
        expect(width - dockRect.right, greaterThanOrEqualTo(margin));
        expect(
          tester.state<ScrollableState>(dockScroll).position.maxScrollExtent,
          0,
        );
        for (final control in [navBack, navForward, fit, backdrop, rotate]) {
          final rect = tester.getRect(control);
          expect(dockRect.intersect(rect), rect);
        }
        expect(pills, findsNWidgets(2));
        expect(tester.getSize(pills.at(0)).height, 40);
        expect(tester.getSize(pills.at(1)).height, 40);
      }

      expectDockFits(360, 35);
      await tester.tap(find.byTooltip('下一张'));
      await tester.pumpAndSettle();
      expect(find.text('图片预览 · 2/2'), findsOneWidget);
      tester.view.physicalSize = const Size(320, 568);
      await tester.pumpAndSettle();
      expectDockFits(320, 16);

      // 极窄屏的大字号保留横向滚动，末端的旋转按钮仍可操作。
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      await tester.ensureVisible(rotate);
      await tester.pumpAndSettle();
      await tester.tap(rotate);
      await tester.pumpAndSettle();
      expect(find.text('复原'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭预览'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    // 2. 卡片内多形态图片自适应展示，长图全屏查看支持适应宽度、底色切换、旋转与窄屏大字零溢出
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    {
      tester.view.physicalSize = const Size(390, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final harness = UiStoreHarness();
      final store = await tester.runAsync(() => harness.openDefault());
      addTearDown(() => tester.runAsync(() => harness.close()));

      final longBytes = _makeSolidPng(240, 1100, const Color(0xFF3B82F6));
      final wideBytes = _makeSolidPng(640, 80, const Color(0xFF10B981));
      final smallBytes = _makeSolidPng(56, 56, const Color(0xFFF59E0B));

      final longId = await tester.runAsync(
        () => store!.addMedia('long.png', longBytes),
      );
      final wideId = await tester.runAsync(
        () => store!.addMedia('wide.png', wideBytes),
      );
      final smallId = await tester.runAsync(
        () => store!.addMedia('small.png', smallBytes),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, brightness: Brightness.light),
          home: LiquidGlassScope(
            enabled: false,
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ContentView(
                  source:
                      '![](media:$longId)\n\n一段正文\n\n![](media:$wideId)\n\n![](media:$smallId)',
                  store: store!,
                  revealed: true,
                  pendingMedia: {
                    longId!: longBytes,
                    wideId!: wideBytes,
                    smallId!: smallBytes,
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 超长图应显示「长图 · 查看全图」提示角标。
      expect(find.text('长图 · 查看全图'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 点击长图进入沉浸式全屏查看器，默认启用适应宽度（工具栏显示“适应全屏”切换按钮）。
      await tester.tap(find.bySemanticsLabel('放大查看完整长图'));
      await tester.pumpAndSettle();
      expect(find.text('图片预览'), findsOneWidget);
      expect(find.text('适应全屏'), findsOneWidget);
      expect(find.text('暗底'), findsOneWidget);

      // 切换背景底色（2 字 ↔ 3 字）及点击旋转时，底部“旋转”按钮位置应保持稳定不漂移。
      final rotateRectBefore = tester.getRect(find.text('旋转'));
      await tester.tap(find.text('暗底'));
      await tester.pumpAndSettle();
      expect(find.text('纸底'), findsOneWidget);
      await tester.tap(find.text('纸底'));
      await tester.pumpAndSettle();
      expect(find.text('透明底'), findsOneWidget);
      expect(
        tester.getRect(find.text('旋转')).center.dx,
        closeTo(rotateRectBefore.center.dx, 0.5),
      );

      // 旋转后“复原”在顶栏平滑出现，不推挤底部按钮。
      await tester.tap(find.text('旋转'));
      await tester.pumpAndSettle();
      expect(find.text('复原'), findsOneWidget);
      expect(tester.getSize(find.byType(CloseButton)), const Size.square(44));
      expect(tester.getSize(find.widgetWithText(TextButton, '复原')).height, 44);
      expect(
        tester.getRect(find.text('旋转')).center.dx,
        closeTo(rotateRectBefore.center.dx, 0.5),
      );
      await tester.tap(find.text('复原'));
      await tester.pumpAndSettle();

      // 窄屏 + 1.6× 大字零溢出。
      tester.view.physicalSize = const Size(320, 668);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 关闭查看器回到卡片。
      await tester.tap(find.byTooltip('关闭预览'));
      await tester.pumpAndSettle();
      expect(find.text('长图 · 查看全图'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('全屏相册手势：捏合禁翻页、单双击、两指缩放优先下拉、下拉回弹关闭与桌面按键控制', (tester) async {
    Future<void> resetViewer() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }

    // 1. 相册可左右滑动，捏合放大后拖图不会翻页
    {
      await _openFullscreenViewer(
        tester,
        sizes: const [Size(96, 96), Size(120, 80)],
        initialIndex: 1,
      );
      final gallery = find.byType(PageView);
      final canvas = find.byType(InteractiveViewer);
      final center = tester.getCenter(gallery);
      final swipeRight = Offset(tester.getSize(gallery).width * 0.6, 0);

      expect(find.text('图片预览 · 2/2'), findsOneWidget);
      await tester.dragFrom(center, swipeRight);
      await tester.pumpAndSettle();
      expect(find.text('图片预览 · 1/2'), findsOneWidget);
      await tester.dragFrom(center, -swipeRight);
      await tester.pumpAndSettle();
      expect(find.text('图片预览 · 2/2'), findsOneWidget);

      final left = await tester.startGesture(center - const Offset(35, 0));
      final right = await tester.startGesture(center + const Offset(35, 0));
      await tester.pump();
      await left.moveBy(const Offset(-35, 0));
      await right.moveBy(const Offset(35, 0));
      await left.moveBy(const Offset(-45, 0));
      await right.moveBy(const Offset(45, 0));
      await left.up();
      await right.up();
      await tester.pumpAndSettle();
      final viewer = tester.widget<InteractiveViewer>(canvas);
      expect(viewer.panEnabled, isTrue);
      expect(
        tester.widget<PageView>(gallery).physics,
        isA<NeverScrollableScrollPhysics>(),
      );

      await tester.dragFrom(center, swipeRight);
      await tester.pumpAndSettle();
      expect(find.text('图片预览 · 2/2'), findsOneWidget);
      await tester.tap(find.byTooltip('上一张'));
      await tester.pumpAndSettle();
      expect(find.text('图片预览 · 1/2'), findsOneWidget);
      expect(find.textContaining('100%'), findsOneWidget);
      expect(tester.widget<InteractiveViewer>(canvas).panEnabled, isFalse);
      expect(tester.takeException(), isNull);
    }

    // 2. 单击切换工具栏显隐，双击只放大画布
    await resetViewer();
    {
      await _openFullscreenViewer(tester);
      final canvas = find.byType(InteractiveViewer);
      final close = find.byTooltip('关闭预览');
      final rotate = find.text('旋转');
      final center = tester.getCenter(canvas);

      void expectChrome({required bool visible}) {
        for (final control in [close, rotate]) {
          final animation = find.ancestor(
            of: control,
            matching: find.byType(AnimatedOpacity),
          );
          expect(
            tester.widget<AnimatedOpacity>(animation).opacity,
            visible ? 1.0 : 0.0,
          );
          final fade = find
              .descendant(of: animation, matching: find.byType(FadeTransition))
              .first;
          expect(
            tester.widget<FadeTransition>(fade).opacity.value,
            visible ? 1.0 : 0.0,
          );
          expect(
            find.ancestor(
              of: control,
              matching: find.byWidgetPredicate(
                (widget) => widget is IgnorePointer && widget.ignoring,
              ),
            ),
            visible ? findsNothing : findsWidgets,
          );
        }
      }

      expect(find.byType(PageView), findsNothing);
      expectChrome(visible: true);
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expectChrome(visible: false);
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expectChrome(visible: true);

      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expectChrome(visible: true);
      expect(find.textContaining('250%'), findsOneWidget);

      // 连续放大与复原复用同一个动画控制器。
      for (var cycle = 0; cycle < 2; cycle++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
        await tester.pumpAndSettle();
        expect(find.textContaining('100%'), findsOneWidget);
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tapAt(center);
        await tester.pumpAndSettle();
        expect(find.textContaining('250%'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }

    // 3. 两指连续落下后同帧纵向撑开，缩放优先于下拉关闭
    await resetViewer();
    {
      await _openFullscreenViewer(tester);
      final canvas = find.byType(InteractiveViewer);
      final center = tester.getCenter(canvas);
      final upper = await tester.startGesture(center - const Offset(0, 30));
      final lower = await tester.startGesture(center + const Offset(0, 30));

      // 第二指先越过单指拖动阈值，此时两指间距的变化尚未达到缩放阈值。
      await lower.moveBy(const Offset(0, 30));
      await lower.moveBy(const Offset(0, 50));
      await upper.moveBy(const Offset(0, -60));
      await lower.moveBy(const Offset(0, 40));
      await upper.up();
      await lower.up();
      await tester.pumpAndSettle();

      expect(find.text('图片预览'), findsOneWidget);
      expect(tester.getCenter(canvas), center);
      final transform = tester
          .widget<InteractiveViewer>(canvas)
          .transformationController!;
      expect(transform.value.getMaxScaleOnAxis(), greaterThan(1.2));
    }

    // 4. 短距离下拉和指针取消会回弹，长距离下拉松手关闭
    await resetViewer();
    {
      await _openFullscreenViewer(tester);
      final canvas = find.byType(InteractiveViewer);
      final center = tester.getCenter(canvas);

      await tester.timedDragFrom(
        center,
        const Offset(0, 55),
        const Duration(milliseconds: 500),
      );
      await tester.pumpAndSettle();
      expect(tester.getCenter(canvas), center);
      expect(find.text('图片预览'), findsOneWidget);

      final gesture = await tester.startGesture(center);
      await gesture.moveBy(const Offset(0, 145));
      await tester.pump();
      expect(tester.getCenter(canvas).dy, closeTo(center.dy + 145, 0.01));
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(tester.getCenter(canvas), center);
      expect(find.text('图片预览'), findsOneWidget);

      await tester.timedDragFrom(
        center,
        const Offset(0, 155),
        const Duration(milliseconds: 500),
      );
      await tester.pumpAndSettle();
      expect(canvas, findsNothing);
      expect(find.text('打开预览'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    // 5. 桌面按键切图、切底色、旋转、复原、切适应方式并关闭
    await resetViewer();
    {
      await _openFullscreenViewer(
        tester,
        sizes: const [Size(96, 96), Size(72, 250)],
        reducedMotion: true,
      );

      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      expect(find.text('图片预览 · 1/2'), findsOneWidget);
      await press(LogicalKeyboardKey.arrowLeft);
      expect(find.text('图片预览 · 1/2'), findsOneWidget);
      await press(LogicalKeyboardKey.arrowRight);
      expect(find.text('图片预览 · 2/2'), findsOneWidget);
      expect(find.text('适应全屏'), findsOneWidget);
      final viewer = find.byType(InteractiveViewer);
      final longScroll = find.descendant(
        of: viewer,
        matching: find.byType(Scrollable),
      );
      final longCenter = tester.getCenter(viewer);
      final longPosition = tester.state<ScrollableState>(longScroll).position;
      await tester.timedDragFrom(
        longCenter,
        const Offset(0, -160),
        const Duration(milliseconds: 450),
      );
      await tester.pumpAndSettle();
      expect(longPosition.pixels, greaterThan(0));
      await tester.timedDragFrom(
        longCenter,
        const Offset(0, 185),
        const Duration(milliseconds: 450),
      );
      await tester.pumpAndSettle();
      expect(find.text('图片预览 · 2/2'), findsOneWidget);
      await press(LogicalKeyboardKey.arrowRight);
      expect(find.text('图片预览 · 2/2'), findsOneWidget);
      await press(LogicalKeyboardKey.arrowLeft);
      expect(find.text('图片预览 · 1/2'), findsOneWidget);
      expect(find.text('适应宽度'), findsOneWidget);

      await press(LogicalKeyboardKey.keyB);
      expect(find.text('纸底'), findsOneWidget);
      await press(LogicalKeyboardKey.keyB);
      expect(find.text('透明底'), findsOneWidget);
      await press(LogicalKeyboardKey.keyB);
      expect(find.text('暗底'), findsOneWidget);
      await press(LogicalKeyboardKey.keyR);
      expect(find.text('复原'), findsOneWidget);
      await press(LogicalKeyboardKey.digit0);
      expect(find.text('复原'), findsNothing);
      await press(LogicalKeyboardKey.keyR);
      await press(LogicalKeyboardKey.numpad0);
      expect(find.text('复原'), findsNothing);
      await press(LogicalKeyboardKey.keyF);
      expect(find.text('适应全屏'), findsOneWidget);
      await press(LogicalKeyboardKey.keyF);
      expect(find.text('适应宽度'), findsOneWidget);
      await press(LogicalKeyboardKey.escape);
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(tester.takeException(), isNull);
    }

    // 6. 相册翻页动画未过半时可连续前进、反向和手动接管
    await resetViewer();
    {
      await _openFullscreenViewer(
        tester,
        sizes: const [Size(96, 96), Size(120, 80), Size(90, 120)],
      );
      final pages = find.byType(PageView);
      final gallery = tester.widget<PageView>(pages).controller!;

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('图片预览 · 1/3'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(gallery.page, closeTo(2, 0.001));
      expect(find.text('图片预览 · 3/3'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('图片预览 · 3/3'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(gallery.page, closeTo(2, 0.001));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.timedDragFrom(
        tester.getCenter(pages),
        Offset(tester.getSize(pages).width * 0.7, 0),
        const Duration(milliseconds: 700),
      );
      await tester.pumpAndSettle();
      expect(gallery.page, closeTo(1, 0.001));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(gallery.page, closeTo(2, 0.001));
    }

    // 7. 相册快捷键保留 Ctrl+F 和 Alt+方向键给外层处理
    await resetViewer();
    {
      await _openFullscreenViewer(
        tester,
        sizes: const [Size(96, 96), Size(120, 80)],
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();

      expect(find.text('适应宽度'), findsOneWidget);
      expect(find.text('图片预览 · 1/2'), findsOneWidget);
    }
  });
}
