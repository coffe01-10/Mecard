import 'markdown_import.dart';

/// 当前运行平台是否支持按本地路径直接重读笔记文件或扫描目录。
bool get canDirectSyncLocalNotes => false;

/// 扫描本地文件夹下的全部 Markdown 文件路径（Web 端返回空列表）。
Future<List<String>> scanLocalMarkdownFolder(String folderPath) async =>
    const [];

/// 批量读取并解析多个本地 Markdown 文件（Web 端不可用）。
Future<MarkdownImportResult> parseLocalMarkdownFiles(
  List<String> filePaths, {
  String title = 'Markdown 笔记',
  MarkdownImportOptions options = const MarkdownImportOptions(),
}) async {
  throw UnsupportedError('浏览器沙盒无法直接读取本地路径，请重新选择 .md 文件进行增量同步。');
}
