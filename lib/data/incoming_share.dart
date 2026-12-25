import 'dart:async';
import 'dart:typed_data';

import 'incoming_share_native.dart'
    if (dart.library.js_interop) 'incoming_share_web.dart'
    as platform;

/// 从系统分享菜单、选中文字菜单或文件打开传给 Mecard 的载荷类型。
enum IncomingShareKind { text, image, deckFile }

class IncomingSharePayload {
  const IncomingSharePayload({
    required this.kind,
    this.text,
    this.fileName,
    this.bytes,
  });

  final IncomingShareKind kind;
  final String? text;
  final String? fileName;
  final Uint8List? bytes;
}

/// 监听系统级快速收集（Android ACTION_SEND / ACTION_PROCESS_TEXT / ACTION_VIEW）。
class IncomingShareService {
  IncomingShareService._();
  static final instance = IncomingShareService._();

  Stream<IncomingSharePayload> get stream => platform.incomingShareStream;

  Future<IncomingSharePayload?> takeInitial() => platform.takeInitialShare();
}
