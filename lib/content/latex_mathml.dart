/// 纯离线 LaTeX → HTML5 MathML 高性能转换引擎：
/// - 单 `StringBuffer` 前瞻流式写入（仅对真带上下标的原子局部切片，避免多级字符串拷贝）；
/// - 整型码点 + 位掩码终止符热循环（零单字符 String 分配、零 Set 迭代）；
/// - 有界 LRU 缓存（重复公式 O(1) 纳秒级命中）与零拷贝 XML 转义。
const _maxMathMlCachePerMode = 512;
final _blockMathMlCache = <String, String>{};
final _inlineMathMlCache = <String, String>{};
final _safeColorRe = RegExp(r'^(#[0-9a-fA-F]{3,8}|[a-zA-Z]{2,20})$');

void _putMathMlCache(Map<String, String> cache, String key, String value) {
  if (cache.length >= _maxMathMlCachePerMode) {
    // 批量淘汰最旧 128 条，避免每次命中都执行 LinkedHashMap 摘除/重插的昂贵开销。
    final keys = cache.keys.take(128).toList(growable: false);
    for (final k in keys) {
      cache.remove(k);
    }
  }
  cache[key] = value;
}

String latexToMathMl(String tex, {bool displayBlock = false}) {
  final cache = displayBlock ? _blockMathMlCache : _inlineMathMlCache;
  final directHit = cache[tex];
  if (directHit != null) return directHit;

  final trimmed = tex.trim();
  if (trimmed.isEmpty) {
    final empty = displayBlock
        ? '<math xmlns="http://www.w3.org/1998/Math/MathML" display="block"></math>'
        : '<math xmlns="http://www.w3.org/1998/Math/MathML" display="inline"></math>';
    if (tex.length <= 64) _putMathMlCache(cache, tex, empty);
    return empty;
  }

  if (!identical(trimmed, tex)) {
    final trimmedHit = cache[trimmed];
    if (trimmedHit != null) {
      if (tex.length <= 2048) _putMathMlCache(cache, tex, trimmedHit);
      return trimmedHit;
    }
  }

  final out = StringBuffer()
    ..write('<math xmlns="http://www.w3.org/1998/Math/MathML" display="')
    ..write(displayBlock ? 'block' : 'inline')
    ..write('" data-tex="');
  _writeEscXml(out, trimmed);
  out.write('">');
  _LatexMathMlParser(
    trimmed,
    displayBlock: displayBlock,
  ).parseSequenceTo(out, 0);
  out.write('</math>');
  final result = out.toString();

  if (trimmed.length <= 2048) {
    _putMathMlCache(cache, trimmed, result);
    if (!identical(trimmed, tex) && tex.length <= 2048) {
      _putMathMlCache(cache, tex, result);
    }
  }
  return result;
}

/// 直接将 MathML 流式写入外部 [StringBuffer]（导出 HTML 零额外中间拼装）。
void writeLatexAsMathMl(
  StringBuffer out,
  String tex, {
  bool displayBlock = false,
}) {
  out.write(latexToMathMl(tex, displayBlock: displayBlock));
}

void _writeEscXml(StringBuffer out, String s) {
  final n = s.length;
  var start = 0;
  for (var i = 0; i < n; i++) {
    final c = s.codeUnitAt(i);
    String? rep;
    if (c == 0x26) {
      rep = '&amp;';
    } else if (c == 0x3c) {
      rep = '&lt;';
    } else if (c == 0x3e) {
      rep = '&gt;';
    } else if (c == 0x22) {
      rep = '&quot;';
    } else if (c == 0x27) {
      rep = '&#39;';
    }
    if (rep != null) {
      if (i > start) out.write(s.substring(start, i));
      out.write(rep);
      start = i + 1;
    }
  }
  if (start == 0) {
    out.write(s);
  } else if (start < n) {
    out.write(s.substring(start));
  }
}

const _stopRight = 1;
const _stopEnd = 2;
const _stopAmp = 4;
const _stopBreak = 8;
const _stopBracket = 16;

const _greekLetters = <String, String>{
  'alpha': 'α',
  'beta': 'β',
  'gamma': 'γ',
  'delta': 'δ',
  'epsilon': 'ϵ',
  'varepsilon': 'ε',
  'zeta': 'ζ',
  'eta': 'η',
  'theta': 'θ',
  'vartheta': 'ϑ',
  'iota': 'ι',
  'kappa': 'κ',
  'lambda': 'λ',
  'mu': 'μ',
  'nu': 'ν',
  'xi': 'ξ',
  'pi': 'π',
  'varpi': 'ϖ',
  'rho': 'ρ',
  'varrho': 'ϱ',
  'sigma': 'σ',
  'varsigma': 'ς',
  'tau': 'τ',
  'upsilon': 'υ',
  'phi': 'ϕ',
  'varphi': 'φ',
  'chi': 'χ',
  'psi': 'ψ',
  'omega': 'ω',
  'Gamma': 'Γ',
  'Delta': 'Δ',
  'Theta': 'Θ',
  'Lambda': 'Λ',
  'Xi': 'Ξ',
  'Pi': 'Π',
  'Sigma': 'Σ',
  'Upsilon': 'Υ',
  'Phi': 'Φ',
  'Psi': 'Ψ',
  'Omega': 'Ω',
  'ell': 'ℓ',
  'hbar': 'ℏ',
  'imath': 'ı',
  'jmath': 'ȷ',
  'wp': '℘',
  'aleph': 'ℵ',
  'infty': '∞',
  'partial': '∂',
  'nabla': '∇',
};

const _operators = <String, String>{
  'pm': '±',
  'mp': '∓',
  'times': '×',
  'div': '÷',
  'cdot': '·',
  'cdots': '⋯',
  'ldots': '…',
  'dots': '…',
  'vdots': '⋮',
  'ddots': '⋱',
  'ast': '∗',
  'star': '⋆',
  'circ': '∘',
  'bullet': '•',
  'oplus': '⊕',
  'ominus': '⊖',
  'otimes': '⊗',
  'oslash': '⊘',
  'odot': '⊙',
  'cap': '∩',
  'cup': '∪',
  'uplus': '⊎',
  'sqcap': '⊓',
  'sqcup': '⊔',
  'vee': '∨',
  'lor': '∨',
  'wedge': '∧',
  'land': '∧',
  'setminus': '∖',
  'wr': '≀',
  'leq': '≤',
  'le': '≤',
  'geq': '≥',
  'ge': '≥',
  'neq': '≠',
  'ne': '≠',
  'equiv': '≡',
  'approx': '≈',
  'cong': '≅',
  'sim': '∼',
  'simeq': '≃',
  'propto': '∝',
  'll': '≪',
  'gg': '≫',
  'prec': '≺',
  'succ': '≻',
  'preceq': '⪯',
  'succeq': '⪰',
  'subset': '⊂',
  'supset': '⊃',
  'subseteq': '⊆',
  'supseteq': '⊇',
  'nsubseteq': '⊈',
  'in': '∈',
  'notin': '∉',
  'ni': '∋',
  'emptyset': '∅',
  'varnothing': '∅',
  'forall': '∀',
  'exists': '∃',
  'nexists': '∄',
  'neg': '¬',
  'lnot': '¬',
  'top': '⊤',
  'bot': '⊥',
  'perp': '⊥',
  'parallel': '∥',
  'mid': '∣',
  'nmid': '∤',
  'vdash': '⊢',
  'models': '⊨',
  'therefore': '∴',
  'because': '∵',
  'angle': '∠',
  'triangle': '△',
  'degree': '°',
  'prime': '′',
  'to': '→',
  'rightarrow': '→',
  'longrightarrow': '⟶',
  'leftarrow': '←',
  'longleftarrow': '⟵',
  'leftrightarrow': '↔',
  'longleftrightarrow': '⟷',
  'Rightarrow': '⇒',
  'Longrightarrow': '⟹',
  'implies': '⟹',
  'Leftarrow': '⇐',
  'Longleftarrow': '⟸',
  'Leftrightarrow': '⇔',
  'Longleftrightarrow': '⟺',
  'iff': '⟺',
  'mapsto': '↦',
  'longmapsto': '⟼',
  'uparrow': '↑',
  'downarrow': '↓',
  'updownarrow': '↕',
  'nearrow': '↗',
  'searrow': '↘',
  'swarrow': '↙',
  'nwarrow': '↖',
  'rightleftharpoons': '⇌',
  'langle': '⟨',
  'rangle': '⟩',
  'lfloor': '⌊',
  'rfloor': '⌋',
  'lceil': '⌈',
  'rceil': '⌉',
  'lvert': '|',
  'rvert': '|',
  'lVert': '‖',
  'rVert': '‖',
  'vert': '|',
  'Vert': '‖',
  'backslash': '\\',
  '{': '{',
  '}': '}',
  '%': '%',
  '&': '&',
  '#': '#',
  '_': '_',
  '\$': '\$',
};

const _largeOps = <String, ({String symbol, bool movableLimits})>{
  'sum': (symbol: '∑', movableLimits: true),
  'prod': (symbol: '∏', movableLimits: true),
  'coprod': (symbol: '∐', movableLimits: true),
  'bigcup': (symbol: '⋃', movableLimits: true),
  'bigcap': (symbol: '⋂', movableLimits: true),
  'bigoplus': (symbol: '⨁', movableLimits: true),
  'bigotimes': (symbol: '⨂', movableLimits: true),
  'bigvee': (symbol: '⋁', movableLimits: true),
  'bigwedge': (symbol: '⋀', movableLimits: true),
  'int': (symbol: '∫', movableLimits: false),
  'iint': (symbol: '∬', movableLimits: false),
  'iiint': (symbol: '∭', movableLimits: false),
  'oint': (symbol: '∮', movableLimits: false),
};

const _limitFunctions = <String, String>{
  'lim': 'lim',
  'limsup': 'lim sup',
  'liminf': 'lim inf',
  'sup': 'sup',
  'inf': 'inf',
  'max': 'max',
  'min': 'min',
  'argmax': 'arg max',
  'argmin': 'arg min',
  'det': 'det',
};

const _namedFunctions = <String>{
  'sin',
  'cos',
  'tan',
  'cot',
  'sec',
  'csc',
  'arcsin',
  'arccos',
  'arctan',
  'sinh',
  'cosh',
  'tanh',
  'coth',
  'ln',
  'log',
  'lg',
  'exp',
  'dim',
  'ker',
  'hom',
  'arg',
  'deg',
  'gcd',
  'lcm',
  'Pr',
  'Re',
  'Im',
  'mod',
  'bmod',
};

const _accents = <String, String>{
  'vec': '→',
  'hat': '^',
  'widehat': '^',
  'bar': '¯',
  'overline': '¯',
  'tilde': '~',
  'widetilde': '~',
  'dot': '˙',
  'ddot': '¨',
  'acute': '´',
  'grave': '`',
  'breve': '˘',
  'check': 'ˇ',
  'overbrace': '⏞',
  'overrightarrow': '→',
  'overleftarrow': '←',
};

const _spaces = <String, String>{
  ',': '0.167em',
  ':': '0.222em',
  ';': '0.278em',
  ' ': '0.333em',
  'quad': '1em',
  'qquad': '2em',
  'enspace': '0.5em',
  'thinspace': '0.167em',
  'medspace': '0.222em',
  'thickspace': '0.278em',
};

const _blackboardChars = <String, String>{
  'C': 'ℂ',
  'H': 'ℍ',
  'N': 'ℕ',
  'P': 'ℙ',
  'Q': 'ℚ',
  'R': 'ℝ',
  'Z': 'ℤ',
  'E': '𝔼',
};

const _ignoredCmds = <String>{
  'displaystyle',
  'textstyle',
  'scriptstyle',
  'scriptscriptstyle',
  'big',
  'Big',
  'bigg',
  'Bigg',
  'bigl',
  'bigr',
  'Bigl',
  'Bigr',
};

class _LatexMathMlParser {
  _LatexMathMlParser(this.src, {required this.displayBlock})
    : _len = src.length;

  final String src;
  final int _len;
  final bool displayBlock;
  int _pos = 0;
  int _depth = 0;
  static const _maxDepth = 48;

  void _skipWs() {
    while (_pos < _len) {
      final c = src.codeUnitAt(_pos);
      if (c == 0x20 || c == 0x09 || c == 0x0a || c == 0x0d) {
        _pos++;
      } else {
        break;
      }
    }
  }

  static bool _isAsciiLetter(int c) =>
      (c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a);

  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

  String _readCommand() {
    _pos++; // 跳过 '\'
    if (_pos >= _len) return '';
    final c = src.codeUnitAt(_pos);
    if (_isAsciiLetter(c)) {
      final start = _pos;
      _pos++;
      while (_pos < _len && _isAsciiLetter(src.codeUnitAt(_pos))) {
        _pos++;
      }
      return src.substring(start, _pos);
    }
    return src.substring(_pos, ++_pos);
  }

  bool _hitStop(int stopMask) {
    if (stopMask == 0) return false;
    final c = src.codeUnitAt(_pos);
    if (c == 0x5d && (stopMask & _stopBracket) != 0) return true; // ']'
    if (c == 0x26 && (stopMask & _stopAmp) != 0) return true; // '&'
    if (c == 0x5c) {
      if ((stopMask & _stopBreak) != 0 &&
          _pos + 1 < _len &&
          src.codeUnitAt(_pos + 1) == 0x5c) {
        return true;
      }
      if ((stopMask & _stopRight) != 0 &&
          _pos + 6 <= _len &&
          src.startsWith(r'\right', _pos) &&
          (_pos + 6 >= _len || !_isAsciiLetter(src.codeUnitAt(_pos + 6)))) {
        return true;
      }
      if ((stopMask & _stopEnd) != 0 &&
          _pos + 4 <= _len &&
          src.startsWith(r'\end', _pos) &&
          (_pos + 4 >= _len || !_isAsciiLetter(src.codeUnitAt(_pos + 4)))) {
        return true;
      }
    }
    return false;
  }

  /// 快速前瞻下一个非空白字符是否为上下标/撇号/限位修饰符。
  bool _hasFollowingScript() {
    var p = _pos;
    while (p < _len) {
      final c = src.codeUnitAt(p);
      if (c == 0x20 || c == 0x09 || c == 0x0a || c == 0x0d) {
        p++;
      } else {
        break;
      }
    }
    if (p >= _len) return false;
    final c = src.codeUnitAt(p);
    if (c == 0x5f || c == 0x5e || c == 0x27) return true; // '_', '^', '\''
    if (c == 0x5c) {
      if (src.startsWith(r'\limits', p) &&
          (p + 7 >= _len || !_isAsciiLetter(src.codeUnitAt(p + 7)))) {
        return true;
      }
      if (src.startsWith(r'\nolimits', p) &&
          (p + 9 >= _len || !_isAsciiLetter(src.codeUnitAt(p + 9)))) {
        return true;
      }
    }
    return false;
  }

  void parseSequenceTo(StringBuffer out, int stopMask) {
    if (_depth > _maxDepth) return;
    _depth++;
    try {
      while (_pos < _len) {
        _skipWs();
        if (_pos >= _len) break;
        if (src.codeUnitAt(_pos) == 0x7d) break; // '}'
        if (_hitStop(stopMask)) break;
        _parseAtomWithScriptsTo(out);
      }
    } finally {
      _depth--;
    }
  }

  void _parseAtomWithScriptsTo(StringBuffer out) {
    // 先将基础原子写入临时缓冲还是直接写入 out？
    // 只有当前无法提前知道其后是否有上下标，因此：
    // 先记录起始位置，或先用超轻量探测——单字/数字可直接前瞻，复杂原子写入局部缓冲。
    final savedPos = _pos;
    final first = src.codeUnitAt(savedPos);
    // 快速路径：单字母或数字后面没有脚本，直接流式写进 out（零 StringBuffer 分配！）
    if (_isAsciiLetter(first) && savedPos + 1 <= _len) {
      _pos = savedPos + 1;
      if (!_hasFollowingScript()) {
        out
          ..write('<mi>')
          ..writeCharCode(first)
          ..write('</mi>');
        return;
      }
      _pos = savedPos;
    } else if (_isDigit(first)) {
      var p = savedPos + 1;
      while (p < _len &&
          (_isDigit(src.codeUnitAt(p)) ||
              (src.codeUnitAt(p) == 0x2e &&
                  p + 1 < _len &&
                  _isDigit(src.codeUnitAt(p + 1))))) {
        p++;
      }
      _pos = p;
      if (!_hasFollowingScript()) {
        out
          ..write('<mn>')
          ..write(src.substring(savedPos, p))
          ..write('</mn>');
        return;
      }
      _pos = savedPos;
    }

    final baseBuf = StringBuffer();
    var underOver = _parseBaseAtomTo(baseBuf);

    if (!_hasFollowingScript()) {
      out.write(baseBuf.toString());
      return;
    }

    String? sub;
    String? sup;
    var primeCount = 0;

    while (_pos < _len) {
      _skipWs();
      if (_pos >= _len) break;
      final c = src.codeUnitAt(_pos);
      if (c == 0x5c) {
        if (src.startsWith(r'\limits', _pos) &&
            (_pos + 7 >= _len || !_isAsciiLetter(src.codeUnitAt(_pos + 7)))) {
          _pos += 7;
          underOver = true;
          continue;
        }
        if (src.startsWith(r'\nolimits', _pos) &&
            (_pos + 9 >= _len || !_isAsciiLetter(src.codeUnitAt(_pos + 9)))) {
          _pos += 9;
          underOver = false;
          continue;
        }
        break;
      }
      if (c == 0x27) {
        _pos++;
        primeCount++;
        continue;
      }
      if (c == 0x5f) {
        _pos++;
        final b = StringBuffer();
        _parseArgumentTo(b);
        sub = b.toString();
        continue;
      }
      if (c == 0x5e) {
        _pos++;
        final b = StringBuffer();
        _parseArgumentTo(b);
        sup = b.toString();
        continue;
      }
      break;
    }

    if (primeCount > 0) {
      final primes = '<mo>${'′' * primeCount}</mo>';
      sup = sup == null ? primes : '<mrow>$primes$sup</mrow>';
    }

    final baseStr = baseBuf.isEmpty ? '<mrow></mrow>' : baseBuf.toString();
    if (sub == null && sup == null) {
      out.write(baseStr);
      return;
    }
    if (sub != null && sup != null) {
      out
        ..write(underOver ? '<munderover>' : '<msubsup>')
        ..write(baseStr)
        ..write('<mrow>')
        ..write(sub)
        ..write('</mrow><mrow>')
        ..write(sup)
        ..write(underOver ? '</mrow></munderover>' : '</mrow></msubsup>');
    } else if (sub != null) {
      out
        ..write(underOver ? '<munder>' : '<msub>')
        ..write(baseStr)
        ..write('<mrow>')
        ..write(sub)
        ..write(underOver ? '</mrow></munder>' : '</mrow></msub>');
    } else {
      out
        ..write(underOver ? '<mover>' : '<msup>')
        ..write(baseStr)
        ..write('<mrow>')
        ..write(sup)
        ..write(underOver ? '</mrow></mover>' : '</mrow></msup>');
    }
  }

  void _parseArgumentTo(StringBuffer out) {
    _skipWs();
    if (_pos >= _len) return;
    if (src.codeUnitAt(_pos) == 0x7b) {
      _pos++;
      parseSequenceTo(out, 0);
      if (_pos < _len && src.codeUnitAt(_pos) == 0x7d) _pos++;
      return;
    }
    _parseBaseAtomTo(out);
  }

  /// 读取当前位置的一个完整 Unicode 字符（若为 UTF-16 代理对则一次推进 2 个码元）。
  String _readChar() {
    final start = _pos;
    final c = src.codeUnitAt(_pos++);
    if (c >= 0xD800 && c <= 0xDBFF && _pos < _len) {
      final lo = src.codeUnitAt(_pos);
      if (lo >= 0xDC00 && lo <= 0xDFFF) {
        _pos++;
      }
    }
    return src.substring(start, _pos);
  }

  String _parseRawGroup() {
    _skipWs();
    if (_pos >= _len) return '';
    if (src.codeUnitAt(_pos) != 0x7b) {
      return _readChar();
    }
    _pos++;
    final start = _pos;
    var depth = 1;
    while (_pos < _len && depth > 0) {
      final c = src.codeUnitAt(_pos++);
      if (c == 0x5c && _pos < _len) {
        _pos++;
        continue;
      }
      if (c == 0x7b) {
        depth++;
      } else if (c == 0x7d) {
        depth--;
      }
    }
    final end = depth == 0 ? _pos - 1 : _pos;
    return src.substring(start, end);
  }

  String? _parseOptionalBracket() {
    _skipWs();
    if (_pos >= _len || src.codeUnitAt(_pos) != 0x5b) return null;
    _pos++;
    final b = StringBuffer();
    parseSequenceTo(b, _stopBracket);
    if (_pos < _len && src.codeUnitAt(_pos) == 0x5d) _pos++;
    return b.toString();
  }

  String _parseDelimiter() {
    _skipWs();
    if (_pos >= _len) return '';
    final c = src.codeUnitAt(_pos);
    if (c == 0x2e) {
      _pos++;
      return '';
    }
    if (c == 0x5c) {
      final cmd = _readCommand();
      return _operators[cmd] ?? cmd;
    }
    return _readChar();
  }

  bool _parseBaseAtomTo(StringBuffer out) {
    _skipWs();
    if (_pos >= _len) return false;
    final c = src.codeUnitAt(_pos);

    if (c == 0x7b) {
      _pos++;
      out.write('<mrow>');
      parseSequenceTo(out, 0);
      if (_pos < _len && src.codeUnitAt(_pos) == 0x7d) _pos++;
      out.write('</mrow>');
      return false;
    }

    if (c == 0x5c) {
      return _parseCommandTo(_readCommand(), out);
    }

    if (_isDigit(c)) {
      final start = _pos;
      _pos++;
      while (_pos < _len &&
          (_isDigit(src.codeUnitAt(_pos)) ||
              (src.codeUnitAt(_pos) == 0x2e &&
                  _pos + 1 < _len &&
                  _isDigit(src.codeUnitAt(_pos + 1))))) {
        _pos++;
      }
      out
        ..write('<mn>')
        ..write(src.substring(start, _pos))
        ..write('</mn>');
      return false;
    }

    if (_isAsciiLetter(c)) {
      _pos++;
      out
        ..write('<mi>')
        ..writeCharCode(c)
        ..write('</mi>');
      return false;
    }

    final ch = _readChar();
    if (c == 0x2d) {
      out.write('<mo>−</mo>');
      return false;
    }
    if (c == 0x7e) {
      out.write('<mspace width="0.333em"/>');
      return false;
    }
    if (c > 0x7f) {
      out.write('<mtext>');
      _writeEscXml(out, ch);
      out.write('</mtext>');
      return false;
    }
    out.write('<mo>');
    _writeEscXml(out, ch);
    out.write('</mo>');
    return false;
  }

  bool _parseCommandTo(String cmd, StringBuffer out) {
    if (cmd.isEmpty) return false;
    if (cmd == '\\') {
      out.write('<mspace linebreak="newline"/>');
      return false;
    }
    if (cmd == '!') {
      out.write('<mspace width="-0.167em"/>');
      return false;
    }
    final sp = _spaces[cmd];
    if (sp != null) {
      out
        ..write('<mspace width="')
        ..write(sp)
        ..write('"/>');
      return false;
    }
    if (_ignoredCmds.contains(cmd)) return false;

    if (cmd == 'frac' || cmd == 'dfrac' || cmd == 'tfrac' || cmd == 'cfrac') {
      out.write('<mfrac><mrow>');
      _parseArgumentTo(out);
      out.write('</mrow><mrow>');
      _parseArgumentTo(out);
      out.write('</mrow></mfrac>');
      return false;
    }

    if (cmd == 'binom' || cmd == 'dbinom' || cmd == 'tbinom') {
      out.write(
        '<mrow><mo stretchy="true">(</mo><mfrac linethickness="0"><mrow>',
      );
      _parseArgumentTo(out);
      out.write('</mrow><mrow>');
      _parseArgumentTo(out);
      out.write('</mrow></mfrac><mo stretchy="true">)</mo></mrow>');
      return false;
    }

    if (cmd == 'sqrt') {
      final rootIndex = _parseOptionalBracket();
      if (rootIndex != null && rootIndex.isNotEmpty) {
        out.write('<mroot><mrow>');
        _parseArgumentTo(out);
        out
          ..write('</mrow><mrow>')
          ..write(rootIndex)
          ..write('</mrow></mroot>');
      } else {
        out.write('<msqrt><mrow>');
        _parseArgumentTo(out);
        out.write('</mrow></msqrt>');
      }
      return false;
    }

    if (cmd == 'left') {
      final open = _parseDelimiter();
      out.write('<mrow>');
      if (open.isNotEmpty) {
        out.write('<mo stretchy="true">');
        _writeEscXml(out, open);
        out.write('</mo>');
      }
      parseSequenceTo(out, _stopRight);
      var close = '';
      if (src.startsWith(r'\right', _pos)) {
        _pos += 6;
        close = _parseDelimiter();
      }
      if (close.isNotEmpty) {
        out.write('<mo stretchy="true">');
        _writeEscXml(out, close);
        out.write('</mo>');
      }
      out.write('</mrow>');
      return false;
    }

    if (cmd == 'begin') {
      _parseEnvironmentTo(_parseRawGroup().trim(), out);
      return false;
    }

    if (cmd == 'overset' || cmd == 'stackrel') {
      final over = StringBuffer();
      _parseArgumentTo(over);
      out.write('<mover><mrow>');
      _parseArgumentTo(out);
      out
        ..write('</mrow><mrow>')
        ..write(over.toString())
        ..write('</mrow></mover>');
      return false;
    }
    if (cmd == 'underset') {
      final under = StringBuffer();
      _parseArgumentTo(under);
      out.write('<munder><mrow>');
      _parseArgumentTo(out);
      out
        ..write('</mrow><mrow>')
        ..write(under.toString())
        ..write('</mrow></munder>');
      return false;
    }

    if (cmd == 'underline' || cmd == 'underbrace') {
      out.write('<munder><mrow>');
      _parseArgumentTo(out);
      out
        ..write('</mrow><mo stretchy="true">')
        ..write(cmd == 'underbrace' ? '⏟' : '_')
        ..write('</mo></munder>');
      return true;
    }

    final accent = _accents[cmd];
    if (accent != null) {
      out.write('<mover accent="true"><mrow>');
      _parseArgumentTo(out);
      out
        ..write('</mrow><mo stretchy="true">')
        ..write(accent)
        ..write('</mo></mover>');
      return cmd == 'overbrace';
    }

    if (cmd == 'text' || cmd == 'textrm' || cmd == 'mbox') {
      out.write('<mtext>');
      _writeEscXml(out, _parseRawGroup());
      out.write('</mtext>');
      return false;
    }
    if (cmd == 'operatorname') {
      out.write('<mi mathvariant="normal">');
      _writeEscXml(out, _parseRawGroup());
      out.write('</mi>');
      return false;
    }

    if (cmd == 'mathbb') {
      final raw = _parseRawGroup().trim();
      final mapped = raw.length == 1 ? _blackboardChars[raw] : null;
      if (mapped != null) {
        out
          ..write('<mi mathvariant="normal">')
          ..write(mapped)
          ..write('</mi>');
      } else {
        out.write('<mi mathvariant="double-struck">');
        _writeEscXml(out, raw);
        out.write('</mi>');
      }
      return false;
    }

    final variant = switch (cmd) {
      'mathrm' => 'normal',
      'mathbf' || 'boldsymbol' || 'bm' => 'bold',
      'mathit' => 'italic',
      'mathsf' => 'sans-serif',
      'mathtt' => 'monospace',
      'mathcal' || 'mathscr' => 'script',
      'mathfrak' => 'fraktur',
      _ => null,
    };
    if (variant != null) {
      out
        ..write('<mstyle mathvariant="')
        ..write(variant)
        ..write('"><mrow>');
      _parseArgumentTo(out);
      out.write('</mrow></mstyle>');
      return false;
    }

    if (cmd == 'textcolor' || cmd == 'color') {
      final colorRaw = _parseRawGroup().trim();
      final valid = _safeColorRe.hasMatch(colorRaw);
      if (cmd == 'textcolor') {
        if (valid) {
          out
            ..write('<mstyle mathcolor="')
            ..write(colorRaw)
            ..write('"><mrow>');
          _parseArgumentTo(out);
          out.write('</mrow></mstyle>');
        } else {
          _parseArgumentTo(out);
        }
      }
      return false;
    }

    if (cmd == 'pmod') {
      out.write(
        '<mrow><mspace width="0.4em"/><mo>(</mo><mi mathvariant="normal">mod</mi><mspace width="0.25em"/><mrow>',
      );
      _parseArgumentTo(out);
      out.write('</mrow><mo>)</mo></mrow>');
      return false;
    }

    final largeOp = _largeOps[cmd];
    if (largeOp != null) {
      out
        ..write('<mo largeop="true" symmetric="true">')
        ..write(largeOp.symbol)
        ..write('</mo>');
      return displayBlock && largeOp.movableLimits;
    }

    final limFn = _limitFunctions[cmd];
    if (limFn != null) {
      out
        ..write('<mo>')
        ..write(limFn)
        ..write('</mo>');
      return displayBlock;
    }

    if (_namedFunctions.contains(cmd)) {
      out
        ..write('<mi mathvariant="normal">')
        ..write(cmd)
        ..write('</mi>');
      return false;
    }

    final greek = _greekLetters[cmd];
    if (greek != null) {
      out
        ..write('<mi>')
        ..write(greek)
        ..write('</mi>');
      return false;
    }

    final op = _operators[cmd];
    if (op != null) {
      out.write('<mo>');
      _writeEscXml(out, op);
      out.write('</mo>');
      return false;
    }

    out.write('<mi mathvariant="normal">');
    _writeEscXml(out, cmd);
    out.write('</mi>');
    return false;
  }

  void _parseEnvironmentTo(String env, StringBuffer out) {
    if (env == 'array') {
      _skipWs();
      if (_pos < _len && src.codeUnitAt(_pos) == 0x7b) {
        _parseRawGroup();
      }
    }

    final (open, close) = switch (env) {
      'pmatrix' => ('(', ')'),
      'bmatrix' => ('[', ']'),
      'Bmatrix' => ('{', '}'),
      'vmatrix' => ('|', '|'),
      'Vmatrix' => ('‖', '‖'),
      'cases' || 'dcases' => ('{', ''),
      _ => ('', ''),
    };

    final hasDelim = open.isNotEmpty || close.isNotEmpty;
    if (hasDelim) {
      out.write('<mrow>');
      if (open.isNotEmpty) {
        out
          ..write('<mo stretchy="true">')
          ..write(open)
          ..write('</mo>');
      }
    }

    final isCases = env == 'cases' || env == 'dcases';
    out.write(isCases ? '<mtable columnalign="left left">' : '<mtable>');

    const stopMask = _stopEnd | _stopBreak | _stopAmp;
    var rowOpen = false;
    while (_pos < _len) {
      if (!rowOpen) {
        out.write('<mtr>');
        rowOpen = true;
      }
      out.write('<mtd><mrow>');
      parseSequenceTo(out, stopMask);
      out.write('</mrow></mtd>');

      if (_pos < _len && src.codeUnitAt(_pos) == 0x26) {
        _pos++;
        continue;
      }
      if (_pos + 1 < _len &&
          src.codeUnitAt(_pos) == 0x5c &&
          src.codeUnitAt(_pos + 1) == 0x5c) {
        _pos += 2;
        _skipWs();
        if (_pos < _len && src.codeUnitAt(_pos) == 0x5b) {
          _parseOptionalBracket();
        }
        out.write('</mtr>');
        rowOpen = false;
        _skipWs();
        if (src.startsWith(r'\end', _pos) &&
            (_pos + 4 >= _len || !_isAsciiLetter(src.codeUnitAt(_pos + 4)))) {
          _pos += 4;
          _parseRawGroup();
          break;
        }
        continue;
      }
      if (src.startsWith(r'\end', _pos) &&
          (_pos + 4 >= _len || !_isAsciiLetter(src.codeUnitAt(_pos + 4)))) {
        _pos += 4;
        _parseRawGroup();
        break;
      }
      break;
    }

    if (rowOpen) out.write('</mtr>');
    out.write('</mtable>');
    if (hasDelim) {
      if (close.isNotEmpty) {
        out
          ..write('<mo stretchy="true">')
          ..write(close)
          ..write('</mo>');
      }
      out.write('</mrow>');
    }
  }
}
