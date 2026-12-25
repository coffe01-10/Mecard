import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../domain/entities.dart';
import 'card_syntax.dart';
import 'markdown_import.dart';
import 'table_import.dart';

class CardContentUpdate {
  const CardContentUpdate({
    required this.id,
    required this.source,
    this.chapter,
    this.tags,
    this.noteSource,
  });
  final String id, source;
  final String? chapter;
  final List<String>? tags;
  final NoteSource? noteSource;
  StudyCard apply(StudyCard card) => card.withValues({
    'source': source,
    if (chapter != null) 'chapter': chapter,
    if (tags != null) 'tags': tags,
    if (noteSource != null) 'noteSource': noteSource!.toJson(),
  });
}

/// Markdown 增量同步单条卡片的分类结果。
enum MarkdownSyncKind { added, updated, unchanged }

/// Markdown 增量同步命中已有卡片的方式。
enum MarkdownMatchBy { anchorId, noteLocation, exactSource, none }

/// Markdown 增量同步预览中的单张卡片计划项。
class MarkdownSyncItem {
  const MarkdownSyncItem({
    required this.index,
    required this.entry,
    required this.kind,
    required this.matchedBy,
    required this.targetChapter,
    this.before,
    this.after,
  });

  final int index;
  final MarkdownCardEntry entry;
  final MarkdownSyncKind kind;
  final MarkdownMatchBy matchedBy;
  final String targetChapter;
  final StudyCard? before;
  final StudyCard? after;
}

/// Markdown 增量同步整体预览。
class MarkdownSyncPreview {
  const MarkdownSyncPreview({required this.items});

  final List<MarkdownSyncItem> items;

  List<MarkdownSyncItem> get addedItems => [
    for (final item in items)
      if (item.kind == MarkdownSyncKind.added) item,
  ];

  List<MarkdownSyncItem> get updatedItems => [
    for (final item in items)
      if (item.kind == MarkdownSyncKind.updated) item,
  ];

  List<MarkdownSyncItem> get unchangedItems => [
    for (final item in items)
      if (item.kind == MarkdownSyncKind.unchanged) item,
  ];

  int get addedCount => addedItems.length;
  int get updatedCount => updatedItems.length;
  int get unchangedCount => unchangedItems.length;
}

/// 对比目标牌组已有卡片与 Markdown 解析条目，按优先级计算新增 / 修订 / 无变化计划。
/// 先按笔记身份与锚点或题面匹配修订，再按修订后的源码去重。
MarkdownSyncPreview planMarkdownSync(
  List<StudyCard> existing,
  List<MarkdownCardEntry> entries, {
  String defaultChapter = '',
  bool autoUpdateExisting = true,
  bool keepDuplicates = false,
  Set<int> excludedIndices = const {},
}) {
  final usedIds = <String>{};
  final sourceCounts = <String, int>{};
  // 预建哈希索引，将 O(N×M) 双重线性扫描降至 O(N+M)
  final cardOrder = <String, int>{};
  final byAnchorId = <String, List<StudyCard>>{};
  final byHeadingAndFp = <String, List<StudyCard>>{};
  final existingWithNoteHeading = <StudyCard>[];
  for (var idx = 0; idx < existing.length; idx++) {
    final card = existing[idx];
    cardOrder[card.id] = idx;
    sourceCounts.update(card.source, (n) => n + 1, ifAbsent: () => 1);
    final ns = card.noteSource;
    if (ns == null) continue;
    if (ns.anchorId.isNotEmpty) {
      byAnchorId.putIfAbsent(ns.anchorId, () => []).add(card);
    }
    if (ns.path.isNotEmpty || ns.file.isNotEmpty) {
      existingWithNoteHeading.add(card);
      if (ns.fingerprint.isNotEmpty) {
        final fpKey = '${ns.heading}\u0000${ns.fingerprint}';
        byHeadingAndFp.putIfAbsent(fpKey, () => []).add(card);
      }
    }
  }
  // 仅当存在需要按题面核心内容兜底匹配的条目时再懒加载 core 索引
  Map<String, List<StudyCard>>? byHeadingAndCore;
  Map<String, List<StudyCard>> headingCoreIndex() {
    if (byHeadingAndCore != null) return byHeadingAndCore!;
    final map = <String, List<StudyCard>>{};
    for (final card in existingWithNoteHeading) {
      final core = _coreQuestionKey(card.source);
      if (core.isEmpty) continue;
      final key = '${card.noteSource!.heading}\u0000$core';
      map.putIfAbsent(key, () => []).add(card);
    }
    return byHeadingAndCore = map;
  }

  final items = <MarkdownSyncItem>[];
  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    final targetChapter = entry.chapter.isEmpty
        ? defaultChapter
        : entry.chapter;
    StudyCard? matched;
    var matchedBy = MarkdownMatchBy.none;

    if (autoUpdateExisting) {
      // ① 优先按手写锚点 anchorId 精确匹配。
      final anchorId = entry.noteSource.anchorId;
      if (anchorId.isNotEmpty) {
        final anchorCandidates = byAnchorId[anchorId];
        if (anchorCandidates != null) {
          matched = _matchNote(
            anchorCandidates.where((card) => !usedIds.contains(card.id)),
            entry.noteSource,
          );
          if (matched != null) matchedBy = MarkdownMatchBy.anchorId;
        }
      }

      // ② 同笔记文件名 + 标题路径 + 题面指纹/核心内容匹配。
      if (matched == null && entry.noteSource.file.isNotEmpty) {
        final heading = entry.noteSource.heading;
        final entryFp = entry.noteSource.fingerprint;
        final entryCore = _coreQuestionKey(entry.source);
        final fpList = entryFp.isEmpty
            ? null
            : byHeadingAndFp['$heading\u0000$entryFp'];
        final coreList = entryCore.isEmpty
            ? null
            : headingCoreIndex()['$heading\u0000$entryCore'];
        if (fpList != null || coreList != null) {
          final combined = <StudyCard>[];
          final seenCardIds = <String>{};
          void addEligible(List<StudyCard>? list) {
            if (list == null) return;
            for (final card in list) {
              if (usedIds.contains(card.id)) continue;
              final ns = card.noteSource!;
              if (anchorId.isNotEmpty &&
                  ns.anchorId.isNotEmpty &&
                  ns.anchorId != anchorId) {
                continue;
              }
              if (seenCardIds.add(card.id)) combined.add(card);
            }
          }

          addEligible(fpList);
          addEligible(coreList);
          if (combined.length > 1) {
            combined.sort(
              (a, b) => cardOrder[a.id]!.compareTo(cardOrder[b.id]!),
            );
          }
          if (combined.isNotEmpty) {
            matched = _matchNote(combined, entry.noteSource);
            if (matched != null) matchedBy = MarkdownMatchBy.noteLocation;
          }
        }
      }
    }

    if (matched == null) {
      items.add(
        MarkdownSyncItem(
          index: i,
          entry: entry,
          kind: MarkdownSyncKind.added,
          matchedBy: MarkdownMatchBy.none,
          targetChapter: targetChapter,
        ),
      );
      continue;
    }

    usedIds.add(matched.id);

    final mergedNoteSource = _mergeNoteSource(
      matched.noteSource,
      entry.noteSource,
    );
    final contentChanged =
        matched.source != entry.source ||
        matched.chapter != targetChapter ||
        !_sameStringList(matched.tags, entry.tags);
    final sourceMetaChanged = matched.noteSource != mergedNoteSource;

    if (!contentChanged && !sourceMetaChanged) {
      items.add(
        MarkdownSyncItem(
          index: i,
          entry: entry,
          kind: MarkdownSyncKind.unchanged,
          matchedBy: matchedBy,
          targetChapter: targetChapter,
          before: matched,
        ),
      );
      continue;
    }

    final after = matched.withValues({
      'source': entry.source,
      'chapter': targetChapter,
      'tags': entry.tags,
      'noteSource': mergedNoteSource?.toJson(),
    });
    if (after.source != matched.source && !excludedIndices.contains(i)) {
      sourceCounts[matched.source] = sourceCounts[matched.source]! - 1;
      sourceCounts.update(after.source, (n) => n + 1, ifAbsent: () => 1);
    }
    items.add(
      MarkdownSyncItem(
        index: i,
        entry: entry,
        kind: MarkdownSyncKind.updated,
        matchedBy: matchedBy,
        targetChapter: targetChapter,
        before: matched,
        after: after,
      ),
    );
  }
  // 修订可能移走原有源码。先确定所有修订，再判断哪条新增仍然重复。
  if (!keepDuplicates) {
    for (final item in items) {
      if (item.kind != MarkdownSyncKind.added) continue;
      final source = item.entry.source;
      if ((sourceCounts[source] ?? 0) > 0) {
        items[item.index] = MarkdownSyncItem(
          index: item.index,
          entry: item.entry,
          kind: MarkdownSyncKind.unchanged,
          matchedBy: MarkdownMatchBy.exactSource,
          targetChapter: item.targetChapter,
        );
      } else if (!excludedIndices.contains(item.index)) {
        sourceCounts[source] = 1;
      }
    }
  }
  return MarkdownSyncPreview(items: items);
}

// 无路径的旧记录或粘贴输入仍可匹配。候选来自不同文件时，保留各自的学习记录。
StudyCard? _matchNote(Iterable<StudyCard> candidates, NoteSource incoming) {
  StudyCard? fallback;
  var ambiguous = false;
  for (final card in candidates) {
    final source = card.noteSource!;
    if (incoming.path.isNotEmpty && source.path.isNotEmpty) {
      if (_sameNotePath(incoming.path, source.path)) return card;
      continue;
    }
    if (source.file.isNotEmpty &&
        incoming.file.isNotEmpty &&
        source.file != incoming.file) {
      continue;
    }
    final previous = fallback?.noteSource;
    if (previous != null &&
        (previous.file != source.file ||
            !_sameNotePath(previous.path, source.path))) {
      ambiguous = true;
    }
    fallback ??= card;
  }
  return ambiguous ? null : fallback;
}

bool _sameNotePath(String a, String b) {
  if (a == b) return true;
  if (a.isEmpty || b.isEmpty) return false;
  final style = a.startsWith('/') && !a.startsWith('//') ? p.posix : p.windows;
  return style.equals(a, b);
}

NoteSource? _mergeNoteSource(NoteSource? existing, NoteSource incoming) {
  if (incoming.isEmpty) return existing;
  final preservePath =
      incoming.path.isEmpty &&
      existing != null &&
      existing.path.isNotEmpty &&
      (incoming.file.isEmpty || existing.file == incoming.file);
  final merged = NoteSource(
    file: incoming.file.isNotEmpty ? incoming.file : (existing?.file ?? ''),
    heading: incoming.heading,
    anchorId: incoming.anchorId.isNotEmpty
        ? incoming.anchorId
        : (existing?.anchorId ?? ''),
    path: preservePath ? existing.path : incoming.path,
    fingerprint: incoming.fingerprint,
  );
  return merged.isEmpty ? null : merged;
}

String _coreQuestionKey(String source) {
  final parsed = CardSyntaxParser().parse(source);
  final raw = parsed.questionText.trim().isNotEmpty
      ? parsed.questionText
      : parsed.plainText;
  return raw.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
}

bool _sameStringList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

List<CardContentUpdate> readCardUpdates(ImportTable table) {
  final headers = table
      .headers(true)
      .map((s) => s.replaceFirst('\ufeff', '').toLowerCase())
      .toList();
  int? column(List<String> labels) {
    final i = headers.indexWhere(labels.contains);
    return i < 0 ? null : i;
  }

  final id = column(['卡片id', 'id']);
  final source = column(['卡片内容', 'source']);
  final chapter = column(['章节', 'chapter']);
  final tags = column(['标签', 'tags']);
  if (id == null || source == null) {
    throw const FormatException('更新表需要“卡片ID”和“卡片内容”两列，请先导出更新表');
  }
  final seen = <String>{};
  return [
    for (var i = 1; i < table.rows.length; i++)
      (() {
        final row = table.rows[i];
        final key = row[id].trim();
        if (key.isEmpty) throw FormatException('第 ${i + 1} 行缺少卡片ID');
        if (!seen.add(key)) throw FormatException('第 ${i + 1} 行重复使用卡片ID：$key');
        if (row[source].trim().isEmpty) {
          throw FormatException('第 ${i + 1} 行卡片内容为空，请补全或移除该行');
        }
        return CardContentUpdate(
          id: key,
          source: row[source],
          chapter: chapter == null ? null : row[chapter].trim(),
          tags: tags == null ? null : _updateTags(row[tags]),
        );
      })(),
  ];
}

List<String> _updateTags(String text) {
  final trimmed = text.trim();
  if (trimmed.startsWith('[')) {
    try {
      final values = jsonDecode(trimmed);
      if (values is! List || values.any((v) => v is! String)) {
        throw const FormatException('标签数组中只能填写文字');
      }
      return values.cast<String>().toSet().toList();
    } on FormatException catch (e) {
      if (e.message == '标签数组中只能填写文字') rethrow;
      // 非 JSON 数组（如普通标签 `[重点]`），回退到分隔符拆分。
    }
  }
  return text
      .split(RegExp(r'[,，;；、]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toSet()
      .toList();
}

String cardUpdatesTable(Iterable<StudyCard> cards, {String delimiter = ','}) {
  String cell(String text) => '"${text.replaceAll('"', '""')}"';
  final rows = [
    ['卡片ID', '卡片内容', '章节', '标签'],
    for (final c in cards)
      [
        c.id,
        c.source,
        c.chapter,
        c.tags.any(
              (t) =>
                  RegExp(r'[,，;；、\r\n]').hasMatch(t) ||
                  t.trim().startsWith('['),
            )
            ? jsonEncode(c.tags)
            : c.tags.join(';'),
      ],
  ];
  return rows.map((r) => r.map(cell).join(delimiter)).join('\r\n');
}

Uint8List exportCardUpdates(Iterable<StudyCard> cards) =>
    Uint8List.fromList(utf8.encode('\ufeff${cardUpdatesTable(cards)}'));
