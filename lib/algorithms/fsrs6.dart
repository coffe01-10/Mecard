// FSRS-6 memory model adapted from Open Spaced Repetition's py-fsrs v6.3.0.
// Source and MIT terms: third_party/py-fsrs/NOTICE.md and LICENSE.
import 'dart:convert';
import 'dart:math' as math;

import '../domain/recall_grade.dart';

/// Version of the persisted memory state and deck parameters.
const fsrs6Version = 62;

const kFsrs6DefaultParams = [
  0.212,
  1.2931,
  2.3065,
  8.2956,
  6.4133,
  0.8334,
  3.0194,
  0.001,
  1.8722,
  0.1666,
  0.796,
  1.4835,
  0.0614,
  0.2629,
  1.6483,
  0.6014,
  1.8729,
  0.5425,
  0.0912,
  0.0658,
  0.1542,
];

class MemoryState {
  const MemoryState({required this.difficulty, required this.stability});

  final double difficulty;
  final double stability;

  Map<String, dynamic> toJson() => {
    'difficulty': _clampFinite(difficulty, 1.0, 10.0, 5.0),
    'stability': _clampFinite(
      stability,
      Fsrs6.minStability,
      Fsrs6.maxStability,
      Fsrs6.minStability,
    ),
    'version': fsrs6Version,
  };

  String toJsonString() => jsonEncode(toJson());

  /// Earlier state formats use different meanings for stability.
  static MemoryState? read(String? json, {bool forPrediction = false}) {
    if (json == null) return null;
    final Object? data;
    try {
      data = jsonDecode(json);
    } on FormatException {
      return null;
    }
    if (data is! Map || data['version'] != fsrs6Version) return null;
    if (forPrediction && data['awaitingReview'] == true) return null;
    final difficulty = data['difficulty'];
    final stability = data['stability'];
    if (difficulty is! num ||
        !(difficulty >= 1 && difficulty <= 10) ||
        stability is! num ||
        !stability.isFinite ||
        stability <= 0) {
      return null;
    }
    return MemoryState(
      difficulty: _clampFinite(difficulty.toDouble(), 1.0, 10.0, 5.0),
      stability: _clampFinite(
        stability.toDouble(),
        Fsrs6.minStability,
        Fsrs6.maxStability,
        Fsrs6.minStability,
      ),
    );
  }
}

/// 将任意浮点值安全裁剪到闭区间 `[min, max]`，避免 `NaN` 穿透 `clamp` 或溢出 `Infinity`。
double _clampFinite(double value, double min, double max, double fallback) {
  if (!value.isFinite) {
    if (value == double.infinity) return max;
    if (value == double.negativeInfinity) return min;
    return fallback;
  }
  if (value < min) return min;
  if (value > max) return max;
  return value;
}

/// Card memory updates from py-fsrs. mecard owns the learning queue.
class Fsrs6 {
  const Fsrs6([
    this.params = kFsrs6DefaultParams,
    this.desiredRetention = targetRetention,
    this.maxInterval = defaultMaxInterval,
  ]);

  static const minStability = 0.001;
  static const maxStability = 365000.0;
  static const _minStability = minStability;
  static const targetRetention = 0.85;
  static const minTargetRetention = 0.70;
  static const maxTargetRetention = 0.97;
  static const minMaxInterval = 1;
  static const defaultMaxInterval = 36500;
  static const paramCount = 21;
  final List<double> params;
  final double desiredRetention;
  final int maxInterval;

  static List<double> get minParams => _minParams;
  static List<double> get maxParams => _maxParams;

  static bool acceptsRetention(double value) =>
      value.isFinite &&
      value >= minTargetRetention &&
      value <= maxTargetRetention;

  static const _minParams = [
    .001,
    .001,
    .001,
    .001,
    1.0,
    .001,
    .001,
    .001,
    0.0,
    0.0,
    .001,
    .001,
    .001,
    .001,
    0.0,
    0.0,
    1.0,
    0.0,
    0.0,
    0.0,
    .1,
  ];
  static const _maxParams = [
    100.0,
    100.0,
    100.0,
    100.0,
    10.0,
    4.0,
    4.0,
    .75,
    4.5,
    .8,
    3.5,
    5.0,
    .25,
    .9,
    4.0,
    1.0,
    6.0,
    2.0,
    2.0,
    .8,
    .8,
  ];

  static bool acceptsParams(List<double> weights) {
    if (weights.length != paramCount) return false;
    for (var i = 0; i < paramCount; i++) {
      final w = weights[i];
      if (!(w >= _minParams[i] && w <= _maxParams[i])) return false;
    }
    return true;
  }

  /// 预计算参数相关的超越函数不变量，供统计曲线与批量重放复用，数值与 [Fsrs6] 严格等价。
  Fsrs6Prepared prepare() =>
      Fsrs6Prepared(params, desiredRetention, maxInterval);

  double get _decay => -params[20];
  double get _factor => math.pow(0.9, 1 / _decay).toDouble() - 1;

  double forgettingCurve(double days, double stability) {
    if (!(days > 0)) return 1;
    final safeS = _clampFinite(
      stability,
      _minStability,
      maxStability,
      _minStability,
    );
    if (days == double.infinity) return 0;
    return _clampFinite(
      math.pow(1 + _factor * days / safeS, _decay).toDouble(),
      0.0,
      1.0,
      0.0,
    );
  }

  int nextInterval(
    double stability, {
    double? targetRetention,
    int? maxInterval,
  }) {
    final retention = _clampFinite(
      targetRetention ?? desiredRetention,
      minTargetRetention,
      maxTargetRetention,
      Fsrs6.targetRetention,
    );
    final upper = (maxInterval ?? this.maxInterval)
        .clamp(minMaxInterval, defaultMaxInterval)
        .toDouble();
    final safeS = _clampFinite(
      stability,
      _minStability,
      maxStability,
      _minStability,
    );
    final interval = safeS / _factor * (math.pow(retention, 1 / _decay) - 1);
    return _clampFinite(interval, 1.0, upper, 1.0).round();
  }

  /// 同等记忆稳定性下，目标保留率 [retention] 相对默认 85% 的间隔缩放倍数。
  double intervalScaleFor(double retention) {
    final clamped = _clampFinite(
      retention,
      minTargetRetention,
      maxTargetRetention,
      targetRetention,
    );
    final base = math.pow(targetRetention, 1 / _decay) - 1;
    final target = math.pow(clamped, 1 / _decay) - 1;
    if (base == 0 || !base.isFinite || !target.isFinite) return 1.0;
    return target / base;
  }

  double _initialDifficulty(int score) =>
      params[4] + 1 - math.exp(params[5] * (score - 1));

  MemoryState review(MemoryState? previous, RecallGrade grade, double days) {
    final score = grade.score;
    if (previous == null) {
      return MemoryState(
        stability: _clampFinite(
          params[score - 1],
          _minStability,
          maxStability,
          _minStability,
        ),
        difficulty: _clampFinite(_initialDifficulty(score), 1.0, 10.0, 5.0),
      );
    }
    final difficulty = _clampFinite(previous.difficulty, 1.0, 10.0, 5.0);
    final prevStability = _clampFinite(
      previous.stability,
      _minStability,
      maxStability,
      _minStability,
    );
    // A positive infinite delay is the limit of the long-term curve (R = 0).
    final wholeDays = days > 0 ? days.floorToDouble() : 0.0;
    final change = -params[6] * (score - 3) * (10 - difficulty) / 9;
    final nextDifficulty =
        params[7] * _initialDifficulty(RecallGrade.familiar.score) +
        (1 - params[7]) * (difficulty + change);
    final safePrevious = MemoryState(
      difficulty: difficulty,
      stability: prevStability,
    );
    final nextStability = wholeDays == 0
        ? _shortTermStability(prevStability, grade)
        : _longTermStability(safePrevious, grade, wholeDays);
    return MemoryState(
      difficulty: _clampFinite(nextDifficulty, 1.0, 10.0, difficulty),
      stability: _clampFinite(
        nextStability,
        _minStability,
        maxStability,
        prevStability,
      ),
    );
  }

  double _shortTermStability(double stability, RecallGrade grade) {
    final multiplier =
        math.exp(params[17] * (grade.score - 3 + params[18])) *
        math.pow(stability, -params[19]);
    return stability *
        (grade == RecallGrade.know || grade == RecallGrade.familiar
            ? math.max(1.0, multiplier)
            : multiplier);
  }

  double _longTermStability(
    MemoryState previous,
    RecallGrade grade,
    double days,
  ) {
    final difficulty = previous.difficulty;
    final stability = previous.stability;
    final forgotten = 1 - forgettingCurve(days, stability);
    if (grade == RecallGrade.forgot) {
      final lapse =
          params[11] *
          math.pow(difficulty, -params[12]) *
          (math.pow(stability + 1, params[13]) - 1) *
          math.exp(params[14] * forgotten);
      return math.min(lapse, stability / math.exp(params[17] * params[18]));
    }
    final hard = grade == RecallGrade.vague ? params[15] : 1.0;
    final easy = grade == RecallGrade.familiar ? params[16] : 1.0;
    final gain =
        math.exp(params[8]) *
        (11 - difficulty) *
        math.pow(stability, -params[9]) *
        (math.exp(params[10] * forgotten) - 1) *
        hard *
        easy;
    return stability * (1 + gain);
  }
}

/// 持有预计算超越函数常量的 FSRS-6 热路径执行器，避免在大规模统计/拟合中重复执行 `math.pow`/`math.exp`。
class Fsrs6Prepared {
  factory Fsrs6Prepared(
    List<double> params, [
    double desiredRetention = Fsrs6.targetRetention,
    int maxInterval = Fsrs6.defaultMaxInterval,
  ]) {
    final safeParams = Fsrs6.acceptsParams(params)
        ? params
        : kFsrs6DefaultParams;
    return Fsrs6Prepared._(safeParams, desiredRetention, maxInterval);
  }

  Fsrs6Prepared._(
    this.params, [
    double desiredRetention = Fsrs6.targetRetention,
    int maxInterval = Fsrs6.defaultMaxInterval,
  ]) : decay = -params[20],
       factor = math.pow(0.9, 1 / (-params[20])).toDouble() - 1,
       desiredRetention = _clampFinite(
         desiredRetention,
         Fsrs6.minTargetRetention,
         Fsrs6.maxTargetRetention,
         Fsrs6.targetRetention,
       ),
       maxInterval = maxInterval.clamp(
         Fsrs6.minMaxInterval,
         Fsrs6.defaultMaxInterval,
       ),
       defaultIntervalScale =
           (math
                   .pow(
                     _clampFinite(
                       desiredRetention,
                       Fsrs6.minTargetRetention,
                       Fsrs6.maxTargetRetention,
                       Fsrs6.targetRetention,
                     ),
                     1 / (-params[20]),
                   )
                   .toDouble() -
               1) /
           (math.pow(0.9, 1 / (-params[20])).toDouble() - 1),
       expW8 = math.exp(params[8]),
       initDiff4 = params[4] + 1 - math.exp(params[5] * 3),
       lapseDivisor = math.exp(params[17] * params[18]);

  final List<double> params;
  final double decay;
  final double factor;
  final double desiredRetention;
  final int maxInterval;
  final double defaultIntervalScale;
  final double expW8;
  final double initDiff4;
  final double lapseDivisor;

  double forgettingCurve(double days, double stability) {
    if (!(days > 0)) return 1;
    final safeS = _clampFinite(
      stability,
      Fsrs6.minStability,
      Fsrs6.maxStability,
      Fsrs6.minStability,
    );
    if (days == double.infinity) return 0;
    return _clampFinite(
      math.pow(1 + factor * days / safeS, decay).toDouble(),
      0.0,
      1.0,
      0.0,
    );
  }

  int nextInterval(double stability) {
    final safeS = _clampFinite(
      stability,
      Fsrs6.minStability,
      Fsrs6.maxStability,
      Fsrs6.minStability,
    );
    return _clampFinite(
      safeS * defaultIntervalScale,
      1.0,
      maxInterval.toDouble(),
      1.0,
    ).round();
  }

  double _initialDifficulty(int score) =>
      params[4] + 1 - math.exp(params[5] * (score - 1));

  MemoryState review(MemoryState? previous, RecallGrade grade, double days) {
    final score = grade.score;
    if (previous == null) {
      return MemoryState(
        stability: _clampFinite(
          params[score - 1],
          Fsrs6.minStability,
          Fsrs6.maxStability,
          Fsrs6.minStability,
        ),
        difficulty: _clampFinite(_initialDifficulty(score), 1.0, 10.0, 5.0),
      );
    }
    final difficulty = _clampFinite(previous.difficulty, 1.0, 10.0, 5.0);
    final stability = _clampFinite(
      previous.stability,
      Fsrs6.minStability,
      Fsrs6.maxStability,
      Fsrs6.minStability,
    );
    final wholeDays = days > 0 ? days.floorToDouble() : 0.0;
    final change = -params[6] * (score - 3) * (10 - difficulty) / 9;
    final nextDifficulty =
        params[7] * initDiff4 + (1 - params[7]) * (difficulty + change);
    final double nextStability;
    if (wholeDays == 0) {
      final multiplier =
          math.exp(params[17] * (score - 3 + params[18])) *
          math.pow(stability, -params[19]);
      nextStability =
          stability *
          (score == 3 || score == 4 ? math.max(1.0, multiplier) : multiplier);
    } else {
      final forgotten = 1 - forgettingCurve(wholeDays, stability);
      if (score == 1) {
        final lapse =
            params[11] *
            math.pow(difficulty, -params[12]) *
            (math.pow(stability + 1, params[13]) - 1) *
            math.exp(params[14] * forgotten);
        nextStability = math.min(lapse, stability / lapseDivisor);
      } else {
        final hard = score == 2 ? params[15] : 1.0;
        final easy = score == 4 ? params[16] : 1.0;
        final gain =
            expW8 *
            (11 - difficulty) *
            math.pow(stability, -params[9]) *
            (math.exp(params[10] * forgotten) - 1) *
            hard *
            easy;
        nextStability = stability * (1 + gain);
      }
    }
    return MemoryState(
      difficulty: _clampFinite(nextDifficulty, 1.0, 10.0, difficulty),
      stability: _clampFinite(
        nextStability,
        Fsrs6.minStability,
        Fsrs6.maxStability,
        stability,
      ),
    );
  }
}

/// 将乘积拆成 16 位部分，避免 JavaScript 对 32 位乘积的精度舍入。
int _multiply32(int a, int b) {
  const mask = 0xFFFF;
  final lowA = a & mask;
  final lowB = b & mask;
  final cross = ((a >>> 16) & mask) * lowB + lowA * ((b >>> 16) & mask);
  return (lowA * lowB + (cross & mask) * 0x10000).toUnsigned(32);
}

/// 跨平台稳定的 FNV-1a 32 位哈希，用于生成确定性 Fuzz 种子。
int intervalFuzzSeed(String value) {
  var hash = 0x811C9DC5;
  for (var i = 0; i < value.length; i++) {
    hash = _multiply32(hash ^ value.codeUnitAt(i), 0x01000193);
  }
  return hash;
}

/// 确定性 32 位哈希混合，用于生成稳定的卡片级间隔扰动种子。
int _mixSeed32(int seed) {
  var x = seed & 0xFFFFFFFF;
  x ^= x >>> 16;
  x = _multiply32(x, 0x7FEB352D);
  x ^= x >>> 15;
  x = _multiply32(x, 0x846CA68B);
  x ^= x >>> 16;
  return x;
}

/// 对单个排期间隔（天）施加确定性 FSRS Fuzz 扰动，避免同日新学卡片集中到期。
/// 间隔小于 3 天不扰动；结果始终落在 `[1, maxInterval]` 内。
int applyIntervalFuzz(
  int interval, {
  int maxInterval = Fsrs6.defaultMaxInterval,
  required int seed,
}) {
  final upper = maxInterval.clamp(
    Fsrs6.minMaxInterval,
    Fsrs6.defaultMaxInterval,
  );
  final clamped = interval.clamp(1, upper);
  if (clamped < 3 || upper < 3) return clamped;
  final int delta;
  if (clamped <= 6) {
    delta = 1;
  } else if (clamped < 20) {
    delta = math.max(1, (clamped * 0.15).round());
  } else {
    delta = math.min(20, math.max(2, (clamped * 0.05).round()));
  }
  final lo = math.max(2, clamped - delta);
  final hi = math.min(upper, clamped + delta);
  if (hi <= lo) return clamped;
  final span = hi - lo + 1;
  return lo + (_mixSeed32(seed) % span);
}

/// 对四种评分的预估间隔整体施加确定性 FSRS Fuzz，同时保证按钮间隔单调不倒挂（忘记 ≤ 模糊 ≤ 认识 ≤ 熟知）。
Map<RecallGrade, int> fuzzIntervals(
  Map<RecallGrade, int> raw, {
  int maxInterval = Fsrs6.defaultMaxInterval,
  required int baseSeed,
}) {
  const order = [
    RecallGrade.forgot,
    RecallGrade.vague,
    RecallGrade.know,
    RecallGrade.familiar,
  ];
  final result = <RecallGrade, int>{};
  int? previous;
  for (final grade in order) {
    final base = raw[grade];
    if (base == null) continue;
    var value = applyIntervalFuzz(
      base,
      maxInterval: maxInterval,
      seed: _mixSeed32(baseSeed ^ (grade.score * 0x9E3779B9)),
    );
    if (previous != null && value < previous) {
      value = previous;
    }
    result[grade] = value;
    previous = value;
  }
  return result;
}
