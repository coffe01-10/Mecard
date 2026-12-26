import 'dart:convert';

import '../algorithms/fsrs6.dart';

const cardPlanLabels = {'library': '未加入', 'active': '计划内', 'paused': '暂停'};

String newId() => '${DateTime.now().microsecondsSinceEpoch}_${_sequence++}';
int _sequence = 0;
String dayKey(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
DateTime dayStart(DateTime value) =>
    DateTime(value.year, value.month, value.day);
DateTime dayEnd(DateTime value) =>
    DateTime(value.year, value.month, value.day + 1);

/// The calendar date a study day belongs to. Days roll over at [hour] o'clock,
/// so late-night study still counts toward the previous date.
DateTime studyDate(DateTime value, int hour) {
  final date = dayStart(value);
  return value.hour < hour
      ? DateTime(date.year, date.month, date.day - 1)
      : date;
}

const _copyUnset = Object();

class DeckData {
  DeckData({
    required this.id,
    required this.name,
    this.description = '',
    this.group = '',
    this.parentDeckId,
    this.presetId,
    this.newLimit = 20,
    this.reviewLimit,
    this.params = const [],
    this.targetRetention,
    this.maxInterval,
    this.noteFolder = '',
    this.chapters = const [],
    this.sortOrder = 0,
    this.updatedAt,
  });
  final String id;
  final String name, description, group;

  /// 可选父牌组 ID，用于构建多级嵌套子牌组树。
  final String? parentDeckId;

  /// 可选绑定的牌组选项预设 ID。
  final String? presetId;
  final int newLimit, sortOrder;
  final int? reviewLimit;
  final List<double> params;

  /// 可选牌组级目标记忆保留率（0.70 ~ 0.97），为空时使用 FSRS-6 默认值 0.85。
  final double? targetRetention;

  /// 可选牌组级最大复习间隔上限（天，1 ~ 36500），为空时使用默认值 36500 天（不限制）。
  final int? maxInterval;

  /// 可选绑定的本地 Markdown / Obsidian 笔记目录路径，用于一键批量同步。
  final String noteFolder;
  final List<String> chapters;
  final DateTime? updatedAt;

  double get effectiveTargetRetention =>
      (targetRetention ?? Fsrs6.targetRetention).clamp(
        Fsrs6.minTargetRetention,
        Fsrs6.maxTargetRetention,
      );

  int get effectiveMaxInterval => (maxInterval ?? Fsrs6.defaultMaxInterval)
      .clamp(Fsrs6.minMaxInterval, Fsrs6.defaultMaxInterval);

  DateTime get effectiveUpdatedAt =>
      updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);

  DeckData copyWith({
    String? id,
    String? name,
    String? description,
    String? group,
    Object? parentDeckId = _copyUnset,
    Object? presetId = _copyUnset,
    int? newLimit,
    Object? reviewLimit = _copyUnset,
    List<double>? params,
    Object? targetRetention = _copyUnset,
    Object? maxInterval = _copyUnset,
    String? noteFolder,
    List<String>? chapters,
    int? sortOrder,
    Object? updatedAt = _copyUnset,
  }) => DeckData(
    id: id ?? this.id,
    name: name ?? this.name,
    description: description ?? this.description,
    group: group ?? this.group,
    parentDeckId: identical(parentDeckId, _copyUnset)
        ? this.parentDeckId
        : parentDeckId as String?,
    presetId: identical(presetId, _copyUnset)
        ? this.presetId
        : presetId as String?,
    newLimit: newLimit ?? this.newLimit,
    reviewLimit: identical(reviewLimit, _copyUnset)
        ? this.reviewLimit
        : reviewLimit as int?,
    params: params ?? this.params,
    targetRetention: identical(targetRetention, _copyUnset)
        ? this.targetRetention
        : targetRetention as double?,
    maxInterval: identical(maxInterval, _copyUnset)
        ? this.maxInterval
        : maxInterval as int?,
    noteFolder: noteFolder ?? this.noteFolder,
    chapters: chapters ?? this.chapters,
    sortOrder: sortOrder ?? this.sortOrder,
    updatedAt: identical(updatedAt, _copyUnset)
        ? this.updatedAt
        : updatedAt as DateTime?,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'group': group,
    if (parentDeckId != null && parentDeckId!.isNotEmpty)
      'parentDeckId': parentDeckId,
    if (presetId != null && presetId!.isNotEmpty) 'presetId': presetId,
    'newLimit': newLimit,
    'reviewLimit': reviewLimit,
    'algorithm': fsrs6Version,
    'params': params,
    if (targetRetention != null) 'targetRetention': targetRetention,
    if (maxInterval != null) 'maxInterval': maxInterval,
    if (noteFolder.isNotEmpty) 'noteFolder': noteFolder,
    'chapters': chapters,
    'sortOrder': sortOrder,
    if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
  };
  factory DeckData.fromJson(Map<String, dynamic> j) {
    final rawRetention = (j['targetRetention'] as num?)?.toDouble();
    final retention =
        rawRetention != null &&
            rawRetention.isFinite &&
            rawRetention >= Fsrs6.minTargetRetention &&
            rawRetention <= Fsrs6.maxTargetRetention
        ? rawRetention
        : null;
    final rawMaxInterval = (j['maxInterval'] as num?)?.toInt();
    final parsedMaxInterval =
        rawMaxInterval != null &&
            rawMaxInterval >= Fsrs6.minMaxInterval &&
            rawMaxInterval < Fsrs6.defaultMaxInterval
        ? rawMaxInterval
        : null;
    final rawParent = (j['parentDeckId'] as String? ?? '').trim();
    final rawPreset = (j['presetId'] as String? ?? '').trim();
    return DeckData(
      id: j['id'],
      name: j['name'],
      description: j['description'] ?? '',
      group: j['group'] ?? '',
      parentDeckId: rawParent.isEmpty ? null : rawParent,
      presetId: rawPreset.isEmpty ? null : rawPreset,
      newLimit: j['newLimit'] ?? j['new_cards_per_day'] ?? 20,
      reviewLimit: j['reviewLimit'],
      params: j['algorithm'] == fsrs6Version
          ? (j['params'] as List? ?? [])
                .map((e) => (e as num).toDouble())
                .toList()
          : const [],
      targetRetention: retention,
      maxInterval: parsedMaxInterval,
      noteFolder: (j['noteFolder'] as String? ?? '').trim(),
      chapters: List<String>.from(j['chapters'] ?? []),
      sortOrder: j['sortOrder'] ?? 0,
      updatedAt: _date(j['updatedAt']),
    );
  }
}

/// 牌组选项预设组：多个牌组可绑定同一份学习上限与 FSRS 算法参数模板。
class DeckPreset {
  const DeckPreset({
    required this.id,
    required this.name,
    this.newLimit = 20,
    this.reviewLimit,
    this.targetRetention,
    this.maxInterval,
    this.params = const [],
  });

  final String id;
  final String name;
  final int newLimit;
  final int? reviewLimit;
  final double? targetRetention;
  final int? maxInterval;
  final List<double> params;

  double get effectiveTargetRetention =>
      (targetRetention ?? Fsrs6.targetRetention).clamp(
        Fsrs6.minTargetRetention,
        Fsrs6.maxTargetRetention,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'newLimit': newLimit,
    'reviewLimit': reviewLimit,
    if (targetRetention != null) 'targetRetention': targetRetention,
    if (maxInterval != null) 'maxInterval': maxInterval,
    'params': params,
  };

  factory DeckPreset.fromJson(Map<String, dynamic> j) {
    final rawRetention = (j['targetRetention'] as num?)?.toDouble();
    final retention =
        rawRetention != null &&
            rawRetention.isFinite &&
            rawRetention >= Fsrs6.minTargetRetention &&
            rawRetention <= Fsrs6.maxTargetRetention
        ? rawRetention
        : null;
    final rawMax = (j['maxInterval'] as num?)?.toInt();
    final maxInterval =
        rawMax != null &&
            rawMax >= Fsrs6.minMaxInterval &&
            rawMax < Fsrs6.defaultMaxInterval
        ? rawMax
        : null;
    return DeckPreset(
      id: j['id'] as String,
      name: j['name'] as String,
      newLimit: (j['newLimit'] as num?)?.toInt() ?? 20,
      reviewLimit: (j['reviewLimit'] as num?)?.toInt(),
      targetRetention: retention,
      maxInterval: maxInterval,
      params: (j['params'] as List? ?? [])
          .map((e) => (e as num).toDouble())
          .toList(),
    );
  }
}

/// 跨牌组动态筛选牌组：按结构化查询条件动态抽卡，支持仅练习或回写正式排期。
class FilteredDeck {
  const FilteredDeck({
    required this.id,
    required this.name,
    required this.query,
    this.limit = 30,
    this.sort = CardSort.due,
    this.reschedule = false,
  });

  final String id;
  final String name;
  final String query;
  final int limit;
  final CardSort sort;

  /// 为 true 时按实际评分正式更新 FSRS 排期（适合考前提前复习或定向清积压）。
  final bool reschedule;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'query': query,
    'limit': limit,
    'sort': sort.name,
    'reschedule': reschedule,
  };

  factory FilteredDeck.fromJson(Map<String, dynamic> j) => FilteredDeck(
    id: j['id'] as String,
    name: j['name'] as String,
    query: (j['query'] as String? ?? '').trim(),
    limit: ((j['limit'] as num?)?.toInt() ?? 30).clamp(1, 500),
    sort: CardSort.values.firstWhere(
      (s) => s.name == j['sort'],
      orElse: () => CardSort.due,
    ),
    reschedule: j['reschedule'] == true,
  );
}

/// 卡片多色旗标定义（0 为无旗标，1..5 对应五色）。
const cardFlagLabels = <int, String>{
  0: '无旗标',
  1: '红旗 · 重点修正',
  2: '橙旗 · 高频易错',
  3: '绿旗 · 考前复核',
  4: '蓝旗 · 拓展延伸',
  5: '紫旗 · 待拆分',
};

const cardFlagShortLabels = <int, String>{
  0: '无',
  1: '红旗',
  2: '橙旗',
  3: '绿旗',
  4: '蓝旗',
  5: '紫旗',
};

const cardFlagColorValues = <int, int>{
  1: 0xFFD9473F,
  2: 0xFFE08A00,
  3: 0xFF1F9E74,
  4: 0xFF2A78D6,
  5: 0xFF7B52AB,
};

const leechTag = '反复遗忘';

enum CardSort {
  original('默认顺序'),
  due('即将到期'),
  difficulty('难度优先'),
  mistake('最近出错'),
  created('最新创建');

  const CardSort(this.label);
  final String label;
}

/// 卡片关联的外部笔记来源位置，用于 Markdown / Obsidian 无侵入增量同步与定位。
class NoteSource {
  const NoteSource({
    this.file = '',
    this.heading = '',
    this.anchorId = '',
    this.path = '',
    this.fingerprint = '',
  });

  /// 笔记文件名（如 `概率论.md`）。
  final String file;

  /// 完整标题路径（如 `第一章 概率论基础 / 条件概率`）。
  final String heading;

  /// 可选稳定锚点 ID（来自 `<!-- mecard-id: xxx -->`）。
  final String anchorId;

  /// 可选本地完整文件路径（桌面/移动端从文件导入时记录，Web 端或粘贴时为空）。
  final String path;

  /// 题面指纹，用于在无锚点时辅助稳定匹配同一张笔记卡片。
  final String fingerprint;

  bool get isEmpty =>
      file.isEmpty &&
      heading.isEmpty &&
      anchorId.isEmpty &&
      path.isEmpty &&
      fingerprint.isEmpty;

  /// 适合界面展示的来源摘要，例如 `概率论.md · 第一章 / 条件概率`。
  String get displayLocation {
    final parts = <String>[
      if (file.isNotEmpty) file,
      if (heading.isNotEmpty) heading,
    ];
    if (parts.isEmpty && path.isNotEmpty) return path;
    return parts.join(' · ');
  }

  Map<String, dynamic> toJson() => {
    if (file.isNotEmpty) 'file': file,
    if (heading.isNotEmpty) 'heading': heading,
    if (anchorId.isNotEmpty) 'anchorId': anchorId,
    if (path.isNotEmpty) 'path': path,
    if (fingerprint.isNotEmpty) 'fingerprint': fingerprint,
  };

  static NoteSource? fromJson(Object? raw) {
    if (raw == null) return null;
    if (raw is NoteSource) return raw.isEmpty ? null : raw;
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final source = NoteSource(
      file: (j['file'] as String? ?? '').trim(),
      heading: (j['heading'] as String? ?? '').trim(),
      anchorId: (j['anchorId'] as String? ?? '').trim(),
      path: (j['path'] as String? ?? '').trim(),
      fingerprint: (j['fingerprint'] as String? ?? '').trim(),
    );
    return source.isEmpty ? null : source;
  }

  @override
  bool operator ==(Object other) =>
      other is NoteSource &&
      file == other.file &&
      heading == other.heading &&
      anchorId == other.anchorId &&
      path == other.path &&
      fingerprint == other.fingerprint;

  @override
  int get hashCode => Object.hash(file, heading, anchorId, path, fingerprint);
}

class StudyCard {
  StudyCard({
    required this.id,
    required this.deckId,
    required this.source,
    this.chapter = '',
    this.tags = const [],
    this.plan = 'library',
    this.enrolledAt,
    this.state,
    this.dueAt,
    this.scheduledAsNew = false,
    this.lastReview,
    this.firstLearned,
    this.buriedUntil,
    this.resetAt,
    this.noteId,
    this.cardVariant,
    this.flag = 0,
    this.algorithm = fsrs6Version,
    this.favorite = false,
    this.noteSource,
    this.mnemonic = '',
    DateTime? createdAt,
    this.updatedAt,
  }) : createdAt = createdAt ?? DateTime.now();
  final String id, deckId, source, chapter, plan;
  final List<String> tags;
  final String? state;
  final DateTime? dueAt, lastReview, firstLearned, enrolledAt, updatedAt;

  /// 手动为尚未学习的卡片设定首次学习日，届时占用新卡额度。
  final bool scheduledAsNew;

  /// 临时搁置截止时间（通常为次日学习日切点）；到达该时间后自动重新进入队列。
  final DateTime? buriedUntil;

  /// 最近一次“重置学习进度”的时间戳，用于截断旧 FSRS 历史重放且不抹除累计统计。
  final DateTime? resetAt;

  /// 同源笔记标识：反向卡与拆分后的挖空/图片遮挡独立子卡共享同一 noteId，用于同源卡自动搁置。
  final String? noteId;

  /// 可选子卡变体标签（如 reverse / cloze:1 / mask:2）。
  final String? cardVariant;

  /// 多色旗标编号（0=无，1=红，2=橙，3=绿，4=蓝，5=紫）。
  final int flag;
  final DateTime createdAt;
  final int algorithm;
  final bool favorite;
  final NoteSource? noteSource;
  final String mnemonic;
  bool get isNew => state == null;
  bool isBuriedAt(DateTime now) =>
      buriedUntil != null && buriedUntil!.isAfter(now);
  String get planLabel => cardPlanLabels[plan] ?? cardPlanLabels['library']!;
  DateTime get effectiveUpdatedAt {
    var latest = createdAt;
    if (updatedAt != null && updatedAt!.isAfter(latest)) latest = updatedAt!;
    if (lastReview != null && lastReview!.isAfter(latest)) latest = lastReview!;
    return latest;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'deckId': deckId,
    'source': source,
    'chapter': chapter,
    'tags': tags,
    'plan': plan,
    'enrolledAt': enrolledAt?.toIso8601String(),
    'state': state,
    'dueAt': dueAt?.toIso8601String(),
    if (scheduledAsNew) 'scheduledAsNew': true,
    'lastReview': lastReview?.toIso8601String(),
    'firstLearned': firstLearned?.toIso8601String(),
    if (buriedUntil != null) 'buriedUntil': buriedUntil!.toIso8601String(),
    if (buriedUntil != null)
      'buriedUntilMs': buriedUntil!.millisecondsSinceEpoch,
    if (resetAt != null) 'resetAt': resetAt!.toIso8601String(),
    if (noteId != null && noteId!.isNotEmpty) 'noteId': noteId,
    if (cardVariant != null && cardVariant!.isNotEmpty)
      'cardVariant': cardVariant,
    if (flag > 0) 'flag': flag,
    'createdAt': createdAt.toIso8601String(),
    if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
    'algorithm': algorithm,
    'favorite': favorite,
    if (mnemonic.isNotEmpty) 'mnemonic': mnemonic,
    if (noteSource != null && !noteSource!.isEmpty)
      'noteSource': noteSource!.toJson(),
  };
  factory StudyCard.fromJson(Map<String, dynamic> j) => StudyCard(
    id: j['id'],
    deckId: j['deckId'],
    source: j['source'],
    chapter: j['chapter'] ?? '',
    tags: List<String>.from(j['tags'] ?? []),
    plan: j['plan'] ?? 'library',
    enrolledAt: _date(j['enrolledAt']),
    state: j['state'],
    dueAt: _date(j['dueAt']),
    scheduledAsNew: j['scheduledAsNew'] == true,
    lastReview: _date(j['lastReview']),
    firstLearned: _date(j['firstLearned']),
    buriedUntil: _date(j['buriedUntil']),
    resetAt: _date(j['resetAt']),
    noteId: (j['noteId'] as String?)?.trim().isNotEmpty == true
        ? (j['noteId'] as String).trim()
        : null,
    cardVariant: (j['cardVariant'] as String?)?.trim().isNotEmpty == true
        ? (j['cardVariant'] as String).trim()
        : null,
    flag: ((j['flag'] as num?)?.toInt() ?? 0).clamp(0, 5),
    createdAt: _date(j['createdAt']),
    updatedAt: _date(j['updatedAt']),
    algorithm: j['algorithm'] ?? 6,
    favorite: j['favorite'] ?? false,
    noteSource: NoteSource.fromJson(j['noteSource']),
    mnemonic: (j['mnemonic'] as String?) ?? '',
  );
  StudyCard copyWith({
    String? id,
    String? deckId,
    String? source,
    String? chapter,
    List<String>? tags,
    String? plan,
    Object? enrolledAt = _copyUnset,
    Object? state = _copyUnset,
    Object? dueAt = _copyUnset,
    bool? scheduledAsNew,
    Object? lastReview = _copyUnset,
    Object? firstLearned = _copyUnset,
    Object? buriedUntil = _copyUnset,
    Object? resetAt = _copyUnset,
    Object? noteId = _copyUnset,
    Object? cardVariant = _copyUnset,
    int? flag,
    int? algorithm,
    bool? favorite,
    Object? noteSource = _copyUnset,
    String? mnemonic,
    DateTime? createdAt,
    Object? updatedAt = _copyUnset,
  }) => StudyCard(
    id: id ?? this.id,
    deckId: deckId ?? this.deckId,
    source: source ?? this.source,
    chapter: chapter ?? this.chapter,
    tags: tags ?? this.tags,
    plan: plan ?? this.plan,
    enrolledAt: identical(enrolledAt, _copyUnset)
        ? this.enrolledAt
        : enrolledAt as DateTime?,
    state: identical(state, _copyUnset) ? this.state : state as String?,
    dueAt: identical(dueAt, _copyUnset) ? this.dueAt : dueAt as DateTime?,
    scheduledAsNew: scheduledAsNew ?? this.scheduledAsNew,
    lastReview: identical(lastReview, _copyUnset)
        ? this.lastReview
        : lastReview as DateTime?,
    firstLearned: identical(firstLearned, _copyUnset)
        ? this.firstLearned
        : firstLearned as DateTime?,
    buriedUntil: identical(buriedUntil, _copyUnset)
        ? this.buriedUntil
        : buriedUntil as DateTime?,
    resetAt: identical(resetAt, _copyUnset)
        ? this.resetAt
        : resetAt as DateTime?,
    noteId: identical(noteId, _copyUnset) ? this.noteId : noteId as String?,
    cardVariant: identical(cardVariant, _copyUnset)
        ? this.cardVariant
        : cardVariant as String?,
    flag: flag ?? this.flag,
    algorithm: algorithm ?? this.algorithm,
    favorite: favorite ?? this.favorite,
    noteSource: identical(noteSource, _copyUnset)
        ? this.noteSource
        : noteSource as NoteSource?,
    mnemonic: mnemonic ?? this.mnemonic,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: identical(updatedAt, _copyUnset)
        ? this.updatedAt
        : updatedAt as DateTime?,
  );

  StudyCard withValues(Map<String, dynamic> values) =>
      StudyCard.fromJson({...toJson(), ...values});
}

int _d2(String s, int i) =>
    (s.codeUnitAt(i) - 48) * 10 + (s.codeUnitAt(i + 1) - 48);

int _d4(String s, int i) =>
    (s.codeUnitAt(i) - 48) * 1000 +
    (s.codeUnitAt(i + 1) - 48) * 100 +
    (s.codeUnitAt(i + 2) - 48) * 10 +
    (s.codeUnitAt(i + 3) - 48);

/// 高速解析 `toIso8601String()` 生成的标准时间戳，避开 `DateTime.parse` 的重型正则；
/// 任何非标准格式或带 `+/-` 时区偏移的字符串均透明回退到 `DateTime.parse`。
DateTime? _date(dynamic value) {
  if (value == null) return null;
  final s = value as String;
  final len = s.length;
  // 典型格式：YYYY-MM-DDTHH:MM:SS(.mmm[uuu])[Z]
  if (len >= 19 &&
      s.codeUnitAt(4) == 0x2D &&
      s.codeUnitAt(7) == 0x2D &&
      s.codeUnitAt(10) == 0x54 &&
      s.codeUnitAt(13) == 0x3A &&
      s.codeUnitAt(16) == 0x3A) {
    final isUtc = s.codeUnitAt(len - 1) == 0x5A; // 'Z'
    final end = isUtc ? len - 1 : len;
    var ms = 0;
    var us = 0;
    var ok = true;
    if (end == 19) {
      // 无小数秒
    } else if (end > 20 && end <= 26 && s.codeUnitAt(19) == 0x2E) {
      var frac = 0;
      var digits = 0;
      for (var i = 20; i < end; i++) {
        final d = s.codeUnitAt(i) - 48;
        if (d < 0 || d > 9) {
          ok = false;
          break;
        }
        frac = frac * 10 + d;
        digits++;
      }
      if (ok) {
        while (digits < 6) {
          frac *= 10;
          digits++;
        }
        ms = frac ~/ 1000;
        us = frac % 1000;
      }
    } else {
      ok = false;
    }
    if (ok) {
      for (final idx in const [
        0,
        1,
        2,
        3,
        5,
        6,
        8,
        9,
        11,
        12,
        14,
        15,
        17,
        18,
      ]) {
        final d = s.codeUnitAt(idx) - 48;
        if (d < 0 || d > 9) {
          ok = false;
          break;
        }
      }
    }
    if (ok) {
      final y = _d4(s, 0);
      final mo = _d2(s, 5);
      final d = _d2(s, 8);
      final h = _d2(s, 11);
      final mi = _d2(s, 14);
      final se = _d2(s, 17);
      if (y >= 0 &&
          mo >= 1 &&
          mo <= 12 &&
          d >= 1 &&
          d <= 31 &&
          h >= 0 &&
          h <= 23 &&
          mi >= 0 &&
          mi <= 59 &&
          se >= 0 &&
          se <= 59) {
        return isUtc
            ? DateTime.utc(y, mo, d, h, mi, se, ms, us)
            : DateTime(y, mo, d, h, mi, se, ms, us);
      }
    }
  }
  return DateTime.parse(s);
}

class QueueEntry {
  const QueueEntry(this.cardId, this._stage, {this.reviewPending = false});
  final String cardId, _stage;
  // 保留旧会话的巩固标记，以便额度收回时仍能单独巩固。
  final bool reviewPending;
  bool get hasRelearning => _stage == 'relearn';
  String get stage => hasRelearning && reviewPending ? 'review' : _stage;
  Map<String, dynamic> toJson() => {
    'cardId': cardId,
    'stage': _stage,
    if (reviewPending) 'reviewPending': true,
  };
  factory QueueEntry.fromJson(Map<String, dynamic> j) => QueueEntry(
    j['cardId'],
    j['stage'],
    reviewPending: j['reviewPending'] == true,
  );
}

class StudySession {
  StudySession({
    required this.day,
    required this.queue,
    this.completed = 0,
    this.started = 0,
    this.newCardOrder = 'reviewFirst',
  });
  final String day;
  final List<QueueEntry> queue;
  final int completed, started;
  final String newCardOrder;
  int get firstPassRemaining => queue.where((e) => e.stage != 'relearn').length;
  int get firstPassTotal => started + firstPassRemaining;
  double get firstPassProgress =>
      firstPassTotal == 0 ? 0 : started / firstPassTotal;
  Map<String, dynamic> toJson() => {
    'day': day,
    'queue': queue.map((e) => e.toJson()).toList(),
    'completed': completed,
    'started': started,
    'newCardOrder': newCardOrder,
  };
  factory StudySession.fromJson(Map<String, dynamic> j) => StudySession(
    day: j['day'],
    queue: (j['queue'] as List)
        .map((e) => QueueEntry.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    completed: j['completed'] ?? 0,
    started: j['started'] ?? 0,
    newCardOrder: j['newCardOrder'] ?? 'reviewFirst',
  );
}

class PracticeSession {
  PracticeSession({
    required this.deckId,
    required this.queue,
    required this.total,
    this.mode = 'standard',
    this.completed = 0,
    this.skipped = 0,
    this.attempts = 0,
    this.firstRecalled = 0,
    this.answered = const [],
    this.mistakes = const [],
  });
  final String deckId;

  /// 专项练习模式：standard（标准）/ reverse（反面考正面）/ autoChoice（自动四选一）/ autoType（自动拼写）。
  final String mode;
  final List<String> queue, answered, mistakes;
  final int total, completed, skipped, attempts, firstRecalled;
  Map<String, dynamic> toJson() => {
    'deckId': deckId,
    if (mode != 'standard') 'mode': mode,
    'queue': queue,
    'total': total,
    'completed': completed,
    'skipped': skipped,
    'attempts': attempts,
    'firstRecalled': firstRecalled,
    'answered': answered,
    'mistakes': mistakes,
  };
  factory PracticeSession.fromJson(Map<String, dynamic> j) => PracticeSession(
    deckId: j['deckId'],
    mode: j['mode'] as String? ?? 'standard',
    queue: List<String>.from(j['queue']),
    total: j['total'],
    completed: j['completed'],
    skipped: j['skipped'],
    attempts: j['attempts'],
    firstRecalled: j['firstRecalled'],
    answered: List<String>.from(j['answered']),
    mistakes: List<String>.from(j['mistakes']),
  );
}

class ReadingPresetSpec {
  const ReadingPresetSpec({
    required this.id,
    required this.label,
    required this.description,
    this.theme = 'system',
    this.color = 0xff5479bc,
    this.colorStyle = 'tonalSpot',
    this.liquidGlass = 'ultra',
    this.pureBlack = false,
    this.cardLineHeight = Preferences.defaultCardLineHeight,
    this.cardParagraphSpacing = Preferences.defaultCardParagraphSpacing,
  });

  final String id, label, description, theme, colorStyle, liquidGlass;
  final int color;
  final bool pureBlack;
  final double cardLineHeight, cardParagraphSpacing;

  /// 保留当前场景材质，同时识别在该场景上的手动调整。
  bool matches(Preferences p) =>
      theme == p.theme &&
      color == p.color &&
      !p.dynamicColor &&
      colorStyle == p.colorStyle &&
      liquidGlass == p.liquidGlass &&
      pureBlack == p.pureBlack &&
      cardLineHeight == p.cardLineHeight &&
      cardParagraphSpacing == p.cardParagraphSpacing;
}

const kReadingPresets = [
  ReadingPresetSpec(
    id: 'default',
    label: '默认通透',
    description: '跟随系统深浅，经典蓝与液态玻璃',
  ),
  ReadingPresetSpec(
    id: 'warm_paper',
    label: '护眼暖纸',
    description: '暖米纸色，适合白天长时间阅读',
    theme: 'light',
    color: 0xff986a45,
    cardLineHeight: 1.70,
    cardParagraphSpacing: 9,
  ),
  ReadingPresetSpec(
    id: 'deep_night',
    label: '深邃夜读',
    description: '纯黑背景与柔和蓝灰，适合弱光阅读',
    theme: 'dark',
    color: 0xff6e819d,
    pureBlack: true,
    cardLineHeight: 1.65,
    cardParagraphSpacing: 8,
  ),
  ReadingPresetSpec(
    id: 'high_contrast',
    label: '高对比专注',
    description: '清晰卡片边框，关闭液态玻璃',
    color: 0xff405366,
    colorStyle: 'neutral',
    liquidGlass: 'none',
    cardLineHeight: 1.65,
    cardParagraphSpacing: 8,
  ),
];

void applyReadingPreset(Preferences p, String presetId) {
  if (presetId == 'custom') {
    p.readingPreset = presetId;
    return;
  }
  final spec = kReadingPresets.firstWhere(
    (spec) => spec.id == presetId,
    orElse: () => kReadingPresets.first,
  );
  p
    ..readingPreset = spec.id
    ..theme = spec.theme
    ..color = spec.color
    ..dynamicColor = false
    ..colorStyle = spec.colorStyle
    ..liquidGlass = spec.liquidGlass
    ..pureBlack = spec.pureBlack
    ..cardLineHeight = spec.cardLineHeight
    ..cardParagraphSpacing = spec.cardParagraphSpacing;
}

/// 写卡与图片处理相关的跨卡用户习惯（持久化于 Preferences，随备份保留）。
class EditorHabits {
  const EditorHabits({
    this.photoCropMode = 'perspective',
    this.photoCropAspect = 'free',
    this.choiceOptionCount = 3,
    this.choiceMulti = false,
    this.choiceRandom = true,
    this.matchPairCount = 3,
    this.matchRandom = true,
    this.typeCaseSensitive = false,
    this.formulaInline = false,
    this.formulaSymbolTab = '常用',
    this.codeLanguage = 'dart',
    this.speakLang = 'auto',
    this.speakRate = 1.0,
    this.tableColumns = 2,
    this.tableRows = 2,
    this.createReverse = false,
  });

  /// 图片裁切模式：`perspective`（透视）或 `rectangle`（矩形）。
  final String photoCropMode;

  /// 矩形裁切比例：`free` / `4:3` / `16:9` / `1:1`。
  final String photoCropAspect;

  /// 新建选择题默认选项数量（2..8）。
  final int choiceOptionCount;
  final bool choiceMulti;
  final bool choiceRandom;

  /// 新建匹配题默认配对组数（2..8）与是否乱序。
  final int matchPairCount;
  final bool matchRandom;

  /// 新建拼写题默认是否区分大小写。
  final bool typeCaseSensitive;

  /// 新建公式默认排版与符号页签。
  final bool formulaInline;
  final String formulaSymbolTab;

  /// 新建代码块默认编程语言。
  final String codeLanguage;

  /// 新建朗读块默认语言与语速。
  final String speakLang;
  final double speakRate;

  /// 新建表格默认列数与行数。
  final int tableColumns;
  final int tableRows;

  /// 新建卡片时是否默认同步生成反向卡。
  final bool createReverse;

  EditorHabits copyWith({
    String? photoCropMode,
    String? photoCropAspect,
    int? choiceOptionCount,
    bool? choiceMulti,
    bool? choiceRandom,
    int? matchPairCount,
    bool? matchRandom,
    bool? typeCaseSensitive,
    bool? formulaInline,
    String? formulaSymbolTab,
    String? codeLanguage,
    String? speakLang,
    double? speakRate,
    int? tableColumns,
    int? tableRows,
    bool? createReverse,
  }) => EditorHabits(
    photoCropMode: photoCropMode ?? this.photoCropMode,
    photoCropAspect: photoCropAspect ?? this.photoCropAspect,
    choiceOptionCount: (choiceOptionCount ?? this.choiceOptionCount).clamp(
      2,
      8,
    ),
    choiceMulti: choiceMulti ?? this.choiceMulti,
    choiceRandom: choiceRandom ?? this.choiceRandom,
    matchPairCount: (matchPairCount ?? this.matchPairCount).clamp(2, 8),
    matchRandom: matchRandom ?? this.matchRandom,
    typeCaseSensitive: typeCaseSensitive ?? this.typeCaseSensitive,
    formulaInline: formulaInline ?? this.formulaInline,
    formulaSymbolTab: formulaSymbolTab ?? this.formulaSymbolTab,
    codeLanguage: codeLanguage ?? this.codeLanguage,
    speakLang: speakLang ?? this.speakLang,
    speakRate: (speakRate ?? this.speakRate).clamp(0.5, 1.5).toDouble(),
    tableColumns: (tableColumns ?? this.tableColumns).clamp(2, 6),
    tableRows: (tableRows ?? this.tableRows).clamp(1, 16),
    createReverse: createReverse ?? this.createReverse,
  );

  Map<String, dynamic> toJson() => {
    'photoCropMode': photoCropMode,
    'photoCropAspect': photoCropAspect,
    'choiceOptionCount': choiceOptionCount,
    'choiceMulti': choiceMulti,
    'choiceRandom': choiceRandom,
    'matchPairCount': matchPairCount,
    'matchRandom': matchRandom,
    'typeCaseSensitive': typeCaseSensitive,
    'formulaInline': formulaInline,
    'formulaSymbolTab': formulaSymbolTab,
    'codeLanguage': codeLanguage,
    'speakLang': speakLang,
    'speakRate': speakRate,
    'tableColumns': tableColumns,
    'tableRows': tableRows,
    'createReverse': createReverse,
  };

  factory EditorHabits.fromJson(Object? raw) {
    if (raw is! Map) return const EditorHabits();
    final j = Map<String, dynamic>.from(raw);
    final mode = j['photoCropMode'] == 'rectangle'
        ? 'rectangle'
        : 'perspective';
    const validAspects = {'free', '4:3', '16:9', '1:1'};
    final aspect = validAspects.contains(j['photoCropAspect'])
        ? j['photoCropAspect'] as String
        : 'free';
    const validFormulaTabs = {'常用', '微积分', '希腊字母'};
    final formulaTab = validFormulaTabs.contains(j['formulaSymbolTab'])
        ? j['formulaSymbolTab'] as String
        : '常用';
    final rawRate = (j['speakRate'] as num?)?.toDouble();
    final rate = rawRate != null && rawRate.isFinite
        ? double.parse(rawRate.clamp(0.5, 1.5).toStringAsFixed(1))
        : 1.0;
    return EditorHabits(
      photoCropMode: mode,
      photoCropAspect: aspect,
      choiceOptionCount: ((j['choiceOptionCount'] as num?)?.toInt() ?? 3).clamp(
        2,
        8,
      ),
      choiceMulti: j['choiceMulti'] == true,
      choiceRandom: j['choiceRandom'] != false,
      matchPairCount: ((j['matchPairCount'] as num?)?.toInt() ?? 3).clamp(2, 8),
      matchRandom: j['matchRandom'] != false,
      typeCaseSensitive: j['typeCaseSensitive'] == true,
      formulaInline: j['formulaInline'] == true,
      formulaSymbolTab: formulaTab,
      codeLanguage: j['codeLanguage'] is String
          ? (j['codeLanguage'] as String).trim()
          : 'dart',
      speakLang:
          j['speakLang'] is String && (j['speakLang'] as String).isNotEmpty
          ? (j['speakLang'] as String).trim()
          : 'auto',
      speakRate: rate,
      tableColumns: ((j['tableColumns'] as num?)?.toInt() ?? 2).clamp(2, 6),
      tableRows: ((j['tableRows'] as num?)?.toInt() ?? 2).clamp(1, 16),
      createReverse: j['createReverse'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is EditorHabits &&
      photoCropMode == other.photoCropMode &&
      photoCropAspect == other.photoCropAspect &&
      choiceOptionCount == other.choiceOptionCount &&
      choiceMulti == other.choiceMulti &&
      choiceRandom == other.choiceRandom &&
      matchPairCount == other.matchPairCount &&
      matchRandom == other.matchRandom &&
      typeCaseSensitive == other.typeCaseSensitive &&
      formulaInline == other.formulaInline &&
      formulaSymbolTab == other.formulaSymbolTab &&
      codeLanguage == other.codeLanguage &&
      speakLang == other.speakLang &&
      speakRate == other.speakRate &&
      tableColumns == other.tableColumns &&
      tableRows == other.tableRows &&
      createReverse == other.createReverse;

  @override
  int get hashCode => Object.hash(
    photoCropMode,
    photoCropAspect,
    choiceOptionCount,
    choiceMulti,
    choiceRandom,
    matchPairCount,
    matchRandom,
    typeCaseSensitive,
    formulaInline,
    formulaSymbolTab,
    codeLanguage,
    speakLang,
    speakRate,
    tableColumns,
    tableRows,
    createReverse,
  );
}

class Preferences {
  Preferences({
    this.theme = 'system',
    this.color = 0xff5479bc,
    this.dynamicColor = true,
    this.fontSize = 16,
    this.cardLayout = 'compact',
    this.readingPreset = 'default',
    this.cardLineHeight = defaultCardLineHeight,
    this.cardParagraphSpacing = defaultCardParagraphSpacing,
    this.speechLanguage = 'auto',
    this.speechRate = 1,
    this.audioAutoplay = 'off',
    this.defaultLimit = 20,
    this.defaultReviewLimit,
    this.liquidGlass = 'ultra',
    this.floatingNavigation = true,
    this.tabAnimation = 'slide',
    this.reduceMotion = false,
    this.pureBlack = false,
    this.colorStyle = 'tonalSpot',
    this.textScale = 1,
    this.fontFamily = 'system',
    this.dockOpacity = .58,
    this.dockBlur = 16,
    this.relearnGap = 3,
    this.studyHaptics = true,
    this.showStudyProgress = true,
    this.showRecallHint = true,
    this.studyReminder = false,
    this.reminderHour = 20,
    this.reminderMinute = 0,
    this.liveActivity = true,
    this.practiceLimit = 20,
    this.practiceShuffle = true,
    this.dayStartHour = 4,
    this.newCardOrder = 'reviewFirst',
    this.leechThreshold = 8,
    this.enableFuzz = false,
    this.maxAnswerSeconds = 60,
    this.burySiblings = false,
    this.showCardTimer = false,
    this.autoRevealSeconds = 0,
    this.updateManifestUrl = '',
    this.visualCardEditor = false,
    List<String>? deckFilterChips,
    this.editorHabits = const EditorHabits(),
  }) : deckFilterChips = deckFilterChips == null
           ? [...defaultDeckFilterChips]
           : [...deckFilterChips];

  static const defaultCardLineHeight = 1.55;
  static const minCardLineHeight = 1.25;
  static const maxCardLineHeight = 2.0;
  static const defaultCardParagraphSpacing = 6.0;
  static const minCardParagraphSpacing = 2.0;
  static const maxCardParagraphSpacing = 16.0;

  /// 牌组详情快捷筛选栏默认启用的筛选项顺序（展示时按当前牌组可用项最多展示 4 项）。
  static const List<String> defaultDeckFilterChips = [
    'favorite',
    'difficult',
    'chapter',
    'tag',
    'flag',
  ];
  String theme;
  int color, defaultLimit;
  int? defaultReviewLimit;
  bool dynamicColor;
  double fontSize;
  String cardLayout;
  String readingPreset;
  double cardLineHeight, cardParagraphSpacing;
  String speechLanguage;
  double speechRate;
  String audioAutoplay;
  String liquidGlass, tabAnimation, colorStyle, fontFamily;
  bool floatingNavigation, pureBlack;
  bool reduceMotion;
  double textScale;
  double dockOpacity, dockBlur;
  int relearnGap;
  bool studyHaptics, showStudyProgress, showRecallHint;
  bool studyReminder;
  int reminderHour, reminderMinute;

  /// iOS 灵动岛与锁屏实时活动开关（默认开启，非 iOS 平台忽略）。
  bool liveActivity;
  int practiceLimit;
  bool practiceShuffle;

  /// Hour at which daily quotas, the study queue and undo roll over.
  int dayStartHour;
  String newCardOrder;
  int leechThreshold;

  /// 是否对 3 天以上的 FSRS 复习间隔施加确定性小幅错峰扰动（Fuzz），避免卡片集中到期。
  bool enableFuzz;

  /// 单卡作答最大计入耗时（秒），0 表示不封顶；防止亮屏分心拉偏总时长与时间预算估计。
  int maxAnswerSeconds;

  /// 同一条原卡拆分出的反向卡/独立挖空/遮挡子卡同日自动搁置，避免互相提示。
  bool burySiblings;

  /// 学习页显示单卡实时思考计时器。
  bool showCardTimer;

  /// 自动揭晓倒计时（秒），0 表示关闭。
  int autoRevealSeconds;
  String updateManifestUrl;

  /// 写卡页默认是否开启图形化实时渲染模式（开启后一键切换仍可随时回到源码模式）。
  bool visualCardEditor;

  /// 牌组详情快捷筛选栏中启用的筛选项键列表（favorite/difficult/chapter/tag/flag/leech）。
  List<String> deckFilterChips;

  /// 写卡、连续制卡与图片裁切等操作记住的用户习惯。
  EditorHabits editorHabits;
  Map<String, dynamic> toJson() => {
    'theme': theme,
    'color': color,
    'dynamicColor': dynamicColor,
    'fontSize': fontSize,
    'cardLayout': cardLayout,
    'readingPreset': readingPreset,
    'cardLineHeight': cardLineHeight,
    'cardParagraphSpacing': cardParagraphSpacing,
    'speechLanguage': speechLanguage,
    'speechRate': speechRate,
    'audioAutoplay': audioAutoplay,
    'defaultLimit': defaultLimit,
    'defaultReviewLimit': defaultReviewLimit,
    'liquidGlass': liquidGlass,
    'floatingNavigation': floatingNavigation,
    'tabAnimation': tabAnimation,
    'reduceMotion': reduceMotion,
    'pureBlack': pureBlack,
    'colorStyle': colorStyle,
    'textScale': textScale,
    'fontFamily': fontFamily,
    'dockOpacity': dockOpacity,
    'dockBlur': dockBlur,
    'relearnGap': relearnGap,
    'studyHaptics': studyHaptics,
    'showStudyProgress': showStudyProgress,
    'showRecallHint': showRecallHint,
    'studyReminder': studyReminder,
    'reminderHour': reminderHour,
    'reminderMinute': reminderMinute,
    'liveActivity': liveActivity,
    'practiceLimit': practiceLimit,
    'practiceShuffle': practiceShuffle,
    'dayStartHour': dayStartHour,
    'newCardOrder': newCardOrder,
    'leechThreshold': leechThreshold,
    'enableFuzz': enableFuzz,
    'maxAnswerSeconds': maxAnswerSeconds,
    'burySiblings': burySiblings,
    'showCardTimer': showCardTimer,
    'autoRevealSeconds': autoRevealSeconds,
    'updateManifestUrl': updateManifestUrl,
    'visualCardEditor': visualCardEditor,
    'deckFilterChips': deckFilterChips,
    'editorHabits': editorHabits.toJson(),
  };
  factory Preferences.fromJson(Map<String, dynamic> j) => Preferences(
    theme: j['theme'] ?? 'system',
    color: j['color'] ?? 0xff5479bc,
    dynamicColor: j['dynamicColor'] ?? true,
    fontSize: (j['fontSize'] as num? ?? 16).toDouble(),
    cardLayout: j['cardLayout'] ?? 'compact',
    readingPreset: _readPresetId(j['readingPreset']),
    cardLineHeight: _readCardSpacing(
      j['cardLineHeight'],
      defaultCardLineHeight,
      minCardLineHeight,
      maxCardLineHeight,
    ),
    cardParagraphSpacing: _readCardSpacing(
      j['cardParagraphSpacing'],
      defaultCardParagraphSpacing,
      minCardParagraphSpacing,
      maxCardParagraphSpacing,
    ),
    speechLanguage: j['speechLanguage'] ?? 'auto',
    speechRate: (j['speechRate'] as num? ?? 1).toDouble(),
    audioAutoplay: j['audioAutoplay'] ?? 'off',
    defaultLimit: j['defaultLimit'] ?? 20,
    defaultReviewLimit: j['defaultReviewLimit'],
    liquidGlass: j['liquidGlass'] ?? 'ultra',
    floatingNavigation: j['floatingNavigation'] ?? true,
    tabAnimation: j['tabAnimation'] ?? 'slide',
    reduceMotion: j['reduceMotion'] ?? false,
    pureBlack: j['pureBlack'] ?? false,
    colorStyle: j['colorStyle'] ?? 'tonalSpot',
    textScale: (j['textScale'] as num? ?? 1).toDouble(),
    fontFamily: j['fontFamily'] ?? 'system',
    dockOpacity: (j['dockOpacity'] as num? ?? .58).toDouble(),
    dockBlur: (j['dockBlur'] as num? ?? 16).toDouble(),
    relearnGap: j['relearnGap'] ?? 3,
    studyHaptics: j['studyHaptics'] ?? true,
    showStudyProgress: j['showStudyProgress'] ?? true,
    showRecallHint: j['showRecallHint'] ?? true,
    studyReminder: j['studyReminder'] ?? false,
    reminderHour: j['reminderHour'] ?? 20,
    reminderMinute: j['reminderMinute'] ?? 0,
    liveActivity: j['liveActivity'] ?? true,
    practiceLimit: j['practiceLimit'] ?? 20,
    practiceShuffle: j['practiceShuffle'] ?? true,
    dayStartHour: j['dayStartHour'] ?? 4,
    newCardOrder: j['newCardOrder'] ?? 'reviewFirst',
    leechThreshold: j['leechThreshold'] ?? 8,
    enableFuzz: j['enableFuzz'] ?? false,
    maxAnswerSeconds: (j['maxAnswerSeconds'] as num?)?.toInt() ?? 60,
    burySiblings: j['burySiblings'] ?? false,
    showCardTimer: j['showCardTimer'] ?? false,
    autoRevealSeconds: (j['autoRevealSeconds'] as num?)?.toInt() ?? 0,
    updateManifestUrl: j['updateManifestUrl'] ?? '',
    visualCardEditor: j['visualCardEditor'] ?? false,
    deckFilterChips: j['deckFilterChips'] is List
        ? [
            for (final item in j['deckFilterChips'] as List)
              if (item is String && item.isNotEmpty) item,
          ]
        : null,
    editorHabits: EditorHabits.fromJson(j['editorHabits']),
  );

  static String _readPresetId(Object? value) =>
      value is String &&
          (value == 'custom' || kReadingPresets.any((spec) => spec.id == value))
      ? value
      : 'default';

  static double _readCardSpacing(
    Object? value,
    double fallback,
    double min,
    double max,
  ) => value is num && !value.isNaN
      ? value.clamp(min, max).toDouble()
      : fallback;
}

Map<String, dynamic> decodeObject(String json) =>
    jsonDecode(json) as Map<String, dynamic>;
