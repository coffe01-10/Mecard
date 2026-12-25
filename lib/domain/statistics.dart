import 'entities.dart';

/// 三个统计视图共用的时间分组。周从周一开始，月按自然月分组，并支持按 [dayStartHour] 日切。
enum StatisticsPeriod {
  day('日'),
  week('周'),
  month('月');

  const StatisticsPeriod(this.label);
  final String label;
  DateTime start(DateTime date, [int offset = 0, int dayStartHour = 0]) {
    final anchor = dayStartHour == 0
        ? dayStart(date)
        : studyDate(date, dayStartHour);
    return switch (this) {
      day => DateTime(
        anchor.year,
        anchor.month,
        anchor.day + offset,
        dayStartHour,
      ),
      week => DateTime(
        anchor.year,
        anchor.month,
        anchor.day - anchor.weekday + 1 + offset * 7,
        dayStartHour,
      ),
      month => DateTime(anchor.year, anchor.month + offset, 1, dayStartHour),
    };
  }
}

class LearningBucket {
  LearningBucket(this.start, this.end);
  final DateTime start, end;
  final grades = List<int>.filled(4, 0);
  int newCards = 0, reviewCards = 0, elapsedMs = 0, pending = 0;
  int enrolled = 0;

  /// 有可用排期间隔的卡片中，分别达到 10、30、60、90 天的张数。
  final durability = List<int>.filled(4, 0);
}

/// 经典节省率采样的示意插值，用于截图中的参考线；不是个人回忆概率。
/// 来源：Ebbinghaus, Memory, Chapter VII。
double ebbinghausReference(double days) {
  const anchors = [
    (0.0, 100.0),
    (1.0, 33.7),
    (2.0, 27.8),
    (6.0, 25.4),
    (31.0, 21.1),
  ];
  for (var i = 1; i < anchors.length; i++) {
    final a = anchors[i - 1], b = anchors[i];
    if (days <= b.$1) {
      return a.$2 + (b.$2 - a.$2) * (days - a.$1) / (b.$1 - a.$1);
    }
  }
  return anchors.last.$2;
}

/// 卡片成熟度构成（6 维）。
class MaturityBreakdown {
  const MaturityBreakdown({
    this.unseen = 0,
    this.learning = 0,
    this.young = 0,
    this.mature = 0,
    this.paused = 0,
    this.leech = 0,
  });

  final int unseen;
  final int learning;
  final int young;
  final int mature;
  final int paused;
  final int leech;

  int get total => unseen + learning + young + mature + paused;
}

/// 多维深度统计汇总结果（热力图、成熟度、难度/稳定性分布、时段效率、作答耗时）。
class AdvancedStatistics {
  const AdvancedStatistics({
    required this.heatmap,
    required this.maturity,
    required this.difficultyBins,
    required this.stabilityBins,
    required this.hourly,
    required this.elapsedBins,
    required this.avgElapsedSeconds,
  });

  /// dayKey -> (count, elapsedMs)，覆盖最近 365 天。
  final Map<String, ({int count, int elapsedMs})> heatmap;
  final MaturityBreakdown maturity;

  /// 难度 D=1..10 的卡片数，固定长度 10。
  final List<int> difficultyBins;

  /// 稳定性 S 对数分箱。
  final List<({String label, int count})> stabilityBins;

  /// 0..23 时复习次数与回忆成功次数。
  final List<({int hour, int count, int recalled})> hourly;

  /// 单卡耗时分箱统计。
  final List<({String label, int count})> elapsedBins;

  /// 历史单卡平均作答秒数。
  final double avgElapsedSeconds;
}
