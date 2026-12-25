import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/webdav.dart';
import 'package:mecard/data/webdav_sync.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/domain/recall_grade.dart';
import 'package:mecard/ui/app.dart';
import 'package:mecard/ui/content_view.dart';
import 'package:mecard/ui/glass/adaptive_controls.dart';
import 'package:mecard/ui/glass/dialog.dart';
import 'package:mecard/ui/image_mask_view.dart';

import 'support/apkg_fixture.dart';
import 'support/ui_test_harness.dart';

const _deckId = 'hint-deck';
const _deckName = '记忆提示测试';

void main() {
  final harness = UiStoreHarness();
  late AppStore store;

  setUp(() async {
    store = await harness.openDefault();
    await store.putDeck(DeckData(id: _deckId, name: _deckName));
  });
  tearDown(harness.close);

  Future<void> addCard(String id, String source, {String mnemonic = ''}) =>
      store.putCard(
        StudyCard(
          id: id,
          deckId: _deckId,
          source: source,
          plan: 'active',
          mnemonic: mnemonic,
        ),
      );

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MecardApp(store: store));
    await tester.pumpAndSettle();
  }

  Future<void> openStudy(WidgetTester tester, {bool filtered = false}) async {
    if (filtered) {
      await store.saveFilteredDeck(
        const FilteredDeck(
          id: 'hint-filtered',
          name: '提示筛选测试',
          query: 'deck:$_deckName',
          sort: CardSort.original,
        ),
      );
    }
    await openApp(tester);
    if (!filtered) {
      await tap(tester, find.text('开始今日学习'));
      return;
    }
    await tap(tester, find.text('牌组').last);
    await tap(tester, find.text('筛选牌组'));
    await tap(tester, find.text('提示筛选测试'));
  }

  Future<void> saveMnemonic(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextFormField), text);
    await tap(tester, find.text('保存'));
  }

  Future<void> pressShiftH(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyH, character: 'H');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
  }

  ContentViewState content(WidgetTester tester) =>
      tester.state<ContentViewState>(find.byType(ContentView));

  Future<void> resetHintStore([WidgetTester? tester]) async {
    if (tester != null) {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
    await harness.close();
    store = await harness.openDefault();
    await store.putDeck(DeckData(id: _deckId, name: _deckName));
  }

  testWidgets('渐进提示：挖空 Unicode 首字、拼写逐字提示与筛选练习图片遮挡组', (tester) async {
    // 1. 挖空依组号显示 Unicode 首字、完整答案和单字组
    {
      await addCard('cloze', '{{c2::👩🏽‍🔬}} 和 {{c1:: 光合作用 }}\n---\n题后解析');
      await openStudy(tester);

      expect(content(tester).hasProgressiveHint, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('光…'), findsNothing);
      await pressShiftH(tester);
      expect(find.text('光…'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
      await tester.pumpAndSettle();
      expect(find.text('光…'), findsOneWidget);
      expect(find.text('👩🏽‍🔬'), findsNothing);
      await tap(tester, find.widgetWithText(AppChip, '提示'));
      expect(find.textContaining('光合作用'), findsOneWidget);
      expect(find.text('题后解析'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
      await tester.pumpAndSettle();
      expect(find.textContaining('👩🏽‍🔬'), findsOneWidget);
      expect(find.text('提示'), findsNothing);
      expect(content(tester).revealNextHint(), isFalse);
    }

    // 2. 拼写提示逐字增加且 H 放行给已聚焦的输入框
    await resetHintStore(tester);
    {
      await addCard('type', '{{type::quantum|量子}}\n---\n拼写解析');
      await openStudy(tester);
      final input = find.byType(EditableText);
      final button = find.widgetWithText(AppChip, '提示');
      await tester.enterText(input, 'u');
      final controller = tester.widget<EditableText>(input).controller;
      await tap(tester, button);
      expect(find.text('q…·····'), findsOneWidget);
      expect(controller.text, 'u');
      await tap(tester, button);
      expect(find.text('qu…····'), findsOneWidget);
      expect(controller.text, 'u');

      await tester.showKeyboard(input);
      expect(
        await tester.sendKeyEvent(LogicalKeyboardKey.keyH, character: 'h'),
        isFalse,
      );
      // 硬件键事件和输入法提交在测试框架中分开模拟。
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'uh',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.text, 'uh');
      expect(find.text('qu…····'), findsOneWidget);

      for (var i = 0; i < 4; i++) {
        await tap(tester, button);
      }
      expect(find.text('quantu…'), findsOneWidget);
      expect(button, findsNothing);
      expect(controller.text, 'uh');
      await tap(tester, find.text('揭晓答案'));
      expect(find.text('quantu…'), findsNothing);
      expect(find.text('拼写解析'), findsOneWidget);
    }

    // 3. 筛选练习按 H 依次打开图片遮挡组
    await resetHintStore(tester);
    {
      await store.addMedia('cell.png', apkgPng, id: 'hint-image');
      await addCard(
        'mask',
        '![](mask:hint-image#2:0.1,0.55,0.4,0.35;1:0.05,0.05,0.35,0.35;1:0.55,0.05,0.35,0.35)',
      );
      await openStudy(tester, filtered: true);

      await pressShiftH(tester);
      expect(find.textContaining('已揭开 0/2 组'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
      await tester.pumpAndSettle();
      expect(find.textContaining('已揭开 1/2 组'), findsOneWidget);
      expect(
        tester.widget<ImageMaskView>(find.byType(ImageMaskView)).openedGroups,
        {'1'},
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
      await tester.pumpAndSettle();
      expect(find.textContaining('已揭开 2/2 组'), findsOneWidget);
      expect(find.text('提示'), findsNothing);
      expect(content(tester).hasProgressiveHint, isFalse);
    }
  });

  testWidgets('今日学习与卡片详情就地添加、折叠、编辑与清空助记口诀', (tester) async {
    // 1. 今日学习就地添加、折叠、编辑、清空，切卡后恢复折叠
    {
      await addCard('a', '第一张问题\n---\n第一张答案');
      await addCard('b', '第二张问题\n---\n第二张答案', mnemonic: '第二张的联想');
      await openStudy(tester);
      final session = (await store.session())?.toJson();
      final originalContent = content(tester);
      final add = find.text('添加助记口诀');
      final edit = find.byTooltip('编辑助记口诀');
      final show = find.widgetWithText(AppChip, '查看助记口诀');

      expect(add, findsNothing);
      await tap(tester, find.byTooltip('当前卡片操作'));
      await tap(tester, add);
      await saveMnemonic(tester, '  第一张的口诀  ');
      expect((await store.card('a'))!.mnemonic, '第一张的口诀');
      expect(show, findsOneWidget);
      expect(find.text('第一张的口诀'), findsNothing);
      await tap(tester, show);
      expect(find.text('第一张的口诀'), findsOneWidget);
      await tap(tester, find.text('收起助记口诀'));
      expect(find.text('第一张的口诀'), findsNothing);
      await tap(tester, show);

      await tap(tester, find.text('揭晓答案'));
      expect(find.text('第一张的口诀'), findsOneWidget);
      await tap(tester, edit);
      expect(find.text('第一张的口诀').hitTestable(), findsOneWidget);
      await saveMnemonic(tester, '新写的联想');
      expect((await store.card('a'))!.mnemonic, '新写的联想');
      expect(find.text('新写的联想'), findsOneWidget);
      await tap(tester, edit);
      await tap(tester, find.text('清除'));
      expect((await store.card('a'))!.mnemonic, isEmpty);
      expect(add, findsOneWidget);
      await tap(tester, add);
      await saveMnemonic(tester, '准备切卡的联想');
      expect(find.text('第一张答案'), findsOneWidget);
      expect(content(tester), same(originalContent));
      expect((await store.session())?.toJson(), session);

      await tap(tester, find.text('认识'));
      expect(find.text('第二张问题'), findsOneWidget);
      expect(find.text('第二张的联想'), findsNothing);
      expect(show, findsOneWidget);
      await tap(tester, find.text('揭晓答案'));
      expect(find.text('第二张的联想'), findsOneWidget);
    }

    // 2. 卡片详情就地添加和编辑口诀
    await resetHintStore(tester);
    {
      await addCard('detail', '详情题面\n---\n详情解析');
      await openApp(tester);
      await tap(tester, find.text('牌组').last);
      await tap(tester, find.text(_deckName));
      await tap(tester, find.byKey(const ValueKey('detail')));
      expect(find.text('卡片详情'), findsOneWidget);
      await tap(tester, find.text('添加助记口诀'));
      await saveMnemonic(tester, '详情里的联想');
      expect(find.text('详情里的联想'), findsOneWidget);
      await tap(tester, find.byTooltip('编辑助记口诀'));
      await saveMnemonic(tester, '改写详情联想');
      expect(find.text('改写详情联想'), findsOneWidget);
      expect((await store.card('detail'))!.mnemonic, '改写详情联想');
    }
  });

  Future<void> expectSearch(String term, {required bool hit}) async {
    final ids = hit ? ['indexed'] : <String>[];
    expect((await store.searchCards(term)).map((r) => r.card.id), ids);
    expect(
      (await store.cards(deckId: _deckId, search: term)).map((c) => c.id),
      ids,
    );
  }

  test('口诀双路径检索保留排期、备份恢复重建索引与 WebDAV 同步索引一致', () async {
    // 1. 口诀可通过两种搜索路径检索，读写保留所有排期字段和复习记录
    {
      await addCard('memory', '只含原始题面');
      await store.gradeFilteredCard(
        'memory',
        RecallGrade.know,
        reschedule: true,
        elapsedMs: 1200,
      );
      final original = (await store.card('memory'))!;
      final reviews = await store.historyFor('memory');
      expect(reviews, hasLength(1));
      expect(original.state, isNotNull);
      expect(original.dueAt, isNotNull);
      expect(original.toJson().containsKey('mnemonic'), isFalse);

      final updated = (await store.updateCardMnemonic('memory', '  逆向联想口诀  '))!;
      expect(updated.mnemonic, '逆向联想口诀');
      expect(updated.updatedAt!.isAfter(original.effectiveUpdatedAt), isTrue);
      expect(
        updated.toJson()
          ..remove('mnemonic')
          ..remove('updatedAt'),
        original.toJson()..remove('updatedAt'),
      );
      expect(await store.historyFor('memory'), reviews);
      for (final query in ['逆向联想', '逆向']) {
        expect((await store.searchCards(query)).single.card.id, 'memory');
        expect(
          (await store.cards(deckId: _deckId, search: query)).single.id,
          'memory',
        );
      }
      final copy = (await store.duplicateCard('memory'))!;
      expect(copy.source, original.source);
      expect((await store.card(copy.id))?.mnemonic, updated.mnemonic);
      await store.updateCardMnemonic('memory', '   ');
      expect((await store.card('memory'))!.mnemonic, isEmpty);
      expect((await store.searchCards('逆向联想')).single.card.id, copy.id);
      expect(await store.updateCardMnemonic('missing', '口诀'), isNull);
    }

    // 2. 恢复备份根据正文和口诀重建索引，移除备份中的过时索引文字
    await resetHintStore();
    {
      await addCard('indexed', '可搜索的原卡正文', mnemonic: '恢复后的新口诀');
      // 模拟备份来自索引更新缺失的版本，payload 与 search_text 不一致。
      await store.db.customStatement(
        'UPDATE cards SET search_text=? WHERE id=?',
        ['可搜索的原卡正文\n备份前的旧口诀', 'indexed'],
      );
      await store.restore(await store.backup());
      await expectSearch('原卡正文', hit: true);
      await expectSearch('恢复后的新口诀', hit: true);
      await expectSearch('备份前的旧口诀', hit: false);
    }

    // 3. WebDAV 新卡、正文和仅口诀变更都更新两种搜索索引
    await resetHintStore();
    {
      final remoteHarness = UiStoreHarness();
      addTearDown(remoteHarness.close);
      final remote = await remoteHarness.openDefault();
      await remote.putDeck(DeckData(id: _deckId, name: _deckName));
      final files = <String, List<int>>{};
      final client = WebDavClient(
        const WebDavConfig(
          address: 'https://dav.example.com/dav/',
          username: 'user',
          password: 'pw',
          folder: 'mecard',
        ),
        client: MockClient((request) async {
          final path = request.url.path;
          switch (request.method) {
            case 'PROPFIND':
              return http.Response('<multistatus xmlns="DAV:"/>', 207);
            case 'PUT':
              files[path] = request.bodyBytes;
              return http.Response('', 201);
            case 'GET':
              final bytes = files[path];
              return bytes == null
                  ? http.Response('', 404)
                  : http.Response.bytes(bytes, 200);
            default:
              return http.Response('', 405);
          }
        }),
      );
      addTearDown(client.close);

      Future<void> sync() async {
        await WebDavSyncService.sync(remote, client);
        await WebDavSyncService.sync(store, client);
      }

      final initialVersion = DateTime.now().add(const Duration(minutes: 1));
      await remote.putCard(
        StudyCard(
          id: 'indexed',
          deckId: _deckId,
          source: '远端原始正文',
          mnemonic: '随卡同步的口诀',
          updatedAt: initialVersion,
        ),
      );
      await sync();
      await expectSearch('随卡同步的口诀', hit: true);
      await remote.putCard(
        (await remote.card('indexed'))!
            .withValues({'source': '远端修改后的正文', 'mnemonic': '修改正文时的口诀'}),
        touchUpdatedAt: true,
      );
      await sync();
      await expectSearch('远端修改后的正文', hit: true);
      await expectSearch('远端原始正文', hit: false);
      await expectSearch('修改正文时的口诀', hit: true);
      await expectSearch('随卡同步的口诀', hit: false);
      await remote.updateCardMnemonic('indexed', '只修改了口诀的版本');
      await sync();
      await expectSearch('只修改了口诀的版本', hit: true);
      await expectSearch('修改正文时的口诀', hit: false);
      await remote.updateCardMnemonic('indexed', '');
      await sync();
      await expectSearch('只修改了口诀的版本', hit: false);
      await expectSearch('远端修改后的正文', hit: true);
    }
  });

  testWidgets('横屏键盘弹窗滚动与 360×640 / 320×568 大字号布局无溢出', (tester) async {
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    // 1. 横屏弹出键盘后可滚动查看口诀弹窗标题、输入与保存
    {
      await addCard('landscape', '横屏题面\n---\n答案', mnemonic: '原有口诀');
      await openStudy(tester);
      await tap(tester, find.text('揭晓答案'));
      await tap(tester, find.byTooltip('编辑助记口诀'));
      tester.view.physicalSize = const Size(640, 360);
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();

      final dialog = find.byType(GlassAlertDialog);
      final title = find.descendant(of: dialog, matching: find.text('助记口诀'));
      final input = find.descendant(
        of: dialog,
        matching: find.byType(TextFormField),
      );
      final save = find.descendant(
        of: dialog,
        matching: find.widgetWithText(FilledButton, '保存'),
      );
      for (final target in [title, input, save]) {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.ensureVisible(input);
      await tester.enterText(input, '横屏保存的口诀');
      await tester.pumpAndSettle();
      await tap(tester, save);
      expect((await store.card('landscape'))!.mnemonic, '横屏保存的口诀');
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
    }

    // 2. 360×640 与 320×568 大字号布局无溢出
    for (final size in [const Size(360, 640), const Size(320, 568)]) {
      await resetHintStore(tester);
      tester.view.resetViewInsets();
      const note = '看见叶片就想起这条口诀。';
      await addCard('narrow', '{{c1::光合作用}}\n---\n叶片与光能', mnemonic: note);
      await openStudy(tester);
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      await tester.pumpAndSettle();
      await tap(tester, find.widgetWithText(AppChip, '查看助记口诀'));
      await tester.ensureVisible(find.text(note));
      await tester.pumpAndSettle();
      expect(find.text(note).hitTestable(), findsOneWidget);
      final hintChip = find.widgetWithText(AppChip, '提示');
      await tester.ensureVisible(hintChip);
      await tester.pumpAndSettle();
      expect(hintChip.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tap(tester, find.text('揭晓答案'));
      final grades = [
        for (final label in ['认识', '模糊', '忘记']) find.text(label),
      ];
      for (final grade in grades) {
        expect(grade.hitTestable(), findsOneWidget);
      }
      final leftEdges = grades
          .map((grade) => tester.getTopLeft(grade).dx)
          .toList();
      expect(leftEdges, orderedEquals([...leftEdges]..sort()));

      await tap(tester, find.byTooltip('编辑助记口诀'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      final dialog = find.byType(GlassAlertDialog);
      final input = find.descendant(
        of: dialog,
        matching: find.byType(TextFormField),
      );
      final save = find.descendant(
        of: dialog,
        matching: find.widgetWithText(FilledButton, '保存'),
      );
      await tester.ensureVisible(input);
      await tester.pumpAndSettle();
      expect(input.hitTestable(), findsOneWidget);
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      expect(save.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
