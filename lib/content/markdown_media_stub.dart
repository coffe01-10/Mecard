import 'dart:typed_data';

/// 按相对路径或附件名读取本地图片字节的回调；找不到或不支持时返回 null。
typedef LocalMediaReader = Future<({String name, Uint8List bytes})?> Function(
  String reference,
);

/// Web 或无本地文件系统访问能力时返回 null。
LocalMediaReader? createLocalMarkdownMediaReader(String? markdownFilePath) =>
    null;
