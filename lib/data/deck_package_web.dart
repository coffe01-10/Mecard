import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../content/external_import.dart';
import 'anki_import.dart';
import 'import_control.dart';
import 'parsed_deck.dart';

/// Web 端无本地文件路径流式读取，调用方直接走字节解析。
Future<ExternalImport> readApkgFile(
  String path, {
  required ImportControl control,
  void Function(double)? onProgress,
}) => throw UnsupportedError('Web 端不支持按本地路径流式读取 .apkg');

class DeckPackage {
  DeckPackage(this.bytes);
  final Uint8List bytes;
  Future<ParsedDeck> read(
    ImportControl control,
    void Function(double) onProgress,
  ) async {
    final content = await readApkgArchive(
      ZipDecoder().decodeBytes(bytes),
      control: control,
      onProgress: onProgress,
    );
    return ParsedDeck(
      content,
      content.entries.length,
      () => Stream.fromIterable(content.entries),
    );
  }

  Future<void> dispose() async {}
}
