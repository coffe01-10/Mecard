import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../storage_names.dart';

/// Android / iOS 原生负责定时与只读统计待复习数量，应用无需常驻。
abstract final class StudyReminders {
  static const _channel = MethodChannel('mecard/study_reminders');
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  // 档案快速切换时复用同一目录请求，按发起顺序交给 Android 的串行队列。
  static final _directory = getApplicationSupportDirectory();

  static Future<void> configure(String? profileId) async {
    if (!supported) return;
    final directory = await _directory;
    await _channel.invokeMethod<void>('sync', {
      'databasePath': p.join(
        directory.path,
        profileDatabaseFileName(profileId),
      ),
    });
  }

  static Future<void> sync() async {
    if (supported) await _channel.invokeMethod<void>('sync');
  }

  static Future<bool> isAllowed() async =>
      supported && (await _channel.invokeMethod<bool>('isAllowed'))!;

  static Future<bool> requestPermission() async =>
      supported && (await _channel.invokeMethod<bool>('requestPermission'))!;

  static Future<void> openSettings() async {
    if (supported) await _channel.invokeMethod<void>('openSettings');
  }

  static Future<bool> preview() async =>
      supported && (await _channel.invokeMethod<bool>('preview'))!;

  /// 通知 Android / iOS 桌面与锁屏小组件重新统计今日待学张数与热力点阵。
  static Future<void> refreshWidgets() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('refreshWidgets');
    } catch (_) {}
  }
}
