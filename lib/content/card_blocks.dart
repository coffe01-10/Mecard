import 'card_syntax.dart';
import 'image_mask.dart';

/// 图形化写卡画布支持的模块类型。
enum CardBlockKind {
  paragraph,
  heading,
  quote,
  bulletList,
  orderedList,
  choice,
  match,
  type,
  table,
  formula,
  code,
  image,
  mask,
  audio,
  speak,
  reference,
}

/// 选择题可编辑选项条目（保留原始行内卡片语法，支持无损二次编辑）。
class EditableChoiceOption {
  const EditableChoiceOption({required this.correct, required this.text});
  final bool correct;
  final String text;
}

/// 匹配题可编辑配对条目（保留左右两侧原始行内卡片语法）。
class EditableMatchPair {
  const EditableMatchPair({required this.left, required this.right});
  final String left;
  final String right;
}

/// 卡片的单块可视化数据模型。
///
/// 当块由源码解析得到且未经图形界面修改时，保留 [rawSource] 原样输出，
/// 确保用户在「图形写卡」与「语法源码」之间往返切换时，AI 生成或手写的复杂语法零损保留。
class CardBlock {
  CardBlock._({
    required this.id,
    required this.kind,
    this.rawSource,
    this.text = '',
    this.level = 1,
    this.items = const [],
    this.choiceOptions = const [],
    this.choiceMulti = false,
    this.choiceFixed = false,
    this.matchPairs = const [],
    this.matchFixed = false,
    this.typeAnswers = const [],
    this.typeHint = '',
    this.typeCaseSensitive = false,
    this.tableHeaders = const [],
    this.tableAlignments = const [],
    this.tableRows = const [],
    this.formulaTex = '',
    this.codeLanguage = '',
    this.codeBody = '',
    this.mediaId = '',
    this.maskData,
    this.audioLabel = '',
    this.speakLang = 'auto',
    this.speakRate = 1.0,
    this.referenceId = '',
    this.referenceLabel = '',
  });

  static int _idCounter = 0;
  static String nextId() => 'blk_${++_idCounter}';

  final String id;
  final CardBlockKind kind;
  final String? rawSource;
  String? _cachedSource;

  // 文本/标题/引用/列表
  final String text;
  final int level;
  final List<String> items;

  // 选择题
  final List<EditableChoiceOption> choiceOptions;
  final bool choiceMulti;
  final bool choiceFixed;

  // 匹配题
  final List<EditableMatchPair> matchPairs;
  final bool matchFixed;

  // 拼写题
  final List<String> typeAnswers;
  final String typeHint;
  final bool typeCaseSensitive;

  // 表格
  final List<String> tableHeaders;
  final List<TableAlignment> tableAlignments;
  final List<List<String>> tableRows;

  // 公式
  final String formulaTex;

  // 代码块
  final String codeLanguage;
  final String codeBody;

  // 图片 / 遮挡 / 音频 / 朗读 / 引用
  final String mediaId;
  final ImageMaskData? maskData;
  final String audioLabel;
  final String speakLang;
  final double speakRate;
  final String referenceId;
  final String referenceLabel;

  /// 是否为文本流类块（支持原位富文本编辑与块样式切换）。
  bool get isTextual =>
      kind == CardBlockKind.paragraph ||
      kind == CardBlockKind.heading ||
      kind == CardBlockKind.quote ||
      kind == CardBlockKind.bulletList ||
      kind == CardBlockKind.orderedList;

  /// 面向用户的块类型中文名称。
  String get displayLabel => switch (kind) {
    CardBlockKind.paragraph => '文字段落',
    CardBlockKind.heading => '标题 H$level',
    CardBlockKind.quote => '引用',
    CardBlockKind.bulletList => '无序列表',
    CardBlockKind.orderedList => '有序列表',
    CardBlockKind.choice => choiceMulti ? '多选题' : '单选题',
    CardBlockKind.match => '匹配题',
    CardBlockKind.type => '拼写题',
    CardBlockKind.table => '表格',
    CardBlockKind.formula => '数学公式',
    CardBlockKind.code =>
      codeLanguage.isEmpty ? '代码块' : '代码 · ${codeLanguage.toUpperCase()}',
    CardBlockKind.image => '图片',
    CardBlockKind.mask => '图片遮挡',
    CardBlockKind.audio => '音频',
    CardBlockKind.speak => '语音朗读',
    CardBlockKind.reference => '引用卡片',
  };

  factory CardBlock.paragraph(String text, {String? id, String? rawSource}) =>
      CardBlock._(
        id: id ?? nextId(),
        kind: CardBlockKind.paragraph,
        text: text,
        rawSource: rawSource,
      );

  factory CardBlock.heading({
    required int level,
    required String text,
    String? id,
    String? rawSource,
  }) => CardBlock._(
    id: id ?? nextId(),
    kind: CardBlockKind.heading,
    level: level.clamp(1, 4),
    text: text,
    rawSource: rawSource,
  );

  factory CardBlock.quote(String text, {String? id, String? rawSource}) =>
      CardBlock._(
        id: id ?? nextId(),
        kind: CardBlockKind.quote,
        text: text,
        rawSource: rawSource,
      );

  factory CardBlock.bulletList(
    List<String> items, {
    String? id,
    String? rawSource,
  }) => CardBlock._(
    id: id ?? nextId(),
    kind: CardBlockKind.bulletList,
    items: List.unmodifiable(items),
    text: items.join('\n'),
    rawSource: rawSource,
  );

  factory CardBlock.orderedList(
    List<String> items, {
    String? id,
    String? rawSource,
  }) => CardBlock._(
    id: id ?? nextId(),
    kind: CardBlockKind.orderedList,
    items: List.unmodifiable(items),
    text: items.join('\n'),
    rawSource: rawSource,
  );

  factory CardBlock.choice({
    required List<EditableChoiceOption> options,
    bool multi = false,
    bool fixed = false,
    String? id,
    String? rawSource,
  }) => CardBlock._(
    id: id ?? nextId(),
    kind: CardBlockKind.choice,
    choiceOptions: List.unmodifiable(options),
    choiceMulti: multi,
    choiceFixed: fixed,
    rawSource: rawSource,
  );

  factory CardBlock.match({
    required List<EditableMatchPair> pairs,
    bool fixed = false,
    String? id,
    String? rawSource,
  }) => CardBlock._(
    id: id ?? nextId(),
    kind: CardBlockKind.match,
    matchPairs: List.unmodifiable(pairs),
    matchFixed: fixed,
    rawSource: rawSource,
  );

  factory CardBlock.type({
    required List<String> answers,
    String hint = '',
    bool caseSensitive = false,
    String? id,
    String? rawSource,
  }) => CardBlock._(
    id: id ?? nextId(),
    kind: CardBlockKind.type,
    typeAnswers: List.unmodifiable(answers),
    typeHint: hint,
    typeCaseSensitive: caseSensitive,
    rawSource: rawSource,
  );

  factory CardBlock.table({
    required List<String> headers,
    required List<TableAlignment> alignments,
    required List<List<String>> rows,
    String? id,
    String? rawSource,
  }) => CardBlock._(
    id: id ?? nextId(),
    kind: CardBlockKind.table,
    tableHeaders: List<String>.unmodifiable(headers),
    tableAlignments: List<TableAlignment>.unmodifiable(alignments),
    tableRows: List<List<String>>.unmodifiable([
      for (final r in rows) List<String>.unmodifiable(r),
    ]),
    rawSource: rawSource,
  );

  factory CardBlock.formula(String tex, {String? id, String? rawSource}) =>
      CardBlock._(
        id: id ?? nextId(),
        kind: CardBlockKind.formula,
        formulaTex: tex,
        rawSource: rawSource,
      );

  factory CardBlock.code({
    required String code,
    String language = '',
    String? id,
    String? rawSource,
  }) => CardBlock._(
    id: id ?? nextId(),
    kind: CardBlockKind.code,
    codeLanguage: language,
    codeBody: code,
    rawSource: rawSource,
  );

  factory CardBlock.image(String mediaId, {String? id, String? rawSource}) =>
      CardBlock._(
        id: id ?? nextId(),
        kind: CardBlockKind.image,
        mediaId: mediaId,
        rawSource: rawSource,
      );

  factory CardBlock.mask(ImageMaskData data, {String? id, String? rawSource}) =>
      CardBlock._(
        id: id ?? nextId(),
        kind: CardBlockKind.mask,
        mediaId: data.mediaId,
        maskData: data,
        rawSource: rawSource,
      );

  factory CardBlock.audio({
    required String mediaId,
    String label = '',
    String? id,
    String? rawSource,
  }) => CardBlock._(
    id: id ?? nextId(),
    kind: CardBlockKind.audio,
    mediaId: mediaId,
    audioLabel: label,
    rawSource: rawSource,
  );

  factory CardBlock.speak({
    required String text,
    String lang = 'auto',
    double rate = 1.0,
    String? id,
    String? rawSource,
  }) => CardBlock._(
    id: id ?? nextId(),
    kind: CardBlockKind.speak,
    text: text,
    speakLang: lang,
    speakRate: rate,
    rawSource: rawSource,
  );

  factory CardBlock.reference({
    required String cardId,
    String label = '',
    String? id,
    String? rawSource,
  }) => CardBlock._(
    id: id ?? nextId(),
    kind: CardBlockKind.reference,
    referenceId: cardId,
    referenceLabel: label,
    rawSource: rawSource,
  );

  /// 提取文本类块用于编辑器输入框展示的纯正文文本。
  String get editableText => switch (kind) {
    CardBlockKind.bulletList || CardBlockKind.orderedList => items.join('\n'),
    _ => text,
  };

  /// 使用最新编辑文本生成更新后的同 ID 块（清除 rawSource，改走标准序列化）。
  CardBlock withEditedText(String nextText) => switch (kind) {
    CardBlockKind.paragraph => CardBlock.paragraph(nextText, id: id),
    CardBlockKind.heading => CardBlock.heading(
      level: level,
      text: nextText,
      id: id,
    ),
    CardBlockKind.quote => CardBlock.quote(nextText, id: id),
    CardBlockKind.bulletList => CardBlock.bulletList(
      nextText.split('\n'),
      id: id,
    ),
    CardBlockKind.orderedList => CardBlock.orderedList(
      nextText.split('\n'),
      id: id,
    ),
    _ => this,
  };

  /// 在文本类块之间一键切换样式（正文 / H1~H3 / 引用 / 无序列表 / 有序列表）。
  CardBlock convertTextStyle(CardBlockKind nextKind, {int nextLevel = 1}) {
    final content = editableText;
    return switch (nextKind) {
      CardBlockKind.paragraph => CardBlock.paragraph(content, id: id),
      CardBlockKind.heading => CardBlock.heading(
        level: nextLevel,
        text: content.replaceAll('\n', ' ').trim(),
        id: id,
      ),
      CardBlockKind.quote => CardBlock.quote(content, id: id),
      CardBlockKind.bulletList => CardBlock.bulletList(
        content.split('\n'),
        id: id,
      ),
      CardBlockKind.orderedList => CardBlock.orderedList(
        content.split('\n'),
        id: id,
      ),
      _ => this,
    };
  }

  /// 将当前块序列化回标准 Mecard 卡片语法（不可变块结果懒缓存，后续调用 O(1) 返回）。
  String toSource() {
    if (rawSource != null) return rawSource!;
    final cached = _cachedSource;
    if (cached != null) return cached;
    return _cachedSource = _computeSource();
  }

  String _computeSource() {
    switch (kind) {
      case CardBlockKind.paragraph:
        final trimmed = text.trimRight();
        return trimmed.contains('---') ? escapeAnswerLines(trimmed) : trimmed;
      case CardBlockKind.heading:
        final cleaned = text.replaceAll('\n', ' ').trim();
        if (cleaned.isEmpty) return '';
        return '${'#' * level.clamp(1, 4)} $cleaned';
      case CardBlockKind.quote:
        final lines = text.split('\n');
        if (lines.every((l) => l.trim().isEmpty)) return '';
        return lines.map((l) => l.isEmpty ? '>' : '> $l').join('\n');
      case CardBlockKind.bulletList:
        final valid = [
          for (final item in items)
            if (item.trim().isNotEmpty) '- ${item.trimRight()}',
        ];
        return valid.join('\n');
      case CardBlockKind.orderedList:
        final valid = [
          for (final item in items)
            if (item.trim().isNotEmpty) item.trimRight(),
        ];
        return [for (var i = 0; i < valid.length; i++) '${i + 1}. ${valid[i]}']
            .join('\n');
      case CardBlockKind.choice:
        final flags = [
          if (choiceMulti) 'multi',
          if (choiceFixed) 'fixed',
        ].join(' ');
        final buf = StringBuffer(
          flags.isEmpty ? ':::choice\n' : ':::choice $flags\n',
        );
        for (final option in choiceOptions) {
          buf.writeln(
            '${option.correct ? '*' : '-'} ${option.text.replaceAll('\n', ' ').trim()}',
          );
        }
        buf.write(':::');
        return buf.toString();
      case CardBlockKind.match:
        final buf = StringBuffer(
          matchFixed ? ':::match fixed\n' : ':::match\n',
        );
        for (final pair in matchPairs) {
          buf.writeln(
            '${pair.left.replaceAll('\n', ' ').trim()} => ${pair.right.replaceAll('\n', ' ').trim()}',
          );
        }
        buf.write(':::');
        return buf.toString();
      case CardBlockKind.type:
        return formatTypeMarkup(
          typeAnswers,
          hint: typeHint,
          caseSensitive: typeCaseSensitive,
        );
      case CardBlockKind.table:
        final cols = tableHeaders.length;
        if (cols == 0) return '';
        String escapeCell(String s) =>
            s.replaceAll('\n', ' ').trim().replaceAll('|', r'\|');
        String alignCell(TableAlignment align) => switch (align) {
          TableAlignment.center => ':---:',
          TableAlignment.right => '---:',
          TableAlignment.left => '---',
        };
        final buf = StringBuffer();
        buf.writeln(
          '| ${[for (var c = 0; c < cols; c++) escapeCell(tableHeaders[c])].join(' | ')} |',
        );
        buf.writeln(
          '| ${[for (var c = 0; c < cols; c++) alignCell(c < tableAlignments.length ? tableAlignments[c] : TableAlignment.left)].join(' | ')} |',
        );
        for (final row in tableRows) {
          final cells = [
            for (var c = 0; c < cols; c++)
              escapeCell(c < row.length ? row[c] : ''),
          ];
          buf.writeln('| ${cells.join(' | ')} |');
        }
        return buf.toString().trimRight();
      case CardBlockKind.formula:
        final tex = formulaTex.trim();
        if (tex.isEmpty) return '';
        return tex.contains('\n') ? '\$\$\n$tex\n\$\$' : '\$\$$tex\$\$';
      case CardBlockKind.code:
        final lang = codeLanguage.trim().replaceAll(_whitespaceRe, '');
        var fenceLen = 3;
        for (final m in _backtickRunRe.allMatches(codeBody)) {
          if (m[0]!.length >= fenceLen) fenceLen = m[0]!.length + 1;
        }
        final fence = '`' * fenceLen;
        return '$fence$lang\n$codeBody\n$fence';
      case CardBlockKind.image:
        return formatImageMarkup(mediaId);
      case CardBlockKind.mask:
        return maskData?.toMarkup() ?? formatImageMarkup(mediaId);
      case CardBlockKind.audio:
        return formatAudioMarkup(mediaId, label: audioLabel);
      case CardBlockKind.speak:
        return formatSpeakMarkup(
          text,
          lang: speakLang,
          speed: (speakRate - 1.0).abs() >= 0.05 ? speakRate : null,
        );
      case CardBlockKind.reference:
        return formatCardRefMarkup(referenceId, label: referenceLabel);
    }
  }
}

/// 卡片双面块级文档：正面（题面）与背面（解答）。
class CardDocument {
  CardDocument({
    required this.front,
    required this.back,
    required this.hasBack,
  });

  final List<CardBlock> front;
  final List<CardBlock> back;
  final bool hasBack;
  String? _cachedSource;
  bool? _cachedReversible;

  static const _maxParseCache = 64;
  static const _maxCachedSourceLength = 32768;
  static final _parseCache = <String, CardDocument>{};

  /// 解析 Mecard 卡片源码为可图形化编辑的块级文档（带不可变有界缓存）。
  factory CardDocument.parse(String source) {
    final hit = _parseCache[source];
    if (hit != null) return hit;
    final normalized = source.contains('\r')
        ? source.replaceAll('\r\n', '\n').replaceAll('\r', '\n')
        : source;
    final split = _splitTopLevelAnswerLine(normalized);
    final frontBlocks = List<CardBlock>.unmodifiable(_parseSide(split.front));
    final backBlocks = split.hasBack
        ? List<CardBlock>.unmodifiable(_parseSide(split.back))
        : const <CardBlock>[];
    final doc = CardDocument(
      front: frontBlocks,
      back: backBlocks,
      hasBack: split.hasBack,
    );
    if (source.length <= _maxCachedSourceLength) {
      if (_parseCache.length >= _maxParseCache) {
        final keys = _parseCache.keys.take(16).toList(growable: false);
        for (final k in keys) {
          _parseCache.remove(k);
        }
      }
      _parseCache[source] = doc;
    }
    return doc;
  }

  /// 序列化回标准 Mecard 卡片源码（不可变文档懒缓存，重复访问 O(1)）。
  String toSource() {
    final cached = _cachedSource;
    if (cached != null) return cached;
    final frontText = _joinBlocks(front);
    if (!hasBack) return _cachedSource = frontText;
    final backText = _joinBlocks(back);
    if (frontText.isEmpty && backText.isEmpty) return _cachedSource = '---';
    if (frontText.isEmpty) return _cachedSource = '---\n$backText';
    if (backText.isEmpty) return _cachedSource = '$frontText\n---';
    return _cachedSource = '$frontText\n---\n$backText';
  }

  /// 互换题面与解答。
  CardDocument swapFrontBack() => hasBack
      ? CardDocument(front: [...back], back: [...front], hasBack: true)
      : this;

  /// 计算整张卡片下一个尚未使用的挖空编号（至少为 1）。
  int nextClozeGroup() {
    var maxGroup = 0;
    void scan(String s) {
      if (!s.contains('{{')) return;
      for (final m in _ankiClozeRe.allMatches(s)) {
        final n = int.tryParse(m[1]!) ?? 0;
        if (n > maxGroup) maxGroup = n;
      }
      if (maxGroup == 0 && _shorthandClozeRe.hasMatch(s)) {
        maxGroup = 1;
      }
    }

    for (final b in front) {
      scan(b.toSource());
    }
    for (final b in back) {
      scan(b.toSource());
    }
    return maxGroup + 1;
  }

  /// 是否同时具备非空正面与非空背面（O(块数) 纳秒级零分配判定，免去整卡重新解析）。
  bool get hasReversibleSides {
    final cached = _cachedReversible;
    if (cached != null) return cached;
    if (!hasBack) return _cachedReversible = false;
    var hasFront = false;
    for (final b in front) {
      if (_firstNonWs(b.toSource()) >= 0) {
        hasFront = true;
        break;
      }
    }
    if (!hasFront) return _cachedReversible = false;
    for (final b in back) {
      if (_firstNonWs(b.toSource()) >= 0) return _cachedReversible = true;
    }
    return _cachedReversible = false;
  }

  static String _joinBlocks(List<CardBlock> blocks) {
    if (blocks.isEmpty) return '';
    StringBuffer? buf;
    String? first;
    for (final b in blocks) {
      final s = b.toSource();
      if (_firstNonWs(s) < 0) continue;
      if (first == null) {
        first = s;
      } else {
        buf ??= StringBuffer(first);
        buf
          ..write('\n\n')
          ..write(s);
      }
    }
    if (buf != null) return buf.toString();
    return first ?? '';
  }
}

final _whitespaceRe = RegExp(r'\s+');
final _backtickRunRe = RegExp(r'`{3,}');
final _ankiClozeRe = RegExp(r'\{\{c(\d+)::', caseSensitive: false);
final _shorthandClozeRe = RegExp(
  r'\{\{(?!type\b)[^\}\n]+\}\}',
  caseSensitive: false,
);
final _choiceOptionRe = RegExp(
  r'^\s*(?:([*-])\s+\[([xX ])\][ \t]+|([*-])[ \t]+)(.+)$',
);
final _containerOpenRe = RegExp(
  r'^[ \t]{0,3}:::[ \t]*([A-Za-z]+)(?:[ \t]+([^\n]*))?[ \t]*$',
);
final _containerCloseRe = RegExp(r'^[ \t]{0,3}:::[ \t]*$');
final _standaloneMediaRe = RegExp(
  r'^!\[((?:\\.|[^\]\n])*)\]\((media|mask|audio|tts):([^)\n]*)\)$',
);
final _standaloneCardRefRe = RegExp(
  r'^\[((?:\\.|[^\]\n])*)\]\(card:([^)\s\n]+)\)$',
);
final _standaloneTypeRe = RegExp(
  r'^\{\{type(?:[,\s]+([A-Za-z0-9_,-]+))?::(.+)\}\}$',
  caseSensitive: false,
);

/// 返回首个非空白字符索引；全空白行返回 -1（零字符串分配）。
int _firstNonWs(String s) {
  final n = s.length;
  for (var i = 0; i < n; i++) {
    final c = s.codeUnitAt(i);
    if (c != 0x20 && c != 0x09 && c != 0x0d) return i;
  }
  return -1;
}

/// 返回末尾去空白后的结束下标（不包含末尾空格/Tab/\r）。
int _lastNonWsEnd(String s, int start) {
  var end = s.length;
  while (end > start) {
    final c = s.codeUnitAt(end - 1);
    if (c != 0x20 && c != 0x09 && c != 0x0d) break;
    end--;
  }
  return end;
}

/// 零正则判断表格分隔单元格（`:?-{3,}:?`）。
bool _isTableSepCell(String cell) {
  final start = _firstNonWs(cell);
  if (start < 0) return false;
  var s = start;
  var e = _lastNonWsEnd(cell, start);
  if (e - s < 3) return false;
  if (cell.codeUnitAt(s) == 0x3a) s++; // ':'
  if (e > s && cell.codeUnitAt(e - 1) == 0x3a) e--; // ':'
  if (e - s < 3) return false;
  for (var i = s; i < e; i++) {
    if (cell.codeUnitAt(i) != 0x2d) return false; // '-'
  }
  return true;
}

/// 零拷贝快速检测行首围栏（0~3 空格/Tab + >=3 个 `` ` `` 或 `~`）。
({int ch, int len, String lang})? _matchFenceOpen(String line) {
  final n = line.length;
  var p = 0;
  while (p < n &&
      p < 3 &&
      (line.codeUnitAt(p) == 0x20 || line.codeUnitAt(p) == 0x09)) {
    p++;
  }
  if (p + 2 >= n) return null;
  final c = line.codeUnitAt(p);
  if (c != 0x60 && c != 0x7e) return null; // '`' or '~'
  var end = p + 1;
  while (end < n && line.codeUnitAt(end) == c) {
    end++;
  }
  final len = end - p;
  if (len < 3) return null;
  return (ch: c, len: len, lang: line.substring(end).trim());
}

bool _isFenceClose(String line, int fenceChar, int fenceLen) {
  var start = 0;
  var end = line.length;
  while (start < end &&
      (line.codeUnitAt(start) == 0x20 || line.codeUnitAt(start) == 0x09)) {
    start++;
  }
  while (end > start &&
      (line.codeUnitAt(end - 1) == 0x20 || line.codeUnitAt(end - 1) == 0x09)) {
    end--;
  }
  if (end - start < fenceLen) return false;
  for (var i = start; i < end; i++) {
    if (line.codeUnitAt(i) != fenceChar) return false;
  }
  return true;
}

bool _isAnswerSeparatorLine(String text, int start, int end) {
  var s = start;
  var e = end;
  while (s < e && (text.codeUnitAt(s) == 0x20 || text.codeUnitAt(s) == 0x09)) {
    s++;
  }
  while (e > s &&
      (text.codeUnitAt(e - 1) == 0x20 || text.codeUnitAt(e - 1) == 0x09)) {
    e--;
  }
  return e - s == 3 &&
      text.codeUnitAt(s) == 0x2d &&
      text.codeUnitAt(s + 1) == 0x2d &&
      text.codeUnitAt(s + 2) == 0x2d;
}

/// 顶层 `---` 分隔线拆分，严格跳过围栏代码块与 `:::...:::` 容器块内部。
({String front, String back, bool hasBack}) _splitTopLevelAnswerLine(
  String text,
) {
  if (!text.contains('---')) {
    return (front: text, back: '', hasBack: false);
  }
  var pos = 0;
  var fenceChar = 0;
  var fenceLen = 0;
  var inContainer = false;
  final total = text.length;

  while (pos <= total) {
    final nl = text.indexOf('\n', pos);
    final lineEnd = nl == -1 ? total : nl;
    final line = text.substring(pos, lineEnd);

    if (fenceChar != 0) {
      if (_isFenceClose(line, fenceChar, fenceLen)) {
        fenceChar = 0;
        fenceLen = 0;
      }
    } else if (inContainer) {
      if (_containerCloseRe.hasMatch(line)) {
        inContainer = false;
      }
    } else {
      if (_isAnswerSeparatorLine(text, pos, lineEnd)) {
        final front = text.substring(0, pos).trimRight();
        final back = nl == -1 ? '' : text.substring(nl + 1).trimLeft();
        return (front: front, back: back, hasBack: true);
      }
      final first = pos < lineEnd ? text.codeUnitAt(pos) : 0;
      if (first == 0x60 || first == 0x7e || first == 0x20 || first == 0x09) {
        final fence = _matchFenceOpen(line);
        if (fence != null) {
          fenceChar = fence.ch;
          fenceLen = fence.len;
        }
      }
      if (fenceChar == 0 && _containerOpenRe.hasMatch(line)) {
        inContainer = true;
      }
    }

    if (nl == -1) break;
    pos = nl + 1;
  }
  return (front: text, back: '', hasBack: false);
}

String _joinLines(List<String> lines, int start, int end) {
  if (end <= start) return '';
  if (end - start == 1) return lines[start];
  final buf = StringBuffer(lines[start]);
  for (var i = start + 1; i < end; i++) {
    buf
      ..write('\n')
      ..write(lines[i]);
  }
  return buf.toString();
}

bool _isBlankLine(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c != 0x20 && c != 0x09 && c != 0x0d) return false;
  }
  return true;
}

/// 快速解析 Markdown 标题行（`# ~ ####`）。
({int level, String text})? _matchMdHeading(String trimmed) {
  final n = trimmed.length;
  if (n < 3 || trimmed.codeUnitAt(0) != 0x23) return null; // '#'
  var level = 0;
  while (level < n && level < 4 && trimmed.codeUnitAt(level) == 0x23) {
    level++;
  }
  if (level >= n) return null;
  final sep = trimmed.codeUnitAt(level);
  if (sep != 0x20 && sep != 0x09) return null;
  var start = level + 1;
  while (start < n &&
      (trimmed.codeUnitAt(start) == 0x20 ||
          trimmed.codeUnitAt(start) == 0x09)) {
    start++;
  }
  var end = n;
  while (end > start && trimmed.codeUnitAt(end - 1) == 0x23) {
    end--;
  }
  while (end > start &&
      (trimmed.codeUnitAt(end - 1) == 0x20 ||
          trimmed.codeUnitAt(end - 1) == 0x09)) {
    end--;
  }
  if (end <= start) return null;
  return (level: level, text: trimmed.substring(start, end));
}

/// 快速解析引用行（`>`）。
String? _matchMdQuote(String line) {
  final n = line.length;
  var p = 0;
  while (p < n &&
      p < 3 &&
      (line.codeUnitAt(p) == 0x20 || line.codeUnitAt(p) == 0x09)) {
    p++;
  }
  if (p >= n || line.codeUnitAt(p) != 0x3e) return null; // '>'
  p++;
  if (p < n && (line.codeUnitAt(p) == 0x20 || line.codeUnitAt(p) == 0x09)) {
    p++;
  }
  return line.substring(p);
}

/// 快速解析无序列表行（`- ` / `* ` / `+ `）。
String? _matchMdBullet(String line) {
  final n = line.length;
  var p = 0;
  while (p < n &&
      p < 3 &&
      (line.codeUnitAt(p) == 0x20 || line.codeUnitAt(p) == 0x09)) {
    p++;
  }
  if (p + 2 >= n) return null;
  final marker = line.codeUnitAt(p);
  if (marker != 0x2d && marker != 0x2a && marker != 0x2b) return null;
  final sep = line.codeUnitAt(p + 1);
  if (sep != 0x20 && sep != 0x09) return null;
  var start = p + 2;
  while (start < n &&
      (line.codeUnitAt(start) == 0x20 || line.codeUnitAt(start) == 0x09)) {
    start++;
  }
  return start < n ? line.substring(start) : null;
}

/// 快速解析有序列表行（`1. `）。
String? _matchMdOrdered(String line) {
  final n = line.length;
  var p = 0;
  while (p < n &&
      p < 3 &&
      (line.codeUnitAt(p) == 0x20 || line.codeUnitAt(p) == 0x09)) {
    p++;
  }
  final digitStart = p;
  while (p < n && line.codeUnitAt(p) >= 0x30 && line.codeUnitAt(p) <= 0x39) {
    p++;
  }
  if (p == digitStart || p + 2 >= n || line.codeUnitAt(p) != 0x2e) return null;
  final sep = line.codeUnitAt(p + 1);
  if (sep != 0x20 && sep != 0x09) return null;
  var start = p + 2;
  while (start < n &&
      (line.codeUnitAt(start) == 0x20 || line.codeUnitAt(start) == 0x09)) {
    start++;
  }
  return start < n ? line.substring(start) : null;
}

({CardBlock block, int nextLine})? _tryParseContainerBlock(
  List<String> lines,
  int startLine,
) {
  final open = _containerOpenRe.firstMatch(lines[startLine]);
  if (open == null) return null;
  final kind = open[1]!.toLowerCase();
  if (kind != 'choice' && kind != 'match') return null;
  final rawParams = (open[2] ?? '').trim();
  final params = rawParams.isEmpty
      ? const <String>[]
      : rawParams
            .toLowerCase()
            .split(RegExp(r'[\s,]+'))
            .where((e) => e.isNotEmpty)
            .toList();

  var closeLine = -1;
  for (var j = startLine + 1; j < lines.length; j++) {
    if (_containerCloseRe.hasMatch(lines[j])) {
      closeLine = j;
      break;
    }
  }
  if (closeLine < 0) return null;
  final raw = _joinLines(lines, startLine, closeLine + 1);
  if (kind == 'choice') {
    final options = <EditableChoiceOption>[];
    for (var j = startLine + 1; j < closeLine; j++) {
      final optLine = lines[j];
      if (_isBlankLine(optLine)) continue;
      final om = _choiceOptionRe.firstMatch(optLine);
      if (om == null) return null;
      final correct = om[2] != null
          ? om[2]!.toLowerCase() == 'x'
          : om[3] == '*';
      options.add(EditableChoiceOption(correct: correct, text: om[4]!.trim()));
    }
    if (options.length < 2 || !options.any((o) => o.correct)) return null;
    return (
      block: CardBlock.choice(
        options: options,
        multi: params.contains('multi'),
        fixed: params.contains('fixed'),
        rawSource: raw,
      ),
      nextLine: closeLine + 1,
    );
  }
  final pairs = <EditableMatchPair>[];
  for (var j = startLine + 1; j < closeLine; j++) {
    final pLine = lines[j];
    if (_isBlankLine(pLine)) continue;
    final sep = pLine.indexOf('=>');
    if (sep <= 0) return null;
    final left = pLine.substring(0, sep).trim();
    final right = pLine.substring(sep + 2).trim();
    if (left.isEmpty || right.isEmpty) return null;
    pairs.add(EditableMatchPair(left: left, right: right));
  }
  if (pairs.length < 2) return null;
  return (
    block: CardBlock.match(
      pairs: pairs,
      fixed: params.contains('fixed'),
      rawSource: raw,
    ),
    nextLine: closeLine + 1,
  );
}

CardBlock? _tryParseStandaloneInlineBlock(String line) {
  final trimmed = line.trim();
  if (trimmed.isEmpty) return null;
  final first = trimmed.codeUnitAt(0);

  // 1. 媒体 / 遮挡 / 音频 / 朗读：`![...](media:|mask:|audio:|tts:...)`
  if (first == 0x21) {
    final m = _standaloneMediaRe.firstMatch(trimmed);
    if (m == null) return null;
    final label = _unescapeBasic(m[1]!);
    final scheme = m[2]!.toLowerCase();
    final rest = m[3]!.trim();
    switch (scheme) {
      case 'media':
        if (rest.isEmpty) return null;
        return CardBlock.image(rest, rawSource: line);
      case 'mask':
        final hash = rest.indexOf('#');
        if (hash <= 0) return null;
        final id = rest.substring(0, hash).trim();
        final body = rest.substring(hash + 1).trim();
        final parsed = ImageMaskData.parse(params: ['id/$id'], body: body);
        if (parsed.data == null) return null;
        return CardBlock.mask(parsed.data!, rawSource: line);
      case 'audio':
        if (rest.isEmpty) return null;
        return CardBlock.audio(mediaId: rest, label: label, rawSource: line);
      case 'tts':
        if (label.trim().isEmpty) return null;
        var spec = rest;
        final qIdx = spec.indexOf('?');
        if (qIdx >= 0) spec = spec.substring(0, qIdx).trim();
        var lang = spec;
        var rate = 1.0;
        final atIdx = spec.lastIndexOf('@');
        if (atIdx >= 0) {
          final parsedRate = double.tryParse(spec.substring(atIdx + 1).trim());
          if (parsedRate != null) {
            lang = spec.substring(0, atIdx).trim();
            rate = parsedRate.clamp(0.5, 1.5);
          }
        }
        return CardBlock.speak(
          text: label.trim(),
          lang: lang.isEmpty ? 'auto' : lang,
          rate: rate,
          rawSource: line,
        );
    }
  }

  // 2. 卡片引用：`[label](card:id)`
  if (first == 0x5b) {
    final m = _standaloneCardRefRe.firstMatch(trimmed);
    if (m == null) return null;
    final label = _unescapeBasic(m[1]!);
    final id = m[2]!.trim();
    if (id.isEmpty) return null;
    return CardBlock.reference(cardId: id, label: label, rawSource: line);
  }

  // 3. 拼写题：`{{type[,case]::答案1|答案2[::提示]}}`
  if (first == 0x7b) {
    final m = _standaloneTypeRe.firstMatch(trimmed);
    if (m == null) return null;
    final flagsRaw = (m[1] ?? '').toLowerCase();
    final caseSensitive = flagsRaw.split(RegExp(r'[,\s]+')).contains('case');
    final rest = m[2]!;
    // 按首个顶层 `::` 拆分答案与提示
    var splitIdx = -1;
    for (var i = 0; i + 1 < rest.length; i++) {
      if (rest[i] == '\\') {
        i++;
        continue;
      }
      if (rest[i] == ':' && rest[i + 1] == ':') {
        splitIdx = i;
        break;
      }
    }
    final ansRaw = splitIdx >= 0 ? rest.substring(0, splitIdx) : rest;
    final hint = splitIdx >= 0
        ? _unescapeBasic(rest.substring(splitIdx + 2)).trim()
        : '';
    final answers = _splitEscapedPipe(ansRaw)
        .map(_unescapeBasic)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (answers.isEmpty) return null;
    return CardBlock.type(
      answers: answers,
      hint: hint,
      caseSensitive: caseSensitive,
      rawSource: line,
    );
  }

  return null;
}

List<CardBlock> _parseSide(String side) {
  final blocks = <CardBlock>[];
  final lines = side.split('\n');
  var i = 0;

  while (i < lines.length) {
    final line = lines[i];
    final firstIdx = _firstNonWs(line);
    if (firstIdx < 0) {
      i++;
      continue;
    }
    final firstCu = line.codeUnitAt(firstIdx);

    // 1. 围栏代码块
    if (firstCu == 0x60 || firstCu == 0x7e) {
      final fence = _matchFenceOpen(line);
      if (fence != null) {
        final startLine = i;
        i++;
        final bodyStart = i;
        while (i < lines.length) {
          if (_isFenceClose(lines[i], fence.ch, fence.len)) {
            final bodyEnd = i;
            i++;
            blocks.add(
              CardBlock.code(
                language: fence.lang,
                code: _joinLines(lines, bodyStart, bodyEnd),
                rawSource: _joinLines(lines, startLine, i),
              ),
            );
            break;
          }
          i++;
        }
        if (i == lines.length &&
            (blocks.isEmpty || blocks.last.kind != CardBlockKind.code)) {
          blocks.add(
            CardBlock.code(
              language: fence.lang,
              code: _joinLines(lines, bodyStart, i),
              rawSource: _joinLines(lines, startLine, i),
            ),
          );
        }
        continue;
      }
    }

    // 2. 容器块 :::choice / :::match ... :::
    if (firstCu == 0x3a) {
      final parsedContainer = _tryParseContainerBlock(lines, i);
      if (parsedContainer != null) {
        blocks.add(parsedContainer.block);
        i = parsedContainer.nextLine;
        continue;
      }
    }

    // 3. 独立块级公式 $$...$$ 或 \[...\]
    if ((firstCu == 0x24 || firstCu == 0x5c) && firstIdx + 1 < line.length) {
      final secondCu = line.codeUnitAt(firstIdx + 1);
      if ((firstCu == 0x24 && secondCu == 0x24) ||
          (firstCu == 0x5c && secondCu == 0x5b)) {
        final isDollar = firstCu == 0x24;
        final closeMarker = isDollar ? r'$$' : r'\]';
        final trimmed = line.trim();
        final startLine = i;
        if (trimmed.length >= 4 && trimmed.endsWith(closeMarker)) {
          final tex = trimmed.substring(2, trimmed.length - 2).trim();
          if (tex.isNotEmpty) {
            blocks.add(CardBlock.formula(tex, rawSource: line));
            i++;
            continue;
          }
        } else {
          var j = i + 1;
          while (j < lines.length && !lines[j].trim().endsWith(closeMarker)) {
            j++;
          }
          if (j < lines.length) {
            final raw = _joinLines(lines, startLine, j + 1);
            final inner = raw.trim();
            final tex = inner.substring(2, inner.length - 2).trim();
            if (tex.isNotEmpty) {
              blocks.add(CardBlock.formula(tex, rawSource: raw));
              i = j + 1;
              continue;
            }
          }
        }
      }
    }

    // 4. 独立单行媒体 / 遮挡 / 音频 / 朗读 / 引用 / 拼写块
    if (firstCu == 0x21 || firstCu == 0x5b || firstCu == 0x7b) {
      final inlineBlock = _tryParseStandaloneInlineBlock(line);
      if (inlineBlock != null) {
        blocks.add(inlineBlock);
        i++;
        continue;
      }
    }

    // 5. Markdown 表格
    if (i + 1 < lines.length &&
        line.contains('|') &&
        lines[i + 1].contains('|')) {
      final parsedTable = _tryParseTableBlock(lines, i);
      if (parsedTable != null) {
        blocks.add(parsedTable.block);
        i = parsedTable.nextLine;
        continue;
      }
    }

    // 6. Markdown 标题 (# ~ ####)
    if (firstCu == 0x23) {
      final heading = _matchMdHeading(line.trim());
      if (heading != null) {
        blocks.add(
          CardBlock.heading(
            level: heading.level,
            text: heading.text,
            rawSource: line,
          ),
        );
        i++;
        continue;
      }
    }

    // 7. Markdown 引用块 (> ...)
    if (firstCu == 0x3e) {
      final firstQuote = _matchMdQuote(line);
      if (firstQuote != null) {
        final startLine = i;
        final qLines = <String>[firstQuote];
        i++;
        while (i < lines.length) {
          final q = _matchMdQuote(lines[i]);
          if (q == null) break;
          qLines.add(q);
          i++;
        }
        blocks.add(
          CardBlock.quote(
            qLines.join('\n'),
            rawSource: _joinLines(lines, startLine, i),
          ),
        );
        continue;
      }
    }

    // 8. 无序列表
    if (firstCu == 0x2d || firstCu == 0x2a || firstCu == 0x2b) {
      final firstBullet = _matchMdBullet(line);
      if (firstBullet != null) {
        final startLine = i;
        final items = <String>[firstBullet];
        i++;
        while (i < lines.length) {
          final b = _matchMdBullet(lines[i]);
          if (b == null) break;
          items.add(b);
          i++;
        }
        blocks.add(
          CardBlock.bulletList(
            items,
            rawSource: _joinLines(lines, startLine, i),
          ),
        );
        continue;
      }
    }

    // 9. 有序列表
    if (firstCu >= 0x30 && firstCu <= 0x39) {
      final firstOrdered = _matchMdOrdered(line);
      if (firstOrdered != null) {
        final startLine = i;
        final items = <String>[firstOrdered];
        i++;
        while (i < lines.length) {
          final o = _matchMdOrdered(lines[i]);
          if (o == null) break;
          items.add(o);
          i++;
        }
        blocks.add(
          CardBlock.orderedList(
            items,
            rawSource: _joinLines(lines, startLine, i),
          ),
        );
        continue;
      }
    }

    // 10. 普通段落
    final startLine = i;
    i++;
    while (i < lines.length) {
      final nextFirst = _firstNonWs(lines[i]);
      if (nextFirst < 0) break;
      if (_startsStructuralBlock(lines, i, nextFirst)) {
        break;
      }
      i++;
    }
    final raw = _joinLines(lines, startLine, i);
    blocks.add(CardBlock.paragraph(raw, rawSource: raw));
  }

  return blocks;
}

bool _isTableStartFast(List<String> lines, int i) {
  if (i + 1 >= lines.length) return false;
  final l0 = lines[i];
  final l1 = lines[i + 1];
  if (!l0.contains('|') || !l1.contains('|')) return false;
  final headerCells = _splitTableRow(l0);
  if (headerCells == null || headerCells.length < 2) return false;
  final sepCells = _splitTableRow(l1);
  if (sepCells == null || sepCells.length != headerCells.length) return false;
  for (final cell in sepCells) {
    if (!_isTableSepCell(cell)) return false;
  }
  return true;
}

bool _startsStructuralBlock(List<String> lines, int i, int firstIdx) {
  final line = lines[i];
  final first = line.codeUnitAt(firstIdx);
  if (first == 0x60 || first == 0x7e) {
    if (_matchFenceOpen(line) != null) return true;
  } else if (first == 0x3a) {
    if (_tryParseContainerBlock(lines, i) != null) return true;
  } else if (first == 0x23) {
    if (_matchMdHeading(line.trim()) != null) return true;
  } else if (first == 0x3e) {
    if (_matchMdQuote(line) != null) return true;
  } else if (first == 0x2d || first == 0x2a || first == 0x2b) {
    if (_matchMdBullet(line) != null) return true;
  } else if (first >= 0x30 && first <= 0x39) {
    if (_matchMdOrdered(line) != null) return true;
  } else if ((first == 0x24 &&
          firstIdx + 1 < line.length &&
          line.codeUnitAt(firstIdx + 1) == 0x24) ||
      (first == 0x5c &&
          firstIdx + 1 < line.length &&
          line.codeUnitAt(firstIdx + 1) == 0x5b)) {
    return true;
  } else if (first == 0x21 || first == 0x5b || first == 0x7b) {
    if (_tryParseStandaloneInlineBlock(line) != null) return true;
  }
  if (i + 1 < lines.length &&
      line.contains('|') &&
      _isTableStartFast(lines, i)) {
    return true;
  }
  return false;
}

({CardBlock block, int nextLine})? _tryParseTableBlock(
  List<String> lines,
  int startLine,
) {
  final headerCells = _splitTableRow(lines[startLine]);
  final sepCells = _splitTableRow(lines[startLine + 1]);
  if (headerCells == null ||
      sepCells == null ||
      headerCells.length < 2 ||
      sepCells.length != headerCells.length) {
    return null;
  }
  final alignments = <TableAlignment>[];
  for (final cell in sepCells) {
    final t = cell.trim();
    if (!_isTableSepCell(t)) return null;
    if (t.startsWith(':') && t.endsWith(':')) {
      alignments.add(TableAlignment.center);
    } else if (t.endsWith(':')) {
      alignments.add(TableAlignment.right);
    } else {
      alignments.add(TableAlignment.left);
    }
  }
  final rows = <List<String>>[];
  var j = startLine + 2;
  while (j < lines.length &&
      !_isBlankLine(lines[j]) &&
      lines[j].contains('|')) {
    final rowCells = _splitTableRow(lines[j]);
    if (rowCells == null) break;
    final normalized = List<String>.generate(
      headerCells.length,
      (c) => c < rowCells.length ? rowCells[c] : '',
    );
    rows.add(normalized);
    j++;
  }
  final raw = _joinLines(lines, startLine, j);
  return (
    block: CardBlock.table(
      headers: headerCells,
      alignments: alignments,
      rows: rows,
      rawSource: raw,
    ),
    nextLine: j,
  );
}

List<String>? _splitTableRow(String line) {
  var t = line.trim();
  if (!t.contains('|')) return null;
  if (t.startsWith('|')) t = t.substring(1);
  if (t.endsWith('|') &&
      !_hasOddTrailingBackslashes(t.substring(0, t.length - 1))) {
    t = t.substring(0, t.length - 1);
  }
  final cells = _splitEscapedPipe(t).map((c) => c.trim()).toList();
  return cells.isEmpty ? null : cells;
}

bool _hasOddTrailingBackslashes(String s) {
  var count = 0;
  for (var i = s.length - 1; i >= 0 && s.codeUnitAt(i) == 0x5c; i--) {
    count++;
  }
  return count.isOdd;
}

List<String> _splitEscapedPipe(String text) {
  if (!text.contains(r'\|')) return text.split('|');
  final parts = <String>[];
  final buf = StringBuffer();
  final n = text.length;
  for (var i = 0; i < n; i++) {
    final ch = text.codeUnitAt(i);
    if (ch == 0x5c && i + 1 < n && text.codeUnitAt(i + 1) == 0x7c) {
      buf.write('|');
      i++;
      continue;
    }
    if (ch == 0x7c) {
      parts.add(buf.toString());
      buf.clear();
      continue;
    }
    buf.writeCharCode(ch);
  }
  parts.add(buf.toString());
  return parts;
}

String _unescapeBasic(String text) {
  if (!text.contains('\\')) return text;
  final buf = StringBuffer();
  final n = text.length;
  for (var i = 0; i < n; i++) {
    final c = text.codeUnitAt(i);
    if (c == 0x5c && i + 1 < n) {
      final next = text.codeUnitAt(i + 1);
      if (next == 0x5b ||
          next == 0x5d ||
          next == 0x5c ||
          next == 0x3a ||
          next == 0x7d ||
          next == 0x7c) {
        buf.writeCharCode(next);
        i++;
        continue;
      }
    }
    buf.writeCharCode(c);
  }
  return buf.toString();
}
