import 'dart:io';

import 'package:path/path.dart' as p;

import 'card_syntax.dart';
import 'markdown_import.dart';
import 'markdown_media.dart';

/// 原生端（桌面与移动端）支持直接重读已关联的本地笔记文件或目录。
bool get canDirectSyncLocalNotes => true;

const _ignoredDirNames = {'.obsidian', '.git', '.trash', 'node_modules'};

bool _isMarkdownPath(String path) {
  final ext = p.extension(path).toLowerCase();
  return ext == '.md' || ext == '.markdown';
}

/// 递归扫描本地笔记目录，按路径排序返回全部 `.md` / `.markdown` 文件，自动跳过隐藏与 `.obsidian` 目录。
Future<List<String>> scanLocalMarkdownFolder(String folderPath) async {
  final trimmed = folderPath.trim();
  if (trimmed.isEmpty) return const [];
  final root = Directory(trimmed);
  if (!await root.exists()) return const [];
  final files = <String>[];

  Future<void> walk(Directory dir, int depth) async {
    if (depth > 10) return;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        final name = p.basename(entity.path);
        if (name.startsWith('.') || _ignoredDirNames.contains(name)) continue;
        if (entity is Directory) {
          await walk(entity, depth + 1);
        } else if (entity is File && _isMarkdownPath(entity.path)) {
          files.add(entity.path);
        }
      }
    } on FileSystemException {
      // 跳过无权限访问的子目录。
    }
  }

  await walk(root, 0);
  files.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return files;
}

/// 依次只读解析多个本地 Markdown 文件并合并为单份 [MarkdownImportResult]，
/// 完整保留每张卡独立的 [NoteSource]（文件名、绝对路径、标题、锚点与指纹）及本地相对图片。
Future<MarkdownImportResult> parseLocalMarkdownFiles(
  List<String> filePaths, {
  String title = 'Markdown 笔记',
  MarkdownImportOptions options = const MarkdownImportOptions(),
}) async {
  final uniquePaths = <String>[];
  final seen = <String>{};
  for (final raw in filePaths) {
    final normalized = p.normalize(raw.trim());
    if (normalized.isNotEmpty && seen.add(normalized)) {
      uniquePaths.add(normalized);
    }
  }

  final entries = <MarkdownCardEntry>[];
  final mediaById = <String, ImportMedia>{};
  final warnings = <String>[];
  final docTags = <String>{};
  var readableCount = 0;

  for (final filePath in uniquePaths) {
    final file = File(filePath);
    if (!await file.exists()) {
      warnings.add('未能找到原笔记文件：$filePath');
      continue;
    }
    try {
      final bytes = await file.readAsBytes();
      final text = decodeImportBytes(bytes);
      readableCount++;
      final result = await parseMarkdownNotes(
        text,
        fileName: p.basename(filePath),
        filePath: filePath,
        options: options,
        localMediaReader: createLocalMarkdownMediaReader(filePath),
      );
      entries.addAll(result.entries);
      for (final m in result.media) {
        mediaById.putIfAbsent(m.id, () => m);
      }
      for (final w in result.warnings) {
        final labeled = uniquePaths.length > 1
            ? '${p.basename(filePath)}：$w'
            : w;
        if (!warnings.contains(labeled)) warnings.add(labeled);
      }
      docTags.addAll(result.documentTags);
    } catch (e) {
      warnings.add('读取笔记失败（${p.basename(filePath)}）：$e');
    }
  }

  if (readableCount == 0 && uniquePaths.isNotEmpty) {
    throw const FormatException('关联的本地笔记文件均不存在或无法读取，请检查路径或重新绑定目录');
  }

  final displayName = uniquePaths.length == 1
      ? p.basename(uniquePaths.first)
      : '$readableCount 个 Markdown 文件';
  return MarkdownImportResult(
    title: title,
    entries: entries,
    media: mediaById.values.toList(),
    warnings: warnings,
    fileName: displayName,
    filePath: uniquePaths.length == 1 ? uniquePaths.first : '',
    documentTags: docTags.toList(),
  );
}
