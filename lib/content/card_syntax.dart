import 'dart:convert';
import 'dart:typed_data';

import 'image_mask.dart';

class ContentNode {
  const ContentNode(
    this.kind,
    this.text,
    this.offset, {
    this.params = const [],
    this.children = const [],
    this.choice,
    this.matchQuestion,
    this.mask,
    this.table,
    this.typeQuestion,
  });
  final String kind, text;
  final int offset;
  final List<String> params;
  final List<ContentNode> children;
  final ChoiceQuestion? choice;
  final MatchQuestion? matchQuestion;
  final ImageMaskData? mask;
  final TableData? table;
  final TypeQuestion? typeQuestion;
  String? param(String prefix) {
    for (final p in params) {
      if (p.startsWith(prefix)) return p.substring(prefix.length);
    }
    return null;
  }
}

enum TableAlignment { left, center, right }

/// 轻量 Markdown 表格结构；每个单元格支持嵌套行内卡片语法。
class TableData {
  const TableData({
    required this.headers,
    required this.alignments,
    required this.rows,
  });

  final List<List<ContentNode>> headers;
  final List<TableAlignment> alignments;
  final List<List<List<ContentNode>>> rows;
}

enum TypeDiffKind { equal, delete, insert }

typedef TypeDiffSegment = ({TypeDiffKind kind, String text});

class TypeEvaluation {
  const TypeEvaluation({
    required this.input,
    required this.expected,
    required this.exactMatch,
    required this.similarity,
    required this.segments,
  });

  final String input;
  final String expected;
  final bool exactMatch;
  final double similarity;
  final List<TypeDiffSegment> segments;
}

/// 拼写输入题 `[Type#答案]` / `[Type#hint/提示,case#答案1|答案2]`。
class TypeQuestion {
  const TypeQuestion({
    required this.answers,
    this.hint,
    this.caseSensitive = false,
  });

  final List<String> answers;
  final String? hint;
  final bool caseSensitive;

  String get primaryAnswer => answers.isEmpty ? '' : answers.first;

  /// 对用户输入与所有等价标准答案计算字符级 Diff，取最接近的一个作为比对基准。
  TypeEvaluation evaluate(String rawInput) {
    final trimmedInput = rawInput.trim();
    if (answers.isEmpty) {
      return _diffSingle(trimmedInput, '');
    }
    TypeEvaluation? best;
    for (final candidate in answers) {
      final result = _diffSingle(trimmedInput, candidate.trim());
      if (best == null ||
          (result.exactMatch && !best.exactMatch) ||
          result.similarity > best.similarity) {
        best = result;
      }
    }
    return best!;
  }

  TypeEvaluation _diffSingle(String input, String expected) {
    final inChars = [for (final r in input.runes) String.fromCharCode(r)];
    final expChars = [for (final r in expected.runes) String.fromCharCode(r)];
    // 提前归一化大小写，消除 O(m×n) LCS 热循环中的重复 toLowerCase() 分配。
    final inCmp = caseSensitive
        ? inChars
        : [for (final c in inChars) c.toLowerCase()];
    final expCmp = caseSensitive
        ? expChars
        : [for (final c in expChars) c.toLowerCase()];

    final m = inChars.length;
    final n = expChars.length;
    var exact = m == n;
    if (exact) {
      for (var i = 0; i < m; i++) {
        if (inCmp[i] != expCmp[i]) {
          exact = false;
          break;
        }
      }
    }
    if (exact) {
      return TypeEvaluation(
        input: input,
        expected: expected,
        exactMatch: true,
        similarity: 1.0,
        segments: [
          if (expected.isNotEmpty) (kind: TypeDiffKind.equal, text: expected),
        ],
      );
    }

    // 字符级 LCS 动态规划，准确标出一致、多写/错写（delete）与漏写（insert）。
    // 超长文本（m * n > 250000）退化为线性前后缀比对，避免 O(m×n) 内存膨胀。
    if (m * n > 250000) {
      var prefix = 0;
      final minLen = m < n ? m : n;
      while (prefix < minLen && inCmp[prefix] == expCmp[prefix]) {
        prefix++;
      }
      var suffix = 0;
      while (suffix < minLen - prefix &&
          inCmp[m - 1 - suffix] == expCmp[n - 1 - suffix]) {
        suffix++;
      }
      final segments = <TypeDiffSegment>[
        if (prefix > 0)
          (kind: TypeDiffKind.equal, text: expChars.sublist(0, prefix).join()),
        if (m - prefix - suffix > 0)
          (
            kind: TypeDiffKind.delete,
            text: inChars.sublist(prefix, m - suffix).join(),
          ),
        if (n - prefix - suffix > 0)
          (
            kind: TypeDiffKind.insert,
            text: expChars.sublist(prefix, n - suffix).join(),
          ),
        if (suffix > 0)
          (kind: TypeDiffKind.equal, text: expChars.sublist(n - suffix).join()),
      ];
      final maxLen = m > n ? m : n;
      return TypeEvaluation(
        input: input,
        expected: expected,
        exactMatch: false,
        similarity: maxLen == 0 ? 1.0 : (prefix + suffix) / maxLen,
        segments: segments,
      );
    }

    final cols = n + 1;
    final dp = Int32List((m + 1) * cols);
    for (var i = m - 1; i >= 0; i--) {
      final row = i * cols;
      final nextRow = (i + 1) * cols;
      final ci = inCmp[i];
      for (var j = n - 1; j >= 0; j--) {
        if (ci == expCmp[j]) {
          dp[row + j] = dp[nextRow + j + 1] + 1;
        } else {
          final down = dp[nextRow + j];
          final right = dp[row + j + 1];
          dp[row + j] = down >= right ? down : right;
        }
      }
    }

    final rawOps = <TypeDiffSegment>[];
    var i = 0;
    var j = 0;
    while (i < m && j < n) {
      if (inCmp[i] == expCmp[j]) {
        rawOps.add((kind: TypeDiffKind.equal, text: expChars[j]));
        i++;
        j++;
      } else if (dp[(i + 1) * cols + j] >= dp[i * cols + j + 1]) {
        rawOps.add((kind: TypeDiffKind.delete, text: inChars[i]));
        i++;
      } else {
        rawOps.add((kind: TypeDiffKind.insert, text: expChars[j]));
        j++;
      }
    }
    while (i < m) {
      rawOps.add((kind: TypeDiffKind.delete, text: inChars[i++]));
    }
    while (j < n) {
      rawOps.add((kind: TypeDiffKind.insert, text: expChars[j++]));
    }

    // 合并相邻同类字符，使用 StringBuffer 线性构建，减少渲染 span 与临时字符串分配。
    final merged = <TypeDiffSegment>[];
    TypeDiffKind? runKind;
    final runBuf = StringBuffer();
    void flushRun() {
      if (runKind != null) {
        merged.add((kind: runKind!, text: runBuf.toString()));
        runBuf.clear();
        runKind = null;
      }
    }

    for (final op in rawOps) {
      if (runKind != op.kind) {
        flushRun();
        runKind = op.kind;
      }
      runBuf.write(op.text);
    }
    flushRun();
    final lcs = dp[0];
    final maxLen = m > n ? m : n;
    final similarity = maxLen == 0 ? 1.0 : lcs / maxLen;
    return TypeEvaluation(
      input: input,
      expected: expected,
      exactMatch: false,
      similarity: similarity,
      segments: merged,
    );
  }
}

enum ChoiceOutcome { correct, partial, incorrect }

class ChoiceOption {
  const ChoiceOption({required this.correct, required this.nodes});
  final bool correct;
  final List<ContentNode> nodes;
  String get text => nodes.map(ParsedContent._plain).join();
}

class ChoiceQuestion {
  const ChoiceQuestion(
    this.options, {
    required this.multi,
    required this.fixed,
  });
  final List<ChoiceOption> options;
  final bool multi, fixed;

  ChoiceOutcome evaluate(Set<int> selected) {
    if (selected.isEmpty ||
        selected.any(
          (i) => i < 0 || i >= options.length || !options[i].correct,
        )) {
      return ChoiceOutcome.incorrect;
    }
    return selected.length == options.where((o) => o.correct).length
        ? ChoiceOutcome.correct
        : ChoiceOutcome.partial;
  }
}

enum MatchOutcome { correct, partial, incorrect }

/// 选项匹配题的单组配对（左侧题项 => 右侧答案项），两侧均支持行内卡片语法。
class MatchPair {
  const MatchPair({required this.leftNodes, required this.rightNodes});
  final List<ContentNode> leftNodes;
  final List<ContentNode> rightNodes;
  String get leftText => leftNodes.map(ParsedContent._plain).join();
  String get rightText => rightNodes.map(ParsedContent._plain).join();
}

class MatchEvaluation {
  const MatchEvaluation({
    required this.correctCount,
    required this.totalCount,
    required this.outcome,
  });
  final int correctCount;
  final int totalCount;
  final MatchOutcome outcome;
}

/// 选项匹配题 `[Match##\n左项 => 右项\n...]`；默认乱序右侧答案，添加 `fixed` 固定顺序。
class MatchQuestion {
  const MatchQuestion(this.pairs, {required this.fixed});
  final List<MatchPair> pairs;
  final bool fixed;

  /// 判断左侧 [leftIndex] 配对右侧 [rightIndex] 是否正确；若存在内容完全一致的右项也视为等价正确。
  bool isPairCorrect(int leftIndex, int rightIndex) {
    if (leftIndex < 0 ||
        leftIndex >= pairs.length ||
        rightIndex < 0 ||
        rightIndex >= pairs.length) {
      return false;
    }
    if (leftIndex == rightIndex) return true;
    return pairs[leftIndex].rightText.trim() ==
        pairs[rightIndex].rightText.trim();
  }

  MatchEvaluation evaluate(Map<int, int> matches) {
    final total = pairs.length;
    var correct = 0;
    for (var i = 0; i < total; i++) {
      final chosen = matches[i];
      if (chosen != null && isPairCorrect(i, chosen)) {
        correct++;
      }
    }
    final MatchOutcome outcome;
    if (correct == total && total > 0) {
      outcome = MatchOutcome.correct;
    } else if (correct > 0 && correct * 2 >= total) {
      outcome = MatchOutcome.partial;
    } else {
      outcome = MatchOutcome.incorrect;
    }
    return MatchEvaluation(
      correctCount: correct,
      totalCount: total,
      outcome: outcome,
    );
  }
}

class ContentIssue {
  const ContentIssue(this.offset, this.message);
  final int offset;
  final String message;
}

class ParsedContent {
  ParsedContent(this.nodes, this.issues);
  final List<ContentNode> nodes;
  final List<ContentIssue> issues;
  Iterable<ContentNode> get questionChoices sync* {
    for (final node in nodes) {
      if (node.kind == 'answer') break;
      if (node.choice != null) yield node;
    }
  }

  Iterable<ContentNode> get questionTypes sync* {
    for (final node in nodes) {
      if (node.kind == 'answer') break;
      if (node.typeQuestion != null) yield node;
    }
  }

  Iterable<ContentNode> get questionMatches sync* {
    for (final node in nodes) {
      if (node.kind == 'answer') break;
      if (node.matchQuestion != null) yield node;
    }
  }

  String? _plainTextCache;
  String? _questionTextCache;
  String? _answerTextCache;

  String get plainText => _plainTextCache ??= nodes.map(_plain).join();

  /// 题面与答案分开的纯文本，用于列表预览。
  String get questionText => _questionTextCache ??= nodes
      .takeWhile((n) => n.kind != 'answer')
      .map(_plain)
      .join();
  String get answerText => _answerTextCache ??= nodes
      .skipWhile((n) => n.kind != 'answer')
      .skip(1)
      .map((n) => n.kind == 'answer' ? ' ' : _plain(n))
      .join();
  static String _plain(ContentNode n) => n.kind == 'answer'
      ? '\n答案\n'
      : n.kind == 'Pic'
      ? '[图片]'
      : n.kind == 'Mask'
      ? '[图片遮挡]'
      : n.kind == 'Audio'
      ? '[音频${n.text.isEmpty ? '' : ' ${n.text}'}]'
      : n.kind == 'Speak'
      ? '[朗读]'
      : n.kind == 'Code'
      ? '${n.text}\n'
      : n.table != null
      ? '${[n.table!.headers.map((cell) => cell.map(_plain).join()).join(' '), for (final row in n.table!.rows) row.map((cell) => cell.map(_plain).join()).join(' ')].join('\n')}\n'
      : n.typeQuestion != null
      ? n.typeQuestion!.primaryAnswer
      : n.kind == 'P' || n.kind == 'Quote'
      ? '${n.children.map(_plain).join()}\n'
      : (n.kind == 'F' || n.kind == 'T') && n.children.isNotEmpty
      ? n.children.map(_plain).join()
      : n.choice != null
      ? '${n.choice!.options.map((o) => '${o.correct ? '*' : '-'} ${o.text}').join('\n')}\n'
      : n.matchQuestion != null
      ? '${n.matchQuestion!.pairs.map((p) => '${p.leftText} => ${p.rightText}').join('\n')}\n'
      : n.text;
}

final _syntaxHeader = RegExp(r'\[([A-Za-z]+)#([^\n#]*)#');
final _mecardHeaderBody = RegExp(r'^[A-Za-z]+#[^\n#]*#');
final _escapedBracketFormulaHeader = RegExp(r'E#([^\n#]*)#');
final _ankiMathOpenTag = RegExp(r'\[(\$\$|\$|latex)\]', caseSensitive: false);
final _ankiMathCloseDollar = RegExp(r'\[/\$\]');
final _ankiMathCloseDoubleDollar = RegExp(r'\[/\$\$\]');
final _ankiMathCloseLatex = RegExp(r'\[/latex\]', caseSensitive: false);
final _ankiMathjaxOpenTag = RegExp(
  r'<anki-mathjax\b([^>]*)>',
  caseSensitive: false,
);
final _ankiMathjaxCloseTag = RegExp(r'</anki-mathjax>', caseSensitive: false);
final _ankiMathjaxBlockAttr = RegExp(
  r'''\bblock\s*=\s*(?:"true"|'true'|true\b)''',
  caseSensitive: false,
);
// 覆盖行内语法、围栏、标题、表格、列表、引用、公式和挖空的起始符。
// 纯文本仍由 flush 解析独占一行的答案分隔符。
final _syntaxMarker = RegExp(r'[\\\[$\x60*~={<>|#+.]|-[ \t]');
final _answerLineRe = RegExp(r'^---$', multiLine: true);
final _wsSplitRe = RegExp(r'\s+');

int _findRegExpStartInSyntax(RegExp pattern, String s, int from) {
  for (final m in pattern.allMatches(s, from)) {
    return m.start;
  }
  return -1;
}

final _ankiClozeHeader = RegExp(r'\{\{c(\d+)::', caseSensitive: false);
final _cjkChar = RegExp(r'[\u3400-\u9FFF\u3000-\u303F\uFF00-\uFFEF]');
final _displayMathSignal = RegExp(r'[\\^_=+<>]');
final _inlineMathSignal = RegExp(r'[\\^_=+\-*/<>()\[\]{}|]');
final _docExampleCue = RegExp(r'(?:写成|写作)\s*$');
final _codeFenceOpen = RegExp(r'^[ \t]{0,3}(`{3,}|~{3,})([^\n]*)');
final _tableSeparatorCell = RegExp(r'^:?-{3,}:?$');
final _mdHeadingLine = RegExp(r'^(#{1,4})[ \t]+(.+?)[ \t]*#*$');
final _mdQuoteLine = RegExp(r'^[ \t]{0,3}>[ \t]?(.*)$');
final _mdUnorderedListLine = RegExp(r'^([ \t]{0,6})([-*+])[ \t]+(.+)$');
final _mdOrderedListLine = RegExp(r'^([ \t]{0,6})(\d+)\.[ \t]+(.+)$');
final _mdDividerLine = RegExp(r'^[ \t]*([-*_])(?:\s*\1){2,}[ \t]*$');

typedef _MdBlockMatch = ({ContentNode node, int end});
typedef _MdInlineMatch = ({ContentNode node, int end});

int _indentLevelOf(String rawIndent) {
  final spaces = rawIndent.replaceAll('\t', '  ').length;
  return (spaces ~/ 2).clamp(0, 4);
}

/// 匹配行首 Markdown 块级结构：标题 `#..####`、引用块 `> `、无序列表 `- / * / +`、有序列表 `1. `。
_MdBlockMatch? _matchMarkdownBlock(
  String source,
  int pos,
  int base,
  List<ContentIssue> issues,
  List<ContentNode> Function(
    String text,
    int base,
    List<ContentIssue> issues, {
    bool allowBlock,
  })
  scan,
) {
  if (pos > 0 && source[pos - 1] != '\n') return null;
  final nl = source.indexOf('\n', pos);
  final lineEnd = nl < 0 ? source.length : nl;
  final line = source.substring(pos, lineEnd);
  final afterLine = nl < 0 ? source.length : nl + 1;

  // 1. 标题：# ~ ####
  final heading = _mdHeadingLine.firstMatch(line);
  if (heading != null) {
    final level = heading[1]!.length;
    final body = heading[2]!.trim();
    if (body.isNotEmpty) {
      final bodyStart = pos + line.indexOf(body);
      return (
        node: ContentNode(
          'P',
          body,
          base + pos,
          params: ['H$level'],
          children: scan(body, base + bodyStart, issues, allowBlock: false),
        ),
        end: afterLine,
      );
    }
  }

  // 2. 连续引用块：> ...
  final firstQuote = _mdQuoteLine.firstMatch(line);
  if (firstQuote != null) {
    final quoteLines = <String>[firstQuote[1]!];
    var cursor = afterLine;
    var end = afterLine;
    while (cursor < source.length) {
      final nextNl = source.indexOf('\n', cursor);
      final nextEnd = nextNl < 0 ? source.length : nextNl;
      final nextLine = source.substring(cursor, nextEnd);
      final m = _mdQuoteLine.firstMatch(nextLine);
      if (m == null) break;
      quoteLines.add(m[1]!);
      end = nextNl < 0 ? source.length : nextNl + 1;
      if (nextNl < 0) break;
      cursor = nextNl + 1;
    }
    final joined = quoteLines.join('\n').trim();
    return (
      node: ContentNode(
        'Quote',
        joined,
        base + pos,
        children: scan(joined, base + pos, issues, allowBlock: false),
      ),
      end: end,
    );
  }

  // 排除分隔线（如 `---`、`***`、`___`）被误判成列表
  if (_mdDividerLine.hasMatch(line)) return null;

  // 3. 无序列表：- / * / + 后接空格
  final ul = _mdUnorderedListLine.firstMatch(line);
  if (ul != null) {
    final indent = _indentLevelOf(ul[1]!);
    final body = ul[3]!;
    final bodyStart = pos + line.length - body.length;
    return (
      node: ContentNode(
        'P',
        body,
        base + pos,
        params: ['L', if (indent > 0) 'I$indent'],
        children: scan(body, base + bodyStart, issues, allowBlock: false),
      ),
      end: afterLine,
    );
  }

  // 4. 有序列表：1. 后接空格
  final ol = _mdOrderedListLine.firstMatch(line);
  if (ol != null) {
    final indent = _indentLevelOf(ol[1]!);
    final number = ol[2]!;
    final body = ol[3]!;
    final bodyStart = pos + line.length - body.length;
    return (
      node: ContentNode(
        'P',
        body,
        base + pos,
        params: ['OL/$number', if (indent > 0) 'I$indent'],
        children: scan(body, base + bodyStart, issues, allowBlock: false),
      ),
      end: afterLine,
    );
  }
  return null;
}

bool _isWordBoundaryChar(String ch) {
  final cu = ch.codeUnitAt(0);
  final asciiWord =
      (cu >= 48 && cu <= 57) ||
      (cu >= 65 && cu <= 90) ||
      (cu >= 97 && cu <= 122) ||
      cu == 95;
  return !asciiWord;
}

/// 匹配行内 Markdown：`code`、`**加粗**`、`*斜体*`、`~~删除线~~`、`==高亮==`、`[文字](https://...)`。
_MdInlineMatch? _matchMarkdownInline(
  String source,
  int pos,
  int base,
  List<ContentIssue> issues,
  List<ContentNode> Function(
    String text,
    int base,
    List<ContentIssue> issues, {
    bool allowBlock,
  })
  scan,
) {
  final ch = source[pos];
  if (!_hasEvenPrecedingBackslashes(source, pos)) return null;

  // 1. 行内代码：`code`（不支持跨行，且避免误匹配围栏 ```）
  if (ch == '`' && (pos + 1 >= source.length || source[pos + 1] != '`')) {
    final nl = source.indexOf('\n', pos + 1);
    final close = source.indexOf('`', pos + 1);
    if (close > pos + 1 && (nl < 0 || close < nl)) {
      final code = source.substring(pos + 1, close);
      if (code.trim().isNotEmpty) {
        return (
          node: ContentNode('T', code, base + pos, params: const ['C']),
          end: close + 1,
        );
      }
    }
    return null;
  }

  // 2. 双字符定界符：**加粗** / ~~删除线~~ / ==高亮==
  if ((ch == '*' || ch == '~' || ch == '=') &&
      pos + 3 < source.length &&
      source[pos + 1] == ch &&
      source[pos + 2] != ch &&
      !_isWhitespaceChar(source[pos + 2])) {
    final delim = '$ch$ch';
    final nl = source.indexOf('\n', pos + 2);
    var search = pos + 2;
    while (search < source.length) {
      final close = source.indexOf(delim, search);
      if (close < 0 || (nl >= 0 && close > nl)) break;
      if (_hasEvenPrecedingBackslashes(source, close) &&
          !_isWhitespaceChar(source[close - 1])) {
        final inner = source.substring(pos + 2, close);
        if (inner.isNotEmpty) {
          final param = switch (ch) {
            '*' => 'B',
            '~' => 'S',
            _ => 'mark',
          };
          final children = scan(
            inner,
            base + pos + 2,
            issues,
            allowBlock: false,
          );
          return (
            node: ContentNode(
              'T',
              children.map(ParsedContent._plain).join(),
              base + pos,
              params: [param],
              children: children,
            ),
            end: close + 2,
          );
        }
      }
      search = close + 1;
    }
    return null;
  }

  // 3. 斜体：*斜体*（避开乘号空格与单词中星号）
  if (ch == '*' &&
      pos + 2 < source.length &&
      source[pos + 1] != '*' &&
      !_isWhitespaceChar(source[pos + 1]) &&
      (pos == 0 || _isWordBoundaryChar(source[pos - 1]))) {
    final nl = source.indexOf('\n', pos + 1);
    var search = pos + 1;
    while (search < source.length) {
      final close = source.indexOf('*', search);
      if (close < 0 || (nl >= 0 && close > nl)) break;
      if (close > pos + 1 &&
          _hasEvenPrecedingBackslashes(source, close) &&
          !_isWhitespaceChar(source[close - 1]) &&
          (close + 1 >= source.length || source[close + 1] != '*') &&
          (close + 1 >= source.length ||
              _isWordBoundaryChar(source[close + 1]))) {
        final inner = source.substring(pos + 1, close);
        if (inner.isNotEmpty) {
          final children = scan(
            inner,
            base + pos + 1,
            issues,
            allowBlock: false,
          );
          return (
            node: ContentNode(
              'T',
              children.map(ParsedContent._plain).join(),
              base + pos,
              params: const ['I'],
              children: children,
            ),
            end: close + 1,
          );
        }
      }
      search = close + 1;
    }
    return null;
  }

  // 4. Markdown 链接：[文字](https://...)
  if (ch == '[' &&
      !source.startsWith('[Type#', pos) &&
      _syntaxHeader.matchAsPrefix(source, pos) == null) {
    final closeBracket = source.indexOf(']', pos + 1);
    final nl = source.indexOf('\n', pos + 1);
    if (closeBracket > pos + 1 &&
        (nl < 0 || closeBracket < nl) &&
        closeBracket + 1 < source.length &&
        source[closeBracket + 1] == '(') {
      final closeParen = source.indexOf(')', closeBracket + 2);
      if (closeParen > closeBracket + 2 && (nl < 0 || closeParen < nl)) {
        final label = source.substring(pos + 1, closeBracket).trim();
        final url = source.substring(closeBracket + 2, closeParen).trim();
        if (label.isNotEmpty &&
            (url.startsWith('http://') || url.startsWith('https://')) &&
            !url.contains(' ')) {
          return (
            node: ContentNode('T', label, base + pos, params: ['link/$url']),
            end: closeParen + 1,
          );
        }
      }
    }
  }
  return null;
}

typedef _FencedCodeMatch = ({String lang, String code, int end});

/// 识别行首的围栏代码块（```` ```lang ... ``` ```` 或 `~~~`）。
_FencedCodeMatch? _matchFencedCode(String source, int pos) {
  if (pos > 0 && source[pos - 1] != '\n') return null;
  final lineEnd = source.indexOf('\n', pos);
  if (lineEnd < 0) return null;
  final firstLine = source.substring(pos, lineEnd);
  final open = _codeFenceOpen.firstMatch(firstLine);
  if (open == null) return null;
  final fence = open[1]!;
  final fenceChar = fence[0];
  final fenceLen = fence.length;
  final info = (open[2] ?? '').trim();
  // 反引号围栏的 info 字符串不能包含反引号（避免误伤行内多反引号代码）。
  if (fenceChar == '`' && info.contains('`')) return null;

  var cursor = lineEnd + 1;
  final bodyLines = <String>[];
  while (cursor <= source.length) {
    final nextNl = source.indexOf('\n', cursor);
    final endOfLine = nextNl < 0 ? source.length : nextNl;
    final line = source.substring(cursor, endOfLine);
    final trimmed = line.trim();
    if (trimmed.length >= fenceLen &&
        trimmed.startsWith(fence) &&
        trimmed.replaceAll(fenceChar, '').isEmpty) {
      final afterFence = nextNl < 0 ? source.length : nextNl + 1;
      return (
        lang: info.split(_wsSplitRe).first,
        code: bodyLines.join('\n'),
        end: afterFence,
      );
    }
    bodyLines.add(line);
    if (nextNl < 0) break;
    cursor = nextNl + 1;
  }
  return null;
}

List<String> _splitTableRow(String line) {
  var work = line.trim();
  if (work.startsWith('|')) work = work.substring(1);
  if (work.endsWith('|') &&
      _hasEvenPrecedingBackslashes(work, work.length - 1)) {
    work = work.substring(0, work.length - 1);
  }
  final cells = <String>[];
  final buf = StringBuffer();
  for (var i = 0; i < work.length; i++) {
    final ch = work[i];
    if (ch == '\\' && i + 1 < work.length && work[i + 1] == '|') {
      buf.write('|');
      i++;
      continue;
    }
    if (ch == '|') {
      cells.add(buf.toString().trim());
      buf.clear();
      continue;
    }
    buf.write(ch);
  }
  cells.add(buf.toString().trim());
  return cells;
}

List<TableAlignment>? _parseTableSeparator(String line) {
  if (!line.contains('|')) return null;
  final cells = _splitTableRow(line);
  if (cells.isEmpty) return null;
  final alignments = <TableAlignment>[];
  for (final raw in cells) {
    final cell = raw.trim();
    if (!_tableSeparatorCell.hasMatch(cell)) return null;
    final left = cell.startsWith(':');
    final right = cell.endsWith(':');
    alignments.add(
      left && right
          ? TableAlignment.center
          : right
          ? TableAlignment.right
          : TableAlignment.left,
    );
  }
  return alignments;
}

typedef _RawTableMatch = ({
  List<String> headers,
  List<TableAlignment> alignments,
  List<List<String>> rows,
  int end,
});

/// 识别行首连续的轻量 Markdown 表格（表头行 + `---` 分隔行 + 数据行）。
_RawTableMatch? _matchMarkdownTable(String source, int pos) {
  if (pos > 0 && source[pos - 1] != '\n') return null;
  final nl1 = source.indexOf('\n', pos);
  if (nl1 < 0) return null;
  final line1 = source.substring(pos, nl1);
  if (!line1.contains('|')) return null;
  final headerCells = _splitTableRow(line1);
  if (headerCells.length < 2 || headerCells.every((c) => c.isEmpty)) {
    return null;
  }

  final line2Start = nl1 + 1;
  if (line2Start >= source.length) return null;
  final nl2 = source.indexOf('\n', line2Start);
  final line2End = nl2 < 0 ? source.length : nl2;
  final line2 = source.substring(line2Start, line2End);
  final alignments = _parseTableSeparator(line2);
  if (alignments == null || alignments.length != headerCells.length) {
    return null;
  }

  final rows = <List<String>>[];
  var cursor = nl2 < 0 ? source.length : nl2 + 1;
  var end = cursor;
  while (cursor < source.length) {
    final nextNl = source.indexOf('\n', cursor);
    final lineEnd = nextNl < 0 ? source.length : nextNl;
    final line = source.substring(cursor, lineEnd);
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed == '---' || !line.contains('|')) {
      break;
    }
    final cells = _splitTableRow(line);
    if (cells.length < headerCells.length) {
      cells.addAll(List.filled(headerCells.length - cells.length, ''));
    } else if (cells.length > headerCells.length) {
      cells.removeRange(headerCells.length, cells.length);
    }
    rows.add(cells);
    end = nextNl < 0 ? source.length : nextNl + 1;
    if (nextNl < 0) break;
    cursor = nextNl + 1;
  }
  return (headers: headerCells, alignments: alignments, rows: rows, end: end);
}

List<String> _splitTypeAnswers(String raw) {
  final answers = <String>[];
  final buf = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    final ch = raw[i];
    if (ch == '\\' && i + 1 < raw.length && raw[i + 1] == '|') {
      buf.write('|');
      i++;
      continue;
    }
    if (ch == '|') {
      final item = buf.toString().trim();
      if (item.isNotEmpty) answers.add(item);
      buf.clear();
      continue;
    }
    buf.write(ch);
  }
  final tail = buf.toString().trim();
  if (tail.isNotEmpty) answers.add(tail);
  return answers;
}

typedef _MathMatch = ({String body, bool inline, int contentStart, int end});

typedef _ClozeMatch = ({
  String group,
  String body,
  String? hint,
  int bodyStart,
  int end,
});

bool _hasEvenPrecedingBackslashes(String source, int index) {
  var count = 0;
  for (var i = index - 1; i >= 0 && source[i] == '\\'; i--) {
    count++;
  }
  return count.isEven;
}

bool _isWhitespaceChar(String ch) =>
    ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r';

bool _isAsciiDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

bool _isStandaloneSpan(String source, int start, int end) {
  final lineStart = source.lastIndexOf('\n', start == 0 ? 0 : start - 1);
  final before = source.substring(lineStart < 0 ? 0 : lineStart + 1, start);
  final lineEnd = source.indexOf('\n', end);
  final after = source.substring(end, lineEnd < 0 ? source.length : lineEnd);
  return before.trim().isEmpty && after.trim().isEmpty;
}

int? _findEscapedDelimiter(String source, int from, String secondChar) {
  var i = from;
  while (i + 1 < source.length) {
    final slash = source.indexOf('\\', i);
    if (slash < 0 || slash + 1 >= source.length) return null;
    if (source[slash + 1] == secondChar &&
        _hasEvenPrecedingBackslashes(source, slash)) {
      return slash;
    }
    i = slash + 1;
  }
  return null;
}

/// 查找被转义的方括号公式 `\[E#...#...\]` 的配对结束 `\]`，支持内部嵌套的 `\[` / `\]` 与 `[` / `]`。
int? _findEscapedClosingBracket(String source, int contentStart) {
  var i = contentStart;
  var depth = 1;
  while (i < source.length) {
    final ch = source[i];
    if (ch == '\\' && i + 1 < source.length) {
      final next = source[i + 1];
      if (next == '[') {
        depth++;
        i += 2;
        continue;
      }
      if (next == ']') {
        depth--;
        if (depth == 0) return i;
        i += 2;
        continue;
      }
      i += 2;
      continue;
    }
    if (ch == '[') {
      depth++;
    } else if (ch == ']' && depth > 1) {
      depth--;
    }
    i++;
  }
  return null;
}

/// 匹配已导入卡片中被误转义的方括号公式 `\[E#...#...\]`，同时避开教程示例（如“公式写成 \[E##...\]”）。
_MathMatch? _matchEscapedBracketFormula(String source, int pos) {
  if (pos + 4 >= source.length ||
      source[pos] != '\\' ||
      source[pos + 1] != '[' ||
      !_hasEvenPrecedingBackslashes(source, pos)) {
    return null;
  }
  final header = _escapedBracketFormulaHeader.matchAsPrefix(source, pos + 2);
  if (header == null) return null;
  final lineStart = source.lastIndexOf('\n', pos == 0 ? 0 : pos - 1);
  final prefix = source.substring(lineStart < 0 ? 0 : lineStart + 1, pos);
  if (_docExampleCue.hasMatch(prefix)) return null;
  final close = _findEscapedClosingBracket(source, header.end);
  if (close == null) return null;
  final rawBody = source
      .substring(header.end, close)
      .replaceAll(r'\[', '[')
      .replaceAll(r'\]', ']');
  if (rawBody.trim().isEmpty) return null;
  final params = header[1]!.isEmpty ? const <String>[] : header[1]!.split(',');
  final end = close + 2;
  final inline = params.contains('inline')
      ? true
      : params.contains('block')
      ? false
      : !rawBody.contains('\n') && !_isStandaloneSpan(source, pos, end);
  return (body: rawBody, inline: inline, contentStart: header.end, end: end);
}

/// 区分 Anki 块级公式 `\[...\]` 与转义的普通中括号（如 `\[1\]`、`\[问题\]`、`区间 \[a,b\]`、`\[T#B#...\]`）。
bool _looksLikeAnkiDisplayMath(String source, int start, int end, String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return false;
  if (_mecardHeaderBody.hasMatch(trimmed)) return false;
  if (_displayMathSignal.hasMatch(trimmed)) return true;
  if (trimmed.contains('\n')) return true;
  if (_cjkChar.hasMatch(trimmed)) return false;
  // 独占一行的非纯数字表达式（例如 `\[f(x)\]`、`\[x\]`）视为块级公式；
  // 行内如 `区间 \[a,b\]` 或 `\[1\]` 保留为字面中括号以兼容既有转义语法。
  if (!_isStandaloneSpan(source, start, end)) return false;
  return !RegExp(r'^\d+(?:\s*,\s*\d+)*$').hasMatch(trimmed);
}

/// 匹配 Markdown / Obsidian / LaTeX 美元符公式：`$$...$$`（块级）与 `$...$`（行内，防货币误判）。
_MathMatch? _matchDollarMath(String source, int pos) {
  if (pos >= source.length ||
      source[pos] != r'$' ||
      !_hasEvenPrecedingBackslashes(source, pos)) {
    return null;
  }
  // 块级公式：$$...$$
  if (pos + 1 < source.length && source[pos + 1] == r'$') {
    var i = pos + 2;
    while (i + 1 < source.length) {
      final at = source.indexOf(r'$$', i);
      if (at < 0) return null;
      if (_hasEvenPrecedingBackslashes(source, at)) {
        final body = source.substring(pos + 2, at);
        if (body.trim().isEmpty) return null;
        return (body: body, inline: false, contentStart: pos + 2, end: at + 2);
      }
      i = at + 2;
    }
    return null;
  }
  // 行内公式：$...$（遵循 Pandoc/Obsidian 规则：开 $ 后、闭 $ 前均不能为空白，不跨行，闭 $ 后不紧跟数字）
  if (pos + 1 >= source.length || _isWhitespaceChar(source[pos + 1])) {
    return null;
  }
  for (var i = pos + 1; i < source.length; i++) {
    final ch = source[i];
    if (ch == '\n' || ch == '\r') return null;
    if (ch == r'$' && _hasEvenPrecedingBackslashes(source, i)) {
      if (i + 1 < source.length && source[i + 1] == r'$') return null;
      if (_isWhitespaceChar(source[i - 1])) return null;
      if (i + 1 < source.length && _isAsciiDigit(source.codeUnitAt(i + 1))) {
        return null;
      }
      final body = source.substring(pos + 1, i);
      if (body.isEmpty) return null;
      // 避免 "$50 off" 这类数字开头且无数学符号的英文短语被误判为公式
      if (_isAsciiDigit(body.codeUnitAt(0)) &&
          body.contains(' ') &&
          !_inlineMathSignal.hasMatch(body)) {
        return null;
      }
      return (body: body, inline: true, contentStart: pos + 1, end: i + 1);
    }
  }
  return null;
}

/// 识别 Anki / Markdown / Obsidian / 兼容公式定界符：
/// `\(...\)`、`\[...\]`、`[$]...[/$]`、`[$$]...[/$$]`、`[latex]...[/latex]`、
/// `$$...$$`、`$...$`、`<anki-mathjax>...</anki-mathjax>` 以及误转义的 `\[E#...#...\]`。
_MathMatch? _matchMath(String source, int pos) {
  if (pos >= source.length) return null;
  final ch = source[pos];
  if (ch == '\\' &&
      pos + 1 < source.length &&
      _hasEvenPrecedingBackslashes(source, pos)) {
    final next = source[pos + 1];
    if (next == '(') {
      final close = _findEscapedDelimiter(source, pos + 2, ')');
      if (close == null) return null;
      return (
        body: source.substring(pos + 2, close),
        inline: true,
        contentStart: pos + 2,
        end: close + 2,
      );
    }
    if (next == '[') {
      final escapedBracket = _matchEscapedBracketFormula(source, pos);
      if (escapedBracket != null) return escapedBracket;
      final close = _findEscapedDelimiter(source, pos + 2, ']');
      if (close == null) return null;
      final body = source.substring(pos + 2, close);
      if (!_looksLikeAnkiDisplayMath(source, pos, close + 2, body)) {
        return null;
      }
      return (body: body, inline: false, contentStart: pos + 2, end: close + 2);
    }
  }
  if (ch == r'$') {
    return _matchDollarMath(source, pos);
  }
  if (ch == '[') {
    final open = _ankiMathOpenTag.matchAsPrefix(source, pos);
    if (open != null) {
      final tag = open[1]!.toLowerCase();
      final closeRe = switch (tag) {
        r'$' => _ankiMathCloseDollar,
        r'$$' => _ankiMathCloseDoubleDollar,
        _ => _ankiMathCloseLatex,
      };
      final close = _findRegExpStartInSyntax(closeRe, source, open.end);
      if (close < 0) return null;
      return (
        body: source.substring(open.end, close),
        inline: tag == r'$',
        contentStart: open.end,
        end: close + tag.length + 3,
      );
    }
  }
  if (ch == '<') {
    final open = _ankiMathjaxOpenTag.matchAsPrefix(source, pos);
    if (open != null) {
      const closeLen = '</anki-mathjax>'.length;
      final close = _findRegExpStartInSyntax(
        _ankiMathjaxCloseTag,
        source,
        open.end,
      );
      if (close < 0) return null;
      final attrs = open[1] ?? '';
      final isBlock = _ankiMathjaxBlockAttr.hasMatch(attrs);
      return (
        body: source.substring(open.end, close),
        inline: !isBlock,
        contentStart: open.end,
        end: close + closeLen,
      );
    }
  }
  return null;
}

/// 识别原生 Anki 挖空语法：`{{c1::答案}}` 与 `{{c1::答案::提示}}`。
_ClozeMatch? _matchAnkiCloze(String source, int pos) {
  if (pos + 6 >= source.length || source[pos] != '{') return null;
  final header = _ankiClozeHeader.matchAsPrefix(source, pos);
  if (header == null) return null;
  var i = header.end;
  var depth = 0;
  int? closeAt;
  while (i < source.length) {
    final ch = source[i];
    if (ch == '\\' && i + 1 < source.length) {
      i += 2;
      continue;
    }
    if (ch == '{') {
      depth++;
      i++;
      continue;
    }
    if (ch == '}') {
      if (depth == 0 && i + 1 < source.length && source[i + 1] == '}') {
        closeAt = i;
        break;
      }
      if (depth > 0) depth--;
      i++;
      continue;
    }
    i++;
  }
  if (closeAt == null) return null;
  var body = source.substring(header.end, closeAt);
  String? hint;
  var braceDepth = 0;
  for (var k = 0; k + 1 < body.length; k++) {
    if (body[k] == '\\') {
      k++;
      continue;
    }
    if (body[k] == '{') {
      braceDepth++;
    } else if (body[k] == '}' && braceDepth > 0) {
      braceDepth--;
    } else if (braceDepth == 0 && body[k] == ':' && body[k + 1] == ':') {
      hint = body.substring(k + 2).trim();
      body = body.substring(0, k);
      break;
    }
  }
  return (
    group: header[1]!,
    body: body,
    hint: hint,
    bodyStart: header.end,
    end: closeAt + 2,
  );
}

int? _findClosingBracket(String source, int contentStart) {
  var end = contentStart;
  var depth = 1;
  while (end < source.length) {
    final ch = source[end];
    if (ch == '\\' &&
        end + 1 < source.length &&
        (source[end + 1] == '[' || source[end + 1] == ']')) {
      end += 2;
      continue;
    }
    if (ch == '[') depth++;
    if (ch == ']') {
      depth--;
      if (depth == 0) return end;
    }
    end++;
  }
  return null;
}

/// Balanced scanning preserves formulas, nested paragraph styles and escaped brackets.
class CardSyntaxParser {
  static const _maxCacheEntries = 256;
  static const _maxCachedSourceLength = 32768;
  static final _parseCache = <String, ParsedContent>{};

  /// 快速探测文本是否可能包含任意卡片/Markdown/公式/答案线标记，供批量体检跳过纯文本卡。
  bool mayContainSyntax(String source) =>
      _syntaxMarker.hasMatch(source) || _answerLineRe.hasMatch(source);

  /// 探测文本是否包含富文本/公式/挖空等语法标记（不含答案分隔线 `---`），
  /// 供牌组列表单行预览对纯文本问答卡走零 AST 极速通道。
  bool hasRichSyntax(String source) => _syntaxMarker.hasMatch(source);

  bool isPlainText(String source) =>
      (!_syntaxMarker.hasMatch(source) && !_answerLineRe.hasMatch(source)) ||
      parse(source).nodes.every((node) => node.kind == 'text');

  ParsedContent parse(String source) {
    final cached = _parseCache.remove(source);
    if (cached != null) {
      _parseCache[source] = cached;
      return cached;
    }
    final issues = <ContentIssue>[];
    final normalized = source.contains('\r')
        ? source.replaceAll('\r\n', '\n').replaceAll('\r', '\n')
        : source;
    final parsed = ParsedContent(_scan(normalized, 0, issues), issues);
    if (source.length <= _maxCachedSourceLength) {
      _parseCache[source] = parsed;
      if (_parseCache.length > _maxCacheEntries) {
        _parseCache.remove(_parseCache.keys.first);
      }
    }
    return parsed;
  }

  static const _maxScanDepth = 64;

  List<ContentNode> _scan(
    String source,
    int base,
    List<ContentIssue> issues, {
    bool allowBlock = true,
    int depth = 0,
  }) {
    if (depth >= _maxScanDepth) {
      return source.isEmpty
          ? const []
          : [ContentNode('text', _unescape(source), base)];
    }
    List<ContentNode> childScan(
      String text,
      int b,
      List<ContentIssue> iss, {
      bool allowBlock = false,
    }) => _scan(text, b, iss, allowBlock: allowBlock, depth: depth + 1);
    final nodes = <ContentNode>[];
    var pos = 0;
    var start = 0;
    void flush(int end) {
      if (end <= start) return;
      final raw = source.substring(start, end);
      var previous = 0;
      for (final match in _answerLineRe.allMatches(raw)) {
        if (match.start > previous) {
          nodes.add(
            ContentNode(
              'text',
              _unescape(raw.substring(previous, match.start)),
              base + start + previous,
            ),
          );
        }
        nodes.add(ContentNode('answer', '', base + start + match.start));
        previous = match.end;
      }
      if (previous < raw.length) {
        nodes.add(
          ContentNode(
            'text',
            _unescape(raw.substring(previous)),
            base + start + previous,
          ),
        );
      }
    }

    if (!_syntaxMarker.hasMatch(source)) {
      flush(source.length);
      return nodes;
    }

    final len = source.length;
    while (pos < len) {
      if (allowBlock && (pos == 0 || source.codeUnitAt(pos - 1) == 0x0a)) {
        final fenced = _matchFencedCode(source, pos);
        if (fenced != null) {
          flush(pos);
          nodes.add(
            ContentNode(
              'Code',
              _unescape(fenced.code),
              base + pos,
              params: fenced.lang.isEmpty ? const [] : [fenced.lang],
            ),
          );
          pos = fenced.end;
          start = pos;
          continue;
        }
        final table = _matchMarkdownTable(source, pos);
        if (table != null) {
          flush(pos);
          final parsedHeaders = [
            for (final cell in table.headers)
              _scan(
                cell,
                base + pos,
                issues,
                allowBlock: false,
                depth: depth + 1,
              ),
          ];
          final parsedRows = [
            for (final row in table.rows)
              [
                for (final cell in row)
                  _scan(
                    cell,
                    base + pos,
                    issues,
                    allowBlock: false,
                    depth: depth + 1,
                  ),
              ],
          ];
          nodes.add(
            ContentNode(
              'Table',
              source.substring(pos, table.end),
              base + pos,
              table: TableData(
                headers: parsedHeaders,
                alignments: table.alignments,
                rows: parsedRows,
              ),
            ),
          );
          pos = table.end;
          start = pos;
          continue;
        }
        final mdBlock = _matchMarkdownBlock(
          source,
          pos,
          base,
          issues,
          childScan,
        );
        if (mdBlock != null) {
          flush(pos);
          nodes.add(mdBlock.node);
          pos = mdBlock.end;
          start = pos;
          continue;
        }
      }
      // 整数码元快路径：跳过所有不可能触发语法的普通字符，消除循环内大量单字符 String 分配与函数调用。
      final cu = source.codeUnitAt(pos);
      if (allowBlock && cu == 0x0a) {
        // 遇到换行时必须停在下一行行首，确保外层循环能识别表格、引用、标题、代码块等行首块级语法。
        pos++;
        continue;
      }
      if (cu != 0x5c && // \
          cu != 0x24 && // $
          cu != 0x5b && // [
          cu != 0x3c && // <
          cu != 0x7b && // {
          cu != 0x60 && // `
          cu != 0x2a && // *
          cu != 0x7e && // ~
          cu != 0x3d) {
        // =
        pos++;
        while (pos < len) {
          final c = source.codeUnitAt(pos);
          if (c == 0x5c ||
              c == 0x24 ||
              c == 0x5b ||
              c == 0x3c ||
              c == 0x7b ||
              c == 0x60 ||
              c == 0x2a ||
              c == 0x7e ||
              c == 0x3d) {
            break;
          }
          if (allowBlock && c == 0x0a) {
            pos++;
            break;
          }
          pos++;
        }
        continue;
      }
      if (cu == 0x5c || cu == 0x24 || cu == 0x5b || cu == 0x3c) {
        final matchedMath = _matchMath(source, pos);
        if (matchedMath != null) {
          flush(pos);
          nodes.add(
            ContentNode(
              'E',
              matchedMath.body.trim(),
              base + pos,
              params: matchedMath.inline ? const ['inline'] : const [],
            ),
          );
          pos = matchedMath.end;
          start = pos;
          continue;
        }
      }
      if (cu == 0x7b) {
        final matchedCloze = _matchAnkiCloze(source, pos);
        if (matchedCloze != null) {
          flush(pos);
          final clozeParams = <String>[
            matchedCloze.group,
            if (matchedCloze.hint != null && matchedCloze.hint!.isNotEmpty)
              'hint/${matchedCloze.hint}',
          ];
          nodes.add(
            ContentNode(
              'F',
              _unescape(matchedCloze.body),
              base + pos,
              params: clozeParams,
              children: _scan(
                matchedCloze.body,
                base + matchedCloze.bodyStart,
                issues,
                allowBlock: false,
                depth: depth + 1,
              ),
            ),
          );
          pos = matchedCloze.end;
          start = pos;
          continue;
        }
      }
      if (cu == 0x5c && pos + 1 < len) {
        final next = source.codeUnitAt(pos + 1);
        if (next == 0x5b ||
            next == 0x5d ||
            next == 0x24 ||
            next == 0x2a ||
            next == 0x60 ||
            next == 0x7e) {
          pos += 2;
          continue;
        }
      }
      if (cu == 0x60 || cu == 0x2a || cu == 0x7e || cu == 0x3d || cu == 0x5b) {
        final mdInline = _matchMarkdownInline(
          source,
          pos,
          base,
          issues,
          childScan,
        );
        if (mdInline != null) {
          flush(pos);
          nodes.add(mdInline.node);
          pos = mdInline.end;
          start = pos;
          continue;
        }
      }
      if (cu != 0x5b) {
        pos++;
        continue;
      }
      // 兼容简写 `[Type#答案]` 与带参数写法 `[Type#hint/提示,case#答案1|答案2]`。
      if (source.startsWith('[Type#', pos)) {
        final end = _findClosingBracket(source, pos + 6);
        if (end == null) {
          issues.add(ContentIssue(base + pos, '拼写题缺少结束中括号，已保留原文'));
          pos++;
          continue;
        }
        flush(pos);
        final inner = source.substring(pos + 6, end);
        final hash = inner.indexOf('#');
        final hasParamHash =
            hash >= 0 && !inner.substring(0, hash).contains('\n');
        final params = hasParamHash
            ? (hash == 0
                  ? const <String>[]
                  : inner
                        .substring(0, hash)
                        .split(',')
                        .map((e) => e.trim())
                        .where((e) => e.isNotEmpty)
                        .toList())
            : const <String>[];
        final body = hasParamHash ? inner.substring(hash + 1) : inner;
        final answers = _splitTypeAnswers(_unescape(body));
        if (answers.isEmpty) {
          issues.add(ContentIssue(base + pos, '拼写题缺少标准答案，已保留原文'));
          nodes.add(
            ContentNode(
              'unsupported',
              source.substring(pos, end + 1),
              base + pos,
            ),
          );
        } else {
          String? hint;
          for (final p in params) {
            if (p.startsWith('hint/')) {
              hint = p.substring(5).trim();
              break;
            }
          }
          nodes.add(
            ContentNode(
              'Type',
              answers.first,
              base + pos,
              params: params,
              typeQuestion: TypeQuestion(
                answers: answers,
                hint: hint != null && hint.isNotEmpty ? hint : null,
                caseSensitive: params.contains('case'),
              ),
            ),
          );
        }
        pos = end + 1;
        start = pos;
        continue;
      }
      final header = _syntaxHeader.matchAsPrefix(source, pos);
      if (header == null) {
        pos++;
        continue;
      }
      final contentStart = header.end;
      final end = _findClosingBracket(source, contentStart);
      if (end == null) {
        issues.add(ContentIssue(base + pos, '语法缺少结束中括号，已保留原文'));
        pos++;
        continue;
      }
      flush(pos);
      final tag = header[1]!;
      var params = header[2]!.isEmpty ? <String>[] : header[2]!.split(',');
      final raw = source.substring(contentStart, end);
      if (tag == 'Choice') {
        final choice = _choice(
          raw,
          params,
          base + contentStart,
          issues,
          depth + 1,
        );
        nodes.add(
          ContentNode(
            choice == null ? 'unsupported' : 'Choice',
            choice == null ? source.substring(pos, end + 1) : _unescape(raw),
            base + pos,
            params: params,
            choice: choice,
          ),
        );
      } else if (tag == 'Match') {
        final match = _match(
          raw,
          params,
          base + contentStart,
          issues,
          depth + 1,
        );
        nodes.add(
          ContentNode(
            match == null ? 'unsupported' : 'Match',
            match == null ? source.substring(pos, end + 1) : _unescape(raw),
            base + pos,
            params: params,
            matchQuestion: match,
          ),
        );
      } else if (tag == 'Mask') {
        final parsedMask = ImageMaskData.parse(params: params, body: raw);
        if (parsedMask.data == null) {
          issues.add(
            ContentIssue(base + pos, parsedMask.error ?? '图片遮挡语法异常，已保留原文'),
          );
          nodes.add(
            ContentNode(
              'unsupported',
              source.substring(pos, end + 1),
              base + pos,
            ),
          );
        } else {
          nodes.add(
            ContentNode(
              'Mask',
              raw,
              base + pos,
              params: params,
              mask: parsedMask.data,
            ),
          );
        }
      } else if (!{
        'T',
        'P',
        'F',
        'E',
        'Pic',
        'Audio',
        'Speak',
        'Ref',
        'Card',
      }.contains(tag)) {
        issues.add(ContentIssue(base + pos, '$tag 暂不支持交互，已保留源码'));
        nodes.add(
          ContentNode(
            'unsupported',
            source.substring(pos, end + 1),
            base + pos,
          ),
        );
      } else {
        if (tag == 'F') {
          if (params.isEmpty) {
            params = const ['1'];
          } else if ((int.tryParse(params.first) ?? 0) <= 0) {
            issues.add(ContentIssue(base + pos, '挖空编号应为正整数'));
          }
        } else if (tag == 'E' &&
            !params.contains('inline') &&
            !params.contains('block') &&
            !raw.contains('\n') &&
            !_isStandaloneSpan(source, pos, end + 1)) {
          params = [...params, 'inline'];
        }
        nodes.add(
          ContentNode(
            tag,
            tag == 'E' ? raw : _unescape(raw),
            base + pos,
            params: params,
            children: tag == 'P' || tag == 'F' || tag == 'T'
                ? _scan(
                    raw,
                    base + contentStart,
                    issues,
                    allowBlock: false,
                    depth: depth + 1,
                  )
                : const [],
          ),
        );
      }
      pos = end + 1;
      start = pos;
    }
    flush(source.length);
    return nodes;
  }

  ChoiceQuestion? _choice(
    String raw,
    List<String> params,
    int base,
    List<ContentIssue> issues,
    int depth,
  ) {
    final options = <ChoiceOption>[];
    var offset = 0;
    for (final line in raw.split('\n')) {
      if (line.trim().isNotEmpty) {
        final match = RegExp(r'^\s*([*-])[ \t]+(.+)$').firstMatch(line);
        if (match == null) {
          issues.add(
            ContentIssue(base + offset, '选择题每个选项须以 * 或 - 加空格开头，已保留原文'),
          );
          return null;
        }
        options.add(
          ChoiceOption(
            correct: match[1] == '*',
            nodes: _scan(
              match[2]!,
              base + offset + line.length - match[2]!.length,
              issues,
              allowBlock: false,
              depth: depth,
            ),
          ),
        );
      }
      offset += line.length + 1;
    }
    final correct = options.where((o) => o.correct).length;
    final multi = params.contains('multi');
    if (options.length < 2 || correct == 0 || (!multi && correct != 1)) {
      issues.add(
        ContentIssue(base, '选择题至少需要两个选项和一个正确答案；多个正确答案须添加 multi，已保留原文'),
      );
      return null;
    }
    return ChoiceQuestion(
      options,
      multi: multi,
      fixed: params.contains('fixed'),
    );
  }

  /// 在单行匹配条目中定位顶层 `=>` 分隔符，跳过成对方括号与转义字符，避免公式或内联标签干扰。
  int _findMatchArrow(String line) {
    var bracketDepth = 0;
    for (var i = 0; i < line.length - 1; i++) {
      final ch = line[i];
      if (ch == r'\') {
        i++;
        continue;
      }
      if (ch == '[') {
        bracketDepth++;
        continue;
      }
      if (ch == ']') {
        if (bracketDepth > 0) bracketDepth--;
        continue;
      }
      if (bracketDepth == 0 && ch == '=' && line[i + 1] == '>') {
        return i;
      }
    }
    return -1;
  }

  MatchQuestion? _match(
    String raw,
    List<String> params,
    int base,
    List<ContentIssue> issues,
    int depth,
  ) {
    final pairs = <MatchPair>[];
    var offset = 0;
    for (final line in raw.split('\n')) {
      if (line.trim().isNotEmpty) {
        final arrow = _findMatchArrow(line);
        if (arrow < 0) {
          issues.add(
            ContentIssue(base + offset, '匹配题每行须按「左侧 => 右侧」格式书写，已保留原文'),
          );
          return null;
        }
        final leftRaw = line.substring(0, arrow);
        final rightRaw = line.substring(arrow + 2);
        final leftTrimmed = leftRaw.trim();
        final rightTrimmed = rightRaw.trim();
        if (leftTrimmed.isEmpty || rightTrimmed.isEmpty) {
          issues.add(ContentIssue(base + offset, '匹配题左侧和右侧内容均不能为空，已保留原文'));
          return null;
        }
        final leftLead = leftRaw.length - leftRaw.trimLeft().length;
        final rightLead = rightRaw.length - rightRaw.trimLeft().length;
        pairs.add(
          MatchPair(
            leftNodes: _scan(
              leftTrimmed,
              base + offset + leftLead,
              issues,
              allowBlock: false,
              depth: depth,
            ),
            rightNodes: _scan(
              rightTrimmed,
              base + offset + arrow + 2 + rightLead,
              issues,
              allowBlock: false,
              depth: depth,
            ),
          ),
        );
      }
      offset += line.length + 1;
    }
    if (pairs.length < 2) {
      issues.add(ContentIssue(base, '匹配题至少需要两组配对，已保留原文'));
      return null;
    }
    return MatchQuestion(pairs, fixed: params.contains('fixed'));
  }

  String _unescape(String text) => !text.contains(r'\')
      ? text
      : text
            .replaceAll(r'\[', '[')
            .replaceAll(r'\]', ']')
            .replaceAll(r'\$', r'$')
            .replaceAll(r'\*', '*')
            .replaceAll(r'\`', '`')
            .replaceAll(r'\~', '~');
}

String escapeCardSyntax(String text) =>
    text.replaceAll('[', r'\[').replaceAll(']', r'\]');

/// 光标所在（或刚写完）的公式、图片语法；[end] 为结束中括号之后的位置。
typedef InlineToken = ({
  String tag,
  String body,
  List<String> params,
  int start,
  int end,
  bool closed,
});

final _inlineHeader = RegExp(r'\[(E|Pic|Mask)#([^\n#]*)#');

/// 写卡时给悬浮预览用：光标落在语法内部或紧跟其后时返回该语法。
/// 公式尚未写结束定界符时，按到行尾的内容实时预览。
InlineToken? inlineTokenAt(String source, int cursor) {
  InlineToken? best;
  void consider(InlineToken token) {
    if (cursor <= token.start || cursor > token.end) return;
    if (best == null || token.start >= best!.start) best = token;
  }

  for (final m in _inlineHeader.allMatches(source)) {
    if (m.start > cursor) break;
    if (!_hasEvenPrecedingBackslashes(source, m.start)) continue;
    var end = m.end, depth = 1;
    while (end < source.length) {
      final ch = source[end];
      if (ch == '\\' &&
          end + 1 < source.length &&
          '[]'.contains(source[end + 1])) {
        end += 2;
        continue;
      }
      if (ch == '[') depth++;
      if (ch == ']' && --depth == 0) break;
      end++;
    }
    final closed = depth == 0;
    if (!closed) {
      if (m[1] != 'E') continue;
      final line = source.indexOf('\n', m.end);
      end = line < 0 ? source.length : line;
    }
    final after = closed ? end + 1 : end;
    consider((
      tag: m[1]!,
      body: source.substring(m.end, end),
      params: m[2]!.isEmpty ? const <String>[] : m[2]!.split(','),
      start: m.start,
      end: after,
      closed: closed,
    ));
  }

  // 同时支持 Anki / Markdown / Obsidian / 误转义方括号公式悬浮预览
  var pos = 0;
  while (pos < source.length && pos < cursor) {
    final matched = _matchMath(source, pos);
    if (matched != null) {
      consider((
        tag: 'E',
        body: matched.body,
        params: matched.inline ? const ['inline'] : const <String>[],
        start: pos,
        end: matched.end,
        closed: true,
      ));
      pos = matched.end;
      continue;
    }
    // 未闭合的 Anki 公式按到行尾实时预览
    if (source[pos] == '\\' &&
        pos + 1 < source.length &&
        _hasEvenPrecedingBackslashes(source, pos) &&
        (source[pos + 1] == '(' || source[pos + 1] == '[')) {
      final isInline = source[pos + 1] == '(';
      final bodyStart = pos + 2;
      final line = source.indexOf('\n', bodyStart);
      final end = line < 0 ? source.length : line;
      final body = source.substring(bodyStart, end);
      if (isInline || !_mecardHeaderBody.hasMatch(body.trimLeft())) {
        consider((
          tag: 'E',
          body: body,
          params: isInline ? const ['inline'] : const <String>[],
          start: pos,
          end: end,
          closed: false,
        ));
      }
      pos += 2;
      continue;
    }
    // 未闭合的 $$... / $... 公式按到行尾实时预览
    if (source[pos] == r'$' && _hasEvenPrecedingBackslashes(source, pos)) {
      final isBlock = pos + 1 < source.length && source[pos + 1] == r'$';
      final bodyStart = pos + (isBlock ? 2 : 1);
      final line = source.indexOf('\n', bodyStart);
      final end = line < 0 ? source.length : line;
      if (bodyStart < end &&
          (isBlock || !_isWhitespaceChar(source[bodyStart]))) {
        final body = source.substring(bodyStart, end);
        if (isBlock ||
            !(_isAsciiDigit(body.codeUnitAt(0)) &&
                !_inlineMathSignal.hasMatch(body))) {
          consider((
            tag: 'E',
            body: body,
            params: isBlock ? const <String>[] : const ['inline'],
            start: pos,
            end: end,
            closed: false,
          ));
        }
      }
      pos = bodyStart;
      continue;
    }
    if (source[pos] == '[') {
      final open = _ankiMathOpenTag.matchAsPrefix(source, pos);
      if (open != null) {
        final isInline = open[1] == r'$';
        final line = source.indexOf('\n', open.end);
        final end = line < 0 ? source.length : line;
        consider((
          tag: 'E',
          body: source.substring(open.end, end),
          params: isInline ? const ['inline'] : const <String>[],
          start: pos,
          end: end,
          closed: false,
        ));
        pos = open.end;
        continue;
      }
    }
    pos++;
  }
  return best;
}

/// 外部纯文本中独占一行的 --- 会被当成答案线，导入时改成普通文字；
/// 同时保留已有的标准公式（如 `\(...\)`、`[E##...]`、`$$...$$`），仅转义公式外的普通中括号。
String escapeImportText(String text) =>
    escapeAnswerLines(_escapeOutsideMath(text));

String _escapeOutsideMath(String text) {
  final out = StringBuffer();
  var pos = 0;
  var last = 0;
  while (pos < text.length) {
    final matched = _matchMath(text, pos);
    if (matched != null) {
      out.write(escapeCardSyntax(text.substring(last, pos)));
      out.write(text.substring(pos, matched.end));
      pos = matched.end;
      last = pos;
      continue;
    }
    if (text[pos] == '[') {
      final header = _syntaxHeader.matchAsPrefix(text, pos);
      if (header != null && header[1] == 'E') {
        final end = _findClosingBracket(text, header.end);
        if (end != null) {
          out.write(escapeCardSyntax(text.substring(last, pos)));
          out.write(text.substring(pos, end + 1));
          pos = end + 1;
          last = pos;
          continue;
        }
      }
    }
    pos++;
  }
  out.write(escapeCardSyntax(text.substring(last)));
  return out.toString();
}

String escapeAnswerLines(String text) => text.replaceAllMapped(
  RegExp(r'^(\s*)---(\s*)$', multiLine: true),
  (m) => '${m[1]}- - -${m[2]}',
);

/// 导入得到的一张卡：源码之外还可带标签和章节。
class ImportEntry {
  const ImportEntry(
    this.source, {
    this.tags = const [],
    this.chapter = '',
    this.reviews = const [],
    this.previouslyStudied = false,
    this.sourceCards = 1,
  });
  final String source;
  final List<String> tags;
  final String chapter;
  final List<ImportReview> reviews;
  final bool previouslyStudied;
  final int sourceCards;
}

/// 外部评分与真实作答时间；score 使用 Again/Hard/Good/Easy 的 1..4 编码。
class ImportReview {
  const ImportReview(this.time, this.score);
  final int time, score;
  List<int> toJson() => [time, score];
  factory ImportReview.fromJson(List<dynamic> value) =>
      ImportReview(value[0] as int, value[1] as int);
}

/// 随导入一起写入媒体库的文件；图片和音频使用 ID 引用。
class ImportMedia {
  const ImportMedia(this.id, this.name, this.bytes);
  final String id, name;
  final Uint8List bytes;
}

final _mediaHeader = RegExp(r'\[(Pic|Audio|Mask)#([^\n#]*)#');

String? _mediaParamId(String tag, String param) {
  if (!param.startsWith('ID/')) return null;
  final value = param.substring(3);
  // Pic 和 Audio 按原始 ID 查找，Mask 解析时会去掉 ID 两端的空白。
  final id = tag == 'Mask' ? value.trim() : value;
  return id.isEmpty ? null : id;
}

/// 卡片源码引用的媒体 ID，按出现顺序去重。
List<String> mediaIdsIn(String source) {
  return {
    for (final match in _mediaHeader.allMatches(source))
      for (final param in match[2]!.split(','))
        ?_mediaParamId(match[1]!, param),
  }.toList();
}

String remapMediaIds(String source, Map<String, String> ids) => ids.isEmpty
    ? source
    : source.replaceAllMapped(_mediaHeader, (m) {
        final params = m[2]!.split(',').map((raw) {
          final next = ids[_mediaParamId(m[1]!, raw)];
          return next == null ? raw : 'ID/$next';
        });
        return '[${m[1]}#${params.join(',')}#';
      });
String decodeImportBytes(Uint8List bytes) {
  if (bytes.length >= 2 &&
      ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
          (bytes[0] == 0xfe && bytes[1] == 0xff))) {
    if ((bytes.length - 2).isOdd) throw const FormatException('UTF-16 文件不完整');
    final little = bytes[0] == 0xff;
    return String.fromCharCodes([
      for (var i = 2; i < bytes.length; i += 2)
        little ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1],
    ]);
  }
  final offset =
      bytes.length >= 3 &&
          bytes[0] == 0xef &&
          bytes[1] == 0xbb &&
          bytes[2] == 0xbf
      ? 3
      : 0;
  return utf8.decode(bytes.sublist(offset));
}

List<String> splitImport(
  String input, {
  String delimiter = '',
  String answerDelimiter = '',
  bool plain = false,
}) {
  final source = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (delimiter == '---') throw const FormatException('--- 是答案线，请为卡片选择其他分隔行');
  final ranges = <String>[];
  if (delimiter.isEmpty) {
    ranges.add(source);
  } else {
    // 线性扫描顶层文本：跳过平衡的 [Tag#...#...] 语法块，块内的同名行不作分隔符。
    var segmentStart = 0;
    var pos = 0;
    var atLineStart = true;
    while (pos < source.length) {
      if (atLineStart) {
        final fenced = _matchFencedCode(source, pos);
        if (fenced != null) {
          pos = fenced.end;
          atLineStart = true;
          continue;
        }
      }
      final matchedMath = _matchMath(source, pos);
      if (matchedMath != null) {
        atLineStart = false;
        pos = matchedMath.end;
        continue;
      }
      final matchedCloze = _matchAnkiCloze(source, pos);
      if (matchedCloze != null) {
        atLineStart = false;
        pos = matchedCloze.end;
        continue;
      }
      final ch = source[pos];
      if (ch == '\\' &&
          pos + 1 < source.length &&
          (source[pos + 1] == '[' ||
              source[pos + 1] == ']' ||
              source[pos + 1] == r'$')) {
        atLineStart = false;
        pos += 2;
        continue;
      }
      if (ch == '[') {
        if (source.startsWith('[Type#', pos)) {
          final end = _findClosingBracket(source, pos + 6);
          if (end != null) {
            atLineStart = false;
            pos = end + 1;
            continue;
          }
        }
        final header = _syntaxHeader.matchAsPrefix(source, pos);
        if (header != null) {
          final end = _findClosingBracket(source, header.end);
          if (end != null) {
            atLineStart = false;
            pos = end + 1;
            continue;
          }
        }
      }
      if (atLineStart && source.startsWith(delimiter, pos)) {
        final after = pos + delimiter.length;
        if (after == source.length || source[after] == '\n') {
          ranges.add(source.substring(segmentStart, pos));
          segmentStart = after;
          pos = after;
          atLineStart = false;
          continue;
        }
      }
      atLineStart = ch == '\n';
      pos++;
    }
    ranges.add(source.substring(segmentStart));
  }
  return ranges.where((e) => e.trim().isNotEmpty).map((e) {
    if (!plain) return e.trim();
    if (answerDelimiter.isEmpty) return escapeCardSyntax(e.trim());
    final at = e.indexOf(answerDelimiter);
    return at < 0
        ? escapeCardSyntax(e.trim())
        : '${escapeCardSyntax(e.substring(0, at).trim())}\n---\n${escapeCardSyntax(e.substring(at + answerDelimiter.length).trim())}';
  }).toList();
}
