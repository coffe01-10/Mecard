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
    this.referenceEmbed = false,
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
  final bool referenceEmbed;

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
    CardBlockKind.reference => referenceEmbed ? '嵌入卡片' : '引用卡片',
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
    bool embed = false,
    String? id,
    String? rawSource,
  }) => CardBlock._(
    id: id ?? nextId(),
    kind: CardBlockKind.reference,
    referenceId: cardId,
    referenceLabel: label,
    referenceEmbed: embed,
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
        return '[P#H$level#$cleaned]';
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
        final params = [
          if (choiceFixed) 'fixed',
          if (choiceMulti) 'multi',
        ].join(',');
        final buf = StringBuffer('[Choice#$params#\n');
        for (final option in choiceOptions) {
          buf.writeln(
            '${option.correct ? '*' : '-'} ${option.text.replaceAll('\n', ' ').trim()}',
          );
        }
        buf.write(']');
        return buf.toString();
      case CardBlockKind.match:
        final params = matchFixed ? 'fixed' : '';
        final buf = StringBuffer('[Match#$params#\n');
        for (final pair in matchPairs) {
          buf.writeln(
            '${pair.left.replaceAll('\n', ' ').trim()} => ${pair.right.replaceAll('\n', ' ').trim()}',
          );
        }
        buf.write(']');
        return buf.toString();
      case CardBlockKind.type:
        final cleanedAnswers = [
          for (final a in typeAnswers)
            if (a.trim().isNotEmpty)
              escapeCardSyntax(a.trim()).replaceAll('|', r'\|'),
        ];
        if (cleanedAnswers.isEmpty) return '';
        final body = cleanedAnswers.join('|');
        final safeHint = typeHint
            .trim()
            .replaceAll(',', '，')
            .replaceAll('#', '＃')
            .replaceAll('\n', ' ');
        final params = <String>[
          if (safeHint.isNotEmpty) 'hint/$safeHint',
          if (typeCaseSensitive) 'case',
        ];
        if (params.isEmpty && !body.contains('#')) {
          return '[Type#$body]';
        }
        return '[Type#${params.join(',')}#$body]';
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
        return '[E##$tex]';
      case CardBlockKind.code:
        final lang = codeLanguage.trim().replaceAll(_whitespaceRe, '');
        var fenceLen = 3;
        for (final m in _backtickRunRe.allMatches(codeBody)) {
          if (m[0]!.length >= fenceLen) fenceLen = m[0]!.length + 1;
        }
        final fence = '`' * fenceLen;
        return '$fence$lang\n$codeBody\n$fence';
      case CardBlockKind.image:
        return '[Pic#ID/$mediaId#]';
      case CardBlockKind.mask:
        return maskData?.toMarkup() ?? '[Pic#ID/$mediaId#]';
      case CardBlockKind.audio:
        return '[Audio#ID/$mediaId#${escapeCardSyntax(audioLabel)}]';
      case CardBlockKind.speak:
        final params = <String>[
          'lang/${speakLang.trim().isEmpty ? 'auto' : speakLang.trim()}',
          if ((speakRate - 1.0).abs() >= 0.05)
            'rate/${speakRate.toStringAsFixed(1)}',
        ];
        return '[Speak#${params.join(',')}#${escapeCardSyntax(text.trim())}]';
      case CardBlockKind.reference:
        return '[${referenceEmbed ? 'Card' : 'Ref'}#ID/$referenceId#${referenceEmbed ? '' : escapeCardSyntax(referenceLabel)}]';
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
      if (!s.contains('[F#') && !s.contains('{{')) return;
      for (final m in _clozeTagRe.allMatches(s)) {
        final n = int.tryParse(m[1]!) ?? 0;
        if (n > maxGroup) maxGroup = n;
      }
      for (final m in _ankiClozeRe.allMatches(s)) {
        final n = int.tryParse(m[1]!) ?? 0;
        if (n > maxGroup) maxGroup = n;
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
final _clozeTagRe = RegExp(r'\[F#(\d+)');
final _ankiClozeRe = RegExp(r'\{\{c(\d+)::', caseSensitive: false);
final _choiceOptionRe = RegExp(r'^\s*([*-])[ \t]+(.+)$');
final _blockHeaderRe = RegExp(r'^\[([A-Za-z]+)#([^\n#]*)#');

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

/// 顶层 `---` 分隔线拆分，严格跳过围栏代码块与 `[...]` 语法块内部（纯码点扫描零正则分配）。
({String front, String back, bool hasBack}) _splitTopLevelAnswerLine(
  String text,
) {
  // 无 "---" 直接 O(1) 返回，绝大多数单面卡零扫描。
  if (!text.contains('---')) {
    return (front: text, back: '', hasBack: false);
  }
  var pos = 0;
  var bracketDepth = 0;
  var fenceChar = 0;
  var fenceLen = 0;
  final total = text.length;

  while (pos <= total) {
    final nl = text.indexOf('\n', pos);
    final lineEnd = nl == -1 ? total : nl;

    if (fenceChar != 0) {
      if (_isFenceClose(text.substring(pos, lineEnd), fenceChar, fenceLen)) {
        fenceChar = 0;
        fenceLen = 0;
      }
    } else {
      if (bracketDepth == 0) {
        if (_isAnswerSeparatorLine(text, pos, lineEnd)) {
          final front = text.substring(0, pos).trimRight();
          final back = nl == -1 ? '' : text.substring(nl + 1).trimLeft();
          return (front: front, back: back, hasBack: true);
        }
        final first = pos < lineEnd ? text.codeUnitAt(pos) : 0;
        if (first == 0x60 || first == 0x7e || first == 0x20 || first == 0x09) {
          final fence = _matchFenceOpen(text.substring(pos, lineEnd));
          if (fence != null) {
            fenceChar = fence.ch;
            fenceLen = fence.len;
            if (nl == -1) break;
            pos = nl + 1;
            continue;
          }
        }
      }
      for (var i = pos; i < lineEnd; i++) {
        final ch = text.codeUnitAt(i);
        if (ch == 0x5c && i + 1 < lineEnd) {
          i++;
          continue;
        }
        if (ch == 0x5b) {
          bracketDepth++;
        } else if (ch == 0x5d && bracketDepth > 0) {
          bracketDepth--;
        }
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

/// O(1) 零分配预检该行从 [start] 起是否以独立图形块标签开头，
/// 彻底杜绝 `[T#...]` / `[F#...]` / `[E#inline#...]` 进入跨行扫描。
String? _extractStandaloneBracketTag(String line, int start) {
  final n = line.length;
  if (start + 4 >= n || line.codeUnitAt(start) != 0x5b) return null; // '['
  var p = start + 1;
  while (p < n) {
    final c = line.codeUnitAt(p);
    if ((c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a)) {
      p++;
    } else {
      break;
    }
  }
  final tagLen = p - (start + 1);
  if (tagLen == 0 || p >= n || line.codeUnitAt(p) != 0x23) return null; // '#'

  String? tag;
  final c0 = line.codeUnitAt(start + 1);
  switch (tagLen) {
    case 1:
      if (c0 == 0x45) {
        tag = 'E';
      } else if (c0 == 0x50) {
        tag = 'P';
      }
    case 3:
      if (c0 == 0x50 &&
          line.codeUnitAt(start + 2) == 0x69 &&
          line.codeUnitAt(start + 3) == 0x63) {
        tag = 'Pic';
      } else if (c0 == 0x52 &&
          line.codeUnitAt(start + 2) == 0x65 &&
          line.codeUnitAt(start + 3) == 0x66) {
        tag = 'Ref';
      }
    case 4:
      if (c0 == 0x54 &&
          line.codeUnitAt(start + 2) == 0x79 &&
          line.codeUnitAt(start + 3) == 0x70 &&
          line.codeUnitAt(start + 4) == 0x65) {
        return 'Type';
      } else if (c0 == 0x4d &&
          line.codeUnitAt(start + 2) == 0x61 &&
          line.codeUnitAt(start + 3) == 0x73 &&
          line.codeUnitAt(start + 4) == 0x6b) {
        tag = 'Mask';
      } else if (c0 == 0x43 &&
          line.codeUnitAt(start + 2) == 0x61 &&
          line.codeUnitAt(start + 3) == 0x72 &&
          line.codeUnitAt(start + 4) == 0x64) {
        tag = 'Card';
      }
    case 5:
      if (c0 == 0x4d &&
          line.codeUnitAt(start + 2) == 0x61 &&
          line.codeUnitAt(start + 3) == 0x74 &&
          line.codeUnitAt(start + 4) == 0x63 &&
          line.codeUnitAt(start + 5) == 0x68) {
        tag = 'Match';
      } else if (c0 == 0x41 &&
          line.codeUnitAt(start + 2) == 0x75 &&
          line.codeUnitAt(start + 3) == 0x64 &&
          line.codeUnitAt(start + 4) == 0x69 &&
          line.codeUnitAt(start + 5) == 0x6f) {
        tag = 'Audio';
      } else if (c0 == 0x53 &&
          line.codeUnitAt(start + 2) == 0x70 &&
          line.codeUnitAt(start + 3) == 0x65 &&
          line.codeUnitAt(start + 4) == 0x61 &&
          line.codeUnitAt(start + 5) == 0x6b) {
        tag = 'Speak';
      }
    case 6:
      if (c0 == 0x43 &&
          line.codeUnitAt(start + 2) == 0x68 &&
          line.codeUnitAt(start + 3) == 0x6f &&
          line.codeUnitAt(start + 4) == 0x69 &&
          line.codeUnitAt(start + 5) == 0x63 &&
          line.codeUnitAt(start + 6) == 0x65) {
        tag = 'Choice';
      }
  }
  if (tag == null) return null;

  // 非 Type 标签必须在同行内拥有第二个 `#` 分隔参数和正文
  final secondHash = line.indexOf('#', p + 1);
  if (secondHash < 0) return null;
  if (tag == 'E') {
    final inlineIdx = line.indexOf('inline', p + 1);
    if (inlineIdx >= 0 && inlineIdx < secondHash) return null;
  } else if (tag == 'P') {
    var hasH = false;
    for (var k = p + 1; k + 1 < secondHash; k++) {
      if (line.codeUnitAt(k) == 0x48) {
        final d = line.codeUnitAt(k + 1);
        if (d >= 0x31 && d <= 0x34) {
          hasH = true;
          break;
        }
      }
    }
    if (!hasH) return null;
  }
  return tag;
}

List<CardBlock> _parseSide(String side) {
  final blocks = <CardBlock>[];
  final lines = side.split('\n');
  var i = 0;
  // 记录前一次未闭合扫描已达文末的起始行，防止连续未闭合方括号退化为 O(N²)。
  var unclosedCeiling = -1;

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

    // 2. 独立块级公式 $$...$$ 或 \[...\]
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

    // 3. 独立方括号块语法（O(1) 零分配预检 + 零缓冲定位闭合行）
    if (firstCu == 0x5b) {
      final parsedBracket = _tryParseStandaloneBracketBlock(
        lines,
        i,
        firstBracketIdx: firstIdx,
        skipUnclosedBefore: unclosedCeiling,
      );
      if (parsedBracket != null) {
        if (parsedBracket.block != null) {
          blocks.add(parsedBracket.block!);
          i = parsedBracket.nextLine;
          continue;
        } else if (parsedBracket.hitUnclosedEof) {
          unclosedCeiling = lines.length;
        }
      }
    }

    // 4. Markdown 表格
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

    // 5. Markdown 标题 (# ~ ####)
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

    // 6. Markdown 引用块 (> ...)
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

    // 7. 无序列表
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

    // 8. 有序列表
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

    // 9. 普通段落（零分配边界判断，避免重复完整解析结构块）
    final startLine = i;
    i++;
    while (i < lines.length) {
      final nextFirst = _firstNonWs(lines[i]);
      if (nextFirst < 0) break;
      if (_startsStructuralBlock(
        lines,
        i,
        nextFirst,
        unclosedCeiling: unclosedCeiling,
      )) {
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

bool _startsStructuralBlock(
  List<String> lines,
  int i,
  int firstIdx, {
  required int unclosedCeiling,
}) {
  final line = lines[i];
  final first = line.codeUnitAt(firstIdx);
  if (first == 0x60 || first == 0x7e) {
    if (_matchFenceOpen(line) != null) return true;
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
  } else if (first == 0x5b) {
    if (i < unclosedCeiling) return false;
    final tag = _extractStandaloneBracketTag(line, firstIdx);
    if (tag != null) {
      final res = _tryParseStandaloneBracketBlock(
        lines,
        i,
        firstBracketIdx: firstIdx,
        skipUnclosedBefore: unclosedCeiling,
      );
      if (res != null && res.block != null) return true;
    }
  }
  if (i + 1 < lines.length &&
      line.contains('|') &&
      _isTableStartFast(lines, i)) {
    return true;
  }
  return false;
}

({CardBlock? block, int nextLine, bool hitUnclosedEof})?
_tryParseStandaloneBracketBlock(
  List<String> lines,
  int startLine, {
  required int firstBracketIdx,
  int skipUnclosedBefore = -1,
}) {
  if (startLine < skipUnclosedBefore) return null;
  final tag = _extractStandaloneBracketTag(lines[startLine], firstBracketIdx);
  if (tag == null) return null;

  // 第一阶段：零分配纯码点扫描闭合 ']' 与行尾非空文本
  var depth = 0;
  var foundEndLine = -1;
  var hasTrailing = false;

  for (var j = startLine; j < lines.length; j++) {
    final l = lines[j];
    final scanStart = j == startLine ? firstBracketIdx : 0;
    for (var k = scanStart; k < l.length; k++) {
      final ch = l.codeUnitAt(k);
      if (ch == 0x5c && k + 1 < l.length) {
        k++;
        continue;
      }
      if (ch == 0x5b) {
        depth++;
      } else if (ch == 0x5d) {
        depth--;
        if (depth == 0) {
          foundEndLine = j;
          for (var t = k + 1; t < l.length; t++) {
            final tc = l.codeUnitAt(t);
            if (tc != 0x20 && tc != 0x09 && tc != 0x0d) {
              hasTrailing = true;
              break;
            }
          }
          break;
        }
      }
    }
    if (foundEndLine != -1) break;
  }

  if (foundEndLine == -1) {
    return (block: null, nextLine: startLine + 1, hitUnclosedEof: true);
  }
  if (hasTrailing) return null;

  final raw = _joinLines(lines, startLine, foundEndLine + 1);
  final trimmed = raw.trim();

  // 特殊处理 [Type#...]（支持无参数 [Type#答案] 与带参数 [Type#hint/...,case#答案]）
  if (tag == 'Type') {
    final inner = trimmed.substring(6, trimmed.length - 1);
    final hash = inner.indexOf('#');
    final hasParamHash = hash >= 0 && !inner.substring(0, hash).contains('\n');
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
    final answers = _splitEscapedPipe(body)
        .map(_unescapeBasic)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (answers.isEmpty) return null;
    var hint = '';
    for (final p in params) {
      if (p.startsWith('hint/')) {
        hint = p.substring(5).trim();
        break;
      }
    }
    return (
      block: CardBlock.type(
        answers: answers,
        hint: hint,
        caseSensitive: params.contains('case'),
        rawSource: raw,
      ),
      nextLine: foundEndLine + 1,
      hitUnclosedEof: false,
    );
  }

  final m = _blockHeaderRe.firstMatch(trimmed);
  if (m == null) return null;
  final params = m[2]!.isEmpty
      ? const <String>[]
      : m[2]!
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
  final body = trimmed.substring(m.end, trimmed.length - 1);

  String? paramOf(String prefix) {
    for (final p in params) {
      if (p.startsWith(prefix)) return p.substring(prefix.length);
    }
    return null;
  }

  switch (tag) {
    case 'Choice':
      final options = <EditableChoiceOption>[];
      for (final optLine in body.split('\n')) {
        if (_isBlankLine(optLine)) continue;
        final om = _choiceOptionRe.firstMatch(optLine);
        if (om == null) return null;
        options.add(
          EditableChoiceOption(correct: om[1] == '*', text: om[2]!.trim()),
        );
      }
      if (options.length < 2 || !options.any((o) => o.correct)) return null;
      return (
        block: CardBlock.choice(
          options: options,
          multi: params.contains('multi'),
          fixed: params.contains('fixed'),
          rawSource: raw,
        ),
        nextLine: foundEndLine + 1,
        hitUnclosedEof: false,
      );
    case 'Match':
      final pairs = <EditableMatchPair>[];
      for (final pLine in body.split('\n')) {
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
        nextLine: foundEndLine + 1,
        hitUnclosedEof: false,
      );
    case 'E':
      if (params.contains('inline')) return null;
      return (
        block: CardBlock.formula(body.trim(), rawSource: raw),
        nextLine: foundEndLine + 1,
        hitUnclosedEof: false,
      );
    case 'Pic':
      final mediaId = paramOf('ID/');
      if (mediaId == null || mediaId.isEmpty) return null;
      return (
        block: CardBlock.image(mediaId, rawSource: raw),
        nextLine: foundEndLine + 1,
        hitUnclosedEof: false,
      );
    case 'Mask':
      final parsedMask = ImageMaskData.parse(params: params, body: body);
      if (parsedMask.data == null) return null;
      return (
        block: CardBlock.mask(parsedMask.data!, rawSource: raw),
        nextLine: foundEndLine + 1,
        hitUnclosedEof: false,
      );
    case 'Audio':
      final mediaId = paramOf('ID/');
      if (mediaId == null || mediaId.isEmpty) return null;
      return (
        block: CardBlock.audio(
          mediaId: mediaId,
          label: _unescapeBasic(body),
          rawSource: raw,
        ),
        nextLine: foundEndLine + 1,
        hitUnclosedEof: false,
      );
    case 'Speak':
      final lang = paramOf('lang/') ?? 'auto';
      final rate = double.tryParse(paramOf('rate/') ?? '') ?? 1.0;
      return (
        block: CardBlock.speak(
          text: _unescapeBasic(body),
          lang: lang,
          rate: rate.clamp(0.5, 1.5),
          rawSource: raw,
        ),
        nextLine: foundEndLine + 1,
        hitUnclosedEof: false,
      );
    case 'Ref':
    case 'Card':
      final cardId = paramOf('ID/');
      if (cardId == null || cardId.isEmpty) return null;
      return (
        block: CardBlock.reference(
          cardId: cardId,
          label: _unescapeBasic(body),
          embed: tag == 'Card',
          rawSource: raw,
        ),
        nextLine: foundEndLine + 1,
        hitUnclosedEof: false,
      );
    case 'P':
      String? hParam;
      for (final p in params) {
        if (p.length == 2 &&
            p.codeUnitAt(0) == 0x48 &&
            p.codeUnitAt(1) >= 0x31 &&
            p.codeUnitAt(1) <= 0x34) {
          hParam = p;
          break;
        }
      }
      if (hParam == null) return null;
      final level = hParam.codeUnitAt(1) - 0x30;
      return (
        block: CardBlock.heading(
          level: level,
          text: body.trim(),
          rawSource: raw,
        ),
        nextLine: foundEndLine + 1,
        hitUnclosedEof: false,
      );
    default:
      return null;
  }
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
      if (next == 0x5b || next == 0x5d || next == 0x5c) {
        buf.writeCharCode(next);
        i++;
        continue;
      }
    }
    buf.writeCharCode(c);
  }
  return buf.toString();
}
