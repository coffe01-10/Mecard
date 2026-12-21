import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/content/photo_enhance.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/ui/photo_crop_editor.dart';

void main() {
  test('凸四边形校验、单应性矫正、90°旋转、裁切与文档白底去阴影算法准确', () {
    // 1. 凸包合法性校验
    expect(isValidConvexQuad(PhotoEditSpec.defaultQuad), isTrue);
    // 凹陷/交叉四边形必须拦截
    expect(
      isValidConvexQuad(const [
        Offset(0.1, 0.1),
        Offset(0.9, 0.9),
        Offset(0.9, 0.1),
        Offset(0.1, 0.9),
      ]),
      isFalse,
    );
    // 面积过小必须拦截
    expect(
      isValidConvexQuad(const [
        Offset(0.4, 0.4),
        Offset(0.42, 0.4),
        Offset(0.42, 0.42),
        Offset(0.4, 0.42),
      ]),
      isFalse,
    );

    // 2. 构造 64×48 四象限色块 RGBA：左上红、右上绿、右下蓝、左下黄
    const w = 64, h = 48;
    final rgba = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        if (y < h ~/ 2 && x < w ~/ 2) {
          rgba[i] = 240;
          rgba[i + 1] = 20;
          rgba[i + 2] = 20;
        } else if (y < h ~/ 2 && x >= w ~/ 2) {
          rgba[i] = 20;
          rgba[i + 1] = 240;
          rgba[i + 2] = 20;
        } else if (y >= h ~/ 2 && x >= w ~/ 2) {
          rgba[i] = 20;
          rgba[i + 1] = 20;
          rgba[i + 2] = 240;
        } else {
          rgba[i] = 240;
          rgba[i + 1] = 240;
          rgba[i + 2] = 20;
        }
        rgba[i + 3] = 255;
      }
    }

    // 顺时针旋转 90°：宽高互换为 48×64，原左下(黄)落到新左上
    final rotRes = processRgbaPhoto(
      PhotoProcessRequest(
        rgba: rgba,
        srcWidth: w,
        srcHeight: h,
        quarterTurns: 1,
        straightenDegrees: 0,
        quadCoords: Float64List.fromList([0, 0, 1, 0, 1, 1, 0, 1]),
        presetIndex: PhotoEnhancePreset.original.index,
        aspectRatio: null,
        maxOutputSide: 1920,
      ),
    );
    expect(rotRes.width, h);
    expect(rotRes.height, w);
    // 新左上像素 (2, 2) 应为黄色 (R高 G高 B低)
    final pIdx = (2 * rotRes.width + 2) * 4;
    expect(rotRes.rgba[pIdx], greaterThan(200));
    expect(rotRes.rgba[pIdx + 1], greaterThan(200));
    expect(rotRes.rgba[pIdx + 2], lessThan(60));

    // 3. 梯形四点透视矫正：取包含四象限交界的梯形区域，四个输出角应分别映射到对应象限色
    final perspRes = processRgbaPhoto(
      PhotoProcessRequest(
        rgba: rgba,
        srcWidth: w,
        srcHeight: h,
        quarterTurns: 0,
        straightenDegrees: 0,
        quadCoords: Float64List.fromList([
          0.15, 0.15, // TL 在红区
          0.85, 0.10, // TR 在绿区
          0.90, 0.90, // BR 在蓝区
          0.10, 0.85, // BL 在黄区
        ]),
        presetIndex: PhotoEnhancePreset.original.index,
        aspectRatio: null,
        maxOutputSide: 1920,
      ),
    );
    expect(perspRes.width, greaterThan(30));
    expect(perspRes.height, greaterThan(25));
    // 输出左上(红)与输出右下(蓝)颜色严格对齐
    expect(perspRes.rgba[0], greaterThan(200));
    expect(perspRes.rgba[2], lessThan(60));
    final brIdx =
        ((perspRes.height - 1) * perspRes.width + (perspRes.width - 1)) * 4;
    expect(perspRes.rgba[brIdx + 2], greaterThan(200));
    expect(perspRes.rgba[brIdx], lessThan(60));

    // 4. 文档白底去阴影增强：阴影灰底(120..180 渐变) + 黑色笔迹(30) -> 纸底漂白接近 255，笔迹仍保持深暗
    final docRgba = Uint8List(64 * 64 * 4);
    for (var y = 0; y < 64; y++) {
      for (var x = 0; x < 64; x++) {
        final i = (y * 64 + x) * 4;
        final isInk = x >= 28 && x <= 34 && y >= 20 && y <= 44;
        final bg = 120 + (x * 60 ~/ 64); // 模拟从左到右不均匀台灯阴影
        final v = isInk ? 30 : bg;
        docRgba[i] = v;
        docRgba[i + 1] = isInk ? 28 : (bg - 6);
        docRgba[i + 2] = isInk ? 25 : (bg - 14); // 模拟泛黄纸底
        docRgba[i + 3] = 255;
      }
    }
    final docRes = processRgbaPhoto(
      PhotoProcessRequest(
        rgba: docRgba,
        srcWidth: 64,
        srcHeight: 64,
        quarterTurns: 0,
        straightenDegrees: 0,
        quadCoords: Float64List.fromList([0, 0, 1, 0, 1, 1, 0, 1]),
        presetIndex: PhotoEnhancePreset.document.index,
        aspectRatio: null,
        maxOutputSide: 1920,
      ),
    );
    // 左侧阴影纸面像素 (8, 8) 漂白为纯白
    const paperIdx = (8 * 64 + 8) * 4;
    expect(docRes.rgba[paperIdx], greaterThan(240));
    expect(docRes.rgba[paperIdx + 1], greaterThan(240));
    expect(docRes.rgba[paperIdx + 2], greaterThan(240));
    // 中间笔迹像素 (31, 32) 保持深黑高对比
    const inkIdx = (32 * 64 + 31) * 4;
    expect(docRes.rgba[inkIdx], lessThan(100));

    // 5. rotatedBy 旋转 4 次回到原样
    const base = PhotoEditSpec(
      quad: [
        Offset(0.1, 0.2),
        Offset(0.8, 0.15),
        Offset(0.9, 0.85),
        Offset(0.15, 0.9),
      ],
    );
    final roundTrip = base.rotatedBy(1).rotatedBy(1).rotatedBy(1).rotatedBy(1);
    expect(roundTrip.normalizedTurns, 0);
    for (var i = 0; i < 4; i++) {
      expect(roundTrip.quad[i].dx, closeTo(base.quad[i].dx, 1e-6));
      expect(roundTrip.quad[i].dy, closeTo(base.quad[i].dy, 1e-6));
    }
  });

  testWidgets('图片裁切器记住上次选择的自由模式并随 Preferences 持久化', (tester) async {
    PhotoCropEditorPage.lastHabit = const PhotoCropHabit();
    addTearDown(() => PhotoCropEditorPage.lastHabit = const PhotoCropHabit());

    final samplePng = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAADgAAABACAAAAABqnOtuAAAAKUlEQVR4nO3LMQ0AAAgD'
      'sMlGGALxsJO0fzOliKIoiuLjuCVRFEVRfBwPY3M0ec/ig8wAAAAASUVORK5CYII=',
    );
    var savedHabit = const PhotoCropHabit();

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                await showPhotoCropEditorResult(
                  context,
                  imageBytes: samplePng,
                  initialHabit: savedHabit,
                  onHabitChanged: (habit) => savedHabit = habit,
                );
              },
              child: const Text('打开裁切'),
            ),
          ),
        ),
      ),
    );

    // 第一次打开默认为透视，切换到「自由」后完成。
    await tester.tap(find.text('打开裁切'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('perspective-hint')), findsOneWidget);

    await tester.tap(find.text('自由'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('straighten-bar')), findsOneWidget);

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(savedHabit.mode, PhotoCropMode.rectangle);
    expect(savedHabit.aspectRatio, isNull);
    expect(savedHabit.modeCode, 'rectangle');
    expect(savedHabit.aspectCode, 'free');

    // 验证 EditorHabits 序列化与反序列化保持一致。
    final prefs = Preferences(
      editorHabits: EditorHabits(
        photoCropMode: savedHabit.modeCode,
        photoCropAspect: savedHabit.aspectCode,
        choiceOptionCount: 4,
        choiceRandom: false,
        codeLanguage: 'python',
      ),
    );
    final restored = Preferences.fromJson(prefs.toJson());
    expect(restored.editorHabits.photoCropMode, 'rectangle');
    expect(restored.editorHabits.photoCropAspect, 'free');
    expect(restored.editorHabits.choiceOptionCount, 4);
    expect(restored.editorHabits.choiceRandom, isFalse);
    expect(restored.editorHabits.codeLanguage, 'python');

    // 第二次打开裁切器时，初始即为自由模式（直接展示矩形水平微调条）。
    await tester.tap(find.text('打开裁切'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('straighten-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('perspective-hint')), findsNothing);
    await tester.tap(find.byTooltip('取消优化'));
    await tester.pumpAndSettle();
  });
}
