import 'dart:typed_data';

import 'audio_recorder_native.dart'
    if (dart.library.js_interop) 'audio_recorder_web.dart'
    as platform;

/// 应用内直接录制的音频文件结果。
class RecordedAudio {
  const RecordedAudio({required this.fileName, required this.bytes});

  final String fileName;
  final Uint8List bytes;
}

/// 跨平台录音会话抽象（Android 原生 MediaRecorder / Web 浏览器 MediaRecorder）。
abstract class AudioRecorderSession {
  static bool get isSupported => platform.isAudioRecordingSupported;

  static AudioRecorderSession create() => platform.createAudioRecorder();

  Future<void> start();
  Future<RecordedAudio?> stop();
  Future<void> cancel();
}
