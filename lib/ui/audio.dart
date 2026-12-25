import 'dart:async';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import 'glass/adaptive_controls.dart';
import '../data/app_store.dart';
import '../data/diagnostics.dart';
import 'card_playback.dart';
import 'glass/compat.dart' show GlassContext;
import 'glass/liquid_glass.dart';

/// 同一时间只播放一段卡片音频；切卡或导航会取消尚在读取的音频。
class CardAudioController extends ChangeNotifier {
  AudioPlayer? _player;
  final _subscriptions = <StreamSubscription>[];
  int _request = 0;
  Completer<bool>? _completion;
  String? id, error;
  bool loading = false;
  PlayerState state = PlayerState.stopped;
  Duration position = Duration.zero, duration = Duration.zero;

  static void stopCurrent() => CardPlayback.stopCurrent();

  void _finish(bool played) {
    if (_completion != null && !_completion!.isCompleted) {
      _completion!.complete(played);
    }
  }

  Future<bool> playClip({
    required String mediaId,
    required String label,
    required AppStore store,
    Uint8List? pending,
  }) {
    stop();
    final started = toggle(
      mediaId: mediaId,
      label: label,
      store: store,
      pending: pending,
    );
    final completion = _completion;
    return started.then((_) => completion?.future ?? Future.value(false));
  }

  AudioPlayer _createPlayer() {
    final player = AudioPlayer();
    player.positionUpdater = TimerPositionUpdater(
      interval: const Duration(milliseconds: 200),
      getPosition: player.getCurrentPosition,
    );
    _subscriptions.addAll([
      player.onPlayerComplete.listen((_) {
        _finish(true);
        CardPlayback.release(this);
      }, onError: _failed),
      player.onPlayerStateChanged.listen((value) {
        state = value;
        notifyListeners();
      }),
      player.onDurationChanged.listen((value) {
        duration = value;
        notifyListeners();
      }, onError: _failed),
      player.onPositionChanged.listen((value) {
        position = value;
        notifyListeners();
      }, onError: _failed),
    ]);
    return player;
  }

  Future<void> toggle({
    required String mediaId,
    required String label,
    required AppStore store,
    Uint8List? pending,
  }) async {
    if (loading && id == mediaId) return;
    CardPlayback.claim(this, stop);
    final request = ++_request;
    error = null;
    try {
      if (id == mediaId && state == PlayerState.playing) {
        await _player!.pause();
        return;
      }
      if (id == mediaId && state == PlayerState.paused) {
        await _player!.resume();
        return;
      }
      id = mediaId;
      _finish(false);
      _completion = Completer<bool>();
      loading = true;
      position = duration = Duration.zero;
      notifyListeners();
      await _player?.stop();
      final file = pending == null ? await store.mediaFile(mediaId) : null;
      // 读取媒体期间切卡或退出时，不允许旧卡片在后台开始播放。
      if (request != _request) return;
      final bytes = pending ?? file?.bytes;
      if (bytes == null) {
        throw const FormatException('音频文件缺失，请重新导入包含媒体的牌组');
      }
      final player = _player ??= _createPlayer();
      await player.play(
        BytesSource(bytes, mimeType: _mimeType(file?.name ?? label)),
      );
    } catch (e, stack) {
      if (request == _request) _failed(e, stack);
    } finally {
      if (request == _request) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> seek(double milliseconds) async {
    final request = _request;
    try {
      await _player?.seek(Duration(milliseconds: milliseconds.round()));
    } catch (e, stack) {
      if (request == _request) _failed(e, stack);
    }
  }

  void _failed(Object e, StackTrace stack) {
    DiagnosticLog.instance.error('播放卡片音频', e, stack);
    error = e is FormatException ? e.message : '音频无法播放，请检查文件格式后重试';
    loading = false;
    state = PlayerState.stopped;
    _finish(false);
    notifyListeners();
  }

  void stop() {
    ++_request;
    _finish(false);
    CardPlayback.release(this);
    id = null;
    loading = false;
    state = PlayerState.stopped;
    position = duration = Duration.zero;
    if (_player != null) unawaited(_player!.stop().catchError(_logStopError));
    notifyListeners();
  }

  static void _logStopError(Object error, StackTrace stack) =>
      DiagnosticLog.instance.error('停止卡片音频', error, stack);

  @override
  void dispose() {
    ++_request;
    _finish(false);
    CardPlayback.release(this);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    if (_player != null) {
      unawaited(_player!.dispose().catchError(_logStopError));
    }
    super.dispose();
  }
}

String? _mimeType(String name) => switch (name.split('.').last.toLowerCase()) {
  'mp3' => 'audio/mpeg',
  'wav' => 'audio/wav',
  'ogg' || 'oga' || 'opus' => 'audio/ogg',
  'm4a' || 'mp4' => 'audio/mp4',
  'aac' => 'audio/aac',
  'flac' => 'audio/flac',
  'webm' => 'audio/webm',
  'amr' => 'audio/amr',
  _ => null,
};

class CardAudioNavigationObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      CardAudioController.stopCurrent();
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      CardAudioController.stopCurrent();
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      CardAudioController.stopCurrent();
}

class CardAudioClip extends StatelessWidget {
  const CardAudioClip({
    super.key,
    required this.controller,
    required this.id,
    required this.label,
    required this.store,
    required this.interactive,
    this.pending,
    this.onInteraction,
  });
  final CardAudioController controller;
  final String id, label;
  final AppStore store;
  final bool interactive;
  final Uint8List? pending;
  final VoidCallback? onInteraction;

  String _time(Duration value) {
    final seconds = value.inSeconds;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final active = controller.id == id;
      final loading = active && controller.loading;
      final playing = active && controller.state == PlayerState.playing;
      final duration = active ? controller.duration : Duration.zero;
      final position = active ? controller.position : Duration.zero;
      final error = active ? controller.error : null;
      final title = label.isEmpty ? '音频' : label;
      final glass = LiquidGlassScope.of(context);
      final showProgress =
          active &&
          (playing || duration > Duration.zero || position > Duration.zero);
      final shape = RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(24),
      );
      final card = Material(
        color: glass ? Colors.transparent : colors.surfaceContainerLow,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.fromLTRB(10, 8, 14, showProgress ? 4 : 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  IconButton.filledTonal(
                    tooltip: '${playing ? '暂停' : '播放'} $title',
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(40),
                      fixedSize: const Size.square(40),
                      padding: EdgeInsets.zero,
                    ),
                    onPressed: !interactive || loading
                        ? null
                        : () {
                            onInteraction?.call();
                            controller.toggle(
                              mediaId: id,
                              label: title,
                              store: store,
                              pending: pending,
                            );
                          },
                    icon: loading
                        ? const SizedBox.square(
                            dimension: 20,
                            child: AppProgress(
                              CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : Icon(
                            playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 22,
                          ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                  ),
                  if (duration > Duration.zero || active) ...[
                    const SizedBox(width: 8),
                    Text(
                      active && duration > Duration.zero
                          ? '${_time(position)} / ${_time(duration)}'
                          : _time(duration),
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
              AnimatedSize(
                duration: context.motionDuration(
                  const Duration(milliseconds: 180),
                ),
                curve: Curves.easeOutCubic,
                child: showProgress
                    ? AppSlider(
                        label: _time(position),
                        value: position.inMilliseconds.toDouble().clamp(
                          0,
                          duration.inMilliseconds.toDouble(),
                        ),
                        max: duration.inMilliseconds > 0
                            ? duration.inMilliseconds.toDouble()
                            : 1,
                        onChanged:
                            interactive &&
                                active &&
                                !loading &&
                                duration > Duration.zero
                            ? controller.seek
                            : null,
                      )
                    : const SizedBox.shrink(),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 4, 4, 4),
                  child: Text(
                    error,
                    style: TextStyle(color: colors.error, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: glass
            ? LiquidGlass(
                style: LiquidGlassScope.controlStyleOf(context),
                borderRadius: BorderRadius.circular(24),
                child: card,
              )
            : card,
      );
    },
  );
}
