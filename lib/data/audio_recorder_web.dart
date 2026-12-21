import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'audio_recorder.dart';

bool get isAudioRecordingSupported => true;

AudioRecorderSession createAudioRecorder() => _WebAudioRecorderSession();

class _WebAudioRecorderSession implements AudioRecorderSession {
  web.MediaStream? _stream;
  web.MediaRecorder? _recorder;
  final _chunks = <web.Blob>[];
  Completer<RecordedAudio?>? _stopCompleter;
  String _mimeType = 'audio/webm';

  void _releaseStream() {
    final stream = _stream;
    _stream = null;
    if (stream != null) {
      for (final track in stream.getTracks().toDart) {
        track.stop();
      }
    }
  }

  @override
  Future<void> start() async {
    final mediaDevices = web.window.navigator.mediaDevices;
    final constraints = web.MediaStreamConstraints(audio: true.toJS);
    final web.MediaStream stream;
    try {
      stream = await mediaDevices.getUserMedia(constraints).toDart;
    } catch (_) {
      throw StateError('无法访问浏览器麦克风，请检查网站权限（需在 HTTPS 或 localhost 下使用）');
    }
    _stream = stream;
    _chunks.clear();
    final recorder = web.MediaRecorder(stream);
    _recorder = recorder;
    _mimeType = recorder.mimeType.isNotEmpty ? recorder.mimeType : 'audio/webm';
    recorder.ondataavailable = ((web.BlobEvent event) {
      if (event.data.size > 0) {
        _chunks.add(event.data);
      }
    }).toJS;
    recorder.onstop = ((web.Event _) {
      unawaited(_finishStop());
    }).toJS;
    recorder.start();
  }

  Future<void> _finishStop() async {
    final completer = _stopCompleter;
    _stopCompleter = null;
    _releaseStream();
    _recorder = null;
    if (completer == null || completer.isCompleted) return;
    try {
      if (_chunks.isEmpty) {
        completer.complete(null);
        return;
      }
      final blob = web.Blob(_chunks.toJS, web.BlobPropertyBag(type: _mimeType));
      _chunks.clear();
      final buffer = await blob.arrayBuffer().toDart;
      final bytes = buffer.toDart.asUint8List();
      final ext = _mimeType.contains('mp4')
          ? 'm4a'
          : _mimeType.contains('ogg')
          ? 'ogg'
          : 'webm';
      final now = DateTime.now();
      final stamp =
          '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
      completer.complete(
        RecordedAudio(fileName: 'recording_$stamp.$ext', bytes: bytes),
      );
    } catch (e) {
      completer.completeError(e);
    }
  }

  @override
  Future<RecordedAudio?> stop() async {
    final recorder = _recorder;
    if (recorder == null) return null;
    final completer = Completer<RecordedAudio?>();
    _stopCompleter = completer;
    recorder.stop();
    return completer.future;
  }

  @override
  Future<void> cancel() async {
    _stopCompleter = null;
    final recorder = _recorder;
    _recorder = null;
    if (recorder != null && recorder.state != 'inactive') {
      try {
        recorder.stop();
      } catch (_) {}
    }
    _chunks.clear();
    _releaseStream();
  }
}
