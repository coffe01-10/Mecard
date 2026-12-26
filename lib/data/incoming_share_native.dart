import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'incoming_share.dart';

const _shareChannel = MethodChannel('mecard/incoming_share');
final _controller = StreamController<IncomingSharePayload>.broadcast();
bool _listening = false;

IncomingSharePayload? _parsePayload(Map<dynamic, dynamic>? raw) {
  if (raw == null) return null;
  final kind = raw['kind'] as String?;
  final text = raw['text'] as String?;
  final fileName = raw['fileName'] as String?;
  final bytes = raw['bytes'] is Uint8List ? raw['bytes'] as Uint8List : null;
  return switch (kind) {
    'text' when text != null && text.trim().isNotEmpty => IncomingSharePayload(
      kind: IncomingShareKind.text,
      text: text.trim(),
    ),
    'image' when bytes != null && bytes.isNotEmpty => IncomingSharePayload(
      kind: IncomingShareKind.image,
      fileName: fileName ?? 'shared_image.png',
      bytes: bytes,
    ),
    'deckFile' when bytes != null && bytes.isNotEmpty => IncomingSharePayload(
      kind: IncomingShareKind.deckFile,
      fileName: fileName ?? 'shared.mdeck',
      bytes: bytes,
    ),
    _ => null,
  };
}

void _ensureListener() {
  if (_listening || (!Platform.isAndroid && !Platform.isIOS)) return;
  _listening = true;
  _shareChannel.setMethodCallHandler((call) async {
    if (call.method == 'onShare' && call.arguments is Map) {
      final payload = _parsePayload(call.arguments as Map<dynamic, dynamic>);
      if (payload != null) _controller.add(payload);
    }
  });
}

Stream<IncomingSharePayload> get incomingShareStream {
  _ensureListener();
  return _controller.stream;
}

Future<IncomingSharePayload?> takeInitialShare() async {
  if (!Platform.isAndroid && !Platform.isIOS) return null;
  _ensureListener();
  try {
    final raw = await _shareChannel.invokeMapMethod<String, dynamic>(
      'takeInitial',
    );
    return _parsePayload(raw);
  } catch (_) {
    return null;
  }
}
