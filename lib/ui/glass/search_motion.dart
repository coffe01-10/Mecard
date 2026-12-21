import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

/// 搜索胶囊展开与收回单帧状态快照。
@immutable
class SearchFrame {
  const SearchFrame({
    required this.fieldGrowth,
    required this.fieldOpacity,
    required this.titleOpacity,
    required this.actionsOpacity,
    required this.contentOpacity,
    required this.glyphOpacity,
    required this.cancelOpacity,
    required this.cancelScale,
  });

  static const closed = SearchFrame(
    fieldGrowth: 0,
    fieldOpacity: 0,
    titleOpacity: 1,
    actionsOpacity: 1,
    contentOpacity: 0,
    glyphOpacity: 1,
    cancelOpacity: 0,
    cancelScale: 0.72,
  );

  static const open = SearchFrame(
    fieldGrowth: 1,
    fieldOpacity: 1,
    titleOpacity: 0,
    actionsOpacity: 0,
    contentOpacity: 1,
    glyphOpacity: 0,
    cancelOpacity: 1,
    cancelScale: 1,
  );

  final double fieldGrowth;
  final double fieldOpacity;
  final double titleOpacity;
  final double actionsOpacity;
  final double contentOpacity;
  final double glyphOpacity;
  final double cancelOpacity;
  final double cancelScale;
}

class _SearchFrameChannel extends Animatable<double> {
  const _SearchFrameChannel(this.motion, this.selector);

  final SearchMotion motion;
  final double Function(SearchFrame frame) selector;

  @override
  double transform(double t) => selector(motion.frame);
}

/// 驱动牌组顶栏搜索按钮平滑展开为胶囊输入框的动画控制器。
///
/// 基于单一标准 [AnimationController]，支持中途随时反向打断、平滑过渡，
/// 并在减少动态效果开启时自动降级为无位移的柔和淡入淡出。
class SearchMotion {
  SearchMotion(TickerProvider vsync)
    : _controller = AnimationController(
        vsync: vsync,
        duration: _openDuration,
        reverseDuration: _closeDuration,
      );

  static const _openDuration = Duration(milliseconds: 280);
  static const _closeDuration = Duration(milliseconds: 230);
  static const _reducedDuration = Duration(milliseconds: 140);

  final AnimationController _controller;
  bool _targetOpen = false;
  bool _reduced = false;

  Listenable get listenable => _controller;

  bool get isAnimating => _controller.isAnimating;

  SearchFrame get frame {
    final v = _controller.value.clamp(0.0, 1.0);
    if (!_controller.isAnimating) {
      return v >= 0.5 ? SearchFrame.open : SearchFrame.closed;
    }
    if (_reduced) {
      final p = Curves.easeOutCubic.transform(v);
      return SearchFrame(
        fieldGrowth: _targetOpen ? 1.0 : 0.0,
        fieldOpacity: p,
        titleOpacity: 1.0 - p,
        actionsOpacity: 1.0 - p,
        contentOpacity: p,
        glyphOpacity: 1.0 - p,
        cancelOpacity: p,
        cancelScale: 1.0,
      );
    }

    final opening = _controller.status != AnimationStatus.reverse;
    final growth = opening
        ? Curves.easeOutCubic.transform(v)
        : Curves.easeInOutCubic.transform(v);
    final titleOut = _band(v, 0.0, 0.36);
    final actionsOut = _band(v, 0.0, 0.38);
    final contentIn = opening ? _band(v, 0.28, 0.86) : _band(v, 0.65, 1.0);
    final cancelIn = opening ? _band(v, 0.32, 0.92) : _band(v, 0.35, 0.90);
    final cancelScale = lerpDouble(
      0.72,
      1.0,
      opening
          ? Curves.easeOutBack.transform(cancelIn).clamp(0.0, 1.06)
          : Curves.easeInCubic.transform(cancelIn),
    )!;

    return SearchFrame(
      fieldGrowth: growth,
      fieldOpacity: _band(v, 0.0, 0.22),
      titleOpacity: 1.0 - titleOut,
      actionsOpacity: 1.0 - actionsOut,
      contentOpacity: contentIn,
      glyphOpacity: 1.0 - _band(v, 0.0, 0.25),
      cancelOpacity: cancelIn,
      cancelScale: cancelScale,
    );
  }

  static double _band(double value, double start, double end) {
    if (end <= start) return value >= end ? 1.0 : 0.0;
    return ((value - start) / (end - start)).clamp(0.0, 1.0);
  }

  Animation<double> drive(double Function(SearchFrame frame) selector) =>
      _controller.drive(_SearchFrameChannel(this, selector));

  void addStatusListener(AnimationStatusListener listener) =>
      _controller.addStatusListener(listener);

  void moveTo({required bool open, bool reduceMotion = false}) {
    _targetOpen = open;
    _reduced = reduceMotion;
    _controller.duration = reduceMotion ? _reducedDuration : _openDuration;
    _controller.reverseDuration = reduceMotion
        ? _reducedDuration
        : _closeDuration;
    if (open) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  void jumpTo({required bool open}) {
    _targetOpen = open;
    _controller.value = open ? 1.0 : 0.0;
  }

  void dispose() => _controller.dispose();
}
