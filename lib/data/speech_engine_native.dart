import 'dart:async';
import 'dart:io';

import 'package:flutter_tts/flutter_tts.dart';

import '../content/speech.dart';
import 'speech_engine.dart';

SpeechEngine createSpeechEngine() => _NativeSpeechEngine();

class _NativeSpeechEngine implements SpeechEngine {
  final _tts = FlutterTts();
  Completer<void>? _completion;
  bool _iosAudioConfigured = false;

  _NativeSpeechEngine() {
    _tts.setCompletionHandler(_complete);
    _tts.setCancelHandler(_complete);
    _tts.setErrorHandler((message) {
      final completion = _completion;
      _completion = null;
      completion?.completeError(StateError('$message'));
    });
  }

  void _complete() {
    _completion?.complete();
    _completion = null;
  }

  @override
  Future<void> configure(SpeechUtterance utterance) async {
    if (Platform.isLinux) throw UnsupportedError('Linux 暂不支持系统朗读，可播放卡片录音');
    if (Platform.isIOS && !_iosAudioConfigured) {
      _iosAudioConfigured = true;
      await _tts.setSharedInstance(true);
      await _tts.setIosAudioCategory(IosTextToSpeechAudioCategory.playback, [
        IosTextToSpeechAudioCategoryOptions.allowBluetooth,
        IosTextToSpeechAudioCategoryOptions.allowBluetoothA2DP,
        IosTextToSpeechAudioCategoryOptions.mixWithOthers,
        IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
      ], IosTextToSpeechAudioMode.spokenAudio);
    }
    final language = utterance.resolvedLanguage;
    final voices = (await _tts.getVoices as List).cast<Map>();
    final available = voices
        .where(
          (v) => '${v['locale']}'
              .replaceAll('_', '-')
              .toLowerCase()
              .startsWith(language.split('-').first.toLowerCase()),
        )
        .toList();
    if (available.isEmpty) {
      throw StateError(
        '设备没有${speechLanguageLabel(language)}语音，请先在系统中安装该语言的语音包',
      );
    }
    await _tts.setLanguage(language);
    Map? selected;
    for (final name in utterance.voices) {
      selected = available
          .where(
            (v) =>
                '${v['name']}' == name ||
                '${v['name']}' == name.replaceAll('_', ' '),
          )
          .firstOrNull;
      if (selected != null) break;
    }
    // 缺少 Anki 指定音色时使用同语言的系统音色，优先使用离线语音。
    selected ??=
        available
            .where(
              (v) =>
                  '${v['locale']}'.replaceAll('_', '-').toLowerCase() ==
                      language.toLowerCase() &&
                  '${v['network_required']}' != 'true',
            )
            .firstOrNull ??
        available
            .where((v) => '${v['network_required']}' != 'true')
            .firstOrNull ??
        available.first;
    await _tts.setVoice({
      'name': '${selected['name']}',
      'locale': '${selected['locale']}',
    });
    await _tts.setSpeechRate((utterance.rate * .5).clamp(.1, 1));
  }

  @override
  Future<void> speak(String text) async {
    final completion = _completion = Completer<void>();
    await Future.wait<void>([
      completion.future,
      _tts.speak(text).then((result) {
        if (result == 0 && _completion == completion) {
          _completion = null;
          completion.completeError(StateError('系统语音引擎无法开始朗读'));
        }
      }),
    ], eagerError: true);
  }

  @override
  Future<void> stop() async {
    _complete();
    if (!Platform.isLinux) await _tts.stop();
  }
}
