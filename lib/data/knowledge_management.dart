part of 'app_store.dart';

extension KnowledgeManagement on AppStore {
  static const deckPresetsSetting = 'deckPresets';
  static const filteredDecksSetting = 'filteredDecks';

  /// 获取某牌组及其全部后代子牌组 ID（防环遍历）。
  Future<Set<String>> descendantDeckIds(String rootId) async {
    final all = await decks();
    final children = <String, List<String>>{};
    for (final d in all) {
      final parent = d.parentDeckId;
      if (parent != null && parent.isNotEmpty) {
        children.putIfAbsent(parent, () => []).add(d.id);
      }
    }
    final result = <String>{rootId};
    final stack = <String>[rootId];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      for (final child in children[current] ?? const <String>[]) {
        if (result.add(child)) stack.add(child);
      }
    }
    return result;
  }

  /// 检查把 [deckId] 的父牌组设为 [candidateParentId] 是否合法（不产生自引用或环路）。
  Future<bool> canSetParentDeck(
    String deckId,
    String? candidateParentId,
  ) async {
    if (candidateParentId == null || candidateParentId.isEmpty) return true;
    if (candidateParentId == deckId) return false;
    final descendants = await descendantDeckIds(deckId);
    return !descendants.contains(candidateParentId);
  }

  /// 批量设置卡片多色旗标（0=清除，1..5=红/橙/绿/蓝/紫）。
  Future<int> setCardFlag(Iterable<String> ids, int flag) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return 0;
    final clamped = flag.clamp(0, 5);
    final count = await db.transaction(
      () => _patchCardMetadata(
        list,
        assignment: clamped == 0
            ? r"payload=json_set(json_remove(payload,'$.flag'),'$.updatedAt',?)"
            : r"payload=json_set(payload,'$.flag',?,'$.updatedAt',?)",
        params: [if (clamped != 0) clamped],
        skipFlag: clamped,
      ),
    );
    if (count > 0) changed();
    return count;
  }

  /// 将卡片共享关联到另一个牌组（保留原牌组关联与单一 FSRS 学习进度）。
  Future<int> shareCardsToDeck(
    Iterable<String> ids,
    String targetDeckId,
  ) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return 0;
    var added = 0;
    await db.transaction(() async {
      if ((await db.rows('SELECT 1 FROM decks WHERE id=? LIMIT 1', [
        targetDeckId,
      ])).isEmpty) {
        throw const FormatException('目标牌组不存在');
      }
      final existing = (await db.rows(
        'SELECT card_id FROM card_decks WHERE deck_id=? AND card_id IN (SELECT value FROM json_each(?))',
        [targetDeckId, jsonEncode(list)],
      )).map((r) => r['card_id'] as String).toSet();
      final candidateIds = [
        for (final id in list)
          if (!existing.contains(id)) id,
      ];
      if (candidateIds.isEmpty) return;
      // 仅对真实存在的卡片建立共享关系，避免插入悬空 card_decks 记录，同时直接获取 payload 用于推进 updatedAt。
      final cardRows = await db.rows(
        'SELECT id, payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
        [jsonEncode(candidateIds)],
      );
      if (cardRows.isEmpty) return;
      final toAdd = [for (final r in cardRows) r['id'] as String];
      await db.batch((batch) {
        for (final id in toAdd) {
          // card_decks_shared_ai 触发器会自动以正确列序 (deck_id, card_id) 维护 card_shared_decks。
          batch.customStatement(
            'INSERT OR IGNORE INTO card_decks VALUES (?,?)',
            [id, targetDeckId],
          );
        }
      });
      // 推进被共享卡片的 updatedAt，确保跨端同步感知 card_decks 变化。
      final bumped = [
        for (final r in cardRows)
          (() {
            final c = StudyCard.fromJson(decodeObject(r['payload']));
            return c.copyWith(updatedAt: _nextUpdatedAt(c.effectiveUpdatedAt));
          })(),
      ];
      await _updateCardsMetadataBatch(bumped);
      added = toAdd.length;
      await clearSetting('undo');
    });
    if (added > 0) changed();
    return added;
  }

  /// 查询反向链接：通过 `card_links` 主键索引 O(1) 找出正文引用了当前卡片的所有卡片。
  Future<List<StudyCard>> backlinksFor(String cardId) async {
    if (cardId.isEmpty) return const [];
    final rows = await db.rows(
      'SELECT c.payload FROM card_links l '
      'JOIN cards c ON c.id=l.source_card_id '
      'WHERE l.target_card_id=? AND l.source_card_id!=? '
      'ORDER BY c.rowid DESC LIMIT 50',
      [cardId, cardId],
    );
    return [
      for (final r in rows) StudyCard.fromJson(decodeObject(r['payload'])),
    ];
  }

  /// 为选中问答卡生成共享同一 noteId 的反向卡（独立排期、初始在资料库）。
  Future<int> createReverseCards(Iterable<String> ids) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return 0;
    var created = 0;
    await db.transaction(() async {
      final rows = await db.rows(
        'SELECT payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
        [jsonEncode(list)],
      );
      final toSave = <StudyCard>[];
      for (final r in rows) {
        final orig = StudyCard.fromJson(decodeObject(r['payload']));
        final reversedSource = reverseCardSource(orig.source);
        if (reversedSource == null) continue;
        final noteId = orig.noteId ?? 'note_${orig.id}';
        if (orig.noteId == null) {
          toSave.add(orig.withValues({'noteId': noteId}));
        }
        toSave.add(
          StudyCard(
            id: newId(),
            deckId: orig.deckId,
            source: reversedSource,
            chapter: orig.chapter,
            tags: [...orig.tags],
            plan: orig.plan == 'active' ? 'active' : 'library',
            enrolledAt: orig.plan == 'active' ? DateTime.now() : null,
            noteId: noteId,
            cardVariant: 'reverse',
            noteSource: orig.noteSource,
          ),
        );
        created++;
      }
      if (toSave.isNotEmpty) {
        await _putCardsBatch(toSave, touchUpdatedAt: true);
      }
      if (created > 0) await clearSetting('undo');
    });
    if (created > 0) changed();
    return created;
  }

  /// 将包含多组挖空或图片遮挡的卡片拆分为独立排期的多张子卡（共享同一 noteId）。
  /// 保留原卡以防误删进度；调用方可按需暂停或移除原卡。
  Future<({int sourceCards, int createdSubcards})> splitCardsIntoSubcards(
    Iterable<String> ids, {
    bool pauseOriginal = false,
  }) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return (sourceCards: 0, createdSubcards: 0);
    var sourceCount = 0;
    var created = 0;
    await db.transaction(() async {
      final rows = await db.rows(
        'SELECT payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
        [jsonEncode(list)],
      );
      final toSave = <StudyCard>[];
      for (final r in rows) {
        final orig = StudyCard.fromJson(decodeObject(r['payload']));
        final clozeParts = splitClozeSubcards(orig.source);
        final maskParts = clozeParts.isEmpty
            ? splitMaskSubcards(orig.source)
            : const <({String group, String source})>[];
        final isCloze = clozeParts.isNotEmpty;
        final parts = isCloze ? clozeParts : maskParts;
        if (parts.length < 2) continue;
        sourceCount++;
        final noteId = orig.noteId ?? 'note_${orig.id}';
        if (orig.noteId == null || (pauseOriginal && orig.plan == 'active')) {
          toSave.add(
            orig.withValues({
              'noteId': noteId,
              if (pauseOriginal && orig.plan == 'active') 'plan': 'paused',
            }),
          );
        }
        for (final part in parts) {
          toSave.add(
            StudyCard(
              id: newId(),
              deckId: orig.deckId,
              source: part.source,
              chapter: orig.chapter,
              tags: [...orig.tags],
              plan: orig.plan == 'active' ? 'active' : 'library',
              enrolledAt: orig.plan == 'active' ? DateTime.now() : null,
              noteId: noteId,
              cardVariant: '${isCloze ? 'cloze' : 'mask'}:${part.group}',
              noteSource: orig.noteSource,
            ),
          );
          created++;
        }
      }
      if (toSave.isNotEmpty) {
        await _putCardsBatch(toSave, touchUpdatedAt: true);
      }
      if (created > 0) await clearSetting('undo');
    });
    if (created > 0) changed();
    return (sourceCards: sourceCount, createdSubcards: created);
  }

  /// 读取全部牌组选项预设。
  Future<List<DeckPreset>> deckPresets() async {
    final raw = await setting(deckPresetsSetting);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return [
        for (final item in list)
          if (item is Map) DeckPreset.fromJson(Map<String, dynamic>.from(item)),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// 保存牌组选项预设，并自动将最新上限与算法参数同步应用到全部绑定该预设的牌组。
  Future<int> saveDeckPreset(DeckPreset preset) async {
    var affectedDecks = 0;
    await db.transaction(() async {
      final list = [...await deckPresets()];
      final idx = list.indexWhere((p) => p.id == preset.id);
      if (idx >= 0) {
        list[idx] = preset;
      } else {
        list.add(preset);
      }
      await setSetting(
        deckPresetsSetting,
        jsonEncode([for (final p in list) p.toJson()]),
      );
      final allDecks = await _readDecks();
      for (final d in allDecks) {
        if (d.presetId != preset.id) continue;
        affectedDecks++;
        final nextDeck = DeckData(
          id: d.id,
          name: d.name,
          description: d.description,
          group: d.group,
          parentDeckId: d.parentDeckId,
          presetId: preset.id,
          newLimit: preset.newLimit,
          reviewLimit: preset.reviewLimit,
          params: preset.params,
          targetRetention: preset.targetRetention,
          maxInterval: preset.maxInterval,
          noteFolder: d.noteFolder,
          chapters: d.chapters,
          sortOrder: d.sortOrder,
        );
        await putDeck(nextDeck, announce: false);
      }
    });
    changed();
    return affectedDecks;
  }

  /// 删除牌组选项预设（已绑定牌组保留当前数值，仅解除预设绑定）。
  Future<void> deleteDeckPreset(String presetId) async {
    await db.transaction(() async {
      final list = [
        for (final p in await deckPresets())
          if (p.id != presetId) p,
      ];
      await setSetting(
        deckPresetsSetting,
        jsonEncode([for (final p in list) p.toJson()]),
      );
      final allDecks = await _readDecks();
      for (final d in allDecks) {
        if (d.presetId != presetId) continue;
        await putDeck(
          DeckData(
            id: d.id,
            name: d.name,
            description: d.description,
            group: d.group,
            parentDeckId: d.parentDeckId,
            presetId: null,
            newLimit: d.newLimit,
            reviewLimit: d.reviewLimit,
            params: d.params,
            targetRetention: d.targetRetention,
            maxInterval: d.maxInterval,
            noteFolder: d.noteFolder,
            chapters: d.chapters,
            sortOrder: d.sortOrder,
          ),
          announce: false,
        );
      }
    });
    changed();
  }

  /// 读取全部保存的跨牌组动态筛选牌组。
  Future<List<FilteredDeck>> filteredDecks() async {
    final raw = await setting(filteredDecksSetting);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return [
        for (final item in list)
          if (item is Map)
            FilteredDeck.fromJson(Map<String, dynamic>.from(item)),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveFilteredDeck(FilteredDeck deck) async {
    final list = [...await filteredDecks()];
    final idx = list.indexWhere((d) => d.id == deck.id);
    if (idx >= 0) {
      list[idx] = deck;
    } else {
      list.add(deck);
    }
    await setSetting(
      filteredDecksSetting,
      jsonEncode([for (final d in list) d.toJson()]),
    );
    changed();
  }

  Future<void> deleteFilteredDeck(String id) async {
    final list = [
      for (final d in await filteredDecks())
        if (d.id != id) d,
    ];
    await setSetting(
      filteredDecksSetting,
      jsonEncode([for (final d in list) d.toJson()]),
    );
    changed();
  }

  /// 跨牌组执行结构化查询，返回匹配卡片（下推 SQLite WHERE 与 LIMIT，支持筛选牌组与全局高级搜索）。
  Future<List<StudyCard>> queryCardsBySearch(
    String rawQuery, {
    String? deckId,
    bool includeSubdecks = false,
    String? chapter,
    String? focus,
    int? limit,
    CardSort sort = CardSort.due,
    DateTime? at,
  }) async {
    final now = at ?? DateTime.now();
    final dayEndAt = studyDayEnd(now);
    final parsed = parseSearchQuery(rawQuery);
    final allDecks = await decks();
    final decksById = {for (final d in allDecks) d.id: d};
    final orderSql = _cardSortOrder(sort);
    // 全局检索含 FTS5 词项时以 cards_fts 倒排索引作驱动表，强制走索引点查而非 SCAN cards。
    String? drivenFts;
    if (deckId == null && parsed.textTerms.isNotEmpty) {
      for (final term in parsed.textTerms) {
        final fts = _ftsTrigramQuery(term);
        if (fts != null) {
          drivenFts = fts;
          break;
        }
      }
    }
    final (structSql, structArgs, needsMemoryCheck) = parsed.isEmpty
        ? ('', const <Object>[], false)
        : _structuredSearchWhere(
            parsed,
            allDecks: allDecks,
            now: now,
            studyDayEndAt: dayEndAt,
            drivenFtsTerm: drivenFts,
          );
    final (baseFrom, scopeArgs) = deckId == null
        ? (drivenFts != null
              ? (
                  ' FROM (SELECT rowid FROM cards_fts WHERE cards_fts MATCH ?) fts '
                      'CROSS JOIN cards ON cards.rowid=fts.rowid '
                      'CROSS JOIN card_index ci ON ci.rid=cards.rowid WHERE 1=1',
                  <Object>[drivenFts],
                )
              : (
                  ' FROM cards JOIN card_index ci ON ci.rid=cards.rowid WHERE 1=1',
                  const <Object>[],
                ))
        : _cardFilter(
            deckId: deckId,
            deckIds: includeSubdecks ? await descendantDeckIds(deckId) : null,
            chapter: chapter,
            focus: focus,
          );
    final baseArgs = [...scopeArgs, ...structArgs];
    if (!needsMemoryCheck) {
      final limitSql = limit != null ? ' LIMIT ?' : '';
      final rows = await db.rows(
        'SELECT cards.payload$baseFrom$structSql ORDER BY $orderSql$limitSql',
        [...baseArgs, ?limit],
      );
      return [
        for (final row in rows)
          StudyCard.fromJson(decodeObject(row['payload'])),
      ];
    }
    final rows = await db.rows(
      'SELECT cards.payload, cards.search_text$baseFrom$structSql ORDER BY $orderSql',
      baseArgs,
    );
    final matched = <StudyCard>[];
    for (final row in rows) {
      final c = StudyCard.fromJson(decodeObject(row['payload']));
      if (matchesStructuredCard(
        c,
        parsed,
        decksById: decksById,
        now: now,
        studyDayEndAt: dayEndAt,
        searchText: row['search_text'] as String?,
      )) {
        matched.add(c);
        if (limit != null && matched.length >= limit) break;
      }
    }
    return matched;
  }

  /// 筛选牌组单卡评分：reschedule 为 true 时按正式 FSRS-6 更新长期排期，否则作为独立练习仅记录用时。
  Future<void> gradeFilteredCard(
    String cardId,
    RecallGrade grade, {
    required bool reschedule,
    required int elapsedMs,
    bool relearning = false,
    DateTime? at,
  }) async {
    if (_submitting) return;
    _submitting = true;
    try {
      final now = at ?? DateTime.now();
      final cappedMs = _capElapsedMs(elapsedMs);
      await db.transaction(() async {
        final c = await card(cardId);
        if (c == null) return;
        // 若卡片当日已被重置进度（resetAt），重置前的旧正式记录不应阻止当日重新正式学习。
        final dayStartMs = studyDayStart(now).millisecondsSinceEpoch;
        final formalSinceMs = c.resetAt == null
            ? dayStartMs
            : math.max(dayStartMs, c.resetAt!.millisecondsSinceEpoch + 1);
        if (!reschedule ||
            relearning ||
            (await db.rows(
              "SELECT 1 FROM review_index WHERE card_id=? AND kind='formal' AND reviewed_at>=? AND reviewed_at<? LIMIT 1",
              [c.id, formalSinceMs, studyDayEnd(now).millisecondsSinceEpoch],
            )).isNotEmpty) {
          await db.customStatement(
            'INSERT INTO practice_activity(id,studied_at,elapsed_ms,card_id,grade) VALUES (?,?,?,?,?)',
            [
              newId(),
              now.millisecondsSinceEpoch,
              cappedMs,
              c.id,
              grade.appCode,
            ],
          );
          return;
        }
        final d = await deck(c.deckId);
        if (d == null) return;
        final model = algorithmForDeck(d);
        final interval = _studyInterval(c.lastReview, now);
        final previous = await _memoryForReview(model, c);
        final state = model.review(previous, grade, interval);
        final intervals = _scheduledIntervals(
          model,
          c,
          previous,
          interval,
          now,
        );
        final days = intervals[grade] ?? model.nextInterval(state.stability);
        final updated = c.copyWith(
          plan: 'active',
          state: state.toJsonString(),
          dueAt: _nextDue(now, days),
          scheduledAsNew: false,
          lastReview: now,
          firstLearned: c.firstLearned ?? now,
          updatedAt: _nextUpdatedAt(c.effectiveUpdatedAt, now),
          enrolledAt: c.enrolledAt ?? now,
          buriedUntil: null,
          algorithm: fsrs6Version,
        );
        final log = <String, dynamic>{
          'card_id': c.id,
          'grade': grade.appCode,
          'reviewed_at': now.toIso8601String(),
          'elapsed_ms': cappedMs,
          'algo_version': fsrs6Version,
          'stage': c.firstLearned == null ? 'new' : 'review',
          'interval_days': interval,
          'study_day': studyDayKey(now),
          'sr_state_after': updated.state,
          'scheduled_interval_days': days,
        };
        if (previous != null &&
            (await db.rows(
              "SELECT 1 FROM reviews WHERE card_id=? AND kind IN ('formal','import') LIMIT 1",
              [c.id],
            )).isEmpty) {
          log['sr_state_before'] = previous.toJsonString();
        }
        await db.customStatement(
          'UPDATE cards SET plan=?, due_at=?, enrolled_at=?, first_learned=?, payload=? WHERE id=?',
          [
            updated.plan,
            updated.dueAt?.millisecondsSinceEpoch,
            (updated.enrolledAt ?? updated.createdAt).millisecondsSinceEpoch,
            updated.firstLearned?.millisecondsSinceEpoch,
            jsonEncode(updated.toJson()),
            updated.id,
          ],
        );
        await db.customStatement(
          'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
          [
            newId(),
            c.id,
            c.deckId,
            now.millisecondsSinceEpoch,
            grade.appCode,
            'formal',
            cappedMs,
            jsonEncode(log),
          ],
        );
        if (grade == RecallGrade.forgot) {
          await _tagLeech(c.id);
        }
        await clearSetting('undo');
      });
      changed();
    } finally {
      _submitting = false;
    }
  }

  /// 应用内批量查找与替换预览，返回可直接交给 [applyCardUpdates] 的修订列表（自动支持单步批量撤销）。
  Future<({List<CardContentUpdate> updates, int matchCount})>
  previewFindReplace(
    String deckId, {
    required String find,
    required String replace,
    bool regex = false,
    bool caseSensitive = false,
    Iterable<String>? cardIds,
  }) async {
    if (find.isEmpty) {
      return (updates: const <CardContentUpdate>[], matchCount: 0);
    }
    // 先校验正则合法性与 ReDoS 风险，不合法直接抛出 FormatException 给界面提示。
    compileSafeSearchRegExp(find, regex: regex, caseSensitive: caseSensitive);
    final all = await cardsForUpdate(deckId);
    final filter = cardIds?.toSet();
    final pairs = [
      for (final c in all)
        if (filter == null || filter.contains(c.id))
          (id: c.id, source: c.source),
    ];
    final input = (
      cards: pairs,
      find: find,
      replace: replace,
      regex: regex,
      caseSensitive: caseSensitive,
    );
    return kIsWeb || pairs.length < 200
        ? _previewFindReplaceWorker(input)
        : compute(_previewFindReplaceWorker, input);
  }

  /// 在指定牌组内按规范化题面查找重复卡片组。
  /// 只读拉取轻量 `(rowid, source)` 后在后台 Isolate 完成规范化分组，绝不在事务锁内阻塞或让步。
  Future<List<List<StudyCard>>> findDeckDuplicates(String deckId) async {
    final sources = await db.rows(
      'SELECT c.rowid rid, c.source FROM card_decks cd '
      'JOIN cards c ON c.id=cd.card_id WHERE cd.deck_id=? ORDER BY c.rowid',
      [deckId],
    );
    if (sources.length < 2) return const [];
    final pairs = [
      for (final row in sources)
        (rid: row['rid'] as int, source: row['source'] as String),
    ];
    final candidates = kIsWeb || pairs.length < 4000
        ? _groupDuplicateRidsWorker(pairs)
        : await compute(_groupDuplicateRidsWorker, pairs);
    if (candidates.isEmpty) return const [];
    final ids = candidates.expand((group) => group).toList();
    final cards = <int, StudyCard>{};
    for (var i = 0; i < ids.length; i += 256) {
      final page = ids.sublist(i, math.min(ids.length, i + 256));
      for (final row in await db.rows(
        'SELECT rowid rid, payload FROM cards WHERE rowid IN (SELECT value FROM json_each(?))',
        [jsonEncode(page)],
      )) {
        cards[row['rid'] as int] = StudyCard.fromJson(
          decodeObject(row['payload']),
        );
      }
    }
    return [
      for (final group in candidates)
        [
          for (final id in group)
            if (cards[id] != null) cards[id]!,
        ],
    ].where((g) => g.length > 1 && isDuplicateGroup(g)).toList();
  }

  /// 合并一组重复卡片：将待删卡的标签与收藏状态并入保留卡 [keepCardId]，并删除其余重复卡。
  Future<int> mergeDuplicateGroup(
    String keepCardId,
    Iterable<String> removeCardIds, {
    Map<String, String>? expectedSources,
  }) async {
    final toRemove = [
      for (final id in removeCardIds.toSet())
        if (id != keepCardId) id,
    ];
    if (toRemove.isEmpty) return 0;
    return db.transaction(() async {
      final keeper = await card(keepCardId);
      if (keeper == null) return 0;
      final key = normalizeDuplicateKey(keeper.source);
      final duplicates = <StudyCard>[];
      for (final id in toRemove) {
        final other = await card(id);
        if (other != null) duplicates.add(other);
      }
      if (key.isEmpty ||
          duplicates.length != toRemove.length ||
          duplicates.any(
            (other) => normalizeDuplicateKey(other.source) != key,
          ) ||
          (expectedSources != null &&
              [
                keeper,
                ...duplicates,
              ].any((item) => expectedSources[item.id] != item.source))) {
        throw const FormatException('候选卡片已变化，请重新查重后再合并');
      }
      await putCard(
        keeper.withValues({
          'tags': {
            ...keeper.tags,
            for (final other in duplicates) ...other.tags,
          }.toList(),
          'favorite':
              keeper.favorite || duplicates.any((other) => other.favorite),
        }),
        announce: false,
        touchUpdatedAt: true,
      );
      await deleteCards(toRemove);
      return duplicates.length;
    });
  }

  /// 一次性采样牌组答案池（`cardId -> answerText`），供专项练习“自动四选一”整个会话复用，
  /// 避免每次切卡都全表 `ORDER BY random()` 并重复解析 80 张卡片语法。
  Future<Map<String, String>> deckAnswerPool(
    String deckId, {
    int limit = 120,
  }) async {
    final rows = await db.rows(
      'SELECT cards.id, cards.source FROM cards JOIN card_decks ON card_decks.card_id=cards.id '
      "WHERE card_decks.deck_id=? AND instr(cards.source, '---') > 0 ORDER BY random() LIMIT ?",
      [deckId, limit],
    );
    final parser = CardSyntaxParser();
    final pool = <String, String>{};
    for (final r in rows) {
      final answer = parser.parse(r['source'] as String).answerText.trim();
      if (answer.isNotEmpty) {
        pool[r['id'] as String] = answer;
      }
    }
    return pool;
  }

  /// 获取同牌组内其他卡片的答案纯文本（供专项练习“自动四选一”抽取干扰项）。
  Future<List<String>> deckAnswerTexts(
    String deckId, {
    required String excludeCardId,
    int limit = 80,
  }) async {
    final rows = await db.rows(
      'SELECT cards.id, cards.source FROM cards JOIN card_decks ON card_decks.card_id=cards.id '
      'WHERE card_decks.deck_id=? AND cards.id!=? ORDER BY random() LIMIT ?',
      [deckId, excludeCardId, limit],
    );
    final parser = CardSyntaxParser();
    return [
      for (final r in rows)
        parser.parse(r['source'] as String).answerText.trim(),
    ].where((s) => s.isNotEmpty).toList();
  }

  /// 计算多维深度统计（全年热力图、成熟度构成、FSRS D/S 分布、分时段表现、耗时分布）。
  /// 仅投影卡片标量列与 `$.state`，限制练习热力图窗口，接入查询缓存并在原生端后台计算。
  Future<AdvancedStatistics> advancedStatistics({
    String? deckId,
    DateTime? at,
  }) {
    if (at != null) return _readAdvancedStatistics(deckId: deckId, now: at);
    final now = DateTime.now();
    final key = (studyDayKey(now), deckId);
    final cached = _advancedStatsCache[key];
    if (cached != null) return cached;
    late final Future<AdvancedStatistics> pending;
    pending = _readAdvancedStatistics(deckId: deckId, now: now).then(
      (value) => value,
      onError: (Object error, StackTrace stack) {
        if (identical(_advancedStatsCache[key], pending)) {
          _advancedStatsCache.remove(key);
        }
        Error.throwWithStackTrace(error, stack);
      },
    );
    _advancedStatsCache[key] = pending;
    return pending;
  }

  Future<AdvancedStatistics> _readAdvancedStatistics({
    String? deckId,
    required DateTime now,
  }) async {
    final dayStartHour = preferences.dayStartHour;
    final today = studyDate(now, dayStartHour);
    final heatmapStartMs = DateTime(
      today.year,
      today.month,
      today.day - 364,
      dayStartHour,
    ).millisecondsSinceEpoch;
    final heatmapEndMs = DateTime(
      today.year,
      today.month,
      today.day + 1,
      dayStartHour,
    ).millisecondsSinceEpoch;
    final nowMs = now.millisecondsSinceEpoch;
    final deckIds = deckId == null
        ? null
        : (await descendantDeckIds(deckId)).toList();
    final ph = deckIds == null
        ? ''
        : List.filled(deckIds.length, '?').join(',');
    final cardScope = deckIds == null
        ? '1=1'
        : 'EXISTS (SELECT 1 FROM card_decks cd WHERE cd.card_id=ci.id AND cd.deck_id IN ($ph))';
    final reviewScope = deckIds == null
        ? '1=1'
        : 'EXISTS (SELECT 1 FROM card_decks cd WHERE cd.card_id=r.card_id AND cd.deck_id IN ($ph))';
    final practiceScope = deckIds == null
        ? '1=1'
        : 'EXISTS (SELECT 1 FROM card_decks cd WHERE cd.card_id=p.card_id AND cd.deck_id IN ($ph))';
    final deckArgs = deckIds ?? const <Object>[];
    final dayShift = '-$dayStartHour hours';
    final fixedTzMs = _fixedLocalOffsetMs(now);

    // 全部 4 个维度直接下推至 SQLite card_index / review_index 覆盖索引聚合，
    // 拆分独立表聚合避免 UNION ALL 整表物化；无夏令时地区采用纯整数分桶，消灭数万次 OS localtime 调用。
    final cardMatRows = await db.rows(
      "SELECT "
      "sum(ci.is_leech) AS leech, "
      "sum(ci.plan='paused') AS paused, "
      "sum(ci.plan IN ('library','unseen')) AS unseen, "
      "sum(ci.plan NOT IN ('paused','library','unseen') AND (ci.first_learned IS NULL OR ci.difficulty IS NULL OR ci.awaiting_review=1)) AS learning, "
      "sum(ci.plan NOT IN ('paused','library','unseen') AND ci.first_learned IS NOT NULL AND ci.difficulty IS NOT NULL AND ci.awaiting_review=0 AND ci.stability<21.0) AS young, "
      "sum(ci.plan NOT IN ('paused','library','unseen') AND ci.first_learned IS NOT NULL AND ci.difficulty IS NOT NULL AND ci.awaiting_review=0 AND ci.stability>=21.0) AS mature "
      "FROM card_index ci WHERE $cardScope",
      deckArgs,
    );
    final diffBinRows = await db.rows(
      "SELECT MIN(10, MAX(1, CAST(round(ci.difficulty) AS INTEGER))) AS db, count(*) AS n "
      "FROM card_index ci "
      "WHERE ci.plan NOT IN ('paused','library','unseen') "
      "AND ci.first_learned IS NOT NULL AND ci.difficulty IS NOT NULL "
      "AND ci.awaiting_review=0 AND $cardScope GROUP BY db",
      deckArgs,
    );
    final stabBinRows = await db.rows(
      "SELECT CASE "
      "WHEN ci.stability<1.0 THEN 0 "
      "WHEN ci.stability<7.0 THEN 1 "
      "WHEN ci.stability<21.0 THEN 2 "
      "WHEN ci.stability<90.0 THEN 3 "
      "WHEN ci.stability<365.0 THEN 4 "
      "ELSE 5 END AS sb, count(*) AS n "
      "FROM card_index ci "
      "WHERE ci.plan NOT IN ('paused','library','unseen') "
      "AND ci.first_learned IS NOT NULL AND ci.difficulty IS NOT NULL "
      "AND ci.awaiting_review=0 AND $cardScope GROUP BY sb",
      deckArgs,
    );
    final heatmap = <String, ({int count, int elapsedMs})>{};
    int asInt(Map<String, dynamic> m, String key) =>
        (m[key] as num? ?? 0).toInt();

    if (fixedTzMs != null) {
      final dayShiftMs =
          fixedTzMs - dayStartHour * Duration.millisecondsPerHour;
      void mergeDayRows(List<Map<String, dynamic>> rows) {
        for (final row in rows) {
          final dayNum = (row['day_num'] as num?)?.toInt();
          if (dayNum == null) continue;
          final key = _dayKeyFromEpochDay(dayNum);
          final n = asInt(row, 'n');
          final el = asInt(row, 'elapsed');
          final prev = heatmap[key];
          heatmap[key] = prev == null
              ? (count: n, elapsedMs: el)
              : (count: prev.count + n, elapsedMs: prev.elapsedMs + el);
        }
      }

      mergeDayRows(
        await db.rows(
          "SELECT CASE WHEN (r.reviewed_at + ?)>=0 THEN (r.reviewed_at + ?)/86400000 "
          "ELSE ((r.reviewed_at + ?) - 86399999)/86400000 END AS day_num, "
          "count(*) AS n, sum(CASE WHEN r.elapsed_ms>0 THEN r.elapsed_ms ELSE 0 END) AS elapsed "
          "FROM review_index r "
          "WHERE r.kind IN ('formal','practice') AND r.reviewed_at>=? AND r.reviewed_at<? "
          "AND $reviewScope GROUP BY day_num",
          [
            dayShiftMs,
            dayShiftMs,
            dayShiftMs,
            heatmapStartMs,
            heatmapEndMs,
            ...deckArgs,
          ],
        ),
      );
      mergeDayRows(
        await db.rows(
          "SELECT CASE WHEN (p.studied_at + ?)>=0 THEN (p.studied_at + ?)/86400000 "
          "ELSE ((p.studied_at + ?) - 86399999)/86400000 END AS day_num, "
          "count(*) AS n, sum(CASE WHEN p.elapsed_ms>0 THEN p.elapsed_ms ELSE 0 END) AS elapsed "
          "FROM practice_activity p "
          "WHERE p.studied_at>=? AND p.studied_at<? AND $practiceScope GROUP BY day_num",
          [
            dayShiftMs,
            dayShiftMs,
            dayShiftMs,
            heatmapStartMs,
            heatmapEndMs,
            ...deckArgs,
          ],
        ),
      );
    } else {
      final heatmapRows = await db.rows(
        "SELECT strftime('%Y-%m-%d', stamp/1000, 'unixepoch', 'localtime', ?) AS day, "
        "count(*) AS n, sum(CASE WHEN elapsed_ms>0 THEN elapsed_ms ELSE 0 END) AS elapsed "
        "FROM ("
        "  SELECT r.reviewed_at AS stamp, r.elapsed_ms FROM review_index r "
        "  WHERE r.kind IN ('formal','practice') AND r.reviewed_at>=? AND r.reviewed_at<? AND $reviewScope "
        "  UNION ALL "
        "  SELECT p.studied_at AS stamp, p.elapsed_ms FROM practice_activity p "
        "  WHERE p.studied_at>=? AND p.studied_at<? AND $practiceScope"
        ") GROUP BY day",
        [
          dayShift,
          heatmapStartMs,
          heatmapEndMs,
          ...deckArgs,
          heatmapStartMs,
          heatmapEndMs,
          ...deckArgs,
        ],
      );
      for (final row in heatmapRows) {
        final key = row['day'] as String?;
        if (key == null || key.isEmpty) continue;
        heatmap[key] = (
          count: asInt(row, 'n'),
          elapsedMs: asInt(row, 'elapsed'),
        );
      }
    }

    // 单趟聚合 review_index，同时得出每小时正式复习正确率与全量用时分布，减少一半索引扫描。
    final hourExpr = fixedTzMs != null
        ? '((CASE WHEN (r.reviewed_at + ?)>=0 THEN (r.reviewed_at + ?)/3600000 '
              'ELSE ((r.reviewed_at + ?) - 3599999)/3600000 END) % 24 + 24) % 24'
        : "CAST(strftime('%H', r.reviewed_at/1000, 'unixepoch', 'localtime') AS INTEGER)";
    final hourlyElapsedRows = await db.rows(
      "SELECT $hourExpr AS h, "
      "sum(r.kind='formal') AS formal_n, "
      "sum(r.kind='formal' AND r.grade IN (1,4)) AS formal_recalled, "
      "sum(r.elapsed_ms > 0) AS samples, "
      "coalesce(sum(CASE WHEN r.elapsed_ms > 0 THEN r.elapsed_ms ELSE 0 END), 0) AS total_ms, "
      "sum(r.elapsed_ms > 0 AND r.elapsed_ms < 5000) AS e0, "
      "sum(r.elapsed_ms >= 5000 AND r.elapsed_ms < 10000) AS e1, "
      "sum(r.elapsed_ms >= 10000 AND r.elapsed_ms < 20000) AS e2, "
      "sum(r.elapsed_ms >= 20000 AND r.elapsed_ms < 40000) AS e3, "
      "sum(r.elapsed_ms >= 40000) AS e4 "
      "FROM review_index r "
      "WHERE r.kind IN ('formal','practice') AND r.reviewed_at<=? AND $reviewScope "
      "GROUP BY h",
      [
        if (fixedTzMs != null) ...[fixedTzMs, fixedTzMs, fixedTzMs],
        nowMs,
        ...deckArgs,
      ],
    );

    final cRow = cardMatRows.isEmpty
        ? const <String, dynamic>{}
        : cardMatRows.first;
    final dBins = List<int>.filled(10, 0);
    for (final row in diffBinRows) {
      final idx = (row['db'] as num?)?.toInt();
      if (idx != null && idx >= 1 && idx <= 10) {
        dBins[idx - 1] = asInt(row, 'n');
      }
    }
    final sBins = List<int>.filled(6, 0);
    for (final row in stabBinRows) {
      final idx = (row['sb'] as num?)?.toInt();
      if (idx != null && idx >= 0 && idx < 6) {
        sBins[idx] = asInt(row, 'n');
      }
    }

    final hourlyCount = List<int>.filled(24, 0);
    final hourlyRecalled = List<int>.filled(24, 0);
    var elapsedSamples = 0;
    var elapsedSumMs = 0;
    var e0 = 0, e1 = 0, e2 = 0, e3 = 0, e4 = 0;
    for (final row in hourlyElapsedRows) {
      final h = (row['h'] as num?)?.toInt();
      if (h != null && h >= 0 && h <= 23) {
        hourlyCount[h] = asInt(row, 'formal_n');
        hourlyRecalled[h] = asInt(row, 'formal_recalled');
      }
      elapsedSamples += asInt(row, 'samples');
      elapsedSumMs += asInt(row, 'total_ms');
      e0 += asInt(row, 'e0');
      e1 += asInt(row, 'e1');
      e2 += asInt(row, 'e2');
      e3 += asInt(row, 'e3');
      e4 += asInt(row, 'e4');
    }

    return AdvancedStatistics(
      heatmap: heatmap,
      maturity: MaturityBreakdown(
        unseen: asInt(cRow, 'unseen'),
        learning: asInt(cRow, 'learning'),
        young: asInt(cRow, 'young'),
        mature: asInt(cRow, 'mature'),
        paused: asInt(cRow, 'paused'),
        leech: asInt(cRow, 'leech'),
      ),
      difficultyBins: dBins,
      stabilityBins: [
        (label: '<1天', count: sBins[0]),
        (label: '1–7天', count: sBins[1]),
        (label: '7–21天', count: sBins[2]),
        (label: '21–90天', count: sBins[3]),
        (label: '3–12月', count: sBins[4]),
        (label: '≥1年', count: sBins[5]),
      ],
      hourly: [
        for (var h = 0; h < 24; h++)
          (hour: h, count: hourlyCount[h], recalled: hourlyRecalled[h]),
      ],
      elapsedBins: [
        (label: '0–5s', count: e0),
        (label: '5–10s', count: e1),
        (label: '10–20s', count: e2),
        (label: '20–40s', count: e3),
        (label: '40s+', count: e4),
      ],
      avgElapsedSeconds: elapsedSamples == 0
          ? 8.0
          : (elapsedSumMs / elapsedSamples / 1000.0).clamp(2.0, 60.0),
    );
  }

  /// 读取当前牌组（或全部牌组）用于 FSRS 长期负载模拟器的卡片状态种子与平均单卡用时。
  /// 直接走 card_index / review_index 覆盖索引，零 `json_extract`、零 `MemoryState.read`。
  Future<({List<SimCardSeed> seeds, double avgSeconds, int unseenCount})>
  simulationSeeds({String? deckId, DateTime? at}) {
    if (at != null) return _readSimulationSeeds(deckId: deckId, now: at);
    final now = DateTime.now();
    final key = (studyDayKey(now), deckId);
    final cached = _simSeedsCache[key];
    if (cached != null) return cached;
    late final Future<
      ({List<SimCardSeed> seeds, double avgSeconds, int unseenCount})
    >
    pending;
    pending = _readSimulationSeeds(deckId: deckId, now: now).then(
      (value) => value,
      onError: (Object error, StackTrace stack) {
        if (identical(_simSeedsCache[key], pending)) _simSeedsCache.remove(key);
        Error.throwWithStackTrace(error, stack);
      },
    );
    _simSeedsCache[key] = pending;
    return pending;
  }

  Future<({List<SimCardSeed> seeds, double avgSeconds, int unseenCount})>
  _readSimulationSeeds({String? deckId, required DateTime now}) async {
    final today = studyDate(now, preferences.dayStartHour);
    final deckIds = deckId == null
        ? null
        : (await descendantDeckIds(deckId)).toList();
    final ph = deckIds == null
        ? ''
        : List.filled(deckIds.length, '?').join(',');
    final deckArgs = deckIds ?? const <Object>[];
    final cardRows = await db.rows(
      deckIds == null
          ? "SELECT plan, due_at, first_learned, difficulty, stability, awaiting_review "
                "FROM card_index WHERE plan!='paused'"
          : "SELECT ci.plan, ci.due_at, ci.first_learned, ci.difficulty, ci.stability, ci.awaiting_review "
                "FROM card_index ci WHERE ci.plan!='paused' AND EXISTS ("
                'SELECT 1 FROM card_decks cd WHERE cd.card_id=ci.id AND cd.deck_id IN ($ph))',
      deckArgs,
    );
    final avgRows = await db.rows(
      deckIds == null
          ? "SELECT AVG(elapsed_ms) AS avg_ms FROM review_index "
                "WHERE kind IN ('formal','practice') AND elapsed_ms > 0 AND elapsed_ms <= 120000"
          : "SELECT AVG(r.elapsed_ms) AS avg_ms FROM review_index r "
                "WHERE r.kind IN ('formal','practice') AND r.elapsed_ms > 0 AND r.elapsed_ms <= 120000 "
                'AND EXISTS (SELECT 1 FROM card_decks cd WHERE cd.card_id=r.card_id AND cd.deck_id IN ($ph))',
      deckArgs,
    );
    final seeds = <SimCardSeed>[];
    var unseen = 0;
    for (final row in cardRows) {
      final plan = row['plan'] as String? ?? 'library';
      final firstLearned = row['first_learned'];
      final awaiting = row['awaiting_review'] == 1;
      final diff = awaiting ? null : (row['difficulty'] as num?)?.toDouble();
      final stab = awaiting ? null : (row['stability'] as num?)?.toDouble();
      if (plan == 'library' ||
          diff == null ||
          stab == null ||
          firstLearned == null) {
        unseen++;
        seeds.add(const SimCardSeed());
      } else {
        final dueMs = row['due_at'] as int?;
        final dueDate = dueMs == null
            ? today
            : studyDate(
                DateTime.fromMillisecondsSinceEpoch(dueMs),
                preferences.dayStartHour,
              );
        final offset = dueDate.difference(today).inDays;
        seeds.add(
          SimCardSeed(stability: stab, difficulty: diff, dueDayOffset: offset),
        );
      }
    }
    final rawAvgMs = (avgRows.firstOrNull?['avg_ms'] as num?)?.toDouble();
    final avgSec = rawAvgMs == null
        ? 8.0
        : (rawAvgMs / 1000.0).clamp(3.0, 45.0);
    return (seeds: seeds, avgSeconds: avgSec, unseenCount: unseen);
  }
}

({List<CardContentUpdate> updates, int matchCount}) _previewFindReplaceWorker(
  ({
    List<({String id, String source})> cards,
    String find,
    String replace,
    bool regex,
    bool caseSensitive,
  })
  input,
) {
  final updates = <CardContentUpdate>[];
  var totalMatches = 0;
  for (final c in input.cards) {
    final res = replaceCardText(
      c.source,
      input.find,
      input.replace,
      regex: input.regex,
      caseSensitive: input.caseSensitive,
    );
    if (res.matches > 0 && res.result != c.source) {
      totalMatches += res.matches;
      updates.add(CardContentUpdate(id: c.id, source: res.result));
    }
  }
  return (updates: updates, matchCount: totalMatches);
}

List<List<int>> _groupDuplicateRidsWorker(
  List<({int rid, String source})> pairs,
) {
  final groups = <String, List<int>>{};
  for (final pair in pairs) {
    final key = normalizeDuplicateKey(pair.source);
    if (key.isNotEmpty) {
      (groups[key] ??= []).add(pair.rid);
    }
  }
  return [
    for (final group in groups.values)
      if (group.length > 1) group,
  ];
}
