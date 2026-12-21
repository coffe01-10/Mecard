import 'dart:async' show unawaited;

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter/widgets.dart';

/// 全局触感反馈强度分级（克制、分层，避免滥用重度震动）。
enum _HapticTier {
  /// 最轻的滴答感：开关、滑块跨刻度、分段/导航切换、菜单滑过与选中、轻量选项切换。
  selection,

  /// 轻柔敲击感：揭晓答案、评分、长按触发、到达手势阈值、保存/刷新完成。
  light,

  /// 适中确认感：完成整轮学习/练习/测验、高权重确认动作。
  medium,
}

/// 统一传递应用级触感反馈开关状态，让所有共享控件、浮层菜单与页面遵循同一设置。
class AppHapticsScope extends InheritedWidget {
  const AppHapticsScope({
    super.key,
    required this.enabled,
    required super.child,
  });

  final bool enabled;

  /// 默认开启（与 `Preferences.studyHaptics` 保持一致），未包裹作用域时按开启处理。
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppHapticsScope>()?.enabled ??
      true;

  /// 在事件回调中免订阅读取，避免仅因读取触感开关而触发额外重建。
  static bool read(BuildContext context) {
    final element = context
        .getElementForInheritedWidgetOfExactType<AppHapticsScope>();
    final widget = element?.widget;
    return widget is AppHapticsScope ? widget.enabled : true;
  }

  @override
  bool updateShouldNotify(AppHapticsScope oldWidget) =>
      enabled != oldWidget.enabled;
}

/// 全应用统一的适度触感反馈入口，自带短窗口防叠震合并，避免父子手势连续双震。
abstract final class AppHaptics {
  static const _coalesceWindowUs = 24000;
  static int _lastFiredUs = -1;
  static _HapticTier? _lastTier;

  /// 最轻的滴答反馈：开关、刻度、导航/分段、菜单选中、卡片内轻交互。
  static void selection(BuildContext context) =>
      selectionIf(AppHapticsScope.read(context));

  /// 轻柔敲击反馈：揭晓答案、评分、长按唤起、滑动阈值、保存/刷新成功。
  static void light(BuildContext context) =>
      lightIf(AppHapticsScope.read(context));

  /// 适中确认反馈：完成学习/练习/测验等里程碑节点。
  static void medium(BuildContext context) =>
      mediumIf(AppHapticsScope.read(context));

  static void selectionIf(bool enabled) =>
      _fire(enabled, _HapticTier.selection);

  static void lightIf(bool enabled) => _fire(enabled, _HapticTier.light);

  static void mediumIf(bool enabled) => _fire(enabled, _HapticTier.medium);

  static void _fire(bool enabled, _HapticTier tier) {
    if (!enabled) return;
    final nowUs = DateTime.now().microsecondsSinceEpoch;
    if (_lastFiredUs >= 0 &&
        nowUs - _lastFiredUs < _coalesceWindowUs &&
        _lastTier != null &&
        tier.index <= _lastTier!.index) {
      return;
    }
    _lastFiredUs = nowUs;
    _lastTier = tier;
    switch (tier) {
      case _HapticTier.selection:
        unawaited(HapticFeedback.selectionClick());
      case _HapticTier.light:
        unawaited(HapticFeedback.lightImpact());
      case _HapticTier.medium:
        unawaited(HapticFeedback.mediumImpact());
    }
  }

  /// 仅供测试重置防叠震状态。
  @visibleForTesting
  static void resetForTest() {
    _lastFiredUs = -1;
    _lastTier = null;
  }
}
