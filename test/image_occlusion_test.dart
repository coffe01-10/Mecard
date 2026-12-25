import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/content/card_syntax.dart';
import 'package:mecard/content/image_mask.dart';
import 'package:mecard/data/anki_import.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/ui/app.dart';
import 'package:mecard/ui/content_view.dart';
import 'package:mecard/ui/image_mask_editor.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/apkg_fixture.dart';

/// 构造包含 1 条 Anki 原生 Image Occlusion 笔记（3 张 IO 卡片）的 .apkg 测试包。
Uint8List _buildImageOcclusionApkg() {
  final dir = Directory.systemTemp.createTempSync('mecard_io_apkg');
  try {
    final path = '${dir.path}/collection.anki2';
    final db = sqlite3.open(path);
    db.execute('CREATE TABLE col (models TEXT, decks TEXT, conf TEXT)');
    db.execute(
      'CREATE TABLE notes (id INTEGER PRIMARY KEY, mid INTEGER, flds TEXT, tags TEXT)',
    );
    db.execute(
      'CREATE TABLE cards (id INTEGER PRIMARY KEY, nid INTEGER, did INTEGER, ord INTEGER, type INTEGER DEFAULT 0, reps INTEGER DEFAULT 0)',
    );
    db.execute(
      'CREATE TABLE revlog (id INTEGER PRIMARY KEY, cid INTEGER, ease INTEGER, type INTEGER, factor INTEGER)',
    );
    final models = {
      '9': {
        'id': 9,
        'type': 1,
        'flds': [
          {'name': 'Occlusion', 'ord': 0},
          {'name': 'Image', 'ord': 1},
          {'name': 'Header', 'ord': 2},
          {'name': 'Back Extra', 'ord': 3},
          {'name': 'Comments', 'ord': 4},
        ],
        'tmpls': [
          {
            'ord': 0,
            'qfmt': '{{Header}}<br>{{cloze:Occlusion}}{{Image}}',
            'afmt': '{{FrontSide}}<hr id=answer>{{Back Extra}}',
          },
        ],
      },
    };
    final decks = {
      '20': {'id': 20, 'name': '解剖学::心脏'},
    };
    db.execute('INSERT INTO col VALUES (?,?,?)', [
      jsonEncode(models),
      jsonEncode(decks),
      jsonEncode({'schedVer': 2}),
    ]);
    const occlusionField =
        '{{c1::image-occlusion:rect:left=.1200:top=.1500:width=.2500:height=.1800:oi=1}}'
        '<br>'
        '{{c1::image-occlusion:rect:left=0.45:top=0.15:width=0.2:height=0.18:oi=1}}'
        '<br>'
        '{{c2::image-occlusion:ellipse:left=.20:top=.60:rx=.175:ry=.10:oi=1}}'
        '<br>'
        '{{c3::image-occlusion:polygon:left=.5:top=.2:points=.1,.2 .4,.25 .3,.6:oi=1}}';
    db.execute('INSERT INTO notes VALUES (?,?,?,?)', [
      500,
      9,
      '$occlusionField\x1f<img src="heart.png">\x1f<b>心脏腔室</b>\x1f左心室壁最厚\x1f',
      ' 解剖 重点 ',
    ]);
    // 同一笔记对应 3 张 IO 卡片
    db.execute('INSERT INTO cards (id,nid,did,ord) VALUES (10,500,20,0)');
    db.execute('INSERT INTO cards (id,nid,did,ord) VALUES (11,500,20,1)');
    db.execute('INSERT INTO cards (id,nid,did,ord) VALUES (12,500,20,2)');
    db.close();
    final collection = File(path).readAsBytesSync();
    final media = utf8.encode(jsonEncode({'0': 'heart.png'}));
    final archive = Archive()
      ..addFile(ArchiveFile('collection.anki2', collection.length, collection))
      ..addFile(ArchiveFile('media', media.length, media))
      ..addFile(ArchiveFile('0', apkgPng.length, apkgPng));
    return Uint8List.fromList(ZipEncoder().encode(archive));
  } finally {
    dir.deleteSync(recursive: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('图片遮挡语法、编解码与 Anki 导入', () {
    final parser = CardSyntaxParser();

    test('支持解析序列化、容错校验、媒体重映射、inlineTokenAt 与 Anki 原生 IO 合并', () async {
      // 1. 解析、序列化、清空还原 Pic、mediaIdsIn、remapMediaIds 与 inlineTokenAt
      {
        const source =
            '解剖图\n![](mask:img_a#1:0.1000,0.1500,0.3500,0.2000;2:0.5000,0.5500,0.3000,0.2500)\n---\n解析';
        final parsed = parser.parse(source);
        expect(parsed.issues, isEmpty);
        expect(parsed.plainText, contains('[图片遮挡]'));

        final maskNode = parsed.nodes.firstWhere((n) => n.kind == 'Mask');
        final data = maskNode.mask!;
        expect(data.mediaId, 'img_a');
        expect(data.groups, ['1', '2']);
        expect(data.rects, hasLength(2));
        expect(data.rects[0].x, closeTo(0.1, 1e-6));
        expect(data.rects[0].height, closeTo(0.2, 1e-6));
        expect(
          data.toMarkup(),
          '![](mask:img_a#1:0.1000,0.1500,0.3500,0.2000;2:0.5000,0.5500,0.3000,0.2500)',
        );

        // 清空全部遮罩还原为普通图片语法
        const cleared = ImageMaskData(mediaId: 'img_a', rects: []);
        expect(cleared.toMarkup(), '![](media:img_a)');

        // 媒体 ID 提取与重映射完整支持 Mask
        const mixed =
            '![](media:m1)\n![](mask:m2#1:0.1000,0.1000,0.2000,0.2000)\n![a.mp3](audio:m3)\n![](mask:m2#1:0.2000,0.2000,0.2000,0.2000)';
        expect(mediaIdsIn(mixed), ['m1', 'm2', 'm3']);
        expect(
          remapMediaIds(mixed, {'m2': 'new_m2'}),
          '![](media:m1)\n![](mask:new_m2#1:0.1000,0.1000,0.2000,0.2000)\n![a.mp3](audio:m3)\n![](mask:new_m2#1:0.2000,0.2000,0.2000,0.2000)',
        );

        // inlineTokenAt 识别光标落在 Mask 内部与末尾
        final inside = inlineTokenAt(source, source.indexOf('0.3500'))!;
        expect(inside.tag, 'Mask');
        expect(inside.closed, isTrue);
        expect(inside.params, ['id/img_a']);
        expect(inlineTokenAt(source, inside.end)?.tag, 'Mask');
        expect(probeImageSize(apkgPng), const Size(1, 1));
      }

      // 2. 遮挡语法异常时保留原文并写入 ContentIssue
      {
        const invalidCases = [
          '![](mask:#1:0.1,0.1,0.2,0.2)',
          '![](mask:m1#)',
          '![](mask:m1#0:0.1,0.1,0.2,0.2)',
          '![](mask:m1#1:0.1,0.1,0.2)',
          '![](mask:m1#1:0.8,0.8,0.5,0.5)',
        ];
        for (final raw in invalidCases) {
          final parsed = parser.parse(raw);
          expect(parsed.issues, isNotEmpty, reason: '应上报异常：$raw');
          expect(parsed.nodes.single.kind, 'unsupported');
          expect(parsed.plainText, raw);
        }
      }

      // 3. 将同笔记多张 Anki IO 卡片合并为一张分组遮挡卡
      {
        final result = await readApkg(_buildImageOcclusionApkg());
        expect(result.entries, hasLength(1));
        expect(result.media, hasLength(1));

        final entry = result.entries.single;
        expect(entry.sourceCards, 3);
        expect(entry.tags, containsAll(['解剖', '重点']));
        expect(entry.source, contains('**心脏腔室**'));
        expect(entry.source, contains('---\n左心室壁最厚'));

        final parsed = CardSyntaxParser().parse(entry.source);
        expect(parsed.issues, isEmpty);
        final maskNode = parsed.nodes.firstWhere((n) => n.kind == 'Mask');
        expect(maskNode.mask!.mediaId, result.media.single.id);
        expect(maskNode.mask!.rects, hasLength(4));
        expect(maskNode.mask!.rects.map((r) => r.group).toList(), [
          '1',
          '1',
          '2',
          '3',
        ]);
        expect(maskNode.mask!.rects[2].width, closeTo(.35, 1e-6));
        expect(
          maskNode.mask!.rects.last,
          const ImageMaskRect(group: '3', x: .5, y: .2, width: .3, height: .4),
        );
      }
    });
  });

  group('图片遮挡学习交互与可视化编辑', () {
    late AppStore store;

    setUp(() async {
      store = AppStore(
        AppDatabase(NativeDatabase.memory()),
        loadOfficialDecks: false,
      );
      await store.initialize(legacy: {});
      await store.putDeck(DeckData(id: 'deck1', name: '测试牌组'));
      await store.addMedia('cell.png', apkgPng, id: 'img1');
    });

    tearDown(() async {
      store.dispose();
      await store.db.close();
    });

    testWidgets('未揭晓时按组点击切换遮挡、全屏放大同步交互、揭晓后露出原图', (tester) async {
      const source =
          '识别各结构\n![](mask:img1#1:0.0500,0.0500,0.3500,0.3500;1:0.5500,0.0500,0.3500,0.3500;2:0.1000,0.5500,0.4000,0.3500)';
      var revealed = false;
      late StateSetter outerSetState;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                outerSetState = setState;
                return SingleChildScrollView(
                  child: ContentView(
                    source: source,
                    store: store,
                    revealed: revealed,
                    interactive: true,
                    pendingMedia: {'img1': apkgPng},
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('已揭开 0/2 组'), findsOneWidget);

      // 未揭开的遮罩层必须完全不透明，避免透出底层答案。
      final closedMask = tester.widget<AnimatedContainer>(
        find
            .descendant(
              of: find.byKey(const ValueKey('image-mask-0-1')),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      expect(
        (closedMask.decoration! as BoxDecoration).color!.a,
        1.0,
        reason: '未揭开的图片遮挡层应完全不透明，不泄露底层原图文字',
      );

      // 点击第 1 组遮罩 → 揭开第 1 组
      await tester.tap(find.byKey(const ValueKey('image-mask-0-1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('已揭开 1/2 组'), findsOneWidget);

      // 再次点击第 1 组另一个遮罩 → 同组重新隐藏
      await tester.tap(find.byKey(const ValueKey('image-mask-1-1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('已揭开 0/2 组'), findsOneWidget);

      // 打开全屏查看器并在 InteractiveViewer 中点击第 2 组遮罩
      await tester.tap(find.byTooltip('放大查看图片遮挡'));
      await tester.pumpAndSettle();
      expect(find.text('图片遮挡预览'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('image-mask-2-2')).last);
      await tester.pumpAndSettle();

      // 关闭全屏后，卡片正文与全屏状态保持同步
      await tester.tap(find.byTooltip('关闭预览'));
      await tester.pumpAndSettle();
      expect(find.textContaining('已揭开 1/2 组'), findsOneWidget);

      // 揭晓答案后，全部遮罩转为半透明边框并显示总数提示
      outerSetState(() => revealed = true);
      await tester.pumpAndSettle();
      expect(find.text('图片遮挡 · 共 2 组（3 处）'), findsOneWidget);
    });

    testWidgets('窄屏大字号画布可达性、拉框分组撤销移动与贴边缩放手势取消', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      // 1. 遮挡画布与分组操作在 360×640 和 320×568 的 1.6 倍字号下保持可达
      for (final viewport in [const Size(360, 640), const Size(320, 568)]) {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('reach-$viewport'),
            home: ImageMaskEditorPage(imageBytes: apkgPng),
          ),
        );
        await tester.pumpAndSettle();

        final canvas = find.byKey(const ValueKey('image-mask-editor-canvas'));
        final box = tester.getRect(canvas);
        expect(box.size.shortestSide, greaterThanOrEqualTo(240));
        expect(find.text('第 1 组').hitTestable(), findsOneWidget);
        expect(find.byTooltip('裁切与增强'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.dragFrom(
          box.topLeft + const Offset(40, 40),
          const Offset(88, 72),
        );
        await tester.pumpAndSettle();
        final delete = find.byTooltip('删除选中遮罩');
        final clear = find.byTooltip('清空全部遮罩');
        final undo = find.byTooltip('撤销一步');
        final safeRect = Rect.fromLTRB(
          8,
          4,
          viewport.width - 8,
          viewport.height - 8,
        );
        for (final control in [
          find.byTooltip('取消编辑'),
          find.text('图片遮挡'),
          find.text('完成'),
          undo,
          delete,
          clear,
        ]) {
          expect(control.hitTestable(), findsOneWidget);
          expect(
            safeRect.intersect(tester.getRect(control)),
            tester.getRect(control),
          );
        }
        final hint = find.text('拖动遮罩移动位置，拖拽四角缩放大小');
        expect(
          tester.renderObject<RenderParagraph>(hint).didExceedMaxLines,
          isFalse,
        );
        expect(
          tester.getRect(hint).right,
          lessThan(tester.getRect(delete).left),
        );
        expect(tester.takeException(), isNull);

        final addGroup = find.byTooltip('增加新分组');
        await tester.ensureVisible(addGroup);
        await tester.pumpAndSettle();
        expect(addGroup.hitTestable(), findsOneWidget);
        await tester.tap(addGroup);
        await tester.pumpAndSettle();
        expect(find.textContaining('当前第 5 组'), findsOneWidget);
        await tester.tap(delete);
        await tester.pumpAndSettle();
        expect(find.textContaining('拖动画布添加遮罩'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      // 恢复默认视口验证完整拉框、切换分组、撤销、移动与贴边缩放取消
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      {
        List<ImageMaskRect>? result;
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('draw-group-undo'),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      result = await showImageMaskEditor(
                        context,
                        imageBytes: apkgPng,
                      );
                    },
                    child: const Text('打开遮挡编辑'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开遮挡编辑'));
        await tester.pumpAndSettle();

        final canvas = find.byKey(const ValueKey('image-mask-editor-canvas'));
        expect(canvas, findsOneWidget);
        final box = tester.getRect(canvas);

        await tester.dragFrom(
          box.topLeft + Offset(box.width * 0.1, box.height * 0.1),
          Offset(box.width * 0.3, box.height * 0.25),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('已添加 1 个遮罩'), findsOneWidget);

        await tester.tapAt(
          box.topLeft + Offset(box.width * 0.85, box.height * 0.85),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('第 2 组'));
        await tester.pumpAndSettle();

        await tester.dragFrom(
          box.topLeft + Offset(box.width * 0.5, box.height * 0.5),
          Offset(box.width * 0.3, box.height * 0.3),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('已添加 2 个遮罩'), findsOneWidget);

        await tester.tap(find.byTooltip('撤销一步'));
        await tester.pumpAndSettle();
        expect(find.textContaining('已添加 1 个遮罩'), findsOneWidget);

        final center =
            box.topLeft + Offset(box.width * 0.25, box.height * 0.22);
        await tester.dragFrom(
          center,
          Offset(box.width * 0.12, box.height * 0.12),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
        expect(result, isNotNull);
        expect(result, hasLength(1));
        expect(result!.single.group, '1');
        expect(result!.single.x, greaterThan(0.15));
        expect(result!.single.width, greaterThan(0.15));
      }

      // 缩放靠近边缘的极小导入遮罩不会越界崩溃，手势取消会清理草稿状态
      {
        List<ImageMaskRect>? result;
        const tinyEdgeRect = ImageMaskRect(
          group: '1',
          x: 0.002,
          y: 0.002,
          width: 0.012,
          height: 0.012,
        );
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('tiny-edge-cancel'),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      result = await showImageMaskEditor(
                        context,
                        imageBytes: apkgPng,
                        initialRects: const [tinyEdgeRect],
                      );
                    },
                    child: const Text('打开贴边遮挡编辑'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开贴边遮挡编辑'));
        await tester.pumpAndSettle();

        final canvas = find.byKey(const ValueKey('image-mask-editor-canvas'));
        final box = tester.getRect(canvas);

        final tinyCenter =
            box.topLeft + Offset(box.width * 0.008, box.height * 0.008);
        await tester.tapAt(tinyCenter);
        await tester.pumpAndSettle();

        await tester.dragFrom(
          box.topLeft + Offset(box.width * 0.002, box.height * 0.002),
          const Offset(-30, -30),
        );
        await tester.pumpAndSettle();

        await tester.dragFrom(
          box.topLeft + Offset(box.width * 0.014, box.height * 0.014),
          Offset(box.width * 0.2, box.height * 0.2),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('已添加 1 个遮罩'), findsOneWidget);

        final detector = tester.widget<GestureDetector>(canvas);
        detector.onPanStart!(
          DragStartDetails(
            localPosition: Offset(box.width * 0.6, box.height * 0.6),
          ),
        );
        detector.onPanUpdate!(
          DragUpdateDetails(
            globalPosition:
                box.topLeft + Offset(box.width * 0.8, box.height * 0.8),
            localPosition: Offset(box.width * 0.8, box.height * 0.8),
          ),
        );
        await tester.pump();
        expect(find.byKey(const ValueKey('image-mask-draft')), findsOneWidget);

        detector.onPanCancel!();
        await tester.pump();
        expect(find.byKey(const ValueKey('image-mask-draft')), findsNothing);
        expect(find.textContaining('已添加 1 个遮罩'), findsOneWidget);

        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
        expect(result, hasLength(1));
        expect(result!.single.width, greaterThan(0.05));
      }
    });

    final nonSquarePng = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAADgAAABACAAAAABqnOtuAAAAKUlEQVR4nO3LMQ0AAAgD'
      'sMlGGALxsJO0fzOliKIoiuLjuCVRFEVRfBwPY3M0ec/ig8wAAAAASUVORK5CYII=',
    );
    testWidgets('遮挡直通裁切（双窄屏大字号）与文档白底增强保留遮罩及撤销恢复', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      for (final viewport in [const Size(360, 640), const Size(320, 568)]) {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        final bytes = nonSquarePng;
        const original = ImageMaskRect(
          group: '1',
          x: .15,
          y: .15,
          width: .2,
          height: .2,
        );
        ImageMaskEditResult? result;
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('crop-$viewport'),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    result = await showImageMaskEditorWithImage(
                      context,
                      imageBytes: bytes,
                      initialRects: [original],
                    );
                  },
                  child: const Text('打开遮挡编辑'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开遮挡编辑'));
        await tester.pumpAndSettle();

        final canvas = find.byKey(const ValueKey('image-mask-editor-canvas'));
        final crop = find.byTooltip('裁切与增强');
        final originalSize = tester.getSize(canvas);
        expect(originalSize.shortestSide, greaterThanOrEqualTo(240));
        final safeRect = Rect.fromLTRB(
          8,
          4,
          viewport.width - 8,
          viewport.height - 8,
        );
        for (final control in [crop, find.byTooltip('取消编辑'), find.text('完成')]) {
          expect(control.hitTestable(), findsOneWidget);
          expect(
            safeRect.intersect(tester.getRect(control)),
            tester.getRect(control),
          );
        }
        expect(tester.takeException(), isNull);
        await tester.tap(crop);
        await tester.pumpAndSettle();
        expect(find.text('裁切与矫正'), findsOneWidget);
        await tester.tap(find.byTooltip('向右旋转 90°'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('完成'));
        for (var i = 0; i < 120 && canvas.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pumpAndSettle();
        expect(find.textContaining('原遮罩已清空'), findsOneWidget);
        expect(tester.getSize(canvas).aspectRatio, closeTo(64 / 56, .01));

        if (viewport.width == 320) {
          await tester.tap(find.byTooltip('撤销一步'));
          await tester.pumpAndSettle();
          expect(tester.getSize(canvas), originalSize);
          expect(find.textContaining('已添加 1 个遮罩'), findsOneWidget);
        } else {
          await tester.dragFrom(
            tester.getTopLeft(canvas) + const Offset(100, 100),
            const Offset(85, 65),
          );
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
        expect(result, isA<ImageMaskEditResult>());
        if (viewport.width == 320) {
          expect(result!.rects, [original]);
          expect(result!.editedImageBytes, isNull);
        } else {
          expect(result!.rects.single, isNot(original));
          expect(probeImageSize(result!.editedImageBytes!), const Size(64, 56));
        }
        expect(tester.takeException(), isNull);
      }

      // 只应用文档白底保留全部遮罩，撤销可恢复原图
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      final rects = parseImageMaskRects('1:.15,.15,.20,.20;2:.45,.30,.20,.25')
          .rects;
      expect(rects, hasLength(2));
      ImageMaskEditResult? result;
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('doc-white'),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showImageMaskEditorWithImage(
                    context,
                    imageBytes: nonSquarePng,
                    initialRects: rects,
                  );
                },
                child: const Text('打开遮挡编辑'),
              ),
            ),
          ),
        ),
      );
      final canvas = find.byKey(const ValueKey('image-mask-editor-canvas'));
      for (final undo in [false, true]) {
        await tester.tap(find.text('打开遮挡编辑'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('裁切与增强'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('画质增强'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('文档白底'));
        for (var i = 0; i < 60; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 20));
          if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
        }
        await tester.pumpAndSettle();
        await tester.tap(find.text('完成'));
        for (var i = 0; i < 120 && canvas.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pumpAndSettle();
        expect(find.textContaining('已添加 2 个遮罩'), findsOneWidget);
        expect(find.textContaining('原遮罩已清空'), findsNothing);
        if (undo) {
          await tester.tap(find.byTooltip('撤销一步'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
        expect(result!.rects, rects);
        if (undo) {
          expect(result!.editedImageBytes, isNull);
        } else {
          expect(result!.editedImageBytes, isNotNull);
          expect(result!.editedImageBytes, isNot(orderedEquals(nonSquarePng)));
          expect(probeImageSize(result!.editedImageBytes!), const Size(56, 64));
        }
      }
    });

    testWidgets('已有图片可切换 Pic 与 Mask，裁切回写失效时回收新图', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await store.addMedia('cell.png', nonSquarePng, id: 'img1');
      await store.putCard(
        StudyCard(
          id: 'card_pic',
          deckId: 'deck1',
          source: '图示\n![](media:img1)',
        ),
      );

      await tester.pumpWidget(MecardApp(store: store));
      await tester.pumpAndSettle();

      // 切换到牌组页 -> 打开牌组 -> 打开卡片详情 -> 点击编辑
      await tester.tap(find.text('牌组').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('测试牌组'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('图示').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('编辑卡片'));
      await tester.pumpAndSettle();

      // 把光标放到 ![](media:img1) 内部
      final sourceField = find.descendant(
        of: find.byKey(const ValueKey('source-editor')),
        matching: find.byType(TextField),
      );
      final controller = tester.widget<TextField>(sourceField).controller!;
      final picPos = controller.text.indexOf('img1');
      controller.selection = TextSelection.collapsed(offset: picPos);
      await tester.pumpAndSettle();

      // 通过“更多工具 -> 编辑图片遮挡”进入编辑器
      await tester.tap(find.byTooltip('更多工具'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑图片遮挡'));
      await tester.pumpAndSettle();

      final canvas = find.byKey(const ValueKey('image-mask-editor-canvas'));
      final box = tester.getRect(canvas);
      await tester.dragFrom(
        box.topLeft + Offset(box.width * 0.15, box.height * 0.2),
        Offset(box.width * 0.35, box.height * 0.3),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      // 源码已自动由 Pic 转为 Mask
      expect(controller.text, contains('![](mask:img1#1:'));
      expect(controller.text, isNot(contains('![](media:img1)')));

      // 光标仍在 Mask 末尾，再次通过更多工具打开并清空全部遮罩 → 还原为 ![](media:img1)
      await tester.tap(find.byTooltip('更多工具'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑图片遮挡'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('清空全部遮罩'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      expect(controller.text, contains('![](media:img1)'));
      expect(controller.text, isNot(contains('](mask:')));

      await store.addMedia('other.png', nonSquarePng, id: 'other-edit');
      await tester.pumpAndSettle();
      controller.selection = TextSelection.collapsed(
        offset: controller.text.indexOf('img1'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多工具'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑图片遮挡'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('裁切与增强'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('向右旋转 90°'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      for (var i = 0; i < 120 && canvas.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();

      void changeSourceDuringMediaWrite() {
        store.mediaRevision.removeListener(changeSourceDuringMediaWrite);
        controller.text = '裁切期间已替换正文';
      }

      store.mediaRevision.addListener(changeSourceDuringMediaWrite);
      addTearDown(
        () => store.mediaRevision.removeListener(changeSourceDuringMediaWrite),
      );
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(controller.text, '裁切期间已替换正文');
      expect(
        (await store.db.rows('SELECT id FROM media ORDER BY id'))
            .map((row) => row['id']),
        ['img1', 'other-edit'],
      );
    });
  });
}
