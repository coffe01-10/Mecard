import 'package:drift/drift.dart';

import '../algorithms/fsrs6.dart';
import '../content/card_syntax.dart' show mayContainCardLink;
import '../domain/entities.dart' show leechTag;
import 'connection.dart';

/// 从卡片正文中提取所有 `[显示文字](card:<id>)` 引用的目标卡片 ID。
final _cardLinkTargetRe = RegExp(
  r'(?<!\!)\[(?:\\.|[^\]\n])*\]\(card:([^)\s\n]+)\)',
);

Set<String> extractCardLinkTargets(String source, {String? excludeSelfId}) {
  if (!mayContainCardLink(source)) return const {};
  final targets = <String>{};
  for (final m in _cardLinkTargetRe.allMatches(source)) {
    final target = m[1]!;
    if (target.isNotEmpty && target != excludeSelfId) {
      targets.add(target);
    }
  }
  return targets;
}

/// 从 `cards` 行推导 `card_index` 全部标量列的共享 SQL 表达式（与 `MemoryState.read` 语义严格一致）。
const _cardIndexValueCols =
    'rid, id, deck_id, plan, due_at, enrolled_at, first_learned, '
    'scheduled_as_new, buried_until, flag, favorite, is_leech, '
    'has_state, difficulty, stability, awaiting_review, created_jd, last_review, last_mistake';

String _cardIndexSelectFrom(String alias, {bool includeLastMistake = true}) {
  final stateJson = "json_extract($alias.payload,'\$.state')";
  final dExpr = "json_extract($stateJson,'\$.difficulty')";
  final sExpr = "json_extract($stateJson,'\$.stability')";
  final validMem =
      "(json_extract($stateJson,'\$.version')=$fsrs6Version "
      "AND typeof($dExpr) IN ('integer','real') AND $dExpr>=1 AND $dExpr<=10 "
      "AND typeof($sExpr) IN ('integer','real') AND $sExpr>0)";
  final clampedS =
      "CASE WHEN $sExpr<${Fsrs6.minStability} THEN ${Fsrs6.minStability} "
      "WHEN $sExpr>${Fsrs6.maxStability} THEN ${Fsrs6.maxStability} "
      "ELSE CAST($sExpr AS REAL) END";
  final leechLiteral = leechTag.replaceAll("'", "''");
  return '$alias.rowid, $alias.id, $alias.deck_id, $alias.plan, '
      '$alias.due_at, $alias.enrolled_at, $alias.first_learned, '
      "CASE WHEN COALESCE(json_extract($alias.payload,'\$.scheduledAsNew'),0)=1 THEN 1 ELSE 0 END, "
      "COALESCE(CAST(json_extract($alias.payload,'\$.buriedUntilMs') AS INTEGER),0), "
      "COALESCE(CAST(json_extract($alias.payload,'\$.flag') AS INTEGER),0), "
      "CASE WHEN COALESCE(json_extract($alias.payload,'\$.favorite'),0)=1 THEN 1 ELSE 0 END, "
      "CASE WHEN instr($alias.tags,'$leechLiteral')>0 "
      "AND EXISTS (SELECT 1 FROM json_each($alias.tags) WHERE value='$leechLiteral') THEN 1 ELSE 0 END, "
      "CASE WHEN $stateJson IS NOT NULL THEN 1 ELSE 0 END, "
      "CASE WHEN $validMem THEN CAST($dExpr AS REAL) ELSE NULL END, "
      "CASE WHEN $validMem THEN $clampedS ELSE NULL END, "
      "CASE WHEN COALESCE(json_extract($stateJson,'\$.awaitingReview'),0)=1 THEN 1 ELSE 0 END, "
      "COALESCE(CASE "
      "WHEN substr(json_extract($alias.payload,'\$.createdAt'),-1)='Z' "
      "OR instr(substr(json_extract($alias.payload,'\$.createdAt'),11),'+')>0 "
      "OR instr(substr(json_extract($alias.payload,'\$.createdAt'),11),'-')>0 "
      "THEN julianday(json_extract($alias.payload,'\$.createdAt')) "
      "ELSE julianday(json_extract($alias.payload,'\$.createdAt'),'utc') END, 0.0), "
      "json_extract($alias.payload,'\$.lastReview'), "
      "${includeLastMistake ? "(SELECT max(reviewed_at) FROM review_index WHERE card_id=$alias.id AND kind='formal' AND grade IN (2,3))" : 'NULL'}";
}

String _reviewIndexIsReviewExpr(String alias, {String? priorExistsSql}) {
  final prior =
      priorExistsSql ??
      "EXISTS (SELECT 1 FROM reviews p WHERE p.card_id=$alias.card_id "
          "AND p.kind IN ('formal','import') AND p.rowid<$alias.rowid)";
  return "CASE "
      "WHEN json_extract($alias.payload,'\$.stage')='review' THEN 1 "
      "WHEN json_extract($alias.payload,'\$.stage') IS NOT NULL THEN 0 "
      "WHEN COALESCE(json_extract($alias.payload,'\$.interval_days'),0)>0 THEN 1 "
      "WHEN $prior THEN 1 ELSE 0 END";
}

/// Explicit SQL keeps the storage schema readable without generated model copies.
class AppDatabase extends GeneratedDatabase {
  AppDatabase([QueryExecutor? executor, this.profileId])
    : usesPersistentStorage = executor == null,
      super(executor ?? openConnection(profileId));

  /// 所属资料档案 ID；`null` 或 `'default'` 对应默认主数据库。
  final String? profileId;

  /// 是否使用应用的持久化存储。测试可注入执行器并隔离应用文件。
  final bool usesPersistentStorage;

  bool _fts5Ready = false;
  bool get fts5Ready => _fts5Ready;

  @override
  int get schemaVersion => 11;
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      // Drift 会先预编译整批 SQL，建索引必须等表创建完毕。
      await batch((batch) {
        for (final statement in const [
          'CREATE TABLE decks (id TEXT PRIMARY KEY, payload TEXT NOT NULL)',
          'CREATE TABLE cards (id TEXT PRIMARY KEY, deck_id TEXT NOT NULL, source TEXT NOT NULL, search_text TEXT NOT NULL, chapter TEXT NOT NULL, tags TEXT NOT NULL, plan TEXT NOT NULL, due_at INTEGER, enrolled_at INTEGER NOT NULL, first_learned INTEGER, payload TEXT NOT NULL)',
          'CREATE TABLE reviews (id TEXT PRIMARY KEY, card_id TEXT NOT NULL, deck_id TEXT NOT NULL, reviewed_at INTEGER NOT NULL, grade INTEGER NOT NULL, kind TEXT NOT NULL, elapsed_ms INTEGER NOT NULL, payload TEXT NOT NULL)',
          'CREATE TABLE practice_activity (id TEXT PRIMARY KEY, studied_at INTEGER NOT NULL, elapsed_ms INTEGER NOT NULL, card_id TEXT, grade INTEGER)',
          'CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          'CREATE TABLE media (id TEXT PRIMARY KEY, name TEXT NOT NULL, bytes BLOB NOT NULL)',
          'CREATE TABLE card_decks (card_id TEXT NOT NULL, deck_id TEXT NOT NULL, PRIMARY KEY (card_id, deck_id))',
          'CREATE TABLE deleted_entities (entity_type TEXT NOT NULL, entity_id TEXT NOT NULL, deleted_at INTEGER NOT NULL, PRIMARY KEY (entity_type, entity_id))',
        ]) {
          batch.customStatement(statement);
        }
      });
      await batch((batch) {
        for (final statement in const [
          'CREATE INDEX cards_deck ON cards(deck_id, chapter)',
          'CREATE INDEX cards_due ON cards(plan, due_at)',
          'CREATE INDEX cards_new ON cards(deck_id, plan, first_learned, enrolled_at)',
          'CREATE INDEX cards_learning ON cards(plan, first_learned, enrolled_at)',
          'CREATE INDEX cards_first_learned ON cards(first_learned)',
          'CREATE INDEX reviews_card ON reviews(card_id, reviewed_at)',
          'CREATE INDEX reviews_time ON reviews(reviewed_at, elapsed_ms)',
          'CREATE INDEX reviews_card_kind ON reviews(card_id, kind, reviewed_at, grade)',
          'CREATE INDEX reviews_day_cover ON reviews(kind, reviewed_at, card_id, grade, elapsed_ms)',
          'CREATE INDEX practice_activity_day_cover ON practice_activity(studied_at, card_id, elapsed_ms, grade)',
          'CREATE INDEX practice_activity_card ON practice_activity(card_id, studied_at)',
          'CREATE INDEX card_decks_deck ON card_decks(deck_id, card_id)',
        ]) {
          batch.customStatement(statement);
        }
      });
      await ensureCardsFts(rebuild: true);
      await ensureCardSharedDecks();
      await ensureCardLinks(rebuild: false);
      await ensureCardsNoteIdIndex();
      await ensureCardAndReviewIndexes(rebuild: false);
    },
    onUpgrade: (migrator, from, to) async {
      if (from < 2) {
        await customStatement(
          'CREATE TABLE IF NOT EXISTS card_decks (card_id TEXT NOT NULL, deck_id TEXT NOT NULL, PRIMARY KEY (card_id, deck_id))',
        );
        await customStatement(
          'CREATE INDEX IF NOT EXISTS card_decks_deck ON card_decks(deck_id, card_id)',
        );
      }
      if (from < 3) {
        await customStatement(
          'CREATE INDEX IF NOT EXISTS cards_learning ON cards(plan, first_learned, enrolled_at)',
        );
        await customStatement(
          'CREATE INDEX IF NOT EXISTS cards_first_learned ON cards(first_learned)',
        );
      }
      if (from < 4) {
        await customStatement(
          'CREATE TABLE IF NOT EXISTS practice_activity (id TEXT PRIMARY KEY, studied_at INTEGER NOT NULL, elapsed_ms INTEGER NOT NULL)',
        );
      }
      if (from < 5) {
        await customStatement(
          'ALTER TABLE practice_activity ADD COLUMN card_id TEXT',
        );
        await customStatement(
          'CREATE INDEX IF NOT EXISTS practice_activity_card ON practice_activity(card_id, studied_at)',
        );
      }
      if (from < 6) {
        await customStatement(
          'ALTER TABLE practice_activity ADD COLUMN grade INTEGER',
        );
      }
      if (from < 7) {
        await customStatement(
          'CREATE TABLE IF NOT EXISTS deleted_entities (entity_type TEXT NOT NULL, entity_id TEXT NOT NULL, deleted_at INTEGER NOT NULL, PRIMARY KEY (entity_type, entity_id))',
        );
        await ensureCardsFts(rebuild: true);
      }
      if (from < 8) {
        final tables = {
          for (final r in await rows(
            "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('reviews','practice_activity','cards')",
          ))
            r['name'] as String,
        };
        if (tables.contains('reviews')) {
          await customStatement(
            'CREATE INDEX IF NOT EXISTS reviews_time ON reviews(reviewed_at, elapsed_ms)',
          );
          await customStatement(
            'CREATE INDEX IF NOT EXISTS reviews_card_kind ON reviews(card_id, kind, reviewed_at, grade)',
          );
          await customStatement(
            'CREATE INDEX IF NOT EXISTS reviews_day_cover ON reviews(kind, reviewed_at, card_id, grade, elapsed_ms)',
          );
        }
        if (tables.contains('practice_activity')) {
          await customStatement(
            'CREATE INDEX IF NOT EXISTS practice_activity_day_cover ON practice_activity(studied_at, card_id, elapsed_ms, grade)',
          );
        }
      }
      if (from < 9) {
        await ensureCardSharedDecks();
      }
      if (from < 10) {
        // 清理旧版本因列顺序倒置遗留的 card_shared_decks 脏行，并建反向链接表与兄弟卡索引。
        await ensureCardSharedDecks();
        await ensureCardLinks(rebuild: true);
        await ensureCardsNoteIdIndex();
      }
      if (from < 11) {
        // v11：删除严格前缀冗余索引；将 chapter 纳入 cards_fts；创建紧凑标量物化索引表 card_index 与 review_index。
        await customStatement('DROP INDEX IF EXISTS reviews_day');
        await customStatement('DROP INDEX IF EXISTS practice_activity_day');
        await dropCardsFtsTriggers();
        await customStatement('DROP TABLE IF EXISTS cards_fts');
        await ensureCardsFts(rebuild: true);
        await ensureCardAndReviewIndexes(rebuild: true);
      }
    },
  );

  /// 维护跨牌组共享关联索引表（仅记录 card_decks.deck_id != cards.deck_id 的少量共享边），
  /// 使新卡队列查询在单/多牌组海量新卡下均可沿 cards_new 索引精确 LIMIT 早停。
  Future<void> ensureCardSharedDecks() async {
    final tables = {
      for (final r in await rows(
        "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('cards','card_decks')",
      ))
        r['name'] as String,
    };
    if (!tables.contains('cards') || !tables.contains('card_decks')) return;
    await customStatement(
      'CREATE TABLE IF NOT EXISTS card_shared_decks ('
      'deck_id TEXT NOT NULL, '
      'card_id TEXT NOT NULL, '
      'PRIMARY KEY (deck_id, card_id)'
      ') WITHOUT ROWID',
    );
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS card_decks_shared_ai AFTER INSERT ON card_decks '
      'WHEN EXISTS (SELECT 1 FROM cards WHERE id=new.card_id AND deck_id!=new.deck_id) BEGIN '
      'INSERT OR IGNORE INTO card_shared_decks(deck_id, card_id) VALUES (new.deck_id, new.card_id); '
      'END',
    );
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS card_decks_shared_ad AFTER DELETE ON card_decks BEGIN '
      'DELETE FROM card_shared_decks WHERE deck_id=old.deck_id AND card_id=old.card_id; '
      'END',
    );
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS cards_shared_ai AFTER INSERT ON cards '
      'WHEN EXISTS (SELECT 1 FROM card_decks WHERE card_id=new.id AND deck_id!=new.deck_id) BEGIN '
      'INSERT OR IGNORE INTO card_shared_decks(deck_id, card_id) '
      'SELECT deck_id, card_id FROM card_decks WHERE card_id=new.id AND deck_id!=new.deck_id; '
      'END',
    );
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS cards_shared_au AFTER UPDATE OF deck_id ON cards '
      'WHEN old.deck_id IS NOT new.deck_id BEGIN '
      'DELETE FROM card_shared_decks WHERE card_id=new.id AND deck_id=new.deck_id; '
      'INSERT OR IGNORE INTO card_shared_decks(deck_id, card_id) '
      'SELECT deck_id, card_id FROM card_decks WHERE card_id=new.id AND deck_id!=new.deck_id; '
      'END',
    );
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS cards_shared_ad AFTER DELETE ON cards BEGIN '
      'DELETE FROM card_shared_decks WHERE card_id=old.id; '
      'END',
    );
    // 清理与 card_decks 不一致的残留脏行（修复早期列顺序写反导致的历史脏数据）。
    await customStatement(
      'DELETE FROM card_shared_decks WHERE NOT EXISTS ('
      'SELECT 1 FROM card_decks cd JOIN cards c ON c.id=cd.card_id '
      'WHERE cd.deck_id=card_shared_decks.deck_id '
      'AND cd.card_id=card_shared_decks.card_id '
      'AND cd.deck_id!=c.deck_id)',
    );
    await customStatement(
      'INSERT OR IGNORE INTO card_shared_decks(deck_id, card_id) '
      'SELECT cd.deck_id, cd.card_id FROM card_decks cd '
      'JOIN cards c ON c.id=cd.card_id WHERE cd.deck_id!=c.deck_id',
    );
  }

  /// 一次读取启动所需的索引和触发器，仅缺失或结构陈旧时再执行修复。
  Future<void> ensureSearchIndexes() async {
    final objs = await rows("""
      SELECT name, sql FROM sqlite_master WHERE name IN (
        'cards_fts','cards_fts_ai','cards_fts_ad','cards_fts_au',
        'card_links','card_links_source','cards_links_ad','cards_note_id',
        'card_index','cards_idx_ai','cards_idx_au','cards_idx_ad',
        'review_index','reviews_idx_ai','reviews_idx_au','reviews_idx_ad'
      )
    """);
    final names = <String>{};
    String? ftsSql;
    String? cardIdxSql;
    for (final row in objs) {
      final name = row['name'] as String;
      names.add(name);
      if (name == 'cards_fts') ftsSql = row['sql'] as String?;
      if (name == 'card_index') cardIdxSql = row['sql'] as String?;
    }
    final ftsHasChapter = ftsSql != null && ftsSql.contains('chapter');
    if (ftsHasChapter &&
        names.containsAll(const [
          'cards_fts',
          'cards_fts_ai',
          'cards_fts_ad',
          'cards_fts_au',
        ])) {
      _fts5Ready = true;
    } else {
      if (names.contains('cards_fts') && !ftsHasChapter) {
        await dropCardsFtsTriggers();
        await customStatement('DROP TABLE IF EXISTS cards_fts');
      }
      await ensureCardsFts(rebuild: !ftsHasChapter);
    }
    if (!names.containsAll(const [
      'card_links',
      'card_links_source',
      'cards_links_ad',
    ])) {
      await ensureCardLinks();
    }
    if (!names.contains('cards_note_id')) await ensureCardsNoteIdIndex();
    final cardIdxUpToDate =
        cardIdxSql != null && cardIdxSql.contains('last_mistake');
    if (!cardIdxUpToDate ||
        !names.containsAll(const [
          'card_index',
          'cards_idx_ai',
          'cards_idx_au',
          'cards_idx_ad',
          'review_index',
          'reviews_idx_ai',
          'reviews_idx_au',
          'reviews_idx_ad',
        ])) {
      if (names.contains('card_index') && !cardIdxUpToDate) {
        await dropAuxIndexTriggers();
        await customStatement('DROP TABLE IF EXISTS card_index');
      }
      await ensureCardAndReviewIndexes(
        rebuild:
            !cardIdxUpToDate ||
            !names.contains('card_index') ||
            !names.contains('review_index'),
      );
    }
  }

  /// 维护紧凑标量索引表 `card_index` 与 `review_index` 及其触发器：
  /// 保持原表 `cards(11列)` / `reviews(8列)` 签名完全兼容，同时让排序、筛选、复习队列与统计全部走覆盖索引，
  /// 彻底避免回表读取含长文本的 `cards.payload` 与逐行 `json_extract`。
  Future<void> ensureCardAndReviewIndexes({bool rebuild = false}) async {
    final tables = {
      for (final r in await rows(
        "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('cards','reviews','card_index','review_index')",
      ))
        r['name'] as String,
    };
    if (!tables.contains('cards') || !tables.contains('reviews')) return;
    final cardIdxExisted = tables.contains('card_index');
    final reviewIdxExisted = tables.contains('review_index');

    await customStatement(
      'CREATE TABLE IF NOT EXISTS card_index ('
      'rid INTEGER PRIMARY KEY, '
      'id TEXT NOT NULL UNIQUE, '
      'deck_id TEXT NOT NULL, '
      'plan TEXT NOT NULL, '
      'due_at INTEGER, '
      'enrolled_at INTEGER NOT NULL, '
      'first_learned INTEGER, '
      'scheduled_as_new INTEGER NOT NULL DEFAULT 0, '
      'buried_until INTEGER NOT NULL DEFAULT 0, '
      'flag INTEGER NOT NULL DEFAULT 0, '
      'favorite INTEGER NOT NULL DEFAULT 0, '
      'is_leech INTEGER NOT NULL DEFAULT 0, '
      'has_state INTEGER NOT NULL DEFAULT 0, '
      'difficulty REAL, '
      'stability REAL, '
      'awaiting_review INTEGER NOT NULL DEFAULT 0, '
      'created_jd REAL NOT NULL DEFAULT 0.0, '
      'last_review TEXT, '
      'last_mistake INTEGER'
      ')',
    );
    await customStatement(
      'CREATE TABLE IF NOT EXISTS review_index ('
      'rid INTEGER PRIMARY KEY, '
      'card_id TEXT NOT NULL, '
      'deck_id TEXT NOT NULL, '
      'reviewed_at INTEGER NOT NULL, '
      'grade INTEGER NOT NULL, '
      'kind TEXT NOT NULL, '
      'elapsed_ms INTEGER NOT NULL, '
      'is_review INTEGER NOT NULL DEFAULT 0, '
      'scheduled_interval_days REAL, '
      'sr_state_after TEXT'
      ')',
    );

    // 高收益稀疏/覆盖索引（覆盖 id/deck_id/标量列，查询零回表且消除 TEMP B-TREE）
    await batch((b) {
      for (final stmt in const [
        "CREATE INDEX IF NOT EXISTS card_index_due ON card_index(plan, scheduled_as_new, due_at, rid, buried_until, id, deck_id) WHERE plan='active' AND scheduled_as_new=0 AND due_at IS NOT NULL",
        "CREATE INDEX IF NOT EXISTS card_index_new ON card_index(deck_id, enrolled_at, rid, id, scheduled_as_new, due_at, buried_until) WHERE plan='active' AND first_learned IS NULL",
        'CREATE INDEX IF NOT EXISTS card_index_deck_diff ON card_index(deck_id, difficulty DESC, rid)',
        'CREATE INDEX IF NOT EXISTS card_index_deck_created ON card_index(deck_id, created_jd DESC, rid)',
        'CREATE INDEX IF NOT EXISTS card_index_deck_mistake ON card_index(deck_id, last_mistake DESC, rid)',
        'CREATE INDEX IF NOT EXISTS card_index_flag_fav ON card_index(flag, favorite, rid) WHERE flag>0 OR favorite=1',
        'CREATE INDEX IF NOT EXISTS card_index_prop ON card_index(difficulty, stability, rid) WHERE difficulty IS NOT NULL',
        'CREATE INDEX IF NOT EXISTS card_index_stats ON card_index(plan, first_learned, is_leech, awaiting_review, difficulty, stability, last_review, deck_id, id)',
        'CREATE INDEX IF NOT EXISTS review_index_stats ON review_index(kind, is_review, reviewed_at, card_id, grade, elapsed_ms)',
        'CREATE INDEX IF NOT EXISTS review_index_formal_card_time ON review_index(kind, card_id, reviewed_at DESC, rid, grade, elapsed_ms, scheduled_interval_days, sr_state_after, is_review)',
        'CREATE INDEX IF NOT EXISTS review_index_card_time ON review_index(card_id, kind, reviewed_at, rid)',
        "CREATE INDEX IF NOT EXISTS review_index_card_mistake ON review_index(card_id, reviewed_at DESC) WHERE kind='formal' AND grade IN (2,3)",
      ]) {
        b.customStatement(stmt);
      }
    });

    await _createAuxIndexTriggers();

    final rebuiltReviews = !reviewIdxExisted || rebuild;
    if (rebuiltReviews) {
      await customStatement('DELETE FROM review_index');
      // 单趟窗口计数计算每张卡之前是否已有 formal/import 观测，较相关子查询快一个数量级。
      final isRevExpr = _reviewIndexIsReviewExpr(
        'r',
        priorExistsSql: 'COALESCE(r.prior_obs,0)>0',
      );
      await customStatement(
        'INSERT INTO review_index(rid, card_id, deck_id, reviewed_at, grade, kind, elapsed_ms, is_review, scheduled_interval_days, sr_state_after) '
        'SELECT r.rid, r.card_id, r.deck_id, r.reviewed_at, r.grade, r.kind, r.elapsed_ms, '
        '$isRevExpr, '
        "CASE WHEN r.kind='formal' THEN CAST(json_extract(r.payload,'\$.scheduled_interval_days') AS REAL) ELSE NULL END, "
        "CASE WHEN r.kind='formal' THEN json_extract(r.payload,'\$.sr_state_after') ELSE NULL END "
        'FROM ('
        '  SELECT rowid AS rid, card_id, deck_id, reviewed_at, grade, kind, elapsed_ms, payload, '
        "    SUM(CASE WHEN kind IN ('formal','import') THEN 1 ELSE 0 END) "
        '      OVER (PARTITION BY card_id ORDER BY rowid ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS prior_obs '
        '  FROM reviews'
        ') r',
      );
    }
    if (!cardIdxExisted || rebuild) {
      await customStatement('DELETE FROM card_index');
      await customStatement(
        'INSERT INTO card_index($_cardIndexValueCols) '
        'SELECT ${_cardIndexSelectFrom('c', includeLastMistake: false)} FROM cards c',
      );
    }
    if (!cardIdxExisted || rebuiltReviews) {
      // 一次性回填最近出错时间戳（走 review_index_card_mistake 稀疏索引）。
      await customStatement(
        "UPDATE card_index SET last_mistake=("
        "SELECT max(reviewed_at) FROM review_index "
        "WHERE card_id=card_index.id AND kind='formal' AND grade IN (2,3))",
      );
    }
  }

  Future<void> _createAuxIndexTriggers() async {
    final cardSelect = _cardIndexSelectFrom('new');
    final reviewIsRev = _reviewIndexIsReviewExpr('new');
    // 在 UPSERT (`ON CONFLICT DO UPDATE`) 触发的触发器内，SQLite 会忽略子句的 `OR REPLACE`
    // 改用外层冲突策略，故统一先按主键清理再 INSERT，保证 100% 幂等无约束冲突。
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS cards_idx_ai AFTER INSERT ON cards BEGIN '
      'DELETE FROM card_index WHERE rid=new.rowid OR id=new.id; '
      'INSERT INTO card_index($_cardIndexValueCols) SELECT $cardSelect; '
      'END',
    );
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS cards_idx_au AFTER UPDATE OF deck_id, tags, plan, due_at, enrolled_at, first_learned, payload ON cards BEGIN '
      'DELETE FROM card_index WHERE rid=old.rowid OR rid=new.rowid OR id=new.id; '
      'INSERT INTO card_index($_cardIndexValueCols) SELECT $cardSelect; '
      'END',
    );
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS cards_idx_ad AFTER DELETE ON cards BEGIN '
      'DELETE FROM card_index WHERE rid=old.rowid; '
      'END',
    );

    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS reviews_idx_ai AFTER INSERT ON reviews BEGIN '
      'DELETE FROM review_index WHERE rid=new.rowid; '
      'INSERT INTO review_index(rid, card_id, deck_id, reviewed_at, grade, kind, elapsed_ms, is_review, scheduled_interval_days, sr_state_after) '
      'VALUES (new.rowid, new.card_id, new.deck_id, new.reviewed_at, new.grade, new.kind, new.elapsed_ms, '
      '$reviewIsRev, '
      "CASE WHEN new.kind='formal' THEN CAST(json_extract(new.payload,'\$.scheduled_interval_days') AS REAL) ELSE NULL END, "
      "CASE WHEN new.kind='formal' THEN json_extract(new.payload,'\$.sr_state_after') ELSE NULL END); "
      "UPDATE card_index SET last_mistake="
      "CASE WHEN last_mistake IS NULL OR new.reviewed_at>last_mistake THEN new.reviewed_at ELSE last_mistake END "
      "WHERE id=new.card_id AND new.kind='formal' AND new.grade IN (2,3); "
      'END',
    );
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS reviews_idx_au AFTER UPDATE OF card_id, deck_id, reviewed_at, grade, kind, elapsed_ms, payload ON reviews BEGIN '
      'DELETE FROM review_index WHERE rid=old.rowid OR rid=new.rowid; '
      'INSERT INTO review_index(rid, card_id, deck_id, reviewed_at, grade, kind, elapsed_ms, is_review, scheduled_interval_days, sr_state_after) '
      'VALUES (new.rowid, new.card_id, new.deck_id, new.reviewed_at, new.grade, new.kind, new.elapsed_ms, '
      '$reviewIsRev, '
      "CASE WHEN new.kind='formal' THEN CAST(json_extract(new.payload,'\$.scheduled_interval_days') AS REAL) ELSE NULL END, "
      "CASE WHEN new.kind='formal' THEN json_extract(new.payload,'\$.sr_state_after') ELSE NULL END); "
      "UPDATE card_index SET last_mistake=("
      "SELECT max(reviewed_at) FROM review_index WHERE card_id=card_index.id AND kind='formal' AND grade IN (2,3)) "
      "WHERE id IN (old.card_id, new.card_id); "
      'END',
    );
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS reviews_idx_ad AFTER DELETE ON reviews BEGIN '
      'DELETE FROM review_index WHERE rid=old.rowid; '
      "UPDATE card_index SET last_mistake=("
      "SELECT max(reviewed_at) FROM review_index WHERE card_id=old.card_id AND kind='formal' AND grade IN (2,3)) "
      "WHERE id=old.card_id AND old.kind='formal' AND old.grade IN (2,3); "
      'END',
    );
  }

  /// 整表覆写 `cards`/`reviews` 前摘除辅助索引触发器，写完后再一次性重建，避免逐行触发开销。
  Future<void> dropAuxIndexTriggers() async {
    await customStatement('DROP TRIGGER IF EXISTS cards_idx_ai');
    await customStatement('DROP TRIGGER IF EXISTS cards_idx_au');
    await customStatement('DROP TRIGGER IF EXISTS cards_idx_ad');
    await customStatement('DROP TRIGGER IF EXISTS reviews_idx_ai');
    await customStatement('DROP TRIGGER IF EXISTS reviews_idx_au');
    await customStatement('DROP TRIGGER IF EXISTS reviews_idx_ad');
  }

  /// 维护反向链接索引表 `card_links(target_card_id, source_card_id)`，
  /// 将 `backlinksFor` 从全表 `instr(source, ?)` 扫描降至主键前缀 O(1) 定位。
  Future<void> ensureCardLinks({bool rebuild = false}) async {
    final tables = {
      for (final r in await rows(
        "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('cards','card_links')",
      ))
        r['name'] as String,
    };
    if (!tables.contains('cards')) return;
    final existed = tables.contains('card_links');
    await customStatement(
      'CREATE TABLE IF NOT EXISTS card_links ('
      'target_card_id TEXT NOT NULL, '
      'source_card_id TEXT NOT NULL, '
      'PRIMARY KEY (target_card_id, source_card_id)'
      ') WITHOUT ROWID',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS card_links_source ON card_links(source_card_id)',
    );
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS cards_links_ad AFTER DELETE ON cards BEGIN '
      'DELETE FROM card_links WHERE source_card_id=old.id; '
      'END',
    );
    if (!existed || rebuild) {
      await customStatement('DELETE FROM card_links');
      final linkedRows = await rows(
        "SELECT id, source FROM cards WHERE instr(source, '(card:') > 0",
      );
      if (linkedRows.isNotEmpty) {
        await batch((b) {
          for (final r in linkedRows) {
            final sourceId = r['id'] as String;
            final source = r['source'] as String;
            for (final targetId in extractCardLinkTargets(
              source,
              excludeSelfId: sourceId,
            )) {
              b.customStatement(
                'INSERT OR IGNORE INTO card_links(target_card_id, source_card_id) VALUES (?,?)',
                [targetId, sourceId],
              );
            }
          }
        });
      }
    }
  }

  /// 为同源兄弟卡自动搁置建立部分表达式索引，避免评分时全表扫描 `json_extract(payload,'$.noteId')`。
  Future<void> ensureCardsNoteIdIndex() async {
    try {
      await customStatement(
        r"CREATE INDEX IF NOT EXISTS cards_note_id ON cards(json_extract(payload,'$.noteId')) "
        r"WHERE json_extract(payload,'$.noteId') IS NOT NULL",
      );
    } catch (_) {
      // 兼容极老版本 SQLite 不支持表达式索引的场景。
    }
  }

  /// 在整表覆写 cards 前临时摘除 FTS 触发器，写完后再一次性重建，避免双重构建开销。
  Future<void> dropCardsFtsTriggers() async {
    await customStatement('DROP TRIGGER IF EXISTS cards_fts_ai');
    await customStatement('DROP TRIGGER IF EXISTS cards_fts_ad');
    await customStatement('DROP TRIGGER IF EXISTS cards_fts_au');
  }

  /// 尝试启用 SQLite FTS5 trigram 全文检索索引（覆盖 `search_text`、`tags` 与 `chapter`）；
  /// 若当前平台 SQLite 未编译 FTS5/trigram，则安全降级为普通子串检索。
  Future<bool> ensureCardsFts({bool rebuild = false}) async {
    try {
      final objects = await rows(
        "SELECT name, sql FROM sqlite_master WHERE name IN ('cards_fts','cards_fts_ai','cards_fts_ad','cards_fts_au')",
      );
      final names = <String>{};
      String? ftsSql;
      for (final r in objects) {
        final name = r['name'] as String;
        names.add(name);
        if (name == 'cards_fts') ftsSql = r['sql'] as String?;
      }
      final existed = names.contains('cards_fts');
      final hasChapter = ftsSql != null && ftsSql.contains('chapter');
      if (!rebuild && names.length == 4 && hasChapter) {
        _fts5Ready = true;
        return true;
      }
      if (existed && !hasChapter) {
        await dropCardsFtsTriggers();
        await customStatement('DROP TABLE IF EXISTS cards_fts');
        names.clear();
        rebuild = true;
      }
      if (!names.contains('cards_fts')) {
        await customStatement(
          "CREATE VIRTUAL TABLE IF NOT EXISTS cards_fts USING fts5("
          "search_text, tags, chapter, content='cards', content_rowid='rowid', tokenize='trigram'"
          ")",
        );
      }
      if (!names.contains('cards_fts_ai')) {
        await customStatement(
          'CREATE TRIGGER IF NOT EXISTS cards_fts_ai AFTER INSERT ON cards BEGIN '
          'INSERT INTO cards_fts(rowid, search_text, tags, chapter) VALUES (new.rowid, new.search_text, new.tags, new.chapter); '
          'END',
        );
      }
      if (!names.contains('cards_fts_ad')) {
        await customStatement(
          'CREATE TRIGGER IF NOT EXISTS cards_fts_ad AFTER DELETE ON cards BEGIN '
          "INSERT INTO cards_fts(cards_fts, rowid, search_text, tags, chapter) VALUES('delete', old.rowid, old.search_text, old.tags, old.chapter); "
          'END',
        );
      }
      if (!names.contains('cards_fts_au')) {
        await customStatement(
          'CREATE TRIGGER IF NOT EXISTS cards_fts_au AFTER UPDATE OF search_text, tags, chapter ON cards '
          'WHEN old.search_text IS NOT new.search_text OR old.tags IS NOT new.tags OR old.chapter IS NOT new.chapter BEGIN '
          "INSERT INTO cards_fts(cards_fts, rowid, search_text, tags, chapter) VALUES('delete', old.rowid, old.search_text, old.tags, old.chapter); "
          'INSERT INTO cards_fts(rowid, search_text, tags, chapter) VALUES (new.rowid, new.search_text, new.tags, new.chapter); '
          'END',
        );
      }
      if (!existed || rebuild) {
        await customStatement(
          "INSERT INTO cards_fts(cards_fts) VALUES('rebuild')",
        );
      }
      _fts5Ready = true;
      return true;
    } catch (_) {
      _fts5Ready = false;
      return false;
    }
  }

  Future<List<Map<String, dynamic>>> rows(
    String sql, [
    List<Object> args = const [],
  ]) async => (await customSelect(
    sql,
    variables: args.map((e) => Variable(e)).toList(),
  ).get()).map((e) => e.data).toList();
}
