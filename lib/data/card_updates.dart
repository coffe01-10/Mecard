part of 'app_store.dart';

typedef CardUpdateChange = ({
  StudyCard before,
  StudyCard after,
  CardContentUpdate update,
});

class CardUpdatePreview {
  const CardUpdatePreview({
    required this.changes,
    required this.unmatched,
    required this.unchanged,
  });
  final List<CardUpdateChange> changes;
  final List<String> unmatched;
  final int unchanged;
}

class CardUpdateUndo {
  const CardUpdateUndo({required this.at, required this.count});
  final DateTime at;
  final int count;
}

Map<String, dynamic> _updateFields(StudyCard c) => {
  'source': c.source,
  'chapter': c.chapter,
  'tags': c.tags,
  'noteSource': c.noteSource?.toJson(),
};

bool _sameFields(StudyCard c, Map<String, dynamic> fields) =>
    c.source == fields['source'] &&
    c.chapter == fields['chapter'] &&
    listEquals(c.tags, (fields['tags'] as List).cast<String>()) &&
    (!fields.containsKey('noteSource') ||
        c.noteSource == NoteSource.fromJson(fields['noteSource']));

typedef MarkdownSyncResult = ({int added, int updated, int unchanged});

extension CardUpdates on AppStore {
  Future<Set<String>> _cardUpdateUndoMediaIds() async {
    final ids = <String>{};
    final rows = await db.rows(
      "SELECT value FROM settings WHERE key GLOB 'cardUpdateUndo:*'",
    );
    for (final row in rows) {
      try {
        final undo = jsonDecode(row['value'] as String);
        if (undo case {'cards': final List<Object?> cards}) {
          for (final entry in cards) {
            if (entry case {'before': {'source': final String source}}) {
              ids.addAll(mediaIdsIn(source));
            }
          }
        }
      } on FormatException {
        // A damaged undo snapshot cannot restore media.
      }
    }
    return ids;
  }

  Future<CardUpdateUndo?> cardUpdateUndo(String deckId) async {
    final raw = await setting('cardUpdateUndo:$deckId');
    if (raw == null) return null;
    final json = decodeObject(raw);
    return CardUpdateUndo(
      at: DateTime.parse(json['at']),
      count: (json['cards'] as List).length,
    );
  }

  /// Restores content written by the last batch update; scheduling state stays current.
  /// Cards edited again afterwards are skipped so later edits are never overwritten.
  Future<({int restored, int skipped})> undoCardUpdates(String deckId) async {
    final result = await db.transaction(() async {
      final raw = await setting('cardUpdateUndo:$deckId');
      if (raw == null) throw StateError('没有可撤销的批量更新');
      var restored = 0, skipped = 0;
      final toRestore = <StudyCard>[];
      for (final entry in decodeObject(raw)['cards'] as List) {
        final current = await card(entry['id']);
        if (current == null || !_sameFields(current, entry['after'])) {
          skipped++;
          continue;
        }
        toRestore.add(current.withValues(entry['before']));
        restored++;
      }
      if (toRestore.isNotEmpty) {
        await _putCardsBatch(toRestore, touchUpdatedAt: true);
      }
      await clearSetting('cardUpdateUndo:$deckId');
      if (restored > 0) {
        await clearSetting('undo');
        await _pruneOrphanMediaInTx();
      }
      return (restored: restored, skipped: skipped);
    });
    changed();
    return result;
  }

  Future<List<StudyCard>> cardsForUpdate(String deckId) async => (await db.rows(
    'SELECT cards.payload FROM cards JOIN card_decks ON cards.id=card_decks.card_id WHERE card_decks.deck_id=? ORDER BY cards.rowid',
    [deckId],
  )).map((r) => StudyCard.fromJson(decodeObject(r['payload']))).toList();

  /// 返回牌组中所有已记录本地文件路径的关联 Markdown 笔记路径（按出现顺序去重）。
  Future<List<String>> linkedMarkdownPaths(String deckId) async {
    final cards = await cardsForUpdate(deckId);
    final paths = <String>[];
    final seen = <String>{};
    for (final c in cards) {
      final path = c.noteSource?.path.trim() ?? '';
      if (path.isNotEmpty && seen.add(path)) paths.add(path);
    }
    return paths;
  }

  /// 为牌组绑定或解绑本地笔记文件夹，用于一键批量增量同步。
  Future<void> setDeckNoteFolder(String deckId, String folder) async {
    final current = await deck(deckId);
    if (current == null) return;
    await putDeck(
      DeckData.fromJson({
        ...current.toJson(),
        'noteFolder': folder.trim(),
        'updatedAt': DateTime.now().toIso8601String(),
      }),
    );
  }

  Future<CardUpdatePreview> previewCardUpdates(
    String deckId,
    List<CardContentUpdate> updates,
  ) async {
    final current = {for (final c in await cardsForUpdate(deckId)) c.id: c};
    final changes = <CardUpdateChange>[];
    final unmatched = <String>[];
    var unchanged = 0;
    for (final u in updates) {
      final before = current[u.id];
      if (before == null) {
        unmatched.add(u.id);
        continue;
      }
      final after = u.apply(before);
      if (before.source == after.source &&
          before.chapter == after.chapter &&
          listEquals(before.tags, after.tags)) {
        unchanged++;
      } else {
        changes.add((before: before, after: after, update: u));
      }
    }
    return CardUpdatePreview(
      changes: changes,
      unmatched: unmatched,
      unchanged: unchanged,
    );
  }

  Future<int> applyCardUpdates(
    String deckId,
    List<CardContentUpdate> updates,
  ) async {
    final count = await db.transaction(() async {
      // Reload inside the write transaction so a recent score is never replaced by the preview snapshot.
      final preview = await previewCardUpdates(deckId, updates);
      if (preview.changes.isNotEmpty) {
        await _putCardsBatch([
          for (final change in preview.changes) change.after,
        ], touchUpdatedAt: true);
      }
      if (preview.changes.isNotEmpty) {
        await clearSetting('undo');
        await setSetting(
          'cardUpdateUndo:$deckId',
          jsonEncode({
            'at': DateTime.now().toIso8601String(),
            'cards': [
              for (final change in preview.changes)
                {
                  'id': change.before.id,
                  'before': _updateFields(change.before),
                  'after': _updateFields(change.after),
                },
            ],
          }),
        );
        await _pruneOrphanMediaInTx();
      }
      return preview.changes.length;
    });
    if (count > 0) changed();
    return count;
  }

  /// 预览 Markdown 笔记同步到目标牌组后的新增、修订（含 Diff）与无变化分类。
  Future<MarkdownSyncPreview> previewMarkdownSync(
    String deckId,
    List<MarkdownCardEntry> entries, {
    String chapter = '',
    bool autoUpdateExisting = true,
    bool keepDuplicates = false,
    Set<int> excludedIndices = const {},
  }) async {
    final existing = await cardsForUpdate(deckId);
    return planMarkdownSync(
      existing,
      entries,
      defaultChapter: chapter,
      autoUpdateExisting: autoUpdateExisting,
      keepDuplicates: keepDuplicates,
      excludedIndices: excludedIndices,
    );
  }

  /// 单事务执行 Markdown 增量同步：
  /// 新增卡进入资料库（plan='library'），修订卡原地更新内容/章节/标签/来源位置，
  /// 完整保留 FSRS 记忆状态与复习历史，并写入 cardUpdateUndo 供撤销。
  /// [excludedIndices] 指定用户在预览中取消勾选的条目下标：
  /// 排除项仍保留已有卡片的匹配顺序，但不会占用新增源码。
  Future<MarkdownSyncResult> syncMarkdownEntries(
    String deckId,
    List<MarkdownCardEntry> entries, {
    String chapter = '',
    bool autoUpdateExisting = true,
    bool keepDuplicates = false,
    Set<int> excludedIndices = const {},
    List<ImportMedia> media = const [],
    bool announce = true,
  }) async {
    final result = await db.transaction(() async {
      final d = (await deck(deckId))!;
      final existing = await cardsForUpdate(deckId);
      final preview = planMarkdownSync(
        existing,
        entries,
        defaultChapter: chapter,
        autoUpdateExisting: autoUpdateExisting,
        keepDuplicates: keepDuplicates,
        excludedIndices: excludedIndices,
      );
      final chapters = [...d.chapters];
      final usedMedia = <String>{};
      final undoEntries = <Map<String, dynamic>>[];
      var added = 0;
      var updated = 0;
      var unchanged = 0;

      final toSave = <StudyCard>[];
      for (final item in preview.items) {
        if (excludedIndices.contains(item.index)) continue;
        if (item.kind == MarkdownSyncKind.unchanged) {
          unchanged++;
          continue;
        }
        switch (item.kind) {
          case MarkdownSyncKind.added:
            final card = StudyCard(
              id: newId(),
              deckId: deckId,
              source: item.entry.source,
              chapter: item.targetChapter,
              tags: item.entry.tags,
              plan: 'library',
              noteSource: item.entry.noteSource.isEmpty
                  ? null
                  : item.entry.noteSource,
            );
            toSave.add(card);
            usedMedia.addAll(mediaIdsIn(card.source));
            if (item.targetChapter.isNotEmpty &&
                !chapters.contains(item.targetChapter)) {
              chapters.add(item.targetChapter);
            }
            added++;
          case MarkdownSyncKind.updated:
            final before = item.before!;
            final after = item.after!;
            toSave.add(after);
            usedMedia.addAll(mediaIdsIn(after.source));
            if (after.chapter.isNotEmpty && !chapters.contains(after.chapter)) {
              chapters.add(after.chapter);
            }
            undoEntries.add({
              'id': before.id,
              'before': _updateFields(before),
              'after': _updateFields(after),
            });
            updated++;
          case MarkdownSyncKind.unchanged:
            break;
        }
      }

      if (toSave.isNotEmpty) {
        await _putCardsBatch(toSave, touchUpdatedAt: true);
      }

      final mediaToInsert = [
        for (final m in media)
          if (usedMedia.contains(m.id)) m,
      ];
      if (mediaToInsert.isNotEmpty) {
        await db.batch((batch) {
          for (final m in mediaToInsert) {
            batch.customStatement(
              'INSERT OR IGNORE INTO media VALUES (?,?,?)',
              [m.id, m.name, m.bytes],
            );
          }
        });
      }

      if (chapters.length != d.chapters.length) {
        await putDeck(
          DeckData.fromJson({
            ...d.toJson(),
            'chapters': chapters,
            'updatedAt': DateTime.now().toIso8601String(),
          }),
          announce: false,
        );
      }

      if (undoEntries.isNotEmpty) {
        await clearSetting('undo');
        await setSetting(
          'cardUpdateUndo:$deckId',
          jsonEncode({
            'at': DateTime.now().toIso8601String(),
            'cards': undoEntries,
          }),
        );
        await _pruneOrphanMediaInTx();
      }

      return (added: added, updated: updated, unchanged: unchanged);
    });
    if (announce && (result.added > 0 || result.updated > 0)) changed();
    return result;
  }
}
