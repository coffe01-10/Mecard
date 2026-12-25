import 'dart:convert';

import 'package:flutter/foundation.dart' show compute, kIsWeb, listEquals;

import '../content/card_syntax.dart';
import '../domain/entities.dart';
import 'app_store.dart';

class LibraryHealthCard {
  const LibraryHealthCard({
    required this.cardId,
    required this.deckId,
    required this.deckName,
    required this.preview,
  });

  LibraryHealthCard._from(LibraryHealthCard card)
    : cardId = card.cardId,
      deckId = card.deckId,
      deckName = card.deckName,
      preview = card.preview;

  final String cardId, deckId, deckName, preview;
}

class LibraryHealthSyntaxIssue extends LibraryHealthCard {
  LibraryHealthSyntaxIssue(super.card, Iterable<String> issues)
    : issues = List.unmodifiable(issues),
      super._from();

  final List<String> issues;
}

class LibraryHealthMissingMedia extends LibraryHealthCard {
  LibraryHealthMissingMedia(super.card, Iterable<String> mediaIds)
    : mediaIds = List.unmodifiable(mediaIds),
      super._from();

  final List<String> mediaIds;
}

class LibraryHealthBrokenReference extends LibraryHealthCard {
  LibraryHealthBrokenReference(super.card, Iterable<String> targetIds)
    : targetIds = List.unmodifiable(targetIds),
      super._from();

  final List<String> targetIds;
}

class LibraryHealthReport {
  LibraryHealthReport._({
    required List<LibraryHealthSyntaxIssue> syntaxIssues,
    required List<LibraryHealthMissingMedia> missingMediaCards,
    required List<LibraryHealthBrokenReference> brokenReferenceCards,
    required List<LibraryHealthCard> emptyCards,
    required this.orphanMediaCount,
    required this.orphanMediaBytes,
    required this.scannedCardCount,
    required this.scannedAt,
  }) : syntaxIssues = List.unmodifiable(syntaxIssues),
       missingMediaCards = List.unmodifiable(missingMediaCards),
       brokenReferenceCards = List.unmodifiable(brokenReferenceCards),
       emptyCards = List.unmodifiable(emptyCards);

  final List<LibraryHealthSyntaxIssue> syntaxIssues;
  final List<LibraryHealthMissingMedia> missingMediaCards;
  final List<LibraryHealthBrokenReference> brokenReferenceCards;
  final List<LibraryHealthCard> emptyCards;
  final int orphanMediaCount, orphanMediaBytes, scannedCardCount;
  final DateTime scannedAt;

  /// 每类问题按受影响卡片计数，孤立媒体按文件计数。
  int get totalIssues =>
      syntaxIssues.length +
      missingMediaCards.length +
      brokenReferenceCards.length +
      emptyCards.length +
      orphanMediaCount;

  bool get isHealthy => totalIssues == 0;
}

Future<LibraryHealthReport> scanLibraryHealth(AppStore store) async {
  final (rows, decks, media, retainedSources) = await store.db.transaction(
    () async {
      final cards = await store.db.rows(
        r'SELECT id, deck_id, source, '
        r'''CASE WHEN instr(payload, '"mnemonic"')>0 THEN json_extract(payload, '$.mnemonic') ELSE '' END AS mnemonic '''
        'FROM cards ORDER BY rowid',
      );
      final decks = await store.db.rows(
        r"SELECT id, json_extract(payload, '$.name') AS name FROM decks",
      );
      final media = await store.db.rows(
        'SELECT id, length(bytes) AS size FROM media',
      );
      final retainedSources = <String>[];
      if (media.isNotEmpty) {
        final templates = await store.customCardTemplates();
        retainedSources.addAll(templates.map((template) => template.content));
        final settings = await store.db.rows(
          "SELECT key, value FROM settings WHERE key = 'undo' "
          "OR key LIKE 'draft:%' OR key GLOB 'cardUpdateUndo:*'",
        );
        retainedSources.addAll(_savedMediaSources(settings));
      }
      return (cards, decks, media, retainedSources);
    },
  );
  final input = (
    rows: rows,
    decks: decks,
    media: media,
    retainedSources: retainedSources,
  );
  return kIsWeb || rows.length < 50000
      ? _scanLibraryHealthWorker(input)
      : compute(_scanLibraryHealthWorker, input);
}

final _healthWhitespaceRe = RegExp(r'\s+');

LibraryHealthReport _scanLibraryHealthWorker(
  ({
    List<Map<String, dynamic>> rows,
    List<Map<String, dynamic>> decks,
    List<Map<String, dynamic>> media,
    List<String> retainedSources,
  })
  input,
) {
  final rows = input.rows;
  final decks = input.decks;
  final media = input.media;
  final retainedSources = input.retainedSources;
  final cardIds = {for (final row in rows) row['id'] as String};
  final deckNames = {
    for (final deck in decks) deck['id'] as String: deck['name'] as String?,
  };
  final mediaIds = {for (final row in media) row['id'] as String};
  final usedMedia = <String>{};
  final syntaxIssues = <LibraryHealthSyntaxIssue>[];
  final missingMediaCards = <LibraryHealthMissingMedia>[];
  final brokenReferenceCards = <LibraryHealthBrokenReference>[];
  final emptyCards = <LibraryHealthCard>[];
  final parser = CardSyntaxParser();
  for (final source in retainedSources) {
    if (source.contains('ID/')) {
      usedMedia.addAll(mediaIdsIn(source));
      usedMedia.addAll(
        _contentNodes(parser.parse(source).nodes).map(_mediaId).nonNulls,
      );
    }
  }

  for (final row in rows) {
    final source = row['source'] as String;
    final mnemonic = row['mnemonic'] as String? ?? '';
    // 快速路径：不含媒体/引用/语法特征且非空白的纯文本卡，跳过 AST 构建与节点遍历。
    if (!source.contains('ID/') &&
        source.trim().isNotEmpty &&
        !parser.mayContainSyntax(source)) {
      continue;
    }
    if (media.isNotEmpty && source.contains('ID/')) {
      usedMedia.addAll(mediaIdsIn(source));
    }
    final parsed = parser.parse(source);
    final nodes = _contentNodes(parsed.nodes).toList();
    final hasContent = _hasCardContent(mnemonic, nodes);
    final missing = <String>{};
    final broken = <String>{};
    for (final node in nodes) {
      final id = _mediaId(node);
      if (id != null) {
        if (mediaIds.contains(id)) {
          usedMedia.add(id);
        } else {
          missing.add(id);
        }
      }
      if (_isReference(node)) {
        final id = node.param('ID/') ?? '';
        if (!cardIds.contains(id)) broken.add(id);
      }
    }
    if (parsed.issues.isEmpty &&
        missing.isEmpty &&
        broken.isEmpty &&
        hasContent) {
      continue;
    }
    final deckId = row['deck_id'] as String;
    final question = parsed.questionText.trim();
    final excerpt = (question.isEmpty ? parsed.answerText : question)
        .trim()
        .replaceAll(_healthWhitespaceRe, ' ');
    final shortened = String.fromCharCodes(excerpt.runes.take(96));
    final card = LibraryHealthCard(
      cardId: row['id'] as String,
      deckId: deckId,
      deckName: deckNames[deckId] ?? '未知牌组',
      preview: !hasContent
          ? '空白卡片'
          : excerpt.isEmpty
          ? '卡片引用'
          : shortened == excerpt
          ? excerpt
          : '$shortened…',
    );
    if (parsed.issues.isNotEmpty) {
      syntaxIssues.add(
        LibraryHealthSyntaxIssue(
          card,
          parsed.issues.map((issue) => issue.message),
        ),
      );
    }
    if (missing.isNotEmpty) {
      missingMediaCards.add(LibraryHealthMissingMedia(card, missing));
    }
    if (broken.isNotEmpty) {
      brokenReferenceCards.add(LibraryHealthBrokenReference(card, broken));
    }
    if (!hasContent) emptyCards.add(card);
  }

  var orphanCount = 0;
  var orphanBytes = 0;
  for (final row in media) {
    if (usedMedia.contains(row['id'])) continue;
    orphanCount++;
    orphanBytes += (row['size'] as num).toInt();
  }
  return LibraryHealthReport._(
    syntaxIssues: syntaxIssues,
    missingMediaCards: missingMediaCards,
    brokenReferenceCards: brokenReferenceCards,
    emptyCards: emptyCards,
    orphanMediaCount: orphanCount,
    orphanMediaBytes: orphanBytes,
    scannedCardCount: rows.length,
    scannedAt: DateTime.now(),
  );
}

Iterable<String> _savedMediaSources(List<Map<String, dynamic>> settings) sync* {
  for (final row in settings) {
    final Object? payload;
    try {
      payload = jsonDecode(row['value'] as String);
    } on FormatException {
      // 损坏的草稿或撤销记录无法恢复正文。
      continue;
    }
    final key = row['key'] as String;
    if (key == 'undo') {
      final snapshots = switch (payload) {
        {'stack': final List<Object?> stack} => stack,
        _ => [payload],
      };
      for (final snapshot in snapshots) {
        if (snapshot case {'card': {'source': final String source}}) {
          yield source;
        }
      }
    } else if (key.startsWith('cardUpdateUndo:')) {
      if (payload case {'cards': final List<Object?> cards}) {
        for (final card in cards) {
          if (card case {'before': {'source': final String source}}) {
            yield source;
          }
        }
      }
    } else if (payload case {'source': final String source}) {
      yield source;
    }
  }
}

String? _mediaId(ContentNode node) {
  final id = switch (node.kind) {
    'Mask' => node.mask?.mediaId,
    'Pic' || 'Audio' => node.param('ID/'),
    _ => null,
  };
  return id == null || id.isEmpty ? null : id;
}

Iterable<ContentNode> _contentNodes(List<ContentNode> nodes) sync* {
  for (final node in nodes) {
    yield node;
    if (node.children.isNotEmpty) yield* _contentNodes(node.children);
    final table = node.table;
    if (table != null) {
      for (final cell in table.headers) {
        yield* _contentNodes(cell);
      }
      for (final row in table.rows) {
        for (final cell in row) {
          yield* _contentNodes(cell);
        }
      }
    }
    for (final option in node.choice?.options ?? const <ChoiceOption>[]) {
      yield* _contentNodes(option.nodes);
    }
    for (final pair in node.matchQuestion?.pairs ?? const <MatchPair>[]) {
      yield* _contentNodes(pair.leftNodes);
      yield* _contentNodes(pair.rightNodes);
    }
  }
}

bool _isReference(ContentNode node) =>
    node.kind == 'Ref' || node.kind == 'Card';

bool _hasCardContent(String mnemonic, Iterable<ContentNode> nodes) =>
    mnemonic.trim().isNotEmpty || nodes.any(_hasContent);

bool _hasContent(ContentNode node) {
  if (node.kind == 'F' || _isReference(node) || node.mask != null) return true;
  if (node.kind == 'answer' ||
      node.kind == 'Table' ||
      node.kind == 'Quote' ||
      node.children.isNotEmpty) {
    return false;
  }
  return ((node.kind == 'Pic' || node.kind == 'Audio') &&
          node.param('ID/')?.isNotEmpty == true) ||
      node.text.trim().isNotEmpty;
}

final _referenceHeader = RegExp(r'\[(Ref|Card)#([^\r\n#\[\]]*)#');
final _labelSyntax = RegExp(r'\\[\[\]$*`~]|[\[\]$*`~]');
final _labelSeparatorLine = RegExp(r'^---(?=\r?$)', multiLine: true);

/// 清理正文中实际可点击的悬空引用，保留其显示文本。
String stripBrokenReferences(String source, Set<String> existingCardIds) {
  if (!source.contains('[Ref#') && !source.contains('[Card#')) return source;
  var marker = '\u0000';
  while (source.contains(marker)) {
    marker += '\u0000';
  }
  final candidates = <Match>[];
  // 表格和 Markdown 引用块会重排节点偏移。给候选项临时编号，再由解析器
  // 识别实际引用，避免改动转义示例、代码、公式或其他节点内的字面内容。
  final numbered = source.replaceAllMapped(_referenceHeader, (match) {
    final index = candidates.length;
    candidates.add(match);
    return '[${match[1]}#${match[2]},$marker$index#';
  });
  if (candidates.isEmpty) return source;

  final parser = CardSyntaxParser();
  final active = <int>{};
  for (final node in _contentNodes(parser.parse(numbered).nodes)) {
    // 单元格的反斜杠转义已由解析器处理，按渲染实际使用的 ID 判断。
    if (!_isReference(node) ||
        existingCardIds.contains(node.param('ID/') ?? '')) {
      continue;
    }
    final index = node.param(marker);
    if (index != null) active.add(int.parse(index));
  }
  if (active.isEmpty) return source;

  final result = StringBuffer();
  var copied = 0;
  for (final (index, match) in candidates.indexed) {
    if (!active.contains(index)) continue;
    final end = _referenceEnd(source, match.end);
    if (end == null) continue;
    final label = source.substring(match.end, end).replaceAllMapped(
      _labelSyntax,
      (match) {
        final text = match[0]!;
        return text.length == 1 ? '\\$text' : text;
      },
    );
    final beforeLabel = match.start == 0 ? '\n' : source[match.start - 1];
    final afterLabel = end + 1 == source.length ? '\n' : source[end + 1];
    result
      ..write(source.substring(copied, match.start))
      ..write(
        label.trim().isEmpty
            ? ''
            : label.replaceAllMapped(_labelSeparatorLine, (line) {
                final startsLine =
                    line.start > 0 || '\r\n'.contains(beforeLabel);
                final endsLine =
                    line.end < label.length || '\r\n'.contains(afterLabel);
                // 让独占一行的三个连字符继续以普通文字显示。
                return startsLine && endsLine ? '--- ' : '---';
              }),
      );
    copied = end + 1;
  }
  final rewritten = (result..write(source.substring(copied))).toString();
  final before = parser.parse(source);
  final after = parser.parse(rewritten);
  return _preservesSyntax(before, after) ? rewritten : source;
}

bool _preservesSyntax(ParsedContent before, ParsedContent after) {
  final oldIssues = <String, int>{};
  for (final issue in before.issues) {
    oldIssues.update(issue.message, (count) => count + 1, ifAbsent: () => 1);
  }
  for (final issue in after.issues) {
    final count = oldIssues[issue.message] ?? 0;
    if (count == 0) return false;
    oldIssues[issue.message] = count - 1;
  }
  int separators(ParsedContent content) =>
      content.nodes.where((node) => node.kind == 'answer').length;
  return separators(before) == separators(after) &&
      listEquals(
        _syntaxStructure(before).toList(),
        _syntaxStructure(after).toList(),
      );
}

Iterable<Object> _syntaxStructure(ParsedContent content) sync* {
  // 捕捉显示文本意外变成语法，以及解析器仍接受的空选项或错位的匹配分隔符。
  for (final node in _contentNodes(content.nodes)) {
    if (node.kind == 'text' || _isReference(node)) continue;
    yield (node.kind, node.params.join(','));
    if (node.choice case final choice?) {
      for (final option in choice.options) {
        yield (option.correct, _contentNodes(option.nodes).any(_hasContent));
      }
    }
    if (node.matchQuestion case final match?) {
      for (final pair in match.pairs) {
        yield (pair.leftText.trim(), pair.rightText.trim());
      }
    }
  }
}

int? _referenceEnd(String source, int bodyStart) {
  var depth = 1;
  for (var i = bodyStart; i < source.length; i++) {
    final char = source[i];
    if (char == '\\' && i + 1 < source.length && '[]'.contains(source[i + 1])) {
      i++;
    } else if (char == '[') {
      depth++;
    } else if (char == ']' && --depth == 0) {
      return i;
    }
  }
  return null;
}

Future<int> fixBrokenReferences(
  AppStore store,
  LibraryHealthReport report,
) async {
  if (report.brokenReferenceCards.isEmpty) return 0;
  final fixed = await store.db.transaction(() async {
    final ids = await store.db.rows('SELECT id FROM cards');
    final existing = {for (final row in ids) row['id'] as String};
    final rows = await store.db.rows(
      'SELECT payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
      [
        jsonEncode([
          for (final card in report.brokenReferenceCards) card.cardId,
        ]),
      ],
    );
    var count = 0;
    for (final row in rows) {
      final card = StudyCard.fromJson(decodeObject(row['payload'] as String));
      final source = stripBrokenReferences(card.source, existing);
      if (source == card.source) continue;
      await store.putCard(
        card.withValues({'source': source}),
        announce: false,
        touchUpdatedAt: true,
      );
      count++;
    }
    // 沿用编辑卡片的撤销行为，避免学习撤销把旧正文写回。
    if (count > 0) await store.clearSetting('undo');
    return count;
  });
  if (fixed > 0) store.changed();
  return fixed;
}

/// 返回实际回收的文件数。
Future<int> cleanOrphanMedia(AppStore store) async =>
    (await store.pruneOrphanMedia()).removed;

Future<int> deleteEmptyCards(AppStore store, List<String> cardIds) async {
  if (cardIds.isEmpty) return 0;
  final removed = await store.db.transaction(() async {
    final rows = await store.db.rows(
      r"SELECT id, source, json_extract(payload, '$.mnemonic') AS mnemonic "
      'FROM cards WHERE id IN (SELECT value FROM json_each(?))',
      [jsonEncode(cardIds)],
    );
    final parser = CardSyntaxParser();
    final confirmedEmptyIds = [
      for (final row in rows)
        if (!_hasCardContent(
          row['mnemonic'] as String? ?? '',
          _contentNodes(parser.parse(row['source'] as String).nodes),
        ))
          row['id'] as String,
    ];
    await store.deleteCards(confirmedEmptyIds, announce: false);
    return confirmedEmptyIds.length;
  });
  if (removed > 0) store.changed();
  return removed;
}
