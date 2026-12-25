import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

import '../domain/entities.dart';
import 'card_syntax.dart';
import 'external_import.dart';
import 'markdown_media.dart';

/// Markdown / Obsidian 笔记导入解析规则配置。
class MarkdownImportOptions {
  const MarkdownImportOptions({
    this.enableInlineColon = true,
    this.enableQuestionMark = true,
    this.enableHorizontalRule = true,
    this.enableCardDelimiter = true,
    this.enableHighlightCloze = true,
    this.enableAnkiCloze = true,
    this.useHeadingsAsChapter = true,
    this.includeInlineTags = true,
    this.cardDelimiter = '===CARD===',
  });

  /// 单行 `问题 :: 答案`（兼容 `:::`）。
  final bool enableInlineColon;

  /// 多行问答：Obsidian Spaced Repetition 风格单独一行 `?`。
  final bool enableQuestionMark;

  /// 多行问答：单独一行 `---`（已自动区分文档开头的 YAML frontmatter）。
  final bool enableHorizontalRule;

  /// 显式卡片分隔行（默认 `===CARD===`）。
  final bool enableCardDelimiter;

  /// 将 `==高亮内容==` 转为 Mecard 分组挖空 `[F#1#...]`。
  final bool enableHighlightCloze;

  /// 将 `{{c1::内容}}` 转为 Mecard 分组挖空 `[F#1#...]`。
  final bool enableAnkiCloze;

  /// 将 Markdown 标题层级自动映射为卡片章节。
  final bool useHeadingsAsChapter;

  /// 提取正文中的行内 `#标签`。
  final bool includeInlineTags;

  /// 显式卡片分隔行文本。
  final String cardDelimiter;

  MarkdownImportOptions copyWith({
    bool? enableInlineColon,
    bool? enableQuestionMark,
    bool? enableHorizontalRule,
    bool? enableCardDelimiter,
    bool? enableHighlightCloze,
    bool? enableAnkiCloze,
    bool? useHeadingsAsChapter,
    bool? includeInlineTags,
    String? cardDelimiter,
  }) => MarkdownImportOptions(
    enableInlineColon: enableInlineColon ?? this.enableInlineColon,
    enableQuestionMark: enableQuestionMark ?? this.enableQuestionMark,
    enableHorizontalRule: enableHorizontalRule ?? this.enableHorizontalRule,
    enableCardDelimiter: enableCardDelimiter ?? this.enableCardDelimiter,
    enableHighlightCloze: enableHighlightCloze ?? this.enableHighlightCloze,
    enableAnkiCloze: enableAnkiCloze ?? this.enableAnkiCloze,
    useHeadingsAsChapter: useHeadingsAsChapter ?? this.useHeadingsAsChapter,
    includeInlineTags: includeInlineTags ?? this.includeInlineTags,
    cardDelimiter: cardDelimiter ?? this.cardDelimiter,
  );
}

/// 从 Markdown 笔记解析出的单张卡片及其无侵入来源定位信息。
class MarkdownCardEntry {
  const MarkdownCardEntry({
    required this.source,
    this.chapter = '',
    this.tags = const [],
    required this.noteSource,
    this.warnings = const [],
  });

  final String source;
  final String chapter;
  final List<String> tags;
  final NoteSource noteSource;
  final List<String> warnings;

  ImportEntry toImportEntry() =>
      ImportEntry(source, chapter: chapter, tags: tags);
}

/// Markdown / Obsidian 笔记完整解析结果。
class MarkdownImportResult {
  const MarkdownImportResult({
    required this.title,
    required this.entries,
    this.media = const [],
    this.warnings = const [],
    this.fileName = '',
    this.filePath = '',
    this.documentTags = const [],
  });

  final String title;
  final List<MarkdownCardEntry> entries;
  final List<ImportMedia> media;
  final List<String> warnings;
  final String fileName;
  final String filePath;
  final List<String> documentTags;

  Map<String, Uint8List> get mediaById => {
    for (final m in media) m.id: m.bytes,
  };
}

final _anchorCommentPattern = RegExp(
  r'<!--\s*mecard-id\s*:\s*([^\s>]+?)\s*-->',
  caseSensitive: false,
);
final _htmlCommentPattern = RegExp(r'<!--[\s\S]*?-->');
final _headingPattern = RegExp(r'^(#{1,6})[ \t]+(.+?)(?:[ \t]+#+)?\s*$');
final _fenceStartPattern = RegExp(r'^[ \t]{0,3}(`{3,}|~{3,})');
final _hexColorPattern = RegExp(
  r'^(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$',
);
final _hasLetterOrCjk = RegExp(r'[A-Za-z\u3400-\u9FFF]');
final _inlineTagBodyPattern = RegExp(r'[A-Za-z0-9\u3400-\u9FFF_\-/]+');
final _mdBareUrlRe = RegExp(r'https?://\S+', caseSensitive: false);
final _wikiImagePattern = RegExp(r'!\[\[([^\]]+)\]\]');
final _mdImagePattern = RegExp(
  r'!\[([^\]]*)\]\((?:<([^>\n]+)>|([^\s)\n]+))(?:\s+(?:"[^"]*"|'
  r"'[^']*'"
  r'))?\)',
);
final _ankiClozeStart = RegExp(r'\{\{c(\d+)::', caseSensitive: false);
final _inlineMathSignal = RegExp(r'[\\^_=+\-*/<>()\[\]{}|]');

/// 解析 Markdown / Obsidian 笔记文本为 Mecard 卡片与媒体列表。
/// 全程只读，绝不修改用户原 `.md` 文件。
Future<MarkdownImportResult> parseMarkdownNotes(
  String input, {
  String fileName = '',
  String filePath = '',
  MarkdownImportOptions options = const MarkdownImportOptions(),
  LocalMediaReader? localMediaReader,
}) async {
  var text = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (text.startsWith('\ufeff')) text = text.substring(1);

  final frontmatter = _parseFrontmatter(text);
  final body = frontmatter.body;
  final docTags = frontmatter.tags;
  final warnings = <String>[];
  final mediaByKey = <String, ImportMedia>{};
  final entries = <MarkdownCardEntry>[];

  final sections = _splitSections(
    body,
    cardDelimiter: options.enableCardDelimiter
        ? options.cardDelimiter.trim()
        : '',
  );

  final cleanFileName = fileName.trim();
  final cleanFilePath = filePath.trim();
  String? firstHeading;

  for (final section in sections) {
    if (firstHeading == null && section.heading.isNotEmpty) {
      firstHeading = section.heading.split(' / ').first;
    }
    final rawCards = _extractRawCards(section, options);
    for (final raw in rawCards) {
      final cardWarnings = <String>[];
      final tags = <String>[...docTags];
      final tagSet = tags.toSet();

      var qText = raw.question;
      var aText = raw.answer;
      var anchorId = raw.anchorId;

      final qAnchor = _extractAnchorComments(qText);
      if (anchorId.isEmpty && qAnchor.anchorId.isNotEmpty) {
        anchorId = qAnchor.anchorId;
      }
      qText = qAnchor.cleaned;

      if (aText != null) {
        final aAnchor = _extractAnchorComments(aText);
        if (anchorId.isEmpty && aAnchor.anchorId.isNotEmpty) {
          anchorId = aAnchor.anchorId;
        }
        aText = aAnchor.cleaned;
      }

      if (options.includeInlineTags) {
        final qExtracted = _extractInlineTags(qText);
        qText = qExtracted.cleaned;
        for (final t in qExtracted.tags) {
          if (tagSet.add(t)) tags.add(t);
        }
        if (aText != null) {
          final aExtracted = _extractInlineTags(aText);
          aText = aExtracted.cleaned;
          for (final t in aExtracted.tags) {
            if (tagSet.add(t)) tags.add(t);
          }
        }
      }

      final usedClozeGroups = <int>{};
      final convertedQ = await _convertMarkdownSegment(
        qText,
        options: options,
        usedClozeGroups: usedClozeGroups,
        localMediaReader: localMediaReader,
        mediaByKey: mediaByKey,
        warnings: cardWarnings,
      );
      final convertedA = aText == null
          ? null
          : await _convertMarkdownSegment(
              aText,
              options: options,
              usedClozeGroups: usedClozeGroups,
              localMediaReader: localMediaReader,
              mediaByKey: mediaByKey,
              warnings: cardWarnings,
            );

      final source = convertedA == null
          ? convertedQ.trim()
          : '${convertedQ.trim()}\n---\n${convertedA.trim()}';
      if (source.trim().isEmpty) continue;

      for (final w in cardWarnings) {
        if (!warnings.contains(w)) warnings.add(w);
      }

      final chapter = options.useHeadingsAsChapter ? section.heading : '';
      final fingerprint = computeCardQuestionFingerprint(source);
      final noteSource = NoteSource(
        file: cleanFileName,
        heading: section.heading,
        anchorId: anchorId,
        path: cleanFilePath,
        fingerprint: fingerprint,
      );

      entries.add(
        MarkdownCardEntry(
          source: source,
          chapter: chapter,
          tags: tags,
          noteSource: noteSource,
          warnings: cardWarnings,
        ),
      );
    }
  }

  final fallbackTitle = cleanFileName.isNotEmpty
      ? cleanFileName.replaceFirst(RegExp(r'\.[^.]+$'), '')
      : (firstHeading != null && firstHeading.isNotEmpty)
      ? firstHeading
      : 'Markdown 笔记';
  final title = frontmatter.title.isNotEmpty
      ? frontmatter.title
      : fallbackTitle;

  return MarkdownImportResult(
    title: title,
    entries: entries,
    media: mediaByKey.values.toList(),
    warnings: warnings,
    fileName: cleanFileName,
    filePath: cleanFilePath,
    documentTags: docTags,
  );
}

/// 基于题面核心文本生成稳定指纹，用于在无手写锚点时匹配同一笔记位置的卡片。
String computeCardQuestionFingerprint(String source) {
  final parsed = CardSyntaxParser().parse(source);
  final raw = parsed.questionText.trim().isNotEmpty
      ? parsed.questionText
      : parsed.plainText;
  final normalized = raw.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (normalized.isEmpty) return '';
  final bytes = utf8.encode(normalized);
  final crc = getCrc32(bytes).toRadixString(16).padLeft(8, '0');
  return 'q_${crc}_${bytes.length}';
}

typedef _FrontmatterData = ({String title, List<String> tags, String body});

_FrontmatterData _parseFrontmatter(String text) {
  final lines = text.split('\n');
  if (lines.isEmpty || lines.first.trim() != '---') {
    return (title: '', tags: const [], body: text);
  }
  var endIndex = -1;
  for (var i = 1; i < lines.length; i++) {
    final trimmed = lines[i].trim();
    if (trimmed == '---' || trimmed == '...') {
      endIndex = i;
      break;
    }
  }
  if (endIndex < 0) {
    return (title: '', tags: const [], body: text);
  }

  var title = '';
  final tags = <String>[];
  final tagSet = <String>{};
  void addTag(String raw) {
    final cleaned = _stripYamlQuotes(raw)
        .replaceFirst(RegExp(r'^#+'), '')
        .trim();
    if (cleaned.isNotEmpty && tagSet.add(cleaned)) {
      tags.add(cleaned);
    }
  }

  var inTagList = false;
  for (var i = 1; i < endIndex; i++) {
    final line = lines[i];
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;

    if (inTagList) {
      final listMatch = RegExp(r'^\s*-\s+(.+)$').firstMatch(line);
      if (listMatch != null) {
        addTag(listMatch[1]!);
        continue;
      }
      if (!line.startsWith(' ') && !line.startsWith('\t')) {
        inTagList = false;
      } else {
        continue;
      }
    }

    final kv = RegExp(r'^([A-Za-z0-9_-]+)\s*:\s*(.*)$').firstMatch(trimmed);
    if (kv == null) continue;
    final key = kv[1]!.toLowerCase();
    final value = kv[2]!.trim();
    if (key == 'title') {
      title = _stripYamlQuotes(value);
    } else if (key == 'tags' || key == 'tag') {
      if (value.isEmpty) {
        inTagList = true;
      } else if (value.startsWith('[') && value.endsWith(']')) {
        final inner = value.substring(1, value.length - 1);
        for (final item in inner.split(RegExp(r'[,，]'))) {
          addTag(item);
        }
      } else {
        final parts = value.contains(',') || value.contains('，')
            ? value.split(RegExp(r'[,，]'))
            : value.split(RegExp(r'\s+'));
        for (final item in parts) {
          addTag(item);
        }
      }
    }
  }

  final body = lines.sublist(endIndex + 1).join('\n');
  return (title: title, tags: tags, body: body);
}

String _stripYamlQuotes(String value) {
  final s = value.trim();
  if (s.length >= 2 &&
      ((s.startsWith('"') && s.endsWith('"')) ||
          (s.startsWith("'") && s.endsWith("'")))) {
    return s.substring(1, s.length - 1).trim();
  }
  return s;
}

class _Section {
  const _Section({
    required this.heading,
    required this.lines,
    required this.explicitBlock,
  });

  final String heading;
  final List<String> lines;
  final bool explicitBlock;
}

List<_Section> _splitSections(String body, {required String cardDelimiter}) {
  final lines = body.split('\n');
  final sections = <_Section>[];
  final headingStack = <({int level, String title})>[];
  var currentLines = <String>[];

  String currentHeadingPath() => headingStack.map((h) => h.title).join(' / ');

  void flush({required bool explicitBlock}) {
    if (currentLines.any((l) => l.trim().isNotEmpty)) {
      sections.add(
        _Section(
          heading: currentHeadingPath(),
          lines: [...currentLines],
          explicitBlock: explicitBlock,
        ),
      );
    }
    currentLines = <String>[];
  }

  String? fenceMarker;
  var inDisplayMath = false;
  var sawCardDelimiter = false;

  for (final line in lines) {
    final trimmed = line.trim();

    if (fenceMarker != null) {
      currentLines.add(line);
      if (trimmed.startsWith(fenceMarker) &&
          trimmed.replaceAll(fenceMarker[0], '').isEmpty) {
        fenceMarker = null;
      }
      continue;
    }

    if (inDisplayMath) {
      currentLines.add(line);
      if (trimmed == r'$$' || (trimmed.endsWith(r'$$') && trimmed != r'$$')) {
        inDisplayMath = false;
      }
      continue;
    }

    final fenceMatch = _fenceStartPattern.firstMatch(line);
    if (fenceMatch != null) {
      fenceMarker = fenceMatch[1]!;
      currentLines.add(line);
      continue;
    }

    if (trimmed == r'$$') {
      inDisplayMath = true;
      currentLines.add(line);
      continue;
    }

    if (cardDelimiter.isNotEmpty && trimmed == cardDelimiter) {
      sawCardDelimiter = true;
      flush(explicitBlock: true);
      continue;
    }

    final headingMatch = _headingPattern.firstMatch(line);
    if (headingMatch != null) {
      flush(explicitBlock: sawCardDelimiter);
      sawCardDelimiter = false;
      final level = headingMatch[1]!.length;
      final title = _cleanHeadingTitle(headingMatch[2]!);
      while (headingStack.isNotEmpty && headingStack.last.level >= level) {
        headingStack.removeLast();
      }
      if (title.isNotEmpty) {
        headingStack.add((level: level, title: title));
      }
      continue;
    }

    currentLines.add(line);
  }
  flush(explicitBlock: sawCardDelimiter);
  return sections;
}

String _cleanHeadingTitle(String raw) => raw
    .replaceAll(_htmlCommentPattern, '')
    .replaceAll(RegExp(r'\*\*|__|`'), '')
    .trim();

class _RawCard {
  const _RawCard({required this.question, this.answer, this.anchorId = ''});
  final String question;
  final String? answer;
  final String anchorId;
}

List<_RawCard> _extractRawCards(
  _Section section,
  MarkdownImportOptions options,
) {
  if (section.explicitBlock) {
    return _extractExplicitBlock(section.lines, options);
  }
  return _extractParagraphCards(section.lines, options);
}

List<_RawCard> _extractParagraphCards(
  List<String> lines,
  MarkdownImportOptions options,
) {
  final paragraphs = _splitParagraphs(lines);
  final cards = <_RawCard>[];
  var pendingAnchor = '';

  for (var i = 0; i < paragraphs.length; i++) {
    final para = paragraphs[i];
    final joined = para.join('\n').trim();
    if (joined.isEmpty) continue;

    // 单独的锚点注释段附着到下一张卡片。
    final onlyAnchor = _tryPureAnchor(joined);
    if (onlyAnchor != null) {
      pendingAnchor = onlyAnchor;
      continue;
    }

    // 情形：问题段 + 空行 + 独立 ? / --- 段 + 空行 + 答案段。
    if (i + 2 < paragraphs.length) {
      final mid = paragraphs[i + 1].join('\n').trim();
      if (_isQaDividerLine(mid, options)) {
        var answerText = paragraphs[i + 2].join('\n').trim();
        if (answerText.isNotEmpty) {
          var nextIdx = i + 2;
          while (nextIdx + 1 < paragraphs.length &&
              _isContinuationCodeOrMathParagraph(paragraphs[nextIdx + 1])) {
            nextIdx++;
            answerText =
                '$answerText\n\n${paragraphs[nextIdx].join('\n').trim()}';
          }
          cards.add(
            _RawCard(
              question: joined,
              answer: answerText,
              anchorId: pendingAnchor,
            ),
          );
          pendingAnchor = '';
          i = nextIdx;
          continue;
        }
      }
    }

    // 情形：单段内包含独立的 ? 或 --- 分隔行。
    final splitQa = _splitLinesByQaDivider(para, options);
    if (splitQa != null) {
      var answerText = splitQa.answer;
      var nextIdx = i;
      while (nextIdx + 1 < paragraphs.length &&
          _isContinuationCodeOrMathParagraph(paragraphs[nextIdx + 1])) {
        nextIdx++;
        answerText = '$answerText\n\n${paragraphs[nextIdx].join('\n').trim()}';
      }
      cards.add(
        _RawCard(
          question: splitQa.question,
          answer: answerText,
          anchorId: pendingAnchor,
        ),
      );
      pendingAnchor = '';
      i = nextIdx;
      continue;
    }

    // 情形：单行 `问题 :: 答案`（或 `:::`），可能连续多行。
    if (options.enableInlineColon && _hasTopLevelColonLine(para)) {
      final inlineCards = _extractInlineColonParagraph(
        para,
        options,
        initialAnchor: pendingAnchor,
      );
      cards.addAll(inlineCards.cards);
      pendingAnchor = inlineCards.trailingAnchor;
      continue;
    }

    // 情形：包含挖空语法或显式绑定了 mecard-id 锚点。
    if (_containsCloze(joined, options) ||
        pendingAnchor.isNotEmpty ||
        _anchorCommentPattern.hasMatch(joined)) {
      cards.add(_RawCard(question: joined, anchorId: pendingAnchor));
      pendingAnchor = '';
    }
  }
  return cards;
}

List<_RawCard> _extractExplicitBlock(
  List<String> lines,
  MarkdownImportOptions options,
) {
  final trimmed = lines.join('\n').trim();
  if (trimmed.isEmpty) return const [];
  final regular = _extractParagraphCards(lines, options);
  if (regular.length > 1) return regular;
  final splitQa = _splitLinesByQaDivider(lines, options);
  if (splitQa != null) {
    return [_RawCard(question: splitQa.question, answer: splitQa.answer)];
  }
  if (regular.length == 1) return regular;
  return [_RawCard(question: trimmed)];
}

List<List<String>> _splitParagraphs(List<String> lines) {
  final result = <List<String>>[];
  var current = <String>[];
  String? fenceMarker;
  var inDisplayMath = false;

  void flush() {
    if (current.isNotEmpty) {
      result.add(current);
      current = <String>[];
    }
  }

  for (final line in lines) {
    final trimmed = line.trim();
    if (fenceMarker != null) {
      current.add(line);
      if (trimmed.startsWith(fenceMarker) &&
          trimmed.replaceAll(fenceMarker[0], '').isEmpty) {
        fenceMarker = null;
      }
      continue;
    }
    if (inDisplayMath) {
      current.add(line);
      if (trimmed == r'$$' || (trimmed.endsWith(r'$$') && trimmed != r'$$')) {
        inDisplayMath = false;
      }
      continue;
    }
    final fenceMatch = _fenceStartPattern.firstMatch(line);
    if (fenceMatch != null) {
      fenceMarker = fenceMatch[1]!;
      current.add(line);
      continue;
    }
    if (trimmed == r'$$') {
      inDisplayMath = true;
      current.add(line);
      continue;
    }
    if (trimmed.isEmpty) {
      flush();
    } else {
      current.add(line);
    }
  }
  flush();
  return result;
}

String? _tryPureAnchor(String text) {
  final match = _anchorCommentPattern.firstMatch(text);
  if (match == null) return null;
  final remaining = text.replaceAll(_anchorCommentPattern, '').trim();
  return remaining.isEmpty ? match[1]!.trim() : null;
}

/// 判断紧跟在问答答案后的独立段落是否为纯代码块或纯块级公式，若是则作为答案续段并入。
bool _isContinuationCodeOrMathParagraph(List<String> para) {
  if (para.isEmpty) return false;
  final first = para.first.trim();
  return _fenceStartPattern.hasMatch(para.first) || first == r'$$';
}

bool _isQaDividerLine(String trimmed, MarkdownImportOptions options) =>
    (options.enableQuestionMark && trimmed == '?') ||
    (options.enableHorizontalRule && trimmed == '---');

({String question, String answer})? _splitLinesByQaDivider(
  List<String> lines,
  MarkdownImportOptions options,
) {
  String? fenceMarker;
  var inDisplayMath = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trim();
    if (fenceMarker != null) {
      if (trimmed.startsWith(fenceMarker) &&
          trimmed.replaceAll(fenceMarker[0], '').isEmpty) {
        fenceMarker = null;
      }
      continue;
    }
    if (inDisplayMath) {
      if (trimmed == r'$$' || (trimmed.endsWith(r'$$') && trimmed != r'$$')) {
        inDisplayMath = false;
      }
      continue;
    }
    final fenceMatch = _fenceStartPattern.firstMatch(line);
    if (fenceMatch != null) {
      fenceMarker = fenceMatch[1]!;
      continue;
    }
    if (trimmed == r'$$') {
      inDisplayMath = true;
      continue;
    }
    if (_isQaDividerLine(trimmed, options)) {
      final q = lines.sublist(0, i).join('\n').trim();
      final a = lines.sublist(i + 1).join('\n').trim();
      if (q.isNotEmpty && a.isNotEmpty) {
        return (question: q, answer: a);
      }
    }
  }
  return null;
}

bool _hasTopLevelColonLine(List<String> lines) {
  String? fenceMarker;
  var inDisplayMath = false;
  for (final line in lines) {
    final trimmed = line.trim();
    if (fenceMarker != null) {
      if (trimmed.startsWith(fenceMarker) &&
          trimmed.replaceAll(fenceMarker[0], '').isEmpty) {
        fenceMarker = null;
      }
      continue;
    }
    if (inDisplayMath) {
      if (trimmed == r'$$' || (trimmed.endsWith(r'$$') && trimmed != r'$$')) {
        inDisplayMath = false;
      }
      continue;
    }
    final fenceMatch = _fenceStartPattern.firstMatch(line);
    if (fenceMatch != null) {
      fenceMarker = fenceMatch[1]!;
      continue;
    }
    if (trimmed == r'$$') {
      inDisplayMath = true;
      continue;
    }
    if (_splitTopLevelColon(line) != null) return true;
  }
  return false;
}

({List<_RawCard> cards, String trailingAnchor}) _extractInlineColonParagraph(
  List<String> lines,
  MarkdownImportOptions options, {
  String initialAnchor = '',
}) {
  final cards = <_RawCard>[];
  var anchor = initialAnchor;
  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    final pureAnchor = _tryPureAnchor(trimmed);
    if (pureAnchor != null) {
      anchor = pureAnchor;
      continue;
    }
    final pair = _splitTopLevelColon(line);
    if (pair != null) {
      cards.add(
        _RawCard(
          question: pair.question,
          answer: pair.answer,
          anchorId: anchor,
        ),
      );
      anchor = '';
      continue;
    }
    if (_containsCloze(trimmed, options) || anchor.isNotEmpty) {
      cards.add(_RawCard(question: trimmed, anchorId: anchor));
      anchor = '';
    }
  }
  return (cards: cards, trailingAnchor: anchor);
}

/// 在单行中查找顶层 `:::` 或 `::`，避开行内代码、行内公式、HTML 注释与 `{{c1::...}}`。
({String question, String answer})? _splitTopLevelColon(String line) {
  var i = 0;
  var inInlineCode = false;
  var braceDepth = 0;
  while (i < line.length) {
    final ch = line[i];
    if (ch == '\\' && i + 1 < line.length) {
      i += 2;
      continue;
    }
    if (ch == '`') {
      inInlineCode = !inInlineCode;
      i++;
      continue;
    }
    if (inInlineCode) {
      i++;
      continue;
    }
    if (ch == '<' && line.startsWith('<!--', i)) {
      final close = line.indexOf('-->', i + 4);
      if (close >= 0) {
        i = close + 3;
        continue;
      }
    }
    if (ch == r'$') {
      final math = _matchDollarMathInMarkdown(line, i);
      if (math != null) {
        i = math.end;
        continue;
      }
    }
    if (ch == '{' && i + 1 < line.length && line[i + 1] == '{') {
      braceDepth++;
      i += 2;
      continue;
    }
    if (ch == '}' &&
        braceDepth > 0 &&
        i + 1 < line.length &&
        line[i + 1] == '}') {
      braceDepth--;
      i += 2;
      continue;
    }
    if (braceDepth == 0 &&
        ch == ':' &&
        i + 1 < line.length &&
        line[i + 1] == ':') {
      final sepLen = (i + 2 < line.length && line[i + 2] == ':') ? 3 : 2;
      final q = line.substring(0, i).trim();
      final a = line.substring(i + sepLen).trim();
      if (q.isNotEmpty && a.isNotEmpty) {
        return (question: q, answer: a);
      }
      return null;
    }
    i++;
  }
  return null;
}

bool _containsCloze(String text, MarkdownImportOptions options) {
  final stripped = _stripProtectedRegions(text);
  if (options.enableHighlightCloze &&
      RegExp(r'==[^\s=](?:[^\n]*?[^\s=])?==').hasMatch(stripped)) {
    return true;
  }
  if (options.enableAnkiCloze && _ankiClozeStart.hasMatch(stripped)) {
    return true;
  }
  return false;
}

/// 移除代码块、行内代码与 HTML 注释，用于判断正文是否包含写卡语法。
String _stripProtectedRegions(String text) {
  var out = text.replaceAll(_htmlCommentPattern, '');
  out = out.replaceAll(RegExp(r'```[\s\S]*?```'), '');
  out = out.replaceAll(RegExp(r'~~~[\s\S]*?~~~'), '');
  out = out.replaceAll(RegExp(r'`[^`\n]+`'), '');
  return out;
}

({String anchorId, String cleaned}) _extractAnchorComments(String text) {
  var anchorId = '';
  final cleaned = text.replaceAllMapped(_anchorCommentPattern, (m) {
    if (anchorId.isEmpty) anchorId = m[1]!.trim();
    return '';
  });
  return (anchorId: anchorId, cleaned: _trimBlankEdgeLines(cleaned));
}

String _trimBlankEdgeLines(String text) {
  final lines = text.split('\n');
  var start = 0;
  var end = lines.length;
  while (start < end && lines[start].trim().isEmpty) {
    start++;
  }
  while (end > start && lines[end - 1].trim().isEmpty) {
    end--;
  }
  return lines.sublist(start, end).join('\n');
}

/// 提取正文中的行内 `#标签`，避免误识别标题、色值、URL 锚点、代码块与公式中的 `#`。
({List<String> tags, String cleaned}) _extractInlineTags(String text) {
  final tags = <String>[];
  final tagSet = <String>{};
  final lines = text.split('\n');
  final outLines = <String>[];
  String? fenceMarker;
  var inDisplayMath = false;

  for (final line in lines) {
    final trimmed = line.trim();
    if (fenceMarker != null) {
      outLines.add(line);
      if (trimmed.startsWith(fenceMarker) &&
          trimmed.replaceAll(fenceMarker[0], '').isEmpty) {
        fenceMarker = null;
      }
      continue;
    }
    if (inDisplayMath) {
      outLines.add(line);
      if (trimmed == r'$$' || (trimmed.endsWith(r'$$') && trimmed != r'$$')) {
        inDisplayMath = false;
      }
      continue;
    }
    final fenceMatch = _fenceStartPattern.firstMatch(line);
    if (fenceMatch != null) {
      fenceMarker = fenceMatch[1]!;
      outLines.add(line);
      continue;
    }
    if (trimmed == r'$$') {
      inDisplayMath = true;
      outLines.add(line);
      continue;
    }
    if (_headingPattern.hasMatch(line)) {
      outLines.add(line);
      continue;
    }

    final buf = StringBuffer();
    var i = 0;
    var removedTagOnLine = false;
    while (i < line.length) {
      final ch = line[i];
      if (ch == '`') {
        final close = line.indexOf('`', i + 1);
        if (close > i) {
          buf.write(line.substring(i, close + 1));
          i = close + 1;
          continue;
        }
      }
      if (ch == r'$') {
        final math = _matchDollarMathInMarkdown(line, i);
        if (math != null) {
          buf.write(line.substring(i, math.end));
          i = math.end;
          continue;
        }
      }
      if (ch == '<' && line.startsWith('<!--', i)) {
        final close = line.indexOf('-->', i + 4);
        if (close >= 0) {
          buf.write(line.substring(i, close + 3));
          i = close + 3;
          continue;
        }
      }
      // 跳过 Markdown 链接/图片中的目标括号，避免误提取 URL 锚点。
      if (ch == ']' && i + 1 < line.length && line[i + 1] == '(') {
        final close = line.indexOf(')', i + 2);
        if (close > i + 1) {
          buf.write(line.substring(i, close + 1));
          i = close + 1;
          continue;
        }
      }
      // 跳过裸 URL。
      if (ch == 'h' || ch == 'H') {
        final urlMatch = _mdBareUrlRe.matchAsPrefix(line, i);
        if (urlMatch != null) {
          buf.write(urlMatch[0]!);
          i = urlMatch.end;
          continue;
        }
      }

      if (ch == '#') {
        final prevOk = i == 0 || _isTagBoundaryBefore(line[i - 1]);
        if (prevOk && i + 1 < line.length && line[i + 1] != '#') {
          final match = _inlineTagBodyPattern.matchAsPrefix(line, i + 1);
          if (match != null) {
            final candidate = match[0]!;
            if (_isValidInlineTag(candidate)) {
              if (tagSet.add(candidate)) tags.add(candidate);
              removedTagOnLine = true;
              i = match.end;
              continue;
            }
          }
        }
      }

      buf.write(ch);
      i++;
    }

    final resultLine = buf.toString();
    if (removedTagOnLine) {
      if (resultLine.trim().isEmpty) {
        // 整行仅含标签时移除该行，避免正文出现空白行。
        continue;
      }
      outLines.add(resultLine.replaceFirst(RegExp(r'[ \t]+$'), ''));
    } else {
      outLines.add(line);
    }
  }

  return (tags: tags, cleaned: _trimBlankEdgeLines(outLines.join('\n')));
}

bool _isTagBoundaryBefore(String ch) =>
    ch == ' ' ||
    ch == '\t' ||
    ch == '，' ||
    ch == ',' ||
    ch == '、' ||
    ch == '；' ||
    ch == ';' ||
    ch == '（' ||
    ch == '(' ||
    ch == '【' ||
    ch == '[';

bool _isValidInlineTag(String candidate) {
  if (candidate.isEmpty) return false;
  if (!_hasLetterOrCjk.hasMatch(candidate)) return false;
  if (_hexColorPattern.hasMatch(candidate)) return false;
  if (candidate.startsWith('/') || candidate.endsWith('/')) return false;
  return true;
}

typedef _DollarMath = ({String body, bool inline, int end});

bool _hasEvenBackslashes(String text, int index) {
  var count = 0;
  for (var i = index - 1; i >= 0 && text[i] == '\\'; i--) {
    count++;
  }
  return count.isEven;
}

bool _isWs(String ch) => ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r';

bool _isDigit(int unit) => unit >= 0x30 && unit <= 0x39;

_DollarMath? _matchDollarMathInMarkdown(String text, int pos) {
  if (pos >= text.length ||
      text[pos] != r'$' ||
      !_hasEvenBackslashes(text, pos)) {
    return null;
  }
  if (pos + 1 < text.length && text[pos + 1] == r'$') {
    var i = pos + 2;
    while (i + 1 < text.length) {
      final at = text.indexOf(r'$$', i);
      if (at < 0) return null;
      if (_hasEvenBackslashes(text, at)) {
        final body = text.substring(pos + 2, at);
        if (body.trim().isEmpty) return null;
        return (body: body.trim(), inline: false, end: at + 2);
      }
      i = at + 2;
    }
    return null;
  }
  if (pos + 1 >= text.length || _isWs(text[pos + 1])) return null;
  for (var i = pos + 1; i < text.length; i++) {
    final ch = text[i];
    if (ch == '\n' || ch == '\r') return null;
    if (ch == r'$' && _hasEvenBackslashes(text, i)) {
      if (i + 1 < text.length && text[i + 1] == r'$') return null;
      if (_isWs(text[i - 1])) return null;
      if (i + 1 < text.length && _isDigit(text.codeUnitAt(i + 1))) return null;
      final body = text.substring(pos + 1, i);
      if (body.isEmpty) return null;
      if (_isDigit(body.codeUnitAt(0)) &&
          body.contains(' ') &&
          !_inlineMathSignal.hasMatch(body)) {
        return null;
      }
      return (body: body, inline: true, end: i + 1);
    }
  }
  return null;
}

/// 将单面 Markdown 片段转换为合法的 Mecard 卡片语法。
Future<String> _convertMarkdownSegment(
  String text, {
  required MarkdownImportOptions options,
  required Set<int> usedClozeGroups,
  required LocalMediaReader? localMediaReader,
  required Map<String, ImportMedia> mediaByKey,
  required List<String> warnings,
}) async {
  if (text.trim().isEmpty) return '';

  final tokens = <String>[];
  // 动态构造与原文不冲突的占位符定界符，防止正文中自带私有区字符引发越界崩溃。
  var openSentinel = '\uE000';
  var closeSentinel = '\uE001';
  if (text.contains(openSentinel) || text.contains(closeSentinel)) {
    var nonce = 0;
    do {
      openSentinel = '\uE000MC${nonce}_';
      closeSentinel = '_MC$nonce\uE001';
      nonce++;
    } while (text.contains(openSentinel) || text.contains(closeSentinel));
  }
  String stash(String value) {
    final id = tokens.length;
    tokens.add(value);
    return '$openSentinel$id$closeSentinel';
  }

  // 1. 保护围栏代码块（内部只转义中括号与答案线，原样保留代码）。
  var work = _protectFencedCodeBlocks(text, stash);

  // 2. 保护块级公式 $$...$$ -> [E##...]
  work = _replaceDollarMath(work, blockOnly: true, stash: stash);

  // 3. 保护行内代码 `...`
  work = work.replaceAllMapped(RegExp(r'`([^`\n]+)`'), (m) {
    return stash('`${escapeCardSyntax(m[1]!)}`');
  });

  // 4. 保护行内公式 $...$ -> [E#inline#...]
  work = _replaceDollarMath(work, blockOnly: false, stash: stash);

  // 5. 图片链接 ![alt](path) 与 Obsidian ![[img.png]]
  work = await _replaceImages(
    work,
    localMediaReader: localMediaReader,
    mediaByKey: mediaByKey,
    warnings: warnings,
    stash: stash,
  );

  // 6. 挖空：先处理显式组号 {{c1::...}}，再处理 ==高亮==
  if (options.enableAnkiCloze) {
    work = _replaceAnkiClozes(work, usedClozeGroups, stash);
  }
  if (options.enableHighlightCloze) {
    work = _replaceHighlightClozes(work, usedClozeGroups, stash);
  }

  // 7. 常用行内格式：**加粗** / *斜体*
  work = _replaceInlineFormatting(work, stash);

  // 8. 剩余普通文本转义中括号与独立 ---
  work = escapeAnswerLines(escapeCardSyntax(work));

  // 9. 递归展开所有占位符
  final tokenPattern = RegExp(
    '${RegExp.escape(openSentinel)}(\\d+)${RegExp.escape(closeSentinel)}',
  );
  var guard = 0;
  while (tokenPattern.hasMatch(work) && guard++ < 16) {
    work = work.replaceAllMapped(tokenPattern, (m) {
      final index = int.tryParse(m[1]!) ?? -1;
      if (index < 0 || index >= tokens.length) return m[0]!;
      return tokens[index];
    });
  }
  return work;
}

String _protectFencedCodeBlocks(String text, String Function(String) stash) {
  final lines = text.split('\n');
  final out = <String>[];
  String? fenceMarker;
  final block = <String>[];

  for (final line in lines) {
    final trimmed = line.trim();
    if (fenceMarker != null) {
      block.add(line);
      if (trimmed.startsWith(fenceMarker) &&
          trimmed.replaceAll(fenceMarker[0], '').isEmpty) {
        final safe = escapeAnswerLines(escapeCardSyntax(block.join('\n')));
        out.add(stash(safe));
        block.clear();
        fenceMarker = null;
      }
      continue;
    }
    final fenceMatch = _fenceStartPattern.firstMatch(line);
    if (fenceMatch != null) {
      fenceMarker = fenceMatch[1]!;
      block.add(line);
      continue;
    }
    out.add(line);
  }
  if (block.isNotEmpty) {
    out.add(stash(escapeAnswerLines(escapeCardSyntax(block.join('\n')))));
  }
  return out.join('\n');
}

String _replaceDollarMath(
  String text, {
  required bool blockOnly,
  required String Function(String) stash,
}) {
  final buf = StringBuffer();
  var pos = 0;
  while (pos < text.length) {
    if (text[pos] == r'$') {
      final matched = _matchDollarMathInMarkdown(text, pos);
      if (matched != null && (!blockOnly || !matched.inline)) {
        final safeBody = _sanitizeFormulaBrackets(matched.body);
        final token = matched.inline
            ? '[E#inline#$safeBody]'
            : '[E##$safeBody]';
        buf.write(stash(token));
        pos = matched.end;
        continue;
      }
    }
    buf.write(text[pos]);
    pos++;
  }
  return buf.toString();
}

/// 确保公式内部方括号成对平衡，避免提前截断外层 `[E#...#...]`。
String _sanitizeFormulaBrackets(String body) {
  var depth = 0;
  var balanced = true;
  for (var i = 0; i < body.length; i++) {
    if (body[i] == '\\' && i + 1 < body.length) {
      i++;
      continue;
    }
    if (body[i] == '[') {
      depth++;
    } else if (body[i] == ']') {
      depth--;
      if (depth < 0) {
        balanced = false;
        break;
      }
    }
  }
  if (balanced && depth == 0) return body;
  return body.replaceAll('[', r'\lbrack ').replaceAll(']', r'\rbrack ');
}

Future<String> _replaceImages(
  String text, {
  required LocalMediaReader? localMediaReader,
  required Map<String, ImportMedia> mediaByKey,
  required List<String> warnings,
  required String Function(String) stash,
}) async {
  Future<String> resolveOne(String reference, String alt) async {
    final cleanRef = reference.trim();
    if (cleanRef.isEmpty) return '';
    final lower = cleanRef.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      final label = alt.trim().isNotEmpty ? alt.trim() : cleanRef;
      warnings.add('跳过远程图片链接：$cleanRef（离线导入仅自动打包本地图片）');
      return stash(escapeCardSyntax('[图片：$label]'));
    }
    if (localMediaReader != null) {
      final loaded = await localMediaReader(cleanRef);
      if (loaded != null) {
        final key = mediaKey(loaded.bytes);
        mediaByKey.putIfAbsent(
          key,
          () => ImportMedia(key, loaded.name, loaded.bytes),
        );
        return stash('[Pic#ID/$key#]');
      }
      warnings.add('未能从笔记目录或 Vault 加载有效图片：$cleanRef');
      return stash(escapeCardSyntax('[图片未找到：$cleanRef]'));
    }
    warnings.add('未加载本地图片：$cleanRef（Web 端或粘贴导入暂无法读取相对路径图片）');
    return stash(escapeCardSyntax('[图片未找到：$cleanRef]'));
  }

  // 先处理 Obsidian ![[img.png|300]]
  var result = await _replaceAllMappedAsync(text, _wikiImagePattern, (m) async {
    final raw = m[1]!.trim();
    final pipe = raw.indexOf('|');
    final target = (pipe >= 0 ? raw.substring(0, pipe) : raw).trim();
    final alt = pipe >= 0 ? raw.substring(pipe + 1).trim() : '';
    return resolveOne(target, alt);
  });

  // 再处理标准 Markdown ![alt](path)
  result = await _replaceAllMappedAsync(result, _mdImagePattern, (m) async {
    final alt = m[1] ?? '';
    final target = (m[2] ?? m[3] ?? '').trim();
    return resolveOne(target, alt);
  });

  return result;
}

Future<String> _replaceAllMappedAsync(
  String input,
  RegExp pattern,
  Future<String> Function(RegExpMatch match) replace,
) async {
  final matches = pattern.allMatches(input).toList();
  if (matches.isEmpty) return input;
  final buf = StringBuffer();
  var last = 0;
  for (final match in matches) {
    buf.write(input.substring(last, match.start));
    buf.write(await replace(match));
    last = match.end;
  }
  buf.write(input.substring(last));
  return buf.toString();
}

String _replaceAnkiClozes(
  String text,
  Set<int> usedGroups,
  String Function(String) stash,
) {
  final buf = StringBuffer();
  var pos = 0;
  while (pos < text.length) {
    final header = _ankiClozeStart.matchAsPrefix(text, pos);
    if (header != null) {
      var i = header.end;
      var depth = 0;
      int? closeAt;
      while (i < text.length) {
        final ch = text[i];
        if (ch == '\\' && i + 1 < text.length) {
          i += 2;
          continue;
        }
        if (ch == '{') {
          depth++;
        } else if (ch == '}') {
          if (depth == 0 && i + 1 < text.length && text[i + 1] == '}') {
            closeAt = i;
            break;
          }
          if (depth > 0) depth--;
        }
        i++;
      }
      if (closeAt != null) {
        final group = int.tryParse(header[1]!) ?? 1;
        final safeGroup = group > 0 ? group : 1;
        usedGroups.add(safeGroup);
        var body = text.substring(header.end, closeAt);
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
        final inner = _convertInnerText(body, stash);
        final cleanHint = hint?.replaceAll(RegExp(r'[\r\n#,]'), ' ').trim();
        final params = (cleanHint != null && cleanHint.isNotEmpty)
            ? '$safeGroup,hint/$cleanHint'
            : '$safeGroup';
        buf.write(stash('[F#$params#$inner]'));
        pos = closeAt + 2;
        continue;
      }
    }
    buf.write(text[pos]);
    pos++;
  }
  return buf.toString();
}

String _replaceHighlightClozes(
  String text,
  Set<int> usedGroups,
  String Function(String) stash,
) {
  var nextGroup = 1;
  int allocateGroup() {
    while (usedGroups.contains(nextGroup)) {
      nextGroup++;
    }
    usedGroups.add(nextGroup);
    return nextGroup++;
  }

  return text.replaceAllMapped(RegExp(r'==([^\n=](?:[^\n]*?[^\n=])?)=='), (m) {
    final raw = m[1]!;
    if (raw.trim().isEmpty) return m[0]!;
    final group = allocateGroup();
    final inner = _convertInnerText(raw, stash);
    return stash('[F#$group#$inner]');
  });
}

String _convertInnerText(String raw, String Function(String) stash) {
  var work = _replaceInlineFormatting(raw, stash);
  work = escapeAnswerLines(escapeCardSyntax(work));
  return work;
}

String _replaceInlineFormatting(String text, String Function(String) stash) {
  var work = text;
  // 粗斜体 ***text***
  work = work.replaceAllMapped(
    RegExp(r'(?<!\*)\*\*\*([^\s*](?:[^\n*]*?[^\s*])?)\*\*\*(?!\*)'),
    (m) => stash('[T#B#[T#I#${escapeCardSyntax(m[1]!)}]]'),
  );
  // 加粗 **text**
  work = work.replaceAllMapped(
    RegExp(r'(?<!\*)\*\*([^\s*](?:[^\n]*?[^\s*])?)\*\*(?!\*)'),
    (m) {
      final inner = _replaceItalicOnly(m[1]!, stash);
      return stash('[T#B#${escapeCardSyntax(inner)}]');
    },
  );
  // 加粗 __text__（避开单词内部下划线）
  work = work.replaceAllMapped(
    RegExp(r'(?<![A-Za-z0-9_])__([^\s_](?:[^\n]*?[^\s_])?)__(?![A-Za-z0-9_])'),
    (m) => stash('[T#B#${escapeCardSyntax(m[1]!)}]'),
  );
  // 斜体 *text* 与 _text_
  work = _replaceItalicOnly(work, stash);
  return work;
}

String _replaceItalicOnly(String text, String Function(String) stash) {
  var work = text.replaceAllMapped(
    RegExp(r'(?<!\*)\*([^\s*](?:[^\n*]*?[^\s*])?)\*(?!\*)'),
    (m) => stash('[T#I#${escapeCardSyntax(m[1]!)}]'),
  );
  work = work.replaceAllMapped(
    RegExp(r'(?<![A-Za-z0-9_])_([^\s_](?:[^\n_]*?[^\s_])?)_(?![A-Za-z0-9_])'),
    (m) => stash('[T#I#${escapeCardSyntax(m[1]!)}]'),
  );
  return work;
}
