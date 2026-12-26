import 'dart:io';

import 'package:flutter/services.dart';

import 'audio_recorder.dart';

const _recorderChannel = MethodChannel('mecard/audio_recorder');

bool get isAudioRecordingSupported => Platform.isAndroid || Platform.isIOS;

AudioRecorderSession createAudioRecorder() => _NativeAudioRecorderSession();

class _NativeAudioRecorderSession implements AudioRecorderSession {
  bool _recording = false;

  @override
  Future<void> start() async {
    if (!Platform.isAndroid && !Platform.isIOS) {
      throw UnsupportedError('当前桌面平台暂不支持应用内直接录音，请先录好音频后通过文件导入。');
    }
    try {
      final ok = await _recorderChannel.invokeMethod<bool>('start');
      if (ok != true) {
        throw StateError('未获得麦克风权限，无法开始录音');
      }
      _recording = true;
    } on PlatformException catch (e) {
      throw StateError(e.message ?? '无法启动录音（${e.code}）');
    } on MissingPluginException {
      throw UnsupportedError('当前运行环境暂不支持应用内直接录音，请使用音频文件导入。');
    }
  }

  @override
  Future<RecordedAudio?> stop() async {
    if (!_recording) return null;
    _recording = false;
    try {
      final result = await _recorderChannel.invokeMapMethod<String, dynamic>(
        'stop',
      );
      if (result == null) return null;
      final bytes = result['bytes'];
      final fileName = result['fileName'] as String? ?? 'recording.m4a';
      if (bytes is! Uint8List || bytes.isEmpty) return null;
      return RecordedAudio(fileName: fileName, bytes: bytes);
    } on PlatformException catch (e) {
      throw StateError(e.message ?? '保存录音失败（${e.code}）');
    }
  }

  @override
  Future<void> cancel() async {
    if (!_recording) return;
    _recording = false;
    try {
      await _recorderChannel.invokeMethod<void>('cancel');
    } catch (_) {}
  }
}
