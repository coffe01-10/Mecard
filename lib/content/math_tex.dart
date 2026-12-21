// Anki MathJax / LaTeX 公式预处理与兼容转换工具。
//
// `flutter_math_fork` 基于 KaTeX 子集，不支持部分 Anki MathJax 常用环境与宏
// （如 `align*`、`gather`、`equation`、`\ce`、`\pu`、`\mbox`、`\tag` 等）。
// 本模块在渲染前将其规范化为等价的标准 TeX，避免公式报错或排版异常。

/// 从 `[F#n#...]` 或 `{{cN::...}}` 提取公式内嵌套的挖空片段。
typedef _FormulaClozeSpan = ({
  int start,
  int end,
  String group,
  String body,
  String? hint,
});

final _texFClozeHeaderRe = RegExp(r'\[F#(\d*)#');
final _texCClozeHeaderRe = RegExp(r'\{\{c(\d+)::', caseSensitive: false);
final _texBrRe = RegExp(r'<br\s*/?>', caseSensitive: false);
final _texUnicodeSpaceRe = RegExp(r'[\u00A0\u2002-\u200A\u3000]');
final _texZeroWidthRe = RegExp(r'[\u200B-\u200D\uFEFF]');
final _texNonumberRe = RegExp(r'\\(?:nonumber|notag)\b');
final _texStripEnvBeginRe = RegExp(
  r'\\begin\{(?:equation\*?|subequations|displaymath|math|center)\}',
);
final _texStripEnvEndRe = RegExp(
  r'\\end\{(?:equation\*?|subequations|displaymath|math|center)\}',
);
final _texAlignBeginRe = RegExp(
  r'\\begin\{(?:align|flalign)\*?\}|\\begin\{split\}',
);
final _texAlignEndRe = RegExp(r'\\end\{(?:align|flalign)\*?\}|\\end\{split\}');
final _texEqnarrayBeginRe = RegExp(r'\\begin\{eqnarray\*?\}');
final _texEqnarrayEndRe = RegExp(r'\\end\{eqnarray\*?\}');
final _texEqnarraySepRe = RegExp(r'&\s*([=<>≤≥≈≠+\-]|\\[a-zA-Z]+)\s*&');
final _texAlignatBeginRe = RegExp(r'\\begin\{alignat\*?\}');
final _texAlignatEndRe = RegExp(r'\\end\{alignat\*?\}');
final _texGatherBeginRe = RegExp(r'\\begin\{(?:gather|gathered|multline)\*?\}');
final _texGatherEndRe = RegExp(r'\\end\{(?:gather|gathered|multline)\*?\}');
final _texLabelCmdRe = RegExp(r'\\label\s*\{');
final _texTagCmdRe = RegExp(r'\\tag(\*?)\s*\{');
final _texMboxCmdRe = RegExp(r'\\mbox(?![A-Za-z])');
final _texHboxCmdRe = RegExp(r'\\hbox(?![A-Za-z])');
final _texEqrefCmdRe = RegExp(r'\\eqref(?![A-Za-z])');
final _texBmCmdRe = RegExp(r'\\bm(?![A-Za-z])');
final _texMathbbmCmdRe = RegExp(r'\\mathbbm(?![A-Za-z])');
final _texCeCmdRe = RegExp(r'\\ce\s*\{');
final _texPuCmdRe = RegExp(r'\\pu\s*\{');
final _mhchemArrowRe = RegExp(r'(<<=>|<=>>|<=>|<->|->|<-)');
final _mhchemTexCmdRe = RegExp(r'\\[A-Za-z]+|\\.');
final _mhchemSupRe = RegExp(r'(\d*[+-]|[+-]|\d+)');
final _mhchemSubRe = RegExp(r'(\d+)');
final _mhchemStateRe = RegExp(r'\((aq|s|l|g)\)');
final _mhchemNumRe = RegExp(r'(\d+(?:\.\d+)?)');
final _mhchemElemRe = RegExp(r'[A-Za-z]+');
final _puSciRe = RegExp(r'(\d+(?:\.\d+)?)\s*[eE]\s*([+-]?\d+)');
final _puUnitRe = RegExp(r'(?<![\\A-Za-z])([A-Za-z]+)(?![A-Za-z])');
final _texMiddleDotRunRe = RegExp('\u00B7+');
final _unicodeTexCmdRe = RegExp(r'\\([A-Za-z]+)');
final _unicodeSqrtArgRe = RegExp(r'\d+(?:\.\d+)?|[A-Za-z]');

const _maxNormalizedTexCache = 512;
const _maxNormalizedTexLen = 8192;
final _normalizedTexCache = <String, String>{};

Match? _firstMatchFrom(RegExp pattern, String text, int pos) {
  for (final m in pattern.allMatches(text, pos)) {
    return m;
  }
  return null;
}

List<_FormulaClozeSpan> _findFormulaClozes(String tex) {
  final spans = <_FormulaClozeSpan>[];
  var pos = 0;
  while (pos < tex.length) {
    final ch = tex[pos];
    if (ch == '[') {
      final m = _texFClozeHeaderRe.matchAsPrefix(tex, pos);
      if (m != null) {
        final close = _findMatchingSquare(tex, pos);
        if (close != null) {
          spans.add((
            start: pos,
            end: close + 1,
            group: m[1]!.isEmpty ? '1' : m[1]!,
            body: tex.substring(m.end, close),
            hint: null,
          ));
          pos = close + 1;
          continue;
        }
      }
    } else if (ch == '{') {
      final m = _texCClozeHeaderRe.matchAsPrefix(tex, pos);
      if (m != null) {
        var i = m.end;
        var depth = 0;
        int? closeAt;
        while (i < tex.length) {
          if (tex[i] == '\\' && i + 1 < tex.length) {
            i += 2;
            continue;
          }
          if (tex[i] == '{') {
            depth++;
          } else if (tex[i] == '}') {
            if (depth == 0 && i + 1 < tex.length && tex[i + 1] == '}') {
              closeAt = i;
              break;
            }
            if (depth > 0) depth--;
          }
          i++;
        }
        if (closeAt != null) {
          var body = tex.substring(m.end, closeAt);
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
            } else if (braceDepth == 0 &&
                body[k] == ':' &&
                body[k + 1] == ':') {
              hint = body.substring(k + 2).trim();
              body = body.substring(0, k);
              break;
            }
          }
          spans.add((
            start: pos,
            end: closeAt + 2,
            group: m[1]!,
            body: body,
            hint: hint,
          ));
          pos = closeAt + 2;
          continue;
        }
      }
    }
    pos++;
  }
  return spans;
}

/// 一次扫描同时提取公式挖空组号与解析后 TeX，避免渲染时重复遍历。
({List<String> groups, String resolved}) resolveFormulaClozeWithGroups(
  String tex, {
  required bool revealed,
  required Set<String> openedGroups,
}) {
  if (!tex.contains('[F#') && !tex.contains('{{')) {
    return (groups: const [], resolved: tex);
  }
  final spans = _findFormulaClozes(tex);
  if (spans.isEmpty) return (groups: const [], resolved: tex);
  final groups = <String>[];
  final out = StringBuffer();
  var last = 0;
  for (final s in spans) {
    if (!groups.contains(s.group)) groups.add(s.group);
    out.write(tex.substring(last, s.start));
    if (revealed || openedGroups.contains(s.group)) {
      out.write(s.body);
    } else {
      final label = s.hint != null && s.hint!.isNotEmpty
          ? '··· ${s.group} · ${s.hint}'
          : '··· ${s.group}';
      out.write(
        r'\boxed{\text{'
        '$label}}',
      );
    }
    last = s.end;
  }
  out.write(tex.substring(last));
  return (groups: groups, resolved: out.toString());
}

/// 提取公式内部嵌套的挖空组编号（保持出现顺序去重），同时支持 `[F#n#...]` 与 `{{cN::...}}`。
List<String> formulaClozeGroups(String tex) {
  if (!tex.contains('[F#') && !tex.contains('{{')) return const [];
  final groups = <String>[];
  for (final span in _findFormulaClozes(tex)) {
    if (!groups.contains(span.group)) groups.add(span.group);
  }
  return groups;
}

/// 按揭晓状态替换公式内部嵌套的挖空标记 `[F#组号#答案]` 或 `{{c组号::答案::提示}}`。
String resolveFormulaCloze(
  String tex, {
  required bool revealed,
  required Set<String> openedGroups,
}) => resolveFormulaClozeWithGroups(
  tex,
  revealed: revealed,
  openedGroups: openedGroups,
).resolved;

/// 将 Anki MathJax / LaTeX 公式规范化为 `flutter_math_fork` 可稳定渲染的 TeX。
String normalizeAnkiTex(String raw) {
  final cached = _normalizedTexCache.remove(raw);
  if (cached != null) {
    _normalizedTexCache[raw] = cached;
    return cached;
  }
  var tex = raw;
  if (tex.contains('\r')) {
    tex = tex.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  }
  if (tex.contains('&')) {
    // 清理 HTML 实体
    tex = tex
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"');
  }
  if (tex.contains('<')) {
    tex = tex.replaceAll(_texBrRe, '\n');
  }
  tex = tex
      .replaceAll(_texUnicodeSpaceRe, ' ')
      .replaceAll(_texZeroWidthRe, '')
      .trim();
  if (tex.isEmpty) return tex;

  // 1. 处理不支持的顶层环境，映射到 aligned / array / alignedat 或剥离外层
  if (tex.contains(r'\begin{')) {
    tex = _normalizeEnvironments(tex);
  }

  // 2. 处理不支持的编号、标签与文本框/粗体宏
  if (tex.contains('\\')) {
    if (tex.contains(r'\nonumber') || tex.contains(r'\notag')) {
      tex = tex.replaceAll(_texNonumberRe, '');
    }
    if (tex.contains(r'\label')) {
      tex = _stripCommandWithBraceArg(tex, _texLabelCmdRe);
    }
    if (tex.contains(r'\tag')) {
      tex = _replaceTagCommand(tex);
    }
    if (tex.contains(r'\mbox')) {
      tex = _replaceCommandName(tex, _texMboxCmdRe, 'text');
    }
    if (tex.contains(r'\hbox')) {
      tex = _replaceCommandName(tex, _texHboxCmdRe, 'text');
    }
    if (tex.contains(r'\eqref')) {
      tex = _replaceCommandName(tex, _texEqrefCmdRe, 'text');
    }
    if (tex.contains(r'\bm')) {
      tex = _replaceCommandName(tex, _texBmCmdRe, 'boldsymbol');
    }
    if (tex.contains(r'\mathbbm')) {
      tex = _replaceCommandName(tex, _texMathbbmCmdRe, 'mathbb');
    }

    // 3. 转换 Anki MathJax 内置的 mhchem 化学式 \ce{...} 与物理单位 \pu{...}
    if (tex.contains(r'\ce')) {
      tex = _expandCommand(tex, _texCeCmdRe, _convertMhchem);
    }
    if (tex.contains(r'\pu')) {
      tex = _expandCommand(tex, _texPuCmdRe, _convertPu);
    }
  }

  // 4. 将数学模式中的常见 Unicode 数学符号/希腊字母转为标准 TeX，并将裸写中文包裹进 \text{...}
  tex = _normalizeUnicodeMathAndCjk(tex);
  final result = tex.trim();
  if (raw.length <= _maxNormalizedTexLen) {
    _normalizedTexCache[raw] = result;
    if (_normalizedTexCache.length > _maxNormalizedTexCache) {
      _normalizedTexCache.remove(_normalizedTexCache.keys.first);
    }
  }
  return result;
}

String _normalizeEnvironments(String tex) {
  // equation / equation* / subequations / displaymath / math / center：剥离外层环境
  tex = tex.replaceAll(_texStripEnvBeginRe, '');
  tex = tex.replaceAll(_texStripEnvEndRe, '');

  // align / align* / flalign / flalign* / split：映射为 aligned
  tex = tex.replaceAll(_texAlignBeginRe, r'\begin{aligned}');
  tex = tex.replaceAll(_texAlignEndRe, r'\end{aligned}');

  // eqnarray / eqnarray*：三列对齐转为 aligned 并收紧 &=& 为 &=
  if (_texEqnarrayBeginRe.hasMatch(tex)) {
    tex = tex.replaceAll(_texEqnarrayBeginRe, r'\begin{aligned}');
    tex = tex.replaceAll(_texEqnarrayEndRe, r'\end{aligned}');
    tex = tex.replaceAllMapped(_texEqnarraySepRe, (m) => '&${m[1]} ');
  }

  // alignat / alignat*：映射为 alignedat
  tex = tex.replaceAll(_texAlignatBeginRe, r'\begin{alignedat}');
  tex = tex.replaceAll(_texAlignatEndRe, r'\end{alignedat}');

  // gather / gather* / gathered / multline / multline*：映射为居中 array
  tex = tex.replaceAll(_texGatherBeginRe, r'\begin{array}{c}');
  tex = tex.replaceAll(_texGatherEndRe, r'\end{array}');

  return tex;
}

/// 跳过转义反斜杠，查找从 [openBrace]（必须是 `{`）开始的配对 `}` 下标。
int? _findMatchingBrace(String s, int openBrace) {
  if (openBrace >= s.length || s[openBrace] != '{') return null;
  var depth = 0;
  for (var i = openBrace; i < s.length; i++) {
    final ch = s[i];
    if (ch == '\\' && i + 1 < s.length) {
      i++;
      continue;
    }
    if (ch == '{') {
      depth++;
    } else if (ch == '}') {
      depth--;
      if (depth == 0) return i;
    }
  }
  return null;
}

/// 查找从 [openBracket]（必须是 `[`）开始的配对 `]` 下标。
int? _findMatchingSquare(String s, int openBracket) {
  if (openBracket >= s.length || s[openBracket] != '[') return null;
  var depth = 0;
  for (var i = openBracket; i < s.length; i++) {
    final ch = s[i];
    if (ch == '\\' && i + 1 < s.length) {
      i++;
      continue;
    }
    if (ch == '[') {
      depth++;
    } else if (ch == ']') {
      depth--;
      if (depth == 0) return i;
    }
  }
  return null;
}

bool _isEscapedBackslash(String s, int backslashIndex) {
  var count = 0;
  for (var i = backslashIndex - 1; i >= 0 && s[i] == '\\'; i--) {
    count++;
  }
  return count.isOdd;
}

String _stripCommandWithBraceArg(String tex, RegExp pattern) {
  final out = StringBuffer();
  var pos = 0;
  while (pos < tex.length) {
    final m = _firstMatchFrom(pattern, tex, pos);
    if (m == null) {
      out.write(tex.substring(pos));
      break;
    }
    if (_isEscapedBackslash(tex, m.start)) {
      out.write(tex.substring(pos));
      break;
    }
    final end = _findMatchingBrace(tex, m.end - 1);
    if (end == null) {
      out.write(tex.substring(pos));
      break;
    }
    out.write(tex.substring(pos, m.start));
    pos = end + 1;
  }
  return out.toString();
}

String _replaceTagCommand(String tex) {
  final out = StringBuffer();
  var pos = 0;
  while (pos < tex.length) {
    final m = _firstMatchFrom(_texTagCmdRe, tex, pos);
    if (m == null) {
      out.write(tex.substring(pos));
      break;
    }
    final start = m.start;
    final braceStart = m.end - 1;
    if (_isEscapedBackslash(tex, start)) {
      out.write(tex.substring(pos, m.end));
      pos = m.end;
      continue;
    }
    final end = _findMatchingBrace(tex, braceStart);
    if (end == null) {
      out.write(tex.substring(pos));
      break;
    }
    out.write(tex.substring(pos, start));
    final body = tex.substring(braceStart + 1, end).trim();
    final starred = m[1] == '*';
    out.write(
      starred
          ? r'\quad \text{'
                '$body}'
          : r'\quad \text{('
                '$body)}',
    );
    pos = end + 1;
  }
  return out.toString();
}

String _replaceCommandName(String tex, RegExp pattern, String to) =>
    tex.replaceAllMapped(
      pattern,
      (m) => _isEscapedBackslash(tex, m.start) ? m[0]! : '\\$to',
    );

String _expandCommand(
  String tex,
  RegExp pattern,
  String Function(String body) convert,
) {
  final out = StringBuffer();
  var pos = 0;
  while (pos < tex.length) {
    final m = _firstMatchFrom(pattern, tex, pos);
    if (m == null) {
      out.write(tex.substring(pos));
      break;
    }
    final start = m.start;
    final braceStart = m.end - 1;
    if (_isEscapedBackslash(tex, start)) {
      out.write(tex.substring(pos, m.end));
      pos = m.end;
      continue;
    }
    final end = _findMatchingBrace(tex, braceStart);
    if (end == null) {
      out.write(tex.substring(pos));
      break;
    }
    out.write(tex.substring(pos, start));
    out.write(convert(tex.substring(braceStart + 1, end)));
    pos = end + 1;
  }
  return out.toString();
}

/// 将常见 mhchem `\ce{...}` 化学式转换为标准 TeX。
String _convertMhchem(String input) {
  final s = input.trim();
  if (s.isEmpty) return '';
  final out = StringBuffer();
  var i = 0;

  while (i < s.length) {
    // 跳过多余空白并保留间隔
    if (s[i] == ' ' || s[i] == '\t' || s[i] == '\n') {
      while (i < s.length && (s[i] == ' ' || s[i] == '\t' || s[i] == '\n')) {
        i++;
      }
      if (out.isNotEmpty && i < s.length) out.write(' ');
      continue;
    }

    // 反应箭头：->, <-, <=>, <->, <<=>, <=>>，支持 [上][下] 标注
    final arrow = _mhchemArrowRe.matchAsPrefix(s, i);
    if (arrow != null) {
      final kind = arrow[1]!;
      i = arrow.end;
      String? above, below;
      if (i < s.length && s[i] == '[') {
        final end1 = _findMatchingSquare(s, i);
        if (end1 != null) {
          above = _convertMhchem(s.substring(i + 1, end1));
          i = end1 + 1;
          if (i < s.length && s[i] == '[') {
            final end2 = _findMatchingSquare(s, i);
            if (end2 != null) {
              below = _convertMhchem(s.substring(i + 1, end2));
              i = end2 + 1;
            }
          }
        }
      }
      final cmd = switch (kind) {
        '->' =>
          above != null || below != null ? r'\xrightarrow' : r'\rightarrow',
        '<-' => above != null || below != null ? r'\xleftarrow' : r'\leftarrow',
        _ =>
          above != null || below != null
              ? r'\xrightleftharpoons'
              : r'\rightleftharpoons',
      };
      if (above != null || below != null) {
        out.write(' $cmd');
        if (below != null && below.isNotEmpty) out.write('[$below]');
        out.write('{${above ?? ''}} ');
      } else {
        out.write(' $cmd ');
      }
      continue;
    }

    // 独立的 + / = 号（前后有空格时视为反应加号）
    if ((s[i] == '+' || s[i] == '=') &&
        (i == 0 || s[i - 1] == ' ') &&
        (i + 1 == s.length || s[i + 1] == ' ')) {
      out.write(' ${s[i]} ');
      i++;
      continue;
    }

    // 沉淀 v 与气体 ^ 标记（空格后独立出现）
    if (s[i] == 'v' &&
        i > 0 &&
        s[i - 1] == ' ' &&
        (i + 1 == s.length || s[i + 1] == ' ')) {
      out.write(r'\downarrow');
      i++;
      continue;
    }
    if (s[i] == '^' &&
        i > 0 &&
        s[i - 1] == ' ' &&
        (i + 1 == s.length || s[i + 1] == ' ')) {
      out.write(r'\uparrow');
      i++;
      continue;
    }

    // 保留已有 TeX 命令（如 \Delta, \text{...}）
    if (s[i] == '\\') {
      final cmd = _mhchemTexCmdRe.matchAsPrefix(s, i);
      if (cmd != null) {
        out.write(cmd[0]);
        i = cmd.end;
        continue;
      }
    }

    // 显式上标：^{...} 或 ^2+ / ^2- / ^+ / ^- / ^n
    if (s[i] == '^') {
      i++;
      if (i < s.length && s[i] == '{') {
        final end = _findMatchingBrace(s, i);
        if (end != null) {
          out.write('^{${s.substring(i + 1, end)}}');
          i = end + 1;
          continue;
        }
      }
      final sup = _mhchemSupRe.matchAsPrefix(s, i);
      if (sup != null) {
        out.write('^{${sup[1]}}');
        i = sup.end;
        continue;
      }
      out.write('^');
      continue;
    }

    // 显式下标：_{...} 或 _n
    if (s[i] == '_') {
      i++;
      if (i < s.length && s[i] == '{') {
        final end = _findMatchingBrace(s, i);
        if (end != null) {
          out.write('_{${s.substring(i + 1, end)}}');
          i = end + 1;
          continue;
        }
      }
      final sub = _mhchemSubRe.matchAsPrefix(s, i);
      if (sub != null) {
        out.write('_{${sub[1]}}');
        i = sub.end;
        continue;
      }
      out.write('_');
      continue;
    }

    // 物态符号：(aq), (s), (l), (g)
    final state = _mhchemStateRe.matchAsPrefix(s, i);
    if (state != null) {
      out.write(
        r'\mathrm{('
        '${state[1]}'
        ')}',
      );
      i = state.end;
      continue;
    }

    // 前导化学计量数（位于式首或空格/加号/箭头后）
    final numMatch = _mhchemNumRe.matchAsPrefix(s, i);
    if (numMatch != null) {
      final atTokenStart = i == 0 || ' +=('.contains(s[i - 1]);
      if (atTokenStart) {
        out.write(numMatch[1]);
      } else {
        out.write('_{${numMatch[1]}}');
      }
      i = numMatch.end;
      continue;
    }

    // 化学元素字母串（正体）
    final elem = _mhchemElemRe.matchAsPrefix(s, i);
    if (elem != null) {
      out.write('\\mathrm{${elem[0]}}');
      i = elem.end;
      continue;
    }

    // 紧跟在化学式末尾的离子正负电荷（如 H+, OH-, NH4+）
    if ((s[i] == '+' || s[i] == '-') &&
        i > 0 &&
        s[i - 1] != ' ' &&
        (i + 1 == s.length || ' ,;)'.contains(s[i + 1]))) {
      out.write('^{${s[i]}}');
      i++;
      continue;
    }

    out.write(s[i]);
    i++;
  }
  return out.toString();
}

/// 将 mhchem `\pu{...}` 物理量与单位转为标准 TeX。
String _convertPu(String input) {
  var s = input.trim();
  if (s.isEmpty) return '';
  // 科学计数法：1.2e-5 或 1.2E+3 → 1.2 \times 10^{-5}
  s = s.replaceAllMapped(_puSciRe, (m) => '${m[1]} \\times 10^{${m[2]}}');
  // 单位中的字母块包成正体
  s = s.replaceAllMapped(_puUnitRe, (m) => '\\mathrm{${m[1]}}');
  s = s.replaceAll('//', '/');
  return s;
}

/// 文本类命令内部不再二次包裹 `\text{...}`。
const _textModeCommands = {
  'text',
  'textrm',
  'textbf',
  'textit',
  'textsf',
  'texttt',
  'textnormal',
  'mathrm',
  'mathbf',
  'mathit',
  'mathsf',
  'mathtt',
  'operatorname',
};

bool _isCjkOrFullwidth(int codeUnit) =>
    (codeUnit >= 0x4E00 && codeUnit <= 0x9FFF) || // CJK 基本区
    (codeUnit >= 0x3400 && codeUnit <= 0x4DBF) || // CJK 扩展 A
    (codeUnit >= 0x3000 && codeUnit <= 0x303F) || // 中文标点
    (codeUnit >= 0xFF00 && codeUnit <= 0xFFEF); // 全角符号

const _unicodeMathSymbols = <String, String>{
  '×': r'\times',
  '÷': r'\div',
  '±': r'\pm',
  '∓': r'\mp',
  '≤': r'\le',
  '≥': r'\ge',
  '≠': r'\ne',
  '≈': r'\approx',
  '≡': r'\equiv',
  '∞': r'\infty',
  '·': r'\cdot',
  '°': r'^\circ',
  '→': r'\rightarrow',
  '←': r'\leftarrow',
  '↔': r'\leftrightarrow',
  '⇒': r'\Rightarrow',
  '⇐': r'\Leftarrow',
  '⇔': r'\Leftrightarrow',
  '∀': r'\forall',
  '∃': r'\exists',
  '∈': r'\in',
  '∉': r'\notin',
  '⊂': r'\subset',
  '⊆': r'\subseteq',
  '⊃': r'\supset',
  '⊇': r'\supseteq',
  '∪': r'\cup',
  '∩': r'\cap',
  '∅': r'\emptyset',
  '∑': r'\sum',
  '∏': r'\prod',
  '∫': r'\int',
  '∂': r'\partial',
  '∇': r'\nabla',
  'α': r'\alpha',
  'β': r'\beta',
  'γ': r'\gamma',
  'δ': r'\delta',
  'ε': r'\varepsilon',
  'ζ': r'\zeta',
  'η': r'\eta',
  'θ': r'\theta',
  'ι': r'\iota',
  'κ': r'\kappa',
  'λ': r'\lambda',
  'μ': r'\mu',
  'ν': r'\nu',
  'ξ': r'\xi',
  'π': r'\pi',
  'ρ': r'\rho',
  'σ': r'\sigma',
  'τ': r'\tau',
  'υ': r'\upsilon',
  'φ': r'\varphi',
  'χ': r'\chi',
  'ψ': r'\psi',
  'ω': r'\omega',
  'Γ': r'\Gamma',
  'Δ': r'\Delta',
  'Θ': r'\Theta',
  'Λ': r'\Lambda',
  'Ξ': r'\Xi',
  'Π': r'\Pi',
  'Σ': r'\Sigma',
  'Φ': r'\Phi',
  'Ψ': r'\Psi',
  'Ω': r'\Omega',
};

bool _isAsciiLetter(int codeUnit) =>
    (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
    (codeUnit >= 0x61 && codeUnit <= 0x7A);

String _normalizeUnicodeMathAndCjk(String tex) {
  // 快速路径：纯 ASCII 时无需扫描
  var hasNonAscii = false;
  for (var i = 0; i < tex.length; i++) {
    if (tex.codeUnitAt(i) > 0x7F) {
      hasNonAscii = true;
      break;
    }
  }
  if (!hasNonAscii) return tex;

  final out = StringBuffer();
  var i = 0;
  while (i < tex.length) {
    if (tex[i] == '\\') {
      final cmd = _unicodeTexCmdRe.matchAsPrefix(tex, i);
      if (cmd != null) {
        final name = cmd[1]!;
        var next = cmd.end;
        if (next < tex.length && tex[next] == '*') next++;
        if (_textModeCommands.contains(name)) {
          while (next < tex.length && tex[next] == ' ') {
            next++;
          }
          if (next < tex.length && tex[next] == '{') {
            final end = _findMatchingBrace(tex, next);
            if (end != null) {
              // flutter_math_fork 将 U+00B7 宏展开为仅数学模式可用的 \cdotp，
              // 在 \text{...} 等文本命令内需切入行内数学模式避免 ParseException。
              final segment = tex.substring(i, end + 1);
              out.write(
                segment.contains('\u00B7')
                    ? segment.replaceAllMapped(
                        _texMiddleDotRunRe,
                        (m) => '\$${r'\cdotp' * m[0]!.length}\$',
                      )
                    : segment,
              );
              i = end + 1;
              continue;
            }
          }
        }
        out.write(cmd[0]);
        i = cmd.end;
        continue;
      }
      if (i + 1 < tex.length) {
        out.write(tex.substring(i, i + 2));
        i += 2;
        continue;
      }
    }

    if (tex[i] == '√') {
      i++;
      if (i < tex.length && tex[i] == '{') {
        final end = _findMatchingBrace(tex, i);
        if (end != null) {
          out.write(
            '\\sqrt{${_normalizeUnicodeMathAndCjk(tex.substring(i + 1, end))}}',
          );
          i = end + 1;
          continue;
        }
      }
      final numOrId = _unicodeSqrtArgRe.matchAsPrefix(tex, i);
      if (numOrId != null) {
        out.write('\\sqrt{${numOrId[0]}}');
        i = numOrId.end;
        continue;
      }
      out.write(r'\sqrt');
      continue;
    }

    final mapped = _unicodeMathSymbols[tex[i]];
    if (mapped != null) {
      out.write(mapped);
      if (i + 1 < tex.length && _isAsciiLetter(tex.codeUnitAt(i + 1))) {
        out.write(' ');
      }
      i++;
      continue;
    }

    if (_isCjkOrFullwidth(tex.codeUnitAt(i))) {
      final start = i;
      while (i < tex.length && _isCjkOrFullwidth(tex.codeUnitAt(i))) {
        i++;
      }
      out.write('\\text{${tex.substring(start, i)}}');
      continue;
    }

    out.write(tex[i]);
    i++;
  }
  return out.toString();
}
