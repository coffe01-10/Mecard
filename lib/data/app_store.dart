import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../algorithms/fsrs6.dart';
import '../algorithms/fsrs6_optimizer.dart';
import '../algorithms/fsrs6_simulator.dart';
import '../content/external_import.dart';
import '../content/card_search.dart';
import '../content/card_syntax.dart';
import '../content/card_templates.dart';
import '../content/card_variants.dart';
import '../content/official_decks.dart';
import '../domain/entities.dart';
import '../domain/recall_grade.dart';
import '../domain/statistics.dart';
import '../domain/planning.dart';
import '../content/card_updates.dart';
import '../content/markdown_import.dart';
import '../storage_names.dart';
import 'connection.dart';
import 'database.dart';
import 'diagnostics.dart';
import 'e2ee.dart';
import 'import_control.dart';
import 'recovery_storage.dart';
import 'secure_credentials.dart';
import 'statistics_compute.dart';

part 'learning_plans.dart';
part 'card_updates.dart';
part 'card_organization.dart';
part 'editor_images.dart';
part 'knowledge_management.dart';
part 'app_store_study.dart';
part 'app_store_statistics.dart';
part 'app_store_backup.dart';
part 'app_store_official.dart';

const _cardTemplatesSetting = 'card_templates_v1';

typedef CardSearchHit = ({StudyCard card, List<String> deckNames});

String cardSearchText(StudyCard card, {String? plainText}) {
  final body = plainText ?? CardSyntaxParser().parse(card.source).plainText;
  return card.mnemonic.isEmpty ? body : '$body\n${card.mnemonic}';
}

/// 本地存储空间占用统计。
class StorageUsage {
  const StorageUsage({
    required this.databaseBytes,
    required this.mediaBytes,
    required this.mediaCount,
    required this.orphanMediaCount,
    required this.orphanMediaBytes,
    required this.recoveryBackupBytes,
  });

  final int databaseBytes;
  final int mediaBytes;
  final int mediaCount;
  final int orphanMediaCount;
  final int orphanMediaBytes;
  final int recoveryBackupBytes;
}

/// 备份包或本机资料库的结构化摘要，用于恢复前防呆对比。
class BackupSummary {
  const BackupSummary({
    required this.version,
    required this.deckCount,
    required this.cardCount,
    required this.reviewCount,
    required this.mediaCount,
    this.createdAt,
    this.lastStudiedAt,
  });

  final int version;
  final int deckCount;
  final int cardCount;
  final int reviewCount;
  final int mediaCount;
  final DateTime? createdAt;
  final DateTime? lastStudiedAt;
}

class AppStore extends _AppStoreBase
    with
        _AppStoreStudyMixin,
        _AppStoreStatisticsMixin,
        _AppStoreBackupMixin,
        _AppStoreOfficialMixin {
  AppStore(super.db, {super.loadOfficialDecks = true, super.recoveryStorage});

  static const webDavSetting = 'webdavConnection';
  static const webDavPasswordKey = 'webdav_password';
  static const webDavE2eeKey = 'webdav_e2ee_passphrase';
  static const webDavLastSyncSetting = 'webdavLastSync';
  static const webDavDeviceIdSetting = 'webdavDeviceId';
  static const webDavSyncHistorySetting = 'webdav_sync_history_v1';
  static const maxUndoSteps = 20;

  @override
  AppStore get _store => this;

  static String _profileCredentialKey(String key, String? profileId) =>
      isDefaultProfile(profileId) ? key : '${key}_$profileId';

  static Future<void> clearProfileWebDavCredentials(String profileId) async {
    await SecureCredentials.delete(
      _profileCredentialKey(webDavPasswordKey, profileId),
    );
    await SecureCredentials.delete(
      _profileCredentialKey(webDavE2eeKey, profileId),
    );
  }

  Future<void> initialize({Map<String, String>? legacy}) async {
    await db.ensureSearchIndexes();
    // 合并冷启动必需设置为单次查询，减少跨 Isolate / Web Worker 串行往返。
    final bootRows = await db.rows(
      'SELECT key, value FROM settings WHERE key IN (?,?,?,?,?)',
      [
        'migrated',
        _deckOnboardingSetting,
        'preferences',
        'cameraDraft',
        _officialVocabRetiredSetting,
      ],
    );
    final boot = {
      for (final r in bootRows) r['key'] as String: r['value'] as String,
    };
    if (!boot.containsKey('migrated')) {
      final files = isDefaultProfile(db.profileId)
          ? legacy ?? await legacyFiles()
          : const <String, String>{};
      await db.transaction(() async {
        final decks = (jsonDecode(files['decks'] ?? '[]') as List)
            .cast<Map<String, dynamic>>();
        final cards = (jsonDecode(files['cards'] ?? '[]') as List)
            .cast<Map<String, dynamic>>();
        final logs = (jsonDecode(files['logs'] ?? '[]') as List)
            .cast<Map<String, dynamic>>();
        for (final d in decks) {
          await putDeck(DeckData.fromJson(d), announce: false);
        }
        final byCard = <String, List<Map<String, dynamic>>>{};
        for (final log in logs) {
          byCard.putIfAbsent(log['card_id'], () => []).add(log);
        }
        for (final c in cards) {
          final history = byCard[c['id']] ?? [];
          history.sort(
            (a, b) => (a['reviewed_at'] as String).compareTo(b['reviewed_at']),
          );
          final learned = c['sr_state'] != null;
          final front = escapeCardSyntax(c['front'] ?? '');
          final back = escapeCardSyntax(c['back'] ?? '');
          final card = StudyCard(
            id: c['id'],
            deckId: c['deck_id'],
            source: '$front\n---\n$back',
            plan: 'active',
            tags: List<String>.from(c['tags'] ?? []),
            state: c['sr_state'],
            dueAt: c['due_at'] == null ? null : DateTime.parse(c['due_at']),
            algorithm: c['algo_version'] ?? 6,
            createdAt: DateTime.parse(c['created_at']),
            enrolledAt: DateTime.parse(c['created_at']),
            firstLearned: !learned
                ? null
                : DateTime.parse(
                    history.isEmpty
                        ? c['created_at']
                        : history.first['reviewed_at'],
                  ),
            lastReview: history.isEmpty
                ? null
                : DateTime.parse(history.last['reviewed_at']),
          );
          await putCard(card, announce: false);
          for (final log in history) {
            final id = newId();
            await db.customStatement(
              'INSERT INTO reviews VALUES (?,?,?,?,?,?,?,?)',
              [
                id,
                card.id,
                card.deckId,
                DateTime.parse(log['reviewed_at']).millisecondsSinceEpoch,
                log['grade'],
                'formal',
                log['elapsed_ms'] ?? 0,
                jsonEncode(log),
              ],
            );
          }
        }
        await setSetting('migrated', '1');
      });
    }
    if (loadOfficialDecks) {
      await _prepareOfficialContent(
        preloadedOnboarding: boot[_deckOnboardingSetting],
        vocabRetired: boot[_officialVocabRetiredSetting] == '1',
      );
    }
    preferences = Preferences.fromJson(
      decodeObject(boot['preferences'] ?? '{}'),
    );
    appearanceRevision.value++;
    // 仅当存在未恢复的拍照草稿标记时才执行恢复检查，避免冷启动多一次空转异步等待。
    if (boot['cameraDraft'] != null) {
      await recoverCameraDraft(
        hasPreloadedKey: true,
        preloadedKey: boot['cameraDraft'],
      );
    }
  }
}

abstract class _AppStoreBase extends ChangeNotifier {
  _AppStoreBase(
    this.db, {
    required this.loadOfficialDecks,
    RecoveryFileStorage? recoveryStorage,
  }) : _recovery =
           recoveryStorage ??
           (db.usesPersistentStorage
               ? RecoveryFileStorage(profileId: db.profileId)
               : RecoveryFileStorage.disabled());
  final AppDatabase db;
  final RecoveryFileStorage _recovery;

  // The existing AppStore extensions use the concrete type as their receiver.
  AppStore get _store;

  void _clearStatisticsCaches();

  Future<void> _refreshMemoriesInTx(List<StudyCard> cards, DeckData deck);

  Future<({int removed, int freedBytes})> _pruneOrphanMediaInTx();

  String _statisticsScope(String cardId, String? deckId) => deckId == null
      ? '1'
      : 'EXISTS (SELECT 1 FROM card_decks cd WHERE cd.card_id=$cardId AND cd.deck_id=?)';

  /// 测试可关闭，避免每次建库都写入使用教程。
  final bool loadOfficialDecks;

  /// 新资料库首次打开时显示本地欢迎引导。
  bool needsDeckOnboarding = false;
  Preferences preferences = Preferences();
  final ValueNotifier<int> appearanceRevision = ValueNotifier<int>(0);

  /// 仅在业务数据变更（changed）时递增，不包含纯外观预览滑动，供数据视图订阅。
  final ValueNotifier<int> dataRevision = ValueNotifier<int>(0);

  /// 仅在媒体新增、清理或全库恢复/重置时递增，避免无关状态变化触发图片闪烁与重解码。
  final ValueNotifier<int> mediaRevision = ValueNotifier<int>(0);

  final _changes = StreamController<void>.broadcast();
  int revision = 0;
  Future<Map<String, dynamic>>? _overviewCache;
  String? _overviewDay;
  Future<List<DeckData>>? _decksCache;
  Map<String, DeckData>? _resolvedDecksById;
  Future<_DeckCounts>? _countsByDeckCache;
  Map<String, Map<String, int>>? _resolvedCountsByDeck;
  Future<Map<String, int>>? _totalCountsCache;
  final _cardSortCache = <String, CardSort>{};
  final _tagsCache = <String, Future<List<String>>>{};
  final _resolvedTagsCache = <String, List<String>>{};
  Future<LearningPlanSummary>? _learningPlanCache;
  String? _learningPlanDay;
  Future<List<({DeckData deck, ExamProgress progress})>>? _examPlansCache;
  String? _examPlansDay;
  final _examProgressCache = <(String, String), Future<ExamProgress?>>{};
  int? _cachedUndoCount;
  StudySession? _freshSession;
  int _freshSessionRevision = -1;
  bool _disposed = false;
  bool get isDisposed => _disposed;

  // 受字节上限约束的媒体 LRU 缓存，保证同一 mediaId 返回稳定 Uint8List 引用以命中 Flutter ImageCache。
  static const _maxMediaCacheBytes = 24 * 1024 * 1024;
  final _mediaCache = <String, Uint8List>{};
  final _mediaInFlight = <String, Future<Uint8List?>>{};
  int _mediaCacheBytes = 0;
  int _mediaEpoch = 0;

  final _ephemeralSecrets = <String, String>{};

  void _cacheMedia(String id, Uint8List bytes) {
    final existing = _mediaCache.remove(id);
    if (existing != null) _mediaCacheBytes -= existing.lengthInBytes;
    // 单张超过缓存上限一半的超大媒体不常驻 LRU，避免一次性挤空其余热图。
    if (bytes.lengthInBytes > _maxMediaCacheBytes ~/ 2) return;
    _mediaCache[id] = bytes;
    _mediaCacheBytes += bytes.lengthInBytes;
    while (_mediaCacheBytes > _maxMediaCacheBytes && _mediaCache.isNotEmpty) {
      final oldestKey = _mediaCache.keys.first;
      final removed = _mediaCache.remove(oldestKey);
      if (removed != null) _mediaCacheBytes -= removed.lengthInBytes;
    }
  }

  /// 清理全部或指定媒体缓存并通知媒体视图按需刷新。
  void invalidateMediaCache([Iterable<String>? ids, bool notify = true]) {
    _mediaEpoch++;
    if (ids == null) {
      _mediaCache.clear();
      _mediaInFlight.clear();
      _mediaCacheBytes = 0;
    } else {
      for (final id in ids) {
        _mediaInFlight.remove(id);
        final removed = _mediaCache.remove(id);
        if (removed != null) _mediaCacheBytes -= removed.lengthInBytes;
      }
    }
    if (notify) mediaRevision.value++;
  }

  Future<String?> _readWebDavSecret(String key) async =>
      db.usesPersistentStorage
      ? SecureCredentials.read(
          AppStore._profileCredentialKey(key, db.profileId),
        )
      : _ephemeralSecrets[key];

  Future<bool> _writeWebDavSecret(String key, String value) async {
    if (db.usesPersistentStorage) {
      return SecureCredentials.write(
        AppStore._profileCredentialKey(key, db.profileId),
        value,
      );
    }
    if (value.isEmpty) {
      _ephemeralSecrets.remove(key);
    } else {
      _ephemeralSecrets[key] = value;
    }
    return true;
  }

  /// 持久化资料库的凭据存入系统密钥库，默认档案沿用已有凭据。
  Future<String?> readWebDavPassword() =>
      _readWebDavSecret(AppStore.webDavPasswordKey);
  Future<bool> writeWebDavPassword(String value) =>
      _writeWebDavSecret(AppStore.webDavPasswordKey, value);
  Future<void> clearWebDavPassword() async {
    await writeWebDavPassword('');
  }

  Future<String?> readWebDavE2eePassphrase() =>
      _readWebDavSecret(AppStore.webDavE2eeKey);
  Future<bool> writeWebDavE2eePassphrase(String value) =>
      _writeWebDavSecret(AppStore.webDavE2eeKey, value);
  Future<void> clearWebDavE2eePassphrase() async {
    E2eeCipher.clearKeyCache();
    await writeWebDavE2eePassphrase('');
  }

  void changed() {
    if (_disposed) return;
    revision++;
    clearCachedQueries();
    dataRevision.value = revision;
    _changes.add(null);
    notifyListeners();
  }

  /// 只丢弃可重新计算的统计与聚合查询结果，不改动会话、草稿或持久化资料。
  void clearCachedQueries() {
    _overviewCache = null;
    _overviewDay = null;
    _decksCache = null;
    _resolvedDecksById = null;
    _countsByDeckCache = null;
    _resolvedCountsByDeck = null;
    _totalCountsCache = null;
    _cardSortCache.clear();
    _tagsCache.clear();
    _resolvedTagsCache.clear();
    _learningPlanCache = null;
    _learningPlanDay = null;
    _examPlansCache = null;
    _examPlansDay = null;
    _examProgressCache.clear();
    _clearStatisticsCaches();
  }

  /// 同步读取已预热的牌组信息，供首次进入牌组页首帧零等待展示。
  DeckData? cachedDeck(String id) => _resolvedDecksById?[id];

  /// 同步读取已预热的牌组计数，避免进牌组页底部状态栏首帧闪烁。
  Map<String, int>? cachedCounts(String id) {
    final hit = _resolvedCountsByDeck?[id];
    return hit == null ? null : Map<String, int>.from(hit);
  }

  /// 同步读取已缓存的牌组排序方式，消除进牌组页首帧串行查 settings 的往返。
  CardSort? cachedCardSort(String deckId) => _cardSortCache[deckId];

  /// 同步读取已缓存的牌组标签列表。
  List<String>? cachedTags(String deckId) => _resolvedTagsCache[deckId];

  Stream<T> watch<T>(Future<T> Function() query) async* {
    yield await query();
    await for (final _ in _changes.stream) {
      yield await query();
    }
  }

  Future<String?> setting(String key) async =>
      (await db.rows('SELECT value FROM settings WHERE key=?', [
            key,
          ])).firstOrNull?['value']
          as String?;
  Future<void> setSetting(String key, String value) async {
    if (key == 'undo') _cachedUndoCount = null;
    await db.customStatement('INSERT OR REPLACE INTO settings VALUES (?,?)', [
      key,
      value,
    ]);
  }

  Future<void> clearSetting(String key) async {
    if (key == 'undo') _cachedUndoCount = 0;
    await db.customStatement('DELETE FROM settings WHERE key=?', [key]);
  }

  Future<List<CardTemplate>> customCardTemplates() async =>
      decodeCustomCardTemplates(await setting(_cardTemplatesSetting));

  Future<List<CardTemplate>> allCardTemplates() async => [
    ...await customCardTemplates(),
    ...builtinCardTemplates,
  ];

  Future<CardTemplate> saveCustomCardTemplate({
    String? id,
    required String name,
    String description = '',
    String category = '自定义',
    required String content,
    List<String> suggestedTags = const [],
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) throw ArgumentError('请输入模板名称');
    if (content.trim().isEmpty) throw ArgumentError('请输入模板正文');
    if (builtinCardTemplates.any((template) => template.id == id)) {
      throw StateError('内置模板只能复制后编辑');
    }
    final saved = await db.transaction(() async {
      final templates = await customCardTemplates();
      final index = templates.indexWhere((template) => template.id == id);
      if (id != null && index == -1) throw StateError('自定义模板已不存在');
      var templateId = id ?? newId();
      while (id == null && templates.any((item) => item.id == templateId)) {
        templateId = newId();
      }
      final trimmedCategory = category.trim();
      final template = CardTemplate(
        id: templateId,
        name: trimmedName,
        description: description.trim(),
        category: trimmedCategory.isEmpty ? '自定义' : trimmedCategory,
        content: content,
        suggestedTags: mergeCardTemplateTags(const [], suggestedTags),
        updatedAt: DateTime.now().toUtc(),
      );
      if (index != -1) templates.removeAt(index);
      templates.insert(0, template);
      await setSetting(
        _cardTemplatesSetting,
        encodeCustomCardTemplates(templates),
      );
      return template;
    });
    changed();
    return saved;
  }

  Future<void> deleteCustomCardTemplate(String id) async {
    if (builtinCardTemplates.any((template) => template.id == id)) {
      throw StateError('无法删除内置模板');
    }
    final removed = await db.transaction(() async {
      final templates = await customCardTemplates();
      final index = templates.indexWhere((template) => template.id == id);
      if (index == -1) return false;
      templates.removeAt(index);
      await setSetting(
        _cardTemplatesSetting,
        encodeCustomCardTemplates(templates),
      );
      return true;
    });
    if (removed) changed();
  }

  /// Bounds of the study day containing [now]. Daily quotas, the queue, undo
  /// and the time budget roll over at [Preferences.dayStartHour], not midnight.
  DateTime studyDayStart(DateTime now) {
    final hour = preferences.dayStartHour;
    final date = studyDate(now, hour);
    return DateTime(date.year, date.month, date.day, hour);
  }

  DateTime studyDayEnd(DateTime now) {
    final hour = preferences.dayStartHour;
    final date = studyDate(now, hour);
    return DateTime(date.year, date.month, date.day + 1, hour);
  }

  String studyDayKey(DateTime now) =>
      dayKey(studyDate(now, preferences.dayStartHour));

  /// Preview preferences immediately without reloading study data or writing
  /// every intermediate slider position to disk. Save when interaction ends.
  void updatePreferences(void Function(Preferences) update) {
    update(preferences);
    appearanceRevision.value++;
    notifyListeners();
  }

  Future<void> savePreferences() async {
    await setSetting('preferences', jsonEncode(preferences.toJson()));
    appearanceRevision.value++;
    changed();
  }

  Future<List<DeckData>> decks() {
    final cached = _decksCache;
    if (cached != null) return cached;
    late final Future<List<DeckData>> pending;
    pending = _readDecks().then(
      (value) {
        if (identical(_decksCache, pending)) {
          _resolvedDecksById = {for (final d in value) d.id: d};
        }
        return value;
      },
      onError: (Object error, StackTrace stack) {
        if (identical(_decksCache, pending)) {
          _decksCache = null;
          _resolvedDecksById = null;
        }
        Error.throwWithStackTrace(error, stack);
      },
    );
    _decksCache = pending;
    return pending;
  }

  Future<List<DeckData>> _readDecks() async {
    final rows = await db.rows('SELECT payload FROM decks ORDER BY rowid');
    final indexed = <({int order, DeckData deck})>[];
    for (var i = 0; i < rows.length; i++) {
      final deck = DeckData.fromJson(decodeObject(rows[i]['payload']));
      indexed.add((order: i, deck: deck));
    }
    indexed.sort((a, b) {
      final order = a.deck.sortOrder.compareTo(b.deck.sortOrder);
      return order != 0 ? order : a.order.compareTo(b.order);
    });
    return indexed.map((entry) => entry.deck).toList();
  }

  Future<DeckData?> deck(String id) async {
    // 优先命中已加载或正在加载的牌组列表缓存，避免进牌组/切卡时重复单查 decks 表。
    final resolved = _resolvedDecksById;
    if (resolved != null) return resolved[id];
    final pendingDecks = _decksCache;
    if (pendingDecks != null) {
      final list = await pendingDecks;
      for (final d in list) {
        if (d.id == id) return d;
      }
      return null;
    }
    final r = await db.rows('SELECT payload FROM decks WHERE id=?', [id]);
    return r.isEmpty
        ? null
        : DeckData.fromJson(decodeObject(r.first['payload']));
  }

  Future<void> _recordDeletion(
    String entityType,
    String entityId, [
    DateTime? at,
  ]) => db.customStatement(
    'INSERT OR REPLACE INTO deleted_entities(entity_type,entity_id,deleted_at) VALUES (?,?,?)',
    [entityType, entityId, (at ?? DateTime.now()).millisecondsSinceEpoch],
  );

  Future<void> _clearDeletion(String entityType, String entityId) =>
      db.customStatement(
        'DELETE FROM deleted_entities WHERE entity_type=? AND entity_id=?',
        [entityType, entityId],
      );

  DateTime _nextUpdatedAt(DateTime? previous, [DateTime? at]) {
    final base = at ?? DateTime.now();
    if (previous == null || base.isAfter(previous)) return base;
    return previous.add(const Duration(milliseconds: 1));
  }

  Future<void> putDeck(
    DeckData deck, {
    bool announce = true,
    bool touchUpdatedAt = true,
  }) async {
    await db.transaction(() async {
      final previous = await this.deck(deck.id);
      // 防止自引用或跨端合并形成的父子环路写入持久化库。
      var sanitizedDeck = deck;
      final candidateParent = deck.parentDeckId;
      if (candidateParent != null && candidateParent.isNotEmpty) {
        if (candidateParent == deck.id) {
          sanitizedDeck = DeckData.fromJson({
            ...deck.toJson(),
            'parentDeckId': null,
          });
        } else {
          final existingDecks = await _readDecks();
          final byId = {for (final d in existingDecks) d.id: d};
          final visited = <String>{deck.id};
          String? cur = candidateParent;
          var hasCycle = false;
          while (cur != null && cur.isNotEmpty) {
            if (!visited.add(cur)) {
              hasCycle = true;
              break;
            }
            cur = byId[cur]?.parentDeckId;
          }
          if (hasCycle) {
            sanitizedDeck = DeckData.fromJson({
              ...deck.toJson(),
              'parentDeckId': null,
            });
          }
        }
      }
      final prevTs = previous?.updatedAt;
      final incomingTs = sanitizedDeck.updatedAt;
      final shouldBump =
          touchUpdatedAt &&
          ((previous == null && incomingTs == null) ||
              (previous != null &&
                  (incomingTs == null ||
                      prevTs == null ||
                      !incomingTs.isAfter(prevTs))));
      final toSave = shouldBump
          ? DeckData.fromJson({
              ...sanitizedDeck.toJson(),
              'updatedAt': _nextUpdatedAt(prevTs ?? incomingTs)
                  .toIso8601String(),
            })
          : sanitizedDeck;
      await db.customStatement('INSERT OR REPLACE INTO decks VALUES (?,?)', [
        toSave.id,
        jsonEncode(toSave.toJson()),
      ]);
      _decksCache = null;
      _resolvedDecksById = null;
      await _clearDeletion('deck', toSave.id);
      if (previous == null || !_differentModel(previous, toSave)) return;
      final rows = await db.rows(
        r"SELECT payload FROM cards WHERE deck_id=? AND (first_learned IS NOT NULL OR json_extract(payload,'$.state') IS NOT NULL)",
        [toSave.id],
      );
      if (rows.isNotEmpty) {
        final cardsToRefresh = [
          for (final row in rows)
            StudyCard.fromJson(decodeObject(row['payload'])),
        ];
        await _refreshMemoriesInTx(cardsToRefresh, toSave);
      }
      await clearSetting('undo');
    });
    if (announce) changed();
  }

  bool _differentModel(DeckData from, DeckData to) =>
      !listEquals(algorithmForDeck(from).params, algorithmForDeck(to).params) ||
      from.effectiveMaxInterval != to.effectiveMaxInterval;

  /// 仅更新卡片的调度/规划/章节/标签等元数据，跳过语法重解析与无意义的 FTS5 重写。
  Future<void> _updateCardsMetadataBatch(
    List<StudyCard> cards, {
    bool includeTags = false,
  }) async {
    if (cards.isEmpty) return;
    await db.batch((batch) {
      for (final c in cards) {
        if (includeTags) {
          batch.customStatement(
            'UPDATE cards SET deck_id=?, chapter=?, tags=?, plan=?, due_at=?, enrolled_at=?, first_learned=?, payload=? WHERE id=?',
            [
              c.deckId,
              c.chapter,
              jsonEncode(c.tags),
              c.plan,
              c.dueAt?.millisecondsSinceEpoch,
              (c.enrolledAt ?? c.createdAt).millisecondsSinceEpoch,
              c.firstLearned?.millisecondsSinceEpoch,
              jsonEncode(c.toJson()),
              c.id,
            ],
          );
        } else {
          batch.customStatement(
            'UPDATE cards SET deck_id=?, chapter=?, plan=?, due_at=?, enrolled_at=?, first_learned=?, payload=? WHERE id=?',
            [
              c.deckId,
              c.chapter,
              c.plan,
              c.dueAt?.millisecondsSinceEpoch,
              (c.enrolledAt ?? c.createdAt).millisecondsSinceEpoch,
              c.firstLearned?.millisecondsSinceEpoch,
              jsonEncode(c.toJson()),
              c.id,
            ],
          );
        }
      }
    });
    _countsByDeckCache = null;
    _resolvedCountsByDeck = null;
    _totalCountsCache = null;
    _tagsCache.clear();
    _resolvedTagsCache.clear();
  }

  Future<StudyCard?> card(String id) async {
    final r = await db.rows('SELECT payload FROM cards WHERE id=?', [id]);
    return r.isEmpty
        ? null
        : StudyCard.fromJson(decodeObject(r.first['payload']));
  }

  Future<StudyCard?> updateCardMnemonic(String cardId, String mnemonic) async {
    final trimmed = mnemonic.trim();
    final updated = await db.transaction(() async {
      final current = await card(cardId);
      if (current == null) return null;
      await putCard(
        current.withValues({'mnemonic': trimmed}),
        announce: false,
        touchUpdatedAt: true,
        pruneMedia: false,
      );
      return card(cardId);
    });
    if (updated != null) changed();
    return updated;
  }

  Future<void> putCard(
    StudyCard card, {
    bool announce = true,
    String? plainText,
    bool touchUpdatedAt = false,
    bool pruneMedia = false,
  }) async {
    if (announce) {
      // 独立调用包裹完整事务，确保 cards、card_decks、card_links 与孤儿媒体清理原子提交。
      await db.transaction(
        () => _putCardInTx(
          card,
          clearUndo: true,
          plainText: plainText,
          touchUpdatedAt: touchUpdatedAt,
          pruneMedia: true,
        ),
      );
      changed();
    } else {
      await _putCardInTx(
        card,
        clearUndo: false,
        plainText: plainText,
        touchUpdatedAt: touchUpdatedAt,
        pruneMedia: pruneMedia,
      );
    }
  }

  Future<void> _putCardInTx(
    StudyCard card, {
    required bool clearUndo,
    String? plainText,
    bool touchUpdatedAt = false,
    bool pruneMedia = false,
  }) async {
    List<String> previousMedia = const [];
    DateTime? previousUpdatedAt;
    if (pruneMedia || touchUpdatedAt) {
      final old = (await db.rows(
        'SELECT source, payload FROM cards WHERE id=?',
        [card.id],
      )).firstOrNull;
      if (old != null) {
        final oldSource = old['source'] as String?;
        if (pruneMedia &&
            oldSource != null &&
            oldSource != card.source &&
            mayContainMediaRef(oldSource)) {
          previousMedia = mediaIdsIn(oldSource);
        }
        if (touchUpdatedAt) {
          final prevCard = StudyCard.fromJson(decodeObject(old['payload']));
          previousUpdatedAt = prevCard.effectiveUpdatedAt;
        }
      }
    }
    final incomingTs = card.updatedAt;
    final shouldBump =
        touchUpdatedAt &&
        (previousUpdatedAt == null
            ? incomingTs == null
            : (incomingTs == null || !incomingTs.isAfter(previousUpdatedAt)));
    final toSave = shouldBump
        ? card.copyWith(
            updatedAt: _nextUpdatedAt(previousUpdatedAt ?? incomingTs),
          )
        : card;
    await db.customStatement(
      // 保留 rowid，加入计划、评分和编辑都不应把卡片挪到列表末尾。
      'INSERT INTO cards VALUES (?,?,?,?,?,?,?,?,?,?,?) '
      'ON CONFLICT(id) DO UPDATE SET '
      'deck_id=excluded.deck_id,source=excluded.source,'
      'search_text=excluded.search_text,chapter=excluded.chapter,'
      'tags=excluded.tags,plan=excluded.plan,due_at=excluded.due_at,'
      'enrolled_at=excluded.enrolled_at,first_learned=excluded.first_learned,'
      'payload=excluded.payload',
      [
        toSave.id,
        toSave.deckId,
        toSave.source,
        cardSearchText(toSave, plainText: plainText),
        toSave.chapter,
        jsonEncode(toSave.tags),
        toSave.plan,
        toSave.dueAt?.millisecondsSinceEpoch,
        (toSave.enrolledAt ?? toSave.createdAt).millisecondsSinceEpoch,
        toSave.firstLearned?.millisecondsSinceEpoch,
        jsonEncode(toSave.toJson()),
      ],
    );
    await db.customStatement('INSERT OR IGNORE INTO card_decks VALUES (?,?)', [
      toSave.id,
      toSave.deckId,
    ]);
    // 增量维护反向链接索引表 card_links
    await db.customStatement('DELETE FROM card_links WHERE source_card_id=?', [
      toSave.id,
    ]);
    final linkTargets = extractCardLinkTargets(
      toSave.source,
      excludeSelfId: toSave.id,
    );
    if (linkTargets.isNotEmpty) {
      await db.batch((batch) {
        for (final targetId in linkTargets) {
          batch.customStatement(
            'INSERT OR IGNORE INTO card_links(target_card_id, source_card_id) VALUES (?,?)',
            [targetId, toSave.id],
          );
        }
      });
    }
    await _clearDeletion('card', toSave.id);
    _countsByDeckCache = null;
    _totalCountsCache = null;
    if (clearUndo) {
      await clearSetting('undo');
    }
    if (previousMedia.isNotEmpty) {
      final currentMedia = mediaIdsIn(toSave.source).toSet();
      if (previousMedia.any((id) => !currentMedia.contains(id))) {
        await _pruneOrphanMediaInTx();
      }
    }
  }

  /// 批量写入或原地更新多张卡片正文与索引（含 `card_decks`、`card_links` 与墓碑清除），
  /// 用于 Markdown 增量同步、批量修订、反向卡与拆子卡，将逐条落库压缩为单次 batch。
  Future<void> _putCardsBatch(
    List<StudyCard> cards, {
    bool touchUpdatedAt = false,
  }) async {
    if (cards.isEmpty) return;
    final ids = [for (final c in cards) c.id];
    final prevUpdatedMap = <String, DateTime>{};
    if (touchUpdatedAt) {
      for (final r in await db.rows(
        'SELECT id, payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
        [jsonEncode(ids)],
      )) {
        final prev = StudyCard.fromJson(decodeObject(r['payload']));
        prevUpdatedMap[r['id'] as String] = prev.effectiveUpdatedAt;
      }
    }
    final parser = CardSyntaxParser();
    final toSaveList =
        <(StudyCard card, String searchText, Set<String> links)>[];
    for (final card in cards) {
      final prevTs = prevUpdatedMap[card.id];
      final incomingTs = card.updatedAt;
      final shouldBump =
          touchUpdatedAt &&
          (prevTs == null
              ? incomingTs == null
              : (incomingTs == null || !incomingTs.isAfter(prevTs)));
      final toSave = shouldBump
          ? card.withValues({
              'updatedAt': _nextUpdatedAt(prevTs ?? incomingTs)
                  .toIso8601String(),
            })
          : card;
      toSaveList.add((
        toSave,
        cardSearchText(
          toSave,
          plainText: parser.parse(toSave.source).plainText,
        ),
        extractCardLinkTargets(toSave.source, excludeSelfId: toSave.id),
      ));
    }
    await db.batch((batch) {
      for (final (toSave, searchText, links) in toSaveList) {
        batch.customStatement(
          'INSERT INTO cards VALUES (?,?,?,?,?,?,?,?,?,?,?) '
          'ON CONFLICT(id) DO UPDATE SET '
          'deck_id=excluded.deck_id,source=excluded.source,'
          'search_text=excluded.search_text,chapter=excluded.chapter,'
          'tags=excluded.tags,plan=excluded.plan,due_at=excluded.due_at,'
          'enrolled_at=excluded.enrolled_at,first_learned=excluded.first_learned,'
          'payload=excluded.payload',
          [
            toSave.id,
            toSave.deckId,
            toSave.source,
            searchText,
            toSave.chapter,
            jsonEncode(toSave.tags),
            toSave.plan,
            toSave.dueAt?.millisecondsSinceEpoch,
            (toSave.enrolledAt ?? toSave.createdAt).millisecondsSinceEpoch,
            toSave.firstLearned?.millisecondsSinceEpoch,
            jsonEncode(toSave.toJson()),
          ],
        );
        batch.customStatement('INSERT OR IGNORE INTO card_decks VALUES (?,?)', [
          toSave.id,
          toSave.deckId,
        ]);
        batch.customStatement('DELETE FROM card_links WHERE source_card_id=?', [
          toSave.id,
        ]);
        for (final targetId in links) {
          batch.customStatement(
            'INSERT OR IGNORE INTO card_links(target_card_id, source_card_id) VALUES (?,?)',
            [targetId, toSave.id],
          );
        }
        batch.customStatement(
          'DELETE FROM deleted_entities WHERE entity_type=? AND entity_id=?',
          ['card', toSave.id],
        );
      }
    });
    _countsByDeckCache = null;
    _resolvedCountsByDeck = null;
    _totalCountsCache = null;
    _tagsCache.clear();
    _resolvedTagsCache.clear();
  }

  /// 转义 SQLite `LIKE ... ESCAPE '\'` 中的通配符，防止标签含 `%` 或 `_` 误匹配。
  String _escapeLike(String raw) =>
      raw.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');

  /// 将 [ParsedSearchQuery] 下推为 SQLite `WHERE` 子句，充分利用 `cards_fts` 与标量索引。
  /// 当存在 `prop:d`、`prop:s` 或 `added:N` 时返回 `needsMemoryCheck=true`，仅对缩窄后的候选集做轻量内存复核。
  (String sql, List<Object> args, bool needsMemoryCheck) _structuredSearchWhere(
    ParsedSearchQuery query, {
    required List<DeckData> allDecks,
    required DateTime now,
    required DateTime studyDayEndAt,
    String? drivenFtsTerm,
  }) {
    final buf = StringBuffer();
    final args = <Object>[];

    for (final tag in query.includeTags) {
      final norm = normalizeTagPath(tag);
      if (norm.isEmpty) continue;
      buf.write(
        " AND EXISTS (SELECT 1 FROM json_each(cards.tags) "
        "WHERE lower(replace(value,'::','/'))=lower(?) "
        r"OR lower(replace(value,'::','/')) LIKE lower(?) ESCAPE '\')",
      );
      args.addAll([norm, '${_escapeLike(norm)}/%']);
    }
    for (final tag in query.excludeTags) {
      final norm = normalizeTagPath(tag);
      if (norm.isEmpty) continue;
      buf.write(
        " AND NOT EXISTS (SELECT 1 FROM json_each(cards.tags) "
        "WHERE lower(replace(value,'::','/'))=lower(?) "
        r"OR lower(replace(value,'::','/')) LIKE lower(?) ESCAPE '\')",
      );
      args.addAll([norm, '${_escapeLike(norm)}/%']);
    }
    if (query.deckTerms.isNotEmpty) {
      final matchingIds = <String>[];
      for (final d in allDecks) {
        final lowerName = d.name.toLowerCase();
        var ok = true;
        for (final term in query.deckTerms) {
          if (!lowerName.contains(term)) {
            ok = false;
            break;
          }
        }
        if (ok) matchingIds.add(d.id);
      }
      if (matchingIds.isEmpty) {
        buf.write(' AND 0=1');
      } else {
        final ph = List.filled(matchingIds.length, '?').join(',');
        buf.write(' AND cards.deck_id IN ($ph)');
        args.addAll(matchingIds);
      }
    }
    for (final term in query.chapterTerms) {
      buf.write(' AND instr(lower(cards.chapter), lower(?))>0');
      args.add(term);
    }
    if (query.flags.isNotEmpty) {
      final ph = List.filled(query.flags.length, '?').join(',');
      buf.write(' AND ci.flag IN ($ph)');
      args.addAll(query.flags);
    }

    final nowMs = now.millisecondsSinceEpoch;
    final dayEndMs = studyDayEndAt.millisecondsSinceEpoch;
    String conditionSql(String cond, List<Object> outArgs) {
      switch (cond) {
        case 'due':
          outArgs.addAll([dayEndMs, nowMs]);
          return "(ci.plan='active' AND ci.scheduled_as_new=0 "
              'AND ci.due_at IS NOT NULL AND ci.due_at<? '
              'AND ci.buried_until<=?)';
        case 'new':
          return '(ci.first_learned IS NULL AND ci.has_state=0)';
        case 'active':
          return "(ci.plan='active')";
        case 'paused':
          return "(ci.plan='paused')";
        case 'library':
          return "(ci.plan='library')";
        case 'buried':
          outArgs.add(nowMs);
          return '(ci.buried_until>?)';
        case 'favorite':
          return '(ci.favorite=1)';
        case 'leech':
          return '(ci.is_leech=1)';
        default:
          return '(0=1)';
      }
    }

    for (final cond in query.isConditions) {
      buf.write(' AND ${conditionSql(cond, args)}');
    }
    for (final cond in query.notIsConditions) {
      buf.write(' AND NOT ${conditionSql(cond, args)}');
    }

    void writeNumericFilter(String col, List<NumericComparison> filters) {
      for (final f in filters) {
        if (f.op == '=') {
          buf.write(' AND abs($col - ?)<1e-6');
        } else {
          buf.write(' AND $col ${f.op} ?');
        }
        args.add(f.value);
      }
    }

    if (query.difficultyFilters.isNotEmpty ||
        query.stabilityFilters.isNotEmpty) {
      buf.write(' AND ci.difficulty IS NOT NULL');
      writeNumericFilter('ci.difficulty', query.difficultyFilters);
      writeNumericFilter('ci.stability', query.stabilityFilters);
    }

    if (query.addedWithinDays != null) {
      final safeDays = query.addedWithinDays!.clamp(0, 36500);
      final cutoff = now.subtract(Duration(days: safeDays));
      buf.write(' AND ci.created_jd >= julianday(?)');
      args.add(cutoff.toUtc().toIso8601String());
    }

    var skippedDrivenFts = false;
    for (final term in query.textTerms) {
      final trimmed = term.trim();
      if (trimmed.isEmpty) continue;
      // cards_fts 已同时覆盖 search_text、tags 与 chapter，消除顶层 OR 导致的 FTS5 计划失效。
      final fts = _ftsTrigramQuery(trimmed);
      if (fts != null) {
        if (!skippedDrivenFts && fts == drivenFtsTerm) {
          skippedDrivenFts = true;
        } else {
          buf.write(
            ' AND cards.rowid IN (SELECT rowid FROM cards_fts WHERE cards_fts MATCH ?)',
          );
          args.add(fts);
        }
      }
      buf.write(
        ' AND (instr(lower(cards.search_text), lower(?))>0 '
        'OR instr(lower(cards.tags), lower(?))>0 '
        'OR instr(lower(cards.chapter), lower(?))>0)',
      );
      args.addAll([trimmed, trimmed, trimmed]);
    }

    return (buf.toString(), args, false);
  }

  /// 3 个及以上字符的查询走 SQLite FTS5 trigram 索引过滤候选行，避免万卡全表扫描。
  String? _ftsTrigramQuery(String raw) {
    if (!db.fts5Ready) return null;
    final trimmed = raw.trim();
    if (trimmed.runes.length < 3) return null;
    // 对非 ASCII 大小写敏感字符（如重音拉丁字母），退回 lower()+instr 保持一致性。
    for (final rune in trimmed.runes) {
      if (rune > 0x7F &&
          (rune < 0x3400 || rune > 0x9FFF) &&
          (rune < 0x3000 || rune > 0x30FF) &&
          (rune < 0xFF00 || rune > 0xFFEF)) {
        return null;
      }
    }
    final escaped = trimmed.replaceAll('"', '""');
    return '"$escaped"';
  }

  /// 牌组卡片列表、计数和全选共用同一套筛选条件（支持嵌套子牌组聚合、层级标签前缀与多色旗标）。
  (String, List<Object>) _cardFilter({
    required String deckId,
    Iterable<String>? deckIds,
    String search = '',
    String? chapter,
    String? plan,
    String? tag,
    String? focus,
    int? flag,
  }) {
    final ids = (deckIds == null || deckIds.isEmpty)
        ? <String>[deckId]
        : deckIds.toList();
    String sql;
    final args = <Object>[];
    if (ids.length == 1) {
      sql =
          ' FROM cards JOIN card_index ci ON ci.rid=cards.rowid '
          'JOIN card_decks ON card_decks.card_id=cards.id WHERE card_decks.deck_id=?';
      args.add(ids.first);
    } else {
      final ph = List.filled(ids.length, '?').join(',');
      sql =
          ' FROM cards JOIN card_index ci ON ci.rid=cards.rowid '
          'WHERE EXISTS (SELECT 1 FROM card_decks WHERE card_decks.card_id=cards.id AND card_decks.deck_id IN ($ph))';
      args.addAll(ids);
    }
    final query = search.trim();
    if (query.isNotEmpty) {
      final fts = _ftsTrigramQuery(query);
      if (fts != null) {
        sql += ' AND cards.rowid IN (SELECT rowid FROM cards_fts WHERE cards_fts MATCH ?)';
        args.add(fts);
      }
      sql += ' AND (instr(lower(cards.search_text),lower(?))>0 OR instr(lower(cards.tags),lower(?))>0)';
      args.addAll([query, query]);
    }
    if (chapter != null) {
      sql += ' AND cards.chapter=?';
      args.add(chapter);
    }
    if (plan != null) {
      sql += ' AND ci.plan=?';
      args.add(plan);
    }
    if (tag != null) {
      final normTag = normalizeTagPath(tag);
      sql +=
          " AND EXISTS (SELECT 1 FROM json_each(cards.tags) "
          "WHERE lower(replace(value,'::','/'))=lower(?) "
          r"OR lower(replace(value,'::','/')) LIKE lower(?) ESCAPE '\')";
      args.addAll([normTag, '${_escapeLike(normTag)}/%']);
    }
    if (flag != null && flag > 0) {
      sql += ' AND ci.flag=?';
      args.add(flag);
    }
    if (focus == 'favorite') {
      sql += ' AND ci.favorite=1';
    } else if (focus == 'difficult') {
      // The most recent formal answer defines a difficult card; practice never
      // replaces that evidence or changes its next scheduled review.
      sql += " AND (SELECT grade FROM review_index WHERE card_id=cards.id AND kind='formal' ORDER BY reviewed_at DESC,rid DESC LIMIT 1) IN (2,3)";
    } else if (focus == 'leech') {
      sql += ' AND ci.is_leech=1';
    }
    return (sql, args);
  }

  Future<List<StudyCard>> cards({
    required String deckId,
    String search = '',
    String? chapter,
    String? plan,
    String? tag,
    String? focus,
    int? flag,
    bool randomOrder = false,
    CardSort sort = CardSort.original,
    int offset = 0,
    int limit = 60,
  }) async {
    final scopeDeckIds = await _store.descendantDeckIds(deckId);
    final parsedQuery = parseSearchQuery(search);
    if (parsedQuery.hasStructuredFilters) {
      final now = DateTime.now();
      final dayEndAt = studyDayEnd(now);
      final allDecks = await decks();
      final decksById = {for (final d in allDecks) d.id: d};
      final (filter, baseArgs) = _cardFilter(
        deckId: deckId,
        deckIds: scopeDeckIds,
        chapter: chapter,
        plan: plan,
        tag: tag,
        focus: focus,
        flag: flag,
      );
      final (structSql, structArgs, needsMemoryCheck) = _structuredSearchWhere(
        parsedQuery,
        allDecks: allDecks,
        now: now,
        studyDayEndAt: dayEndAt,
      );
      final order = randomOrder
          ? 'random()'
          : sort != CardSort.original
          ? _cardSortOrder(sort)
          : 'cards.rowid';
      if (!needsMemoryCheck) {
        final rows = await db.rows(
          'SELECT cards.payload$filter$structSql ORDER BY $order LIMIT ? OFFSET ?',
          [...baseArgs, ...structArgs, limit, offset],
        );
        return [
          for (final r in rows) StudyCard.fromJson(decodeObject(r['payload'])),
        ];
      }
      final rows = await db.rows(
        'SELECT cards.payload, cards.search_text$filter$structSql ORDER BY $order',
        [...baseArgs, ...structArgs],
      );
      final matched = <StudyCard>[];
      var skipped = 0;
      for (final r in rows) {
        final c = StudyCard.fromJson(decodeObject(r['payload']));
        if (matchesStructuredCard(
          c,
          parsedQuery,
          decksById: decksById,
          now: now,
          studyDayEndAt: dayEndAt,
          searchText: r['search_text'] as String?,
        )) {
          if (skipped < offset) {
            skipped++;
            continue;
          }
          matched.add(c);
          if (matched.length >= limit) break;
        }
      }
      return matched;
    }
    // 单牌组无额外条件按难度/创建时间/最近出错排序时，无论是否存在跨牌组共享入卡，
    // 均采用「主归属索引早停 LIMIT (offset+limit) UNION ALL 少量共享入卡」的双向归并 Top-K，
    // 彻底消除全牌组扫描与 TEMP B-TREE，并仅对最终分页结果回表一次取 payload。
    if (!randomOrder &&
        scopeDeckIds.length == 1 &&
        search.trim().isEmpty &&
        chapter == null &&
        plan == null &&
        tag == null &&
        focus == null &&
        flag == null &&
        (sort == CardSort.difficulty ||
            sort == CardSort.created ||
            sort == CardSort.mistake)) {
      final sortCol = switch (sort) {
        CardSort.difficulty => 'difficulty',
        CardSort.created => 'created_jd',
        CardSort.mistake => 'last_mistake',
        _ => 'rid',
      };
      final topK = offset + limit;
      final rows = await db.rows(
        'SELECT c.payload FROM ('
        '  SELECT rid, sort_val FROM ('
        '    SELECT rid, $sortCol AS sort_val FROM card_index '
        '    WHERE deck_id=? ORDER BY $sortCol DESC, rid LIMIT ?'
        '  ) '
        '  UNION ALL '
        '  SELECT ci.rid, ci.$sortCol AS sort_val '
        '  FROM card_shared_decks s '
        '  CROSS JOIN card_index ci ON ci.id=s.card_id '
        '  WHERE s.deck_id=? '
        '  ORDER BY sort_val DESC, rid LIMIT ? OFFSET ?'
        ') top CROSS JOIN cards c ON c.rowid=top.rid',
        [deckId, topK, deckId, limit, offset],
      );
      return [
        for (final r in rows) StudyCard.fromJson(decodeObject(r['payload'])),
      ];
    }
    final (filter, args) = _cardFilter(
      deckId: deckId,
      deckIds: scopeDeckIds,
      search: search,
      chapter: chapter,
      plan: plan,
      tag: tag,
      focus: focus,
      flag: flag,
    );
    final query = search.trim();
    // 搜索单词时，以关键词开头的卡片排在前面，其余保持原有顺序。
    final order = randomOrder
        ? 'random()'
        : sort != CardSort.original
        ? _cardSortOrder(sort)
        : query.isEmpty
        ? 'cards.rowid'
        : 'instr(lower(search_text),lower(?))<>1,cards.rowid';
    final sql = 'SELECT cards.payload$filter ORDER BY $order LIMIT ? OFFSET ?';
    return (await db.rows(sql, [
      ...args,
      if (!randomOrder && sort == CardSort.original && query.isNotEmpty) query,
      limit,
      offset,
    ])).map((r) => StudyCard.fromJson(decodeObject(r['payload']))).toList();
  }

  Future<int> cardCount({
    required String deckId,
    String search = '',
    String? chapter,
    String? plan,
    String? tag,
    String? focus,
    int? flag,
  }) async {
    final scopeDeckIds = await _store.descendantDeckIds(deckId);
    if (scopeDeckIds.length == 1 &&
        search.trim().isEmpty &&
        chapter == null &&
        plan == null &&
        tag == null &&
        focus == null &&
        flag == null &&
        _countsByDeckCache != null) {
      return (await _countsByDeckCache!).byDeck[deckId]?['total'] ?? 0;
    }
    final parsedQuery = parseSearchQuery(search);
    if (parsedQuery.hasStructuredFilters) {
      final now = DateTime.now();
      final dayEndAt = studyDayEnd(now);
      final allDecks = await decks();
      final decksById = {for (final d in allDecks) d.id: d};
      final (filter, baseArgs) = _cardFilter(
        deckId: deckId,
        deckIds: scopeDeckIds,
        chapter: chapter,
        plan: plan,
        tag: tag,
        focus: focus,
        flag: flag,
      );
      final (structSql, structArgs, needsMemoryCheck) = _structuredSearchWhere(
        parsedQuery,
        allDecks: allDecks,
        now: now,
        studyDayEndAt: dayEndAt,
      );
      if (!needsMemoryCheck) {
        final rows = await db.rows('SELECT COUNT(*) AS n$filter$structSql', [
          ...baseArgs,
          ...structArgs,
        ]);
        return rows.first['n'] as int;
      }
      final rows = await db.rows(
        'SELECT cards.payload, cards.search_text$filter$structSql',
        [...baseArgs, ...structArgs],
      );
      var count = 0;
      for (final r in rows) {
        final c = StudyCard.fromJson(decodeObject(r['payload']));
        if (matchesStructuredCard(
          c,
          parsedQuery,
          decksById: decksById,
          now: now,
          studyDayEndAt: dayEndAt,
          searchText: r['search_text'] as String?,
        )) {
          count++;
        }
      }
      return count;
    }
    final (filter, args) = _cardFilter(
      deckId: deckId,
      deckIds: scopeDeckIds,
      search: search,
      chapter: chapter,
      plan: plan,
      tag: tag,
      focus: focus,
      flag: flag,
    );
    final rows = await db.rows('SELECT COUNT(*) AS n$filter', args);
    return rows.first['n'] as int;
  }

  /// 只取编号，全选上万张卡时不必解析每张卡的内容。
  Future<List<String>> cardIds({
    required String deckId,
    String search = '',
    String? chapter,
    String? plan,
    String? tag,
    String? focus,
    int? flag,
  }) async {
    final scopeDeckIds = await _store.descendantDeckIds(deckId);
    final parsedQuery = parseSearchQuery(search);
    if (parsedQuery.hasStructuredFilters) {
      final now = DateTime.now();
      final dayEndAt = studyDayEnd(now);
      final allDecks = await decks();
      final decksById = {for (final d in allDecks) d.id: d};
      final (filter, baseArgs) = _cardFilter(
        deckId: deckId,
        deckIds: scopeDeckIds,
        chapter: chapter,
        plan: plan,
        tag: tag,
        focus: focus,
        flag: flag,
      );
      final (structSql, structArgs, needsMemoryCheck) = _structuredSearchWhere(
        parsedQuery,
        allDecks: allDecks,
        now: now,
        studyDayEndAt: dayEndAt,
      );
      if (!needsMemoryCheck) {
        final rows = await db.rows(
          'SELECT cards.id AS id$filter$structSql ORDER BY cards.rowid',
          [...baseArgs, ...structArgs],
        );
        return [for (final r in rows) r['id'] as String];
      }
      final rows = await db.rows(
        'SELECT cards.payload, cards.search_text$filter$structSql ORDER BY cards.rowid',
        [...baseArgs, ...structArgs],
      );
      final ids = <String>[];
      for (final r in rows) {
        final c = StudyCard.fromJson(decodeObject(r['payload']));
        if (matchesStructuredCard(
          c,
          parsedQuery,
          decksById: decksById,
          now: now,
          studyDayEndAt: dayEndAt,
          searchText: r['search_text'] as String?,
        )) {
          ids.add(c.id);
        }
      }
      return ids;
    }
    final (filter, args) = _cardFilter(
      deckId: deckId,
      deckIds: scopeDeckIds,
      search: search,
      chapter: chapter,
      plan: plan,
      tag: tag,
      focus: focus,
      flag: flag,
    );
    final rows = await db.rows(
      'SELECT cards.id AS id$filter ORDER BY cards.rowid',
      args,
    );
    return [for (final r in rows) r['id'] as String];
  }

  Future<List<CardSearchHit>> searchCards(
    String search, {
    String? group,
    int limit = 60,
  }) async {
    final query = search.trim();
    if (query.isEmpty || limit == 0) return const [];
    final parsed = parseSearchQuery(query);
    final now = DateTime.now();
    final dayEnd = studyDayEnd(now);
    final allDecks = parsed.hasStructuredFilters
        ? await decks()
        : const <DeckData>[];
    final fts = parsed.hasStructuredFilters ? null : _ftsTrigramQuery(query);
    final (filter, args, needsCheck) = parsed.hasStructuredFilters
        ? _structuredSearchWhere(
            parsed,
            allDecks: allDecks,
            now: now,
            studyDayEndAt: dayEnd,
          )
        : (
            ' AND (instr(lower(cards.search_text),lower(?))>0 '
                'OR instr(lower(cards.tags),lower(?))>0)',
            <Object>[query, query],
            false,
          );
    // 按卡片顺序读取，命中后才汇总所属牌组。让 FTS 直接按 rowid
    // 输出匹配行，避免先收集全部命中 ID，再对全表分组和排序。
    final source = fts == null
        ? 'cards JOIN card_index ci ON ci.rid=cards.rowid'
        : 'cards_fts CROSS JOIN cards ON cards.rowid=cards_fts.rowid '
              'JOIN card_index ci ON ci.rid=cards.rowid';
    final order = fts == null ? 'cards.rowid' : 'cards_fts.rowid';
    final groupFilter = group == null
        ? ''
        : r" AND json_extract(d.payload,'$.group')=?";
    final sql =
        """
      SELECT cards.rowid AS rid, cards.payload,
        ${needsCheck ? 'cards.search_text,' : ''}
        (SELECT json_group_array(json_extract(d.payload, '\$.name'))
         FROM card_decks cd CROSS JOIN decks d ON d.id=cd.deck_id
         WHERE cd.card_id=cards.id $groupFilter) AS deck_names
      FROM $source
      WHERE ${fts == null ? '1=1' : 'cards_fts MATCH ?'} $filter
        AND deck_names != '[]'
    """;
    final params = <Object>[?group, ?fts, ...args];
    final decksById = {for (final d in allDecks) d.id: d};

    Future<List<CardSearchHit>> readHits() async {
      final hits = <CardSearchHit>[];
      // 日期、难度等须在 Dart 里复核。用游标续读，避免仅显示一页却传回整库。
      var batchSize = needsCheck && limit > 0 ? math.min(256, limit) : limit;
      int? after;
      while (true) {
        final rows = await db.rows(
          '$sql ${after == null ? '' : 'AND cards.rowid>?'} ORDER BY $order LIMIT ?',
          [...params, ?after, batchSize],
        );
        for (final row in rows) {
          final card = StudyCard.fromJson(decodeObject(row['payload']));
          if (needsCheck &&
              !matchesStructuredCard(
                card,
                parsed,
                decksById: decksById,
                now: now,
                studyDayEndAt: dayEnd,
                searchText: row['search_text'] as String?,
              )) {
            continue;
          }
          hits.add((
            card: card,
            deckNames: (jsonDecode(row['deck_names'] as String) as List)
                .cast<String>(),
          ));
          if (hits.length == limit) return hits;
        }
        if (!needsCheck || batchSize < 0 || rows.length < batchSize) {
          return hits;
        }
        after = rows.last['rid'] as int;
        batchSize = 256;
      }
    }

    return needsCheck ? db.transaction(readHits) : readHits();
  }

  Future<void> setFavorite(String id, bool favorite) async {
    await db.transaction(() async {
      final current = await card(id);
      if (current == null) return;
      await db.customStatement('UPDATE cards SET payload=? WHERE id=?', [
        jsonEncode(
          current.withValues({
            'favorite': favorite,
            'updatedAt': _nextUpdatedAt(current.effectiveUpdatedAt)
                .toIso8601String(),
          }).toJson(),
        ),
        id,
      ]);
    });
    changed();
  }

  Future<List<String>> tags(String deckId) {
    final cached = _tagsCache[deckId];
    if (cached != null) return cached;
    late final Future<List<String>> pending;
    pending = _readTags(deckId).then(
      (value) {
        if (identical(_tagsCache[deckId], pending)) {
          _resolvedTagsCache[deckId] = value;
        }
        return value;
      },
      onError: (Object error, StackTrace stack) {
        if (identical(_tagsCache[deckId], pending)) {
          _tagsCache.remove(deckId);
          _resolvedTagsCache.remove(deckId);
        }
        Error.throwWithStackTrace(error, stack);
      },
    );
    _tagsCache[deckId] = pending;
    return pending;
  }

  Future<List<String>> _readTags(String deckId) async {
    final scope = await _store.descendantDeckIds(deckId);
    // 先合并完全相同的标签列表，再展开 JSON。批量导入的同一章节通常
    // 共享一套标签，不必重复解析和排序每张卡上的标签。
    final rows = await db.rows(
      """
      WITH scope AS (SELECT value FROM json_each(?)), tag_sets AS (
        SELECT tags FROM cards WHERE deck_id IN (SELECT value FROM scope)
        UNION
        SELECT c.tags FROM card_shared_decks s CROSS JOIN cards c ON c.id=s.card_id
          WHERE s.deck_id IN (SELECT value FROM scope)
      )
      SELECT DISTINCT value FROM tag_sets, json_each(tag_sets.tags) ORDER BY value
    """,
      [jsonEncode(scope.toList())],
    );
    return [for (final row in rows) row['value'] as String];
  }

  // 只更新实际修改的字段。分批取版本时间，避免把整库的正文和记忆
  // 状态传回 UI 线程再反序列化，时间回拨时仍按单卡的最新版本递增。
  Future<int> _patchCardMetadata(
    List<String> ids, {
    required String assignment,
    required List<Object> params,
    int? skipFlag,
  }) async {
    const pageSize = 512;
    final now = DateTime.now();
    final nowIso = now.toIso8601String();
    final filter = skipFlag == null
        ? ''
        : r" AND COALESCE(json_extract(payload,'$.flag'),0)<>?";
    var count = 0;
    for (var offset = 0; offset < ids.length; offset += pageSize) {
      final batchIds = ids.sublist(
        offset,
        math.min(ids.length, offset + pageSize),
      );
      final rows = await db.rows(
        r"SELECT rowid rid, json_extract(payload,'$.createdAt') createdAt, "
        r"json_extract(payload,'$.updatedAt') updatedAt, "
        r"json_extract(payload,'$.lastReview') lastReview "
        'FROM cards WHERE id IN (SELECT value FROM json_each(?))$filter',
        [jsonEncode(batchIds), ?skipFlag],
      );
      if (rows.isEmpty) continue;
      await db.batch((batch) {
        final currentIds = <int>[];
        for (final row in rows) {
          DateTime? latest;
          for (final field in const ['createdAt', 'updatedAt', 'lastReview']) {
            final raw = row[field] as String?;
            if (raw == null) continue;
            final value = DateTime.parse(raw);
            if (latest == null || value.isAfter(latest)) latest = value;
          }
          final updated = _nextUpdatedAt(latest, now);
          if (updated == now) {
            currentIds.add(row['rid'] as int);
          } else {
            batch.customStatement(
              'UPDATE cards SET $assignment WHERE rowid=?',
              [...params, updated.toIso8601String(), row['rid']],
            );
          }
        }
        if (currentIds.isNotEmpty) {
          batch.customStatement(
            'UPDATE cards SET $assignment WHERE rowid IN (SELECT value FROM json_each(?))',
            [...params, nowIso, jsonEncode(currentIds)],
          );
        }
      });
      count += rows.length;
    }
    return count;
  }

  Future<void> bulkUpdate(
    Iterable<String> ids,
    Map<String, dynamic> values,
  ) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    DiagnosticLog.instance.event(
      '批量操作',
      '开始：count=${list.length} fields=${values.keys.join(',')} plan=${values['plan'] ?? '-'}',
    );
    final touchesSource = values.containsKey('source');
    final touchesTags = values.containsKey('tags');
    await db.transaction(() async {
      if (values.length == 1 && values['plan'] is String) {
        final plan = values['plan'] as String;
        final enroll = plan == 'active';
        final at = DateTime.now();
        final count = await _patchCardMetadata(
          list.toSet().toList(),
          assignment: enroll
              ? r"plan=?, enrolled_at=CASE WHEN json_extract(payload,'$.enrolledAt') IS NULL "
                    r"THEN ? ELSE enrolled_at END, payload=json_set(payload,'$.plan',?,"
                    r"'$.enrolledAt',COALESCE(json_extract(payload,'$.enrolledAt'),?),'$.updatedAt',?)"
              : r"plan=?, payload=json_set(payload,'$.plan',?,'$.updatedAt',?)",
          params: [
            plan,
            if (enroll) at.millisecondsSinceEpoch,
            plan,
            if (enroll) at.toIso8601String(),
          ],
        );
        if (count != 0) await clearSetting('undo');
        return;
      }
      final rows = await db.rows(
        'SELECT payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
        [jsonEncode(list)],
      );
      if (rows.isEmpty) return;
      final nowIso = DateTime.now().toIso8601String();
      if (touchesSource) {
        for (final row in rows) {
          final c = StudyCard.fromJson(decodeObject(row['payload']));
          final update = {
            ...values,
            'updatedAt': _nextUpdatedAt(c.effectiveUpdatedAt).toIso8601String(),
          };
          if (values['plan'] == 'active' && c.enrolledAt == null) {
            update['enrolledAt'] = nowIso;
          }
          await putCard(c.withValues(update), announce: false);
        }
      } else {
        final updates = <StudyCard>[];
        for (final row in rows) {
          final c = StudyCard.fromJson(decodeObject(row['payload']));
          final update = {
            ...values,
            'updatedAt': _nextUpdatedAt(c.effectiveUpdatedAt).toIso8601String(),
          };
          if (values['plan'] == 'active' && c.enrolledAt == null) {
            update['enrolledAt'] = nowIso;
          }
          updates.add(c.withValues(update));
        }
        await _updateCardsMetadataBatch(updates, includeTags: touchesTags);
      }
      // A content/plan change invalidates the single-step undo snapshot.
      await clearSetting('undo');
    });
    changed();
  }

  /// 从当前牌组（含子牌组视图）移至目标牌组；其他显式共享关联仍保留，卡片与历史不复制。
  Future<void> moveCards(
    Iterable<String> ids, {
    required String fromDeckId,
    required String toDeckId,
  }) async {
    final list = ids.toList();
    if (fromDeckId == toDeckId || list.isEmpty) return;
    await db.transaction(() async {
      final allDecks = await _readDecks();
      final sources = {for (final d in allDecks) d.id: d};
      final target = sources[toDeckId];
      if (target == null) return;
      // 计算源牌组及其全部后代子牌组，避免在父牌组视图移出子牌组卡时残留旧归属造成共享双计数。
      final removeScope = <String>{fromDeckId};
      var expanded = true;
      while (expanded) {
        expanded = false;
        for (final d in allDecks) {
          if (d.parentDeckId != null &&
              removeScope.contains(d.parentDeckId) &&
              removeScope.add(d.id)) {
            expanded = true;
          }
        }
      }
      removeScope.remove(toDeckId);
      final rows = await db.rows(
        'SELECT payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
        [jsonEncode(list)],
      );
      if (rows.isEmpty) return;
      final updated = <StudyCard>[];
      final needRefresh = <StudyCard>[];
      for (final row in rows) {
        final c = StudyCard.fromJson(decodeObject(row['payload']));
        final oldPrimary = sources[c.deckId];
        // 当卡片主归属属于源牌组范围（含其子牌组，不含目标牌组本身）或原主牌组已不存在时迁移主 deckId 并清空章节；
        // 对仅共享引用到源范围的外部卡片，保留其原主牌组与章节归属。
        final ownsPrimary =
            (c.deckId != toDeckId && removeScope.contains(c.deckId)) ||
            oldPrimary == null;
        final next = c.copyWith(
          deckId: ownsPrimary ? toDeckId : c.deckId,
          chapter: ownsPrimary ? '' : c.chapter,
          updatedAt: _nextUpdatedAt(c.effectiveUpdatedAt),
        );
        updated.add(next);
        if (ownsPrimary &&
            oldPrimary != null &&
            (c.state != null || c.firstLearned != null) &&
            _differentModel(oldPrimary, target)) {
          needRefresh.add(c);
        }
      }
      await _updateCardsMetadataBatch(updated);
      final scopeList = removeScope.toList();
      final encodedScope = jsonEncode(scopeList);
      await db.batch((batch) {
        for (final c in updated) {
          batch.customStatement(
            'INSERT OR IGNORE INTO card_decks VALUES (?,?)',
            [c.id, toDeckId],
          );
          if (scopeList.length == 1) {
            batch.customStatement(
              'DELETE FROM card_decks WHERE card_id=? AND deck_id=?',
              [c.id, scopeList.first],
            );
          } else if (scopeList.isNotEmpty) {
            batch.customStatement(
              'DELETE FROM card_decks WHERE card_id=? AND deck_id IN (SELECT value FROM json_each(?))',
              [c.id, encodedScope],
            );
          }
        }
      });
      if (needRefresh.isNotEmpty) {
        await _refreshMemoriesInTx(needRefresh, target);
      }
      await clearSetting('undo');
    });
    changed();
  }

  /// Cards among [ids] that are not in the study plan.
  Future<List<String>> outsidePlan(Iterable<String> ids) async => [
    for (final r in await db.rows(
      "SELECT id FROM cards WHERE plan!='active' AND id IN (SELECT value FROM json_each(?)) ORDER BY rowid",
      [jsonEncode(ids.toList())],
    ))
      r['id'] as String,
  ];

  /// Cards among [ids] outside the plan whose review fell due meanwhile.
  Future<List<String>> overdueOutsidePlan(
    Iterable<String> ids, {
    DateTime? at,
  }) async => [
    for (final r in await db.rows(
      "SELECT id FROM cards WHERE plan!='active' AND due_at<? AND id IN (SELECT value FROM json_each(?)) ORDER BY due_at,rowid",
      [
        studyDayEnd(at ?? DateTime.now()).millisecondsSinceEpoch,
        jsonEncode(ids.toList()),
      ],
    ))
      r['id'] as String,
  ];

  /// Adds [ids] to the plan. With [spreadDays] > 1, cards that fell due while
  /// paused or removed are spread over that many days, earliest due first,
  /// instead of all landing today. Intervals still use the last formal review,
  /// so only the queue timing changes.
  Future<void> enroll(
    Iterable<String> ids, {
    int spreadDays = 0,
    DateTime? at,
  }) async {
    final now = at ?? DateTime.now();
    final overdue = spreadDays > 1
        ? await overdueOutsidePlan(ids, at: now)
        : const <String>[];
    final start = studyDayStart(now);
    final dueAt = {
      for (var i = 0; i < overdue.length; i++)
        overdue[i]: DateTime(
          start.year,
          start.month,
          start.day + i * spreadDays ~/ overdue.length,
          start.hour,
        ),
    };
    if (dueAt.isEmpty) return bulkUpdate(ids, {'plan': 'active'});
    DiagnosticLog.instance.event(
      '批量操作',
      '加入计划：count=${ids.length} spread=${dueAt.length}/$spreadDays',
    );
    final list = ids.toList();
    if (list.isEmpty) return;
    await db.transaction(() async {
      final rows = await db.rows(
        'SELECT payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
        [jsonEncode(list)],
      );
      final updates = <StudyCard>[];
      for (final row in rows) {
        final c = StudyCard.fromJson(decodeObject(row['payload']));
        updates.add(
          c.withValues({
            'plan': 'active',
            if (c.enrolledAt == null) 'enrolledAt': now.toIso8601String(),
            if (dueAt[c.id] != null) 'dueAt': dueAt[c.id]!.toIso8601String(),
            'updatedAt': _nextUpdatedAt(c.effectiveUpdatedAt).toIso8601String(),
          }),
        );
      }
      await _updateCardsMetadataBatch(updates);
      await clearSetting('undo');
    });
    changed();
  }

  Future<void> deleteCards(Iterable<String> ids, {bool announce = true}) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return;
    await db.transaction(() async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final encoded = jsonEncode(list);
      // 同步读出将被删卡片的最大时间戳与媒体引用标记，保证删除墓碑严格大于实体更新时间，防时钟回拨复活。
      final existingRows = await db.rows(
        'SELECT id, source, payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
        [encoded],
      );
      var hasMediaRef = false;
      final tombstoneMsById = <String, int>{};
      for (final row in existingRows) {
        final src = row['source'] as String? ?? '';
        if (!hasMediaRef && mayContainMediaRef(src)) hasMediaRef = true;
        final card = StudyCard.fromJson(decodeObject(row['payload']));
        final entityMs = card.effectiveUpdatedAt.millisecondsSinceEpoch;
        tombstoneMsById[card.id] = math.max(nowMs, entityMs + 1);
      }
      await db.customStatement(
        'DELETE FROM cards WHERE id IN (SELECT value FROM json_each(?))',
        [encoded],
      );
      await db.customStatement(
        'DELETE FROM card_decks WHERE card_id IN (SELECT value FROM json_each(?))',
        [encoded],
      );
      await db.customStatement(
        'DELETE FROM reviews WHERE card_id IN (SELECT value FROM json_each(?))',
        [encoded],
      );
      await db.customStatement(
        'DELETE FROM practice_activity WHERE card_id IN (SELECT value FROM json_each(?))',
        [encoded],
      );
      await db.batch((batch) {
        for (final id in list) {
          batch.customStatement(
            'INSERT OR REPLACE INTO deleted_entities(entity_type,entity_id,deleted_at) VALUES (?,?,?)',
            ['card', id, tombstoneMsById[id] ?? nowMs],
          );
        }
      });
      await clearSetting('undo');
      if (hasMediaRef) await _pruneOrphanMediaInTx();
    });
    _countsByDeckCache = null;
    _resolvedCountsByDeck = null;
    _totalCountsCache = null;
    _tagsCache.clear();
    _resolvedTagsCache.clear();
    if (announce) changed();
  }

  Future<void> reorderDecks(List<String> ids) async {
    final current = await decks();
    final byId = {for (final d in current) d.id: d};
    final ranked = <String, int>{};
    var next = 0;
    for (final id in ids) {
      if (byId.containsKey(id) && !ranked.containsKey(id)) {
        ranked[id] = next++;
      }
    }
    for (final deck in current) {
      ranked.putIfAbsent(deck.id, () => next++);
    }
    final changedDecks = <DeckData>[];
    final now = DateTime.now();
    for (final deck in current) {
      final order = ranked[deck.id]!;
      if (deck.sortOrder == order) continue;
      changedDecks.add(
        deck.copyWith(
          sortOrder: order,
          updatedAt: _nextUpdatedAt(deck.effectiveUpdatedAt, now),
        ),
      );
    }
    if (changedDecks.isEmpty) return;
    await db.transaction(() async {
      await db.batch((batch) {
        for (final deck in changedDecks) {
          batch.customStatement('INSERT OR REPLACE INTO decks VALUES (?,?)', [
            deck.id,
            jsonEncode(deck.toJson()),
          ]);
        }
      });
    });
    _decksCache = null;
    _resolvedDecksById = null;
    changed();
  }

  Future<void> deleteDeck(String id) async {
    await db.transaction(() async {
      final now = DateTime.now();
      final nowMs = now.millisecondsSinceEpoch;
      final previous = await deck(id);
      final exclusiveIds = (await db.rows(
        'SELECT card_id FROM card_decks WHERE deck_id=? AND card_id NOT IN (SELECT card_id FROM card_decks WHERE deck_id!=?)',
        [id, id],
      )).map((r) => r['card_id'] as String).toList();
      var hasMediaRef = false;
      final cardTombstones = <String, int>{};
      if (exclusiveIds.isNotEmpty) {
        final encodedExclusive = jsonEncode(exclusiveIds);
        final exRows = await db.rows(
          'SELECT id, source, payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
          [encodedExclusive],
        );
        for (final row in exRows) {
          final src = row['source'] as String? ?? '';
          if (!hasMediaRef && mayContainMediaRef(src)) hasMediaRef = true;
          final c = StudyCard.fromJson(decodeObject(row['payload']));
          cardTombstones[c.id] = math.max(
            nowMs,
            c.effectiveUpdatedAt.millisecondsSinceEpoch + 1,
          );
        }
        await db.customStatement(
          'DELETE FROM reviews WHERE card_id IN (SELECT value FROM json_each(?))',
          [encodedExclusive],
        );
        await db.customStatement(
          'DELETE FROM practice_activity WHERE card_id IN (SELECT value FROM json_each(?))',
          [encodedExclusive],
        );
        await db.customStatement(
          'DELETE FROM cards WHERE id IN (SELECT value FROM json_each(?))',
          [encodedExclusive],
        );
      }
      await db.customStatement('DELETE FROM card_decks WHERE deck_id=?', [id]);
      final survivors = await db.rows(
        r"SELECT id FROM cards WHERE deck_id=? AND (first_learned IS NOT NULL OR json_extract(payload,'$.state') IS NOT NULL)",
        [id],
      );
      await db.customStatement('DELETE FROM decks WHERE id=?', [id]);
      // 清除子牌组对已删父牌组的悬空引用，并递增 updatedAt 以便同步传播。
      for (final child in await _readDecks()) {
        if (child.parentDeckId != id) continue;
        final detached = child.copyWith(
          parentDeckId: null,
          updatedAt: _nextUpdatedAt(child.updatedAt, now),
        );
        await db.customStatement('INSERT OR REPLACE INTO decks VALUES (?,?)', [
          detached.id,
          jsonEncode(detached.toJson()),
        ]);
      }
      _decksCache = null;
      _resolvedDecksById = null;
      final deckTombstoneAt = previous == null
          ? now
          : DateTime.fromMillisecondsSinceEpoch(
              math.max(
                nowMs,
                previous.effectiveUpdatedAt.millisecondsSinceEpoch + 1,
              ),
            );
      await _recordDeletion('deck', id, deckTombstoneAt);
      if (exclusiveIds.isNotEmpty) {
        await db.batch((batch) {
          for (final cardId in exclusiveIds) {
            batch.customStatement(
              'INSERT OR REPLACE INTO deleted_entities(entity_type,entity_id,deleted_at) VALUES (?,?,?)',
              ['card', cardId, cardTombstones[cardId] ?? nowMs],
            );
          }
        });
      }
      // 存活的共享卡若主牌组恰为刚删掉的牌组，将其主 deck_id 迁至仍在的另一牌组。
      await db.customStatement(
        r"""
        UPDATE cards
        SET deck_id = (
          SELECT cd.deck_id FROM card_decks cd
          JOIN decks d ON d.id = cd.deck_id
          WHERE cd.card_id = cards.id
          ORDER BY cd.rowid LIMIT 1
        ),
        payload = json_set(
          payload,
          '$.deckId',
          (
            SELECT cd.deck_id FROM card_decks cd
            JOIN decks d ON d.id = cd.deck_id
            WHERE cd.card_id = cards.id
            ORDER BY cd.rowid LIMIT 1
          ),
          '$.updatedAt',
          ?
        )
        WHERE deck_id = ?
          AND EXISTS (
            SELECT 1 FROM card_decks cd
            JOIN decks d ON d.id = cd.deck_id
            WHERE cd.card_id = cards.id
          )
        """,
        [now.toIso8601String(), id],
      );
      // 兜底清理任何已无有效牌组归属的孤儿卡片（例如历史缺失 card_decks 关联的残留行）。
      final orphanRows = await db.rows(
        'SELECT id, source, payload FROM cards WHERE deck_id=?',
        [id],
      );
      if (orphanRows.isNotEmpty) {
        final orphanIds = [for (final r in orphanRows) r['id'] as String];
        final encodedOrphans = jsonEncode(orphanIds);
        for (final r in orphanRows) {
          if (!hasMediaRef &&
              mayContainMediaRef(r['source'] as String? ?? '')) {
            hasMediaRef = true;
          }
        }
        await db.customStatement(
          'DELETE FROM reviews WHERE card_id IN (SELECT value FROM json_each(?))',
          [encodedOrphans],
        );
        await db.customStatement(
          'DELETE FROM practice_activity WHERE card_id IN (SELECT value FROM json_each(?))',
          [encodedOrphans],
        );
        await db.customStatement(
          'DELETE FROM cards WHERE id IN (SELECT value FROM json_each(?))',
          [encodedOrphans],
        );
        await db.batch((batch) {
          for (final r in orphanRows) {
            final c = StudyCard.fromJson(decodeObject(r['payload']));
            batch.customStatement(
              'INSERT OR REPLACE INTO deleted_entities(entity_type,entity_id,deleted_at) VALUES (?,?,?)',
              [
                'card',
                c.id,
                math.max(
                  nowMs,
                  c.effectiveUpdatedAt.millisecondsSinceEpoch + 1,
                ),
              ],
            );
          }
        });
      }
      if (previous != null && survivors.isNotEmpty) {
        final targets = {for (final d in await _readDecks()) d.id: d};
        final survivorRows = await db.rows(
          'SELECT payload FROM cards WHERE id IN (SELECT value FROM json_each(?))',
          [
            jsonEncode([for (final row in survivors) row['id'] as String]),
          ],
        );
        final byTargetDeck = <String, List<StudyCard>>{};
        for (final row in survivorRows) {
          final c = StudyCard.fromJson(decodeObject(row['payload']));
          final target = targets[c.deckId];
          if (target != null && _differentModel(previous, target)) {
            byTargetDeck.putIfAbsent(target.id, () => []).add(c);
          }
        }
        for (final entry in byTargetDeck.entries) {
          await _refreshMemoriesInTx(entry.value, targets[entry.key]!);
        }
      }
      await clearSetting('examPlan:$id');
      await clearSetting('cardUpdateUndo:$id');
      await clearSetting('cardSort:$id');
      await clearSetting('draft:$id');
      final rawPractice = await setting('practiceSession');
      if (rawPractice != null) {
        try {
          final parsed = decodeObject(rawPractice);
          if (parsed['deckId'] == id) {
            await clearSetting('practiceSession');
          }
        } catch (_) {
          // 损坏的练习会话不影响删牌组
        }
      }
      await clearSetting('undo');
      if (hasMediaRef) await _pruneOrphanMediaInTx();
    });
    changed();
  }

  /// 复制单张卡片（保留正文、章节、标签与主牌组，作为未加入计划的新卡）。
  Future<StudyCard?> duplicateCard(String cardId) async {
    final original = await card(cardId);
    if (original == null) return null;
    final copy = StudyCard(
      id: newId(),
      deckId: original.deckId,
      source: original.source,
      chapter: original.chapter,
      tags: [...original.tags],
      plan: 'library',
      favorite: false,
      noteSource: original.noteSource,
      mnemonic: original.mnemonic,
    );
    await putCard(copy, touchUpdatedAt: true);
    return copy;
  }

  Future<String> addMedia(String name, Uint8List bytes, {String? id}) async {
    final key = id ?? newId();
    _mediaEpoch++;
    unawaited(_mediaInFlight.remove(key));
    await db.customStatement('INSERT OR REPLACE INTO media VALUES (?,?,?)', [
      key,
      name,
      bytes,
    ]);
    _cacheMedia(key, bytes);
    mediaRevision.value++;
    changed();
    return key;
  }

  Future<Uint8List?> media(String id) {
    final cached = _mediaCache.remove(id);
    if (cached != null) {
      _mediaCache[id] = cached;
      return Future<Uint8List?>.value(cached);
    }
    final pending = _mediaInFlight[id];
    if (pending != null) return pending;
    final epoch = _mediaEpoch;
    late final Future<Uint8List?> load;
    load = db
        .rows('SELECT bytes FROM media WHERE id=?', [id])
        .then((rows) {
          final bytes = rows.firstOrNull?['bytes'] as Uint8List?;
          // 仅在期间未发生媒体写入或缓存失效时回填，防止过期的在途读取覆盖新字节。
          if (bytes != null && _mediaEpoch == epoch && !_disposed) {
            _cacheMedia(id, bytes);
          }
          return bytes;
        })
        .whenComplete(() {
          if (identical(_mediaInFlight[id], load)) {
            _mediaInFlight.remove(id);
          }
        });
    _mediaInFlight[id] = load;
    return load;
  }

  Future<ImportMedia?> mediaFile(String id) async {
    final row = (await db.rows('SELECT name, bytes FROM media WHERE id=?', [
      id,
    ])).firstOrNull;
    return row == null
        ? null
        : ImportMedia(id, row['name'] as String, row['bytes'] as Uint8List);
  }

  @override
  void dispose() {
    _disposed = true;
    _ephemeralSecrets.clear();
    E2eeCipher.clearKeyCache();
    clearCachedQueries();
    _freshSession = null;
    appearanceRevision.dispose();
    dataRevision.dispose();
    mediaRevision.dispose();
    _changes.close();
    super.dispose();
  }
}
