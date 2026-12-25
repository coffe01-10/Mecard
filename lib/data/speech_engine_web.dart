import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../content/speech.dart';
import 'speech_engine.dart';

SpeechEngine createSpeechEngine() => _WebSpeechEngine();

class _WebSpeechEngine implements SpeechEngine {
  web.SpeechSynthesisUtterance? _utterance;
  Completer<void>? _completion;

  @override
  Future<void> configure(SpeechUtterance utterance) async {
    final synth = web.window.speechSynthesis;
    var voices = synth.getVoices().toDart;
    // Chromium 首次加载语音列表是异步的；无语音时也要能退出并重试。
    if (voices.isEmpty) {
      final loaded = Completer<void>();
      final listener = ((web.Event _) {
        if (!loaded.isCompleted) loaded.complete();
      }).toJS;
      synth.addEventListener('voiceschanged', listener);
      try {
        await loaded.future.timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
      } finally {
        synth.removeEventListener('voiceschanged', listener);
      }
      voices = synth.getVoices().toDart;
    }
    final language = utterance.resolvedLanguage;
    final available = voices
        .where(
          (v) => v.lang.toLowerCase().startsWith(
            language.split('-').first.toLowerCase(),
          ),
        )
        .toList();
    if (available.isEmpty) {
      throw StateError(
        '浏览器没有${speechLanguageLabel(language)}语音，请检查设备语音包或换用支持系统朗读的浏览器',
      );
    }
    web.SpeechSynthesisVoice? voice;
    for (final name in utterance.voices) {
      voice = available
          .where((v) => v.name == name || v.name == name.replaceAll('_', ' '))
          .firstOrNull;
      if (voice != null) break;
    }
    voice ??=
        available
            .where(
              (v) =>
                  v.lang.toLowerCase() == language.toLowerCase() &&
                  v.localService,
            )
            .firstOrNull ??
        available.where((v) => v.localService).firstOrNull ??
        available.first;
    _utterance = web.SpeechSynthesisUtterance()
      ..lang = language
      ..rate = utterance.rate.clamp(.2, 3)
      ..voice = voice;
  }

  @override
  Future<void> speak(String text) {
    final utterance = _utterance!;
    final completion = _completion = Completer<void>();
    utterance.text = text;
    utterance.onend = ((web.Event _) {
      if (!completion.isCompleted) completion.complete();
    }).toJS;
    utterance.onerror = ((web.Event event) {
      if (!completion.isCompleted) {
        completion.completeError(
          StateError(
            '语音引擎错误：${(event as web.SpeechSynthesisErrorEvent).error}',
          ),
        );
      }
    }).toJS;
    web.window.speechSynthesis.speak(utterance);
    return completion.future;
  }

  @override
  Future<void> stop() async {
    // 每次朗读使用新的 utterance，避免取消后的旧事件影响下一段朗读。
    final utterance = _utterance;
    if (utterance != null) {
      utterance.onend = null;
      utterance.onerror = null;
    }
    if (_completion != null && !_completion!.isCompleted) {
      _completion!.complete();
    }
    _completion = null;
    web.window.speechSynthesis.cancel();
  }
}
