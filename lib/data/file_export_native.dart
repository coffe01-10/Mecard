import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'deck_export.dart';

Future<void> saveBytes(String name, Uint8List bytes) async {
  final safeName = sanitizeExportFileName(name, fallback: 'mecard_export');
  final path = await FilePicker.platform.saveFile(
    dialogTitle: '保存文件',
    fileName: safeName,
    bytes: bytes,
  );
  // Mobile and Web implementations write the bytes themselves. Desktop returns a path.
  if (path != null && !Platform.isAndroid && !Platform.isIOS) {
    await File(path).writeAsBytes(bytes, flush: true);
  }
}
