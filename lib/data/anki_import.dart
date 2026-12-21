import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../content/external_import.dart';
import '../content/card_syntax.dart';
import '../content/image_mask.dart';
import 'import_control.dart';
import 'sqlite_bytes.dart';
import 'sqlite_bytes_common.dart' show CommonDatabase, CommonPreparedStatement;

/// 读取 Anki 导出的 .apkg：转换卡片模板，图片与音频随卡片导入。
/// 同时读取可用于重建记忆状态的评分；原到期日和算法参数不直接迁移。
Future<ExternalImport> readApkg(Uint8List bytes) async {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const FormatException('不是有效的 Anki 牌组包');
  }
  return readApkgArchive(archive);
}

typedef AnkiDatabaseReader = Future<ExternalImport> Function(
  ArchiveFile file,
  bool compressed,
  Future<ExternalImport> Function(CommonDatabase db) read,
);

const _maxAnkiMemoryDbBytes = 256 * 1024 * 1024;
const _maxAnkiMediaEntryBytes = 64 * 1024 * 1024;
const _maxAnkiTotalMediaBytes = 256 * 1024 * 1024;
const _maxAnkiMediaManifestBytes = 32 * 1024 * 1024;

Uint8List _decodeZstdBounded(Uint8List raw, int maxBytes, String label) {
  try {
    final decoded = ZstdDecoder().decodeLazy(InputMemoryStream(raw));
    final builder = BytesBuilder(copy: false);
    var total = 0;
    while (!decoded.isEOS) {
      final chunk = decoded.readBytes(64 * 1024).toUint8List();
      if (chunk.isEmpty) break;
      total += chunk.length;
      if (total > maxBytes) {
        throw FormatException('$label解压体积超出安全限制');
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  } on FormatException {
    rethrow;
  } catch (_) {
    throw FormatException('$label压缩数据已损坏');
  }
}

Future<ExternalImport> _memoryDatabase(
  ArchiveFile file,
  bool compressed,
  Future<ExternalImport> Function(CommonDatabase db) read,
) {
  if (file.size > _maxAnkiMemoryDbBytes) {
    throw const FormatException('Anki 数据库体积超出内存解析安全限制');
  }
  final raw = file.content;
  final bytes = compressed
      ? _decodeZstdBounded(raw, _maxAnkiMemoryDbBytes, 'Anki 数据库')
      : raw;
  return readSqliteBytes(bytes, read);
}

/// 原生端注入文件数据库读取器，不把大型 SQLite 整体复制到内存。
Future<ExternalImport> readApkgArchive(
  Archive archive, {
  AnkiDatabaseReader readDatabase = _memoryDatabase,
  ImportControl? control,
  void Function(double)? onProgress,
  Future<void> Function(ImportEntry)? onEntry,
}) async {
  final latest = archive.findFile('collection.anki21b');
  final file =
      latest ??
      archive.findFile('collection.anki21') ??
      archive.findFile('collection.anki2');
  if (file == null) throw const FormatException('Anki 牌组包中没有找到卡片数据');
  final names = _mediaNames(archive, zstd: latest != null);
  return readDatabase(file, latest != null, (db) async {
    final raw = _readCollection(db);
    final warnings = <String>[];
    final media = <String, ImportMedia>{};
    var totalMediaBytes = 0;
    var missing = 0;
    String? resolve(String filename) {
      final entry = names[filename];
      final file = entry == null ? null : archive.findFile(entry);
      if (file == null) {
        missing++;
        return null;
      }
      final existing = media[filename];
      if (existing != null) return existing.id;
      if (file.size > _maxAnkiMediaEntryBytes) {
        warnings.add('跳过超大媒体文件 $filename');
        return null;
      }
      var content = file.content;
      if (latest != null) {
        try {
          content = _decodeZstdBounded(
            content,
            _maxAnkiMediaEntryBytes,
            '媒体 $filename ',
          );
        } on FormatException catch (e) {
          warnings.add(e.message);
          return null;
        }
      }
      if (totalMediaBytes + content.length > _maxAnkiTotalMediaBytes) {
        warnings.add('媒体总大小超出导入上限，已跳过 $filename');
        return null;
      }
      totalMediaBytes += content.length;
      final key = mediaKey(content);
      media[filename] = ImportMedia(key, filename, content);
      return key;
    }

    final converter = AnkiHtml(resolve);
    final entries = <ImportEntry>[];
    final clozeNotes = <int>{};
    final deckNames = <String>{
      for (final row in db.select('SELECT DISTINCT did FROM cards'))
        raw.decks[row['did']] ?? '',
    }..remove('');
    final root = _commonDeckPath(deckNames);
    final total =
        db.select('SELECT COUNT(*) AS n FROM cards').first['n'] as int;
    var converted = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    var completed = 0;
    // 若第三方 .apkg 的 revlog 缺少 cid 索引，一次性流式预加载到 Map 避免逐卡 O(C×R) 退化。
    Map<int, List<ImportReview>>? preloadedReviews;
    CommonPreparedStatement? revlogStatement;
    if (raw.reviewedCards.isNotEmpty) {
      final hasCidIndex = db
          .select(
            "SELECT 1 FROM sqlite_master WHERE type='index' AND tbl_name='revlog' AND instr(lower(COALESCE(sql,'')), 'cid')>0 LIMIT 1",
          )
          .isNotEmpty;
      if (hasCidIndex) {
        revlogStatement = db.prepare(
          'SELECT id, ease, type, factor FROM revlog WHERE cid=? ORDER BY id',
        );
      } else {
        preloadedReviews = _preloadAllReviews(db, raw, now);
      }
    }
    try {
      for (final card in raw.cards) {
        if (completed++ % 16 == 0) {
          await Future<void>.delayed(Duration.zero);
          control?.check();
          onProgress?.call(completed / (total == 0 ? 1 : total));
        }
        final type = raw.types[card.type];
        if (type == null) continue;
        final fields = <String, String>{
          for (var i = 0; i < type.fields.length; i++)
            type.fields[i]: i < card.fields.length ? card.fields[i] : '',
        };
        final isImageOcclusion = _isAnkiImageOcclusion(fields);
        final mergedNote = type.cloze || isImageOcclusion;
        final template = mergedNote
            ? type.templates.firstOrNull
            : type.templates.where((t) => t.ord == card.ord).firstOrNull;
        if (template == null && !isImageOcclusion) continue;
        if (mergedNote && !clozeNotes.add(card.note)) continue;
        final deck = raw.decks[card.deck] ?? '';
        final ioSource = isImageOcclusion
            ? converter.imageOcclusionCard(
                fields,
                onWarning: (warning) {
                  warnings.add('Anki 笔记 ${card.note}：$warning');
                },
              )
            : '';
        final source = ioSource.isNotEmpty
            ? ioSource
            : template == null
            ? ''
            : converter.card(
                template.question,
                template.answer,
                fields,
                tags: card.tags,
                deck: deck,
              );
        if (source.trim().isEmpty) continue;
        final sourceCards = mergedNote ? raw.noteCards[card.note]!.$1 : 1;
        final studied = mergedNote
            ? raw.noteCards[card.note]!.$2
            : card.studied;
        final entry = ImportEntry(
          source,
          tags: card.tags,
          chapter: _relativeDeck(deck, root),
          sourceCards: sourceCards,
          previouslyStudied: studied || raw.reviewedCards.contains(card.id),
          // 合并挖空的多个评分序列不代表同一张卡，不把它们混算为复习次数。
          reviews: sourceCards == 1
              ? (preloadedReviews != null
                    ? (card.reset
                          ? const []
                          : (preloadedReviews[card.id] ?? const []))
                    : _readReviews(revlogStatement, raw, card, now))
              : const [],
        );
        converted += sourceCards;
        if (onEntry == null) {
          entries.add(entry);
        } else {
          await onEntry(entry);
        }
      }
    } finally {
      revlogStatement?.close();
    }
    if (missing > 0) warnings.add('$missing 处媒体未包含在牌组包中，已保留文件名');
    final title = root.isEmpty
        ? (deckNames.length == 1 ? deckNames.first : 'Anki 牌组')
        : root;
    return ExternalImport(
      title: title.split('::').last,
      entries: entries,
      media: media.values.toList(),
      warnings: warnings,
      anki: AnkiImportReport(
        sourceCards: total,
        reviewLogs: raw.reviewLogs,
        convertedCards: converted,
      ),
    );
  });
}

/// 文件在压缩包中的名字 → 原始文件名。
Map<String, String> _mediaNames(Archive archive, {required bool zstd}) {
  final file = archive.findFile('media');
  if (file == null) return {};
  if (file.size > _maxAnkiMediaManifestBytes) {
    throw const FormatException('Anki 媒体索引体积超出安全限制');
  }
  final content = file.content;
  if (content.isEmpty) return {};
  if (!zstd) {
    try {
      final map = Map<String, dynamic>.from(jsonDecode(utf8.decode(content)));
      return {for (final e in map.entries) '${e.value}': e.key};
    } catch (_) {
      return {};
    }
  }
  // MediaEntries { repeated MediaEntry entries = 1; }
  // MediaEntry { string name = 1; uint32 size = 2; bytes sha1 = 3; uint32 legacy_zip_filename = 255; }
  final result = <String, String>{};
  final decoded = _decodeZstdBounded(
    content,
    _maxAnkiMediaManifestBytes,
    'Anki 媒体索引',
  );
  final entries = _proto(decoded)[1] ?? const [];
  for (var i = 0; i < entries.length; i++) {
    final entry = _proto(entries[i] as Uint8List);
    final name = entry[1]?.firstOrNull;
    if (name is! Uint8List) continue;
    final legacy = entry[255]?.firstOrNull;
    result[utf8.decode(name, allowMalformed: true)] =
        '${legacy is int ? legacy : i}';
  }
  return result;
}

String _commonDeckPath(Set<String> names) {
  if (names.isEmpty) return '';
  var parts = names.first.split('::');
  for (final name in names.skip(1)) {
    final other = name.split('::');
    var n = 0;
    while (n < parts.length && n < other.length && parts[n] == other[n]) {
      n++;
    }
    parts = parts.sublist(0, n);
  }
  return parts.join('::');
}

String _relativeDeck(String deck, String root) {
  if (deck == root || deck.isEmpty) return '';
  final rest = root.isEmpty ? deck : deck.substring(root.length + 2);
  return rest.split('::').join(' / ');
}

class _Template {
  const _Template(this.ord, this.question, this.answer);
  final int ord;
  final String question, answer;
}

class _NoteType {
  _NoteType({
    required this.cloze,
    required this.fields,
    required this.templates,
  });
  final bool cloze;
  final List<String> fields;
  final List<_Template> templates;
}

class _Card {
  const _Card(
    this.id,
    this.note,
    this.ord,
    this.deck,
    this.type,
    this.fields,
    this.tags,
    this.studied,
    this.reset,
  );
  final int id, note, ord, deck, type;
  final bool studied, reset;
  final List<String> fields, tags;
}

class _Collection {
  const _Collection(
    this.types,
    this.decks,
    this.cards,
    this.noteCards,
    this.reviewedCards,
    this.reviewLogs,
    this.schedulerVersion,
  );
  final Map<int, _NoteType> types;
  final Map<int, String> decks;
  final Iterable<_Card> cards;
  final Map<int, (int, bool)> noteCards;
  final Set<int> reviewedCards;
  final int reviewLogs, schedulerVersion;
}

/// 缺少 `revlog(cid)` 索引时单趟按 `(cid, id)` 扫描整张 revlog，消除 O(C×R) 退化。
Map<int, List<ImportReview>> _preloadAllReviews(
  CommonDatabase db,
  _Collection collection,
  int now,
) {
  final map = <int, List<ImportReview>>{};
  final stmt = db.prepare(
    'SELECT cid, id, ease, type, factor FROM revlog ORDER BY cid, id',
  );
  try {
    final cursor = stmt.selectCursor();
    while (cursor.moveNext()) {
      final row = cursor.current;
      final cid = row['cid'] as int;
      final time = row['id'] as int;
      final kind = row['type'] as int;
      final factor = row['factor'] as int;
      if (time <= 0 || time > now) continue;
      if (kind == 4 && factor == 0) {
        map[cid]?.clear();
        continue;
      }
      var score = row['ease'] as int;
      if (kind < 0 ||
          kind > 3 ||
          (kind == 3 && factor == 0) ||
          score < 1 ||
          score > 4) {
        continue;
      }
      if (collection.schedulerVersion == 1 && (kind == 0 || kind == 2)) {
        score = switch (score) {
          2 => 3,
          3 => 4,
          _ => score,
        };
      }
      (map[cid] ??= []).add(ImportReview(time, score));
    }
  } finally {
    stmt.close();
  }
  return map;
}

List<ImportReview> _readReviews(
  CommonPreparedStatement? statement,
  _Collection collection,
  _Card card,
  int now,
) {
  if (statement == null ||
      card.reset ||
      !collection.reviewedCards.contains(card.id)) {
    return [];
  }
  final result = <ImportReview>[];
  final cursor = statement.selectCursor([card.id]);
  while (cursor.moveNext()) {
    final row = cursor.current;
    final time = row['id'] as int;
    final kind = row['type'] as int;
    final factor = row['factor'] as int;
    if (time <= 0 || time > now) continue;
    if (kind == 4 && factor == 0) result.clear(); // Anki 的“重置为新卡”。
    var score = row['ease'] as int;
    // 手动排期、无排期的筛选练习不是一次记忆观测。
    if (kind < 0 ||
        kind > 3 ||
        (kind == 3 && factor == 0) ||
        score < 1 ||
        score > 4) {
      continue;
    }
    if (collection.schedulerVersion == 1 && (kind == 0 || kind == 2)) {
      score = switch (score) {
        2 => 3,
        3 => 4,
        _ => score,
      };
    }
    result.add(ImportReview(time, score));
  }
  return result;
}

_Collection _readCollection(CommonDatabase db) {
  final tables = {
    for (final row in db.select(
      "SELECT name FROM sqlite_master WHERE type='table'",
    ))
      row['name'] as String,
  };
  if (!tables.contains('notes') || !tables.contains('cards')) {
    throw const FormatException('Anki 数据库缺少卡片表');
  }
  final columns = {
    for (final row in db.select('PRAGMA table_info(cards)')) row['name'],
  };
  final studiedSql = [
    if (columns.contains('type')) 'c.type!=0',
    if (columns.contains('reps')) 'c.reps>0',
  ].join(' OR ');
  final studied = studiedSql.isEmpty ? '0' : '($studiedSql)';
  final reset = columns.contains('type') ? 'c.type=0' : '0';
  final reviewedCards = <int>{};
  var reviewLogs = 0;
  if (tables.contains('revlog')) {
    for (final row in db.select(
      'SELECT cid, COUNT(*) n FROM revlog GROUP BY cid',
    )) {
      reviewedCards.add(row['cid'] as int);
      reviewLogs += row['n'] as int;
    }
  }
  // 用已内存聚合的 reviewedCards 判断卡片/笔记是否学过，避免每行 cards 触发无索引 `EXISTS (SELECT 1 FROM revlog WHERE cid=c.id)`。
  final noteCards = <int, (int, bool)>{};
  for (final row in db.select(
    'SELECT c.id, c.nid, $studied studied FROM cards c',
  )) {
    final cid = row['id'] as int;
    final nid = row['nid'] as int;
    final cardStudied = row['studied'] == 1 || reviewedCards.contains(cid);
    final prev = noteCards[nid];
    noteCards[nid] = prev == null
        ? (1, cardStudied)
        : (prev.$1 + 1, prev.$2 || cardStudied);
  }
  Object? schedulerVersion;
  if (tables.contains('config')) {
    final value = db
        .select("SELECT val FROM config WHERE key='schedVer'")
        .firstOrNull?['val'];
    schedulerVersion = value is Uint8List
        ? utf8.decode(value, allowMalformed: true)
        : value;
  } else if (tables.contains('col') &&
      db.select('PRAGMA table_info(col)').any((r) => r['name'] == 'conf')) {
    final conf = db.select('SELECT conf FROM col').firstOrNull?['conf'];
    if (conf is String && conf.trim().isNotEmpty) {
      try {
        final settings = jsonDecode(conf);
        if (settings is Map) schedulerVersion = settings['schedVer'];
      } on FormatException {
        // Deck contents remain usable without this optional legacy setting.
      }
    }
  }
  final types = <int, _NoteType>{};
  final decks = <int, String>{};
  if (tables.contains('notetypes')) {
    final fields = <int, List<String>>{};
    for (final row in db.select(
      'SELECT ntid, name FROM fields ORDER BY ntid, ord',
    )) {
      fields.putIfAbsent(row['ntid'] as int, () => []).add('${row['name']}');
    }
    final templates = <int, List<_Template>>{};
    for (final row in db.select(
      'SELECT ntid, ord, config FROM templates ORDER BY ntid, ord',
    )) {
      final config = _proto(row['config'] as Uint8List);
      templates
          .putIfAbsent(row['ntid'] as int, () => [])
          .add(
            _Template(
              row['ord'] as int,
              _string(config[1]),
              _string(config[2]),
            ),
          );
    }
    for (final row in db.select('SELECT id, config FROM notetypes')) {
      final id = row['id'] as int;
      final config = _proto(row['config'] as Uint8List);
      types[id] = _NoteType(
        cloze: config[1]?.firstOrNull == 1,
        fields: fields[id] ?? const [],
        templates: templates[id] ?? const [],
      );
    }
    for (final row in db.select('SELECT id, name FROM decks')) {
      decks[row['id'] as int] = '${row['name']}'.replaceAll('\x1f', '::');
    }
  } else {
    final col = db.select('SELECT models, decks FROM col').firstOrNull;
    if (col == null) throw const FormatException('Anki 数据库缺少牌组信息');
    final models = Map<String, dynamic>.from(jsonDecode(col['models']));
    for (final model in models.values.cast<Map>()) {
      final flds = [...(model['flds'] as List).cast<Map>()]
        ..sort((a, b) => (a['ord'] as int).compareTo(b['ord'] as int));
      types[int.parse('${model['id']}')] = _NoteType(
        cloze: model['type'] == 1,
        fields: [for (final f in flds) '${f['name']}'],
        templates: [
          for (final t in (model['tmpls'] as List).cast<Map>())
            _Template(t['ord'] as int, '${t['qfmt']}', '${t['afmt']}'),
        ],
      );
    }
    final deckMap = Map<String, dynamic>.from(jsonDecode(col['decks']));
    for (final deck in deckMap.values.cast<Map>()) {
      decks[int.parse('${deck['id']}')] = '${deck['name']}';
    }
  }
  Iterable<_Card> cards() sync* {
    final statement = db.prepare(
      'SELECT c.id, c.nid, c.ord, c.did, n.mid, n.flds, n.tags, '
      '$studied studied, $reset reset FROM cards c '
      'JOIN notes n ON n.id=c.nid ORDER BY c.nid, c.ord',
    );
    try {
      final cursor = statement.selectCursor();
      while (cursor.moveNext()) {
        final row = cursor.current;
        yield _Card(
          row['id'] as int,
          row['nid'] as int,
          row['ord'] as int,
          row['did'] as int,
          row['mid'] as int,
          '${row['flds']}'.split('\x1f'),
          '${row['tags']}'
              .split(RegExp(r'\s+'))
              .where((t) => t.isNotEmpty)
              .toList(),
          row['studied'] == 1,
          row['reset'] == 1,
        );
      }
    } finally {
      statement.close();
    }
  }

  return _Collection(
    types,
    decks,
    cards(),
    noteCards,
    reviewedCards,
    reviewLogs,
    num.tryParse('$schedulerVersion') == 1 ? 1 : 2,
  );
}

String _string(List<Object>? values) {
  final value = values?.firstOrNull;
  return value is Uint8List ? utf8.decode(value, allowMalformed: true) : '';
}

/// 最小 protobuf 读取：只区分 varint 与长度分隔字段，足够读取模板和媒体清单。
Map<int, List<Object>> _proto(Uint8List data) {
  final result = <int, List<Object>>{};
  var pos = 0;
  int? varint() {
    var value = 0;
    var shift = 0;
    while (pos < data.length) {
      final b = data[pos++];
      if (shift < 63) {
        value |= (b & 0x7f) << shift;
      }
      if (b < 0x80) return value;
      shift += 7;
      if (shift > 70) return null;
    }
    return null;
  }

  while (pos < data.length) {
    final key = varint();
    if (key == null || key < 0) return result;
    final field = key >> 3;
    switch (key & 7) {
      case 0:
        final v = varint();
        if (v == null) return result;
        result.putIfAbsent(field, () => []).add(v);
      case 1:
        if (data.length - pos < 8) return result;
        pos += 8;
      case 2:
        final length = varint();
        if (length == null || length < 0 || length > data.length - pos) {
          return result;
        }
        result
            .putIfAbsent(field, () => [])
            .add(Uint8List.sublistView(data, pos, pos + length));
        pos += length;
      case 5:
        if (data.length - pos < 4) return result;
        pos += 4;
      default:
        return result;
    }
  }
  return result;
}

/// 判断笔记字段是否包含 Anki 原生 Image Occlusion 遮挡标记。
bool _isAnkiImageOcclusion(Map<String, String> fields) =>
    fields.values.any((value) => _ankiImageOcclusionTag.hasMatch(value));

final _ankiImageOcclusionTag = RegExp(
  r'\{\{c(\d+)::image-occlusion:([a-zA-Z0-9_-]+):([^}]*)\}\}',
  caseSensitive: false,
);

final _ankiImgSrcAttr = RegExp(
  r'''<img\b[^>]*\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
  caseSensitive: false,
);

double? _parseOcclusionNumber(String? raw) {
  if (raw == null) return null;
  var value = raw.trim();
  if (value.isEmpty) return null;
  final percent = value.endsWith('%');
  if (percent) value = value.substring(0, value.length - 1).trim();
  final parsed = double.tryParse(value);
  if (parsed == null || !parsed.isFinite) return null;
  return percent ? parsed / 100.0 : parsed;
}

({double width, double height})? _polygonExtent(String? points) {
  if (points == null) return null;
  final vertices = points.trim().split(RegExp(r'\s+'));
  if (vertices.length < 3) return null;
  var minX = double.infinity, minY = double.infinity;
  var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
  for (final vertex in vertices) {
    final pair = vertex.split(',');
    if (pair.length != 2) return null;
    final x = _parseOcclusionNumber(pair[0]);
    final y = _parseOcclusionNumber(pair[1]);
    if (x == null || y == null) return null;
    minX = math.min(minX, x);
    minY = math.min(minY, y);
    maxX = math.max(maxX, x);
    maxY = math.max(maxY, y);
  }
  return (width: maxX - minX, height: maxY - minY);
}

/// Anki 模板与 HTML 字段转为卡片语法。
class AnkiHtml {
  AnkiHtml(this.resolveMedia);

  /// 文件名 → 媒体 ID；找不到时返回 null。
  final String? Function(String filename) resolveMedia;

  // 实例级不可预测令牌表，防止卡片原始 HTML 中的 `<mtts>` 触发碰撞崩溃或语法注入。
  final String _ttsNonce = math.Random().nextInt(0x7fffffff).toRadixString(36);
  final Map<String, String> _ttsTokens = <String, String>{};
  int _ttsSeq = 0;

  /// 将 Anki 原生 Image Occlusion 笔记转换为 Mecard 单卡分组 `[Mask#...]` 语法。
  String imageOcclusionCard(
    Map<String, String> fields, {
    void Function(String)? onWarning,
  }) {
    final rects = <ImageMaskRect>[];
    final occlusionFields = <String>{};
    for (final entry in fields.entries) {
      final matches = _ankiImageOcclusionTag.allMatches(entry.value).toList();
      if (matches.isEmpty) continue;
      occlusionFields.add(entry.key);
      for (final m in matches) {
        final group = normalizeMaskGroup(m[1]!);
        final shape = (m[2] ?? '').toLowerCase();
        if (shape != 'rect' && shape != 'ellipse' && shape != 'polygon') {
          continue;
        }
        var body = m[3] ?? '';
        final hintAt = body.indexOf('::');
        if (hintAt >= 0) body = body.substring(0, hintAt);
        final attrs = <String, String>{};
        for (final part in body.split(':')) {
          final eq = part.indexOf('=');
          if (eq <= 0) continue;
          attrs[part.substring(0, eq).trim().toLowerCase()] = part
              .substring(eq + 1)
              .trim();
        }
        final left = _parseOcclusionNumber(attrs['left'] ?? attrs['x'] ?? '0');
        final top = _parseOcclusionNumber(attrs['top'] ?? attrs['y'] ?? '0');
        var width = _parseOcclusionNumber(attrs['width'] ?? attrs['w']);
        var height = _parseOcclusionNumber(attrs['height'] ?? attrs['h']);
        if (shape == 'polygon') {
          // Anki 用 left/top 定位顶点外接框，移动多边形不会改写顶点。
          final extent = _polygonExtent(attrs['points']);
          width = extent?.width;
          height = extent?.height;
        } else if (shape == 'ellipse') {
          final rx = _parseOcclusionNumber(attrs['rx']);
          final ry = _parseOcclusionNumber(attrs['ry']);
          if (rx != null) width = rx * 2;
          if (ry != null) height = ry * 2;
        }
        if (left == null ||
            top == null ||
            width == null ||
            height == null ||
            width <= 0 ||
            height <= 0) {
          onWarning?.call('第 $group 组遮挡坐标无效，已跳过该区域');
          continue;
        }
        final x = left.clamp(0.0, 1.0);
        final y = top.clamp(0.0, 1.0);
        final w = (left + width).clamp(0.0, 1.0) - x;
        final h = (top + height).clamp(0.0, 1.0) - y;
        if (w <= 0 || h <= 0) {
          onWarning?.call('第 $group 组遮挡在图片范围外，已跳过该区域');
          continue;
        }
        rects.add(ImageMaskRect(group: group, x: x, y: y, width: w, height: h));
      }
    }
    if (rects.isEmpty) return '';

    String? imageField;
    String? imageName;
    final candidates = [
      ...fields.entries.where(
        (e) =>
            !occlusionFields.contains(e.key) &&
            e.key.toLowerCase().contains('image'),
      ),
      ...fields.entries.where(
        (e) =>
            !occlusionFields.contains(e.key) &&
            !e.key.toLowerCase().contains('image'),
      ),
    ];
    for (final entry in candidates) {
      final match = _ankiImgSrcAttr.firstMatch(entry.value);
      if (match != null) {
        final rawSrc = _decodeEntities(match[1] ?? match[2] ?? match[3] ?? '');
        if (rawSrc.isNotEmpty) {
          imageField = entry.key;
          imageName = rawSrc;
          break;
        }
      }
    }
    if (imageName == null) return '';

    final decoded = _decodeUri(imageName);
    final mediaId =
        resolveMedia(decoded) ??
        (decoded != imageName ? resolveMedia(imageName) : null);
    final maskMarkup = mediaId == null
        ? escapeCardSyntax('[图片 $decoded]')
        : ImageMaskData(mediaId: mediaId, rects: rects).toMarkup();

    final frontParts = <String>[];
    final backParts = <String>[];
    for (final entry in fields.entries) {
      if (occlusionFields.contains(entry.key)) continue;
      if (entry.key == imageField) continue;
      final lower = entry.key.trim().toLowerCase();
      if (lower == 'toggle masks' || lower == 'toggle' || lower == 'mask') {
        continue;
      }
      final converted = convert(entry.value);
      if (converted.isEmpty) continue;
      if (lower == 'header' || lower == 'title' || lower == 'question') {
        frontParts.add(converted);
      } else {
        backParts.add(converted);
      }
    }

    frontParts.add(maskMarkup);
    final front = frontParts.join('\n');
    if (backParts.isEmpty) return front;
    return '$front\n---\n${backParts.join('\n\n')}';
  }

  String card(
    String question,
    String answer,
    Map<String, String> fields, {
    List<String> tags = const [],
    String deck = '',
  }) {
    final front = convert(render(question, fields, tags: tags, deck: deck));
    var renderedBack = render(
      answer.replaceAll(_ankiFrontSideRe, '').replaceAll(_ankiClozeFieldRe, ''),
      fields,
      tags: tags,
      deck: deck,
      revealed: true,
    );
    final answerRule = _ankiAnswerRuleRe.firstMatch(renderedBack);
    // 有些模板直接重写正面字段，而不是使用 {{FrontSide}}。
    // 只在答案线前完整重复题面时移除，保留其他答案说明。
    if (answerRule != null &&
        convert(renderedBack.substring(0, answerRule.start)) == front) {
      renderedBack = renderedBack.substring(answerRule.end);
    }
    final back = convert(renderedBack);
    if (back.isEmpty || back == front) return front;
    if (front.isEmpty && question.contains('cloze-only')) {
      return '回忆挖空内容\n---\n$back';
    }
    return front.isEmpty ? back : '$front\n---\n$back';
  }

  String render(
    String template,
    Map<String, String> fields, {
    List<String> tags = const [],
    String deck = '',
    bool revealed = false,
  }) {
    String? value(String name) => switch (name) {
      'Tags' => tags.join(' '),
      'Deck' => deck,
      'Subdeck' => deck.split('::').last,
      _ => fields[name],
    };
    var text = template;
    for (var guard = 0; guard < 20 && _ankiSectionRe.hasMatch(text); guard++) {
      text = text.replaceAllMapped(_ankiSectionRe, (m) {
        final filled = _stripHtml(value(m[2]!) ?? '').trim().isNotEmpty;
        return (m[1] == '#') == filled ? m[3]! : '';
      });
    }
    text = text.replaceAllMapped(_ankiFieldRe, (m) {
      final parts = m[1]!.split(':').map((p) => p.trim()).toList();
      final content = value(parts.last) ?? '';
      final filters = parts.sublist(0, parts.length - 1);
      if (filters.contains('type') || filters.contains('tts-voices')) {
        return '';
      }
      final tts = filters.where((f) => f.startsWith('tts ')).firstOrNull;
      if (tts != null) {
        return _tts(
          tts.substring(4),
          content,
          clozeOnly: filters.contains('cloze-only'),
          revealed: revealed,
        );
      }
      if (filters.contains('cloze')) return _cloze(content);
      if (filters.contains('text')) return _stripHtml(content);
      return content;
    });
    return text.replaceAllMapped(
      _ankiTtsTagRe,
      (m) => _tts(m[1]!, m[2]!, revealed: revealed),
    );
  }

  String _tts(
    String options,
    String content, {
    bool clozeOnly = false,
    bool revealed = false,
  }) {
    final spoken = clozeOnly
        ? (revealed
              ? _ankiClozeInlineRe
                    .allMatches(content)
                    .map((m) => m[1]!)
                    .join('，')
              : '')
        : content.replaceAllMapped(
            _ankiClozeInlineRe,
            (m) => revealed ? m[1]! : '，挖空，',
          );
    final plain = _stripHtml(spoken.replaceAll(_ankiSoundTagRe, '')).trim();
    if (plain.isEmpty) return '';
    final language =
        _ankiTtsLangRe.firstMatch(options)?[1] ??
        options.split(_ankiWhitespaceRe).first;
    final speed = double.tryParse(
      _ankiTtsSpeedRe.firstMatch(options)?[1] ?? '',
    );
    final voices = _ankiTtsVoicesRe.firstMatch(options)?[1];
    final params = [
      'lang/${language.replaceAll('_', '-')}',
      if (speed != null && speed.isFinite && speed > 0)
        'speed/${speed.clamp(.2, 3)}',
      if (voices != null)
        'voices/${voices.split(',').map(Uri.encodeComponent).join('|')}',
    ];
    final source =
        '[Speak#${params.join(',')}#${escapeAnswerLines(escapeCardSyntax(plain))}]';
    final token = '${_ttsNonce}_${_ttsSeq++}';
    _ttsTokens[token] = source;
    return '<mtts data="$token">';
  }

  /// {{c1::答案::提示}} → 占位符，HTML 转换后再变成 [F#1#答案]。
  String _cloze(String text) {
    if (!text.contains('{{c')) return text;
    final out = StringBuffer();
    var pos = 0;
    while (pos < text.length) {
      Match? m;
      for (final candidate in _ankiClozeHeaderRe.allMatches(text, pos)) {
        m = candidate;
        break;
      }
      if (m == null) {
        out.write(text.substring(pos));
        break;
      }
      final start = m.start;
      out.write(text.substring(pos, start));
      final bodyStart = m.end;
      var i = bodyStart;
      var braceDepth = 0;
      int? closeAt;
      while (i < text.length) {
        if (text[i] == '\\' && i + 1 < text.length) {
          i += 2;
          continue;
        }
        if (text[i] == '{') {
          braceDepth++;
          i++;
          continue;
        }
        if (text[i] == '}') {
          if (braceDepth == 0 && i + 1 < text.length && text[i + 1] == '}') {
            closeAt = i;
            break;
          }
          if (braceDepth > 0) braceDepth--;
          i++;
          continue;
        }
        i++;
      }
      if (closeAt == null) {
        out.write(text.substring(start));
        break;
      }
      var body = text.substring(bodyStart, closeAt);
      // 去掉末尾可选 ::提示（忽略花括号内部的 ::）
      var depth = 0;
      for (var k = 0; k + 1 < body.length; k++) {
        if (body[k] == '\\') {
          k++;
          continue;
        }
        if (body[k] == '{') {
          depth++;
        } else if (body[k] == '}' && depth > 0) {
          depth--;
        } else if (depth == 0 && body[k] == ':' && body[k + 1] == ':') {
          body = body.substring(0, k);
          break;
        }
      }
      out.write('\u0001${m[1]}\u0002${_cleanClozeBody(body)}\u0003');
      pos = closeAt + 2;
    }
    return out.toString();
  }

  /// 清理挖空内部 HTML，同时完整保留 Anki / 卡片标签 / Markdown 公式并规范为 `\(...\)` / `\[...\]`。
  String _cleanClozeBody(String html) {
    final result = StringBuffer();
    var pos = 0;
    var last = 0;
    while (pos < html.length) {
      final m = _matchImportMath(html, pos, allowInlineE: true);
      if (m != null) {
        result.write(_stripHtml(html.substring(last, pos)));
        final tex = _cleanMathBody(m.body);
        if (tex.isNotEmpty) {
          result.write(m.inline ? '\\($tex\\)' : '\\[$tex\\]');
        }
        pos = m.end;
        last = pos;
        continue;
      }
      pos++;
    }
    result.write(_stripHtml(html.substring(last)));
    return result.toString().trim();
  }

  String convert(String html) {
    var source = html
        // 在清理普通 <script> 之前先提取旧版 MathJax <script type="math/tex"> 公式
        .replaceAllMapped(_ankiMathScriptRe, (m) {
          final mode = (m[1] ?? '').toLowerCase();
          final body = m[2] ?? '';
          return mode.contains('display') ? '\\[$body\\]' : '\\($body\\)';
        })
        .replaceAll(_ankiStyleScriptRe, '')
        .replaceAll(_ankiHtmlCommentRe, '')
        .replaceAllMapped(_ankiSoundCaptureRe, (m) {
          final name = m[1]!.replaceAll('"', '&quot;');
          return '<maudio src="$name">';
        });
    // 在 HTML 标签切分之前保护所有 Anki / 卡片标签 / Markdown 公式，避免 `<` `>` 比较符和 `<br>` 破坏公式。
    final mathTokens = <({String tex, bool inline})>[];
    source = _protectMath(source, mathTokens);
    final out = StringBuffer();
    var outEndsWithNewline = false;
    void writeOut(String value) {
      if (value.isEmpty) return;
      out.write(value);
      outEndsWithNewline = value.codeUnitAt(value.length - 1) == 0x0A;
    }

    final styles = <({String tag, List<String> codes})>[];
    final pending = StringBuffer();
    // <audio> 内的多个 <source> 只取第一个可用文件，标签内的回退文字不显示。
    var insideAudio = false, audioResolved = false;
    String? audioMissing;
    void flushText() {
      if (pending.isEmpty) return;
      final active = <String>{for (final entry in styles) ...entry.codes};
      writeOut(_styled(pending.toString(), active));
      pending.clear();
    }

    void newline() {
      flushText();
      writeOut('\n');
    }

    for (final token in _ankiHtmlTokenRe.allMatches(source)) {
      final t = token[0]!;
      if (!t.startsWith('<') || t == '<') {
        if (insideAudio) continue;
        pending.write(_decodeEntities(t.replaceAll(_ankiLineBreakWsRe, ' ')));
        continue;
      }
      final tag = _ankiHtmlTagNameRe.firstMatch(t)?[1]?.toLowerCase();
      final closing = t.startsWith('</');
      switch (tag) {
        case 'mmath' || 'mmathb':
          final idx = int.tryParse(_ankiMathIdxRe.firstMatch(t)?[1] ?? '');
          if (!closing && idx != null && idx < mathTokens.length) {
            final item = mathTokens[idx];
            if (item.inline) {
              flushText();
              writeOut('\\(${item.tex}\\)');
            } else {
              newline();
              writeOut('\\[${item.tex}\\]');
              newline();
            }
          }
        case 'mtts':
          final data = _ankiTtsDataRe.firstMatch(t)?[1];
          final resolved = data == null ? null : _ttsTokens[data];
          if (!closing && resolved != null) {
            newline();
            writeOut(resolved);
            newline();
          }
        case 'br':
          newline();
        case 'div' ||
            'p' ||
            'li' ||
            'tr' ||
            'h1' ||
            'h2' ||
            'h3' ||
            'h4' ||
            'h5' ||
            'h6' ||
            'ul' ||
            'ol' ||
            'table' ||
            'blockquote' ||
            'hr':
          newline();
        case 'b' ||
            'strong' ||
            'i' ||
            'em' ||
            'u' ||
            's' ||
            'del' ||
            'strike' ||
            'sup' ||
            'sub' ||
            'mark' ||
            'code':
          final code = switch (tag) {
            'b' || 'strong' => 'B',
            'i' || 'em' => 'I',
            'u' => 'U',
            's' || 'del' || 'strike' => 'S',
            'sup' => 'up',
            'sub' => 'down',
            'mark' => '!!fff59d',
            _ => 'C',
          };
          flushText();
          if (closing) {
            for (var i = styles.length - 1; i >= 0; i--) {
              if (styles[i].tag == tag) {
                styles.removeAt(i);
                break;
              }
            }
          } else {
            styles.add((tag: tag!, codes: [code]));
          }
        case 'font' || 'span':
          flushText();
          if (closing) {
            for (var i = styles.length - 1; i >= 0; i--) {
              if (styles[i].tag == tag) {
                styles.removeAt(i);
                break;
              }
            }
          } else {
            final codes = _extractHtmlInlineStyles(t);
            if (codes.isNotEmpty) {
              styles.add((tag: tag!, codes: codes));
            }
          }
        case 'td' || 'th':
          if (!closing) {
            flushText();
            if (!outEndsWithNewline && out.isNotEmpty) {
              writeOut(' ');
            }
          }
        case 'img' || 'maudio' || 'audio' || 'source':
          if (tag == 'audio') {
            if (closing &&
                insideAudio &&
                !audioResolved &&
                audioMissing != null) {
              flushText();
              writeOut(escapeCardSyntax('[音频缺失 $audioMissing]'));
            }
            insideAudio = !closing && !t.endsWith('/>');
            audioResolved = false;
            audioMissing = null;
          }
          if (closing) break;
          if (tag == 'source' && (!insideAudio || audioResolved)) break;
          final src = _ankiSrcAttrRe.firstMatch(t);
          final name = src == null
              ? null
              : _decodeEntities(src[1] ?? src[2] ?? src[3] ?? '');
          if (name == null || name.isEmpty) break;
          final decoded = _decodeUri(name);
          final id =
              resolveMedia(decoded) ??
              (decoded != name ? resolveMedia(name) : null);
          if (insideAudio && id == null) {
            audioMissing ??= decoded;
            break;
          }
          if (insideAudio) audioResolved = true;
          flushText();
          final audio = tag != 'img';
          writeOut(
            id == null
                ? escapeCardSyntax('[${audio ? '音频缺失' : '图片'} $decoded]')
                : audio
                ? '\n[Audio#ID/$id#${escapeCardSyntax(decoded)}]\n'
                : '\n[Pic#ID/$id#]\n',
          );
      }
    }
    flushText();
    return out
        .toString()
        .split('\n')
        .map((line) => line.trimRight())
        .join('\n')
        .replaceAll(_ankiMultiNewlinesRe, '\n\n')
        .trim();
  }

  String _styled(String text, Set<String> styles) {
    final result = StringBuffer();
    final params = <String>[
      for (final s in const ['B', 'I', 'U', 'S', 'C', 'up', 'down'])
        if (styles.contains(s)) s,
      for (final s in styles)
        if (s.startsWith('!')) s,
    ];
    var last = 0;
    void plain(String value) {
      if (value.isEmpty) return;
      final escaped = escapeAnswerLines(_math(value));
      // 避免把仅含块级公式或嵌套同级样式的片段重复包裹
      result.write(
        params.isEmpty ||
                value.trim().isEmpty ||
                escaped.contains('[E##') ||
                escaped.contains(r'\(') ||
                escaped.contains(r'\[') ||
                _cardInlineTagHeader.hasMatch(escaped)
            ? escaped
            : '[T#${params.join(',')}#$escaped]',
      );
    }

    for (final m in _ankiClozePlaceholderRe.allMatches(text)) {
      plain(text.substring(last, m.start));
      result.write('[F#${m[1]}#${_escapeClozeContent(m[2]!)}]');
      last = m.end;
    }
    plain(text.substring(last));
    final out = result.toString();
    return out.contains('\u0001') ||
            out.contains('\u0002') ||
            out.contains('\u0003')
        ? out.replaceAll(_ankiClozeMarkerCharsRe, '')
        : out;
  }

  /// 保护挖空内部的公式定界符与卡片语法标签，只转义其余普通中括号。
  String _escapeClozeContent(String body) {
    final result = StringBuffer();
    var pos = 0;
    var last = 0;
    while (pos < body.length) {
      final m = _matchImportMath(body, pos, allowInlineE: true);
      if (m != null) {
        result.write(_escapePreservingCardTags(body.substring(last, pos)));
        final tex = _cleanMathBody(m.body);
        if (tex.isNotEmpty) {
          result.write(m.inline ? '\\($tex\\)' : '\\[$tex\\]');
        }
        pos = m.end;
        last = pos;
        continue;
      }
      pos++;
    }
    result.write(_escapePreservingCardTags(body.substring(last)));
    return result.toString();
  }

  /// 跳过已转换的挖空占位符，在 HTML 切分前提取全部 Anki / 卡片标签 / Markdown 公式。
  String _protectMath(
    String html,
    List<({String tex, bool inline})> mathTokens,
  ) {
    final out = StringBuffer();
    var pos = 0;
    var last = 0;
    while (pos < html.length) {
      if (html[pos] == '\u0001') {
        final close = html.indexOf('\u0003', pos);
        if (close > pos) {
          pos = close + 1;
          continue;
        }
      }
      final m = _matchImportMath(html, pos);
      if (m != null) {
        out.write(html.substring(last, pos));
        final tex = _cleanMathBody(m.body);
        if (tex.isNotEmpty) {
          final index = mathTokens.length;
          mathTokens.add((tex: tex, inline: m.inline));
          out.write(m.inline ? '<mmath i="$index">' : '<mmathb i="$index">');
        }
        pos = m.end;
        last = pos;
        continue;
      }
      pos++;
    }
    out.write(html.substring(last));
    return out.toString();
  }

  /// 清理 Anki 公式内混入的 HTML 换行/排版标签并解码实体，保留 `<` `>` 比较符与内嵌挖空。
  String _cleanMathBody(String raw) {
    final s = raw
        // 公式内部嵌套的挖空占位还原为 [F#组号#答案]
        .replaceAllMapped(_ankiClozePlaceholderRe, (m) => '[F#${m[1]}#${m[2]}]')
        .replaceAll(_ankiBrTagRe, '\n')
        .replaceAll(_ankiBlockCloseTagRe, '\n')
        // 只清除已知 HTML 标签，避免误伤公式里的 `a < b > c`。
        .replaceAll(_ankiKnownHtmlTagRe, '');
    return _decodeEntities(s).trim();
  }

  /// 将 Anki / 卡片标签 / Markdown 公式转为标准公式定界符，保留合法卡片标签，仅转义其余普通中括号。
  String _math(String text) {
    final result = StringBuffer();
    var pos = 0;
    var last = 0;
    while (pos < text.length) {
      final m = _matchImportMath(text, pos);
      if (m != null) {
        result.write(_escapePreservingCardTags(text.substring(last, pos)));
        final tex = _cleanMathBody(m.body);
        if (tex.isNotEmpty) {
          result.write(m.inline ? '\\($tex\\)' : '\n\\[$tex\\]\n');
        }
        pos = m.end;
        last = pos;
        continue;
      }
      pos++;
    }
    result.write(_escapePreservingCardTags(text.substring(last)));
    return result.toString();
  }
}

typedef _ImportMathMatch = ({String body, bool inline, int end});

final _cardInlineTagHeader = RegExp(r'\[(T|P|F|Choice)#([^\n#]*)#');
final _bracketFormulaHeader = RegExp(r'\[E#([^\n#]*)#');
final _escapedBracketFormulaInAnki = RegExp(r'^E#([^\n#]*)#');
final _ankiLegacyOpenTag = RegExp(r'\[(\$\$|\$|latex)\]', caseSensitive: false);
final _ankiLegacyCloseDollar = RegExp(r'\[/\$\]');
final _ankiLegacyCloseDoubleDollar = RegExp(r'\[/\$\$\]');
final _ankiLegacyCloseLatex = RegExp(r'\[/latex\]', caseSensitive: false);
final _ankiMathjaxTag = RegExp(
  r'<anki-mathjax\b([^>]*)>',
  caseSensitive: false,
);
final _ankiMathjaxClose = RegExp(r'</anki-mathjax>', caseSensitive: false);
final _ankiMathjaxBlockAttr = RegExp(
  r'''\bblock\s*=\s*(?:"true"|'true'|true\b)''',
  caseSensitive: false,
);
final _importInlineMathSignal = RegExp(r'[\\^_=+\-*/<>()\[\]{}|]');
final _ankiFrontSideRe = RegExp(r'\{\{\s*FrontSide\s*\}\}');
final _ankiClozeFieldRe = RegExp(r'\{\{\s*cloze:[^}]+\}\}');
final _ankiAnswerRuleRe = RegExp(
  r'''<hr\b[^>]*\sid\s*=\s*(?:"answer"|'answer'|answer(?=[\s/>]))[^>]*>''',
  caseSensitive: false,
);
final _ankiSectionRe = RegExp(
  r'\{\{([#^])\s*([^}]+?)\s*\}\}([\s\S]*?)\{\{/\s*\2\s*\}\}',
);
final _ankiFieldRe = RegExp(r'\{\{([^#^/{}][^{}]*?)\}\}');
final _ankiTtsTagRe = RegExp(
  r'\[anki:tts\s+([^\]]+)\]([\s\S]*?)\[/anki:tts\]',
  caseSensitive: false,
);
final _ankiClozeInlineRe = RegExp(r'\{\{c\d+::([\s\S]*?)(?:::[^{}]*?)?\}\}');
final _ankiSoundTagRe = RegExp(r'\[sound:[^\]]*\]', caseSensitive: false);
final _ankiSoundCaptureRe = RegExp(r'\[sound:([^\]]+)\]', caseSensitive: false);
final _ankiTtsLangRe = RegExp(r'(?:^|\s)lang=([^\s]+)');
final _ankiTtsSpeedRe = RegExp(r'(?:^|\s)speed=([^\s]+)');
final _ankiTtsVoicesRe = RegExp(r'(?:^|\s)voices=([^\s]+)');
final _ankiWhitespaceRe = RegExp(r'\s+');
final _ankiClozeHeaderRe = RegExp(r'\{\{c(\d+)::');
final _ankiMathScriptRe = RegExp(
  r'''<script\b[^>]*type\s*=\s*["']?math/tex([^"'>]*)["']?[^>]*>([\s\S]*?)</script>''',
  caseSensitive: false,
);
final _ankiStyleScriptRe = RegExp(
  r'<(style|script)[^>]*>[\s\S]*?</\1>',
  caseSensitive: false,
);
final _ankiHtmlCommentRe = RegExp(r'<!--[\s\S]*?-->');
final _ankiHtmlTokenRe = RegExp(r'<[^>]*>|[^<]+|<');
final _ankiLineBreakWsRe = RegExp(r'\s*\n\s*');
final _ankiHtmlTagNameRe = RegExp(r'^</?\s*([a-zA-Z0-9]+)');
final _ankiMathIdxRe = RegExp(r'i="(\d+)"');
final _ankiTtsDataRe = RegExp(r'data="([A-Za-z0-9_=-]+)"');
final _ankiSrcAttrRe = RegExp(
  r'''src\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
  caseSensitive: false,
);
final _ankiMultiNewlinesRe = RegExp(r'\n{3,}');
final _ankiClozePlaceholderRe = RegExp('\u0001(\\d+)\u0002([\\s\\S]*?)\u0003');
final _ankiClozeMarkerCharsRe = RegExp('[\u0001\u0002\u0003]');
final _ankiBrTagRe = RegExp(r'<br\s*/?>', caseSensitive: false);
final _ankiBlockCloseTagRe = RegExp(r'</(?:div|p|li)>', caseSensitive: false);
final _ankiKnownHtmlTagRe = RegExp(
  r'</?(?:div|p|span|b|strong|i|em|u|sub|sup|font|small|big|center|li|ul|ol)(?:\s+[^>]*)?>',
  caseSensitive: false,
);
final _ankiStandaloneBreakTagRe = RegExp(
  r'<(?:br|div|p|li|tr|td|th|center|/div|/p|/li)\b[^>]*>',
  caseSensitive: false,
);
final _ankiCssHex6Re = RegExp(r'^#([0-9a-f]{6})$');
final _ankiCssHex3Re = RegExp(r'^#([0-9a-f])([0-9a-f])([0-9a-f])$');
final _ankiCssRgbRe = RegExp(
  r'^rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})',
);
final _ankiColorAttrRe = RegExp(
  r'''\bcolor\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
  caseSensitive: false,
);
final _ankiStyleAttrRe = RegExp(
  r'''\bstyle\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  caseSensitive: false,
);
final _ankiAnyTagRe = RegExp(r'<[^>]*>');
final _ankiHtmlEntityRe = RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);');

int _findRegExpStart(RegExp pattern, String s, int from) {
  for (final m in pattern.allMatches(s, from)) {
    return m.start;
  }
  return -1;
}

bool _importEvenSlashes(String s, int index) {
  var count = 0;
  for (var i = index - 1; i >= 0 && s[i] == '\\'; i--) {
    count++;
  }
  return count.isEven;
}

int? _findBalancedSquare(String s, int contentStart) {
  var i = contentStart;
  var depth = 1;
  while (i < s.length) {
    final ch = s[i];
    if (ch == '\\' &&
        i + 1 < s.length &&
        (s[i + 1] == '[' || s[i + 1] == ']')) {
      i += 2;
      continue;
    }
    if (ch == '[') depth++;
    if (ch == ']') {
      depth--;
      if (depth == 0) return i;
    }
    i++;
  }
  return null;
}

/// 判断 `[E##...]` 在 HTML/文本中是否独占一行（周围仅空白或块级换行标签）。
bool _isStandaloneInHtml(String s, int start, int end) {
  final beforeLine = s.lastIndexOf('\n', start == 0 ? 0 : start - 1);
  var before = s.substring(beforeLine < 0 ? 0 : beforeLine + 1, start);
  before = before.replaceAll(_ankiStandaloneBreakTagRe, '\n');
  final lastNl = before.lastIndexOf('\n');
  if (lastNl >= 0) before = before.substring(lastNl + 1);
  final afterLine = s.indexOf('\n', end);
  var after = s.substring(end, afterLine < 0 ? s.length : afterLine);
  after = after.replaceAll(_ankiStandaloneBreakTagRe, '\n');
  final firstNl = after.indexOf('\n');
  if (firstNl >= 0) after = after.substring(0, firstNl);
  return before.trim().isEmpty && after.trim().isEmpty;
}

/// 在导入文本/HTML 中识别所有主流公式语法：
/// Anki `\(...\)` / `\[...\]` / `[$]...[/$]` / `[$$]...[/$$]` / `[latex]...[/latex]` / `<anki-mathjax>`、
/// 方括号 `[E#...#...]`、以及 Markdown/Obsidian `$$...$$` / `$...$`。
_ImportMathMatch? _matchImportMath(
  String s,
  int pos, {
  bool allowInlineE = false,
}) {
  if (pos >= s.length) return null;
  final ch = s[pos];
  if (ch == '\\' && pos + 1 < s.length && _importEvenSlashes(s, pos)) {
    final next = s[pos + 1];
    if (next == '(') {
      var i = pos + 2;
      while (i + 1 < s.length) {
        final at = s.indexOf(r'\)', i);
        if (at < 0) return null;
        if (_importEvenSlashes(s, at)) {
          return (body: s.substring(pos + 2, at), inline: true, end: at + 2);
        }
        i = at + 2;
      }
      return null;
    }
    if (next == '[') {
      var i = pos + 2;
      while (i + 1 < s.length) {
        final at = s.indexOf(r'\]', i);
        if (at < 0) return null;
        if (_importEvenSlashes(s, at)) {
          var body = s.substring(pos + 2, at);
          var inline = false;
          // 兼容被预转义的 `\[E##...\]`
          final formula = _escapedBracketFormulaInAnki.matchAsPrefix(body);
          if (formula != null) {
            final params = formula[1]!.isEmpty
                ? const <String>[]
                : formula[1]!.split(',');
            body = body
                .substring(formula.end)
                .replaceAll(r'\[', '[')
                .replaceAll(r'\]', ']');
            inline =
                allowInlineE ||
                params.contains('inline') ||
                (!params.contains('block') &&
                    !body.contains('\n') &&
                    !_isStandaloneInHtml(s, pos, at + 2));
          }
          return (body: body, inline: inline, end: at + 2);
        }
        i = at + 2;
      }
      return null;
    }
  }
  if (ch == '[') {
    final open = _ankiLegacyOpenTag.matchAsPrefix(s, pos);
    if (open != null) {
      final tag = open[1]!.toLowerCase();
      final closeRe = switch (tag) {
        r'$' => _ankiLegacyCloseDollar,
        r'$$' => _ankiLegacyCloseDoubleDollar,
        _ => _ankiLegacyCloseLatex,
      };
      final close = _findRegExpStart(closeRe, s, open.end);
      if (close < 0) return null;
      return (
        body: s.substring(open.end, close),
        inline: tag == r'$',
        end: close + tag.length + 3,
      );
    }
    final formula = _bracketFormulaHeader.matchAsPrefix(s, pos);
    if (formula != null && _importEvenSlashes(s, pos)) {
      final close = _findBalancedSquare(s, formula.end);
      if (close != null) {
        final params = formula[1]!.isEmpty
            ? const <String>[]
            : formula[1]!.split(',');
        final body = s.substring(formula.end, close);
        final inline =
            allowInlineE ||
            params.contains('inline') ||
            (!params.contains('block') &&
                !body.contains('\n') &&
                !_isStandaloneInHtml(s, pos, close + 1));
        return (body: body, inline: inline, end: close + 1);
      }
    }
  }
  if (ch == '<') {
    final open = _ankiMathjaxTag.matchAsPrefix(s, pos);
    if (open != null) {
      const closeLen = '</anki-mathjax>'.length;
      final close = _findRegExpStart(_ankiMathjaxClose, s, open.end);
      if (close < 0) return null;
      final isBlock = _ankiMathjaxBlockAttr.hasMatch(open[1] ?? '');
      return (
        body: s.substring(open.end, close),
        inline: !isBlock,
        end: close + closeLen,
      );
    }
  }
  if (ch == r'$' && _importEvenSlashes(s, pos)) {
    if (pos + 1 < s.length && s[pos + 1] == r'$') {
      var i = pos + 2;
      while (i + 1 < s.length) {
        final at = s.indexOf(r'$$', i);
        if (at < 0) return null;
        if (_importEvenSlashes(s, at)) {
          final body = s.substring(pos + 2, at);
          if (body.trim().isEmpty) return null;
          return (body: body, inline: false, end: at + 2);
        }
        i = at + 2;
      }
      return null;
    }
    if (pos + 1 < s.length && !' \t\n\r'.contains(s[pos + 1])) {
      for (var i = pos + 1; i < s.length; i++) {
        final c = s[i];
        if (c == '\n' || c == '\r') return null;
        if (c == r'$' && _importEvenSlashes(s, i)) {
          if (i + 1 < s.length && s[i + 1] == r'$') return null;
          if (' \t\r'.contains(s[i - 1])) return null;
          if (i + 1 < s.length &&
              s.codeUnitAt(i + 1) >= 0x30 &&
              s.codeUnitAt(i + 1) <= 0x39) {
            return null;
          }
          final body = s.substring(pos + 1, i);
          if (body.isEmpty) return null;
          if (body.codeUnitAt(0) >= 0x30 &&
              body.codeUnitAt(0) <= 0x39 &&
              body.contains(' ') &&
              !_importInlineMathSignal.hasMatch(body)) {
            return null;
          }
          return (body: body, inline: true, end: i + 1);
        }
      }
    }
  }
  return null;
}

/// 保留已有的合法卡片语法标签（`[T#...]` / `[P#...]` / `[F#...]` / `[Choice#...]`），
/// 仅对普通中括号（如 `[1]`、`[n.]`）执行转义。
String _escapePreservingCardTags(String text) {
  if (!text.contains('[')) return text;
  final out = StringBuffer();
  var pos = 0;
  var last = 0;
  while (pos < text.length) {
    if (text[pos] == '[') {
      final m = _cardInlineTagHeader.matchAsPrefix(text, pos);
      if (m != null) {
        final close = _findBalancedSquare(text, m.end);
        if (close != null) {
          out.write(escapeCardSyntax(text.substring(last, pos)));
          out.write(text.substring(pos, close + 1));
          pos = close + 1;
          last = pos;
          continue;
        }
      }
    }
    pos++;
  }
  out.write(escapeCardSyntax(text.substring(last)));
  return out.toString();
}

const _namedHtmlColors = <String, String>{
  'red': 'e53935',
  'crimson': 'dc143c',
  'blue': '1e88e5',
  'navy': '1565c0',
  'green': '43a047',
  'orange': 'fb8c00',
  'purple': '8e24aa',
  'teal': '00897b',
  'brown': '6d4c41',
  'gray': '757575',
  'grey': '757575',
  'yellow': 'fff59d',
  'pink': 'd81b60',
};

String? _parseCssHexColor(String raw) {
  final s = raw.trim().toLowerCase();
  final hex6 = _ankiCssHex6Re.firstMatch(s);
  if (hex6 != null) return hex6[1];
  final hex3 = _ankiCssHex3Re.firstMatch(s);
  if (hex3 != null) {
    return '${hex3[1]}${hex3[1]}${hex3[2]}${hex3[2]}${hex3[3]}${hex3[3]}';
  }
  final rgb = _ankiCssRgbRe.firstMatch(s);
  if (rgb != null) {
    final r = int.parse(rgb[1]!)
        .clamp(0, 255)
        .toRadixString(16)
        .padLeft(2, '0');
    final g = int.parse(rgb[2]!)
        .clamp(0, 255)
        .toRadixString(16)
        .padLeft(2, '0');
    final b = int.parse(rgb[3]!)
        .clamp(0, 255)
        .toRadixString(16)
        .padLeft(2, '0');
    return '$r$g$b';
  }
  return _namedHtmlColors[s];
}

List<String> _extractHtmlInlineStyles(String openTag) {
  final codes = <String>[];
  final colorAttr = _ankiColorAttrRe.firstMatch(openTag);
  if (colorAttr != null) {
    final hex = _parseCssHexColor(
      colorAttr[1] ?? colorAttr[2] ?? colorAttr[3] ?? '',
    );
    if (hex != null) codes.add('!$hex');
  }
  final styleAttr = _ankiStyleAttrRe.firstMatch(openTag);
  if (styleAttr != null) {
    final style = styleAttr[1] ?? styleAttr[2] ?? '';
    for (final decl in style.split(';')) {
      final colon = decl.indexOf(':');
      if (colon <= 0) continue;
      final prop = decl.substring(0, colon).trim().toLowerCase();
      final val = decl.substring(colon + 1).trim();
      if (prop == 'color') {
        final hex = _parseCssHexColor(val);
        if (hex != null &&
            !codes.any((c) => c.startsWith('!') && !c.startsWith('!!'))) {
          codes.add('!$hex');
        }
      } else if (prop == 'background-color' || prop == 'background') {
        final hex = _parseCssHexColor(val);
        if (hex != null && !codes.any((c) => c.startsWith('!!'))) {
          codes.add('!!$hex');
        }
      } else if (prop == 'font-weight' &&
          (val.toLowerCase().contains('bold') ||
              (int.tryParse(val) ?? 0) >= 600)) {
        if (!codes.contains('B')) codes.add('B');
      } else if (prop == 'font-style' && val.toLowerCase().contains('italic')) {
        if (!codes.contains('I')) codes.add('I');
      } else if (prop == 'text-decoration') {
        final lower = val.toLowerCase();
        if (lower.contains('underline') && !codes.contains('U')) codes.add('U');
        if (lower.contains('line-through') && !codes.contains('S')) {
          codes.add('S');
        }
      }
    }
  }
  return codes;
}

String _stripHtml(String html) => _decodeEntities(
  html.contains('<')
      ? html.replaceAll(_ankiBrTagRe, '\n').replaceAll(_ankiAnyTagRe, '')
      : html,
);

String _decodeUri(String value) {
  try {
    return Uri.decodeComponent(value);
  } catch (_) {
    return value;
  }
}

const _entities = {
  'nbsp': ' ',
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'ensp': ' ',
  'emsp': ' ',
  'mdash': '—',
  'ndash': '–',
  'hellip': '…',
  'middot': '·',
  'times': '×',
  'divide': '÷',
};

String _decodeEntities(String text) {
  if (!text.contains('&')) return text;
  bool validCodePoint(int? code) =>
      code != null &&
      code >= 0 &&
      code <= 0x10FFFF &&
      (code < 0xD800 || code > 0xDFFF);
  return text.replaceAllMapped(_ankiHtmlEntityRe, (m) {
    final key = m[1]!;
    if (key.startsWith('#x') || key.startsWith('#X')) {
      final code = int.tryParse(key.substring(2), radix: 16);
      return validCodePoint(code) ? String.fromCharCode(code!) : m[0]!;
    }
    if (key.startsWith('#')) {
      final code = int.tryParse(key.substring(1));
      return validCodePoint(code) ? String.fromCharCode(code!) : m[0]!;
    }
    return _entities[key.toLowerCase()] ?? m[0]!;
  });
}
