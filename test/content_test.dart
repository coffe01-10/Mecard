import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/content/card_blocks.dart';
import 'package:mecard/content/card_syntax.dart';
import 'package:mecard/content/math_tex.dart';

void main() {
  final parser = CardSyntaxParser();
  test('选择题保留正确选项、样式和 fixed/multi，并区分全对、漏选与选错', () {
    const source =
        '哪些是哺乳动物？\n[Choice#fixed,multi#\n* [T#B#鲸]\n- 鲨鱼\n* 蝙蝠 \\[哺乳类\\]\n]\n---\n解析';
    final parsed = parser.parse(source);
    expect(parsed.issues, isEmpty);
    final question = parsed.questionChoices.single.choice!;
    expect(question.fixed, isTrue);
    expect(question.multi, isTrue);
    expect(question.options.map((o) => o.text), ['鲸', '鲨鱼', '蝙蝠 [哺乳类]']);
    expect(question.options.first.nodes.single.kind, 'T');
    expect(question.evaluate({0, 2}), ChoiceOutcome.correct);
    expect(question.evaluate({0}), ChoiceOutcome.partial);
    expect(question.evaluate({0, 1, 2}), ChoiceOutcome.incorrect);
    expect(question.evaluate({}), ChoiceOutcome.incorrect);
    expect(parsed.plainText, contains('* 鲸\n- 鲨鱼\n* 蝙蝠 [哺乳类]'));
    final single = parser.parse('[Choice##\n- 错\n* 对\n]');
    expect(single.nodes.single.choice!.fixed, isFalse);
    expect(single.nodes.single.choice!.multi, isFalse);
    expect(single.nodes.single.choice!.evaluate({1}), ChoiceOutcome.correct);
    expect(single.nodes.single.choice!.evaluate({0}), ChoiceOutcome.incorrect);
    const invalid = '[Choice##\n* 甲\n* 乙\n]';
    expect(parser.parse(invalid).issues, isNotEmpty);
    expect(parser.parse(invalid).plainText, invalid);
    expect(
      parser.parse('题目\n---\n[Choice##\n* 对\n- 错\n]').questionChoices,
      isEmpty,
    );
    expect(splitImport('$source\n===CARD===\n下一张', delimiter: '===CARD==='), [
      source,
      '下一张',
    ]);
  });
  test('核心语法解析：段落样式、挖空、转义、容错与光标悬浮预览', () {
    // 段落嵌套文字样式和挖空，保留分组
    final result = parser.parse('[P#H1#[T#B#重点]与[F#2#内容]]\n---\n答案');
    expect(result.issues, isEmpty);
    expect(result.nodes.first.children.map((e) => e.kind), ['T', 'text', 'F']);
    expect(result.nodes.first.children.last.params, ['2']);
    expect(result.nodes.where((e) => e.kind == 'answer').length, 1);
    final reference = parser.parse('[P##关联 [Ref#ID/card1#概念说明]]');
    expect(reference.issues, isEmpty);
    expect(reference.nodes.single.children.last.kind, 'Ref');
    expect(reference.nodes.single.children.last.param('ID/'), 'card1');
    expect(reference.plainText, '关联 概念说明\n');

    // 转义不丢中括号和原文位置
    final escaped = parser.parse(r'区间 \[a,b\] [T#B#第 \[3\] 章]');
    expect(escaped.plainText, '区间 [a,b] 第 [3] 章');
    expect(escaped.nodes.last.kind, 'T');

    // 未支持语法与不完整语法不吞内容
    const brokenSource = '[Video#ID/test#影片]\n[F#1#少了结尾';
    final broken = parser.parse(brokenSource);
    expect(broken.issues.length, 2);
    expect(broken.plainText, contains('[Video#ID/test#影片]'));
    expect(broken.plainText, contains('[F#1#少了结尾'));

    // 写卡悬浮预览识别光标处的公式与图片
    const src = r'前文 [E##x^2] 中间 [Pic#ID/m1#] [T#B#粗]';
    final formula = inlineTokenAt(src, src.indexOf('x^2') + 1)!;
    expect((formula.tag, formula.body, formula.closed), ('E', 'x^2', true));
    // 刚输入完结束中括号时光标紧跟其后，仍显示预览。
    expect(inlineTokenAt(src, src.indexOf(']') + 1)?.tag, 'E');
    expect(inlineTokenAt(src, src.indexOf(']') + 2), isNull);
    expect(inlineTokenAt(src, src.indexOf('m1'))?.params, ['ID/m1']);
    expect(inlineTokenAt(src, src.indexOf('粗')), isNull);
    expect(inlineTokenAt(src, 0), isNull);
    // 未闭合的公式按到行尾的内容实时预览。
    const open = '[E##\\frac{a}{b}\n下一行';
    final typing = inlineTokenAt(open, 8)!;
    expect((typing.body, typing.closed), (r'\frac{a}{b}', false));
    expect(inlineTokenAt(open, open.length), isNull);
    // 嵌套中括号与转义的语法头。
    expect(inlineTokenAt(r'[E##\sqrt[3]{x}]', 6)?.body, r'\sqrt[3]{x}');
    expect(inlineTokenAt(r'\[E##x]', 5), isNull);
  });

  test('导入切分与编码：BOM/UTF-16 解码、纯文本转义、防误切与大批量线性切分', () {
    // 公式换行和方括号不会变成卡片分隔
    const text =
        '[E##\\begin{aligned}\na[2]+b\\\\\n===CARD===\n\\end{aligned}]\n===CARD===\n下一张';
    final formulaSplit = splitImport(text, delimiter: '===CARD===');
    expect(formulaSplit.length, 2);
    expect(formulaSplit.first, contains('===CARD==='));
    expect(parser.parse(formulaSplit.first).nodes.single.kind, 'E');

    // 空行保留，答案线不能作为卡片分隔
    expect(splitImport('题目\n\n---\n答案').length, 1);
    expect(() => splitImport('题目', delimiter: '---'), throwsFormatException);

    // 支持 UTF-8 BOM 与 UTF-16 双字节编码
    expect(
      decodeImportBytes(
        Uint8List.fromList([239, 187, 191, ...utf8.encode('知识')]),
      ),
      '知识',
    );
    final units = '知识'.codeUnits;
    expect(
      decodeImportBytes(
        Uint8List.fromList([
          255,
          254,
          for (final unit in units) ...[unit & 255, unit >> 8],
        ]),
      ),
      '知识',
    );
    expect(
      decodeImportBytes(
        Uint8List.fromList([
          254,
          255,
          for (final unit in units) ...[unit >> 8, unit & 255],
        ]),
      ),
      '知识',
    );

    // 纯文本分题答并转义语法
    final plain = splitImport(
      '[问题]答案：[答案]',
      plain: true,
      answerDelimiter: '答案：',
    );
    expect(plain.single, '\\[问题\\]\n---\n\\[答案\\]');

    // splitImport 线性切分大量含嵌套语法卡片
    final cards = [
      for (var i = 0; i < 400; i++)
        '[P#H1#标题 $i]\n[E##a[$i]+b]\n---\n[T#B#答案 $i]',
    ];
    final joined = cards.join('\n===SPLIT===\n');
    expect(splitImport(joined, delimiter: '===SPLIT==='), cards);
  });

  test('公式与多格式语法兼容：Anki/Markdown/Obsidian 公式及 MathJax/mhchem 归一化', () {
    final parsed = parser.parse(
      r'已知 \(x \in [0, 1)\) 与 [$]y^2[/$]，有'
      '\n'
      r'\[\begin{align*} a &= 1 \\ b &= 2 \end{align*}\]'
      '\n'
      r'[$$]E=mc^2[/$$]'
      '\n'
      r'[latex]\int_0^1 x\,dx[/latex]'
      '\n'
      r'挖空：[F#1#\(\frac{a}{b}\)]',
    );
    expect(parsed.issues, isEmpty);
    final formulas = parsed.nodes.where((n) => n.kind == 'E').toList();
    expect(formulas.length, 5);
    expect(formulas[0].params, ['inline']);
    expect(formulas[0].text, r'x \in [0, 1)');
    expect(formulas[1].params, ['inline']);
    expect(formulas[1].text, 'y^2');
    expect(formulas[2].params, isEmpty);
    expect(formulas[2].text, contains(r'\begin{align*}'));
    expect(formulas[3].params, isEmpty);
    expect(formulas[3].text, 'E=mc^2');
    expect(formulas[4].params, isEmpty);
    expect(formulas[4].text, r'\int_0^1 x\,dx');
    final cloze = parsed.nodes.firstWhere((n) => n.kind == 'F');
    expect(cloze.children.single.kind, 'E');
    expect(cloze.children.single.params, ['inline']);
    expect(cloze.children.single.text, r'\frac{a}{b}');

    // 写卡悬浮预览同步支持 Anki 语法与未闭合行内公式
    final inlinePreview = inlineTokenAt(r'前文 \(a^2+b^2\) 后文', 7)!;
    expect(
      (inlinePreview.tag, inlinePreview.body, inlinePreview.closed),
      ('E', 'a^2+b^2', true),
    );
    expect(inlinePreview.params, ['inline']);
    final openAnki = inlineTokenAt(r'前文 \(\frac{1}{2}', 9)!;
    expect((openAnki.body, openAnki.closed), (r'\frac{1}{2}', false));

    // 多行 Anki 块级公式内部不被卡片分隔行误切
    const multi = '\\[\na=1\n===CARD===\nb=2\n\\]\n===CARD===\n下一张';
    expect(splitImport(multi, delimiter: '===CARD===').length, 2);
    // 2. normalizeAnkiTex 兼容 MathJax 环境、mhchem 化学式、裸中文与内嵌挖空
    expect(
      normalizeAnkiTex(
        r'\begin{align*} a &= 1 \nonumber \\ b &= 2 \end{align*}',
      ),
      r'\begin{aligned} a &= 1  \\ b &= 2 \end{aligned}',
    );
    expect(
      normalizeAnkiTex(r'\begin{gather} x=1 \\ y=2 \end{gather}'),
      r'\begin{array}{c} x=1 \\ y=2 \end{array}',
    );
    expect(
      normalizeAnkiTex(
        r'\begin{equation*} E = mc^2 \label{e1} \end{equation*}',
      ),
      'E = mc^2',
    );
    final chem = normalizeAnkiTex(r'\ce{2H2 + O2 ->[\Delta] 2H2O}');
    expect(chem, contains(r'\xrightarrow{\Delta}'));
    expect(chem, contains(r'\mathrm{H}_{2}\mathrm{O}'));
    expect(
      normalizeAnkiTex(r'\ce{CO2 + H2O <-> H2CO3}'),
      contains(r'\rightleftharpoons'),
    );
    expect(normalizeAnkiTex(r'\ce{Fe^2+}'), contains('^{2+}'));
    expect(
      normalizeAnkiTex(r'速度 = \frac{路程}{时间}'),
      r'\text{速度} = \frac{\text{路程}}{\text{时间}}',
    );
    expect(normalizeAnkiTex(r'\text{已有中文} + x'), r'\text{已有中文} + x');

    const clozeTex = r'E = [F#1#mc^2]';
    expect(formulaClozeGroups(clozeTex), ['1']);
    expect(
      resolveFormulaCloze(clozeTex, revealed: false, openedGroups: const {}),
      contains(r'\boxed{\text{··· 1}}'),
    );
    expect(
      resolveFormulaCloze(clozeTex, revealed: true, openedGroups: const {}),
      'E = mc^2',
    );

    // 兼容 \bm、\mathbbm、subequations、Unicode 数学符号/希腊字母与 Anki 风格公式挖空
    expect(
      normalizeAnkiTex(
        r'\begin{subequations}\bm{x} + \mathbbm{1}\end{subequations}',
      ),
      r'\boldsymbol{x} + \mathbb{1}',
    );
    expect(
      normalizeAnkiTex('α + β ≤ γ × √2 + √{x+1}'),
      r'\alpha + \beta \le \gamma \times \sqrt{2} + \sqrt{x+1}',
    );
    const ankiClozeTex = r'E = {{c1::mc^2::质能}}';
    expect(formulaClozeGroups(ankiClozeTex), ['1']);
    expect(
      resolveFormulaCloze(
        ankiClozeTex,
        revealed: false,
        openedGroups: const {},
      ),
      contains('··· 1 · 质能'),
    );
    expect(
      resolveFormulaCloze(ankiClozeTex, revealed: true, openedGroups: const {}),
      'E = mc^2',
    );
    // 3. 全面兼容卡片标签、Anki 与 Markdown/Obsidian 语法及误转义公式
    // 1. 兼容已导入卡片中被误转义的方括号公式 \[E##...\]，同时保留教程示例与单边转义
    const legacyCard =
        r'[T#B#(1)] 平均误差 ME = \[E##ME=\frac{1}{n}\sum_{i=1}^{n}(Y_i-F_i)\]，由于误差正负抵消。'
        '\n'
        r'公式写成 \[E##a^2+b^2=c^2\]，单边转义 \[E##x]。';
    final legacyParsed = parser.parse(legacyCard);
    expect(legacyParsed.issues, isEmpty);
    final legacyFormulas = legacyParsed.nodes
        .where((n) => n.kind == 'E')
        .toList();
    expect(legacyFormulas.length, 1);
    expect(legacyFormulas.single.params, ['inline']);
    expect(
      legacyFormulas.single.text,
      r'ME=\frac{1}{n}\sum_{i=1}^{n}(Y_i-F_i)',
    );
    expect(legacyParsed.plainText, contains('公式写成 [E##a^2+b^2=c^2]'));
    expect(legacyParsed.plainText, contains('单边转义 [E##x]'));

    // 2. 方括号公式 [E##...] 行内与独占一行自动区分
    final bracketInline = parser.parse(r'平均误差 [E##x+y]，说明');
    expect(bracketInline.nodes.firstWhere((n) => n.kind == 'E').params, [
      'inline',
    ]);
    final bracketBlock = parser.parse('题目\n[E##a^2+b^2=c^2]\n说明');
    expect(bracketBlock.nodes.firstWhere((n) => n.kind == 'E').params, isEmpty);

    // 3. Markdown / Obsidian $...$、$$...$$ 与 <anki-mathjax>，且不误判货币金额
    final md = parser.parse(
      r'价格是 $50 和 $100（或 $5+$10、\$99），而行内公式 $a^2+b^2=c^2$、'
      r'<anki-mathjax>x_1</anki-mathjax> 与块级：'
      '\n'
      r'$$\sum_{i=1}^n x_i$$'
      '\n'
      r'<anki-mathjax block="true">y = kx + b</anki-mathjax>',
    );
    expect(md.issues, isEmpty);
    final mdFormulas = md.nodes.where((n) => n.kind == 'E').toList();
    expect(mdFormulas.map((e) => e.text).toList(), [
      'a^2+b^2=c^2',
      'x_1',
      r'\sum_{i=1}^n x_i',
      'y = kx + b',
    ]);
    expect(mdFormulas.map((e) => e.params.contains('inline')).toList(), [
      true,
      true,
      false,
      false,
    ]);
    expect(md.plainText, contains(r'价格是 $50 和 $100（或 $5+$10、$99）'));

    // 4. 原生 Anki 挖空 {{c1::...}}、提示与无编号 [F##...]，以及 [T#...] 嵌套子标签
    final rich = parser.parse(
      r'[T#B#重点 $x^2$ 与 {{c2::\(\frac{a}{b}\)::分数}}] 以及 [F##无编号]',
    );
    expect(rich.issues, isEmpty);
    final styled = rich.nodes.first;
    expect(styled.kind, 'T');
    expect(styled.children.map((c) => c.kind), ['text', 'E', 'text', 'F']);
    final ankiCloze = styled.children.last;
    expect(ankiCloze.params, ['2', 'hint/分数']);
    expect(ankiCloze.children.single.kind, 'E');
    final anonymousCloze = rich.nodes.last;
    expect(anonymousCloze.kind, 'F');
    expect(anonymousCloze.params, ['1']);

    // 5. 悬浮预览与多卡切分兼容 $...$ / $$...$$ / {{c1::...}}
    expect(inlineTokenAt(r'公式 $x^2+1$ 结束', 6)?.body, 'x^2+1');
    expect(inlineTokenAt(r'输入 $\frac{1}{2}', 8)?.closed, isFalse);
    expect(inlineTokenAt(r'$$a+b$$', 4)?.body, 'a+b');
    const splitDollar = '\$\$\na=1\n===CARD===\nb=2\n\$\$\n===CARD===\n下一张';
    expect(splitImport(splitDollar, delimiter: '===CARD===').length, 2);
  });

  test('富文本块与交互题型：围栏代码、表格、拼写题 Diff 与选项匹配题', () {
    // 1. 围栏代码块（支持反引号与波浪线，还原旧式转义括号，且 splitImport 不在代码块内误切分）
    const codeCard =
        '二分查找模板：\n```dart\nfinal arr = \\[1, 2, 3\\];\n===CARD===\n```\n---\n时间复杂度 O(log n)';
    expect(splitImport(codeCard, delimiter: '===CARD===').length, 1);
    final parsedCode = parser.parse(codeCard);
    expect(parsedCode.issues, isEmpty);
    final codeNode = parsedCode.nodes.firstWhere((n) => n.kind == 'Code');
    expect(codeNode.params, ['dart']);
    expect(codeNode.text, 'final arr = [1, 2, 3];\n===CARD===');

    // 2. 轻量 Markdown 表格（解析对齐方式与单元格内行内语法/公式）
    const tableCard = '''
| 算法 | 复杂度 | 稳定性 |
| :--- | :---: | ---: |
| [T#B#归并] | \$O(n \\log n)\$ | 稳定 |
| 快排 | \$O(n^2)\$ | 不稳定 |
''';
    final parsedTable = parser.parse(tableCard);
    expect(parsedTable.issues, isEmpty);
    final table = parsedTable.nodes.firstWhere((n) => n.kind == 'Table').table!;
    expect(table.alignments, [
      TableAlignment.left,
      TableAlignment.center,
      TableAlignment.right,
    ]);
    expect(table.headers.length, 3);
    expect(table.rows.length, 2);
    expect(table.rows[0][0].single.kind, 'T');
    expect(table.rows[0][1].single.kind, 'E');
    expect(parsedTable.plainText, contains('归并'));

    // 3. 拼写输入题：默认忽略大小写、多等价答案、提示与大小写敏感模式、字符级 LCS Diff
    final typeParsed = parser.parse(
      '默写单词：[Type#hint/意为“无处不在”#ubiquitous|omnipresent]\n'
      '区分大小写：[Type#case#NaCl]\n---\n解析',
    );
    expect(typeParsed.issues, isEmpty);
    final types = typeParsed.questionTypes.toList();
    expect(types.length, 2);

    final wordQ = types[0].typeQuestion!;
    expect(wordQ.hint, '意为“无处不在”');
    expect(wordQ.caseSensitive, isFalse);
    expect(wordQ.evaluate('  UBIQUITOUS ').exactMatch, isTrue);
    expect(wordQ.evaluate('omnipresent').exactMatch, isTrue);

    final diff = wordQ.evaluate('ubiqutous'); // 漏了 i
    expect(diff.exactMatch, isFalse);
    expect(diff.expected, 'ubiquitous');
    expect(diff.similarity, closeTo(0.9, 1e-6));
    expect(
      diff.segments.any((s) => s.kind == TypeDiffKind.insert && s.text == 'i'),
      isTrue,
    );

    final extraDiff = wordQ.evaluate('ubiquitoux'); // 错写 x、漏写 s
    expect(
      extraDiff.segments.any(
        (s) => s.kind == TypeDiffKind.delete && s.text == 'x',
      ),
      isTrue,
    );
    expect(
      extraDiff.segments.any(
        (s) => s.kind == TypeDiffKind.insert && s.text == 's',
      ),
      isTrue,
    );

    final caseQ = types[1].typeQuestion!;
    expect(caseQ.caseSensitive, isTrue);
    expect(caseQ.evaluate('nacl').exactMatch, isFalse);
    expect(caseQ.evaluate('NaCl').exactMatch, isTrue);
    // 4. 选项匹配题 [Match#...] 解析、嵌套行内语法与评分建议
    final parsed = parser.parse(
      '将数学家与贡献对应：\n'
      '[Match#fixed#\n'
      '[T#B#欧拉] => 欧拉公式 \\(e^{i\\pi}+1=0\\)\n'
      '高斯 => 正态分布\n'
      '黎曼 => 黎曼猜想 \\[数论\\]\n'
      ']\n---\n解析',
    );
    expect(parsed.issues, isEmpty);
    final matchNode = parsed.questionMatches.single;
    final question = matchNode.matchQuestion!;
    expect(question.fixed, isTrue);
    expect(question.pairs.length, 3);
    expect(question.pairs[0].leftText, '欧拉');
    expect(question.pairs[2].rightText, '黎曼猜想 [数论]');
    expect(parsed.plainText, contains('欧拉 =>'));

    // 全对 / 部分对 / 全错
    expect(question.evaluate({0: 0, 1: 1, 2: 2}).outcome, MatchOutcome.correct);
    final partial = question.evaluate({0: 0, 1: 2, 2: 2});
    expect(partial.correctCount, 2);
    expect(partial.outcome, MatchOutcome.partial);
    expect(
      question.evaluate({0: 1, 1: 2, 2: 0}).outcome,
      MatchOutcome.incorrect,
    );

    // 少于两组或缺少箭头保留原文并报错
    final tooFew = parser.parse('[Match##\n甲 => 乙\n]');
    expect(tooFew.issues, isNotEmpty);
    expect(tooFew.questionMatches, isEmpty);
    final badLine = parser.parse('[Match##\n甲 => 乙\n丙丁\n]');
    expect(badLine.issues, isNotEmpty);
    expect(badLine.questionMatches, isEmpty);

    // 答案线之后的匹配题不计入题面 questionMatches
    expect(
      parser.parse('题干\n---\n[Match##\nA => 1\nB => 2\n]').questionMatches,
      isEmpty,
    );
  });

  test('CardDocument 双向解析全部图形块、跳过代码块内 --- 并零损保留未改语法', () {
    const complexSource =
        '[P#H1#二次函数专题]\n\n'
        '记住[F#1#求根公式]与[T#B#判别式]。\n\n'
        '[E##x = \\frac{-b \\pm \\sqrt{b^2-4ac}}{2a}]\n\n'
        '[Type#hint/英文拼写,case#Quadratic|Parabola]\n\n'
        '| 判别式 | 实根数 |\n'
        '| :--- | :---: |\n'
        '| Δ > 0 | 2 |\n'
        '| Δ = 0 | 1 |\n\n'
        '[Match#fixed#\n'
        '开口向上 => a > 0\n'
        '开口向下 => a < 0\n'
        ']\n\n'
        '```dart\n'
        '// 代码里的 --- 不能误切答案线\n'
        '---\n'
        'print("ok");\n'
        '```\n'
        '---\n'
        '> 背面解析引用\n\n'
        '[Speak#lang/en-US,rate/1.2#Quadratic formula]';

    final doc = CardDocument.parse(complexSource);
    expect(doc.hasBack, isTrue);
    expect(doc.front.map((b) => b.kind).toList(), [
      CardBlockKind.heading,
      CardBlockKind.paragraph,
      CardBlockKind.formula,
      CardBlockKind.type,
      CardBlockKind.table,
      CardBlockKind.match,
      CardBlockKind.code,
    ]);
    expect(doc.back.map((b) => b.kind).toList(), [
      CardBlockKind.quote,
      CardBlockKind.speak,
    ]);
    expect(doc.front[3].typeAnswers, ['Quadratic', 'Parabola']);
    expect(doc.front[3].typeHint, '英文拼写');
    expect(doc.front[3].typeCaseSensitive, isTrue);
    expect(doc.front[4].tableHeaders, ['判别式', '实根数']);
    expect(doc.front[4].tableAlignments, [
      TableAlignment.left,
      TableAlignment.center,
    ]);
    expect(doc.front[4].tableRows.length, 2);
    expect(doc.front[5].matchFixed, isTrue);
    expect(doc.front[5].matchPairs.length, 2);
    expect(doc.front[6].codeBody, contains('---'));
    expect(doc.nextClozeGroup(), 2);

    // 未修改块往返序列化保留原文且无语法错误
    final roundTripped = doc.toSource();
    expect(parser.parse(roundTripped).issues, isEmpty);
    expect(roundTripped, contains('[Type#hint/英文拼写,case#Quadratic|Parabola]'));
    expect(
      roundTripped,
      contains('[Speak#lang/en-US,rate/1.2#Quadratic formula]'),
    );

    // 修改单个拼写块与表格块后，仅重序列化修改块且能被 CardSyntaxParser 正常解析
    final editedFront = [...doc.front];
    editedFront[3] = CardBlock.type(
      id: doc.front[3].id,
      answers: const ['Formula', 'Rule'],
      hint: '输入英文',
      caseSensitive: false,
    );
    editedFront[4] = CardBlock.table(
      id: doc.front[4].id,
      headers: const ['条件', '结论'],
      alignments: const [TableAlignment.left, TableAlignment.right],
      rows: const [
        ['Δ < 0', '无实根'],
      ],
    );
    final editedSource = CardDocument(
      front: editedFront,
      back: doc.back,
      hasBack: true,
    ).toSource();
    final reparsed = parser.parse(editedSource);
    expect(reparsed.issues, isEmpty);
    expect(reparsed.questionTypes.single.typeQuestion!.answers, [
      'Formula',
      'Rule',
    ]);
    expect(reparsed.questionTypes.single.typeQuestion!.hint, '输入英文');
    expect(editedSource, contains('| --- | ---: |'));
    expect(editedSource, contains('开口向上 => a > 0'));
  });
}
