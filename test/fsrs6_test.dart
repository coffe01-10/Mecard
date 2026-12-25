import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/algorithms/fsrs6_optimizer.dart';
import 'package:mecard/domain/recall_grade.dart';

void main() {
  test('Fuzz 种子和混合结果保持 32 位整数精度', () {
    expect(intervalFuzzSeed('card-甲|2026-12-04'), 1057531817);
    expect(applyIntervalFuzz(100, seed: 3), 101);
  });

  test('时长缺失按同日处理，正无穷取遗忘曲线极限', () {
    const model = Fsrs6();
    const state = MemoryState(difficulty: 5, stability: 3);
    final sameDay = model.review(state, RecallGrade.know, 0);
    for (final days in [-1.0, double.nan, double.negativeInfinity]) {
      expect(model.forgettingCurve(days, state.stability), 1);
      expect(
        model.review(state, RecallGrade.know, days).stability,
        sameDay.stability,
      );
    }
    expect(model.forgettingCurve(double.infinity, state.stability), 0);
    expect(
      model.review(state, RecallGrade.know, double.infinity).stability.isFinite,
      isTrue,
    );
  });
  test('公开 FSRS-6 将模糊作为带 Hard 系数的回忆成功', () {
    const model = Fsrs6();
    const previous = MemoryState(difficulty: 5, stability: 3);
    final hard = model.review(previous, RecallGrade.vague, 3);
    expect(hard.stability, closeTo(7.8568, 0.0001));
    expect(model.nextInterval(hard.stability), 15);
    expect(
      model.review(previous, RecallGrade.forgot, 3).stability,
      lessThan(3),
    );
  });

  test('牌组级目标保留率校验边界并单调调节间隔与缩放倍数', () {
    expect(Fsrs6.acceptsRetention(0.70), isTrue);
    expect(Fsrs6.acceptsRetention(0.97), isTrue);
    expect(Fsrs6.acceptsRetention(0.69), isFalse);
    expect(Fsrs6.acceptsRetention(0.98), isFalse);
    expect(Fsrs6.acceptsRetention(double.nan), isFalse);

    const relaxed = Fsrs6(kFsrs6DefaultParams, 0.80);
    const standard = Fsrs6(kFsrs6DefaultParams, 0.85);
    const strict = Fsrs6(kFsrs6DefaultParams, 0.92);

    const stability = 30.0;
    expect(
      relaxed.nextInterval(stability),
      greaterThan(standard.nextInterval(stability)),
    );
    expect(
      standard.nextInterval(stability),
      greaterThan(strict.nextInterval(stability)),
    );
    expect(standard.intervalScaleFor(0.85), closeTo(1.0, 1e-6));
    expect(standard.intervalScaleFor(0.80), greaterThan(1.0));
    expect(standard.intervalScaleFor(0.92), lessThan(1.0));
  });

  test('离线 FSRS-6 评估与个人参数拟合降低 LogLoss 且保持合法参数边界', () {
    // 构造一组偏易遗忘（初始稳定性明显低于默认值）的确定性跨日复习样本。
    final rng = math.Random(42);
    final targetWeights = [...kFsrs6DefaultParams]
      ..[0] = 0.15
      ..[1] = 0.50
      ..[2] = 0.90
      ..[3] = 2.50
      ..[8] = 1.25;
    final truth = Fsrs6(targetWeights);
    final sequences = <FsrsReviewSequence>[];
    for (var card = 0; card < 140; card++) {
      final seq = <FsrsReviewStep>[];
      MemoryState? state;
      final firstGrade = rng.nextDouble() < 0.7 ? 3 : 2;
      seq.add((deltaDays: 0.0, gradeScore: firstGrade));
      state = truth.review(
        state,
        firstGrade == 3 ? RecallGrade.know : RecallGrade.vague,
        0,
      );
      for (var step = 0; step < 4; step++) {
        final delta = (step + 1) * (1.0 + rng.nextDouble() * 4.0);
        final prob = truth.forgettingCurve(delta, state!.stability);
        final recalled = rng.nextDouble() < prob;
        final score = recalled ? 3 : 1;
        seq.add((deltaDays: delta, gradeScore: score));
        state = truth.review(
          state,
          recalled ? RecallGrade.know : RecallGrade.forgot,
          delta,
        );
      }
      sequences.add(seq);
    }

    final baseline = evaluateFsrs6((
      params: kFsrs6DefaultParams,
      sequences: sequences,
    ));
    expect(baseline.sampleCount, 560);
    expect(baseline.cardCount, 140);
    expect(baseline.logLoss, greaterThan(0));
    expect(baseline.rmseBins, greaterThanOrEqualTo(0));

    final result = optimizeFsrs6((
      initialParams: kFsrs6DefaultParams,
      sequences: sequences,
      iterations: 60,
    ));
    expect(Fsrs6.acceptsParams(result.params), isTrue);
    expect(result.improved, isTrue);
    expect(result.optimized.logLoss, lessThan(result.baseline.logLoss));
  });
}
