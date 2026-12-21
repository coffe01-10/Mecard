import 'dart:math' as math;

import 'entities.dart';

class LearningPlanSettings {
  const LearningPlanSettings({
    this.dailyMinutes = 0,
    this.recoveryUntil,
    this.pauseNew = true,
  });
  final int dailyMinutes;
  final DateTime? recoveryUntil;

  /// New cards wait while a backlog is being spread over several days.
  final bool pauseNew;
  factory LearningPlanSettings.fromJson(Map<String, dynamic> json) =>
      LearningPlanSettings(
        dailyMinutes: (json['dailyMinutes'] as num?)?.toInt() ?? 0,
        recoveryUntil: json['recoveryUntil'] == null
            ? null
            : DateTime.parse(json['recoveryUntil']),
        pauseNew: json['pauseNew'] as bool? ?? true,
      );
  Map<String, dynamic> toJson() => {
    'dailyMinutes': dailyMinutes,
    'recoveryUntil': recoveryUntil?.toIso8601String(),
    'pauseNew': pauseNew,
  };
  LearningPlanSettings copyWith({
    int? dailyMinutes,
    DateTime? Function()? recoveryUntil,
    bool? pauseNew,
  }) => LearningPlanSettings(
    dailyMinutes: dailyMinutes ?? this.dailyMinutes,
    recoveryUntil: recoveryUntil == null ? this.recoveryUntil : recoveryUntil(),
    pauseNew: pauseNew ?? this.pauseNew,
  );
}

class LearningPlanSummary {
  const LearningPlanSummary({
    required this.settings,
    required this.remaining,
    required this.overdue,
    required this.recoveryDays,
    required this.todayBatch,
    required this.todayBatchLeft,
    required this.elapsedMs,
    required this.averageMs,
    required this.samples,
    required this.budgetOverridden,
  });
  final LearningPlanSettings settings;

  /// [overdue] counts every backlog card not yet reviewed today, including
  /// those held back for later recovery days.
  final int remaining, overdue, recoveryDays, elapsedMs, samples;
  final int todayBatch, todayBatchLeft;
  final double averageMs;
  final bool budgetOverridden;
  bool get recovering => settings.recoveryUntil != null;
  int get heldBack => math.max(0, overdue - todayBatchLeft);
  int get estimatedMinutes => (remaining * averageMs / 60000).ceil();
  int get budgetRemainingMs =>
      math.max(0, settings.dailyMinutes * 60000 - elapsedMs);
  bool get budgetReached => settings.dailyMinutes > 0 && budgetRemainingMs == 0;
  bool get budgetPaused => budgetReached && !budgetOverridden;
  int get budgetCards => (budgetRemainingMs / averageMs).floor();
}

class ExamPlan {
  const ExamPlan({
    required this.targetDate,
    required this.startedAt,
    this.chapter,
    this.countHistory = false,
  });
  final DateTime targetDate, startedAt;
  final String? chapter;

  /// Counts answers given before the plan was created as coverage.
  final bool countHistory;
  factory ExamPlan.fromJson(Map<String, dynamic> json) => ExamPlan(
    targetDate: DateTime.parse(json['targetDate']),
    startedAt: DateTime.parse(json['startedAt']),
    chapter: json['chapter'],
    countHistory: json['countHistory'] as bool? ?? false,
  );
  Map<String, dynamic> toJson() => {
    'targetDate': targetDate.toIso8601String(),
    'startedAt': startedAt.toIso8601String(),
    'chapter': chapter,
    'countHistory': countHistory,
  };
  ExamPlan copyWith({
    DateTime? targetDate,
    String? Function()? chapter,
    bool? countHistory,
  }) => ExamPlan(
    targetDate: targetDate ?? this.targetDate,
    startedAt: startedAt,
    chapter: chapter == null ? this.chapter : chapter(),
    countHistory: countHistory ?? this.countHistory,
  );
}

class ExamProgress {
  const ExamProgress({
    required this.plan,
    required this.total,
    required this.covered,
    required this.todayCovered,
    required this.weak,
    required this.at,
  });
  final ExamPlan plan;

  /// [weak] counts covered cards whose latest answer was 模糊 or 忘记.
  final int total, covered, todayCovered, weak;

  /// Calendar date of the current study day, respecting the day cut-off.
  final DateTime at;
  int get remaining => total - covered;
  // Calendar days remain stable across daylight-saving clock changes.
  int get daysLeft => math.max(
    1,
    DateTime.utc(
          plan.targetDate.year,
          plan.targetDate.month,
          plan.targetDate.day,
        ).difference(DateTime.utc(at.year, at.month, at.day)).inDays +
        1,
  );
  int get dailyTarget => ((remaining + todayCovered) / daysLeft).ceil();
  int get todayRemaining => math.max(0, dailyTarget - todayCovered);
  bool get overdue => dayStart(plan.targetDate).isBefore(dayStart(at));
}
