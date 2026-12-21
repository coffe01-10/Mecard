import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/domain/recall_grade.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/content/external_import.dart';
import 'package:mecard/content/card_syntax.dart';
import 'package:mecard/content/table_import.dart';
import 'package:mecard/data/anki_import.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/storage_names.dart';

import 'support/apkg_fixture.dart';

void main() {
  late AppStore store;
  setUp(() async {
    store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    await store.initialize(legacy: {});
    await store.putDeck(DeckData(id: 'd', name: '学习'));
  });
  tearDown(() async {
    store.dispose();
    await store.db.close();
  });

  group('表格导入', () {
    test('CSV/TSV/分号分隔解析、列映射与语法字符转义', () {
      final rows = parseDelimited('问题,答案\n"a,b","第一行\n第二行"\n"说""好""",x');
      expect(rows, [
        ['问题', '答案'],
        ['a,b', '第一行\n第二行'],
        ['说"好"', 'x'],
      ]);

      expect(parseDelimited('a\tb,c\n1\t2'), [
        ['a', 'b,c'],
        ['1', '2'],
      ]);
      expect(parseDelimited('a;b\n1;2').first, ['a', 'b']);

      final table = ImportTable([
        ['词', '释义', '例句', '标签', '单元'],
        ['apple', '苹果 [n.]', '', '水果，名词', 'U1'],
        ['', '', '', '', ''],
        ['run', '---', 'I run.', '', ''],
      ]);
      final entries = tableEntries(
        table,
        const TableMapping(question: [0], answer: [1, 2], tags: 3, chapter: 4),
      );
      expect(entries.length, 2);
      expect(entries[0].source, 'apple\n---\n苹果 \\[n.\\]');
      expect(entries[0].tags, ['水果', '名词']);
      expect(entries[0].chapter, 'U1');
      // 单元格里的 --- 不能变成第二条答案线。
      expect(entries[1].source, 'run\n---\n- - -\nI run.');
      expect(
        CardSyntaxParser()
            .parse(entries[1].source)
            .nodes
            .where((n) => n.kind == 'answer')
            .length,
        1,
      );
    });

    test('读取 xlsx 共享/行内字符串与空列，并校验旧版 xls 与非 UTF-8 报错', () {
      String xml(String body) => '<?xml version="1.0"?>$body';
      final files = {
        'xl/workbook.xml': xml(
          '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="词表" sheetId="1" r:id="rId1"/></sheets></workbook>',
        ),
        'xl/_rels/workbook.xml.rels': xml(
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>',
        ),
        'xl/sharedStrings.xml': xml(
          '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si><t>问题</t></si><si><r><t>答</t></r><r><t>案</t></r></si></sst>',
        ),
        'xl/worksheets/sheet1.xml': xml(
          '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>'
          '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1" t="s"><v>1</v></c></row>'
          '<row r="2"><c r="A2" t="inlineStr"><is><t>水</t></is></c><c r="C2"><v>42</v></c></row>'
          '</sheetData></worksheet>',
        ),
      };
      final archive = Archive();
      files.forEach((name, text) {
        final bytes = utf8.encode(text);
        archive.addFile(ArchiveFile(name, bytes.length, bytes));
      });
      final table = readTableFile(
        '词表.xlsx',
        Uint8List.fromList(ZipEncoder().encode(archive)),
      );
      expect(table.rows, [
        ['问题', '', '答案'],
        ['水', '', '42'],
      ]);
      expect(table.headers(true), ['问题', 'B', '答案']);
      final mapping = defaultImportTableMapping(table);
      expect(tableEntries(table, mapping).single.source, '水\n---\n42');
      // 旧版 xls 和非 UTF-8 CSV 给出明确提示
      expect(
        () => readTableFile('a.xls', Uint8List(4)),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('xlsx'),
          ),
        ),
      );
      expect(
        () => readTableFile(
          'a.csv',
          Uint8List.fromList([0xc4, 0xe3, 0xba, 0xc3]),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('UTF-8'),
          ),
        ),
      );
    });
  });

  group('Anki 导入', () {
    test('revlog 评分映射、独立 config 表、过滤与当日/隔夜额度接续', () async {
      final data = await readApkg(buildApkg(withHistory: true));
      expect(data.anki!.sourceCards, 3);
      expect(data.anki!.convertedCards, 3);
      expect(data.anki!.reviewLogs, 8);
      expect(data.entries.first.reviews.map((r) => r.score), [3, 1, 2, 4]);
      expect(data.entries.first.previouslyStudied, isTrue);
      expect(data.entries.last.sourceCards, 2);
      expect(data.entries.last.previouslyStudied, isTrue);
      expect(data.entries.last.reviews, isEmpty);
      final reset = await readApkg(
        buildApkg(withHistory: true, cardTypes: {1: 0}),
      );
      expect(reset.entries.first.reviews, isEmpty);
      final base = DateTime(2024, 1, 10).millisecondsSinceEpoch;
      final restarted = await readApkg(
        buildApkg(
          withHistory: true,
          extraReviewRows: [
            [1, base, 0, 4, 0],
            [1, base + 1000, 2, 0, 2500],
            [1, base + 2000, 3, 2, 2500],
            [1, base + 3000, 9, 1, 2500],
            [
              1,
              DateTime.now()
                  .add(const Duration(days: 1))
                  .millisecondsSinceEpoch,
              0,
              4,
              0,
            ],
          ],
          schedulerVersion: 1,
        ),
      );
      expect(restarted.entries.first.reviews.map((r) => r.score), [3, 4]);
      // 独立 config 表取代空的 col.conf，保留调度器的旧版评分映射
      final configData = await readApkg(
        buildApkg(withHistory: true, schedulerVersion: 1, separateConfig: true),
      );
      expect(configData.entries.first.reviews.map((r) => r.score), [
        4,
        1,
        3,
        4,
      ]);
      for (final value in [1, '1.0', '', 'bad', 1.5]) {
        final imported = await readApkg(
          buildApkg(
            withHistory: true,
            separateConfig: true,
            configValue: value,
          ),
        );
        expect(
          imported.entries.first.reviews.first.score,
          value == 1 || value == '1.0' ? 4 : 3,
          reason: 'schedVer=$value',
        );
      }

      // Anki 当日首学不扣本地额度，隔夜导入按一个学习日接续
      final now = DateTime(2026, 10, 22, 8);
      await store.putDeck(DeckData(id: 'd', name: '测试', newLimit: 1));
      await store.importEntries('d', [
        ImportEntry(
          '今天',
          reviews: [ImportReview(now.millisecondsSinceEpoch, 3)],
        ),
        ImportEntry(
          '隔夜',
          reviews: [
            ImportReview(DateTime(2026, 10, 21, 22).millisecondsSinceEpoch, 1),
            ImportReview(now.millisecondsSinceEpoch, 3),
          ],
        ),
      ], restoreAnkiProgress: true);
      final imported = (await store.cards(deckId: 'd'))
          .firstWhere((c) => c.source == '隔夜');
      expect((await store.historyFor(imported.id)).last['interval_days'], 1);
      expect(imported.dueAt, now.add(const Duration(days: 4)));
      await store.putCard(
        StudyCard(id: 'local', deckId: 'd', source: '新卡', plan: 'active'),
      );
      expect(
        (await store.prepareSession(at: now)).queue.single.cardId,
        'local',
      );
    });

    test('接续记忆按目标算法重放，首次复习、撤销及备份不丢导入历史', () async {
      final data = await readApkg(buildApkg(withHistory: true));
      await store.importEntries('d', data.entries, restoreAnkiProgress: true);
      final cards = await store.cards(deckId: 'd');
      final basic = cards.firstWhere((c) => c.chapter == '细胞');
      final cloze = cards.firstWhere((c) => c.chapter == '遗传');
      expect(basic.plan, 'library');
      expect(basic.isNew, isFalse);
      expect(cloze.isNew, isTrue);
      final history = await store.historyFor(basic.id);
      expect(history.map((r) => r['grade']), [1, 3, 2, 4]);
      expect(history.map((r) => r['interval_days']), [0, 1, 1, 2]);
      const model = Fsrs6();
      MemoryState? replay;
      for (final (grade, days) in [
        (RecallGrade.know, 0.0),
        (RecallGrade.forgot, 1.0),
        (RecallGrade.vague, 1.0),
        (RecallGrade.familiar, 2.0),
      ]) {
        replay = model.review(replay, grade, days);
      }
      expect(basic.state, replay!.toJsonString());
      expect(
        basic.dueAt,
        basic.lastReview!.add(
          Duration(days: model.nextInterval(replay.stability)),
        ),
      );
      expect((await store.studySummary(at: basic.lastReview!))['attempts'], 0);
      await store.restore(await store.backup());
      expect((await store.historyFor(basic.id)).length, 4);
      final at = DateTime(2024, 2, 1, 12);
      await store.enroll([basic.id], at: at);
      await store.prepareSession(at: at);
      await store.grade(RecallGrade.know, elapsedMs: 123, at: at);
      final after = (await store.card(basic.id))!;
      final expected = model.review(
        MemoryState.read(basic.state!),
        RecallGrade.know,
        at.difference(basic.lastReview!).inMilliseconds /
            Duration.millisecondsPerDay,
      );
      expect(after.state, expected.toJsonString());
      expect((await store.historyFor(basic.id)).length, 5);
      await store.undo();
      expect((await store.card(basic.id))!.state, basic.state);
      expect((await store.historyFor(basic.id)).length, 4);
      final duplicate = await store.importEntries(
        'd',
        data.entries,
        restoreAnkiProgress: true,
      );
      expect(duplicate.skipped, 2);
      expect((await store.historyFor(basic.id)).length, 4);
      await store.putDeck(DeckData(id: 'new', name: '只导内容'));
      await store.importEntries('new', data.entries);
      expect((await store.cards(deckId: 'new')).every((c) => c.isNew), isTrue);
    });

    test('HTML/模板/公式/音频/挖空朗读/条件段落转换及损坏包校验', () async {
      // 背面模板直接重复正面字段时只导入答案线后的解答
      final converter = AnkiHtml((_) => null);
      final fields = {
        'Front': '<b>1. 截面数据、时间序列数据和面板数据。</b><br>【重要程度】3',
        'Back': '按时间和个体维度区分三类数据。',
      };
      final source = converter.card(
        '<div class="question">{{Front}}</div>',
        '<div class="question">{{Front}}</div><hr id="answer"><div>{{Back}}</div>',
        fields,
      );
      final parsed = CardSyntaxParser().parse(source);
      expect(parsed.questionText, contains('【重要程度】3'));
      expect(parsed.answerText.trim(), fields['Back']);
      final withExplanation = converter.card(
        '{{Front}}',
        '<div>解题提示</div><hr id=answer>{{Back}}',
        fields,
      );
      expect(
        CardSyntaxParser().parse(withExplanation).answerText,
        contains('解题提示'),
        reason: '答案线前没有完整重复题面时，应保留原有说明',
      );
      // 模板、HTML、挖空、公式、标签、子牌组和图片都转为卡片语法
      final result = await readApkg(buildApkg());
      expect(result.title, '生物');
      expect(result.entries.length, 2, reason: '挖空笔记的多张卡合并为一张');
      final basic = result.entries[0];
      expect(basic.chapter, '细胞');
      expect(basic.tags, ['细胞', '基础']);
      expect(result.media.length, 1);
      final id = result.media.single.id;
      expect(result.media.single.bytes, apkgPng);
      expect(
        basic.source,
        '[T#B#线粒体]的作用？\n\n[Pic#ID/$id#]\n---\n产生 ATP & 能量 \\[1\\]',
      );
      final cloze = result.entries[1];
      expect(cloze.chapter, '遗传');
      expect(cloze.source, contains('[F#1#脱氧核苷酸]'));
      expect(cloze.source, contains('[F#2#双螺旋]'));
      expect(cloze.source, contains(r'\(A=T\)'));
      for (final e in result.entries) {
        expect(
          CardSyntaxParser().parse(e.source).issues,
          isEmpty,
          reason: e.source,
        );
      }
      // Anki 导入完整保留行内与块级公式、比较符、多行换行及公式挖空嵌套
      final inlineHtml = converter.convert(
        r'当 \(0 < x < 1\) 且 [$]y &gt; 0[/$] 时，<b>求 \(x+y\)</b>',
      );
      expect(inlineHtml, isNot(contains('\n')));
      expect(inlineHtml, contains(r'\(0 < x < 1\)'));
      expect(inlineHtml, contains(r'\(y > 0\)'));
      expect(inlineHtml, contains(r'\(x+y\)'));

      final multiline = converter.convert(
        r'\[\begin{align*}<br>a &amp;= 1 \\<br>b &amp;= 2<br>\end{align*}\]',
      );
      expect(multiline, startsWith(r'\['));
      expect(multiline, endsWith(r'\]'));
      expect(multiline, contains(r'\begin{align*}'));
      expect(multiline, contains('a &= 1'));

      final nested = converter.convert(
        converter.render('{{cloze:Text}}', {
          'Text': r'公式挖空 \(E = {{c1::mc^2}}\) 与挖空公式 {{c2::\(\frac{a}{b}\)}}',
        }),
      );
      expect(nested, contains(r'\(E = [F#1#mc^2]\)'));
      expect(nested, contains(r'[F#2#\(\frac{a}{b}\)]'));
      expect(CardSyntaxParser().parse(nested).issues, isEmpty);
      // Anki 导入兼容方括号公式/标签、美元符公式、MathJax 标签与常见 HTML 样式
      final mixed = converter.convert(
        r'<b>(1)</b> 平均误差 ME = [E##ME=\frac{1}{n}\sum_{i=1}^{n}(Y_i-F_i)]，说明。<br>'
        r'[E##a^2+b^2=c^2]<br>'
        r'保留标签 [T#B#重点] 与 [F#1#答案] 和普通 [1]。',
      );
      expect(
        mixed,
        contains(
          r'[T#B#(1)] 平均误差 ME = \(ME=\frac{1}{n}\sum_{i=1}^{n}(Y_i-F_i)\)，说明。',
        ),
      );
      expect(mixed, contains(r'\[a^2+b^2=c^2\]'));
      expect(mixed, contains('[T#B#重点]'));
      expect(mixed, contains('[F#1#答案]'));
      expect(mixed, contains(r'\[1\]'));
      expect(CardSyntaxParser().parse(mixed).issues, isEmpty);

      final richMath = converter.convert(
        r'售价 $50 和 $100，公式 $x+y$、$$E=mc^2$$、'
        r'<anki-mathjax>\alpha</anki-mathjax>、'
        r'<script type="math/tex; mode=display">\beta</script>，'
        r'H<sub>2</sub>O、x<sup>2</sup>、<s>旧</s>、<mark>亮</mark>、'
        r'<span style="color:#e53935">红</span>',
      );
      expect(richMath, contains(r'售价 $50 和 $100'));
      expect(richMath, contains(r'\(x+y\)'));
      expect(richMath, contains(r'\[E=mc^2\]'));
      expect(richMath, contains(r'\(\alpha\)'));
      expect(richMath, contains(r'\[\beta\]'));
      expect(richMath, contains('H[T#down#2]O'));
      expect(richMath, contains('x[T#up#2]'));
      expect(richMath, contains('[T#S#旧]'));
      expect(richMath, contains('[T#!!fff59d#亮]'));
      expect(richMath, contains('[T#!e53935#红]'));
      expect(CardSyntaxParser().parse(richMath).issues, isEmpty);

      // 表格导入同样保留标准公式并转义普通中括号
      final table = ImportTable([
        ['题', '答'],
        [r'区间 \(x \in [0, 1)\) 与 [n.]', r'[E##a^2+b^2=c^2]'],
      ]);
      final entries = tableEntries(table, const TableMapping());
      expect(
        entries.single.source,
        r'区间 \(x \in [0, 1)\) 与 \[n.\]'
        '\n---\n[E##a^2+b^2=c^2]',
      );
      // 损坏的文件给出可读错误
      await expectLater(
        readApkg(Uint8List.fromList([1, 2, 3])),
        throwsFormatException,
      );
      final empty = Uint8List.fromList(
        ZipEncoder().encode(Archive()..addFile(ArchiveFile('x', 1, [0]))),
      );
      await expectLater(readApkg(empty), throwsFormatException);

      // 音频标记转为可播放的音频引用，缺失文件保留文件名
      final audioHtml = AnkiHtml((name) => name == 'hi.mp3' ? 'm1' : null);
      expect(audioHtml.convert('单词[sound:hi.mp3]'), '单词\n[Audio#ID/m1#hi.mp3]');
      expect(
        audioHtml.convert(
          '<audio controls><source src="x.ogg"><source src="hi.mp3">不支持</audio>',
        ),
        '[Audio#ID/m1#hi.mp3]',
      );
      expect(audioHtml.convert('[sound:lost.mp3]'), r'\[音频缺失 lost.mp3\]');
      expect(
        CardSyntaxParser()
            .parse(audioHtml.convert('[sound:hi.mp3]'))
            .nodes
            .single
            .kind,
        'Audio',
      );

      // Anki 挖空朗读在题面遮住答案，cloze-only 仅在答案面保留
      final clozeTtsSource = converter.card(
        '{{cloze:Text}}{{tts en_US:Text}}{{tts en_US:cloze-only:Text}}',
        '{{tts en_US:cloze-only:Text}}',
        {'Text': 'A {{c1::secret::hint}} and {{c2::answer}}.'},
      );
      final clozeTtsNodes = CardSyntaxParser().parse(clozeTtsSource).nodes;
      final frontSpeak = clozeTtsNodes
          .takeWhile((n) => n.kind != 'answer')
          .where((n) => n.kind == 'Speak');
      expect(frontSpeak.single.text, isNot(contains('secret')));
      expect(frontSpeak.single.text, isNot(contains('answer')));
      expect(
        clozeTtsNodes.lastWhere((n) => n.kind == 'Speak').text,
        'secret，answer',
      );
      final onlySpeak = CardSyntaxParser().parse(
        converter.card(
          '{{tts en_US:cloze-only:Text}}',
          '{{tts en_US:cloze-only:Text}}',
          {'Text': '{{c1::secret}}'},
        ),
      );
      expect(onlySpeak.questionText, isNot(contains('secret')));
      expect(
        onlySpeak.nodes
            .takeWhile((n) => n.kind != 'answer')
            .where((n) => n.kind == 'Speak'),
        isEmpty,
      );

      // 模板条件段落按字段是否为空显示
      expect(
        converter.render(
          '{{Q}}{{#Hint}}（{{Hint}}）{{/Hint}}{{^Hint}}无提示{{/Hint}}',
          {'Q': '问', 'Hint': ''},
        ),
        '问无提示',
      );
      expect(
        converter.render('{{#Hint}}<{{Hint}}>{{/Hint}}', {'Hint': '有'}),
        '<有>',
      );
    });

    test('导入资料库时图片、音频与 TTS 随分享与备份完整保留，不带入排期', () async {
      final result = await readApkg(buildApkg(withAudio: true));
      final summary = await store.importEntries(
        'd',
        result.entries,
        media: result.media,
      );
      expect(summary.added, 2);
      final cards = await store.cards(deckId: 'd');
      expect(cards.every((c) => c.plan == 'library' && c.isNew), isTrue);
      expect(await store.media(result.media.first.id), apkgPng);
      final audio = result.media.firstWhere((m) => m.name == 'voice.wav');
      expect(await store.media(audio.id), apkgWav);
      final content = CardSyntaxParser().parse(
        cards.firstWhere((c) => c.chapter == '细胞').source,
      );
      expect(content.questionText, contains('[音频 voice.wav]'));
      expect(content.answerText, contains('[音频 voice.wav]'));
      final shared = decodeDeckPackage(await store.exportDeckPackage('d'));
      expect(
        shared.media.firstWhere((m) => m.name == 'voice.wav').bytes,
        audio.bytes,
      );
      expect(
        shared.entries.any((e) => mediaIdsIn(e.source).contains(audio.id)),
        isTrue,
      );
      await store.restore(await store.backup());
      expect((await store.mediaFile(audio.id))!.name, 'voice.wav');
      expect(await store.media(audio.id), audio.bytes);
      expect((await store.deck('d'))!.chapters, ['细胞', '遗传']);
      final again = await store.importEntries(
        'd',
        result.entries,
        media: result.media,
      );
      expect(again.skipped, 2);
      // Anki 单字段和多字段 TTS 保留语言、速度、音色及文本，并随备份恢复
      final html = AnkiHtml((_) => null);
      final source = html.card(
        '{{tts en_US speed=0.8 voices=Apple_Samantha,Microsoft_Zira:Front}}',
        '[anki:tts lang=zh_CN]答案：{{Back}}[/anki:tts]',
        {'Front': '<b>Hello</b> &amp; welcome [sound:voice.wav]', 'Back': '你好'},
      );
      final parsed = CardSyntaxParser().parse(source);
      expect(parsed.issues, isEmpty);
      final clips = parsed.nodes.where((n) => n.kind == 'Speak').toList();
      expect(clips.first.text, 'Hello & welcome');
      expect(clips.first.param('lang/'), 'en-US');
      expect(clips.first.param('speed/'), '0.8');
      expect(clips.first.param('voices/'), 'Apple_Samantha|Microsoft_Zira');
      expect(clips.last.text, '答案：你好');
      final imported = await readApkg(
        buildApkg(withAudio: true, withTts: true),
      );
      expect(
        imported.entries.first.source,
        contains('[Speak#lang/zh-CN,speed/0.8#'),
      );
      await store.putDeck(DeckData(id: 'tts', name: '朗读'));
      await store.importEntries('tts', imported.entries, media: imported.media);
      final ttsShared = decodeDeckPackage(await store.exportDeckPackage('tts'));
      expect(
        ttsShared.entries.any((e) => e.source.contains('[Speak#')),
        isTrue,
      );
      await store.restore(await store.backup());
      expect(
        (await store.cards(deckId: 'tts'))
            .any((c) => c.source.contains('[Speak#')),
        isTrue,
      );
    });
  });

  group('牌组分享包', () {
    test('分享包导出导入、防误识完整备份、媒体 ID 重映射与 .mdeck 标准解析', () async {
      final media = await store.addMedia('a.png', apkgPng);
      await store.putDeck(
        DeckData(id: 'd', name: '学习', group: '语言', chapters: ['一']),
      );
      await store.putCard(
        StudyCard(
          id: 'c1',
          deckId: 'd',
          source: '图\n[Pic#ID/$media#]\n---\n答',
          chapter: '一',
          tags: ['图片'],
          plan: 'active',
          state: '{"x":1}',
          dueAt: DateTime(2026, 10, 30),
        ),
      );
      await store.putCard(StudyCard(id: 'c2', deckId: 'd', source: '纯文字'));
      final package = await store.exportDeckPackage('d');
      final archive = ZipDecoder().decodeBytes(package);
      final manifest = utf8.decode(archive.findFile('deck.json')!.content);
      expect(manifest, isNot(contains('dueAt')));
      expect(manifest, isNot(contains('state')));

      final data = decodeDeckPackage(package);
      expect(data.title, '学习');
      expect(data.group, '语言');
      expect(data.media.single.bytes, apkgPng);
      final target = await store.createDeck(data.title, group: data.group);
      await store.importEntries(target.id, data.entries, media: data.media);
      final cards = await store.cards(deckId: target.id);
      expect(cards.length, 2);
      final image = cards.firstWhere((c) => c.chapter == '一');
      expect(image.tags, ['图片']);
      expect(image.plan, 'library');
      expect(image.isNew, isTrue);
      final ids = mediaIdsIn(image.source);
      expect(await store.media(ids.single), apkgPng);
      expect((await store.decks()).last.id, target.id, reason: '新牌组排在最后');
      // 完整备份和其他文件不会被当作分享包
      final backup = await store.backup();
      expect(
        () => decodeDeckPackage(backup),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('完整备份'),
          ),
        ),
      );
      expect(() => decodeDeckPackage(Uint8List(3)), throwsFormatException);
      // 图片和音频引用按映射替换，其他参数保持不变
      expect(
        remapMediaIds('[Pic#ID/a,W/100#] [Pic#ID/b#] [Audio#ID/a#读音]', {
          'a': 'x',
        }),
        '[Pic#ID/x,W/100#] [Pic#ID/b#] [Audio#ID/x#读音]',
      );
      expect(
        mediaIdsIn('[Pic#ID/a#][Pic#W/1,ID/b#][Audio#ID/c#读音][Audio#ID/a#]'),
        ['a', 'b', 'c'],
      );
      // 分享包使用 .mdeck 扩展名并正常解析标准格式分享包
      expect(deckPackageExtension, 'mdeck');
      final standardManifest = utf8.encode(
        jsonEncode({
          'format': deckPackageFormat,
          'version': 1,
          'deck': {'name': '分享牌组'},
          'cards': [
            {'source': '问\n---\n答', 'chapter': '', 'tags': <String>[]},
          ],
          'media': <Map<String, dynamic>>[],
        }),
      );
      final pkg = Uint8List.fromList(
        ZipEncoder().encode(
          Archive()..addFile(
            ArchiveFile('deck.json', standardManifest.length, standardManifest),
          ),
        ),
      );
      final decoded = decodeDeckPackage(pkg);
      expect(decoded.title, '分享牌组');
      expect(decoded.entries.single.source, '问\n---\n答');
    });
  });
}
