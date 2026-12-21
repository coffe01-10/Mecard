part of 'app_store.dart';

String _cardSortOrder(CardSort sort) => switch (sort) {
  CardSort.original => 'cards.rowid',
  CardSort.due => 'ci.due_at IS NULL,ci.due_at,cards.rowid',
  CardSort.difficulty => 'ci.difficulty DESC,cards.rowid',
  CardSort.mistake => 'ci.last_mistake DESC,cards.rowid',
  CardSort.created => 'ci.created_jd DESC,cards.rowid',
};

extension CardOrganization on AppStore {
  Future<CardSort> cardSort(String deckId) async {
    final cached = _cardSortCache[deckId];
    if (cached != null) return cached;
    final name = await setting('cardSort:$deckId');
    final resolved = CardSort.values.firstWhere(
      (s) => s.name == name,
      orElse: () => CardSort.original,
    );
    _cardSortCache[deckId] = resolved;
    return resolved;
  }

  Future<void> setCardSort(String deckId, CardSort sort) async {
    await setSetting('cardSort:$deckId', sort.name);
    _cardSortCache[deckId] = sort;
    changed();
  }

  /// Merge with each card's latest tags, preserving scheduling and shared cards.
  Future<int> editTags(
    List<String> ids, {
    Iterable<String> add = const [],
    Iterable<String> remove = const [],
  }) async {
    if (ids.isEmpty) return 0;
    final count = await db.transaction(() async {
      final additions = add
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toSet();
      final removals = remove.map((s) => s.trim()).toSet();
      final updates = <StudyCard>[];
      for (final row in await db.rows(
        'SELECT payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
        [jsonEncode(ids)],
      )) {
        final current = StudyCard.fromJson(decodeObject(row['payload']));
        final tags = {...current.tags}
          ..removeAll(removals)
          ..addAll(additions);
        if (setEquals(tags, current.tags.toSet())) continue;
        updates.add(
          current.withValues({
            'tags': tags.toList(),
            'updatedAt': _nextUpdatedAt(current.effectiveUpdatedAt)
                .toIso8601String(),
          }),
        );
      }
      if (updates.isNotEmpty) {
        await _updateCardsMetadataBatch(updates, includeTags: true);
        await clearSetting('undo');
      }
      return updates.length;
    });
    if (count > 0) changed();
    return count;
  }

  /// An empty destination deletes the heading, never its cards. Chapter names
  /// are card metadata, so explicit shares must keep their menus in sync too.
  Future<int> changeChapter(String deckId, String from, String to) async {
    to = to.trim();
    if (from == to) return 0;
    final count = await db.transaction(() async {
      final ids = await cardIds(deckId: deckId, chapter: from);
      final decks = <String>{
        deckId,
        if (ids.isNotEmpty)
          for (final row in await db.rows(
            'SELECT DISTINCT deck_id FROM card_decks WHERE card_id IN (SELECT value FROM json_each(?))',
            [jsonEncode(ids)],
          ))
            row['deck_id'] as String,
      };
      if (ids.isNotEmpty) {
        final rows = await db.rows(
          'SELECT payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
          [jsonEncode(ids)],
        );
        final updates = [
          for (final row in rows)
            () {
              final current = StudyCard.fromJson(decodeObject(row['payload']));
              return current.withValues({
                'chapter': to,
                'updatedAt': _nextUpdatedAt(current.effectiveUpdatedAt)
                    .toIso8601String(),
              });
            }(),
        ];
        await _updateCardsMetadataBatch(updates);
      }
      for (final id in decks) {
        final current = await deck(id);
        if (current == null) continue;
        final removeOld =
            id == deckId || await cardCount(deckId: id, chapter: from) == 0;
        final chapters = {...current.chapters};
        if (removeOld) chapters.remove(from);
        if (to.isNotEmpty) chapters.add(to);
        await putDeck(
          DeckData.fromJson({
            ...current.toJson(),
            'chapters': chapters.toList(),
          }),
          announce: false,
        );
        final exam = await examPlan(id);
        if (removeOld && exam?.chapter == from) {
          // Do not turn a deleted chapter's exam scope into the whole deck.
          if (to.isEmpty) {
            await clearSetting('examPlan:$id');
          } else {
            await setSetting(
              'examPlan:$id',
              jsonEncode(exam!.copyWith(chapter: () => to).toJson()),
            );
          }
        }
      }
      await clearSetting('undo');
      return ids.length;
    });
    changed();
    return count;
  }

  Future<bool> _tagLeech(String id) async {
    final threshold = preferences.leechThreshold;
    if (threshold == 0) return false;
    final current = await card(id);
    if (current == null || current.tags.contains(leechTag)) return false;
    final count =
        (await db.rows(
              "SELECT count(*) n FROM reviews WHERE card_id=? AND kind='formal' AND grade=3",
              [id],
            )).single['n']
            as int;
    if (count < threshold) return false;
    await _updateCardsMetadataBatch([
      current.withValues({
        'tags': [...current.tags, leechTag],
        'updatedAt': _nextUpdatedAt(current.effectiveUpdatedAt)
            .toIso8601String(),
      }),
    ], includeTags: true);
    return true;
  }

  Future<int> tagExistingLeeches() async {
    if (preferences.leechThreshold == 0) return 0;
    final count = await db.transaction(() async {
      // 直接关联读取已达到阈值的卡片，避免对每张卡再重复查一次 reviews 计数。
      final rows = await db.rows(
        "SELECT c.payload FROM cards c "
        "WHERE c.id IN ("
        "  SELECT card_id FROM reviews WHERE kind='formal' AND grade=3 "
        "  GROUP BY card_id HAVING count(*)>=?"
        ")",
        [preferences.leechThreshold],
      );
      final updates = <StudyCard>[];
      for (final row in rows) {
        final current = StudyCard.fromJson(decodeObject(row['payload']));
        if (current.tags.contains(leechTag)) continue;
        updates.add(
          current.withValues({
            'tags': [...current.tags, leechTag],
            'updatedAt': _nextUpdatedAt(current.effectiveUpdatedAt)
                .toIso8601String(),
          }),
        );
      }
      if (updates.isNotEmpty) {
        await _updateCardsMetadataBatch(updates, includeTags: true);
        await clearSetting('undo');
      }
      return updates.length;
    });
    if (count > 0) changed();
    return count;
  }
}
