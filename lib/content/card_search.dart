import '../algorithms/fsrs6.dart';
import '../domain/entities.dart';
import 'card_syntax.dart';

class NumericComparison {
  const NumericComparison(this.op, this.value);
  final String op; // >, >=, <, <=, =
  final double value;

  bool matches(double actual) => switch (op) {
    '>' => actual > value,
    '>=' => actual >= value,
    '<' => actual < value,
    '<=' => actual <= value,
    _ => (actual - value).abs() < 1e-6,
  };
}

/// 解析后的结构化搜索查询条件，兼容普通关键词与 Anki 风格高级检索语法。
/// 支持：`tag:xxx`、`-tag:xxx`、`deck:xxx`、`chapter:xxx`、`flag:1..5` / `flag:red`、
/// `is:due|new|active|paused|library|buried|favorite|leech`、`prop:d>7`、`prop:s>=30`、`added:7`。
class ParsedSearchQuery {
  const ParsedSearchQuery({
    this.textTerms = const [],
    this.includeTags = const [],
    this.excludeTags = const [],
    this.deckTerms = const [],
    this.chapterTerms = const [],
    this.flags = const {},
    this.isConditions = const {},
    this.notIsConditions = const {},
    this.difficultyFilters = const [],
    this.stabilityFilters = const [],
    this.addedWithinDays,
  });

  final List<String> textTerms;
  final List<String> includeTags;
  final List<String> excludeTags;
  final List<String> deckTerms;
  final List<String> chapterTerms;
  final Set<int> flags;
  final Set<String> isConditions;
  final Set<String> notIsConditions;
  final List<NumericComparison> difficultyFilters;
  final List<NumericComparison> stabilityFilters;
  final int? addedWithinDays;

  bool get hasStructuredFilters =>
      includeTags.isNotEmpty ||
      excludeTags.isNotEmpty ||
      deckTerms.isNotEmpty ||
      chapterTerms.isNotEmpty ||
      flags.isNotEmpty ||
      isConditions.isNotEmpty ||
      notIsConditions.isNotEmpty ||
      difficultyFilters.isNotEmpty ||
      stabilityFilters.isNotEmpty ||
      addedWithinDays != null;

  bool get isEmpty => textTerms.isEmpty && !hasStructuredFilters;
}

const _flagNameToInt = <String, int>{
  '0': 0,
  'none': 0,
  '1': 1,
  'red': 1,
  '红': 1,
  '2': 2,
  'orange': 2,
  '橙': 2,
  '3': 3,
  'green': 3,
  '绿': 3,
  '4': 4,
  'blue': 4,
  '蓝': 4,
  '5': 5,
  'purple': 5,
  '紫': 5,
};

String quoteSearchValue(String value) =>
    '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

/// 保留查询词的原始写法，供编辑查询时追加或移除条件。
Iterable<String> searchQueryTokens(String raw) =>
    _tokenizeQuery(raw, preserveQuotes: true);

final _searchWhitespaceRe = RegExp(r'\s');
final _searchPropRe = RegExp(
  r'^(d|difficulty|s|stability)(>=|<=|>|<|=)(\d+(?:\.\d+)?)$',
  caseSensitive: false,
);

Iterable<String> _tokenizeQuery(
  String raw, {
  bool preserveQuotes = false,
}) sync* {
  final buf = StringBuffer();
  var inQuote = false;
  for (var i = 0; i < raw.length; i++) {
    final ch = raw[i];
    if (inQuote &&
        ch == r'\' &&
        i + 1 < raw.length &&
        (raw[i + 1] == '"' || raw[i + 1] == r'\')) {
      if (preserveQuotes) buf.write(ch);
      buf.write(raw[++i]);
    } else if (ch == '"') {
      inQuote = !inQuote;
      if (preserveQuotes) buf.write(ch);
    } else if (!inQuote && _searchWhitespaceRe.hasMatch(ch)) {
      if (buf.isNotEmpty) {
        yield buf.toString();
        buf.clear();
      }
    } else {
      buf.write(ch);
    }
  }
  if (buf.isNotEmpty) yield buf.toString();
}

ParsedSearchQuery parseSearchQuery(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const ParsedSearchQuery();
  final textTerms = <String>[];
  final includeTags = <String>[];
  final excludeTags = <String>[];
  final deckTerms = <String>[];
  final chapterTerms = <String>[];
  final flags = <int>{};
  final isConditions = <String>{};
  final notIsConditions = <String>{};
  final difficultyFilters = <NumericComparison>[];
  final stabilityFilters = <NumericComparison>[];
  int? addedWithinDays;

  for (final token in _tokenizeQuery(trimmed)) {
    final neg = token.startsWith('-') && token.length > 1;
    final body = neg ? token.substring(1) : token;
    final colon = body.indexOf(':');
    if (colon <= 0 || colon == body.length - 1) {
      textTerms.add(token);
      continue;
    }
    final key = body.substring(0, colon).toLowerCase();
    final val = body.substring(colon + 1);
    final lowerVal = val.toLowerCase();
    switch (key) {
      case 'tag':
        (neg ? excludeTags : includeTags).add(val);
      case 'deck':
        deckTerms.add(lowerVal);
      case 'chapter':
        chapterTerms.add(lowerVal);
      case 'flag':
        final parsedFlag = _flagNameToInt[lowerVal];
        if (parsedFlag != null) {
          flags.add(parsedFlag);
        } else {
          textTerms.add(token);
        }
      case 'is':
        if ({
          'due',
          'new',
          'active',
          'paused',
          'library',
          'buried',
          'favorite',
          'fav',
          'leech',
        }.contains(lowerVal)) {
          final normalized = lowerVal == 'fav' ? 'favorite' : lowerVal;
          (neg ? notIsConditions : isConditions).add(normalized);
        } else {
          textTerms.add(token);
        }
      case 'prop':
        final m = _searchPropRe.firstMatch(lowerVal);
        final parsed = m == null ? null : double.tryParse(m[3]!);
        if (m != null && parsed != null && parsed.isFinite) {
          final cmp = NumericComparison(m[2]!, parsed);
          if (m[1]!.startsWith('d')) {
            difficultyFilters.add(cmp);
          } else {
            stabilityFilters.add(cmp);
          }
        } else {
          textTerms.add(token);
        }
      case 'added':
        final days = int.tryParse(val);
        if (days != null && days >= 0) {
          // 限制天数上限，防止 `added:999999999999` 导致 Duration / DateTime 溢出。
          addedWithinDays = days.clamp(0, 36500);
        } else {
          textTerms.add(token);
        }
      default:
        textTerms.add(token);
    }
  }

  return ParsedSearchQuery(
    textTerms: textTerms,
    includeTags: includeTags,
    excludeTags: excludeTags,
    deckTerms: deckTerms,
    chapterTerms: chapterTerms,
    flags: flags,
    isConditions: isConditions,
    notIsConditions: notIsConditions,
    difficultyFilters: difficultyFilters,
    stabilityFilters: stabilityFilters,
    addedWithinDays: addedWithinDays,
  );
}

/// 标准化层级标签分隔符（统一支持 `/` 与 `::`）。
String normalizeTagPath(String tag) => tag.trim().replaceAll('::', '/');

/// 判断卡片标签集合是否命中某个层级标签前缀（如选 `数学/高数` 会命中 `数学/高数` 和 `数学/高数/积分`）。
bool matchesHierarchicalTag(List<String> cardTags, String filterTag) {
  final target = normalizeTagPath(filterTag).toLowerCase();
  if (target.isEmpty) return true;
  final prefix = '$target/';
  for (final raw in cardTags) {
    final norm = normalizeTagPath(raw).toLowerCase();
    if (norm == target || norm.startsWith(prefix)) return true;
  }
  return false;
}

/// 从扁平标签列表提取层级树状展示顺序（补充虚拟父节点与缩进深度）。
List<({String tag, String label, int depth})> buildHierarchicalTagMenu(
  List<String> tags,
) {
  final seen = <String>{};
  final paths = <String>[];
  for (final raw in tags) {
    final norm = normalizeTagPath(raw);
    if (norm.isEmpty) continue;
    final parts = norm.split('/').where((s) => s.isNotEmpty).toList();
    for (var i = 1; i <= parts.length; i++) {
      final path = parts.sublist(0, i).join('/');
      if (seen.add(path)) paths.add(path);
    }
  }
  paths.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return [
    for (final path in paths)
      (
        tag: path,
        label: path.split('/').last,
        depth: path.split('/').length - 1,
      ),
  ];
}

/// 判断单张卡片是否满足结构化搜索条件。
/// 当调用方已持有 SQLite 预计算的 [searchText] 时直接复用，避免重跑语法解析。
bool matchesStructuredCard(
  StudyCard card,
  ParsedSearchQuery query, {
  required Map<String, DeckData> decksById,
  required DateTime now,
  required DateTime studyDayEndAt,
  String? searchText,
}) {
  for (final tag in query.includeTags) {
    if (!matchesHierarchicalTag(card.tags, tag)) return false;
  }
  for (final tag in query.excludeTags) {
    if (matchesHierarchicalTag(card.tags, tag)) return false;
  }
  if (query.deckTerms.isNotEmpty) {
    final deckName = (decksById[card.deckId]?.name ?? '').toLowerCase();
    for (final term in query.deckTerms) {
      if (!deckName.contains(term)) return false;
    }
  }
  if (query.chapterTerms.isNotEmpty) {
    final chapter = card.chapter.toLowerCase();
    for (final term in query.chapterTerms) {
      if (!chapter.contains(term)) return false;
    }
  }
  if (query.flags.isNotEmpty && !query.flags.contains(card.flag)) {
    return false;
  }

  bool checkIs(String cond) => switch (cond) {
    'due' =>
      card.plan == 'active' &&
          !card.scheduledAsNew &&
          card.dueAt != null &&
          card.dueAt!.isBefore(studyDayEndAt) &&
          !card.isBuriedAt(now),
    'new' => card.firstLearned == null && card.state == null,
    'active' => card.plan == 'active',
    'paused' => card.plan == 'paused',
    'library' => card.plan == 'library',
    'buried' => card.isBuriedAt(now),
    'favorite' => card.favorite,
    'leech' => card.tags.contains(leechTag),
    _ => false,
  };

  for (final cond in query.isConditions) {
    if (!checkIs(cond)) return false;
  }
  for (final cond in query.notIsConditions) {
    if (checkIs(cond)) return false;
  }

  if (query.difficultyFilters.isNotEmpty || query.stabilityFilters.isNotEmpty) {
    final mem = MemoryState.read(card.state);
    if (mem == null) return false;
    for (final f in query.difficultyFilters) {
      if (!f.matches(mem.difficulty)) return false;
    }
    for (final f in query.stabilityFilters) {
      if (!f.matches(mem.stability)) return false;
    }
  }

  if (query.addedWithinDays != null) {
    final safeDays = query.addedWithinDays!.clamp(0, 36500);
    final cutoff = now.subtract(Duration(days: safeDays));
    if (card.createdAt.isBefore(cutoff)) return false;
  }

  if (query.textTerms.isNotEmpty) {
    final haystack = searchText != null
        ? '${searchText.toLowerCase()} ${card.tags.join(' ').toLowerCase()} ${card.chapter.toLowerCase()}'
        : '${CardSyntaxParser().parse(card.source).plainText} ${card.tags.join(' ')} ${card.chapter}'
              .toLowerCase();
    for (final term in query.textTerms) {
      if (!haystack.contains(term.toLowerCase())) return false;
    }
  }
  return true;
}
