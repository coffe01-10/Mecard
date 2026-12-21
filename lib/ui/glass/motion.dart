import 'package:flutter/animation.dart';
import 'package:flutter/physics.dart';

/// 标签页淡入淡出切换的默认节奏。
const fadeTabDuration = Duration(milliseconds: 220);
const fadeTabCurve = Curves.easeInOut;

/// 将标准物理弹簧模拟映射到 `[0, 1]` 曲线区间，并在终点平滑收敛到 `1.0`。
class SpringCurve extends Curve {
  SpringCurve(SpringDescription spring, {required this.seconds})
    : assert(seconds > 0),
      _simulation = SpringSimulation(spring, 0, 1, 0);

  final double seconds;
  final SpringSimulation _simulation;

  late final double _endOffset = 1 - _simulation.x(seconds);

  @override
  double transformInternal(double t) =>
      _simulation.x(t * seconds) + _endOffset * t;
}

/// 菜单子层级展开与收起的默认物理弹簧参数。
final menuOpenSpring = SpringDescription.withDurationAndBounce(
  duration: const Duration(milliseconds: 380),
  bounce: 0.14,
);

final menuCloseSpring = SpringDescription.withDurationAndBounce(
  duration: const Duration(milliseconds: 310),
  bounce: 0.0,
);

final menuReducedSpring = SpringDescription.withDurationAndBounce(
  duration: const Duration(milliseconds: 150),
  bounce: 0.0,
);
