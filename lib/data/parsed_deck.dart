import '../content/external_import.dart';
import '../content/card_syntax.dart';

/// 原生端的卡片逐条从临时文件读取，避免整副牌组常驻内存。
class ParsedDeck {
  const ParsedDeck(this.content, this.count, this.entries);
  final ExternalImport content;
  final int count;
  final Stream<ImportEntry> Function() entries;
}
