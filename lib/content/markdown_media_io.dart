import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;

/// 按相对路径或附件名读取本地图片字节的回调；找不到或不支持时返回 null。
typedef LocalMediaReader = Future<({String name, Uint8List bytes})?> Function(
  String reference,
);

const _maxImageBytes = 25 * 1024 * 1024;
const _attachmentDirs = [
  'attachments',
  'Attachments',
  'assets',
  'Assets',
  'images',
  'Images',
  'media',
  '_resources',
];

/// 基于原生端 Markdown 文件路径创建本地图片读取器。
/// 在所选笔记目录或其 Obsidian Vault 内读取图片。
LocalMediaReader? createLocalMarkdownMediaReader(String? markdownFilePath) {
  final trimmed = markdownFilePath?.trim() ?? '';
  if (trimmed.isEmpty) return null;
  final baseDir = p.dirname(p.absolute(trimmed));
  final vaultRoot = _findObsidianVaultRoot(baseDir);
  final root = vaultRoot ?? baseDir;
  String? resolvedRoot;
  final refCache = <String, ({String name, Uint8List bytes})?>{};
  final realPathCache = <String, ({String name, Uint8List bytes})?>{};

  return (String reference) async {
    final cleaned = _normalizeReference(reference);
    if (cleaned.isEmpty) return null;
    if (refCache.containsKey(cleaned)) return refCache[cleaned];
    final lower = cleaned.toLowerCase();
    if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('data:')) {
      return null;
    }

    final candidates = <String>[
      if (p.isAbsolute(cleaned)) cleaned,
      p.normalize(p.join(baseDir, cleaned)),
      for (final dir in _attachmentDirs)
        p.normalize(p.join(baseDir, dir, cleaned)),
      if (vaultRoot != null) ...[
        p.normalize(p.join(vaultRoot, cleaned)),
        for (final dir in _attachmentDirs)
          p.normalize(p.join(vaultRoot, dir, cleaned)),
      ],
    ];

    final tried = <String>{};
    for (final candidate in candidates) {
      if (!tried.add(candidate) || !p.isWithin(root, candidate)) continue;
      try {
        if (!await File(candidate).exists()) continue;
        final allowed = resolvedRoot ??= await Directory(root)
            .resolveSymbolicLinks();
        final realPath = await File(candidate).resolveSymbolicLinks();
        if (!p.isWithin(allowed, realPath)) continue;
        if (realPathCache.containsKey(realPath)) {
          final cached = realPathCache[realPath];
          refCache[cleaned] = cached;
          return cached;
        }
        final file = File(realPath);
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file ||
            stat.size <= 0 ||
            stat.size > _maxImageBytes) {
          realPathCache[realPath] = null;
          continue;
        }
        final bytes = await file.readAsBytes();
        if (await _isSupportedImage(bytes)) {
          final loaded = (name: p.basename(candidate), bytes: bytes);
          realPathCache[realPath] = loaded;
          refCache[cleaned] = loaded;
          return loaded;
        }
        realPathCache[realPath] = null;
      } on FileSystemException {
        continue;
      }
    }
    refCache[cleaned] = null;
    return null;
  };
}

Future<bool> _isSupportedImage(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final image = await ui.ImageDescriptor.encoded(buffer);
    image.dispose();
    return true;
  } on Exception {
    return false;
  } finally {
    buffer.dispose();
  }
}

String _normalizeReference(String raw) {
  var value = raw.trim();
  if (value.startsWith('<') && value.endsWith('>') && value.length >= 2) {
    value = value.substring(1, value.length - 1).trim();
  }
  final hash = value.indexOf('#');
  if (hash >= 0) value = value.substring(0, hash);
  final query = value.indexOf('?');
  if (query >= 0) value = value.substring(0, query);
  try {
    value = Uri.decodeFull(value);
  } catch (_) {}
  return value.trim();
}

String? _findObsidianVaultRoot(String startDir) {
  var current = Directory(startDir);
  for (var depth = 0; depth < 8; depth++) {
    if (Directory(p.join(current.path, '.obsidian')).existsSync()) {
      return current.path;
    }
    final parent = current.parent;
    if (parent.path == current.path) break;
    current = parent;
  }
  return null;
}
