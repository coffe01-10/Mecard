part of 'app_store.dart';

mixin _AppStoreBackupMixin on _AppStoreBase, _AppStoreStudyMixin {
  bool _restoring = false;

  Future<void> resetData() async {
    await db.transaction(() async {
      for (final table in [
        'card_shared_decks',
        'card_links',
        'card_decks',
        'practice_activity',
        'reviews',
        'cards',
        'decks',
        'media',
        'deleted_entities',
        'settings',
      ]) {
        await db.customStatement('DELETE FROM $table');
      }
      // 不再迁回旧 JSON，也不在下次启动时重新写入教程。
      await setSetting('migrated', '1');
      await setSetting(_deckOnboardingSetting, 'done');
      await setSetting(_officialVocabRetiredSetting, '1');
    });
    _cachedUndoCount = 0;
    _freshSession = null;
    _freshSessionRevision = -1;
    await _recovery.delete();
    await clearWebDavPassword();
    await clearWebDavE2eePassphrase();
    if (db.fts5Ready) {
      await db.ensureCardsFts(rebuild: true);
    }
    invalidateMediaCache();
    preferences = Preferences();
    needsDeckOnboarding = false;
    appearanceRevision.value++;
    changed();
  }

  Future<Set<String>> _referencedMediaIds() async {
    final used = <String>{};
    for (final row in await db.rows(
      "SELECT source FROM cards WHERE instr(source, '(media:') > 0 "
      "OR instr(source, '(mask:') > 0 OR instr(source, '(audio:') > 0",
    )) {
      used.addAll(mediaIdsIn(row['source'] as String));
    }
    for (final row in await db.rows(
      "SELECT value FROM settings WHERE key LIKE 'draft:%'",
    )) {
      try {
        final draft = decodeObject(row['value'] as String);
        final source = draft['source'];
        if (source is String && mayContainMediaRef(source)) {
          used.addAll(mediaIdsIn(source));
        }
      } catch (_) {}
    }
    for (final template in await customCardTemplates()) {
      if (mayContainMediaRef(template.content)) {
        used.addAll(mediaIdsIn(template.content));
      }
    }
    final undoStack = await _readUndoStack();
    for (final snapshot in undoStack) {
      final cardMap = snapshot['card'];
      if (cardMap is Map && cardMap['source'] is String) {
        used.addAll(mediaIdsIn(cardMap['source'] as String));
      }
    }
    used.addAll(await _store._cardUpdateUndoMediaIds());
    return used;
  }

  @override
  Future<({int removed, int freedBytes})> _pruneOrphanMediaInTx({
    String? mediaId,
  }) async {
    final mediaRows = await db.rows(
      'SELECT id, length(bytes) AS size FROM media'
      '${mediaId == null ? '' : ' WHERE id=?'}',
      [?mediaId],
    );
    if (mediaRows.isEmpty) return (removed: 0, freedBytes: 0);
    final used = await _referencedMediaIds();
    final orphans = <String>[];
    var freed = 0;
    for (final row in mediaRows) {
      final id = row['id'] as String;
      if (!used.contains(id)) {
        orphans.add(id);
        freed += (row['size'] as num? ?? 0).toInt();
      }
    }
    if (orphans.isEmpty) return (removed: 0, freedBytes: 0);
    await db.customStatement(
      'DELETE FROM media WHERE id IN (SELECT value FROM json_each(?))',
      [jsonEncode(orphans)],
    );
    invalidateMediaCache(orphans);
    return (removed: orphans.length, freedBytes: freed);
  }

  /// 回收未被任何卡片、草稿或撤销快照引用的孤立媒体文件。
  Future<({int removed, int freedBytes})> pruneOrphanMedia({
    String? mediaId,
  }) async {
    final result = await db.transaction(
      () => _pruneOrphanMediaInTx(mediaId: mediaId),
    );
    if (result.removed > 0) changed();
    return result;
  }

  /// 统计本地数据库、媒体库、孤立媒体与恢复前临时备份的实际空间占用。
  Future<StorageUsage> storageUsage() async {
    final mediaRows = await db.rows(
      'SELECT id, length(bytes) AS size FROM media',
    );
    final used = mediaRows.isEmpty
        ? const <String>{}
        : await _referencedMediaIds();
    var mediaBytes = 0;
    var orphanCount = 0;
    var orphanBytes = 0;
    for (final row in mediaRows) {
      final size = (row['size'] as num? ?? 0).toInt();
      mediaBytes += size;
      if (!used.contains(row['id'] as String)) {
        orphanCount++;
        orphanBytes += size;
      }
    }
    var dbBytes = await _recovery.databaseFileBytes();
    if (dbBytes == null) {
      final pageCount =
          ((await db.rows('PRAGMA page_count')).firstOrNull?.values.first
                      as num? ??
                  0)
              .toInt();
      final pageSize =
          ((await db.rows('PRAGMA page_size')).firstOrNull?.values.first
                      as num? ??
                  4096)
              .toInt();
      dbBytes = pageCount * pageSize;
    }
    var recoveryBytes = await _recovery.byteLength();
    final legacyRecovery = await setting('recoveryBackup');
    if (legacyRecovery != null) {
      recoveryBytes += utf8.encode(legacyRecovery).length;
    }
    return StorageUsage(
      databaseBytes: dbBytes,
      mediaBytes: mediaBytes,
      mediaCount: mediaRows.length,
      orphanMediaCount: orphanCount,
      orphanMediaBytes: orphanBytes,
      recoveryBackupBytes: recoveryBytes,
    );
  }

  Future<({int added, int skipped})> importCards(
    String deckId,
    List<String> sources, {
    String chapter = '',
    bool keepDuplicates = false,
    bool plainSource = false,
    bool announce = true,
  }) => importEntries(
    deckId,
    [for (final source in sources) ImportEntry(source)],
    chapter: chapter,
    keepDuplicates: keepDuplicates,
    plainSource: plainSource,
    announce: announce,
  );

  /// 导入的卡片只进资料库；[restoreAnkiProgress] 用有效评分重建记忆状态。
  /// 条目自带章节时优先使用，否则用 [chapter]；
  /// 媒体按内容命名，已存在的同名媒体保持不变。
  Future<({int added, int skipped})> importEntries(
    String deckId,
    List<ImportEntry> entries, {
    Stream<ImportEntry>? entryStream,
    int? entryCount,
    String chapter = '',
    bool keepDuplicates = false,
    bool plainSource = false,
    bool announce = true,
    List<ImportMedia> media = const [],
    bool restoreAnkiProgress = false,
    ImportControl? control,
    void Function(double)? onProgress,
  }) async {
    var added = 0;
    var skipped = 0;
    var addedMedia = false;
    await db.transaction(() async {
      control?.check();
      final d = await deck(deckId);
      if (d == null) {
        throw StateError('目标牌组不存在：$deckId');
      }
      final chapters = [...d.chapters];
      final chapterSet = chapters.toSet();
      final model = algorithmForDeck(d);
      final preparedModel = model.prepare();
      // 列表导入只保留传入文本的引用，按页排除已有原文。流式导入未知
      // 后续内容，反过来记录见过的原文。两种情况都在同一事务里精确去重。
      final sources = <String>{};
      if (!keepDuplicates) {
        if (entryStream == null) {
          sources.addAll(entries.map((entry) => entry.source));
        }
        String? after;
        const pageSize = 2048;
        while (entryStream != null || sources.isNotEmpty) {
          final rows = await db.rows(
            'SELECT cd.card_id, c.source FROM card_decks cd '
            'CROSS JOIN cards c ON c.id=cd.card_id WHERE cd.deck_id=? '
            '${after == null ? '' : 'AND cd.card_id>? '}ORDER BY cd.card_id LIMIT ?',
            [deckId, ?after, pageSize],
          );
          control?.check();
          for (final row in rows) {
            final source = row['source'] as String;
            if (entryStream == null) {
              sources.remove(source);
            } else {
              sources.add(source);
            }
          }
          if (rows.length < pageSize) break;
          after = rows.last['card_id'] as String;
        }
      }
      final used = <String>{};
      var processed = 0;
      final pendingCards = <(StudyCard card, String searchText)>[];
      final pendingReviews = <List<Object?>>[];

      Future<void> flushBatch() async {
        if (pendingCards.isEmpty && pendingReviews.isEmpty) return;
        await db.batch((batch) {
          for (final reviewArgs in pendingReviews) {
            batch.customStatement(
              'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
              reviewArgs,
            );
          }
          // 每条 SQL 最多 64 张，11 列共 704 个参数，兼容 SQLite 999 参数上限。
          // 多行插入让 FTS 在同一语句内合并词条，原有触发器始终生效。
          for (var start = 0; start < pendingCards.length; start += 64) {
            final cards = pendingCards.sublist(
              start,
              math.min(start + 64, pendingCards.length),
            );
            final fields = List.filled(
              cards.length,
              '(?,?,?,?,?,?,?,?,?,?,?)',
            ).join(',');
            batch.customStatement('INSERT INTO cards VALUES $fields', [
              for (final (c, searchText) in cards) ...[
                c.id,
                c.deckId,
                c.source,
                searchText,
                c.chapter,
                jsonEncode(c.tags),
                c.plan,
                c.dueAt?.millisecondsSinceEpoch,
                (c.enrolledAt ?? c.createdAt).millisecondsSinceEpoch,
                c.firstLearned?.millisecondsSinceEpoch,
                jsonEncode(c.toJson()),
              ],
            ]);
            final pairs = List.filled(cards.length, '(?,?)').join(',');
            batch.customStatement(
              'INSERT OR IGNORE INTO card_decks VALUES $pairs',
              [
                for (final (c, _) in cards) ...[c.id, c.deckId],
              ],
            );
            for (final (c, _) in cards) {
              for (final targetId in extractCardLinkTargets(
                c.source,
                excludeSelfId: c.id,
              )) {
                batch.customStatement(
                  'INSERT OR IGNORE INTO card_links(target_card_id, source_card_id) VALUES (?,?)',
                  [targetId, c.id],
                );
              }
            }
          }
        });
        pendingCards.clear();
        pendingReviews.clear();
      }

      Future<void> checkpoint() async {
        if (processed++ % 32 == 0 && control != null) {
          onProgress?.call(
            processed /
                math.max(1, (entryCount ?? entries.length) + media.length),
          );
          await Future<void>.delayed(Duration.zero);
        }
        control?.check();
      }

      void collect(ImportEntry entry) {
        final source = entry.source;
        if (!keepDuplicates) {
          final unique = entryStream == null
              ? sources.remove(source)
              : sources.add(source);
          if (!unique) {
            skipped++;
            return;
          }
        }
        final target = entry.chapter.isEmpty ? chapter : entry.chapter;
        final id = newId();
        final reviews = restoreAnkiProgress
            ? entry.reviews
            : const <ImportReview>[];
        MemoryState? memory;
        DateTime? previous;
        for (final review in reviews) {
          final time = DateTime.fromMillisecondsSinceEpoch(review.time);
          final interval = _studyInterval(previous, time);
          final grade = RecallGrade.values.firstWhere(
            (g) => g.score == review.score,
          );
          memory = preparedModel.review(memory, grade, interval);
          pendingReviews.add([
            newId(),
            id,
            deckId,
            review.time,
            grade.appCode,
            'import',
            0,
            jsonEncode({
              'card_id': id,
              'grade': grade.appCode,
              'reviewed_at': time.toIso8601String(),
              'interval_days': interval,
              'algo_version': fsrs6Version,
              'source': 'anki',
              'study_day': studyDayKey(time),
            }),
          ]);
          previous = time;
        }
        final studyCard = StudyCard(
          id: id,
          deckId: deckId,
          source: source,
          chapter: target,
          tags: entry.tags,
          state: memory?.toJsonString(),
          lastReview: previous,
          firstLearned: reviews.isEmpty
              ? null
              : DateTime.fromMillisecondsSinceEpoch(reviews.first.time),
          dueAt: memory == null
              ? null
              : _nextDue(previous!, model.nextInterval(memory.stability)),
        );
        final searchText = plainSource
            ? source.replaceAll('---', '答案')
            : CardSyntaxParser().parse(source).plainText;
        pendingCards.add((studyCard, searchText));
        if (media.isNotEmpty) used.addAll(mediaIdsIn(source));
        if (target.isNotEmpty && chapterSet.add(target)) {
          chapters.add(target);
        }
        added++;
      }

      bool shouldFlush() =>
          pendingCards.length >= 128 || pendingReviews.length >= 256;
      if (entryStream == null) {
        for (final entry in entries) {
          if (control != null) await checkpoint();
          collect(entry);
          if (shouldFlush()) await flushBatch();
        }
      } else {
        await for (final entry in entryStream) {
          if (control != null) await checkpoint();
          collect(entry);
          if (shouldFlush()) await flushBatch();
        }
      }
      await flushBatch();
      final mediaToWrite = <ImportMedia>[];
      for (final m in media) {
        await checkpoint();
        if (!used.contains(m.id)) continue;
        mediaToWrite.add(m);
      }
      if (mediaToWrite.isNotEmpty) {
        await db.batch((batch) {
          for (final m in mediaToWrite) {
            batch.customStatement(
              'INSERT OR IGNORE INTO media VALUES (?,?,?)',
              [m.id, m.name, m.bytes],
            );
          }
        });
        addedMedia = true;
      }
      if (chapters.length != d.chapters.length) {
        await putDeck(
          DeckData.fromJson({...d.toJson(), 'chapters': chapters}),
          announce: false,
        );
      }
      control?.check();
    });
    if (added > 0) {
      _countsByDeckCache = null;
      _totalCountsCache = null;
    }
    if (addedMedia) mediaRevision.value++;
    onProgress?.call(1);
    if (announce) changed();
    return (added: added, skipped: skipped);
  }

  /// 新建牌组接收导入内容，排在现有牌组之后。
  Future<DeckData> createDeck(
    String name, {
    String description = '',
    String group = '',
    bool announce = true,
  }) async {
    final placed = await decks();
    final d = DeckData(
      id: newId(),
      name: name,
      description: description,
      group: group,
      newLimit: preferences.defaultLimit,
      reviewLimit: preferences.defaultReviewLimit,
      sortOrder: placed.isEmpty
          ? 0
          : placed.map((deck) => deck.sortOrder).reduce(math.max) + 1,
    );
    await putDeck(d, announce: announce);
    return d;
  }

  /// 牌组分享包：卡片源码、章节、标签和引用的图片，不含学习记录。
  Future<Uint8List> exportDeckPackage(String deckId) async {
    final d = await deck(deckId);
    if (d == null) throw StateError('牌组不存在');
    final rows = await db.rows(
      'SELECT cards.source, cards.chapter, cards.tags FROM cards JOIN card_decks ON card_decks.card_id=cards.id WHERE card_decks.deck_id=? ORDER BY cards.rowid',
      [deckId],
    );
    final cards = [
      for (final r in rows)
        ImportEntry(
          r['source'] as String,
          chapter: r['chapter'] as String,
          tags: List<String>.from(jsonDecode(r['tags'] as String)),
        ),
    ];
    final ids = {for (final c in cards) ...mediaIdsIn(c.source)};
    final media = <String, ({String name, Uint8List bytes})>{};
    if (ids.isNotEmpty) {
      for (final row in await db.rows(
        'SELECT id, name, bytes FROM media WHERE id IN (SELECT value FROM json_each(?))',
        [jsonEncode(ids.toList())],
      )) {
        media[row['id'] as String] = (
          name: row['name'] as String,
          bytes: row['bytes'] as Uint8List,
        );
      }
    }
    final payload = (
      name: d.name,
      description: d.description,
      group: d.group,
      chapters: d.chapters,
      cards: cards,
      media: media,
    );
    return kIsWeb
        ? _encodeDeckPackageWorker(payload)
        : compute(_encodeDeckPackageWorker, payload);
  }

  Future<bool> hasRecoveryBackup() async =>
      await _recovery.exists() || await setting('recoveryBackup') != null;

  /// 读取恢复前备份字节：原生端优先读取独立 `.zip` 文件，兼容旧版 SQLite Base64 字段。
  Future<Uint8List?> readRecoveryBackupBytes() async {
    final fromFile = await _recovery.read();
    if (fromFile != null) return fromFile;
    final legacy = await setting('recoveryBackup');
    if (legacy == null) return null;
    return kIsWeb ? base64Decode(legacy) : compute(base64Decode, legacy);
  }

  Future<void> clearRecoveryBackup() async {
    await _recovery.delete();
    await clearSetting('recoveryBackup');
    changed();
  }

  /// 读取本机资料库摘要，供恢复前防呆对比。
  Future<BackupSummary> localSummary() async {
    final deckCount =
        (await db.rows('SELECT count(*) n FROM decks')).single['n'] as int;
    final cardCount =
        (await db.rows('SELECT count(*) n FROM cards')).single['n'] as int;
    final reviewCount =
        (await db.rows('SELECT count(*) n FROM reviews')).single['n'] as int;
    final mediaCount =
        (await db.rows('SELECT count(*) n FROM media')).single['n'] as int;
    final maxReview =
        (await db.rows('SELECT max(reviewed_at) ts FROM reviews')).single['ts']
            as int?;
    final maxPractice =
        (await db.rows('SELECT max(studied_at) ts FROM practice_activity'))
                .single['ts']
            as int?;
    final maxTs = switch ((maxReview, maxPractice)) {
      (final int a, final int b) => math.max(a, b),
      (final int a, null) => a,
      (null, final int b) => b,
      (null, null) => null,
    };
    return BackupSummary(
      version: 2,
      deckCount: deckCount,
      cardCount: cardCount,
      reviewCount: reviewCount,
      mediaCount: mediaCount,
      lastStudiedAt: maxTs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(maxTs),
    );
  }

  /// 轻量读取 ZIP 备份摘要（只解析 `mecard.json`，不解码全部媒体二进制）。
  Future<BackupSummary> inspectBackup(Uint8List bytes) async => kIsWeb
      ? _inspectBackupArchive(bytes)
      : compute(_inspectBackupArchive, bytes);

  Future<Uint8List> backup({
    bool includeRecovery = false,
    Set<String> excludeSettings = const {},
  }) async {
    final tables = <String, List<Map<String, dynamic>>>{};
    await db.transaction(() async {
      for (final table in [
        'decks',
        'cards',
        'reviews',
        'settings',
        'media',
        'practice_activity',
        'card_decks',
        'deleted_entities',
      ]) {
        var rows = await db.rows('SELECT * FROM $table');
        if (table == 'settings') {
          rows = rows
              .where(
                (r) =>
                    r['key'] != AppStore.webDavSetting &&
                    r['key'] != AppStore.webDavLastSyncSetting &&
                    r['key'] != AppStore.webDavDeviceIdSetting &&
                    r['key'] != 'cameraDraft' &&
                    !excludeSettings.contains(r['key']) &&
                    (includeRecovery || r['key'] != 'recoveryBackup'),
              )
              .toList();
        }
        tables[table] = rows;
      }
    });
    final input = (
      createdAt: DateTime.now().toIso8601String(),
      entryName: backupEntryName,
      tables: tables,
    );
    return kIsWeb
        ? _encodeBackupArchive(input)
        : compute(_encodeBackupArchive, input);
  }

  Future<void> restore(Uint8List bytes) async {
    if (_restoring) throw StateError('正在恢复备份，请勿重复操作');
    _restoring = true;
    try {
      // 单次在后台 Isolate 解码并校验备份完整性（同时预计算 cards.search_text），
      // 消除对同一 ZIP 的二次完整解压与事务内主线程同步解析。
      final data = kIsWeb
          ? _decodeBackupArchive(bytes)
          : await compute(_decodeBackupArchive, bytes);
      // 确认目标备份有效后再备份当前库用于恢复撤销。
      final recovery = await backup();
      final savedToFile = await _recovery.write(recovery);
      final recoveryEncoded = savedToFile
          ? null
          : (kIsWeb
                ? base64Encode(recovery)
                : await compute(base64Encode, recovery));
      final webDav = await setting(AppStore.webDavSetting);
      final webDavDeviceId = await setting(AppStore.webDavDeviceIdSetting);
      final ftsWasReady = db.fts5Ready;
      await db.transaction(() async {
        final webDavSyncHistory = await setting(
          AppStore.webDavSyncHistorySetting,
        );
        // 整表覆写前临时摘除 FTS 与标量物化索引触发器，事务内结束前一次性重建，
        // 既避免逐行触发开销，又确保异常中断时全部索引与数据表原子回滚。
        if (ftsWasReady) {
          await db.dropCardsFtsTriggers();
        }
        await db.dropAuxIndexTriggers();
        await db.customStatement('DELETE FROM card_shared_decks');
        await db.customStatement('DELETE FROM card_links');
        await db.customStatement('DELETE FROM card_index');
        await db.customStatement('DELETE FROM review_index');
        for (final table in [
          'decks',
          'cards',
          'reviews',
          'settings',
          'media',
          'practice_activity',
          'card_decks',
          'deleted_entities',
        ]) {
          await db.customStatement('DELETE FROM $table');
          final rawRows = data[table] as List? ?? const [];
          if (rawRows.isEmpty) continue;
          final columns = switch (table) {
            'decks' => const ['id', 'payload'],
            'cards' => const [
              'id',
              'deck_id',
              'source',
              'search_text',
              'chapter',
              'tags',
              'plan',
              'due_at',
              'enrolled_at',
              'first_learned',
              'payload',
            ],
            'reviews' => const [
              'id',
              'card_id',
              'deck_id',
              'reviewed_at',
              'grade',
              'kind',
              'elapsed_ms',
              'payload',
            ],
            'media' => const ['id', 'name', 'bytes'],
            'practice_activity' => const [
              'id',
              'studied_at',
              'elapsed_ms',
              'card_id',
              'grade',
            ],
            'card_decks' => const ['card_id', 'deck_id'],
            'deleted_entities' => const [
              'entity_type',
              'entity_id',
              'deleted_at',
            ],
            _ => const ['key', 'value'],
          };
          final insertSql =
              'INSERT INTO $table (${columns.join(',')}) VALUES (${List.filled(columns.length, '?').join(',')})';
          // 按 500 行分批写入，控制单次 batch 内存占用。
          const chunkSize = 500;
          for (var offset = 0; offset < rawRows.length; offset += chunkSize) {
            final end = math.min(rawRows.length, offset + chunkSize);
            await db.batch((batch) {
              for (var i = offset; i < end; i++) {
                final row = Map<String, dynamic>.from(rawRows[i] as Map);
                if (table == 'settings' &&
                    (row['key'] == AppStore.webDavSetting ||
                        row['key'] == AppStore.webDavDeviceIdSetting ||
                        row['key'] == AppStore.webDavSyncHistorySetting)) {
                  continue;
                }
                if (table == 'media' && row['bytes'] is String) {
                  row['bytes'] = base64Decode(row['bytes'] as String);
                }
                if (table == 'media' && row['bytes'] == null) continue;
                batch.customStatement(insertSql, [
                  for (final c in columns) row[c],
                ]);
              }
            });
          }
        }
        if (data['card_decks'] == null) {
          await db.customStatement(
            'INSERT INTO card_decks SELECT id,deck_id FROM cards',
          );
        }
        if (recoveryEncoded != null) {
          await setSetting('recoveryBackup', recoveryEncoded);
        } else {
          await clearSetting('recoveryBackup');
        }
        if (webDav != null) await setSetting(AppStore.webDavSetting, webDav);
        if (webDavDeviceId != null) {
          await setSetting(AppStore.webDavDeviceIdSetting, webDavDeviceId);
        }
        if (webDavSyncHistory != null) {
          await setSetting(
            AppStore.webDavSyncHistorySetting,
            webDavSyncHistory,
          );
        }
        await setSetting('migrated', '1');
        // 全部派生索引均在事务内原子重建，防止中途崩溃造成索引永久失效。
        if (ftsWasReady) {
          await db.ensureCardsFts(rebuild: true);
        }
        await db.ensureCardSharedDecks();
        await db.ensureCardLinks(rebuild: true);
        await db.ensureCardAndReviewIndexes(rebuild: true);
      });
      _cachedUndoCount = null;
      _freshSession = null;
      _freshSessionRevision = -1;
      invalidateMediaCache();
      preferences = Preferences.fromJson(
        decodeObject(await setting('preferences') ?? '{}'),
      );
      if (loadOfficialDecks) {
        await _store._retireOfficialVocabulary(force: true);
      }
      needsDeckOnboarding = await setting(_deckOnboardingSetting) == 'pending';
      appearanceRevision.value++;
      changed();
    } finally {
      _restoring = false;
    }
  }
}

Uint8List _encodeDeckPackageWorker(
  ({
    String name,
    String description,
    String group,
    List<String> chapters,
    List<ImportEntry> cards,
    Map<String, ({String name, Uint8List bytes})> media,
  })
  input,
) => encodeDeckPackage(
  name: input.name,
  description: input.description,
  group: input.group,
  chapters: input.chapters,
  cards: input.cards,
  media: input.media,
);

Uint8List _encodeBackupArchive(
  ({
    String createdAt,
    String entryName,
    Map<String, List<Map<String, dynamic>>> tables,
  })
  input,
) {
  final archive = Archive();
  final mediaMeta = <Map<String, dynamic>>[];
  for (final r in input.tables['media'] ?? const <Map<String, dynamic>>[]) {
    final id = r['id'] as String;
    final name = r['name'] as String;
    final rawBytes = r['bytes'] as Uint8List;
    final entry = 'media/$id';
    mediaMeta.add({'id': id, 'name': name, 'entry': entry});
    // 媒体二进制以独立 ZIP 条目写入，避免 Base64 膨胀与巨型单 JSON 字符串峰值内存。
    archive.addFile(ArchiveFile.noCompress(entry, rawBytes.length, rawBytes));
  }
  final contents = <String, dynamic>{
    'version': 2,
    'createdAt': input.createdAt,
    for (final entry in input.tables.entries)
      entry.key: entry.key == 'media' ? mediaMeta : entry.value,
  };
  final bytes = utf8.encode(jsonEncode(contents));
  archive.addFile(ArchiveFile(input.entryName, bytes.length, bytes));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

const _maxBackupManifestBytes = 128 * 1024 * 1024;
const _maxBackupTotalBytes = 512 * 1024 * 1024;

bool _isSafeBackupMediaEntry(String entryPath) {
  if (!entryPath.startsWith('media/')) return false;
  final name = entryPath.substring(6);
  return name.isNotEmpty &&
      !name.contains('/') &&
      !name.contains('\\') &&
      name != '.' &&
      name != '..';
}

void _checkArchiveSizeLimits(Archive archive) {
  var total = 0;
  for (final f in archive.files) {
    if (f.size < 0 || f.size > _maxBackupTotalBytes) {
      throw const FormatException('备份包体积超出安全上限，已拒绝读取');
    }
    total += f.size;
    if (total > _maxBackupTotalBytes) {
      throw const FormatException('备份包解压总大小超出安全上限，已拒绝读取');
    }
  }
}

Map<String, dynamic> _decodeBackupArchive(Uint8List bytes) {
  final archive = ZipDecoder().decodeBytes(bytes);
  _checkArchiveSizeLimits(archive);
  final file = archive.findFile(backupEntryName);
  if (file == null) throw const FormatException('不是 Mecard 备份包');
  if (file.size > _maxBackupManifestBytes) {
    throw const FormatException('备份清单超出安全上限');
  }
  final data = decodeObject(utf8.decode(file.content));
  final version = data['version'];
  if (version != 1 && version != 2) throw const FormatException('不支持此备份版本');
  for (final key in ['decks', 'cards', 'reviews', 'settings', 'media']) {
    if (data[key] is! List) throw FormatException('备份缺少 $key');
  }
  // 在后台 Isolate 中完成 cards.search_text 预计算，不阻塞主线程事务。
  final cards = <Map<String, dynamic>>[];
  for (final raw in data['cards'] as List) {
    final row = Map<String, dynamic>.from(raw as Map);
    row['search_text'] = cardSearchText(
      StudyCard.fromJson(decodeObject(row['payload'])),
    );
    cards.add(row);
  }
  final media = <Map<String, dynamic>>[];
  var decodedMediaTotal = 0;
  for (final raw in data['media'] as List) {
    final map = Map<String, dynamic>.from(raw as Map);
    final label = (map['name'] ?? map['id'] ?? '未知媒体').toString();
    if (version == 1 || map['bytes'] is String) {
      final rawBase64 = map['bytes'];
      if (rawBase64 is! String) {
        throw FormatException('备份包媒体数据不完整：$label');
      }
      final decoded = base64Decode(rawBase64);
      decodedMediaTotal += decoded.length;
      if (decodedMediaTotal > _maxBackupTotalBytes) {
        throw const FormatException('备份包媒体体积超出安全上限');
      }
      media.add({...map, 'bytes': decoded});
    } else {
      final entryPath = (map['entry'] as String?) ?? 'media/${map['id']}';
      if (!_isSafeBackupMediaEntry(entryPath)) {
        throw FormatException('备份包媒体路径非法：$entryPath');
      }
      final mediaFile = archive.findFile(entryPath);
      if (mediaFile == null) {
        throw FormatException('备份包不完整，缺少媒体文件：$label（$entryPath）');
      }
      final rawBytes = Uint8List.fromList(mediaFile.content);
      decodedMediaTotal += rawBytes.length;
      if (decodedMediaTotal > _maxBackupTotalBytes) {
        throw const FormatException('备份包媒体体积超出安全上限');
      }
      media.add({'id': map['id'], 'name': map['name'], 'bytes': rawBytes});
    }
  }
  return {...data, 'cards': cards, 'media': media};
}

BackupSummary _inspectBackupArchive(Uint8List bytes) {
  final archive = ZipDecoder().decodeBytes(bytes);
  _checkArchiveSizeLimits(archive);
  final file = archive.findFile(backupEntryName);
  if (file == null) throw const FormatException('不是 Mecard 备份包');
  if (file.size > _maxBackupManifestBytes) {
    throw const FormatException('备份清单超出安全上限');
  }
  final data = decodeObject(utf8.decode(file.content));
  final version = data['version'];
  if (version != 1 && version != 2) throw const FormatException('不支持此备份版本');
  for (final key in ['decks', 'cards', 'reviews', 'settings', 'media']) {
    if (data[key] is! List) throw FormatException('备份缺少 $key');
  }
  for (final raw in data['media'] as List) {
    final map = Map<String, dynamic>.from(raw as Map);
    final label = (map['name'] ?? map['id'] ?? '未知媒体').toString();
    if (version == 1 || map['bytes'] is String) {
      if (map['bytes'] is! String) {
        throw FormatException('备份包媒体数据不完整：$label');
      }
    } else {
      final entryPath = (map['entry'] as String?) ?? 'media/${map['id']}';
      if (!_isSafeBackupMediaEntry(entryPath)) {
        throw FormatException('备份包媒体路径非法：$entryPath');
      }
      if (archive.findFile(entryPath) == null) {
        throw FormatException('备份包不完整，缺少媒体文件：$label（$entryPath）');
      }
    }
  }
  final reviews = data['reviews'] as List;
  final practices = data['practice_activity'] as List? ?? const [];
  int? maxTs;
  for (final r in reviews) {
    final ts = (r as Map)['reviewed_at'];
    if (ts is num) {
      final v = ts.toInt();
      if (maxTs == null || v > maxTs) maxTs = v;
    }
  }
  for (final p in practices) {
    final ts = (p as Map)['studied_at'];
    if (ts is num) {
      final v = ts.toInt();
      if (maxTs == null || v > maxTs) maxTs = v;
    }
  }
  final createdRaw = data['createdAt'];
  return BackupSummary(
    version: version as int,
    createdAt: createdRaw is String ? DateTime.tryParse(createdRaw) : null,
    deckCount: (data['decks'] as List).length,
    cardCount: (data['cards'] as List).length,
    reviewCount: reviews.length,
    mediaCount: (data['media'] as List).length,
    lastStudiedAt: maxTs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(maxTs),
  );
}
