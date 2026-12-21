import 'package:flutter/material.dart';

/// 代码块语法高亮的词元类别。
enum _CodeTokenKind {
  plain,
  comment,
  string,
  keyword,
  type,
  number,
  annotation,
  function,
}

class _CodePalette {
  const _CodePalette({
    required this.plain,
    required this.comment,
    required this.string,
    required this.keyword,
    required this.type,
    required this.number,
    required this.annotation,
    required this.function,
  });

  final Color plain;
  final Color comment;
  final Color string;
  final Color keyword;
  final Color type;
  final Color number;
  final Color annotation;
  final Color function;

  factory _CodePalette.of(Brightness brightness, Color fallbackPlain) {
    if (brightness == Brightness.dark) {
      return _CodePalette(
        plain: fallbackPlain,
        comment: const Color(0xFF8B949E),
        string: const Color(0xFFA5D6FF),
        keyword: const Color(0xFFFF7B72),
        type: const Color(0xFFFFA657),
        number: const Color(0xFF79C0FF),
        annotation: const Color(0xFFD2A8FF),
        function: const Color(0xFFD2A8FF),
      );
    }
    return _CodePalette(
      plain: fallbackPlain,
      comment: const Color(0xFF6A737D),
      string: const Color(0xFF0A6640),
      keyword: const Color(0xFFC82829),
      type: const Color(0xFF9A5B00),
      number: const Color(0xFF005CC5),
      annotation: const Color(0xFF6F42C1),
      function: const Color(0xFF6F42C1),
    );
  }
}

const _cFamilyKeywords = <String>{
  'abstract',
  'as',
  'assert',
  'async',
  'await',
  'base',
  'bool',
  'break',
  'case',
  'catch',
  'char',
  'class',
  'const',
  'continue',
  'covariant',
  'default',
  'deferred',
  'do',
  'double',
  'dynamic',
  'else',
  'enum',
  'export',
  'extends',
  'extension',
  'external',
  'factory',
  'false',
  'final',
  'finally',
  'float',
  'for',
  'function',
  'get',
  'goto',
  'hide',
  'if',
  'implements',
  'import',
  'in',
  'inline',
  'int',
  'interface',
  'is',
  'late',
  'let',
  'library',
  'long',
  'mixin',
  'namespace',
  'new',
  'null',
  'nullptr',
  'on',
  'operator',
  'override',
  'package',
  'part',
  'private',
  'protected',
  'public',
  'readonly',
  'record',
  'required',
  'rethrow',
  'return',
  'sealed',
  'set',
  'short',
  'show',
  'signed',
  'sizeof',
  'static',
  'struct',
  'super',
  'switch',
  'sync',
  'template',
  'this',
  'throw',
  'throws',
  'true',
  'try',
  'typedef',
  'typename',
  'typeof',
  'undefined',
  'unsigned',
  'using',
  'val',
  'var',
  'virtual',
  'void',
  'volatile',
  'when',
  'while',
  'with',
  'yield',
};

const _pythonKeywords = <String>{
  'False',
  'None',
  'True',
  'and',
  'as',
  'assert',
  'async',
  'await',
  'break',
  'class',
  'continue',
  'def',
  'del',
  'elif',
  'else',
  'except',
  'finally',
  'for',
  'from',
  'global',
  'if',
  'import',
  'in',
  'is',
  'lambda',
  'match',
  'nonlocal',
  'not',
  'or',
  'pass',
  'raise',
  'return',
  'try',
  'while',
  'with',
  'yield',
  'self',
};

const _goKeywords = <String>{
  'break',
  'case',
  'chan',
  'const',
  'continue',
  'default',
  'defer',
  'else',
  'fallthrough',
  'false',
  'for',
  'func',
  'go',
  'goto',
  'if',
  'import',
  'interface',
  'iota',
  'map',
  'nil',
  'package',
  'range',
  'return',
  'select',
  'struct',
  'switch',
  'true',
  'type',
  'var',
};

const _rustKeywords = <String>{
  'as',
  'async',
  'await',
  'break',
  'const',
  'continue',
  'crate',
  'dyn',
  'else',
  'enum',
  'extern',
  'false',
  'fn',
  'for',
  'if',
  'impl',
  'in',
  'let',
  'loop',
  'match',
  'mod',
  'move',
  'mut',
  'pub',
  'ref',
  'return',
  'self',
  'Self',
  'static',
  'struct',
  'super',
  'trait',
  'true',
  'type',
  'unsafe',
  'use',
  'where',
  'while',
};

const _sqlKeywords = <String>{
  'select',
  'from',
  'where',
  'join',
  'inner',
  'left',
  'right',
  'outer',
  'full',
  'on',
  'as',
  'and',
  'or',
  'not',
  'in',
  'is',
  'null',
  'like',
  'between',
  'order',
  'by',
  'group',
  'having',
  'limit',
  'offset',
  'insert',
  'into',
  'values',
  'update',
  'set',
  'delete',
  'create',
  'table',
  'index',
  'view',
  'drop',
  'alter',
  'add',
  'primary',
  'key',
  'foreign',
  'references',
  'distinct',
  'union',
  'all',
  'case',
  'when',
  'then',
  'else',
  'end',
  'count',
  'sum',
  'avg',
  'min',
  'max',
  'asc',
  'desc',
  'exists',
  'with',
  'begin',
  'commit',
  'rollback',
};

const _shellKeywords = <String>{
  'if',
  'then',
  'else',
  'elif',
  'fi',
  'for',
  'while',
  'until',
  'do',
  'done',
  'case',
  'esac',
  'in',
  'function',
  'return',
  'exit',
  'export',
  'local',
  'readonly',
  'true',
  'false',
  'echo',
  'cd',
  'sudo',
  'grep',
  'awk',
  'sed',
  'curl',
  'git',
  'flutter',
  'dart',
  'python',
  'node',
  'npm',
};

const _cssKeywords = <String>{
  'important',
  'media',
  'import',
  'keyframes',
  'from',
  'to',
  'flex',
  'grid',
  'block',
  'inline',
  'none',
  'auto',
  'inherit',
  'initial',
  'relative',
  'absolute',
  'fixed',
  'sticky',
  'solid',
  'dashed',
  'transparent',
};

const _builtinTypes = <String>{
  'String',
  'List',
  'Map',
  'Set',
  'Future',
  'Stream',
  'Widget',
  'BuildContext',
  'State',
  'int',
  'double',
  'num',
  'bool',
  'void',
  'Object',
  'Never',
  'Uint8List',
  'i8',
  'i16',
  'i32',
  'i64',
  'isize',
  'u8',
  'u16',
  'u32',
  'u64',
  'usize',
  'f32',
  'f64',
  'str',
  'Vec',
  'Option',
  'Result',
  'Box',
  'Arc',
  'Rc',
  'string',
  'number',
  'boolean',
  'any',
  'unknown',
  'never',
  'Promise',
  'Array',
  'Record',
  'Dict',
  'Tuple',
  'Optional',
  'Union',
  'Any',
  'byte',
  'rune',
  'error',
};

String _normalizeLang(String raw) {
  final lang = raw.trim().toLowerCase();
  return switch (lang) {
    'py' || 'python3' => 'python',
    'js' || 'jsx' || 'mjs' || 'cjs' => 'javascript',
    'ts' || 'tsx' => 'typescript',
    'kt' || 'kts' => 'kotlin',
    'c++' || 'cc' || 'cxx' || 'hpp' || 'hh' => 'cpp',
    'cs' || 'c#' => 'csharp',
    'golang' => 'go',
    'rs' => 'rust',
    'sh' || 'zsh' || 'shell' || 'ps1' || 'powershell' => 'bash',
    'xml' || 'svg' => 'html',
    'scss' || 'less' => 'css',
    'yml' => 'yaml',
    _ => lang,
  };
}

bool _isIdentStart(int c) =>
    (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36;

bool _isIdentPart(int c) => _isIdentStart(c) || (c >= 48 && c <= 57);

bool _isDigit(int c) => c >= 48 && c <= 57;

bool _isUpper(int c) => c >= 65 && c <= 90;

/// 为围栏代码块生成多语言词法高亮 [TextSpan] 列表，纯 Dart 零外部依赖。
List<TextSpan> highlightCodeSpans(
  String code, {
  required String language,
  required Brightness brightness,
  required Color baseColor,
}) {
  final lang = _normalizeLang(language);
  final palette = _CodePalette.of(brightness, baseColor);
  final hashComments =
      lang == 'python' || lang == 'bash' || lang == 'yaml' || lang == 'ruby';
  final dashComments = lang == 'sql';
  final isMarkup = lang == 'html';
  final isJson = lang == 'json';
  final isSql = lang == 'sql';

  final keywords = switch (lang) {
    'python' => _pythonKeywords,
    'go' => _goKeywords,
    'rust' => _rustKeywords,
    'sql' => _sqlKeywords,
    'bash' => _shellKeywords,
    'css' => _cssKeywords,
    'json' => const {'true', 'false', 'null'},
    'yaml' => const {'true', 'false', 'null', 'yes', 'no'},
    '' => _cFamilyKeywords,
    _ => _cFamilyKeywords,
  };

  final spans = <TextSpan>[];
  final plainBuf = StringBuffer();

  void flushPlain() {
    if (plainBuf.isNotEmpty) {
      spans.add(TextSpan(text: plainBuf.toString()));
      plainBuf.clear();
    }
  }

  void emit(String text, _CodeTokenKind kind) {
    if (text.isEmpty) return;
    if (kind == _CodeTokenKind.plain) {
      plainBuf.write(text);
      return;
    }
    flushPlain();
    final color = switch (kind) {
      _CodeTokenKind.comment => palette.comment,
      _CodeTokenKind.string => palette.string,
      _CodeTokenKind.keyword => palette.keyword,
      _CodeTokenKind.type => palette.type,
      _CodeTokenKind.number => palette.number,
      _CodeTokenKind.annotation => palette.annotation,
      _CodeTokenKind.function => palette.function,
      _CodeTokenKind.plain => palette.plain,
    };
    spans.add(
      TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontStyle: kind == _CodeTokenKind.comment ? FontStyle.italic : null,
          fontWeight: kind == _CodeTokenKind.keyword ? FontWeight.w600 : null,
        ),
      ),
    );
  }

  final n = code.length;
  var i = 0;
  while (i < n) {
    final ch = code[i];
    final cu = code.codeUnitAt(i);

    // HTML/XML 注释与标签
    if (isMarkup && code.startsWith('<!--', i)) {
      final end = code.indexOf('-->', i + 4);
      final to = end < 0 ? n : end + 3;
      emit(code.substring(i, to), _CodeTokenKind.comment);
      i = to;
      continue;
    }
    if (isMarkup && ch == '<') {
      final match = RegExp(r'^</?[A-Za-z][\w:-]*').matchAsPrefix(code, i);
      if (match != null) {
        emit(match[0]!, _CodeTokenKind.keyword);
        i = match.end;
        continue;
      }
    }

    // 块注释 /* ... */
    if (!isJson && ch == '/' && i + 1 < n && code[i + 1] == '*') {
      final end = code.indexOf('*/', i + 2);
      final to = end < 0 ? n : end + 2;
      emit(code.substring(i, to), _CodeTokenKind.comment);
      i = to;
      continue;
    }

    // 行注释 //、#、--
    if ((!isJson && ch == '/' && i + 1 < n && code[i + 1] == '/') ||
        (hashComments && ch == '#') ||
        (dashComments && ch == '-' && i + 1 < n && code[i + 1] == '-')) {
      final nl = code.indexOf('\n', i);
      final to = nl < 0 ? n : nl;
      emit(code.substring(i, to), _CodeTokenKind.comment);
      i = to;
      continue;
    }

    // 装饰器 / 注解 / C 预处理器
    if ((ch == '@' && i + 1 < n && _isIdentStart(code.codeUnitAt(i + 1))) ||
        (ch == '#' &&
            (lang == 'c' || lang == 'cpp') &&
            (i == 0 || code[i - 1] == '\n'))) {
      var j = i + 1;
      while (j < n && _isIdentPart(code.codeUnitAt(j))) {
        j++;
      }
      emit(code.substring(i, j), _CodeTokenKind.annotation);
      i = j;
      continue;
    }

    // 字符串（含 Python/Dart 三引号与 JS 模板串）
    if (ch == '"' || ch == "'" || (ch == '`' && !isJson)) {
      final triple =
          (ch == '"' || ch == "'") &&
          i + 2 < n &&
          code[i + 1] == ch &&
          code[i + 2] == ch;
      final delim = triple ? '$ch$ch$ch' : ch;
      var j = i + delim.length;
      while (j < n) {
        if (code[j] == '\\' && j + 1 < n) {
          j += 2;
          continue;
        }
        if (code.startsWith(delim, j)) {
          j += delim.length;
          break;
        }
        if (!triple && ch != '`' && code[j] == '\n') break;
        j++;
      }
      final raw = code.substring(i, j);
      // JSON 属性键使用注解/类型色与字符串值区分
      if (isJson && ch == '"') {
        var k = j;
        while (k < n && (code[k] == ' ' || code[k] == '\t')) {
          k++;
        }
        emit(
          raw,
          k < n && code[k] == ':' ? _CodeTokenKind.type : _CodeTokenKind.string,
        );
      } else {
        emit(raw, _CodeTokenKind.string);
      }
      i = j;
      continue;
    }

    // 数字字面量（0x..., 整数、浮点、科学计数法）
    if (_isDigit(cu) && (i == 0 || !_isIdentPart(code.codeUnitAt(i - 1)))) {
      var j = i;
      if (ch == '0' &&
          j + 1 < n &&
          (code[j + 1] == 'x' || code[j + 1] == 'X')) {
        j += 2;
        while (j < n) {
          final hc = code.codeUnitAt(j);
          final isHex =
              (hc >= 48 && hc <= 57) ||
              (hc >= 65 && hc <= 70) ||
              (hc >= 97 && hc <= 102) ||
              hc == 95;
          if (!isHex) break;
          j++;
        }
      } else {
        while (j < n && (_isDigit(code.codeUnitAt(j)) || code[j] == '_')) {
          j++;
        }
        if (j + 1 < n && code[j] == '.' && _isDigit(code.codeUnitAt(j + 1))) {
          j++;
          while (j < n && (_isDigit(code.codeUnitAt(j)) || code[j] == '_')) {
            j++;
          }
        }
        if (j < n && (code[j] == 'e' || code[j] == 'E')) {
          var k = j + 1;
          if (k < n && (code[k] == '+' || code[k] == '-')) k++;
          if (k < n && _isDigit(code.codeUnitAt(k))) {
            j = k + 1;
            while (j < n && _isDigit(code.codeUnitAt(j))) {
              j++;
            }
          }
        }
      }
      emit(code.substring(i, j), _CodeTokenKind.number);
      i = j;
      continue;
    }

    // 标识符：关键字、内置类型、大驼峰类型、函数调用
    if (_isIdentStart(cu)) {
      var j = i + 1;
      while (j < n && _isIdentPart(code.codeUnitAt(j))) {
        j++;
      }
      final word = code.substring(i, j);
      final lookup = isSql ? word.toLowerCase() : word;
      if (keywords.contains(lookup)) {
        emit(word, _CodeTokenKind.keyword);
      } else if (_builtinTypes.contains(word) ||
          (word.length >= 2 &&
              _isUpper(word.codeUnitAt(0)) &&
              word.codeUnits.any((c) => c >= 97 && c <= 122))) {
        emit(word, _CodeTokenKind.type);
      } else if (j < n && code[j] == '(') {
        emit(word, _CodeTokenKind.function);
      } else {
        emit(word, _CodeTokenKind.plain);
      }
      i = j;
      continue;
    }

    plainBuf.write(ch);
    i++;
  }
  flushPlain();
  return spans;
}
