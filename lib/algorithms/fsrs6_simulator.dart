import 'dart:math' as math;
import 'dart:typed_data';

import 'fsrs6.dart';

/// 模拟器输入的单张现有卡片记忆快照。
class SimCardSeed {
  const SimCardSeed({this.stability, this.difficulty, this.dueDayOffset = 0});

  /// 为空表示尚未学习的新卡。
  final double? stability;
  final double? difficulty;

  /// 距离今天的天数偏移（<= 0 表示今天或已逾期）。
  final int dueDayOffset;
}

class SimulationConfig {
  const SimulationConfig({
    this.params = kFsrs6DefaultParams,
    this.targetRetention = 0.9,
    this.maxInterval = 36500,
    this.dailyNewLimit = 20,
    this.dailyReviewLimit = 200,
    this.days = 180,
    this.avgSecondsPerReview = 8.0,
    this.newCardPool = 2000,
    this.existingCards = const [],
    this.seed = 42,
  });

  final List<double> params;
  final double targetRetention;
  final int maxInterval;
  final int dailyNewLimit;
  final int dailyReviewLimit;
  final int days;
  final double avgSecondsPerReview;
  final int newCardPool;
  final List<SimCardSeed> existingCards;
  final int seed;

  SimulationConfig copyWith({
    List<double>? params,
    double? targetRetention,
    int? maxInterval,
    int? dailyNewLimit,
    int? dailyReviewLimit,
    int? days,
    double? avgSecondsPerReview,
    int? newCardPool,
    List<SimCardSeed>? existingCards,
    int? seed,
  }) => SimulationConfig(
    params: params ?? this.params,
    targetRetention: targetRetention ?? this.targetRetention,
    maxInterval: maxInterval ?? this.maxInterval,
    dailyNewLimit: dailyNewLimit ?? this.dailyNewLimit,
    dailyReviewLimit: dailyReviewLimit ?? this.dailyReviewLimit,
    days: days ?? this.days,
    avgSecondsPerReview: avgSecondsPerReview ?? this.avgSecondsPerReview,
    newCardPool: newCardPool ?? this.newCardPool,
    existingCards: existingCards ?? this.existingCards,
    seed: seed ?? this.seed,
  );
}

class SimulationDayPoint {
  const SimulationDayPoint({
    required this.day,
    required this.newCount,
    required this.reviewCount,
    required this.lapses,
    required this.estimatedMinutes,
    required this.memorized,
  });

  final int day;
  final int newCount;
  final int reviewCount;
  final int lapses;
  final double estimatedMinutes;
  final double memorized;

  int get totalLoad => newCount + reviewCount;
}

class SimulationResult {
  const SimulationResult({
    required this.daily,
    required this.avgDailyReviews,
    required this.peakDailyReviews,
    required this.avgDailyMinutes,
    required this.totalReviews,
    required this.finalMemorized,
  });

  final List<SimulationDayPoint> daily;
  final double avgDailyReviews;
  final int peakDailyReviews;
  final double avgDailyMinutes;
  final int totalReviews;
  final double finalMemorized;
}

class CmrrCandidate {
  const CmrrCandidate({
    required this.retention,
    required this.avgDailyReviews,
    required this.avgDailyMinutes,
    required this.finalMemorized,
    required this.minutesPerMemorized,
  });

  final double retention;
  final double avgDailyReviews;
  final double avgDailyMinutes;
  final double finalMemorized;
  final double minutesPerMemorized;
}

class CmrrResult {
  const CmrrResult({
    required this.recommendedRetention,
    required this.candidates,
  });

  final double recommendedRetention;
  final List<CmrrCandidate> candidates;
}

double _finiteClamp(double value, double min, double max, double fallback) {
  if (!value.isFinite) {
    if (value == double.infinity) return max;
    if (value == double.negativeInfinity) return min;
    return fallback;
  }
  if (value < min) return min;
  if (value > max) return max;
  return value;
}

/// 纯 Dart FSRS-6 长期负载确定性蒙特卡洛模拟器（可直接交由 [compute] 后台运行）。
/// 采用 SoA 扁平数组 + 按到期日分桶队列（Day-Bucket Queue），消除逐日全池扫描与排序开销。
SimulationResult simulateFsrs6(
  SimulationConfig config, {
  bool trackDailyMemorized = true,
}) {
  final days = config.days.clamp(7, 730);
  final safeParams = Fsrs6.acceptsParams(config.params)
      ? config.params
      : kFsrs6DefaultParams;
  final targetRetention = _finiteClamp(
    config.targetRetention,
    Fsrs6.minTargetRetention,
    Fsrs6.maxTargetRetention,
    Fsrs6.targetRetention,
  );
  final maxInterval = config.maxInterval.clamp(
    Fsrs6.minMaxInterval,
    Fsrs6.defaultMaxInterval,
  );
  final model = Fsrs6(safeParams, targetRetention, maxInterval).prepare();
  final rng = math.Random(config.seed);

  final dailyNewLimit = config.dailyNewLimit.clamp(0, 500);
  final dailyReviewLimit = config.dailyReviewLimit.clamp(0, 5000);
  var remainingNew = config.newCardPool.clamp(0, 50000);

  // 预估模拟期内的最大活动卡数，一次性分配扁平 typed arrays，避免循环期堆分配。
  var seedActiveCount = 0;
  for (final seed in config.existingCards) {
    final s = seed.stability;
    final d = seed.difficulty;
    if (s != null && d != null && s.isFinite && d.isFinite && s > 0) {
      seedActiveCount++;
    } else {
      remainingNew++;
    }
  }
  final maxNewToLearn = math.min(remainingNew, days * dailyNewLimit);
  final capacity = math.max(1, seedActiveCount + maxNewToLearn);

  final stabilities = Float64List(capacity);
  final difficulties = Float64List(capacity);
  final lastDays = Int32List(capacity);
  final dueDays = Int32List(capacity);
  // 每日到期桶：侵入式单向链表（head/tail），零 List 分配
  final bucketHead = Int32List(days)..fillRange(0, days, -1);
  final bucketTail = Int32List(days)..fillRange(0, days, -1);
  final nextInBucket = Int32List(capacity)..fillRange(0, capacity, -1);

  void enqueueBucket(int dayIdx, int cardIdx) {
    nextInBucket[cardIdx] = -1;
    final tail = bucketTail[dayIdx];
    if (tail == -1) {
      bucketHead[dayIdx] = cardIdx;
      bucketTail[dayIdx] = cardIdx;
    } else {
      nextInBucket[tail] = cardIdx;
      bucketTail[dayIdx] = cardIdx;
    }
  }

  // 逾期积压循环队列（按 dueDay 单调非降有序）
  final backlogCap = capacity + 1;
  final backlog = Int32List(backlogCap);
  var backlogHead = 0;
  var backlogTail = 0;
  final initialOverdue = <int>[];

  var activeCount = 0;
  for (final seed in config.existingCards) {
    final s = seed.stability;
    final d = seed.difficulty;
    if (s != null && d != null && s.isFinite && d.isFinite && s > 0) {
      final safeS = _finiteClamp(
        s,
        Fsrs6.minStability,
        Fsrs6.maxStability,
        Fsrs6.minStability,
      );
      final safeD = _finiteClamp(d, 1.0, 10.0, 5.0);
      // 钳制到期日偏移，防止极端输入在 Int32List 中发生 32 位整数溢出。
      final due = seed.dueDayOffset.clamp(-36500, 36500);
      final estInterval = math.max(
        1,
        math.min(Fsrs6.defaultMaxInterval, safeS.round()),
      );
      final idx = activeCount++;
      stabilities[idx] = safeS;
      difficulties[idx] = safeD;
      lastDays[idx] = due - estInterval;
      dueDays[idx] = due;
      if (due < 0) {
        initialOverdue.add(idx);
      } else if (due < days) {
        enqueueBucket(due, idx);
      }
    }
  }
  if (initialOverdue.length > 1) {
    initialOverdue.sort((a, b) => dueDays[a].compareTo(dueDays[b]));
  }
  for (var i = 0; i < initialOverdue.length; i++) {
    backlog[backlogTail] = initialOverdue[i];
    backlogTail = (backlogTail + 1) % backlogCap;
  }

  // 预提取模型热路径常量，内联计算避免每次复习构造 MemoryState
  final p = model.params;
  final decay = model.decay;
  final factor = model.factor;
  final defaultIntervalScale = model.defaultIntervalScale;
  final expW8 = model.expW8;
  final initDiff4 = model.initDiff4;
  final lapseDivisor = model.lapseDivisor;
  final maxIntervalDouble = maxInterval.toDouble();
  final w6 = p[6], w7 = p[7], oneMinusW7 = 1.0 - p[7];
  final w9Neg = -p[9], w10 = p[10], w11 = p[11], w12Neg = -p[12];
  final w13 = p[13], w14 = p[14], w15 = p[15], w16 = p[16];
  final initS = Float64List.fromList([
    _finiteClamp(p[0], Fsrs6.minStability, Fsrs6.maxStability, 0.001),
    _finiteClamp(p[1], Fsrs6.minStability, Fsrs6.maxStability, 0.001),
    _finiteClamp(p[2], Fsrs6.minStability, Fsrs6.maxStability, 0.001),
    _finiteClamp(p[3], Fsrs6.minStability, Fsrs6.maxStability, 0.001),
  ]);
  final initD = Float64List.fromList([
    _finiteClamp(p[4], 1.0, 10.0, 5.0),
    _finiteClamp(p[4] + 1.0 - math.exp(p[5]), 1.0, 10.0, 5.0),
    _finiteClamp(p[4] + 1.0 - math.exp(p[5] * 2.0), 1.0, 10.0, 5.0),
    _finiteClamp(initDiff4, 1.0, 10.0, 5.0),
  ]);
  final initInterval = Int32List.fromList([
    for (var k = 0; k < 4; k++)
      _finiteClamp(
        initS[k] * defaultIntervalScale,
        1.0,
        maxIntervalDouble,
        1.0,
      ).round(),
  ]);

  final daily = <SimulationDayPoint>[];
  var totalReviews = 0;
  var peakReviews = 0;
  var totalMinutes = 0.0;
  final secPerReview = _finiteClamp(
    config.avgSecondsPerReview,
    2.0,
    120.0,
    8.0,
  );

  for (var day = 0; day < days; day++) {
    var reviewCount = 0;
    var lapses = 0;

    void reviewCard(int idx) {
      final s = stabilities[idx];
      final d = difficulties[idx];
      final elapsed = math.max(1, day - lastDays[idx]).toDouble();
      final r = _finiteClamp(
        math.pow(1.0 + factor * elapsed / s, decay).toDouble(),
        0.0,
        1.0,
        0.0,
      );
      final roll = rng.nextDouble();
      final int score;
      if (roll > r) {
        score = 1;
        lapses++;
      } else {
        final okRoll = rng.nextDouble();
        if (okRoll < 0.12) {
          score = 2;
        } else if (okRoll < 0.88) {
          score = 3;
        } else {
          score = 4;
        }
      }
      final change = -w6 * (score - 3) * (10.0 - d) / 9.0;
      final nextD = _finiteClamp(
        w7 * initDiff4 + oneMinusW7 * (d + change),
        1.0,
        10.0,
        d,
      );
      final forgotten = 1.0 - r;
      final double rawS;
      if (score == 1) {
        final lapse =
            w11 *
            math.pow(d, w12Neg).toDouble() *
            (math.pow(s + 1.0, w13).toDouble() - 1.0) *
            math.exp(w14 * forgotten);
        final cap = s / lapseDivisor;
        rawS = lapse < cap ? lapse : cap;
      } else {
        final hard = score == 2 ? w15 : 1.0;
        final easy = score == 4 ? w16 : 1.0;
        final gain =
            expW8 *
            (11.0 - d) *
            math.pow(s, w9Neg).toDouble() *
            (math.exp(w10 * forgotten) - 1.0) *
            hard *
            easy;
        rawS = s * (1.0 + gain);
      }
      final nextS = _finiteClamp(
        rawS,
        Fsrs6.minStability,
        Fsrs6.maxStability,
        s,
      );
      final nextInterval = _finiteClamp(
        nextS * defaultIntervalScale,
        1.0,
        maxIntervalDouble,
        1.0,
      ).round();
      stabilities[idx] = nextS;
      difficulties[idx] = nextD;
      lastDays[idx] = day;
      final nextDue = day + nextInterval;
      dueDays[idx] = nextDue;
      if (nextDue < days) {
        enqueueBucket(nextDue, idx);
      }
      reviewCount++;
    }

    // 1a. 先消费逾期积压队列（最老逾期优先）
    while (backlogHead != backlogTail && reviewCount < dailyReviewLimit) {
      final idx = backlog[backlogHead];
      backlogHead = (backlogHead + 1) % backlogCap;
      reviewCard(idx);
    }

    // 1b. 再消费当日到期桶；超出当日复习上限的卡片追加到积压队列尾部
    var cursor = bucketHead[day];
    bucketHead[day] = -1;
    bucketTail[day] = -1;
    while (cursor != -1) {
      final next = nextInBucket[cursor];
      nextInBucket[cursor] = -1;
      if (reviewCount < dailyReviewLimit) {
        reviewCard(cursor);
      } else {
        backlog[backlogTail] = cursor;
        backlogTail = (backlogTail + 1) % backlogCap;
      }
      cursor = next;
    }

    // 2. 学习当日新卡
    final newCount = math.min(dailyNewLimit, remainingNew);
    remainingNew -= newCount;
    for (var i = 0; i < newCount; i++) {
      final roll = rng.nextDouble();
      final scoreIdx = roll < 0.15
          ? 0
          : roll < 0.35
          ? 1
          : roll < 0.90
          ? 2
          : 3;
      if (scoreIdx == 0) lapses++;
      final idx = activeCount++;
      stabilities[idx] = initS[scoreIdx];
      difficulties[idx] = initD[scoreIdx];
      lastDays[idx] = day;
      final nextDue = day + initInterval[scoreIdx];
      dueDays[idx] = nextDue;
      if (nextDue < days) {
        enqueueBucket(nextDue, idx);
      }
    }

    // 遗忘的卡片当天多 1 次同日重学开销（约 0.8 倍正常用时）
    final effectiveOps = reviewCount + newCount + lapses * 0.8;
    final minutes = effectiveOps * secPerReview / 60.0;
    final load = reviewCount + newCount;
    totalReviews += load;
    totalMinutes += minutes;
    if (load > peakReviews) peakReviews = load;

    // 期末或（需要展示曲线时）每周一次汇总有效记忆量（∑ R(t, S)）
    var memorized = 0.0;
    if (day == days - 1 || (trackDailyMemorized && day % 7 == 0)) {
      for (var i = 0; i < activeCount; i++) {
        final elapsed = day - lastDays[i];
        if (elapsed <= 0) {
          memorized += 1.0;
        } else {
          memorized += _finiteClamp(
            math.pow(1.0 + factor * elapsed / stabilities[i], decay).toDouble(),
            0.0,
            1.0,
            0.0,
          );
        }
      }
    } else if (daily.isNotEmpty) {
      memorized = daily.last.memorized;
    }

    daily.add(
      SimulationDayPoint(
        day: day,
        newCount: newCount,
        reviewCount: reviewCount,
        lapses: lapses,
        estimatedMinutes: minutes,
        memorized: memorized,
      ),
    );
  }

  final finalMemorized = daily.isEmpty ? 0.0 : daily.last.memorized;
  return SimulationResult(
    daily: daily,
    avgDailyReviews: daily.isEmpty ? 0 : totalReviews / daily.length,
    peakDailyReviews: peakReviews,
    avgDailyMinutes: daily.isEmpty ? 0 : totalMinutes / daily.length,
    totalReviews: totalReviews,
    finalMemorized: finalMemorized,
  );
}

/// 计算最小复习成本的最优目标保留率（Compute Minimum Recommended Retention, CMRR）。
CmrrResult computeRecommendedRetention(SimulationConfig base) {
  const grid = <double>[
    0.72,
    0.75,
    0.78,
    0.80,
    0.82,
    0.85,
    0.88,
    0.90,
    0.92,
    0.95,
  ];
  final simDays = base.days.clamp(90, 365);
  final effectivePool = math.max(
    base.newCardPool,
    math.max(200, base.dailyNewLimit * simDays),
  );
  final candidates = <CmrrCandidate>[];
  CmrrCandidate? best;

  for (final r in grid) {
    final res = simulateFsrs6(
      base.copyWith(
        targetRetention: r,
        days: simDays,
        newCardPool: effectivePool,
        dailyNewLimit: math.max(10, base.dailyNewLimit),
      ),
      trackDailyMemorized: false,
    );
    final totalMin = res.avgDailyMinutes * simDays;
    final cost = res.finalMemorized <= 0.001
        ? double.infinity
        : totalMin / res.finalMemorized;
    final item = CmrrCandidate(
      retention: r,
      avgDailyReviews: res.avgDailyReviews,
      avgDailyMinutes: res.avgDailyMinutes,
      finalMemorized: res.finalMemorized,
      minutesPerMemorized: cost,
    );
    candidates.add(item);
    if (best == null || item.minutesPerMemorized < best.minutesPerMemorized) {
      best = item;
    }
  }

  return CmrrResult(
    recommendedRetention: best?.retention ?? 0.85,
    candidates: candidates,
  );
}
