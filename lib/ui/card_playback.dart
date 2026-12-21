import 'package:flutter/foundation.dart';

/// 录音与文字朗读共用播放归属，避免两种声音重叠。
class CardPlayback {
  static Object? _owner;
  static VoidCallback? _stop;

  static void claim(Object owner, VoidCallback stop) {
    if (_owner != owner) stopCurrent();
    _owner = owner;
    _stop = stop;
  }

  static void release(Object owner) {
    if (_owner == owner) {
      _owner = null;
      _stop = null;
    }
  }

  static void stopCurrent() => _stop?.call();
}
