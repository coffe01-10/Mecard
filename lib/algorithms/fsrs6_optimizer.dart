import 'dart:math' as math;
import 'dart:typed_data';

import '../domain/recall_grade.dart';
import 'fsrs6.dart';

/// 离线个人参数拟合建议的最小有效跨日复习样本数。
const kFsrsOptimizerMinSamples = 400;

/// 单次正式复习（或导入历史）观测步。
typedef FsrsReviewStep = ({double deltaDays, int gradeScore});

/// 单张卡片按时间排序的复习序列。
typedef FsrsReviewSequence = List<FsrsReviewStep>;

/// FSRS-6 预测校准评估指标。
class FsrsEvaluation {
  const FsrsEvaluation({
    required this.sampleCount,
    required this.cardCount,
    required this.logLoss,
    required this.rmseBins,
    required this.avgPredicted,
    required this.avgActual,
  });

  final int sampleCount;
  final int cardCount;
  final double logLoss;
  final double rmseBins;
  final double avgPredicted;
  final double avgActual;
}

/// 离线 FSRS-6 参数拟合结果。
class FsrsOptimizationResult {
  const FsrsOptimizationResult({
    required this.params,
    required this.baseline,
    required this.defaultEvaluation,
    required this.optimized,
    required this.improved,
  });

  final List<double> params;
  final FsrsEvaluation baseline;
  final FsrsEvaluation defaultEvaluation;
  final FsrsEvaluation optimized;
  final bool improved;
}

typedef FsrsEvaluateInput = ({
  List<double> params,
  List<FsrsReviewSequence> sequences,
});

typedef FsrsOptimizeInput = ({
  List<double> initialParams,
  List<FsrsReviewSequence> sequences,
  int iterations,
});

RecallGrade _gradeFromScore(int score) => switch (score) {
  1 => RecallGrade.forgot,
  2 => RecallGrade.vague,
  4 => RecallGrade.familiar,
  _ => RecallGrade.know,
};

/// 离线评估一组 FSRS-6 参数在给定复习序列上的 LogLoss 与分箱校准 RMSE。
FsrsEvaluation evaluateFsrs6(FsrsEvaluateInput input) {
  final weights = Fsrs6.acceptsParams(input.params)
      ? input.params
      : kFsrs6DefaultParams;
  final model = Fsrs6Prepared(weights);
  final pairs = <({double p, double y})>[];
  var cardCount = 0;
  var totalLoss = 0.0;
  var sumP = 0.0;
  var sumY = 0.0;

  for (final sequence in input.sequences) {
    if (sequence.isEmpty) continue;
    MemoryState? state;
    var cardEvaluated = false;
    for (var i = 0; i < sequence.length; i++) {
      final step = sequence[i];
      final grade = _gradeFromScore(step.gradeScore);
      if (state != null && step.deltaDays > 0) {
        final p = model
            .forgettingCurve(step.deltaDays, state.stability)
            .clamp(1e-6, 1 - 1e-6);
        final y = step.gradeScore > 1 ? 1.0 : 0.0;
        totalLoss += -(y * math.log(p) + (1 - y) * math.log(1 - p));
        sumP += p;
        sumY += y;
        pairs.add((p: p, y: y));
        cardEvaluated = true;
      }
      state = model.review(state, grade, math.max(0.0, step.deltaDays));
    }
    if (cardEvaluated) cardCount++;
  }

  final n = pairs.length;
  if (n == 0) {
    return const FsrsEvaluation(
      sampleCount: 0,
      cardCount: 0,
      logLoss: 0,
      rmseBins: 0,
      avgPredicted: 0,
      avgActual: 0,
    );
  }

  // 按预测概率排序后分最多 10 个等频分箱计算校准 RMSE (bins)。
  pairs.sort((a, b) => a.p.compareTo(b.p));
  final binCount = math.min(10, math.max(1, n ~/ 10));
  var weightedSqErr = 0.0;
  for (var b = 0; b < binCount; b++) {
    final start = (b * n) ~/ binCount;
    final end = ((b + 1) * n) ~/ binCount;
    if (end <= start) continue;
    var bp = 0.0;
    var by = 0.0;
    for (var i = start; i < end; i++) {
      bp += pairs[i].p;
      by += pairs[i].y;
    }
    final count = end - start;
    final diff = (bp - by) / count;
    weightedSqErr += count * diff * diff;
  }

  return FsrsEvaluation(
    sampleCount: n,
    cardCount: cardCount,
    logLoss: totalLoss / n,
    rmseBins: math.sqrt(weightedSqErr / n),
    avgPredicted: sumP / n,
    avgActual: sumY / n,
  );
}

/// 展平后的连续训练序列，消除有限差分热循环里的嵌套列表访问与千万次 MemoryState 堆分配。
class _FlatSequences {
  _FlatSequences(List<FsrsReviewSequence> sequences)
    : starts = Int32List(sequences.length + 1),
      deltas = Float64List(_countSteps(sequences)),
      scores = Int8List(_countSteps(sequences)) {
    var cursor = 0;
    for (var s = 0; s < sequences.length; s++) {
      starts[s] = cursor;
      final seq = sequences[s];
      for (var i = 0; i < seq.length; i++) {
        final step = seq[i];
        deltas[cursor] = step.deltaDays;
        final sc = step.gradeScore;
        scores[cursor] = sc == 1 || sc == 2 || sc == 4 ? sc : 3;
        cursor++;
      }
    }
    starts[sequences.length] = cursor;
  }

  static int _countSteps(List<FsrsReviewSequence> sequences) {
    var total = 0;
    for (final seq in sequences) {
      total += seq.length;
    }
    return total;
  }

  final Int32List starts;
  final Float64List deltas;
  final Int8List scores;
}

/// 一次前向 + 解析反向传播（BPTT），同时计算平均 LogLoss、L2 正则项与 21 维解析梯度。
/// 单轮计算成本从 43× 有限差分前向传播降至 ~1.5× 前向，兼顾精度与速度。
double _lossAndGrad(
  List<double> w,
  _FlatSequences flat,
  Float64List gradOut,
  _BpttWorkspace ws,
) {
  final w4 = w[4], w5 = w[5], w6 = w[6], w7 = w[7];
  final w9Neg = -w[9], w10 = w[10], w11 = w[11], w12Neg = -w[12];
  final w13 = w[13], w14 = w[14], w15 = w[15], w16 = w[16];
  final w17 = w[17], w18 = w[18], w19Neg = -w[19], w20 = w[20];
  final decay = -w20;
  final pow09 = math.pow(0.9, 1.0 / decay).toDouble();
  final factor = pow09 - 1.0;
  // factor = 0.9^(-1/w20) - 1 => d(factor)/dw20 = pow09 * ln(0.9) / w20^2
  final dFactorDw20 = pow09 * math.log(0.9) / (w20 * w20);
  final expW8 = math.exp(w[8]);
  final lapseDivisor = math.exp(w17 * w18);
  final oneMinusW7 = 1.0 - w7;
  final expW5 = math.exp(w5);
  final exp2W5 = expW5 * expW5;
  final exp3W5 = exp2W5 * expW5;
  final initD1Raw = w4;
  final initD2Raw = w4 + 1.0 - expW5;
  final initD3Raw = w4 + 1.0 - exp2W5;
  final initD4Raw = w4 + 1.0 - exp3W5;
  final dInitD4Dw5 = -3.0 * exp3W5;
  final w7InitD4 = w7 * initD4Raw;
  final stExp1 = math.exp(w17 * (-2.0 + w18));
  final stExp2 = math.exp(w17 * (-1.0 + w18));
  final stExp3 = math.exp(w17 * w18);
  final stExp4 = math.exp(w17 * (1.0 + w18));

  gradOut.fillRange(0, Fsrs6.paramCount, 0.0);

  final starts = flat.starts;
  final deltas = flat.deltas;
  final scores = flat.scores;
  final seqCount = starts.length - 1;
  var totalLoss = 0.0;
  var count = 0;

  for (var seqIdx = 0; seqIdx < seqCount; seqIdx++) {
    final start = starts[seqIdx];
    final end = starts[seqIdx + 1];
    final len = end - start;
    if (len <= 0) continue;
    ws.ensureCapacity(len);

    final sPrev = ws.sPrev;
    final dPrev = ws.dPrev;
    final dRaw = ws.dRaw;
    final sRaw = ws.sRaw;
    final uLoss = ws.uLoss;
    final rLoss = ws.rLoss;
    final uWhole = ws.uWhole;
    final rWhole = ws.rWhole;
    final aux1 = ws.aux1;
    final aux2 = ws.aux2;
    final branch = ws.branch;

    // 首步初始化
    final firstScore = scores[start];
    var stability = w[firstScore - 1];
    if (!stability.isFinite || stability < Fsrs6.minStability) {
      stability = Fsrs6.minStability;
    } else if (stability > Fsrs6.maxStability) {
      stability = Fsrs6.maxStability;
    }
    final d0Raw = switch (firstScore) {
      1 => initD1Raw,
      2 => initD2Raw,
      4 => initD4Raw,
      _ => initD3Raw,
    };
    var difficulty = d0Raw < 1.0 ? 1.0 : (d0Raw > 10.0 ? 10.0 : d0Raw);

    // 前向传播并缓存局部状态供 BPTT 使用
    for (var t = 1; t < len; t++) {
      final idx = start + t;
      final delta = deltas[idx];
      final score = scores[idx];
      sPrev[t] = stability;
      dPrev[t] = difficulty;

      var u = 0.0;
      var r = 1.0;
      if (delta > 0 && delta.isFinite) {
        u = 1.0 + factor * delta / stability;
        r = math.pow(u, decay).toDouble();
        if (!r.isFinite) r = 0.0;
        final p = r < 1e-6 ? 1e-6 : (r > 1.0 - 1e-6 ? 1.0 - 1e-6 : r);
        totalLoss += score > 1 ? -math.log(p) : -math.log(1.0 - p);
        count++;
      }
      uLoss[t] = u;
      rLoss[t] = r;

      final wholeDays = delta > 0 && delta.isFinite
          ? delta.floorToDouble()
          : 0.0;
      final change = -w6 * (score - 3) * (10.0 - difficulty) / 9.0;
      final nextDiffRaw = w7InitD4 + oneMinusW7 * (difficulty + change);
      dRaw[t] = nextDiffRaw;

      double nextStabRaw;
      if (wholeDays == 0.0) {
        final stExp = switch (score) {
          1 => stExp1,
          2 => stExp2,
          4 => stExp4,
          _ => stExp3,
        };
        final mult = stExp * math.pow(stability, w19Neg).toDouble();
        if ((score == 3 || score == 4) && mult < 1.0) {
          branch[t] = 0;
          nextStabRaw = stability;
        } else {
          branch[t] = 1;
          aux1[t] = mult;
          nextStabRaw = stability * mult;
        }
      } else {
        final uW = wholeDays == delta
            ? u
            : 1.0 + factor * wholeDays / stability;
        final rW = wholeDays == delta ? r : math.pow(uW, decay).toDouble();
        final safeRW = rW.isFinite ? rW : 0.0;
        final forgotten = 1.0 - safeRW;
        uWhole[t] = uW;
        rWhole[t] = safeRW;
        if (score == 1) {
          final powS1 = math.pow(stability + 1.0, w13).toDouble();
          final lapse =
              w11 *
              math.pow(difficulty, w12Neg).toDouble() *
              (powS1 - 1.0) *
              math.exp(w14 * forgotten);
          final cap = stability / lapseDivisor;
          if (lapse < cap) {
            branch[t] = 2;
            aux1[t] = powS1;
            nextStabRaw = lapse;
          } else {
            branch[t] = 3;
            nextStabRaw = cap;
          }
        } else {
          final expW10F = math.exp(w10 * forgotten);
          final eMinus1 = expW10F - 1.0;
          final hard = score == 2 ? w15 : 1.0;
          final easy = score == 4 ? w16 : 1.0;
          final baseGain =
              expW8 *
              (11.0 - difficulty) *
              math.pow(stability, w9Neg).toDouble() *
              hard *
              easy;
          final gain = baseGain * eMinus1;
          branch[t] = 4;
          aux1[t] = expW10F;
          aux2[t] = baseGain;
          nextStabRaw = stability * (1.0 + gain);
        }
      }
      sRaw[t] = nextStabRaw;

      if (!nextDiffRaw.isFinite) {
        difficulty = 5.0;
      } else {
        difficulty = nextDiffRaw < 1.0
            ? 1.0
            : (nextDiffRaw > 10.0 ? 10.0 : nextDiffRaw);
      }
      if (!nextStabRaw.isFinite) {
        stability = nextStabRaw == double.infinity
            ? Fsrs6.maxStability
            : Fsrs6.minStability;
      } else {
        stability = nextStabRaw < Fsrs6.minStability
            ? Fsrs6.minStability
            : (nextStabRaw > Fsrs6.maxStability
                  ? Fsrs6.maxStability
                  : nextStabRaw);
      }
    }

    // 反向传播（BPTT）
    var gS = 0.0;
    var gD = 0.0;
    for (var t = len - 1; t >= 1; t--) {
      final idx = start + t;
      final delta = deltas[idx];
      final score = scores[idx];
      final s = sPrev[t];
      final d = dPrev[t];
      var gSPrev = 0.0;
      var gDPrev = 0.0;

      // 1. 难度转移反向传播
      final dR = dRaw[t];
      if (gD != 0.0 && dR.isFinite && dR > 1.0 && dR < 10.0) {
        final change = -w6 * (score - 3) * (10.0 - d) / 9.0;
        gradOut[7] += gD * (initD4Raw - (d + change));
        final gInitD4 = gD * w7;
        gradOut[4] += gInitD4;
        gradOut[5] += gInitD4 * dInitD4Dw5;
        final gDpC = gD * oneMinusW7;
        gradOut[6] += gDpC * (-(score - 3) * (10.0 - d) / 9.0);
        gDPrev += gDpC * (1.0 + w6 * (score - 3) / 9.0);
      }

      // 2. 稳定性转移反向传播
      final sR = sRaw[t];
      if (gS != 0.0 &&
          sR.isFinite &&
          sR > Fsrs6.minStability &&
          sR < Fsrs6.maxStability) {
        final br = branch[t];
        if (br == 0) {
          gSPrev += gS;
        } else if (br == 1) {
          final mult = aux1[t];
          gSPrev += gS * mult * (1.0 - w[19]);
          gradOut[17] += gS * sR * (score - 3 + w18);
          gradOut[18] += gS * sR * w17;
          gradOut[19] += gS * sR * (-math.log(s));
        } else if (br == 2) {
          final powS1 = aux1[t];
          final baseS1 = powS1 - 1.0;
          final uW = uWhole[t];
          final rW = rWhole[t];
          final forgotten = 1.0 - rW;
          gradOut[11] += gS * (sR / w11);
          gradOut[12] += gS * sR * (-math.log(d));
          gDPrev += gS * sR * (w12Neg / d);
          if (baseS1 > 1e-15) {
            gradOut[13] += gS * sR * (powS1 * math.log(s + 1.0) / baseS1);
            gSPrev += gS * sR * (w13 * powS1 / ((s + 1.0) * baseS1));
          }
          gradOut[14] += gS * sR * forgotten;
          final gRW = -(gS * sR * w14);
          if (uW > 0.0) {
            final wholeDays = delta.floorToDouble();
            final drWduW = decay * rW / uW;
            gSPrev += gRW * drWduW * (-factor * wholeDays / (s * s));
            gradOut[20] +=
                gRW *
                (drWduW * (wholeDays / s) * dFactorDw20 - rW * math.log(uW));
          }
        } else if (br == 3) {
          gSPrev += gS / lapseDivisor;
          gradOut[17] += gS * sR * (-w18);
          gradOut[18] += gS * sR * (-w17);
        } else {
          // br == 4: 长期回忆成功增益
          final expW10F = aux1[t];
          final baseGain = aux2[t];
          final eMinus1 = expW10F - 1.0;
          final gain = baseGain * eMinus1;
          final sGain = s * gain;
          final uW = uWhole[t];
          final rW = rWhole[t];
          final forgotten = 1.0 - rW;
          gradOut[8] += gS * sGain;
          gDPrev += gS * (-sGain / (11.0 - d));
          gradOut[9] += gS * sGain * (-math.log(s));
          gSPrev += gS * (1.0 + gain * (1.0 - w[9]));
          if (score == 2) {
            final baseNoW15 =
                expW8 * (11.0 - d) * math.pow(s, w9Neg).toDouble();
            gradOut[15] += gS * s * baseNoW15 * eMinus1;
          } else if (score == 4) {
            gradOut[16] += gS * (sGain / w16);
          }
          final sBaseExp = gS * s * baseGain * expW10F;
          gradOut[10] += sBaseExp * forgotten;
          final gRW = -(sBaseExp * w10);
          if (uW > 0.0) {
            final wholeDays = delta.floorToDouble();
            final drWduW = decay * rW / uW;
            gSPrev += gRW * drWduW * (-factor * wholeDays / (s * s));
            gradOut[20] +=
                gRW *
                (drWduW * (wholeDays / s) * dFactorDw20 - rW * math.log(uW));
          }
        }
      }

      // 3. 当前步交叉熵损失反向传播
      final u = uLoss[t];
      if (u > 0.0) {
        final r = rLoss[t];
        if (r > 1e-6 && r < 1.0 - 1e-6) {
          final dLdr = score > 1 ? -1.0 / r : 1.0 / (1.0 - r);
          final drdu = decay * r / u;
          gSPrev += dLdr * drdu * (-factor * delta / (s * s));
          gradOut[20] +=
              dLdr * (drdu * (delta / s) * dFactorDw20 - r * math.log(u));
        }
      }

      gS = gSPrev;
      gD = gDPrev;
    }

    // 首步参数梯度（clamp 饱和时阻断梯度，避免穿透更新已越界参数）
    final s0Raw = w[firstScore - 1];
    if (s0Raw.isFinite &&
        s0Raw > Fsrs6.minStability &&
        s0Raw < Fsrs6.maxStability) {
      gradOut[firstScore - 1] += gS;
    }
    if (d0Raw.isFinite && d0Raw > 1.0 && d0Raw < 10.0) {
      gradOut[4] += gD;
      if (firstScore == 2) {
        gradOut[5] += gD * (-expW5);
      } else if (firstScore == 3) {
        gradOut[5] += gD * (-2.0 * exp2W5);
      } else if (firstScore == 4) {
        gradOut[5] += gD * dInitD4Dw5;
      }
    }
  }

  var loss = 0.0;
  if (count > 0) {
    final invN = 1.0 / count;
    loss = totalLoss * invN;
    for (var i = 0; i < Fsrs6.paramCount; i++) {
      gradOut[i] *= invN;
    }
  }

  // L2 正则化项及其解析梯度
  var penalty = 0.0;
  for (var i = 0; i < Fsrs6.paramCount; i++) {
    final span = Fsrs6.maxParams[i] - Fsrs6.minParams[i];
    final scale = math.max(0.25, span * 0.15);
    final diff = w[i] - kFsrs6DefaultParams[i];
    final invScale = 1.0 / scale;
    final scaled = diff * invScale;
    penalty += scaled * scaled;
    gradOut[i] += 0.0036 * diff * invScale * invScale;
    if (!gradOut[i].isFinite) gradOut[i] = 0.0;
  }
  return loss + 0.0018 * penalty;
}

/// 复用的 BPTT 临时数组工作区，避免训练循环内产生额外堆分配。
class _BpttWorkspace {
  Float64List sPrev = Float64List(32);
  Float64List dPrev = Float64List(32);
  Float64List dRaw = Float64List(32);
  Float64List sRaw = Float64List(32);
  Float64List uLoss = Float64List(32);
  Float64List rLoss = Float64List(32);
  Float64List uWhole = Float64List(32);
  Float64List rWhole = Float64List(32);
  Float64List aux1 = Float64List(32);
  Float64List aux2 = Float64List(32);
  Uint8List branch = Uint8List(32);

  void ensureCapacity(int size) {
    if (size <= sPrev.length) return;
    var next = sPrev.length;
    while (next < size) {
      next *= 2;
    }
    sPrev = Float64List(next);
    dPrev = Float64List(next);
    dRaw = Float64List(next);
    sRaw = Float64List(next);
    uLoss = Float64List(next);
    rLoss = Float64List(next);
    uWhole = Float64List(next);
    rWhole = Float64List(next);
    aux1 = Float64List(next);
    aux2 = Float64List(next);
    branch = Uint8List(next);
  }
}

List<double> _clampAndRound(List<double> weights) => [
  for (var i = 0; i < Fsrs6.paramCount; i++)
    double.parse(
      (weights[i].isFinite ? weights[i] : kFsrs6DefaultParams[i])
          .clamp(Fsrs6.minParams[i], Fsrs6.maxParams[i])
          .toStringAsFixed(4),
    ),
];

bool _paramsEqual(List<double> a, List<double> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 在后台 Isolate 中基于本地复习序列拟合个人 FSRS-6（21 参数）。
FsrsOptimizationResult optimizeFsrs6(FsrsOptimizeInput input) {
  final initial = Fsrs6.acceptsParams(input.initialParams)
      ? List<double>.of(input.initialParams)
      : List<double>.of(kFsrs6DefaultParams);
  final baseline = evaluateFsrs6((params: initial, sequences: input.sequences));
  // 初始参数即默认参数时直接复用评估结果，省去一轮完整序列前向计算。
  final defaultEval = _paramsEqual(initial, kFsrs6DefaultParams)
      ? baseline
      : evaluateFsrs6((
          params: kFsrs6DefaultParams,
          sequences: input.sequences,
        ));
  if (baseline.sampleCount == 0) {
    return FsrsOptimizationResult(
      params: initial,
      baseline: baseline,
      defaultEvaluation: defaultEval,
      optimized: baseline,
      improved: false,
    );
  }

  // 仅保留至少 2 步（含可评估跨日复习）的序列，避免单步新学序列占用抽样预算与前向开销。
  final eligible = <FsrsReviewSequence>[];
  var eligibleSteps = 0;
  for (final seq in input.sequences) {
    if (seq.length >= 2) {
      eligible.add(seq);
      eligibleSteps += seq.length;
    }
  }
  // 超大历史时对有效训练序列按固定步长均匀抽样以控制离线拟合时间，最终指标仍在全量序列上评估。
  final trainSequences = <FsrsReviewSequence>[];
  final stride = eligibleSteps > 8000 ? (eligibleSteps / 8000).ceil() : 1;
  for (var i = 0; i < eligible.length; i++) {
    if (stride == 1 || i % stride == 0) {
      trainSequences.add(eligible[i]);
    }
  }
  if (trainSequences.isEmpty) trainSequences.addAll(eligible);

  // 从基线和默认参数中择优作为起点。
  final flatTrain = _FlatSequences(trainSequences);
  final w = defaultEval.logLoss < baseline.logLoss
      ? List<double>.of(kFsrs6DefaultParams)
      : List<double>.of(initial);
  final ws = _BpttWorkspace();
  final grad = Float64List(Fsrs6.paramCount);
  var bestW = List<double>.of(w);
  var bestLoss = _lossAndGrad(w, flatTrain, grad, ws);

  final m = Float64List(Fsrs6.paramCount);
  final v = Float64List(Fsrs6.paramCount);
  const beta1 = 0.9;
  const beta2 = 0.999;
  const adamEps = 1e-8;
  final iterations = input.iterations.clamp(10, 80);

  for (var iter = 1; iter <= iterations; iter++) {
    final progress = (iter - 1) / math.max(1, iterations - 1);
    final lr = 0.035 * (0.1 + 0.9 * 0.5 * (1 + math.cos(math.pi * progress)));
    final bias1 = 1.0 - math.pow(beta1, iter).toDouble();
    final bias2 = 1.0 - math.pow(beta2, iter).toDouble();

    for (var i = 0; i < Fsrs6.paramCount; i++) {
      final span = Fsrs6.maxParams[i] - Fsrs6.minParams[i];
      final g = grad[i].isFinite ? grad[i] : 0.0;
      m[i] = beta1 * m[i] + (1.0 - beta1) * g;
      v[i] = beta2 * v[i] + (1.0 - beta2) * g * g;
      final mHat = m[i] / bias1;
      final vHat = v[i] / bias2;
      final stepScale = math.min(1.0, math.max(0.08, span * 0.12));
      final next = w[i] - lr * stepScale * mHat / (math.sqrt(vHat) + adamEps);
      if (next.isFinite) {
        w[i] = next.clamp(Fsrs6.minParams[i], Fsrs6.maxParams[i]);
      }
    }

    final currentLoss = _lossAndGrad(w, flatTrain, grad, ws);
    if (currentLoss.isFinite && currentLoss < bestLoss) {
      bestLoss = currentLoss;
      bestW = List<double>.of(w);
    }
  }

  final rounded = _clampAndRound(bestW);
  final optimized = evaluateFsrs6((
    params: rounded,
    sequences: input.sequences,
  ));
  final improved = optimized.logLoss + 1e-4 < baseline.logLoss;
  return FsrsOptimizationResult(
    params: improved ? rounded : _clampAndRound(initial),
    baseline: baseline,
    defaultEvaluation: defaultEval,
    optimized: improved ? optimized : baseline,
    improved: improved,
  );
}
