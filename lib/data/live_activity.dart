import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// iOS 灵动岛与锁屏实时活动（ActivityKit）展示模式。
enum LiveActivityMode {
  /// 常规每日复习 / 新学。
  study('study'),

  /// 番茄钟专注倒计时。
  pomodoroFocus('pomodoroFocus'),

  /// 番茄钟短暂休息倒计时。
  pomodoroBreak('pomodoroBreak'),

  /// 听觉免手背诵模式。
  handsFree('handsFree'),

  /// 限时 / 常规模考。
  exam('exam'),

  /// 专项练习。
  practice('practice'),

  /// 卡片语音录制。
  recording('recording');

  const LiveActivityMode(this.wireValue);
  final String wireValue;
}

/// 推送给 iOS 灵动岛与锁屏实时活动的状态快照。
class LiveActivityPayload {
  const LiveActivityPayload({
    required this.mode,
    required this.title,
    required this.subtitle,
    required this.badge,
    this.completed = 0,
    this.total = 0,
    this.remaining = 0,
    this.progress = 0,
    this.timerStartEpochMs,
    this.timerEndEpochMs,
    this.countsDown = false,
    this.paused = false,
    this.pausedClockText,
    this.urgent = false,
    this.deepLink = 'mecard://study',
  });

  final LiveActivityMode mode;
  final String title;
  final String subtitle;
  final String badge;
  final int completed;
  final int total;
  final int remaining;
  final double progress;
  final int? timerStartEpochMs;
  final int? timerEndEpochMs;
  final bool countsDown;
  final bool paused;
  final String? pausedClockText;
  final bool urgent;
  final String deepLink;

  Map<String, dynamic> toMap() => <String, dynamic>{
    'mode': mode.wireValue,
    'title': title,
    'subtitle': subtitle,
    'badge': badge,
    'completed': completed,
    'total': total,
    'remaining': remaining,
    'progress': progress.clamp(0.0, 1.0),
    if (timerStartEpochMs != null) 'timerStartEpochMs': timerStartEpochMs,
    if (timerEndEpochMs != null) 'timerEndEpochMs': timerEndEpochMs,
    'countsDown': countsDown,
    'paused': paused,
    if (pausedClockText != null) 'pausedClockText': pausedClockText,
    'urgent': urgent,
    'deepLink': deepLink,
  };

  /// 用于状态去重的签名，避免重复推送完全相同的载荷触发 ActivityKit 限流。
  String get signature =>
      '${mode.wireValue}|$title|$subtitle|$badge|$completed|$total|$remaining|'
      '${(progress * 1000).round()}|$timerStartEpochMs|$timerEndEpochMs|'
      '$countsDown|$paused|$pausedClockText|$urgent|$deepLink';
}

/// iOS 灵动岛与锁屏实时活动桥接（仅 iOS 16.2+ 生效，其他平台零开销静默跳过）。
abstract final class LiveActivityService {
  static const _channel = MethodChannel('mecard/live_activity');

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// 记录不同业务来源（如 study / practice / exam / recording）的活跃快照，
  /// 当高优先级会话（如录音弹窗）结束时自动恢复下层学习会话，不会误清灵动岛。
  static final _owners = <String, LiveActivityPayload>{};
  static const _priority = <String, int>{
    'recording': 40,
    'exam': 30,
    'practice': 20,
    'study': 10,
  };

  static bool _enabled = true;
  static String? _lastSignature;

  static bool get isEnabled => _enabled;

  /// 同步用户偏好开关；关闭时立即结束所有实时活动。
  static Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
    if (!supported) return;
    if (!enabled) {
      _lastSignature = null;
      await _endNative(dismissImmediately: true);
      return;
    }
    await _flushTopOwner();
  }

  /// 查询当前系统与设备是否允许展示实时活动。
  static Future<bool> isSystemEnabled() async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('areActivitiesEnabled') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 更新指定来源的灵动岛状态；仅当该来源处于当前最高优先级且状态变化时发送原生更新。
  static Future<void> update(
    String owner,
    LiveActivityPayload payload, {
    bool enabled = true,
  }) async {
    _enabled = enabled;
    _owners[owner] = payload;
    if (!supported || !_enabled) return;
    await _flushTopOwner();
  }

  /// 结束指定来源的灵动岛占用；若下层仍有活跃学习会话则无缝切回，否则平滑收起灵动岛。
  static Future<void> clear(
    String owner, {
    bool dismissImmediately = false,
  }) async {
    final removed = _owners.remove(owner);
    if (!supported || removed == null) return;
    if (_owners.isNotEmpty && _enabled) {
      await _flushTopOwner();
      return;
    }
    _lastSignature = null;
    await _endNative(dismissImmediately: dismissImmediately);
  }

  /// 结束全部实时活动（如切换资料档案或重置数据时调用）。
  static Future<void> endAll({bool dismissImmediately = true}) async {
    _owners.clear();
    _lastSignature = null;
    if (!supported) return;
    await _endNative(dismissImmediately: dismissImmediately);
  }

  static Future<void> _flushTopOwner() async {
    if (_owners.isEmpty) return;
    String? bestOwner;
    var bestScore = -1;
    for (final key in _owners.keys) {
      final score = _priority[key] ?? 0;
      if (score >= bestScore) {
        bestScore = score;
        bestOwner = key;
      }
    }
    if (bestOwner == null) return;
    final payload = _owners[bestOwner]!;
    final sig = payload.signature;
    if (_lastSignature == sig) return;
    _lastSignature = sig;
    try {
      await _channel.invokeMethod<void>('startOrUpdate', payload.toMap());
    } catch (_) {
      // 设备不支持 ActivityKit、系统关闭实时活动或无插件测试环境中静默降级。
    }
  }

  static Future<void> _endNative({required bool dismissImmediately}) async {
    try {
      await _channel.invokeMethod<void>('end', {
        'dismissImmediately': dismissImmediately,
      });
    } catch (_) {}
  }
}
