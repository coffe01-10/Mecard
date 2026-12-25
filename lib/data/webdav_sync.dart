import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../algorithms/fsrs6.dart';
import '../content/card_syntax.dart' show mayContainMediaRef, mediaIdsIn;
import '../domain/entities.dart';
import '../domain/recall_grade.dart';
import 'app_store.dart';
import 'database.dart';
import 'diagnostics.dart';
import 'statistics_compute.dart';
import 'study_reminders.dart';
import 'webdav.dart';

/// 增量同步单端快照（不含媒体二进制本体，体积轻量）。
class SyncSnapshot {
  const SyncSnapshot({
    this.version = 1,
    required this.updatedAt,
    required this.decks,
    required this.cards,
    required this.cardDecks,
    required this.reviews,
    required this.practiceActivity,
    required this.tombstones,
    required this.mediaIndex,
  });

  factory SyncSnapshot.empty() => SyncSnapshot(
    updatedAt: DateTime.fromMillisecondsSinceEpoch(0).toIso8601String(),
    decks: const {},
    cards: const {},
    cardDecks: const {},
    reviews: const {},
    practiceActivity: const {},
    tombstones: const {},
    mediaIndex: const {},
  );

  final int version;
  final String updatedAt;
  final Map<String, DeckData> decks;
  final Map<String, StudyCard> cards;

  /// `cardId -> Set<deckId>`
  final Map<String, Set<String>> cardDecks;

  /// `reviewId -> review row map`
  final Map<String, Map<String, dynamic>> reviews;

  /// `activityId -> practice_activity row map`
  final Map<String, Map<String, dynamic>> practiceActivity;

  /// `"deck:<id>"` 或 `"card:<id>"` -> 删除时间戳（毫秒）
  final Map<String, int> tombstones;

  /// `mediaId -> fileName`
  final Map<String, String> mediaIndex;

  Map<String, dynamic> toJson() => {
    'version': version,
    'updatedAt': updatedAt,
    'decks': {for (final e in decks.entries) e.key: e.value.toJson()},
    'cards': {for (final e in cards.entries) e.key: e.value.toJson()},
    'cardDecks': {
      for (final e in cardDecks.entries) e.key: (e.value.toList()..sort()),
    },
    'reviews': reviews,
    'practiceActivity': practiceActivity,
    'tombstones': tombstones,
    'mediaIndex': mediaIndex,
  };

  factory SyncSnapshot.fromJson(Map<String, dynamic> json) {
    final rawDecks = json['decks'] is Map ? json['decks'] as Map : const {};
    final rawCards = json['cards'] is Map ? json['cards'] as Map : const {};
    final rawCardDecks = json['cardDecks'] is Map
        ? json['cardDecks'] as Map
        : const {};
    final rawReviews = json['reviews'] is Map
        ? json['reviews'] as Map
        : const {};
    final rawPractice = json['practiceActivity'] is Map
        ? json['practiceActivity'] as Map
        : const {};
    final rawTombstones = json['tombstones'] is Map
        ? json['tombstones'] as Map
        : const {};
    final rawMedia = json['mediaIndex'] is Map
        ? json['mediaIndex'] as Map
        : const {};

    final decks = <String, DeckData>{};
    for (final e in rawDecks.entries) {
      if (e.key is String && e.value is Map) {
        try {
          decks[e.key as String] = DeckData.fromJson(
            Map<String, dynamic>.from(e.value as Map),
          );
        } catch (_) {}
      }
    }
    final cards = <String, StudyCard>{};
    for (final e in rawCards.entries) {
      if (e.key is String && e.value is Map) {
        try {
          cards[e.key as String] = StudyCard.fromJson(
            Map<String, dynamic>.from(e.value as Map),
          );
        } catch (_) {}
      }
    }
    final cardDecks = <String, Set<String>>{};
    for (final e in rawCardDecks.entries) {
      if (e.key is String && e.value is List) {
        cardDecks[e.key as String] = {
          for (final item in e.value as List)
            if (item is String) item,
        };
      }
    }
    final reviews = <String, Map<String, dynamic>>{};
    for (final e in rawReviews.entries) {
      if (e.key is String && e.value is Map) {
        reviews[e.key as String] = Map<String, dynamic>.from(e.value as Map);
      }
    }
    final practice = <String, Map<String, dynamic>>{};
    for (final e in rawPractice.entries) {
      if (e.key is String && e.value is Map) {
        practice[e.key as String] = Map<String, dynamic>.from(e.value as Map);
      }
    }
    final tombstones = <String, int>{};
    for (final e in rawTombstones.entries) {
      if (e.key is String && e.value is num) {
        tombstones[e.key as String] = (e.value as num).toInt();
      }
    }
    final mediaIndex = <String, String>{};
    for (final e in rawMedia.entries) {
      if (e.key is String && e.value is String) {
        mediaIndex[e.key as String] = e.value as String;
      }
    }
    return SyncSnapshot(
      version: (json['version'] as num? ?? 1).toInt(),
      updatedAt: json['updatedAt'] as String? ?? '',
      decks: decks,
      cards: cards,
      cardDecks: cardDecks,
      reviews: reviews,
      practiceActivity: practice,
      tombstones: tombstones,
      mediaIndex: mediaIndex,
    );
  }
}

enum WebDavSyncChange {
  addedDecks('新增牌组', '副'),
  updatedDecks('更新牌组', '副'),
  deletedDecks('删除牌组', '副'),
  addedCards('新增卡片', '张'),
  updatedCards('更新卡片', '张'),
  deletedCards('删除卡片', '张'),
  addedReviews('新增复习记录', '条'),
  updatedReviews('更新复习记录', '条'),
  deletedReviews('删除复习记录', '条'),
  practice('练习记录变更', '条'),
  deletionMarks('写入删除标记', '条'),
  expiredDeletionMarks('清理删除标记', '条'),
  media('媒体文件', '个');

  const WebDavSyncChange(this.label, this.unit);
  final String label;
  final String unit;

  String describe(int count) => '$label $count $unit';
}

@immutable
class WebDavSyncChanges {
  const WebDavSyncChanges._empty() : _counts = const {};
  WebDavSyncChanges._(Map<WebDavSyncChange, int> counts)
    : _counts = Map.unmodifiable(counts);

  final Map<WebDavSyncChange, int> _counts;

  int count(WebDavSyncChange change) => _counts[change] ?? 0;
  bool get hasChanges => _counts.isNotEmpty;

  Iterable<String> get details sync* {
    for (final change in WebDavSyncChange.values) {
      if (count(change) > 0) yield change.describe(count(change));
    }
  }

  WebDavSyncChanges _plus(WebDavSyncChanges other) => WebDavSyncChanges._({
    for (final change in {..._counts.keys, ...other._counts.keys})
      change: count(change) + other.count(change),
  });

  Map<String, int> _toJson() => {
    for (final entry in _counts.entries) entry.key.name: entry.value,
  };

  factory WebDavSyncChanges._fromJson(Map<String, dynamic> json) =>
      WebDavSyncChanges._({
        for (final change in WebDavSyncChange.values)
          if (json.containsKey(change.name) && (json[change.name] as int) > 0)
            change: json[change.name] as int,
      });
}

@immutable
class WebDavSyncPreview {
  WebDavSyncPreview._({
    required this.remoteReachable,
    required this.isFirstRemoteInit,
    required this.pulled,
    required this.pushed,
    required this.remoteDeviceCount,
    required List<String> sampleChanges,
    this.errorMessage,
  }) : sampleChanges = List.unmodifiable(sampleChanges);

  final bool remoteReachable;
  final bool isFirstRemoteInit;
  final WebDavSyncChanges pulled;
  final WebDavSyncChanges pushed;
  final int remoteDeviceCount;
  final List<String> sampleChanges;
  final String? errorMessage;

  bool get hasChanges =>
      isFirstRemoteInit || pulled.hasChanges || pushed.hasChanges;
}

String _changesSummary(WebDavSyncChanges pulled, WebDavSyncChanges pushed) {
  if (!pulled.hasChanges && !pushed.hasChanges) return '本地与云端已一致';
  return [
    if (pulled.hasChanges) '拉取：${pulled.details.join('、')}',
    if (pushed.hasChanges) '上传：${pushed.details.join('、')}',
  ].join(' · ');
}

@immutable
class WebDavSyncHistoryEntry {
  WebDavSyncHistoryEntry({
    required this.id,
    required DateTime timestamp,
    required this.trigger,
    required this.success,
    required this.durationMs,
    this.pulled,
    this.pushed,
    String? errorMessage,
  }) : timestamp = timestamp.toUtc(),
       errorMessage = errorMessage == null
           ? null
           : _safeHistoryMessage(errorMessage);

  final String id;
  final DateTime timestamp;
  final String trigger;
  final bool success;
  final int durationMs;
  final WebDavSyncChanges? pulled;
  final WebDavSyncChanges? pushed;
  final String? errorMessage;

  String get triggerLabel => switch (trigger) {
    'manual' => '手动同步',
    'auto' => '自动同步',
    'launch' => '启动自动同步',
    'study' => '学完自动同步',
    'preview_confirmed' => '预览后同步',
    _ => '其他触发',
  };

  String get summary => success
      ? _changesSummary(
          pulled ?? const WebDavSyncChanges._empty(),
          pushed ?? const WebDavSyncChanges._empty(),
        )
      : '增量同步失败';

  Map<String, dynamic> _toJson() => {
    'id': id,
    'timestamp': timestamp.toIso8601String(),
    'trigger': trigger,
    'success': success,
    'durationMs': durationMs,
    if (pulled != null) 'pulled': pulled!._toJson(),
    if (pushed != null) 'pushed': pushed!._toJson(),
    if (errorMessage != null) 'errorMessage': errorMessage,
  };

  factory WebDavSyncHistoryEntry._fromJson(Map<String, dynamic> json) {
    final pulled = json['pulled'] as Map<String, dynamic>?;
    final pushed = json['pushed'] as Map<String, dynamic>?;
    return WebDavSyncHistoryEntry(
      id: json['id'] as String,
      timestamp: DateTime.parse(json['timestamp'] as String),
      trigger: json['trigger'] as String,
      success: json['success'] as bool,
      durationMs: json['durationMs'] as int,
      pulled: pulled == null ? null : WebDavSyncChanges._fromJson(pulled),
      pushed: pushed == null ? null : WebDavSyncChanges._fromJson(pushed),
      errorMessage: json['errorMessage'] as String?,
    );
  }
}

/// 单次 WebDAV 增量合并同步的变更摘要。
class WebDavSyncReport {
  const WebDavSyncReport({
    required this.addedDecks,
    required this.updatedDecks,
    required this.deletedDecks,
    required this.addedCards,
    required this.updatedCards,
    required this.deletedCards,
    required this.mergedReviews,
    required this.mergedPractice,
    required this.uploadedMedia,
    required this.downloadedMedia,
    this.pulled,
    this.pushed,
  });

  final int addedDecks;
  final int updatedDecks;
  final int deletedDecks;
  final int addedCards;
  final int updatedCards;
  final int deletedCards;
  final int mergedReviews;
  final int mergedPractice;
  final int uploadedMedia;
  final int downloadedMedia;
  final WebDavSyncChanges? pulled;
  final WebDavSyncChanges? pushed;

  bool get hasChanges =>
      addedDecks > 0 ||
      updatedDecks > 0 ||
      deletedDecks > 0 ||
      addedCards > 0 ||
      updatedCards > 0 ||
      deletedCards > 0 ||
      mergedReviews > 0 ||
      mergedPractice > 0 ||
      uploadedMedia > 0 ||
      downloadedMedia > 0 ||
      pulled?.hasChanges == true ||
      pushed?.hasChanges == true;

  String summary() {
    final incoming = pulled;
    final outgoing = pushed;
    if (incoming != null && outgoing != null) {
      return _changesSummary(incoming, outgoing);
    }
    if (!hasChanges) return '双向增量同步完成：本机与远端已是最新状态';
    final parts = <String>[
      if (addedDecks > 0) '合入 $addedDecks 副牌组',
      if (updatedDecks > 0) '更新 $updatedDecks 副牌组',
      if (deletedDecks > 0) '删除 $deletedDecks 副牌组',
      if (addedCards > 0) '新增 $addedCards 张卡',
      if (updatedCards > 0) '更新 $updatedCards 张卡',
      if (deletedCards > 0) '删除 $deletedCards 张卡',
      if (mergedReviews > 0) '合入 $mergedReviews 条复习记录',
      if (mergedPractice > 0) '合入 $mergedPractice 条练习记录',
      if (downloadedMedia > 0) '下载 $downloadedMedia 个媒体',
      if (uploadedMedia > 0) '上传 $uploadedMedia 个媒体',
    ];
    return '双向增量同步完成：${parts.join('，')}';
  }
}

double _syncStudyInterval(DateTime? previous, DateTime now, int dayStartHour) {
  if (previous == null) return 0;
  DateTime calendarDay(DateTime time) {
    final date = studyDate(time.toLocal(), dayStartHour);
    return DateTime.utc(date.year, date.month, date.day);
  }

  return math
      .max(0, calendarDay(now).difference(calendarDay(previous)).inDays)
      .toDouble();
}

/// 根据合并排序后的真实相邻两条复习记录计算有效间隔（优先尊重双方各自记录的 `study_day`）。
double _intervalBetweenReviews(
  Map<String, dynamic>? prevPayload,
  DateTime? previous,
  Map<String, dynamic> currPayload,
  DateTime current,
  int dayStartHour,
) {
  if (previous == null) {
    final raw = currPayload['interval_days'];
    return raw is num ? math.max(0.0, raw.toDouble()) : 0.0;
  }
  final prevDay = prevPayload?['study_day'];
  final currDay = currPayload['study_day'];
  if (prevDay is String && currDay is String) {
    final pDate = DateTime.tryParse(prevDay);
    final cDate = DateTime.tryParse(currDay);
    if (pDate != null && cDate != null) {
      final pUtc = DateTime.utc(pDate.year, pDate.month, pDate.day);
      final cUtc = DateTime.utc(cDate.year, cDate.month, cDate.day);
      return math.max(0, cUtc.difference(pUtc).inDays).toDouble();
    }
  }
  return _syncStudyInterval(previous, current, dayStartHour);
}

DateTime _syncNextDue(DateTime reviewed, int days, int dayStartHour) {
  final time = reviewed.toLocal();
  final due = DateTime(
    time.year,
    time.month,
    time.day + days,
    time.hour,
    time.minute,
    time.second,
    time.millisecond,
    time.microsecond,
  );
  if (_syncStudyInterval(time, due, dayStartHour) == days) return due;
  final start = studyDate(time, dayStartHour);
  return DateTime(start.year, start.month, start.day + days, dayStartHour);
}

String _reviewLogicalKey(Map<String, dynamic> row) =>
    '${row['card_id']}|${row['reviewed_at']}|${row['grade']}|${row['kind']}';

bool _sameDeckWeights(DeckData? a, DeckData? b) {
  if (a == null || b == null) return true;
  return listEquals(algorithmForDeck(a).params, algorithmForDeck(b).params);
}

typedef _MergeInternalResult = ({
  SyncSnapshot merged,
  WebDavSyncReport report,
  Set<String> referencedMediaIds,
  Set<String> remoteReviewedCardIds,
  Set<String> remoteTodayReviewedCardIds,
});

/// 无中心服务器双向确定性合并：
/// - 删除墓碑取最大时间戳；
/// - 牌组与卡片按 `updatedAt` LWW 与删除墓碑比较；
/// - 卡片所属牌组以较新版本（LWW 胜出端）为准，避免移走后重新出现在原牌组；
/// - 复习日志与练习日志按主键与逻辑键幂等追加合并，永不丢弃任一端学习记录；
/// - 仅在合入新复习、更换模型参数或缺少状态时重放 FSRS-6，保留本机分散排期与考前冲刺安排；
/// - 重放合并后的离线交错复习时，始终按排序后的真实相邻复习日重算间隔。
({SyncSnapshot merged, WebDavSyncReport report}) mergeSyncSnapshots(
  SyncSnapshot local,
  SyncSnapshot remote, {
  int dayStartHour = 4,
  DateTime? now,
}) {
  final res = _mergeSyncSnapshotsDetailed(
    local,
    remote,
    dayStartHour: dayStartHour,
    now: now,
  );
  return (merged: res.merged, report: res.report);
}

_MergeInternalResult _mergeSyncSnapshotsDetailed(
  SyncSnapshot local,
  SyncSnapshot remote, {
  int dayStartHour = 4,
  DateTime? now,
}) {
  final stamp = now ?? DateTime.now();
  final todayDate = studyDate(stamp.toLocal(), dayStartHour);
  final todayStartMs = DateTime(
    todayDate.year,
    todayDate.month,
    todayDate.day,
    dayStartHour,
  ).millisecondsSinceEpoch;
  final todayEndMs = DateTime(
    todayDate.year,
    todayDate.month,
    todayDate.day + 1,
    dayStartHour,
  ).millisecondsSinceEpoch;

  // 1. 合并删除墓碑。保留旧墓碑，避免离线设备的旧槽位恢复已删除的数据。
  var maxEntityTs = stamp.millisecondsSinceEpoch;
  for (final d in local.decks.values) {
    final ts = d.effectiveUpdatedAt.millisecondsSinceEpoch;
    if (ts > maxEntityTs) maxEntityTs = ts;
  }
  for (final d in remote.decks.values) {
    final ts = d.effectiveUpdatedAt.millisecondsSinceEpoch;
    if (ts > maxEntityTs) maxEntityTs = ts;
  }
  for (final c in local.cards.values) {
    final ts = c.effectiveUpdatedAt.millisecondsSinceEpoch;
    if (ts > maxEntityTs) maxEntityTs = ts;
  }
  for (final c in remote.cards.values) {
    final ts = c.effectiveUpdatedAt.millisecondsSinceEpoch;
    if (ts > maxEntityTs) maxEntityTs = ts;
  }
  final maxTombstoneTs = maxEntityTs + const Duration(days: 7).inMilliseconds;
  final tombstones = <String, int>{};
  for (final e in local.tombstones.entries) {
    tombstones[e.key] = math.min(e.value, maxTombstoneTs);
  }
  for (final e in remote.tombstones.entries) {
    final clamped = math.min(e.value, maxTombstoneTs);
    final prev = tombstones[e.key];
    if (prev == null || clamped > prev) {
      tombstones[e.key] = clamped;
    }
  }

  // 2. 合并牌组（LWW + 墓碑）。
  final deckIds = {...local.decks.keys, ...remote.decks.keys};
  final mergedDecks = <String, DeckData>{};
  var addedDecks = 0;
  var updatedDecks = 0;
  var deletedDecks = 0;

  for (final id in deckIds) {
    final l = local.decks[id];
    final r = remote.decks[id];
    final deletedAt = tombstones['deck:$id'];
    final lTs = l?.effectiveUpdatedAt.millisecondsSinceEpoch ?? -1;
    final rTs = r?.effectiveUpdatedAt.millisecondsSinceEpoch ?? -1;
    final latestTs = math.max(lTs, rTs);
    if (deletedAt != null && deletedAt >= latestTs) {
      if (l != null) deletedDecks++;
      continue;
    }
    final DeckData winner;
    if (l == null) {
      winner = r!;
      addedDecks++;
    } else if (r == null) {
      winner = l;
    } else if (rTs > lTs) {
      winner = r;
      if (jsonEncode(l.toJson()) != jsonEncode(r.toJson())) updatedDecks++;
    } else {
      winner = l;
    }
    mergedDecks[id] = winner;
  }

  // 2b. 跨端合并后清理悬空父牌组并确定性断开父子环路（按字典序最大 ID 断环）。
  for (final id in mergedDecks.keys.toList()) {
    final d = mergedDecks[id]!;
    final parent = d.parentDeckId;
    if (parent != null &&
        parent.isNotEmpty &&
        (parent == id || !mergedDecks.containsKey(parent))) {
      mergedDecks[id] = DeckData.fromJson({
        ...d.toJson(),
        'parentDeckId': null,
      });
    }
  }
  final deckIdsSorted = mergedDecks.keys.toList()..sort();
  for (final startId in deckIdsSorted) {
    final path = <String>[];
    final pathIdx = <String, int>{};
    String? cur = startId;
    while (cur != null && cur.isNotEmpty) {
      final seenAt = pathIdx[cur];
      if (seenAt != null) {
        final cycle = path.sublist(seenAt);
        cycle.sort();
        final breaker = cycle.last;
        final d = mergedDecks[breaker]!;
        mergedDecks[breaker] = DeckData.fromJson({
          ...d.toJson(),
          'parentDeckId': null,
        });
        break;
      }
      pathIdx[cur] = path.length;
      path.add(cur);
      cur = mergedDecks[cur]?.parentDeckId;
    }
  }

  // 3. 合并卡片（LWW + 墓碑 + 按胜出版本决定所属牌组，避免移卡后又回到原牌组）。
  final cardIds = {...local.cards.keys, ...remote.cards.keys};
  final mergedCards = <String, StudyCard>{};
  final mergedCardDecks = <String, Set<String>>{};
  final winnerFromRemote = <String, bool>{};
  final winnerSourceDeck = <String, DeckData?>{};
  var addedCards = 0;
  var updatedCards = 0;
  var deletedCards = 0;

  for (final id in cardIds) {
    final l = local.cards[id];
    final r = remote.cards[id];
    final deletedAt = tombstones['card:$id'];
    final lTs = l?.effectiveUpdatedAt.millisecondsSinceEpoch ?? -1;
    final rTs = r?.effectiveUpdatedAt.millisecondsSinceEpoch ?? -1;
    final latestTs = math.max(lTs, rTs);
    if (deletedAt != null && deletedAt >= latestTs) {
      if (l != null) deletedCards++;
      continue;
    }

    final localDeckSet = <String>{
      ...?local.cardDecks[id],
      if (l != null) l.deckId,
    };
    final remoteDeckSet = <String>{
      ...?remote.cardDecks[id],
      if (r != null) r.deckId,
    };

    late StudyCard winner;
    late Set<String> decksForCard;
    var isRemoteWinner = false;

    if (l == null) {
      winner = r!;
      decksForCard = {...remoteDeckSet};
      isRemoteWinner = true;
      addedCards++;
    } else if (r == null) {
      winner = l;
      decksForCard = {...localDeckSet};
      isRemoteWinner = false;
    } else if (rTs > lTs) {
      winner = r;
      decksForCard = {...remoteDeckSet};
      isRemoteWinner = true;
      if (!_sameStudyCard(l, r) || !setEquals(localDeckSet, remoteDeckSet)) {
        updatedCards++;
      }
    } else if (lTs > rTs) {
      winner = l;
      decksForCard = {...localDeckSet};
      isRemoteWinner = false;
    } else {
      // 同毫秒完全相等时间戳时以本地为基线；仅在两端所属牌组集合不同时取并集防止丢失同毫秒共享。
      winner = l;
      decksForCard = setEquals(localDeckSet, remoteDeckSet)
          ? {...localDeckSet}
          : {...localDeckSet, ...remoteDeckSet};
      isRemoteWinner = false;
    }

    decksForCard.removeWhere((deckId) => !mergedDecks.containsKey(deckId));
    if (decksForCard.isEmpty) {
      if (l != null) deletedCards++;
      continue;
    }

    winnerSourceDeck[id] = isRemoteWinner
        ? remote.decks[winner.deckId]
        : local.decks[winner.deckId];
    if (!mergedDecks.containsKey(winner.deckId)) {
      final fallbackDeck = (decksForCard.toList()..sort()).first;
      winner = winner.withValues({'deckId': fallbackDeck});
    }
    winnerFromRemote[id] = isRemoteWinner;
    mergedCards[id] = winner;
    mergedCardDecks[id] = decksForCard;
  }

  // 4. 追加合并复习记录（幂等去重，保留两端全部历史）。
  final mergedReviews = <String, Map<String, dynamic>>{};
  final seenReviewKeys = <String>{};
  final localFormalKeysByCard = <String, Set<String>>{};
  final remoteFormalKeysByCard = <String, Set<String>>{};
  final remoteReviewedCardIds = <String>{};
  final remoteTodayReviewedCardIds = <String>{};

  for (final e in local.reviews.entries) {
    if (tombstones.containsKey('review:${e.key}')) continue;
    final cardId = e.value['card_id'] as String?;
    if (cardId == null || !mergedCards.containsKey(cardId)) continue;
    final rowCopy = Map<String, dynamic>.from(e.value);
    mergedReviews[e.key] = rowCopy;
    final logical = _reviewLogicalKey(rowCopy);
    seenReviewKeys.add(logical);
    final kind = rowCopy['kind'] as String?;
    if (kind == 'formal' || kind == 'import') {
      localFormalKeysByCard.putIfAbsent(cardId, () => <String>{}).add(logical);
    }
  }
  var mergedReviewsFromRemote = 0;
  for (final e in remote.reviews.entries) {
    if (tombstones.containsKey('review:${e.key}')) continue;
    final cardId = e.value['card_id'] as String?;
    if (cardId == null || !mergedCards.containsKey(cardId)) continue;
    final rowCopy = Map<String, dynamic>.from(e.value);
    final logical = _reviewLogicalKey(rowCopy);
    final kind = rowCopy['kind'] as String?;
    if (kind == 'formal' || kind == 'import') {
      remoteFormalKeysByCard.putIfAbsent(cardId, () => <String>{}).add(logical);
    }
    if (mergedReviews.containsKey(e.key)) continue;
    if (!seenReviewKeys.add(logical)) continue;
    mergedReviews[e.key] = rowCopy;
    mergedReviewsFromRemote++;
    remoteReviewedCardIds.add(cardId);
    final ts = (rowCopy['reviewed_at'] as num?)?.toInt();
    if (ts != null &&
        ts >= todayStartMs &&
        ts < todayEndMs &&
        (kind == 'formal' || kind == 'practice')) {
      remoteTodayReviewedCardIds.add(cardId);
    }
  }

  // 5. 追加合并专项练习记录。
  final mergedPractice = <String, Map<String, dynamic>>{};
  for (final e in local.practiceActivity.entries) {
    final cardId = e.value['card_id'] as String?;
    if (cardId != null && !mergedCards.containsKey(cardId)) continue;
    mergedPractice[e.key] = Map<String, dynamic>.from(e.value);
  }
  var mergedPracticeFromRemote = 0;
  for (final e in remote.practiceActivity.entries) {
    final cardId = e.value['card_id'] as String?;
    if (cardId != null && !mergedCards.containsKey(cardId)) continue;
    if (mergedPractice.containsKey(e.key)) continue;
    mergedPractice[e.key] = Map<String, dynamic>.from(e.value);
    mergedPracticeFromRemote++;
  }

  // 6. 按需重放 FSRS-6：先筛出真正需要重放的卡片集合，跳过其余未变动卡片的历史归组与全量排序。
  final cardsToReplay = <String>{};
  for (final entry in mergedCards.entries) {
    final cardId = entry.key;
    final card = entry.value;
    final deck = mergedDecks[card.deckId];
    if (deck == null) continue;
    final isRemote = winnerFromRemote[cardId] ?? false;
    final deckModelChanged = !_sameDeckWeights(winnerSourceDeck[cardId], deck);
    final missingMemory =
        card.state == null || card.lastReview == null || card.dueAt == null;
    final hasOtherSideReviews = isRemote
        ? (localFormalKeysByCard[cardId]?.isNotEmpty ?? false)
        : remoteReviewedCardIds.contains(cardId);
    if (hasOtherSideReviews || deckModelChanged || missingMemory) {
      cardsToReplay.add(cardId);
    }
  }

  final reviewsByCard = <String, List<Map<String, dynamic>>>{};
  if (cardsToReplay.isNotEmpty) {
    for (final r in mergedReviews.values) {
      final kind = r['kind'] as String?;
      if (kind != 'formal' && kind != 'import') continue;
      final cardId = r['card_id'] as String?;
      if (cardId == null || !cardsToReplay.contains(cardId)) continue;
      reviewsByCard.putIfAbsent(cardId, () => []).add(r);
    }
  }

  for (final entry in reviewsByCard.entries) {
    final cardId = entry.key;
    final card = mergedCards[cardId];
    if (card == null) continue;
    final deck = mergedDecks[card.deckId]!;
    final resetCutoff = card.resetAt?.millisecondsSinceEpoch;
    final history =
        <Map<String, dynamic>>[
          for (final r in entry.value)
            if (r['reviewed_at'] is num &&
                (resetCutoff == null ||
                    (r['reviewed_at'] as num).toInt() > resetCutoff))
              r,
        ]..sort((a, b) {
          final cmp = ((a['reviewed_at'] as num).toInt()).compareTo(
            (b['reviewed_at'] as num).toInt(),
          );
          return cmp != 0
              ? cmp
              : ((a['id'] as String?) ?? '').compareTo(
                  (b['id'] as String?) ?? '',
                );
        });
    if (history.isEmpty) continue;

    final isRemote = winnerFromRemote[cardId] ?? false;
    final winnerKeys = isRemote
        ? (remoteFormalKeysByCard[cardId] ?? const <String>{})
        : (localFormalKeysByCard[cardId] ?? const <String>{});
    final hasNewReviews = history.any(
      (r) => !winnerKeys.contains(_reviewLogicalKey(r)),
    );
    final sourceDeck = winnerSourceDeck[cardId];
    final deckModelChanged = !_sameDeckWeights(sourceDeck, deck);
    final missingMemory =
        card.state == null || card.lastReview == null || card.dueAt == null;

    if (!hasNewReviews && !deckModelChanged && !missingMemory) {
      // 无新增复习且算法权重未变更：完整保留胜出端已有记忆状态与人工分散/考前排期。
      continue;
    }

    // 检查胜出端原到期日是否与自然排期偏离（用于区分分散恢复/考前冲刺与自然到期日）。
    var winnerHadCustomDue = false;
    if (card.dueAt != null && card.lastReview != null) {
      final prevState = MemoryState.read(card.state);
      if (prevState != null) {
        final prevModel = algorithmForDeck(sourceDeck ?? deck);
        final naturalDue = _syncNextDue(
          card.lastReview!,
          prevModel.nextInterval(prevState.stability),
          dayStartHour,
        );
        winnerHadCustomDue =
            card.dueAt!.difference(naturalDue).abs() >
            const Duration(minutes: 1);
      }
    }

    final model = algorithmForDeck(deck);
    final firstRawPayload = history.first['payload'];
    final firstPayload = firstRawPayload is String
        ? decodeObject(firstRawPayload)
        : <String, dynamic>{};
    MemoryState? state = resetCutoff == null
        ? MemoryState.read(firstPayload['sr_state_before'] as String?)
        : null;
    DateTime? previous;
    Map<String, dynamic>? previousPayload;
    DateTime? firstTime;

    for (final row in history) {
      final rawGrade = (row['grade'] as num?)?.toInt();
      if (rawGrade == null) continue;
      final rating = RecallGrade.fromAppCode(rawGrade);
      if (rating == null) continue;
      final time = DateTime.fromMillisecondsSinceEpoch(
        (row['reviewed_at'] as num).toInt(),
      );
      firstTime ??= time;
      final rawPayload = row['payload'];
      final payload = rawPayload is String
          ? decodeObject(rawPayload)
          : <String, dynamic>{};
      final firstAfterReset = previous == null && resetCutoff != null;
      final interval = firstAfterReset
          ? 0.0
          : _intervalBetweenReviews(
              previousPayload,
              previous,
              payload,
              time,
              dayStartHour,
            );
      // 合并离线交错复习后，如果间隔发生变化，同步修正落库 payload.interval_days，
      // 确保后续单机 historyFor 与 FSRS 拟合也使用准确间隔。
      final recorded = payload['interval_days'];
      if ((previous != null || firstAfterReset) &&
          (recorded is! num || (recorded.toDouble() - interval).abs() > 1e-6)) {
        final updatedPayload = {...payload, 'interval_days': interval};
        row['payload'] = jsonEncode(updatedPayload);
        final rowId = row['id'] as String?;
        if (rowId != null && mergedReviews.containsKey(rowId)) {
          mergedReviews[rowId] = row;
        }
      }
      state = model.review(state, rating, interval);
      previous = time;
      previousPayload = payload;
    }

    if (state != null && previous != null) {
      final days = model.nextInterval(state.stability);
      final recomputedDue = _syncNextDue(previous, days, dayStartHour);
      final latestReviewAdvanced =
          card.lastReview == null || previous.isAfter(card.lastReview!);
      final shouldUpdateDue =
          card.dueAt == null ||
          (hasNewReviews && (latestReviewAdvanced || !winnerHadCustomDue));

      mergedCards[cardId] = card.withValues({
        'state': state.toJsonString(),
        'firstLearned': (card.firstLearned ?? firstTime)?.toIso8601String(),
        'lastReview': previous.toIso8601String(),
        'scheduledAsNew': false,
        if (shouldUpdateDue) 'dueAt': recomputedDue.toIso8601String(),
        'algorithm': fsrs6Version,
      });
    }
  }

  // 7. 汇总存活卡片引用的媒体索引。
  final referencedMedia = <String>{};
  for (final c in mergedCards.values) {
    if (mayContainMediaRef(c.source)) {
      referencedMedia.addAll(mediaIdsIn(c.source));
    }
  }
  final mergedMediaIndex = <String, String>{};
  for (final id in referencedMedia) {
    final name = local.mediaIndex[id] ?? remote.mediaIndex[id];
    if (name != null) mergedMediaIndex[id] = name;
  }

  final merged = SyncSnapshot(
    updatedAt: stamp.toIso8601String(),
    decks: mergedDecks,
    cards: mergedCards,
    cardDecks: mergedCardDecks,
    reviews: mergedReviews,
    practiceActivity: mergedPractice,
    tombstones: tombstones,
    mediaIndex: mergedMediaIndex,
  );
  final report = WebDavSyncReport(
    addedDecks: addedDecks,
    updatedDecks: updatedDecks,
    deletedDecks: deletedDecks,
    addedCards: addedCards,
    updatedCards: updatedCards,
    deletedCards: deletedCards,
    mergedReviews: mergedReviewsFromRemote,
    mergedPractice: mergedPracticeFromRemote,
    uploadedMedia: 0,
    downloadedMedia: 0,
  );
  return (
    merged: merged,
    report: report,
    referencedMediaIds: referencedMedia,
    remoteReviewedCardIds: remoteReviewedCardIds,
    remoteTodayReviewedCardIds: remoteTodayReviewedCardIds,
  );
}

typedef _RemoteBundle = ({
  SyncSnapshot combined,
  bool stateExists,
  bool stateEncrypted,
  String? stateEtag,
  int peerCount,
  Map<String, String> peerDigests,
});

String _bytesSignature(Uint8List bytes) {
  // FNV-1a 64-bit 轻量内容签名（兼容 Dart VM 与 Web JS 53-bit 安全整数，拆分高低位）。
  var h1 = 0x811c9dc5;
  var h2 = 0x9e3779b9;
  for (final b in bytes) {
    h1 = ((h1 ^ b) * 0x01000193) & 0xffffffff;
    h2 = ((h2 ^ (b + 17)) * 0x85ebca6b) & 0xffffffff;
  }
  return '${bytes.length}:${h1.toRadixString(16)}:${h2.toRadixString(16)}';
}

typedef _MergeSyncInput = ({
  SyncSnapshot local,
  SyncSnapshot remote,
  int dayStartHour,
  DateTime now,
});

_MergeInternalResult _mergeSyncSnapshotsWorker(_MergeSyncInput input) =>
    _mergeSyncSnapshotsDetailed(
      input.local,
      input.remote,
      dayStartHour: input.dayStartHour,
      now: input.now,
    );

bool _sameDeckData(DeckData a, DeckData b) {
  if (identical(a, b)) return true;
  return a.id == b.id &&
      a.name == b.name &&
      a.description == b.description &&
      a.group == b.group &&
      a.parentDeckId == b.parentDeckId &&
      a.presetId == b.presetId &&
      a.newLimit == b.newLimit &&
      a.reviewLimit == b.reviewLimit &&
      a.sortOrder == b.sortOrder &&
      a.targetRetention == b.targetRetention &&
      a.maxInterval == b.maxInterval &&
      a.noteFolder == b.noteFolder &&
      a.updatedAt == b.updatedAt &&
      listEquals(a.params, b.params) &&
      listEquals(a.chapters, b.chapters);
}

bool _sameStudyCard(StudyCard a, StudyCard b) {
  if (identical(a, b)) return true;
  return a.id == b.id &&
      a.deckId == b.deckId &&
      a.source == b.source &&
      a.chapter == b.chapter &&
      a.plan == b.plan &&
      a.enrolledAt == b.enrolledAt &&
      a.state == b.state &&
      a.dueAt == b.dueAt &&
      a.scheduledAsNew == b.scheduledAsNew &&
      a.lastReview == b.lastReview &&
      a.firstLearned == b.firstLearned &&
      a.buriedUntil == b.buriedUntil &&
      a.resetAt == b.resetAt &&
      a.noteId == b.noteId &&
      a.cardVariant == b.cardVariant &&
      a.mnemonic == b.mnemonic &&
      a.flag == b.flag &&
      a.algorithm == b.algorithm &&
      a.favorite == b.favorite &&
      a.noteSource == b.noteSource &&
      a.createdAt == b.createdAt &&
      a.updatedAt == b.updatedAt &&
      listEquals(a.tags, b.tags);
}

bool _sameMapRow(Map<String, dynamic> a, Map<String, dynamic> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (b[entry.key] != entry.value) return false;
  }
  return true;
}

WebDavSyncChanges _snapshotChanges(
  SyncSnapshot before,
  SyncSnapshot after, {
  required int media,
  List<String>? samples,
  String sampleDirection = '',
}) {
  final counts = <WebDavSyncChange, int>{};

  void add(WebDavSyncChange change) {
    counts.update(change, (count) => count + 1, ifAbsent: () => 1);
  }

  void entities<T>(
    Map<String, T> previous,
    Map<String, T> next,
    ({
      WebDavSyncChange added,
      WebDavSyncChange updated,
      WebDavSyncChange deleted,
    })
    kinds,
    bool Function(String, T, T) same,
    String Function(T) title,
  ) {
    void record(WebDavSyncChange kind, T value) {
      add(kind);
      if (samples != null && samples.length < 5) {
        samples.add('$sampleDirection · ${kind.label}「${title(value)}」');
      }
    }

    for (final entry in next.entries) {
      final old = previous[entry.key];
      if (old == null) {
        record(kinds.added, entry.value);
      } else if (!same(entry.key, old, entry.value)) {
        record(kinds.updated, entry.value);
      }
    }
    for (final entry in previous.entries) {
      if (!next.containsKey(entry.key)) record(kinds.deleted, entry.value);
    }
  }

  entities(
    before.decks,
    after.decks,
    const (
      added: WebDavSyncChange.addedDecks,
      updated: WebDavSyncChange.updatedDecks,
      deleted: WebDavSyncChange.deletedDecks,
    ),
    (_, old, next) => _sameDeckData(old, next),
    (deck) => deck.name,
  );
  entities(
    before.cards,
    after.cards,
    const (
      added: WebDavSyncChange.addedCards,
      updated: WebDavSyncChange.updatedCards,
      deleted: WebDavSyncChange.deletedCards,
    ),
    (id, old, next) =>
        _sameStudyCard(old, next) &&
        setEquals(before.cardDecks[id], after.cardDecks[id]),
    (card) {
      final line = card.source.trimLeft().split('\n').first.trimRight();
      if (line.isEmpty) return '未命名卡片';
      final runes = line.runes;
      final short = String.fromCharCodes(runes.take(48));
      return short.length < line.length ? '$short…' : short;
    },
  );

  for (final entry in after.reviews.entries) {
    final old = before.reviews[entry.key];
    if (old == null) {
      add(WebDavSyncChange.addedReviews);
    } else if (!_sameMapRow(old, entry.value)) {
      add(WebDavSyncChange.updatedReviews);
    }
  }
  for (final id in before.reviews.keys) {
    if (!after.reviews.containsKey(id)) add(WebDavSyncChange.deletedReviews);
  }
  for (final entry in after.practiceActivity.entries) {
    final old = before.practiceActivity[entry.key];
    if (old == null || !_sameMapRow(old, entry.value)) {
      add(WebDavSyncChange.practice);
    }
  }
  for (final id in before.practiceActivity.keys) {
    if (!after.practiceActivity.containsKey(id)) add(WebDavSyncChange.practice);
  }
  for (final entry in after.tombstones.entries) {
    if (before.tombstones[entry.key] != entry.value) {
      add(WebDavSyncChange.deletionMarks);
    }
  }
  for (final key in before.tombstones.keys) {
    if (!after.tombstones.containsKey(key)) {
      add(WebDavSyncChange.expiredDeletionMarks);
    }
  }
  if (media > 0) counts[WebDavSyncChange.media] = media;
  return WebDavSyncChanges._(counts);
}

bool _isNetworkError(Object error) =>
    error is TimeoutException || error is http.ClientException;

const _safeSyncErrors = {
  '已开启端到端加密，请先填写加密口令',
  '端到端解密失败：加密口令错误或远端数据已被篡改',
  '远端数据已启用端到端加密，请在 WebDAV 设置中填写加密口令',
  '已开启端到端加密，拒绝读取未加密的远端数据',
  '远端加密状态尚未建立，请重试同步',
  'WebDAV 认证失败，请检查用户名和密码',
  'WebDAV 没有访问或写入权限',
  'WebDAV 地址或备份目录不存在',
  'WebDAV 地址发生跳转，请填写服务器最终的目录地址',
  '备份文件不在当前 WebDAV 目录中',
  '不是 Mecard 备份包',
  '不支持此备份版本',
  '远端媒体文件已不存在，请刷新后重试',
  '检测到其他设备正在同时同步，已达最大重试次数，请稍后重试',
  '检测到其他设备正在同时同步，请稍后重试',
  '检测到远端同步状态已被其他设备更新，正在重新合并',
  'WebDAV 网络请求失败，请检查连接后重试',
  'WebDAV 网络请求超时，请稍后重试',
  '请填写完整的 HTTP 或 HTTPS WebDAV 地址',
  '地址只填写服务器路径，账号密码请填写在下方',
  '备份目录不能包含 . 或 ..',
  'WebDAV 相对路径不合法',
  '无法读取 WebDAV 数据，请检查地址与远端文件',
};
final _httpStatusError = RegExp(r'^WebDAV 请求失败（HTTP [0-9]{3}）$');
const _genericSyncError = '同步失败，请检查连接与远端同步数据';

String _safeHistoryMessage(String message) =>
    _safeSyncErrors.contains(message) ||
        _httpStatusError.stringMatch(message) == message
    ? message
    : _genericSyncError;

typedef _SyncTarget = ({
  Uri? directory,
  String username,
  String password,
  bool e2eeEnabled,
  String passphrase,
});

_SyncTarget _syncTarget(WebDavConfig config) {
  Uri? directory;
  try {
    directory = config.directory;
  } on FormatException {
    // 无效地址也走同步错误与历史记录流程。
  }
  return (
    directory: directory,
    username: config.username,
    password: config.password,
    e2eeEnabled: config.e2eeEnabled,
    passphrase: config.e2eePassphrase,
  );
}

/// 编排本地 SQLite 与 WebDAV `sync/` 目录的多设备轻量增量同步。
class WebDavSyncService {
  static const historySettingKey = AppStore.webDavSyncHistorySetting;
  static const _historyLimit = 30;
  static const _syncDir = ['sync'];
  static const _mediaDir = ['sync', 'media'];
  static const _devicesDir = ['sync', 'devices'];
  static const _statePath = ['sync', 'state.json.gz'];
  static const _maxConflictRetries = 5;
  static const _isolateEntityThreshold = 200;
  static const _isolateBytesThreshold = 16384;

  /// 同一本地库串行写入，相同配置可复用正在执行的同步。
  static final _activeSyncs =
      Expando<
        ({_SyncTarget target, String trigger, Future<WebDavSyncReport> result})
      >('webdavSync');
  static final _historyRevisions = Expando<ValueNotifier<int>>();

  /// 只使用固定提示，响应正文、地址和凭据不进入界面或日志。
  static String safeErrorSummary(Object error) {
    if (error is TimeoutException) return 'WebDAV 网络请求超时，请稍后重试';
    if (error is http.ClientException) return 'WebDAV 网络请求失败，请检查连接后重试';
    if (error is WebDavConflictException) {
      return const WebDavConflictException().message;
    }
    if (error is WebDavException) return _safeHistoryMessage(error.message);
    if (error is FormatException) {
      final message = error.message;
      return _safeSyncErrors.contains(message)
          ? message
          : '无法读取 WebDAV 数据，请检查地址与远端文件';
    }
    return _genericSyncError;
  }

  static ValueNotifier<int> _historyRevision(AppStore store) =>
      _historyRevisions[store] ??= ValueNotifier(0);

  static ValueListenable<int> historyRevisionFor(AppStore store) =>
      _historyRevision(store);

  static Future<List<WebDavSyncHistoryEntry>> loadSyncHistory(
    AppStore store,
  ) async {
    final raw = await store.setting(historySettingKey);
    if (raw == null) return const [];
    try {
      final entries = (jsonDecode(raw) as List)
          .cast<Map<String, dynamic>>()
          .map(WebDavSyncHistoryEntry._fromJson);
      return List.unmodifiable(entries.take(_historyLimit));
    } on FormatException {
      return const [];
    } on TypeError {
      return const [];
    }
  }

  static Future<void> appendSyncHistory(
    AppStore store,
    WebDavSyncHistoryEntry entry,
  ) async {
    await store.db.transaction(() async {
      final next = (await loadSyncHistory(store))
          .where((old) => old.id != entry.id)
          .toList();
      final index = next.indexWhere(
        (old) => !old.timestamp.isAfter(entry.timestamp),
      );
      next.insert(index == -1 ? next.length : index, entry);
      await store.setSetting(
        historySettingKey,
        jsonEncode([
          for (final item in next.take(_historyLimit)) item._toJson(),
        ]),
      );
    });
    _historyRevision(store).value++;
  }

  static Future<void> clearSyncHistory(AppStore store) async {
    await store.clearSetting(historySettingKey);
    _historyRevision(store).value++;
  }

  /// 过滤手动上传的全量备份，直接跳过同步历史键，消除二次解压重压 ZIP 开销。
  static Future<Uint8List> backupForWebDav(AppStore store) =>
      store.backup(excludeSettings: const {historySettingKey});

  static Uint8List encodeSnapshot(SyncSnapshot snapshot) {
    final raw = utf8.encode(jsonEncode(snapshot.toJson()));
    return Uint8List.fromList(GZipEncoder().encode(raw));
  }

  static Future<Uint8List> _encodeSnapshotAsync(SyncSnapshot snapshot) {
    final size = snapshot.cards.length + snapshot.reviews.length;
    if (kIsWeb || size < _isolateEntityThreshold) {
      return Future<Uint8List>.value(encodeSnapshot(snapshot));
    }
    return compute(encodeSnapshot, snapshot);
  }

  static const _maxDecodedSnapshotBytes = 128 * 1024 * 1024;

  static SyncSnapshot decodeSnapshot(Uint8List bytes) {
    List<int> jsonBytes;
    // 兼容 GZip 压缩与纯 UTF-8 JSON 两种远端状态编码，并限制解压体积防范解压炸弹。
    if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
      jsonBytes = GZipDecoder().decodeBytes(bytes);
      if (jsonBytes.length > _maxDecodedSnapshotBytes) {
        throw const FormatException('远端同步快照体积超出安全上限');
      }
    } else {
      if (bytes.length > _maxDecodedSnapshotBytes) {
        throw const FormatException('远端同步快照体积超出安全上限');
      }
      jsonBytes = bytes;
    }
    return SyncSnapshot.fromJson(decodeObject(utf8.decode(jsonBytes)));
  }

  static Future<SyncSnapshot> _decodeSnapshotAsync(Uint8List bytes) {
    if (kIsWeb || bytes.length < _isolateBytesThreshold) {
      return Future<SyncSnapshot>.value(decodeSnapshot(bytes));
    }
    return compute(decodeSnapshot, bytes);
  }

  static Future<_MergeInternalResult> _mergeAsync(
    SyncSnapshot local,
    SyncSnapshot remote, {
    required int dayStartHour,
    required DateTime now,
  }) {
    final size =
        local.cards.length +
        local.reviews.length +
        remote.cards.length +
        remote.reviews.length;
    final input = (
      local: local,
      remote: remote,
      dayStartHour: dayStartHour,
      now: now,
    );
    if (kIsWeb || size < _isolateEntityThreshold) {
      return Future.value(_mergeSyncSnapshotsWorker(input));
    }
    return compute(_mergeSyncSnapshotsWorker, input);
  }

  static Future<String?> _readDeviceId(AppStore store) async {
    final existing = await store.setting(AppStore.webDavDeviceIdSetting);
    final trimmed = existing?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  static Future<String> _ensureDeviceId(AppStore store) async {
    final existing = await _readDeviceId(store);
    if (existing != null) return existing;
    final id = 'dev_${newId()}';
    await store.setSetting(AppStore.webDavDeviceIdSetting, id);
    return id;
  }

  /// 从本机数据库读取轻量增量同步快照（不含媒体二进制；可在已有事务内调用）。
  static Future<SyncSnapshot> readLocalSnapshot(AppStore store) async {
    // 直接查 decks 表，避免在写事务内复用事务外部的 decks() Future 缓存导致重入死锁。
    final deckRows = await store.db.rows(
      'SELECT payload FROM decks ORDER BY rowid',
    );
    final decks = <String, DeckData>{};
    for (final r in deckRows) {
      final d = DeckData.fromJson(decodeObject(r['payload']));
      decks[d.id] = d;
    }
    final cardRows = await store.db.rows('SELECT payload FROM cards');
    final cards = <String, StudyCard>{};
    for (final r in cardRows) {
      final c = StudyCard.fromJson(decodeObject(r['payload']));
      cards[c.id] = c;
    }
    final cardDeckRows = await store.db.rows(
      'SELECT card_id, deck_id FROM card_decks',
    );
    final cardDecks = <String, Set<String>>{};
    for (final r in cardDeckRows) {
      cardDecks
          .putIfAbsent(r['card_id'] as String, () => <String>{})
          .add(r['deck_id'] as String);
    }
    final reviewRows = await store.db.rows('SELECT * FROM reviews');
    final reviews = {
      for (final r in reviewRows)
        r['id'] as String: Map<String, dynamic>.from(r),
    };
    final practiceRows = await store.db.rows('SELECT * FROM practice_activity');
    final practice = {
      for (final r in practiceRows)
        r['id'] as String: Map<String, dynamic>.from(r),
    };
    final tombstoneRows = await store.db.rows(
      'SELECT entity_type, entity_id, deleted_at FROM deleted_entities',
    );
    final tombstones = {
      for (final r in tombstoneRows)
        '${r['entity_type']}:${r['entity_id']}': (r['deleted_at'] as num)
            .toInt(),
    };
    final mediaRows = await store.db.rows('SELECT id, name FROM media');
    final mediaIndex = {
      for (final r in mediaRows) r['id'] as String: r['name'] as String,
    };
    return SyncSnapshot(
      updatedAt: DateTime.now().toIso8601String(),
      decks: decks,
      cards: cards,
      cardDecks: cardDecks,
      reviews: reviews,
      practiceActivity: practice,
      tombstones: tombstones,
      mediaIndex: mediaIndex,
    );
  }

  /// 读取远端聚合状态 `sync/state.json.gz` 以及 `sync/devices/` 下其他设备独占槽位并确定性合并，
  /// 保证即便在不支持 `ETag` / `If-Match` 的 WebDAV 服务器上并发同步也不会丢失任何设备的数据。
  static Future<_RemoteBundle> _fetchRemoteBundle(
    WebDavClient client,
    String? selfSlotFile,
    int dayStartHour,
    DateTime now, {
    bool trackPeerDigests = true,
  }) async {
    final stateObj = await client.getRelativeWithMeta(_statePath);
    var combined = stateObj == null
        ? SyncSnapshot.empty()
        : await _decodeSnapshotAsync(stateObj.bytes);

    final peerDigests = <String, String>{};
    var peerCount = 0;
    final deviceFiles =
        (await client.listRelativeNames(_devicesDir))
            .where((name) => name != selfSlotFile && name.endsWith('.json.gz'))
            .toList()
          ..sort();
    for (final fileName in deviceFiles) {
      final bytes = await client.getRelative([..._devicesDir, fileName]);
      if (bytes == null) continue;
      peerCount++;
      if (trackPeerDigests) peerDigests[fileName] = _bytesSignature(bytes);
      final peerSnapshot = await _decodeSnapshotAsync(bytes);
      combined = (await _mergeAsync(
        combined,
        peerSnapshot,
        dayStartHour: dayStartHour,
        now: now,
      )).merged;
    }

    return (
      combined: combined,
      stateExists: stateObj != null,
      stateEncrypted: stateObj?.encrypted ?? false,
      stateEtag: stateObj?.etag,
      peerCount: peerCount,
      peerDigests: peerDigests,
    );
  }

  static void _requirePassphrase(WebDavClient client) {
    if (client.config.e2eeEnabled && client.config.e2eePassphrase.isEmpty) {
      throw const WebDavException('已开启端到端加密，请先填写加密口令');
    }
  }

  static Future<Set<String>> _templateMediaIds(AppStore store) async => {
    for (final template in await store.customCardTemplates())
      if (mayContainMediaRef(template.content)) ...mediaIdsIn(template.content),
  };

  static ({List<String> uploads, Map<String, String> downloads}) _planMedia(
    SyncSnapshot local,
    SyncSnapshot remote,
    Set<String> cardMediaIds,
    Set<String> templateMediaIds,
    Set<String> remoteMediaFiles,
  ) {
    final uploads = <String>[];
    final downloads = <String, String>{};
    for (final id in {...cardMediaIds, ...templateMediaIds}) {
      final hasLocalFile = local.mediaIndex.containsKey(id);
      final hasRemoteFile = remoteMediaFiles.contains(id);
      if (hasLocalFile && !hasRemoteFile) {
        uploads.add(id);
      } else if (!hasLocalFile && hasRemoteFile) {
        downloads[id] = remote.mediaIndex[id] ?? id;
      }
    }
    return (uploads: uploads, downloads: downloads);
  }

  /// 读取快照和媒体目录，再用真实的合并规则估算双方变动。
  static Future<WebDavSyncPreview> previewSync(
    AppStore store,
    WebDavClient client, {
    DateTime? at,
  }) async {
    try {
      return await _previewSync(store, client, at ?? DateTime.now());
    } on Object catch (error) {
      throw WebDavException(safeErrorSummary(error));
    }
  }

  static Future<WebDavSyncPreview> _previewSync(
    AppStore store,
    WebDavClient client,
    DateTime now,
  ) async {
    _requirePassphrase(client);
    final dayStartHour = store.preferences.dayStartHour;
    final (local, deviceId, templateMediaIds) = await store.db.transaction(
      () async {
        return (
          await readLocalSnapshot(store),
          await _readDeviceId(store),
          await _templateMediaIds(store),
        );
      },
    );

    late final _RemoteBundle remote;
    late final Set<String> remoteMedia;
    try {
      remote = await _fetchRemoteBundle(
        client,
        deviceId == null ? null : '$deviceId.json.gz',
        dayStartHour,
        now,
        trackPeerDigests: false,
      );
      remoteMedia = await client.listRelativeNames(_mediaDir);
    } on Object catch (error) {
      if (!_isNetworkError(error)) rethrow;
      return WebDavSyncPreview._(
        remoteReachable: false,
        isFirstRemoteInit: false,
        pulled: const WebDavSyncChanges._empty(),
        pushed: const WebDavSyncChanges._empty(),
        remoteDeviceCount: 0,
        sampleChanges: const [],
        errorMessage: safeErrorSummary(error),
      );
    }

    final detailed = await _mergeAsync(
      local,
      remote.combined,
      dayStartHour: dayStartHour,
      now: now,
    );
    final merged = detailed.merged;
    final media = _planMedia(
      local,
      remote.combined,
      detailed.referencedMediaIds,
      templateMediaIds,
      remoteMedia,
    );
    final samples = <String>[];
    final pulled = _snapshotChanges(
      local,
      merged,
      media: media.downloads.length,
      samples: samples,
      sampleDirection: '拉取',
    );
    final pushed = _snapshotChanges(
      remote.combined,
      merged,
      media: media.uploads.length,
      samples: samples,
      sampleDirection: '上传',
    );
    return WebDavSyncPreview._(
      remoteReachable: true,
      isFirstRemoteInit: !remote.stateExists && remote.peerCount == 0,
      pulled: pulled,
      pushed: pushed,
      remoteDeviceCount: remote.peerCount,
      sampleChanges: samples,
    );
  }

  /// 精准修剪本机学习队列：仅移除已删/停用/远端今日已学或已延期的条目，
  /// 完整保留本机其他卡片的待巩固任务（如刚评为“忘记”尚未巩固的卡片）。
  static Future<void> _pruneSessionInTx(
    AppStore store,
    SyncSnapshot merged,
    Set<String> remoteTodayReviewedCardIds,
    DateTime now,
  ) async {
    final oldSession = await store.session();
    if (oldSession == null) return;
    final dayEnd = store.studyDayEnd(now);
    final kept = <QueueEntry>[];
    var changed = false;

    for (final entry in oldSession.queue) {
      final card = merged.cards[entry.cardId];
      if (card == null || card.plan != 'active') {
        changed = true;
        continue;
      }
      if (remoteTodayReviewedCardIds.contains(entry.cardId)) {
        changed = true;
        continue;
      }
      final waitsForDate = card.dueAt?.isBefore(dayEnd) == false;
      if (!entry.hasRelearning &&
          (card.scheduledAsNew
              ? entry.stage != 'new' || waitsForDate
              : entry.stage == 'review' && waitsForDate)) {
        changed = true;
        continue;
      }
      kept.add(entry);
    }

    if (!changed) return;
    final next = StudySession(
      day: oldSession.day,
      queue: kept,
      completed: oldSession.completed,
      started: oldSession.started,
      newCardOrder: oldSession.newCardOrder,
    );
    await store.setSetting('session', jsonEncode(next.toJson()));
  }

  /// 执行一次完整的无中心 WebDAV 双向增量合并同步。
  static Future<WebDavSyncReport> sync(
    AppStore store,
    WebDavClient client, {
    DateTime? at,
    String trigger = 'manual',
  }) async {
    final target = _syncTarget(client.config);
    var existing = _activeSyncs[store];
    while (existing != null) {
      if (target.directory != null &&
          existing.target == target &&
          (trigger != 'preview_confirmed' || existing.trigger == trigger)) {
        return existing.result;
      }
      try {
        await existing.result;
      } on WebDavException {
        // 前一任务的错误已写入自己的历史，本次请求继续同步目标目录。
      }
      existing = _activeSyncs[store];
    }
    final tracked = _syncWithHistory(store, client, at: at, trigger: trigger)
        .whenComplete(() {
          _activeSyncs[store] = null;
        });
    _activeSyncs[store] = (target: target, trigger: trigger, result: tracked);
    return tracked;
  }

  static Future<WebDavSyncReport> _syncWithHistory(
    AppStore store,
    WebDavClient client, {
    required DateTime? at,
    required String trigger,
  }) async {
    final start = DateTime.now().toUtc();
    final elapsed = Stopwatch()..start();
    WebDavSyncReport? report;
    String? errorMessage;
    try {
      report = await _runSync(store, client, at: at);
      return report;
    } on Object catch (error) {
      errorMessage = safeErrorSummary(error);
      throw WebDavException(errorMessage);
    } finally {
      elapsed.stop();
      if (!store.isDisposed) {
        try {
          await appendSyncHistory(
            store,
            WebDavSyncHistoryEntry(
              id: newId(),
              timestamp: start,
              trigger: trigger,
              success: report != null,
              durationMs: elapsed.elapsedMilliseconds,
              pulled: report?.pulled,
              pushed: report?.pushed,
              errorMessage: errorMessage,
            ),
          );
        } catch (_) {
          // 历史写入失败时保留实际同步结果或安全错误提示。
        }
      }
    }
  }

  static Future<WebDavSyncReport> _runSync(
    AppStore store,
    WebDavClient client, {
    DateTime? at,
  }) async {
    _requirePassphrase(client);
    final syncNow = at ?? DateTime.now();
    await client.ensureSubdirectory(_syncDir);
    await client.ensureSubdirectory(_mediaDir);
    await client.ensureSubdirectory(_devicesDir);

    final deviceId = await _ensureDeviceId(store);
    final selfSlotFile = '$deviceId.json.gz';
    final selfSlotPath = [..._devicesDir, selfSlotFile];

    // 先验证能读取现有远端快照。口令不符时，不能发布其他设备无法解密的数据。
    var initialRemote = await _fetchRemoteBundle(
      client,
      selfSlotFile,
      store.preferences.dayStartHour,
      syncNow,
    );
    if (client.config.e2eeEnabled && !initialRemote.stateExists) {
      // 空目录先由条件写入选定加密口令，再验证胜出的状态。
      // 并发设备即使配置了不同口令，也只能在验证成功后发布设备与媒体数据。
      try {
        await client.putRelative(
          _statePath,
          await _encodeSnapshotAsync(initialRemote.combined),
          contentType: 'application/gzip',
          ifNoneMatchAny: true,
        );
      } on WebDavConflictException {
        // 另一台设备已初始化，仍需读取并验证该状态。
      }
      initialRemote = await _fetchRemoteBundle(
        client,
        selfSlotFile,
        store.preferences.dayStartHour,
        syncNow,
      );
      if (!initialRemote.stateEncrypted) {
        throw const WebDavException('远端加密状态尚未建立，请重试同步');
      }
    }
    var totalAddedDecks = 0;
    var totalUpdatedDecks = 0;
    var totalDeletedDecks = 0;
    var totalAddedCards = 0;
    var totalUpdatedCards = 0;
    var totalDeletedCards = 0;
    var totalMergedReviews = 0;
    var totalMergedPractice = 0;
    var totalUploadedMedia = 0;
    var totalDownloadedMedia = 0;
    var pulled = const WebDavSyncChanges._empty();
    var pushed = const WebDavSyncChanges._empty();
    var localCommitted = false;
    var mayHaveOrphanMedia = false;

    Future<void> uploadMedia(List<String> ids) async {
      const concurrency = 4;
      for (var i = 0; i < ids.length; i += concurrency) {
        final chunk = ids.sublist(i, math.min(i + concurrency, ids.length));
        await Future.wait([
          for (final id in chunk)
            () async {
              // 直读 SQLite 媒体表，避免批量同步上传冲刷 UI 24MB 媒体 LRU 缓存。
              final media = await store.mediaFile(id);
              if (media != null) {
                await client.putRelative([..._mediaDir, id], media.bytes);
                totalUploadedMedia++;
              }
            }(),
        ]);
      }
    }

    try {
      var uploadedState = false;
      for (var attempt = 0; attempt < _maxConflictRetries; attempt++) {
        if (store.isDisposed) {
          return const WebDavSyncReport(
            addedDecks: 0,
            updatedDecks: 0,
            deletedDecks: 0,
            addedCards: 0,
            updatedCards: 0,
            deletedCards: 0,
            mergedReviews: 0,
            mergedPractice: 0,
            uploadedMedia: 0,
            downloadedMedia: 0,
          );
        }
        // 首轮复用已验证的远端快照，遇到并发更新再重新拉取。
        final remoteBundle = attempt == 0
            ? initialRemote
            : await _fetchRemoteBundle(
                client,
                selfSlotFile,
                store.preferences.dayStartHour,
                syncNow,
              );

        final remoteMediaFiles = await client.listRelativeNames(_mediaDir);
        final downloaded = <String, Uint8List>{};
        late SyncSnapshot freshLocal;
        late SyncSnapshot merged;
        late WebDavSyncReport stepReport;
        late List<String> mediaToFetch;
        late List<String> mediaToUpload;
        var wroteLocalStep = false;
        var stepDownloadedMediaIds = const <String>[];
        Future<void> applyLocalStep() => store.db.transaction(() async {
          freshLocal = await readLocalSnapshot(store);
          final detailed = await _mergeAsync(
            freshLocal,
            remoteBundle.combined,
            dayStartHour: store.preferences.dayStartHour,
            now: syncNow,
          );
          merged = detailed.merged;
          stepReport = detailed.report;
          final media = _planMedia(
            freshLocal,
            remoteBundle.combined,
            detailed.referencedMediaIds,
            await _templateMediaIds(store),
            remoteMediaFiles,
          );
          mediaToUpload = media.uploads;
          mediaToFetch = [
            for (final id in media.downloads.keys)
              if (!downloaded.containsKey(id)) id,
          ];
          if (mediaToFetch.isNotEmpty) return;

          final mediaToPersist = media.downloads;
          // 逐表计算 Diff，仅写入真正发生增删改的记录。
          final removedDecks = [
            for (final id in freshLocal.decks.keys)
              if (!merged.decks.containsKey(id)) id,
          ];
          final upsertDecks = [
            for (final d in merged.decks.values)
              if (freshLocal.decks[d.id] == null ||
                  !_sameDeckData(freshLocal.decks[d.id]!, d))
                d,
          ];

          final removedCards = [
            for (final id in freshLocal.cards.keys)
              if (!merged.cards.containsKey(id)) id,
          ];
          final insertCards = <StudyCard>[];
          final updateCardsWithSource = <StudyCard>[];
          final updateCardsMeta = <StudyCard>[];
          for (final c in merged.cards.values) {
            final prev = freshLocal.cards[c.id];
            if (prev == null) {
              insertCards.add(c);
            } else if (!_sameStudyCard(prev, c)) {
              if (prev.source != c.source || prev.mnemonic != c.mnemonic) {
                updateCardsWithSource.add(c);
              } else {
                updateCardsMeta.add(c);
              }
            }
          }

          final removedCardDecks = <(String, String)>[];
          final addedCardDecks = <(String, String)>[];
          for (final entry in freshLocal.cardDecks.entries) {
            final nextSet = merged.cardDecks[entry.key];
            for (final deckId in entry.value) {
              if (nextSet == null || !nextSet.contains(deckId)) {
                removedCardDecks.add((entry.key, deckId));
              }
            }
          }
          for (final entry in merged.cardDecks.entries) {
            final prevSet = freshLocal.cardDecks[entry.key];
            for (final deckId in entry.value) {
              if (prevSet == null || !prevSet.contains(deckId)) {
                addedCardDecks.add((entry.key, deckId));
              }
            }
          }

          final removedReviews = [
            for (final id in freshLocal.reviews.keys)
              if (!merged.reviews.containsKey(id)) id,
          ];
          final upsertReviews = [
            for (final entry in merged.reviews.entries)
              if (freshLocal.reviews[entry.key] == null ||
                  !_sameMapRow(freshLocal.reviews[entry.key]!, entry.value))
                entry.value,
          ];

          final removedPractice = [
            for (final id in freshLocal.practiceActivity.keys)
              if (!merged.practiceActivity.containsKey(id)) id,
          ];
          final upsertPractice = [
            for (final entry in merged.practiceActivity.entries)
              if (freshLocal.practiceActivity[entry.key] == null ||
                  !_sameMapRow(
                    freshLocal.practiceActivity[entry.key]!,
                    entry.value,
                  ))
                entry.value,
          ];

          final upsertTombstones = <(String, String, int)>[];
          for (final entry in merged.tombstones.entries) {
            if (freshLocal.tombstones[entry.key] != entry.value) {
              final sep = entry.key.indexOf(':');
              if (sep > 0) {
                upsertTombstones.add((
                  entry.key.substring(0, sep),
                  entry.key.substring(sep + 1),
                  entry.value,
                ));
              }
            }
          }

          final hasTableDiff =
              removedDecks.isNotEmpty ||
              upsertDecks.isNotEmpty ||
              removedCards.isNotEmpty ||
              insertCards.isNotEmpty ||
              updateCardsWithSource.isNotEmpty ||
              updateCardsMeta.isNotEmpty ||
              removedCardDecks.isNotEmpty ||
              addedCardDecks.isNotEmpty ||
              removedReviews.isNotEmpty ||
              upsertReviews.isNotEmpty ||
              removedPractice.isNotEmpty ||
              upsertPractice.isNotEmpty ||
              upsertTombstones.isNotEmpty ||
              mediaToPersist.isNotEmpty;

          if (hasTableDiff) {
            wroteLocalStep = true;
            if (removedCards.isNotEmpty || updateCardsWithSource.isNotEmpty) {
              mayHaveOrphanMedia = true;
            }
            await store.db.batch((batch) {
              if (removedDecks.isNotEmpty) {
                batch.customStatement(
                  'DELETE FROM decks WHERE id IN (SELECT value FROM json_each(?))',
                  [jsonEncode(removedDecks)],
                );
              }
              for (final d in upsertDecks) {
                batch.customStatement(
                  'INSERT OR REPLACE INTO decks VALUES (?,?)',
                  [d.id, jsonEncode(d.toJson())],
                );
              }

              if (removedCards.isNotEmpty) {
                batch.customStatement(
                  'DELETE FROM cards WHERE id IN (SELECT value FROM json_each(?))',
                  [jsonEncode(removedCards)],
                );
              }
              for (final c in insertCards) {
                batch.customStatement(
                  'INSERT INTO cards VALUES (?,?,?,?,?,?,?,?,?,?,?)',
                  [
                    c.id,
                    c.deckId,
                    c.source,
                    cardSearchText(c),
                    c.chapter,
                    jsonEncode(c.tags),
                    c.plan,
                    c.dueAt?.millisecondsSinceEpoch,
                    (c.enrolledAt ?? c.createdAt).millisecondsSinceEpoch,
                    c.firstLearned?.millisecondsSinceEpoch,
                    jsonEncode(c.toJson()),
                  ],
                );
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
              for (final c in updateCardsWithSource) {
                batch.customStatement(
                  'UPDATE cards SET deck_id=?,source=?,search_text=?,chapter=?,tags=?,plan=?,due_at=?,enrolled_at=?,first_learned=?,payload=? WHERE id=?',
                  [
                    c.deckId,
                    c.source,
                    cardSearchText(c),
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
                batch.customStatement(
                  'DELETE FROM card_links WHERE source_card_id=?',
                  [c.id],
                );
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
              for (final c in updateCardsMeta) {
                batch.customStatement(
                  'UPDATE cards SET deck_id=?,chapter=?,tags=?,plan=?,due_at=?,enrolled_at=?,first_learned=?,payload=? WHERE id=?',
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
              }

              for (final (cardId, deckId) in removedCardDecks) {
                batch.customStatement(
                  'DELETE FROM card_decks WHERE card_id=? AND deck_id=?',
                  [cardId, deckId],
                );
              }
              for (final (cardId, deckId) in addedCardDecks) {
                batch.customStatement(
                  'INSERT OR IGNORE INTO card_decks VALUES (?,?)',
                  [cardId, deckId],
                );
              }

              if (removedReviews.isNotEmpty) {
                batch.customStatement(
                  'DELETE FROM reviews WHERE id IN (SELECT value FROM json_each(?))',
                  [jsonEncode(removedReviews)],
                );
              }
              for (final r in upsertReviews) {
                batch.customStatement(
                  'INSERT OR REPLACE INTO reviews(id,card_id,deck_id,reviewed_at,grade,kind,elapsed_ms,payload) VALUES (?,?,?,?,?,?,?,?)',
                  [
                    r['id'],
                    r['card_id'],
                    r['deck_id'],
                    r['reviewed_at'],
                    r['grade'],
                    r['kind'],
                    r['elapsed_ms'],
                    r['payload'],
                  ],
                );
              }

              if (removedPractice.isNotEmpty) {
                batch.customStatement(
                  'DELETE FROM practice_activity WHERE id IN (SELECT value FROM json_each(?))',
                  [jsonEncode(removedPractice)],
                );
              }
              for (final p in upsertPractice) {
                batch.customStatement(
                  'INSERT OR REPLACE INTO practice_activity(id,studied_at,elapsed_ms,card_id,grade) VALUES (?,?,?,?,?)',
                  [
                    p['id'],
                    p['studied_at'],
                    p['elapsed_ms'],
                    p['card_id'],
                    p['grade'],
                  ],
                );
              }

              for (final (entityType, entityId, deletedAt)
                  in upsertTombstones) {
                batch.customStatement(
                  'INSERT OR REPLACE INTO deleted_entities(entity_type,entity_id,deleted_at) VALUES (?,?,?)',
                  [entityType, entityId, deletedAt],
                );
              }

              for (final m in mediaToPersist.entries) {
                batch.customStatement(
                  'INSERT OR REPLACE INTO media(id,name,bytes) VALUES (?,?,?)',
                  [m.key, m.value, downloaded[m.key]!],
                );
              }
            });
          }

          if (mediaToPersist.isNotEmpty) {
            stepDownloadedMediaIds = mediaToPersist.keys.toList();
            totalDownloadedMedia += mediaToPersist.length;
          }

          if (stepReport.hasChanges) {
            wroteLocalStep = true;
            await store.clearSetting('undo');
          }
          if (hasTableDiff || detailed.remoteTodayReviewedCardIds.isNotEmpty) {
            await _pruneSessionInTx(
              store,
              merged,
              detailed.remoteTodayReviewedCardIds,
              syncNow,
            );
          }
        });

        // 事务外下载并校验媒体，回来后按最新的卡片和模板引用重新计算。
        await applyLocalStep();
        while (mediaToFetch.isNotEmpty) {
          const concurrency = 4;
          for (var i = 0; i < mediaToFetch.length; i += concurrency) {
            final chunk = mediaToFetch.sublist(
              i,
              math.min(i + concurrency, mediaToFetch.length),
            );
            await Future.wait([
              for (final id in chunk)
                () async {
                  final bytes = await client.getRelative([..._mediaDir, id]);
                  if (bytes == null) {
                    throw const WebDavException('远端媒体文件已不存在，请刷新后重试');
                  }
                  downloaded[id] = bytes;
                }(),
            ]);
          }
          await applyLocalStep();
        }

        if (stepDownloadedMediaIds.isNotEmpty) {
          store.invalidateMediaCache(stepDownloadedMediaIds);
        }
        if (wroteLocalStep) {
          localCommitted = true;
          if (!store.isDisposed) store.changed();
        }
        pulled = pulled._plus(
          _snapshotChanges(
            freshLocal,
            merged,
            media: stepDownloadedMediaIds.length,
          ),
        );
        totalAddedDecks += stepReport.addedDecks;
        totalUpdatedDecks += stepReport.updatedDecks;
        totalDeletedDecks += stepReport.deletedDecks;
        totalAddedCards += stepReport.addedCards;
        totalUpdatedCards += stepReport.updatedCards;
        totalDeletedCards += stepReport.deletedCards;
        totalMergedReviews += stepReport.mergedReviews;
        totalMergedPractice += stepReport.mergedPractice;

        await uploadMedia(mediaToUpload);

        // 媒体校验和上传完成后，发布本机独占槽并条件写入聚合状态。
        final encoded = await _encodeSnapshotAsync(merged);
        await client.putRelative(
          selfSlotPath,
          encoded,
          contentType: 'application/gzip',
        );

        String? putEtag;
        try {
          putEtag = await client.putRelative(
            _statePath,
            encoded,
            contentType: 'application/gzip',
            ifMatch: remoteBundle.stateExists ? remoteBundle.stateEtag : null,
            ifNoneMatchAny: !remoteBundle.stateExists,
          );
        } on WebDavConflictException {
          if (attempt + 1 < _maxConflictRetries) continue;
          throw const WebDavException('检测到其他设备正在同时同步，已达最大重试次数，请稍后重试');
        }

        // 若服务器不支持 ETag / If-Match 校验，执行写后并发核对：
        // 仅当本次 PUT 真正附带了强条件头（存在旧状态且带 If-Match，或首次创建带 If-None-Match:* 且返回 ETag）
        // 才跳过写后复核，避免无 If-Match 覆写时仅因响应带 ETag 就漏检并发冲突。
        final usedStrongConditionalPut = remoteBundle.stateExists
            ? remoteBundle.stateEtag != null
            : putEtag != null;
        if (!usedStrongConditionalPut && attempt + 1 < _maxConflictRetries) {
          final currentState = await client.getRelative(_statePath);
          final stateChanged =
              currentState == null ||
              _bytesSignature(currentState) != _bytesSignature(encoded);
          var peersChanged = false;
          if (!stateChanged) {
            final latestPeers =
                (await client.listRelativeNames(_devicesDir))
                    .where(
                      (name) =>
                          name != selfSlotFile && name.endsWith('.json.gz'),
                    )
                    .toList()
                  ..sort();
            if (latestPeers.length != remoteBundle.peerDigests.length) {
              peersChanged = true;
            } else {
              for (final fileName in latestPeers) {
                final expectedDigest = remoteBundle.peerDigests[fileName];
                if (expectedDigest == null) {
                  peersChanged = true;
                  break;
                }
                final bytes = await client.getRelative([
                  ..._devicesDir,
                  fileName,
                ]);
                if (bytes == null || _bytesSignature(bytes) != expectedDigest) {
                  peersChanged = true;
                  break;
                }
              }
            }
          }
          if (stateChanged || peersChanged) {
            continue;
          }
        }

        pushed = _snapshotChanges(
          remoteBundle.combined,
          merged,
          media: totalUploadedMedia,
        );
        uploadedState = true;
        break;
      }

      if (!uploadedState) {
        throw const WebDavException('检测到其他设备正在同时同步，请稍后重试');
      }

      // 仅当全部远端上传均已确认成功后，才写入最近同步时间。
      if (!store.isDisposed) {
        await store.setSetting(
          AppStore.webDavLastSyncSetting,
          syncNow.toIso8601String(),
        );
      }
    } finally {
      if (localCommitted && !store.isDisposed) {
        if (mayHaveOrphanMedia) {
          await store.pruneOrphanMedia();
        }
        store.changed();
      }
    }

    return WebDavSyncReport(
      addedDecks: totalAddedDecks,
      updatedDecks: totalUpdatedDecks,
      deletedDecks: totalDeletedDecks,
      addedCards: totalAddedCards,
      updatedCards: totalUpdatedCards,
      deletedCards: totalDeletedCards,
      mergedReviews: totalMergedReviews,
      mergedPractice: totalMergedPractice,
      uploadedMedia: totalUploadedMedia,
      downloadedMedia: totalDownloadedMedia,
      pulled: pulled,
      pushed: pushed,
    );
  }

  static final _autoSyncStatus = Expando<ValueNotifier<bool>>();
  static final _autoSyncs =
      Expando<Map<_SyncTarget, Future<WebDavSyncReport>>>();

  static ValueNotifier<bool> _syncStatus(AppStore store) =>
      _autoSyncStatus[store] ??= ValueNotifier(false);

  /// 当前资料库是否正在进行 WebDAV 自动或快捷同步。
  static ValueListenable<bool> syncingFor(AppStore store) => _syncStatus(store);

  /// 读取当前已保存的完整 WebDAV 配置（自动装配密钥库里的密码与 E2EE 口令）。
  static Future<WebDavConfig?> loadSavedConfig(AppStore store) async {
    final raw = await store.setting(AppStore.webDavSetting);
    if (raw == null || raw.isEmpty) return null;
    final base = WebDavConfig.fromJson(decodeObject(raw));
    if (base.address.trim().isEmpty) return null;
    final password = await store.readWebDavPassword() ?? base.password;
    final e2eePassphrase = base.e2eeEnabled
        ? (await store.readWebDavE2eePassphrase() ?? base.e2eePassphrase)
        : '';
    return base.copyWith(password: password, e2eePassphrase: e2eePassphrase);
  }

  /// 执行自动静默同步或首页一键同步：
  /// - `trigger == 'launch'` 时仅在开启「启动自动同步」时运行；
  /// - `trigger == 'study'` 时仅在开启「学完自动同步」时运行；
  /// - `trigger == 'manual'` 时立即执行并返回报告（异常时向上抛出给提示条）。
  static Future<WebDavSyncReport?> tryAutoSync(
    AppStore store, {
    required String trigger,
  }) async {
    try {
      if (store.isDisposed) return null;
      final config = await loadSavedConfig(store);
      if (store.isDisposed || config == null) return null;
      if (trigger == 'launch' && !config.autoSyncOnLaunch) return null;
      if (trigger == 'study' && !config.autoSyncAfterStudy) return null;
      final target = _syncTarget(config);
      final runningByTarget = _autoSyncs[store] ??= {};
      final existing = runningByTarget[target];
      if (existing != null) return await existing;
      final status = _syncStatus(store);
      final client = WebDavClient(config);
      status.value = true;
      final running = sync(store, client, trigger: trigger)
          .then((report) async {
            if (!store.isDisposed) await StudyReminders.sync();
            return report;
          })
          .whenComplete(() {
            client.close();
            runningByTarget.remove(target);
            if (!store.isDisposed && runningByTarget.isEmpty) {
              status.value = false;
            }
          });
      runningByTarget[target] = running;
      return await running;
    } on Object catch (error, stack) {
      final safeError = WebDavException(safeErrorSummary(error));
      DiagnosticLog.instance.error('WebDAV 自动同步($trigger)', safeError, stack);
      if (trigger == 'manual') throw safeError;
      return null;
    }
  }
}
