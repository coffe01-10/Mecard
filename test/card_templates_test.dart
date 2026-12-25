import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/content/card_blocks.dart';
import 'package:mecard/content/card_syntax.dart';
import 'package:mecard/content/card_templates.dart';
import 'package:mecard/content/math_tex.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/ui/app.dart';
import 'package:mecard/ui/content_view.dart';
import 'package:mecard/ui/glass/adaptive_controls.dart';
import 'package:mecard/ui/glass/dialog.dart';

import 'support/ui_test_harness.dart';

void main() {
  final harness = UiStoreHarness();
  late AppStore store;
  setUp(() async => store = await harness.openDefault());
  tearDown(harness.close);

  Future<void> resetTemplateStore(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await harness.close();
    store = await harness.openDefault();
  }

  test('内置模板校验、容错解码、顶层答案线合并与自定义模板持久化备份', () async {
    // 1. 五套内置模板都有完整正反面，损坏记录不会影响可用模板
    {
      final parser = CardSyntaxParser();
      expect(builtinCardTemplates, hasLength(5));
      expect(builtinCardTemplates.map((item) => item.suggestedTags.single), [
        '单词',
        '错题',
        '概念对比',
        '公式',
        '图文',
      ]);
      for (final template in builtinCardTemplates) {
        final parsed = parser.parse(template.content);
        expect(parsed.issues, isEmpty, reason: template.name);
        expect(parsed.questionText.trim(), isNotEmpty);
        expect(parsed.answerText.trim(), isNotEmpty);
        expect(
          parsed.nodes.where((node) => node.kind == 'answer'),
          hasLength(1),
        );
        expect(CardDocument.parse(template.content).hasReversibleSides, isTrue);
        expect(template.content, contains('{{c1::'));
      }
      final table = parser
          .parse(builtinCardTemplates[2].content)
          .nodes
          .singleWhere((node) => node.table != null)
          .table!;
      expect(table.headers, hasLength(3));
      expect(table.rows.first[1].single.kind, 'F');
      final formula = parser
          .parse(builtinCardTemplates[3].content)
          .nodes
          .singleWhere((node) => node.kind == 'E');
      expect(formulaClozeGroups(formula.text), ['1']);

      final custom = CardTemplate(
        id: '词语模板',
        name: '词语辨析',
        content: '词语\n---\n释义',
        suggestedTags: ['语言'],
        updatedAt: DateTime.utc(2026, 12, 9),
      );
      final encoded = encodeCustomCardTemplates([
        custom,
        ...builtinCardTemplates,
      ]);
      expect(
        decodeCustomCardTemplates(encoded).single.toJson(),
        custom.toJson(),
      );
      expect(() => custom.suggestedTags.add('词语'), throwsUnsupportedError);
      for (final invalid in [null, '{损坏', '{"id":"非列表"}', '[null,5,{}]']) {
        expect(decodeCustomCardTemplates(invalid), isEmpty);
      }
      final recovered = decodeCustomCardTemplates(
        jsonEncode([
          123,
          builtinCardTemplates.first.toJson(),
          {
            ...custom.toJson(),
            'category': [],
            'description': false,
            'updatedAt': '错误日期',
            'suggestedTags': [8, '语言', ' 词语 ', '语言'],
          },
        ]),
      ).single;
      expect(recovered.category, '自定义');
      expect(recovered.description, isEmpty);
      expect(recovered.updatedAt, isNull);
      expect(recovered.suggestedTags, ['语言', '词语']);
      expect(mergeCardTemplateTags([' 甲 ', '乙'], ['甲', '', '丙']), [
        '甲',
        '乙',
        '丙',
      ]);
      expect(
        applyCardTemplateContent(
          existing: '原卡\r\n\r\n',
          template: '\n模板',
          append: true,
        ),
        '原卡\n\n模板',
      );
      expect(
        applyCardTemplateContent(existing: '原卡', template: '模板', append: false),
        '模板',
      );
    }

    // 2. 追加模板只合并顶层答案线，保留代码和挖空内部的分隔线
    {
      const original = '原题\n```txt\n---\n```\n---\n原答';
      const template = '模板题\n{{c1::片段\n---\n内容}}\n---\n模板答';
      final combined = applyCardTemplateContent(
        existing: original,
        template: template,
        append: true,
      );
      final parsed = CardSyntaxParser().parse(combined);
      expect(parsed.nodes.where((node) => node.kind == 'answer'), hasLength(1));
      expect(parsed.questionText, contains('原题'));
      expect(parsed.questionText, contains('模板题'));
      expect(parsed.answerText.trim(), '原答\n\n模板答');
      expect(combined, contains('```txt\n---\n```'));
      expect(combined, contains('{{c1::片段\n---\n内容}}'));

      for (final (existing, addition, expected) in [
        ('原题', '模板题\n---\n模板答', '原题\n\n模板题\n---\n模板答'),
        ('原题\n---\n原答', '模板题', '原题\n\n模板题\n---\n原答'),
      ]) {
        expect(
          applyCardTemplateContent(
            existing: existing,
            template: addition,
            append: true,
          ),
          expected,
        );
      }
    }

    // 3. 自定义模板可持久化修改与删除，备份保留正文、标签及引用图片
    {
      expect(await store.customCardTemplates(), isEmpty);
      final mediaId = await store.addMedia('示意图.png', onePixelPng);
      final created = await store.saveCustomCardTemplate(
        name: ' 个人模板 ',
        content: '![](media:$mediaId)',
        suggestedTags: ['图文', '图文'],
      );
      expect(created.name, '个人模板');
      expect(created.updatedAt, isNotNull);
      expect(created.builtin, isFalse);
      final updated = await store.saveCustomCardTemplate(
        id: created.id,
        name: '更新后的模板',
        description: '图题说明',
        content: '${created.content}\n关联知识',
        suggestedTags: ['知识', '图文'],
      );
      expect(updated.id, created.id);
      expect(updated.updatedAt!.isBefore(created.updatedAt!), isFalse);
      expect(
        (await store.customCardTemplates()).single.toJson(),
        updated.toJson(),
      );
      expect((await store.allCardTemplates()).first.id, created.id);

      await expectLater(
        store.saveCustomCardTemplate(name: ' ', content: '正文'),
        throwsArgumentError,
      );
      await expectLater(
        store.saveCustomCardTemplate(name: '名称', content: '\n '),
        throwsArgumentError,
      );
      await expectLater(
        store.deleteCustomCardTemplate(builtinCardTemplates.first.id),
        throwsStateError,
      );
      expect((await store.pruneOrphanMedia()).removed, 0);
      final backup = await store.backup();
      await store.deleteCustomCardTemplate(updated.id);
      expect(await store.customCardTemplates(), isEmpty);
      expect(await store.allCardTemplates(), builtinCardTemplates);
      expect((await store.pruneOrphanMedia()).removed, 1);
      await store.restore(backup);
      expect(
        (await store.customCardTemplates()).single.toJson(),
        updated.toJson(),
      );
      expect(await store.media(mediaId), onePixelPng);
    }
  });

  final vocabulary = builtinCardTemplates.first;
  final quickBar = find.byKey(const ValueKey('card-template-quick-bar'));
  final source = find.descendant(
    of: find.byKey(const ValueKey('source-editor')),
    matching: find.byType(TextField),
  );
  final tags = find.byWidgetPredicate(
    (widget) =>
        widget is AppFormField && widget.field.decoration?.labelText == '标签',
  );
  final search = find.byWidgetPredicate(
    (widget) =>
        widget is AppFormField && widget.field.decoration?.hintText == '搜索模板',
  );

  TextEditingController fieldController(WidgetTester tester, Finder finder) {
    final widget = tester.widget(finder);
    if (widget is TextField) return widget.controller!;
    if (widget is AppFormField) return widget.field.controller!;
    return tester
        .widget<EditableText>(
          find.descendant(of: finder, matching: find.byType(EditableText)),
        )
        .controller;
  }

  String fieldText(WidgetTester tester, Finder finder) =>
      fieldController(tester, finder).text;

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> chord(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  Future<void> openApp(WidgetTester tester, {required bool visual}) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    store.updatePreferences((prefs) => prefs.visualCardEditor = visual);
    await store.putDeck(DeckData(id: 'template-deck', name: '模板测试牌组'));
    await tester.pumpWidget(MecardApp(store: store));
    await tester.pumpAndSettle();
  }

  Future<void> openEditor(WidgetTester tester, {bool visual = false}) async {
    await openApp(tester, visual: visual);
    await tap(tester, find.text('牌组').last);
    await tap(tester, find.text('模板测试牌组'));
    await tap(tester, find.text('写卡片'));
  }

  Future<void> chooseTemplate(
    WidgetTester tester,
    CardTemplate template,
  ) async {
    await tap(tester, find.byTooltip('卡片模板库'));
    await tester.enterText(search, template.name);
    await tester.pumpAndSettle();
    await tap(tester, find.widgetWithText(ListTile, template.name));
  }

  testWidgets('实时与源码模式套用模板：追加/替换/取消及增量标签撤销重做', (tester) async {
    // 1. 实时模式通过模板库套用，正文和标签一起撤销及重做
    {
      await openEditor(tester, visual: true);
      expect(quickBar, findsNothing);
      final visualContent = find.byWidgetPredicate(
        (widget) =>
            widget is ContentView &&
            widget.source.contains('It took her a week to'),
      );
      await chooseTemplate(tester, vocabulary);
      expect(visualContent, findsOneWidget);
      expect(fieldText(tester, tags), '单词');
      expect(quickBar, findsNothing);

      await tap(tester, find.text('源码'));
      expect(fieldText(tester, source), vocabulary.content);
      await chord(tester, LogicalKeyboardKey.keyZ);
      expect(fieldText(tester, source), isEmpty);
      expect(fieldText(tester, tags), isEmpty);
      expect(quickBar, findsNothing);
      await tap(tester, find.byTooltip('重做'));
      expect(fieldText(tester, source), vocabulary.content);
      expect(fieldText(tester, tags), '单词');
      await tap(tester, find.text('实时'));
      expect(visualContent, findsOneWidget);
      expect(quickBar, findsNothing);
    }

    // 2. 已有正文时可取消、追加或替换，追加和替换分别可一步撤销
    await resetTemplateStore(tester);
    {
      await openEditor(tester);
      const original = '原始题面\n---\n原始答案';
      await tester.enterText(source, original);
      await tester.enterText(tags, '原标签');
      await tester.pumpAndSettle();
      expect(quickBar, findsNothing);
      final template = builtinCardTemplates[1];

      await chooseTemplate(tester, template);
      expect(find.text('套用卡片模板'), findsOneWidget);
      await tap(tester, find.text('取消'));
      expect(fieldText(tester, source), original);
      expect(fieldText(tester, tags), '原标签');

      await chooseTemplate(tester, template);
      await tap(tester, find.text('追加到末尾'));
      final appended = fieldText(tester, source);
      final parser = CardSyntaxParser();
      final merged = parser.parse(appended);
      final templateSides = parser.parse(template.content);
      expect(merged.nodes.where((node) => node.kind == 'answer'), hasLength(1));
      expect(merged.questionText, contains('原始题面'));
      expect(merged.questionText, contains(templateSides.questionText.trim()));
      expect(merged.answerText, contains('原始答案'));
      expect(merged.answerText, contains(templateSides.answerText.trim()));
      expect(fieldText(tester, tags), '原标签, 错题');
      await tap(tester, find.byTooltip('撤销'));
      expect(fieldText(tester, source), original);
      expect(fieldText(tester, tags), '原标签');
      await tap(tester, find.byTooltip('重做'));
      expect(fieldText(tester, source), appended);
      expect(fieldText(tester, tags), '原标签, 错题');
      await tap(tester, find.byTooltip('撤销'));

      await chooseTemplate(tester, template);
      await tap(tester, find.text('替换当前内容'));
      expect(fieldText(tester, source), template.content);
      expect(fieldText(tester, tags), '原标签, 错题');
      await chord(tester, LogicalKeyboardKey.keyZ);
      expect(fieldText(tester, source), original);
      expect(fieldText(tester, tags), '原标签');
    }

    // 3. 切换源码和实时模式后，模板撤销重做只改动本次新增标签
    await resetTemplateStore(tester);
    {
      final template = await store.saveCustomCardTemplate(
        name: '标签增量测试',
        content: '模板题\n---\n模板答',
        suggestedTags: ['原标签', '模板标签'],
      );
      await openEditor(tester);
      await tester.enterText(source, '原始题面');
      await tester.enterText(tags, '原标签');
      await tester.pumpAndSettle();
      await chooseTemplate(tester, template);
      await tap(tester, find.text('替换当前内容'));
      await tester.enterText(tags, '原标签，模板标签，手工标签');
      await tester.pumpAndSettle();
      await tap(tester, find.text('实时'));
      expect(fieldText(tester, tags), '原标签，模板标签，手工标签');
      await tap(tester, find.text('源码'));

      await tap(tester, find.byTooltip('撤销'));
      expect(fieldText(tester, source), '原始题面');
      expect(fieldText(tester, tags), '原标签, 手工标签');
      await tap(tester, find.byTooltip('重做'));
      expect(fieldText(tester, source), template.content);
      expect(fieldText(tester, tags), '原标签, 手工标签, 模板标签');
    }
  });

  testWidgets('模板库减动效保搜索、库内增删改复制与命令面板预填套用', (tester) async {
    // 1. 模板库开启期间切换减少动态效果会保留搜索状态
    {
      await openEditor(tester);
      await tap(tester, find.byTooltip('卡片模板库'));
      await tester.enterText(search, vocabulary.name);
      await tester.pumpAndSettle();
      final controller = fieldController(tester, search);
      final animated = find.ancestor(
        of: search,
        matching: find.byType(AnimatedSize),
      );
      expect(animated, findsOneWidget);

      for (final reduceMotion in [true, false]) {
        store.updatePreferences((prefs) => prefs.reduceMotion = reduceMotion);
        await tester.pumpAndSettle();
        expect(animated, reduceMotion ? findsNothing : findsOneWidget);
        expect(fieldController(tester, search), same(controller));
        expect(fieldText(tester, search), vocabulary.name);
        expect(find.widgetWithText(ListTile, vocabulary.name), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }

    // 2. 在库内保存当前卡片、编辑、删除并复制内置模板
    await resetTemplateStore(tester);
    {
      await openEditor(tester);
      await tap(tester, find.byTooltip('卡片模板库'));
      await tap(tester, find.text('当前存为模板'));
      expect(find.text('写下一点正文后，就可以存为模板。'), findsOneWidget);
      await tap(tester, find.byTooltip('关闭模板库'));
      await tester.enterText(source, '原文\n---\n说明');
      await tester.enterText(tags, '词语，原标签');
      await tap(tester, find.byTooltip('卡片模板库'));
      await tester.enterText(search, '没有匹配项');
      await tester.pumpAndSettle();
      await tap(tester, find.text('当前存为模板'));

      Future<void> fill(String label, String value) async {
        final field = find.widgetWithText(TextFormField, label);
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pumpAndSettle();
      }

      Future<void> save() async {
        final button = find.text('保存模板');
        await centerInView(tester, button);
        await tap(tester, button);
      }

      await fill('模板名称', '我的卡片样板');
      await fill('简介', '练习词语辨析');
      await save();
      expect(find.text('我的卡片样板').hitTestable(), findsOneWidget);
      final created = (await store.customCardTemplates()).single;
      expect(created.content, '原文\n---\n说明');
      expect(created.suggestedTags, ['词语', '原标签']);

      await tap(tester, find.byTooltip('模板操作：我的卡片样板'));
      await tap(tester, find.text('编辑模板'));
      await fill('模板名称', '改名后的模板');
      await fill('简介', '改过的简介');
      await fill('模板正文', '修改过的正文');
      await fill('建议标签', '新标签，词语');
      await save();
      expect(find.text('改名后的模板').hitTestable(), findsOneWidget);
      final changed = (await store.customCardTemplates()).single;
      expect(changed.id, created.id);
      expect(changed.description, '改过的简介');
      expect(changed.content, '修改过的正文');
      expect(changed.suggestedTags, ['新标签', '词语']);

      await tap(tester, find.byTooltip('模板操作：改名后的模板'));
      await tap(tester, find.text('删除模板'));
      expect(await store.customCardTemplates(), hasLength(1));
      await tap(tester, find.text('删除'));
      expect(find.text('改名后的模板'), findsNothing);
      expect(await store.customCardTemplates(), isEmpty);

      await tester.enterText(search, vocabulary.category);
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip('模板操作：${vocabulary.name}'));
      await tap(tester, find.text('复制为自定义'));
      await save();
      final copied = (await store.customCardTemplates()).single;
      expect(copied.name, '${vocabulary.name}副本');
      expect(copied.content, vocabulary.content);
      expect(copied.suggestedTags, vocabulary.suggestedTags);
    }

    // 3. 命令面板预填模板，已有新卡草稿时可取消套用
    await resetTemplateStore(tester);
    {
      await openApp(tester, visual: false);

      Future<void> openFromCommand() async {
        await chord(tester, LogicalKeyboardKey.keyK);
        await tester.enterText(
          find.byKey(const ValueKey('command-palette-search')),
          '从模板新建卡片',
        );
        await tester.pumpAndSettle();
        await tap(
          tester,
          find.byWidgetPredicate(
            (widget) => widget is Text && widget.data == '从模板新建卡片',
          ),
        );
        await tester.enterText(search, vocabulary.name);
        await tester.pumpAndSettle();
        await tap(tester, find.widgetWithText(ListTile, vocabulary.name));
      }

      await openFromCommand();
      expect(fieldText(tester, source), vocabulary.content);
      expect(fieldText(tester, tags), '单词');
      await tap(tester, find.byTooltip('撤销'));
      expect(fieldText(tester, source), isEmpty);
      expect(fieldText(tester, tags), isEmpty);

      await tester.pageBack();
      await tester.pumpAndSettle();
      const draft = '{"source":"普通草稿","tags":"草稿标签","cursor":0}';
      await store.setSetting('draft:template-deck', draft);
      await openFromCommand();
      expect(find.text('套用卡片模板'), findsOneWidget);
      await tap(tester, find.text('取消'));
      expect(fieldText(tester, source), '普通草稿');
      expect(fieldText(tester, tags), '草稿标签');
    }
  });

  testWidgets('360×640 与 320×568 的 1.6 倍字号可操作模板入口、模板库和保存弹窗', (tester) async {
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    for (final viewport in [const Size(360, 640), const Size(320, 568)]) {
      if (viewport.width == 320) await resetTemplateStore(tester);
      await openEditor(tester);
      tester.view.physicalSize = viewport;
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      if (viewport.width == 320) {
        store.updatePreferences((prefs) {
          prefs.reduceMotion = true;
          prefs.theme = 'dark';
        });
      }
      await tester.pumpAndSettle();
      expect(quickBar, findsNothing);
      await tap(tester, find.byTooltip('卡片模板库').hitTestable());
      expect(search.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tap(tester, find.byTooltip('关闭模板库'));

      await tester.enterText(source, '待保存的模板正文');
      await tap(tester, find.byTooltip('卡片模板库'));
      await tap(tester, find.text('当前存为模板'));
      expect(
        tester
            .widget<GlassAlertDialog>(find.byType(GlassAlertDialog))
            .scrollable,
        isTrue,
      );
      final name = find.widgetWithText(TextFormField, '模板名称');
      await tester.enterText(name, '窄屏模板');
      final save = find.text('保存模板');
      await centerInView(tester, save);
      await tap(tester, save);
      expect(find.text('窄屏模板').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
