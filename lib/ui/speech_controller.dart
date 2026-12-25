import 'dart:async';

import 'package:flutter/foundation.dart';

import '../content/speech.dart';
import '../data/diagnostics.dart';
import '../data/speech_engine.dart';
import '../data/speech_engine_native.dart'
    if (dart.library.js_interop) '../data/speech_engine_web.dart'
    as platform;
import 'card_playback.dart';

class CardSpeechController extends ChangeNotifier {
  // 引擎延迟创建，浏览卡片无需初始化系统语音服务。
  CardSpeechController([this._engine]);
  static final instance = CardSpeechController();
  SpeechEngine? _engine;
  Future<void>? _commands;
  int _request = 0;
  Object? owner;
  String? target, error;
  bool loading = false, speaking = false;
  Completer<bool>? _completion;

  void _finish(bool played) {
    if (_completion != null && !_completion!.isCompleted) {
      _completion!.complete(played);
    }
  }

  Future<bool> playClip(
    Object owner,
    String target,
    SpeechUtterance utterance,
  ) {
    final started = toggle(owner, target, utterance);
    final completion = _completion;
    return started.then((_) => completion?.future ?? Future.value(false));
  }

  Future<void> toggle(
    Object owner,
    String target,
    SpeechUtterance utterance,
  ) async {
    if (this.owner == owner && this.target == target && (loading || speaking)) {
      stop();
      return;
    }
    CardPlayback.claim(this, stop);
    _finish(false);
    _completion = Completer<bool>();
    final request = ++_request;
    this.owner = owner;
    this.target = target;
    error = null;
    loading = true;
    speaking = false;
    notifyListeners();
    _commands = (_commands ?? Future<void>.value())
        .then((_) async {
          if (request != _request) return;
          final engine = _engine ??= platform.createSpeechEngine();
          await engine.stop();
          if (request != _request) return;
          await engine.configure(utterance);
          if (request != _request) return;
          loading = false;
          speaking = true;
          notifyListeners();
          unawaited(_speak(engine, utterance.text, request));
        })
        .catchError((Object e, StackTrace stack) => _failed(e, stack, request));
    await _commands;
  }

  Future<void> _speak(SpeechEngine engine, String text, int request) async {
    try {
      // Android TTS 每次输入有长度上限；分段也避免长卡片被截断。
      final chunks = RegExp(
        r'[\s\S]{1,1200}(?:\s|[。！？.!?]|$)|[\s\S]{1,1200}',
        unicode: true,
      ).allMatches(text);
      for (final chunk in chunks) {
        if (request != _request) return;
        await engine.speak(chunk[0]!);
      }
      if (request == _request) {
        speaking = false;
        _finish(true);
        CardPlayback.release(this);
        notifyListeners();
      }
    } catch (e, stack) {
      _failed(e, stack, request);
    }
  }

  void _failed(Object e, StackTrace stack, int request) {
    if (request != _request) return;
    DiagnosticLog.instance.error('朗读卡片', e, stack);
    loading = speaking = false;
    _finish(false);
    error = e is StateError
        ? e.message
        : e is UnsupportedError
        ? e.message
        : '朗读失败，请检查系统语音服务后重试';
    CardPlayback.release(this);
    notifyListeners();
  }

  void stop({Object? owner}) {
    if (owner != null && this.owner != owner) return;
    ++_request;
    _finish(false);
    this.owner = null;
    target = error = null;
    loading = speaking = false;
    CardPlayback.release(this);
    _commands = (_commands ?? Future<void>.value())
        .then((_) async {
          await _engine?.stop();
        })
        .catchError((Object e, StackTrace stack) {
          DiagnosticLog.instance.error('停止卡片朗读', e, stack);
        });
    notifyListeners();
  }
}
