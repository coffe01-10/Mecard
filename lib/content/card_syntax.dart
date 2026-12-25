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

/// 拼写输入题 `{{type::答案}}` / `{{type,case::答案1|答案2::提示}}`。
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

/// 选项匹配题 `:::match\n左项 => 右项\n:::`；默认乱序右侧答案，添加 `fixed` 固定顺序。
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

/// 预设前景色（用于 `[文字]{red}` / `[文字]{color=blue}`）。
const _namedFgColors = <String, String>{
  'red': '#e53935',
  'orange': '#ef6c00',
  'amber': '#c4842d',
  'yellow': '#f9a825',
  'green': '#2e7d32',
  'teal': '#00796b',
  'blue': '#1565c0',
  'indigo': '#3949ab',
  'purple': '#7b1fa2',
  'pink': '#c2185b',
  'gray': '#607d8b',
  'grey': '#607d8b',
};

/// 预设柔和背景色（用于 `[文字]{bg=yellow}`）。
const _namedBgColors = <String, String>{
  'red': '#ffebee',
  'orange': '#fff3e0',
  'amber': '#fff8e1',
  'yellow': '#fff59d',
  'green': '#e8f5e9',
  'teal': '#e0f2f1',
  'blue': '#e3f2fd',
  'indigo': '#e8eaf6',
  'purple': '#f3e5f5',
  'pink': '#fce4ec',
  'gray': '#eceff1',
  'grey': '#eceff1',
};

final _hexColorRe = RegExp(r'^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$');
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
// 覆盖所有行内与块级卡片语法的潜在触发字符。
final _syntaxMarker = RegExp(r'[\\\[$\x60*~^+=!{<>|#:.-]');
final _answerLineRe = RegExp(r'^---$', multiLine: true);
final _wsSplitRe = RegExp(r'\s+');
final _cjkChar = RegExp(r'[\u3400-\u9FFF\u3000-\u303F\uFF00-\uFFEF]');
final _displayMathSignal = RegExp(r'[\\^_=+<>]');
final _inlineMathSignal = RegExp(r'[\\^_=+\-*/<>()\[\]{}|]');
final _codeFenceOpen = RegExp(r'^[ \t]{0,3}(`{3,}|~{3,})([^\n]*)');
final _containerOpen = RegExp(
  r'^[ \t]{0,3}:::[ \t]*([A-Za-z]+)(?:[ \t]+([^\n]*))?[ \t]*$',
);
final _containerClose = RegExp(r'^[ \t]{0,3}:::[ \t]*$');
final _tableSeparatorCell = RegExp(r'^:?-{3,}:?$');
final _mdHeadingLine = RegExp(r'^(#{1,4})[ \t]+(.+?)[ \t]*#*$');
final _mdQuoteLine = RegExp(r'^[ \t]{0,3}>[ \t]?(.*)$');
final _mdUnorderedListLine = RegExp(r'^([ \t]{0,6})([-*+])[ \t]+(.+)$');
final _mdOrderedListLine = RegExp(r'^([ \t]{0,6})(\d+)\.[ \t]+(.+)$');
final _mdDividerLine = RegExp(r'^[ \t]*([-*_])(?:\s*\1){2,}[ \t]*$');
final _clozeGroupPrefix = RegExp(r'^c(\d+)$', caseSensitive: false);
final _typeHeaderRe = RegExp(
  r'^type(?:[,\s]+([A-Za-z0-9_,-]+))?$',
  caseSensitive: false,
);
final _mediaUriRe = RegExp(
  r'!\[((?:\\.|[^\]\n])*)\]\((media|mask|audio):([^)#\n]+?)(#[^)\n]*)?\)',
);
final _inlineMediaOrMaskRe = RegExp(
  r'!\[((?:\\.|[^\]\n])*)\]\((media|mask):([^)#\n]+?)(?:#([^)\n]*))?\)',
);
final _choiceOptionLineRe = RegExp(
  r'^\s*(?:([*-])\s+\[([xX ])\][ \t]+|([*-])[ \t]+)(.+)$',
);

int _findRegExpStartInSyntax(RegExp pattern, String s, int from) {
  for (final m in pattern.allMatches(s, from)) {
    return m.start;
  }
  return -1;
}

String? _normalizeColorValue(String raw, {required bool background}) {
  final lower = raw.trim().toLowerCase();
  if (lower.isEmpty) return null;
  final hex = _hexColorRe.firstMatch(lower);
  if (hex != null) {
    final digits = hex[1]!;
    if (digits.length == 3) {
      return '#${digits[0]}${digits[0]}${digits[1]}${digits[1]}${digits[2]}${digits[2]}';
    }
    return '#$digits';
  }
  return background ? _namedBgColors[lower] : _namedFgColors[lower];
}

List<String>? _parseColorAttributes(String raw) {
  final tokens = raw
      .trim()
      .split(RegExp(r'[\s,]+'))
      .where((e) => e.isNotEmpty)
      .toList();
  if (tokens.isEmpty) return null;
  String? fg;
  String? bg;
  for (final token in tokens) {
    final eq = token.indexOf('=');
    if (eq > 0) {
      final key = token.substring(0, eq).toLowerCase();
      final val = token.substring(eq + 1);
      if (key == 'bg' || key == 'background') {
        final parsed = _normalizeColorValue(val, background: true);
        if (parsed == null) return null;
        bg = parsed;
      } else if (key == 'color' || key == 'fg') {
        final parsed = _normalizeColorValue(val, background: false);
        if (parsed == null) return null;
        fg = parsed;
      } else {
        return null;
      }
    } else {
      final parsed = _normalizeColorValue(token, background: false);
      if (parsed == null) return null;
      fg = parsed;
    }
  }
  if (fg == null && bg == null) return null;
  return [if (fg != null) 'fg/$fg', if (bg != null) 'bg/$bg'];
}

/// 转义方括号标签文本中的特殊符号，避免破坏 `![label](scheme:...)` 或 `[label](card:...)`。
String escapeBracketLabel(String text) => text
    .replaceAll('\r\n', ' ')
    .replaceAll('\r', ' ')
    .replaceAll('\n', ' ')
    .replaceAll(r'\', r'\\')
    .replaceAll('[', r'\[')
    .replaceAll(']', r'\]');

/// 生成标准图片语法 `![](media:<id>)`（可选 alt）。
String formatImageMarkup(String mediaId, {String alt = ''}) =>
    '![${escapeBracketLabel(alt)}](media:$mediaId)';

/// 生成标准图片遮挡语法 `![](mask:<id>#<rects>)`。
String formatMaskMarkup(String mediaId, String rects, {String alt = ''}) =>
    '![${escapeBracketLabel(alt)}](mask:$mediaId#$rects)';

/// 生成标准音频语法 `![显示名](audio:<id>)`。
String formatAudioMarkup(String mediaId, {String label = ''}) =>
    '![${escapeBracketLabel(label)}](audio:$mediaId)';

/// 生成标准卡片引用语法 `[显示名](card:<id>)`。
String formatCardRefMarkup(String cardId, {String label = ''}) =>
    '[${escapeBracketLabel(label)}](card:$cardId)';

/// 生成标准 TTS 朗读语法 `![文本](tts:<lang>[@<speed>][?voices=...])`。
String formatSpeakMarkup(
  String text, {
  String lang = 'auto',
  double? speed,
  List<String> voices = const [],
}) {
  final cleanLang = lang.trim().isEmpty
      ? 'auto'
      : lang.trim().replaceAll('_', '-');
  final buf = StringBuffer('tts:$cleanLang');
  if (speed != null && speed.isFinite && (speed - 1.0).abs() >= 0.01) {
    final formatted = speed
        .clamp(0.2, 3.0)
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'\.?0+$'), '');
    buf.write('@$formatted');
  }
  if (voices.isNotEmpty) {
    final encoded = voices
        .where((v) => v.trim().isNotEmpty)
        .map(Uri.encodeComponent)
        .join('|');
    if (encoded.isNotEmpty) {
      buf.write('?voices=$encoded');
    }
  }
  return '![${escapeBracketLabel(text.trim())}]($buf)';
}

/// 生成标准分组挖空语法 `{{c<group>::<answer>[::<hint>]}}`。
String formatClozeMarkup(String answer, {int group = 1, String? hint}) {
  final safeGroup = group > 0 ? group : 1;
  final cleanHint = hint?.replaceAll(RegExp(r'[\r\n]'), ' ').trim();
  if (cleanHint != null && cleanHint.isNotEmpty) {
    return '{{c$safeGroup::$answer::$cleanHint}}';
  }
  return '{{c$safeGroup::$answer}}';
}

/// 生成标准拼写题语法 `{{type[,case]::答案1|答案2[::提示]}}`。
String formatTypeMarkup(
  List<String> answers, {
  String hint = '',
  bool caseSensitive = false,
}) {
  final cleaned = [
    for (final a in answers)
      if (a.trim().isNotEmpty)
        a
            .trim()
            .replaceAll('|', r'\|')
            .replaceAll('::', r'\:\:')
            .replaceAll('}}', r'\}\}'),
  ];
  if (cleaned.isEmpty) return '';
  final head = caseSensitive ? 'type,case' : 'type';
  final cleanHint = hint
      .trim()
      .replaceAll('\n', ' ')
      .replaceAll('::', r'\:\:')
      .replaceAll('}}', r'\}\}');
  final body = cleaned.join('|');
  return cleanHint.isEmpty
      ? '{{$head::$body}}'
      : '{{$head::$body::$cleanHint}}';
}

/// 快速判断源码是否可能包含本地媒体引用（图片、遮挡、音频）。
bool mayContainMediaRef(String source) =>
    source.contains('(media:') ||
    source.contains('(mask:') ||
    source.contains('(audio:');

/// 快速判断源码是否可能包含卡片引用。
bool mayContainCardLink(String source) => source.contains('(card:');

typedef _MdBlockMatch = ({ContentNode node, int end});
typedef _MdInlineMatch = ({ContentNode node, int end});

int _indentLevelOf(String rawIndent) {
  final spaces = rawIndent.replaceAll('\t', '  ').length;
  return (spaces ~/ 2).clamp(0, 4);
}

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

bool _isAsciiAlphaNum(int codeUnit) =>
    (codeUnit >= 0x30 && codeUnit <= 0x39) ||
    (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
    (codeUnit >= 0x61 && codeUnit <= 0x7A);

bool _isWordBoundaryChar(String ch) {
  final cu = ch.codeUnitAt(0);
  final asciiWord = _isAsciiAlphaNum(cu) || cu == 95;
  return !asciiWord;
}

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

/// 区分块级公式 `\[...\]` 与转义的普通中括号（如 `\[1\]`、`\[问题\]`、`区间 \[a,b\]`）。
bool _looksLikeDisplayMath(String source, int start, int end, String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return false;
  // 跨多行的 `\[...\]` 必须独立成块且不含容器/代码块/卡片链接，防止单个转义 `\[` 跨行吞掉正文。
  if (trimmed.contains('\n')) {
    if (!_isStandaloneSpan(source, start, end)) return false;
    if (trimmed.contains('\n:::') ||
        trimmed.contains('\n```') ||
        trimmed.contains('](card:') ||
        trimmed.contains('](media:') ||
        trimmed.contains('](mask:') ||
        trimmed.contains('](audio:') ||
        trimmed.contains('](tts:')) {
      return false;
    }
    return true;
  }
  if (trimmed.contains('](') || trimmed.contains('`')) return false;
  if (_displayMathSignal.hasMatch(trimmed)) return true;
  if (_cjkChar.hasMatch(trimmed)) return false;
  if (!_isStandaloneSpan(source, start, end)) return false;
  return !RegExp(r'^\d+(?:\s*,\s*\d+)*$').hasMatch(trimmed);
}

typedef _MathMatch = ({String body, bool inline, int contentStart, int end});

/// 匹配 Markdown / Obsidian / LaTeX 美元符公式：`$$...$$`（块级）与 `$...$`（行内，防货币误判）。
_MathMatch? _matchDollarMath(String source, int pos) {
  if (pos >= source.length ||
      source[pos] != r'$' ||
      !_hasEvenPrecedingBackslashes(source, pos)) {
    return null;
  }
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

/// 识别标准 LaTeX / Markdown / Anki 公式定界符：
/// `$...$`、`$$...$$`、`\(...\)`、`\[...\]`、`[$]...[/$]`、`[$$]...[/$$]`、`[latex]...[/latex]`、`<anki-mathjax>...</anki-mathjax>`。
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
      final close = _findEscapedDelimiter(source, pos + 2, ']');
      if (close == null) return null;
      final body = source.substring(pos + 2, close);
      if (!_looksLikeDisplayMath(source, pos, close + 2, body)) {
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

/// 在双花括号正文中按顶层 `::` 分段（忽略转义 `\::` 与嵌套 `{...}`）。
List<String> _splitDoubleColonParts(String raw) {
  final parts = <String>[];
  var start = 0;
  var braceDepth = 0;
  for (var i = 0; i < raw.length; i++) {
    final ch = raw[i];
    if (ch == '\\' && i + 1 < raw.length) {
      i++;
      continue;
    }
    if (ch == '{') {
      braceDepth++;
      continue;
    }
    if (ch == '}' && braceDepth > 0) {
      braceDepth--;
      continue;
    }
    if (braceDepth == 0 &&
        ch == ':' &&
        i + 1 < raw.length &&
        raw[i + 1] == ':') {
      parts.add(raw.substring(start, i));
      start = i + 2;
      i++;
    }
  }
  parts.add(raw.substring(start));
  return parts;
}

/// 在双花括号表达式内查找配对的 `}}`（允许嵌套单层 `{...}` 与转义，但不可跨越空行）。
int? _findDoubleBraceClose(String source, int bodyStart) {
  var i = bodyStart;
  var depth = 0;
  while (i < source.length) {
    final ch = source[i];
    if (ch == '\\' && i + 1 < source.length) {
      i += 2;
      continue;
    }
    if (ch == '\n' && i + 1 < source.length && source[i + 1] == '\n') {
      return null;
    }
    if (ch == '{') {
      depth++;
      i++;
      continue;
    }
    if (ch == '}') {
      if (depth == 0 && i + 1 < source.length && source[i + 1] == '}') {
        return i;
      }
      if (depth > 0) depth--;
      i++;
      continue;
    }
    i++;
  }
  return null;
}

List<String> _splitTypeAnswers(String raw) {
  final answers = <String>[];
  final buf = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    final ch = raw[i];
    if (ch == '\\' && i + 1 < raw.length) {
      if (raw[i + 1] == '|') {
        buf.write('|');
      } else {
        buf.write(ch);
        buf.write(raw[i + 1]);
      }
      i++;
      continue;
    }
    if (ch == '|') {
      final item = _unescapeText(buf.toString()).trim();
      if (item.isNotEmpty) answers.add(item);
      buf.clear();
      continue;
    }
    buf.write(ch);
  }
  final tail = _unescapeText(buf.toString()).trim();
  if (tail.isNotEmpty) answers.add(tail);
  return answers;
}

/// 匹配双花括号挖空或拼写题：
/// - 拼写题：`{{type::答案1|答案2}}` / `{{type,case::答案::提示}}`
/// - 分组挖空：`{{c1::答案}}` / `{{c1::答案::提示}}`
/// - 快捷挖空：`{{答案}}` / `{{答案::提示}}`（默认第 1 组）
({ContentNode node, int end})? _matchDoubleBrace(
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
  if (pos + 3 >= source.length ||
      source[pos] != '{' ||
      source[pos + 1] != '{' ||
      !_hasEvenPrecedingBackslashes(source, pos)) {
    return null;
  }
  // 跳过三个连续花括号 `{{{` 的第一个
  if (pos + 2 < source.length && source[pos + 2] == '{') return null;

  final bodyStart = pos + 2;
  final closeAt = _findDoubleBraceClose(source, bodyStart);
  if (closeAt == null) {
    // 明确写出 `{{type::` 或 `{{cN::` 却忘记闭合时提示语法异常
    final tail = source.substring(
      bodyStart,
      bodyStart + 16 < source.length ? bodyStart + 16 : source.length,
    );
    if (RegExp(r'^(?:type\b|c\d+::)', caseSensitive: false).hasMatch(tail)) {
      issues.add(ContentIssue(base + pos, '双花括号语法缺少结束 }}，已保留原文'));
    }
    return null;
  }

  final rawInner = source.substring(bodyStart, closeAt);
  if (rawInner.trim().isEmpty) return null;
  final parts = _splitDoubleColonParts(rawInner);

  // 1. 拼写题：{{type[,case]::答案1|答案2[::提示]}}
  if (parts.length >= 2) {
    final typeHead = _typeHeaderRe.firstMatch(parts[0].trim());
    if (typeHead != null) {
      final flagsRaw = typeHead[1] ?? '';
      final flags = flagsRaw.isEmpty
          ? const <String>[]
          : flagsRaw
                .toLowerCase()
                .split(RegExp(r'[,\s]+'))
                .where((e) => e.isNotEmpty)
                .toList();
      final caseSensitive = flags.contains('case');
      final answers = _splitTypeAnswers(parts[1]);
      final hint = parts.length >= 3
          ? _unescapeText(parts.sublist(2).join('::')).trim()
          : '';
      if (answers.isEmpty) {
        issues.add(ContentIssue(base + pos, '拼写题缺少标准答案，已保留原文'));
        return (
          node: ContentNode(
            'unsupported',
            source.substring(pos, closeAt + 2),
            base + pos,
          ),
          end: closeAt + 2,
        );
      }
      final params = <String>[
        if (hint.isNotEmpty) 'hint/$hint',
        if (caseSensitive) 'case',
      ];
      return (
        node: ContentNode(
          'Type',
          answers.first,
          base + pos,
          params: params,
          typeQuestion: TypeQuestion(
            answers: answers,
            hint: hint.isEmpty ? null : hint,
            caseSensitive: caseSensitive,
          ),
        ),
        end: closeAt + 2,
      );
    }
  }

  // 2. 分组挖空：{{cN::答案[::提示]}}
  if (parts.length >= 2) {
    final groupMatch = _clozeGroupPrefix.firstMatch(parts[0].trim());
    if (groupMatch != null) {
      final groupNum = int.tryParse(groupMatch[1]!) ?? 0;
      if (groupNum <= 0) {
        issues.add(ContentIssue(base + pos, '挖空编号应为正整数'));
      }
      final group = groupNum > 0 ? '$groupNum' : '1';
      final body = parts[1];
      if (body.trim().isEmpty) return null;
      final hint = parts.length >= 3
          ? _unescapeText(parts.sublist(2).join('::')).trim()
          : null;
      final contentOffset = bodyStart + parts[0].length + 2;
      final params = <String>[
        group,
        if (hint != null && hint.isNotEmpty) 'hint/$hint',
      ];
      return (
        node: ContentNode(
          'F',
          _unescapeText(body),
          base + pos,
          params: params,
          children: scan(body, base + contentOffset, issues, allowBlock: false),
        ),
        end: closeAt + 2,
      );
    }
  }

  // 3. 极简挖空：{{答案}} 或 {{答案::提示}}（默认第 1 组）
  final body = parts[0];
  if (body.trim().isEmpty) return null;
  final hint = parts.length >= 2
      ? _unescapeText(parts.sublist(1).join('::')).trim()
      : null;
  final params = <String>[
    '1',
    if (hint != null && hint.isNotEmpty) 'hint/$hint',
  ];
  return (
    node: ContentNode(
      'F',
      _unescapeText(body),
      base + pos,
      params: params,
      children: scan(body, base + bodyStart, issues, allowBlock: false),
    ),
    end: closeAt + 2,
  );
}

/// 在单行括号标签内寻找未转义的闭合 `]`。
int? _findLineClosingBracket(String source, int from) {
  var depth = 0;
  for (var i = from; i < source.length; i++) {
    final ch = source[i];
    if (ch == '\n' || ch == '\r') return null;
    if (ch == '\\' && i + 1 < source.length) {
      i++;
      continue;
    }
    if (ch == '[') {
      depth++;
    } else if (ch == ']') {
      if (depth == 0) return i;
      depth--;
    }
  }
  return null;
}

/// 在单行圆括号目标内寻找未转义的闭合 `)`（允许平衡的内部圆括号，如链接 URL）。
int? _findLineClosingParen(String source, int from) {
  var depth = 0;
  for (var i = from; i < source.length; i++) {
    final ch = source[i];
    if (ch == '\n' || ch == '\r') return null;
    if (ch == '\\' && i + 1 < source.length) {
      i++;
      continue;
    }
    if (ch == '(') {
      depth++;
    } else if (ch == ')') {
      if (depth == 0) return i;
      depth--;
    }
  }
  return null;
}

/// 解析 `tts:<lang>[@<speed>][?voices=<v1|v2>]` 参数。
List<String> _parseTtsSpec(String rawSpec) {
  var spec = rawSpec.trim();
  String? voices;
  final queryIdx = spec.indexOf('?');
  if (queryIdx >= 0) {
    final query = spec.substring(queryIdx + 1);
    spec = spec.substring(0, queryIdx).trim();
    for (final part in query.split('&')) {
      if (part.startsWith('voices=')) {
        final rawVoices = part.substring(7).trim();
        if (rawVoices.isNotEmpty) {
          voices = rawVoices
              .split('|')
              .map((v) {
                try {
                  return Uri.decodeComponent(v);
                } catch (_) {
                  return v;
                }
              })
              .join('|');
        }
      }
    }
  }
  String lang = spec;
  String? speed;
  final atIdx = spec.lastIndexOf('@');
  if (atIdx >= 0) {
    final candidateSpeed = spec.substring(atIdx + 1).trim();
    if (double.tryParse(candidateSpeed) != null) {
      lang = spec.substring(0, atIdx).trim();
      speed = candidateSpeed;
    }
  }
  if (lang.isEmpty) lang = 'auto';
  return [
    'lang/$lang',
    if (speed != null && speed.isNotEmpty) 'speed/$speed',
    if (voices != null && voices.isNotEmpty) 'voices/$voices',
  ];
}

/// 匹配资源/媒体语法 `![label](media:|mask:|audio:|tts:...)`。
_MdInlineMatch? _matchMediaSyntax(
  String source,
  int pos,
  int base,
  List<ContentIssue> issues,
) {
  if (pos + 6 >= source.length ||
      source[pos] != '!' ||
      source[pos + 1] != '[' ||
      !_hasEvenPrecedingBackslashes(source, pos)) {
    return null;
  }
  final closeBracket = _findLineClosingBracket(source, pos + 2);
  if (closeBracket == null ||
      closeBracket + 1 >= source.length ||
      source[closeBracket + 1] != '(') {
    return null;
  }
  final closeParen = _findLineClosingParen(source, closeBracket + 2);
  if (closeParen == null) return null;

  final label = _unescapeText(source.substring(pos + 2, closeBracket));
  final target = source.substring(closeBracket + 2, closeParen).trim();
  final colon = target.indexOf(':');
  if (colon <= 0) return null;
  final scheme = target.substring(0, colon).toLowerCase();
  final rest = target.substring(colon + 1);
  final end = closeParen + 1;

  switch (scheme) {
    case 'media':
      final id = rest.trim();
      if (id.isEmpty) {
        issues.add(ContentIssue(base + pos, '图片缺少媒体编号，已保留原文'));
        return (
          node: ContentNode(
            'unsupported',
            source.substring(pos, end),
            base + pos,
          ),
          end: end,
        );
      }
      return (
        node: ContentNode('Pic', label, base + pos, params: ['id/$id']),
        end: end,
      );
    case 'mask':
      final hash = rest.indexOf('#');
      final id = (hash >= 0 ? rest.substring(0, hash) : rest).trim();
      final body = hash >= 0 ? rest.substring(hash + 1).trim() : '';
      final parsedMask = ImageMaskData.parse(
        params: [if (id.isNotEmpty) 'id/$id'],
        body: body,
      );
      if (parsedMask.data == null) {
        issues.add(
          ContentIssue(base + pos, parsedMask.error ?? '图片遮挡语法异常，已保留原文'),
        );
        return (
          node: ContentNode(
            'unsupported',
            source.substring(pos, end),
            base + pos,
          ),
          end: end,
        );
      }
      return (
        node: ContentNode(
          'Mask',
          body,
          base + pos,
          params: ['id/$id'],
          mask: parsedMask.data,
        ),
        end: end,
      );
    case 'audio':
      final id = rest.trim();
      if (id.isEmpty) {
        issues.add(ContentIssue(base + pos, '音频缺少媒体编号，已保留原文'));
        return (
          node: ContentNode(
            'unsupported',
            source.substring(pos, end),
            base + pos,
          ),
          end: end,
        );
      }
      return (
        node: ContentNode('Audio', label, base + pos, params: ['id/$id']),
        end: end,
      );
    case 'tts':
      if (label.trim().isEmpty) {
        issues.add(ContentIssue(base + pos, '朗读项缺少朗读文本，已保留原文'));
        return (
          node: ContentNode(
            'unsupported',
            source.substring(pos, end),
            base + pos,
          ),
          end: end,
        );
      }
      return (
        node: ContentNode(
          'Speak',
          label.trim(),
          base + pos,
          params: _parseTtsSpec(rest),
        ),
        end: end,
      );
    default:
      return null;
  }
}

/// 匹配行首容器块：`:::choice` / `:::match` / `:::center` / `:::right` … `:::`。
_MdBlockMatch? _matchContainerBlock(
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
  ChoiceQuestion? Function(
    String raw,
    List<String> params,
    int base,
    List<ContentIssue> issues,
  )
  parseChoice,
  MatchQuestion? Function(
    String raw,
    List<String> params,
    int base,
    List<ContentIssue> issues,
  )
  parseMatch,
) {
  if (pos > 0 && source[pos - 1] != '\n') return null;
  final nl = source.indexOf('\n', pos);
  final lineEnd = nl < 0 ? source.length : nl;
  final firstLine = source.substring(pos, lineEnd);
  final open = _containerOpen.firstMatch(firstLine);
  if (open == null) return null;

  final kind = open[1]!.toLowerCase();
  final rawParams = (open[2] ?? '').trim();
  final params = rawParams.isEmpty
      ? const <String>[]
      : rawParams
            .toLowerCase()
            .split(RegExp(r'[\s,]+'))
            .where((e) => e.isNotEmpty)
            .toList();

  // 查找匹配的闭合 `:::` 行
  var cursor = nl < 0 ? source.length : nl + 1;
  final bodyStart = cursor;
  int? closeLineStart;
  var afterClose = source.length;
  while (cursor < source.length) {
    final nextNl = source.indexOf('\n', cursor);
    final nextEnd = nextNl < 0 ? source.length : nextNl;
    final line = source.substring(cursor, nextEnd);
    if (_containerClose.hasMatch(line)) {
      closeLineStart = cursor;
      afterClose = nextNl < 0 ? source.length : nextNl + 1;
      break;
    }
    if (nextNl < 0) break;
    cursor = nextNl + 1;
  }

  if (closeLineStart == null) {
    issues.add(ContentIssue(base + pos, '容器块 :::$kind 缺少结束 :::，已保留原文'));
    final end = nl < 0 ? source.length : nl + 1;
    return (node: ContentNode('unsupported', firstLine, base + pos), end: end);
  }

  final rawBody = closeLineStart > bodyStart
      ? source
            .substring(bodyStart, closeLineStart)
            .replaceFirst(RegExp(r'\n$'), '')
      : '';
  final fullSource = source.substring(pos, afterClose).trimRight();

  if (kind == 'choice') {
    final choice = parseChoice(rawBody, params, base + bodyStart, issues);
    return (
      node: ContentNode(
        choice == null ? 'unsupported' : 'Choice',
        choice == null ? fullSource : _unescapeText(rawBody),
        base + pos,
        params: params,
        choice: choice,
      ),
      end: afterClose,
    );
  }
  if (kind == 'match') {
    final match = parseMatch(rawBody, params, base + bodyStart, issues);
    return (
      node: ContentNode(
        match == null ? 'unsupported' : 'Match',
        match == null ? fullSource : _unescapeText(rawBody),
        base + pos,
        params: params,
        matchQuestion: match,
      ),
      end: afterClose,
    );
  }
  if (kind == 'center' || kind == 'right') {
    final trimmedBody = rawBody.trim();
    return (
      node: ContentNode(
        'P',
        _unescapeText(trimmedBody),
        base + pos,
        params: [kind],
        children: scan(
          trimmedBody,
          base + bodyStart,
          issues,
          allowBlock: false,
        ),
      ),
      end: afterClose,
    );
  }

  issues.add(ContentIssue(base + pos, '容器块 :::$kind 暂不支持，已保留源码'));
  return (
    node: ContentNode('unsupported', fullSource, base + pos),
    end: afterClose,
  );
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
          _unescapeText(body),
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
        _unescapeText(joined),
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
        _unescapeText(body),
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
        _unescapeText(body),
        base + pos,
        params: ['OL/$number', if (indent > 0) 'I$indent'],
        children: scan(body, base + bodyStart, issues, allowBlock: false),
      ),
      end: afterLine,
    );
  }
  return null;
}

/// 匹配行内 Markdown 及扩展：
/// `` `code` ``、`***粗斜体***`、`**加粗**`、`*斜体*`、`~~删除线~~`、`==高亮==`、`++下划线++`、
/// `^上标^`、`~下标~`、`[文字]{颜色属性}`、`[文字](card:id)`、`[文字](https://...)`。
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

  // 2. 粗斜体：***text***
  if (ch == '*' &&
      pos + 5 < source.length &&
      source[pos + 1] == '*' &&
      source[pos + 2] == '*' &&
      source[pos + 3] != '*' &&
      !_isWhitespaceChar(source[pos + 3])) {
    final nl = source.indexOf('\n', pos + 3);
    var search = pos + 3;
    while (search < source.length) {
      final close = source.indexOf('***', search);
      if (close < 0 || (nl >= 0 && close > nl)) break;
      if (_hasEvenPrecedingBackslashes(source, close) &&
          !_isWhitespaceChar(source[close - 1])) {
        final inner = source.substring(pos + 3, close);
        if (inner.isNotEmpty) {
          final children = scan(
            inner,
            base + pos + 3,
            issues,
            allowBlock: false,
          );
          return (
            node: ContentNode(
              'T',
              children.map(ParsedContent._plain).join(),
              base + pos,
              params: const ['B', 'I'],
              children: children,
            ),
            end: close + 3,
          );
        }
      }
      search = close + 1;
    }
  }

  // 3. 双字符定界符：**加粗** / ~~删除线~~ / ==高亮== / ++下划线++
  if ((ch == '*' || ch == '~' || ch == '=' || ch == '+') &&
      pos + 3 < source.length &&
      source[pos + 1] == ch &&
      source[pos + 2] != ch &&
      !_isWhitespaceChar(source[pos + 2])) {
    // 防止 `C++`、`g++`、`i++` 误触发下划线
    if (ch == '+' && pos > 0 && _isAsciiAlphaNum(source.codeUnitAt(pos - 1))) {
      return null;
    }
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
            '+' => 'U',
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

  // 4. 斜体：*斜体*（避开乘号空格与单词中星号）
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

  // 5. 上标 `^2^` 与下标 `~2~`（Pandoc 规则：内部非空且不含空白，避开 `~~` 与 `10~20 天，3~5 分`）
  if ((ch == '^' || ch == '~') &&
      pos + 2 < source.length &&
      source[pos + 1] != ch &&
      !_isWhitespaceChar(source[pos + 1])) {
    for (var i = pos + 1; i < source.length; i++) {
      final c = source[i];
      if (_isWhitespaceChar(c)) break;
      if (c == '\\' && i + 1 < source.length) {
        i++;
        continue;
      }
      if (c == ch) {
        if (i > pos + 1 && (i + 1 >= source.length || source[i + 1] != ch)) {
          final inner = source.substring(pos + 1, i);
          if (inner.isNotEmpty) {
            return (
              node: ContentNode(
                'T',
                _unescapeText(inner),
                base + pos,
                params: [ch == '^' ? 'up' : 'down'],
              ),
              end: i + 1,
            );
          }
        }
        break;
      }
    }
    return null;
  }

  // 6. 方括号结构：`[文字](card:ID)`、`[文字](https://...)`、`[文字]{颜色属性}`
  if (ch == '[') {
    final closeBracket = _findLineClosingBracket(source, pos + 1);
    if (closeBracket == null || closeBracket + 1 >= source.length) return null;
    final nextChar = source[closeBracket + 1];

    // 6a. 卡片引用或网页链接 `[label](...)`
    if (nextChar == '(') {
      final closeParen = _findLineClosingParen(source, closeBracket + 2);
      if (closeParen == null) return null;
      final label = _unescapeText(source.substring(pos + 1, closeBracket));
      final target = source.substring(closeBracket + 2, closeParen).trim();
      if (target.toLowerCase().startsWith('card:')) {
        final id = target.substring(5).trim();
        if (id.isEmpty) {
          issues.add(ContentIssue(base + pos, '卡片引用缺少目标编号，已保留原文'));
          return (
            node: ContentNode(
              'unsupported',
              source.substring(pos, closeParen + 1),
              base + pos,
            ),
            end: closeParen + 1,
          );
        }
        return (
          node: ContentNode(
            'Ref',
            label.trim(),
            base + pos,
            params: ['id/$id'],
          ),
          end: closeParen + 1,
        );
      }
      if (label.trim().isNotEmpty &&
          (target.startsWith('http://') || target.startsWith('https://')) &&
          !target.contains(' ')) {
        return (
          node: ContentNode(
            'T',
            label.trim(),
            base + pos,
            params: ['link/$target'],
          ),
          end: closeParen + 1,
        );
      }
      return null;
    }

    // 6b. 彩色文字 / 背景高亮 `[文字]{#e53935}` / `[文字]{bg=#fff59d}` / `[文字]{red}`
    if (nextChar == '{') {
      final nl = source.indexOf('\n', closeBracket + 2);
      final closeBrace = source.indexOf('}', closeBracket + 2);
      if (closeBrace > closeBracket + 2 && (nl < 0 || closeBrace < nl)) {
        final attrsRaw = source.substring(closeBracket + 2, closeBrace);
        final colorParams = _parseColorAttributes(attrsRaw);
        if (colorParams != null) {
          final inner = source.substring(pos + 1, closeBracket);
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
                params: colorParams,
                children: children,
              ),
              end: closeBrace + 1,
            );
          }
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

bool _isEscapableSyntaxChar(int cu) =>
    cu == 0x5c || // \
    cu == 0x5b || // [
    cu == 0x5d || // ]
    cu == 0x7b || // {
    cu == 0x7d || // }
    cu == 0x24 || // $
    cu == 0x2a || // *
    cu == 0x60 || // `
    cu == 0x7e || // ~
    cu == 0x5e || // ^
    cu == 0x2b || // +
    cu == 0x3d || // =
    cu == 0x3a || // :
    cu == 0x23 || // #
    cu == 0x3e || // >
    cu == 0x2d || // -
    cu == 0x21 || // !
    cu == 0x7c || // |
    cu == 0x2e; // .

/// 单趟反转义普通文本中的语法转义符，保留非语法反斜杠（如 Windows 路径 `C:\Users`）。
String _unescapeText(String text) {
  if (!text.contains(r'\')) return text;
  final buf = StringBuffer();
  final len = text.length;
  for (var i = 0; i < len; i++) {
    final cu = text.codeUnitAt(i);
    if (cu == 0x5c && i + 1 < len) {
      final next = text.codeUnitAt(i + 1);
      if (_isEscapableSyntaxChar(next)) {
        buf.writeCharCode(next);
        i++;
        continue;
      }
    }
    buf.writeCharCode(cu);
  }
  return buf.toString();
}

/// Mecard 原生 Markdown 扩展卡片语法解析器。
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
          : [ContentNode('text', _unescapeText(source), base)];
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
      if (!allowBlock) {
        nodes.add(ContentNode('text', _unescapeText(raw), base + start));
        return;
      }
      var previous = 0;
      for (final match in _answerLineRe.allMatches(raw)) {
        final absStart = start + match.start;
        final absEnd = start + match.end;
        final atLineStart =
            absStart == 0 || source.codeUnitAt(absStart - 1) == 0x0a;
        final atLineEnd =
            absEnd == source.length || source.codeUnitAt(absEnd) == 0x0a;
        if (!atLineStart || !atLineEnd) continue;
        if (match.start > previous) {
          nodes.add(
            ContentNode(
              'text',
              _unescapeText(raw.substring(previous, match.start)),
              base + start + previous,
            ),
          );
        }
        nodes.add(ContentNode('answer', '', base + absStart));
        previous = match.end;
      }
      if (previous < raw.length) {
        nodes.add(
          ContentNode(
            'text',
            _unescapeText(raw.substring(previous)),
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
              fenced.code,
              base + pos,
              params: fenced.lang.isEmpty ? const [] : [fenced.lang],
            ),
          );
          pos = fenced.end;
          start = pos;
          continue;
        }
        final container = _matchContainerBlock(
          source,
          pos,
          base,
          issues,
          childScan,
          (raw, params, b, iss) => _choice(raw, params, b, iss, depth + 1),
          (raw, params, b, iss) => _match(raw, params, b, iss, depth + 1),
        );
        if (container != null) {
          flush(pos);
          nodes.add(container.node);
          pos = container.end;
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

      final cu = source.codeUnitAt(pos);
      if (allowBlock && cu == 0x0a) {
        pos++;
        continue;
      }
      if (cu != 0x5c && // \
          cu != 0x24 && // $
          cu != 0x5b && // [
          cu != 0x21 && // !
          cu != 0x3c && // <
          cu != 0x7b && // {
          cu != 0x60 && // `
          cu != 0x2a && // *
          cu != 0x7e && // ~
          cu != 0x5e && // ^
          cu != 0x2b && // +
          cu != 0x3d) {
        // =
        pos++;
        while (pos < len) {
          final c = source.codeUnitAt(pos);
          if (c == 0x5c ||
              c == 0x24 ||
              c == 0x5b ||
              c == 0x21 ||
              c == 0x3c ||
              c == 0x7b ||
              c == 0x60 ||
              c == 0x2a ||
              c == 0x7e ||
              c == 0x5e ||
              c == 0x2b ||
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

      // 数学公式优先，避免公式内的 `^` / `~` / `{}` / `*` 被行内语法误解析。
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

      // 反斜杠转义：跳过下一个被转义的语法字符，防止触发下方行内规则。
      if (cu == 0x5c && pos + 1 < len) {
        final next = source.codeUnitAt(pos + 1);
        if (_isEscapableSyntaxChar(next)) {
          pos += 2;
          continue;
        }
      }

      // 双花括号：拼写题 `{{type::...}}` 与挖空 `{{...}}` / `{{c1::...}}`
      if (cu == 0x7b) {
        final matchedBrace = _matchDoubleBrace(
          source,
          pos,
          base,
          issues,
          childScan,
        );
        if (matchedBrace != null) {
          flush(pos);
          nodes.add(matchedBrace.node);
          pos = matchedBrace.end;
          start = pos;
          continue;
        }
      }

      // 媒体与语音：`![...](media:|mask:|audio:|tts:...)`
      if (cu == 0x21) {
        final matchedMedia = _matchMediaSyntax(source, pos, base, issues);
        if (matchedMedia != null) {
          flush(pos);
          nodes.add(matchedMedia.node);
          pos = matchedMedia.end;
          start = pos;
          continue;
        }
      }

      // Markdown 行内样式、卡片引用、外部链接与彩色文本
      if (cu == 0x60 ||
          cu == 0x2a ||
          cu == 0x7e ||
          cu == 0x5e ||
          cu == 0x2b ||
          cu == 0x3d ||
          cu == 0x5b) {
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

      pos++;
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
        final match = _choiceOptionLineRe.firstMatch(line);
        if (match == null) {
          issues.add(
            ContentIssue(
              base + offset,
              '选择题每个选项须以 * 或 -（或 - [x] / - [ ]）加空格开头，已保留原文',
            ),
          );
          return null;
        }
        final bool correct;
        if (match[2] != null) {
          correct = match[2]!.toLowerCase() == 'x';
        } else {
          correct = match[3] == '*';
        }
        final optionText = match[4]!;
        options.add(
          ChoiceOption(
            correct: correct,
            nodes: _scan(
              optionText,
              base + offset + line.length - optionText.length,
              issues,
              allowBlock: false,
              depth: depth,
            ),
          ),
        );
      }
      offset += line.length + 1;
    }
    final correctCount = options.where((o) => o.correct).length;
    final multi = params.contains('multi');
    if (options.length < 2 ||
        correctCount == 0 ||
        (!multi && correctCount != 1)) {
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

  /// 在单行匹配条目中定位顶层 `=>` 分隔符，跳过成对括号与转义字符，避免公式或行内标签干扰。
  int _findMatchArrow(String line) {
    var bracketDepth = 0;
    var braceDepth = 0;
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
      if (ch == '{') {
        braceDepth++;
        continue;
      }
      if (ch == '}') {
        if (braceDepth > 0) braceDepth--;
        continue;
      }
      if (bracketDepth == 0 &&
          braceDepth == 0 &&
          ch == '=' &&
          line[i + 1] == '>') {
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
}

/// 转义普通纯文本中可能触发卡片语法的字符，使解析结果完整还原原文。
String escapeCardSyntax(String text) {
  if (text.isEmpty) return text;
  final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  final out = StringBuffer();

  void escapeInline(String segment, StringBuffer buf) {
    for (var i = 0; i < segment.length; i++) {
      final ch = segment[i];
      if (ch == r'\' &&
          i + 1 < segment.length &&
          (_isEscapableSyntaxChar(segment.codeUnitAt(i + 1)) ||
              segment[i + 1] == '(')) {
        buf.write(r'\\');
        // 原文为 `\[` 时紧随 `\\` 保留裸 `[`（不写成 `\\\[`），防止与 LaTeX 块级公式 `\[` 冲突；
        // 其对应的 `]`、`{`、`(` 等后续定界符仍会被安全转义，不会触发方括号语法。
        if (segment[i + 1] == '[') {
          buf.write('[');
          i++;
        }
        continue;
      }
      if (ch == '[' ||
          ch == ']' ||
          ch == '{' ||
          ch == '}' ||
          ch == r'$' ||
          ch == '*' ||
          ch == '`' ||
          ch == '~' ||
          ch == '^') {
        buf.write('\\$ch');
        continue;
      }
      if (ch == '+' && i + 1 < segment.length && segment[i + 1] == '+') {
        buf.write(r'\+\+');
        i++;
        continue;
      }
      if (ch == '=' && i + 1 < segment.length && segment[i + 1] == '=') {
        buf.write(r'\=\=');
        i++;
        continue;
      }
      buf.write(ch);
    }
  }

  final containerPrefixRe = RegExp(r'^([ \t]{0,3})(:::)');
  final headingPrefixRe = RegExp(r'^([ \t]{0,3})(#{1,4}[ \t]+)');
  final quotePrefixRe = RegExp(r'^([ \t]{0,3})(>)');
  final ulPrefixRe = RegExp(r'^([ \t]{0,6})([-+])([ \t]+)');
  final olPrefixRe = RegExp(r'^([ \t]{0,6}\d+)(\.)([ \t]+)');
  final tablePrefixRe = RegExp(r'^([ \t]{0,3})(\|)');

  for (var idx = 0; idx < lines.length; idx++) {
    if (idx > 0) out.write('\n');
    final line = lines[idx];
    RegExpMatch? m;
    if ((m = containerPrefixRe.firstMatch(line)) != null) {
      out
        ..write(m![1])
        ..write(r'\:::');
      escapeInline(line.substring(m.end), out);
    } else if ((m = headingPrefixRe.firstMatch(line)) != null) {
      out
        ..write(m![1])
        ..write('\\')
        ..write(m[2]);
      escapeInline(line.substring(m.end), out);
    } else if ((m = quotePrefixRe.firstMatch(line)) != null) {
      out
        ..write(m![1])
        ..write(r'\>');
      escapeInline(line.substring(m.end), out);
    } else if ((m = ulPrefixRe.firstMatch(line)) != null) {
      out
        ..write(m![1])
        ..write('\\')
        ..write(m[2])
        ..write(m[3]);
      escapeInline(line.substring(m.end), out);
    } else if ((m = olPrefixRe.firstMatch(line)) != null) {
      out
        ..write(m![1])
        ..write(r'\.')
        ..write(m[3]);
      escapeInline(line.substring(m.end), out);
    } else if ((m = tablePrefixRe.firstMatch(line)) != null) {
      out
        ..write(m![1])
        ..write(r'\|');
      escapeInline(line.substring(m.end), out);
    } else {
      escapeInline(line, out);
    }
  }
  return out.toString();
}

/// 光标所在（或刚写完）的公式、图片、图片遮挡语法；[end] 为结束位置之后。
typedef InlineToken = ({
  String tag,
  String body,
  List<String> params,
  int start,
  int end,
  bool closed,
});

/// 写卡时给悬浮预览用：光标落在语法内部或紧跟其后时返回该语法。
/// 公式尚未写结束定界符时，按到行尾的内容实时预览。
InlineToken? inlineTokenAt(String source, int cursor) {
  InlineToken? best;
  void consider(InlineToken token) {
    if (cursor <= token.start || cursor > token.end) return;
    if (best == null || token.start >= best!.start) best = token;
  }

  // 1. 图片与图片遮挡：`![...](media:<id>)` / `![...](mask:<id>#<rects>)`
  for (final m in _inlineMediaOrMaskRe.allMatches(source)) {
    if (m.start > cursor) break;
    if (!_hasEvenPrecedingBackslashes(source, m.start)) continue;
    final scheme = m[2]!;
    final id = m[3]!.trim();
    if (id.isEmpty) continue;
    final rects = m[4] ?? '';
    consider((
      tag: scheme == 'mask' ? 'Mask' : 'Pic',
      body: scheme == 'mask' ? rects : (m[1] ?? ''),
      params: ['id/$id'],
      start: m.start,
      end: m.end,
      closed: true,
    ));
  }

  // 2. 公式悬浮预览（含未闭合行内预览）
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
    if (source[pos] == '\\' &&
        pos + 1 < source.length &&
        _hasEvenPrecedingBackslashes(source, pos) &&
        (source[pos + 1] == '(' || source[pos + 1] == '[')) {
      final isInline = source[pos + 1] == '(';
      final bodyStart = pos + 2;
      final line = source.indexOf('\n', bodyStart);
      final end = line < 0 ? source.length : line;
      final body = source.substring(bodyStart, end);
      consider((
        tag: 'E',
        body: body,
        params: isInline ? const ['inline'] : const <String>[],
        start: pos,
        end: end,
        closed: false,
      ));
      pos += 2;
      continue;
    }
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

/// 外部纯文本中独占一行的 `---` 会被当成答案线，导入时改成普通文字；
/// 同时保留已有的标准公式（如 `$...$`、`$$...$$`、`\(...\)`、`\[...\]`），仅转义公式外的普通文本。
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

/// 随导入一起写入媒体库的文件；图片和音频使用媒体 ID 引用。
class ImportMedia {
  const ImportMedia(this.id, this.name, this.bytes);
  final String id, name;
  final Uint8List bytes;
}

/// 卡片源码引用的本地媒体 ID（图片、图片遮挡、音频），按出现顺序去重。
List<String> mediaIdsIn(String source) {
  if (!mayContainMediaRef(source)) return const [];
  return {
    for (final match in _mediaUriRe.allMatches(source))
      if (_hasEvenPrecedingBackslashes(source, match.start) &&
          match[3]!.trim().isNotEmpty)
        match[3]!.trim(),
  }.toList();
}

/// 将源码中引用的媒体 ID 批量重映射为新 ID，保留 alt、协议与遮挡坐标。
String remapMediaIds(String source, Map<String, String> ids) {
  if (ids.isEmpty || !mayContainMediaRef(source)) return source;
  return source.replaceAllMapped(_mediaUriRe, (m) {
    if (!_hasEvenPrecedingBackslashes(source, m.start)) return m[0]!;
    final rawId = m[3]!;
    final next = ids[rawId] ?? ids[rawId.trim()];
    if (next == null) return m[0]!;
    return '![${m[1]}](${m[2]}:$next${m[4] ?? ''})';
  });
}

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
    // 线性扫描顶层文本：跳过代码块、容器块（:::...:::）、多行公式与双花括号内部的同名分隔行。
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
        final nl = source.indexOf('\n', pos);
        final lineEnd = nl < 0 ? source.length : nl;
        final line = source.substring(pos, lineEnd);
        if (_containerOpen.hasMatch(line)) {
          var scan = nl < 0 ? source.length : nl + 1;
          var foundClose = false;
          while (scan < source.length) {
            final nextNl = source.indexOf('\n', scan);
            final nextEnd = nextNl < 0 ? source.length : nextNl;
            if (_containerClose.hasMatch(source.substring(scan, nextEnd))) {
              pos = nextNl < 0 ? source.length : nextNl + 1;
              atLineStart = true;
              foundClose = true;
              break;
            }
            if (nextNl < 0) break;
            scan = nextNl + 1;
          }
          if (foundClose) continue;
        }
      }
      final matchedMath = _matchMath(source, pos);
      if (matchedMath != null) {
        atLineStart = false;
        pos = matchedMath.end;
        continue;
      }
      final ch = source[pos];
      if (ch == '\\' && pos + 1 < source.length) {
        atLineStart = false;
        pos += 2;
        continue;
      }
      if (ch == '{' && pos + 1 < source.length && source[pos + 1] == '{') {
        final close = _findDoubleBraceClose(source, pos + 2);
        if (close != null) {
          atLineStart = false;
          pos = close + 2;
          continue;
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
