import 'dart:math' as math;

import '../domain/entities.dart';
import 'card_syntax.dart';
import 'image_mask.dart';

final _fenceOrSpecialBreak = RegExp(r'\x60{3}|~{3}|:::|\r|\u2028|\u2029');
final _topAnswerLineRe = RegExp(r'^[ \t]*---[ \t]*$', multiLine: true);
final _maskTokenRe = RegExp(
  r'!\[((?:\\.|[^\]\n])*)\]\(mask:([^)#\s\n]+)#([^)\n]+)\)',
);
// 检测典型灾难性回溯正则结构（嵌套量词，如 `(a+)+`、`(.*)*`、`(\w+){2,}` 等）
final _nestedQuantifierRe = RegExp(
  r'\([^()]*([+*]|\{\d+,\d*\})[^()]*\)\s*([+*]|\{\d+,\d*\})',
);

typedef _ClozeSpan = ({
  int start,
  int end,
  String group,
  String plainReplacement,
});

/// 平衡括号且跳过围栏代码块与转义字符，精确扫描源码中的所有 `{{cN::...}}` 与 `{{...}}` 挖空区间（跳过拼写题 `{{type::...}}`）。
List<_ClozeSpan> _scanClozeSpans(String source) {
  final spans = <_ClozeSpan>[];
  var pos = 0;
  var inFence = false;
  var fenceChar = '';
  var fenceLen = 0;

  while (pos < source.length) {
    // 行首检测围栏代码块（``` / ~~~）
    if (pos == 0 || source[pos - 1] == '\n') {
      final lineEnd = source.indexOf('\n', pos);
      final endIdx = lineEnd < 0 ? source.length : lineEnd;
      final trimmed = source.substring(pos, endIdx).trim();
      final fence = RegExp(r'^(`{3,}|~{3,})').firstMatch(trimmed);
      if (fence != null) {
        final token = fence[1]!;
        if (!inFence) {
          inFence = true;
          fenceChar = token[0];
          fenceLen = token.length;
        } else if (token[0] == fenceChar &&
            token.length >= fenceLen &&
            trimmed.replaceAll(fenceChar, '').isEmpty) {
          inFence = false;
        }
        pos = lineEnd < 0 ? source.length : lineEnd + 1;
        continue;
      }
      if (inFence) {
        pos = lineEnd < 0 ? source.length : lineEnd + 1;
        continue;
      }
    }
    if (inFence) {
      pos++;
      continue;
    }

    if (source[pos] == '\\' && pos + 1 < source.length) {
      pos += 2;
      continue;
    }

    // 匹配双花括号挖空：`{{cN::正文[::提示]}}` 或 `{{正文[::提示]}}`（排除 `{{type...::...}}`）
    if (source.startsWith('{{', pos) &&
        !(pos + 2 < source.length && source[pos + 2] == '{')) {
      var scan = pos + 2;
      var depth = 0;
      var close = -1;
      while (scan < source.length) {
        final ch = source[scan];
        if (ch == '\\' && scan + 1 < source.length) {
          scan += 2;
          continue;
        }
        if (ch == '\n' &&
            scan + 1 < source.length &&
            source[scan + 1] == '\n') {
          break;
        }
        if (ch == '{') {
          depth++;
        } else if (ch == '}') {
          if (depth == 0 &&
              scan + 1 < source.length &&
              source[scan + 1] == '}') {
            close = scan;
            break;
          }
          if (depth > 0) depth--;
        }
        scan++;
      }
      if (close > pos + 2) {
        final inner = source.substring(pos + 2, close);
        // 顶层按 `::` 切分
        final parts = <String>[];
        var segStart = 0;
        var bDepth = 0;
        for (var k = 0; k < inner.length; k++) {
          final ch = inner[k];
          if (ch == '\\' && k + 1 < inner.length) {
            k++;
            continue;
          }
          if (ch == '{') {
            bDepth++;
          } else if (ch == '}' && bDepth > 0) {
            bDepth--;
          } else if (bDepth == 0 &&
              ch == ':' &&
              k + 1 < inner.length &&
              inner[k + 1] == ':') {
            parts.add(inner.substring(segStart, k));
            segStart = k + 2;
            k++;
          }
        }
        parts.add(inner.substring(segStart));
        final first = parts[0].trim();
        // 跳过拼写题 `{{type[,case]::...}}`
        if (parts.length >= 2 &&
            RegExp(
              r'^type(?:[,\s]+[A-Za-z0-9_,-]+)?$',
              caseSensitive: false,
            ).hasMatch(first)) {
          pos = close + 2;
          continue;
        }
        final groupMatch = parts.length >= 2
            ? RegExp(r'^c(\d+)$', caseSensitive: false).firstMatch(first)
            : null;
        final String group;
        final String plain;
        if (groupMatch != null) {
          final n = int.tryParse(groupMatch[1]!) ?? 1;
          group = n > 0 ? '$n' : '1';
          plain = parts[1];
        } else {
          group = '1';
          plain = parts[0];
        }
        if (plain.trim().isNotEmpty) {
          spans.add((
            start: pos,
            end: close + 2,
            group: group,
            plainReplacement: plain,
          ));
        }
        pos = close + 2;
        continue;
      }
    }

    pos++;
  }
  return spans;
}

/// 查找卡片源码中第一个顶层独立答案分隔行 `---`（跳过围栏代码块与容器块内部）。
({int start, int end})? findAnswerLine(String source) {
  if (!source.contains(_fenceOrSpecialBreak)) {
    final match = _topAnswerLineRe.firstMatch(source);
    return match == null ? null : (start: match.start, end: match.end);
  }
  final lines = source.split('\n');
  var inFence = false;
  var fenceChar = '';
  var fenceLen = 0;
  var inContainer = false;
  var offset = 0;
  for (final line in lines) {
    final trimmed = line.trim();
    if (!inContainer) {
      final fence = RegExp(r'^(`{3,}|~{3,})').firstMatch(trimmed);
      if (fence != null) {
        final token = fence[1]!;
        if (!inFence) {
          inFence = true;
          fenceChar = token[0];
          fenceLen = token.length;
        } else if (token[0] == fenceChar && token.length >= fenceLen) {
          inFence = false;
        }
        offset += line.length + 1;
        continue;
      }
    }
    if (!inFence) {
      if (!inContainer && RegExp(r'^:::[ \t]*[A-Za-z]+').hasMatch(trimmed)) {
        inContainer = true;
        offset += line.length + 1;
        continue;
      }
      if (inContainer && trimmed == ':::') {
        inContainer = false;
        offset += line.length + 1;
        continue;
      }
    }
    if (!inFence && !inContainer && _topAnswerLineRe.hasMatch(line)) {
      return (start: offset, end: offset + line.length);
    }
    offset += line.length + 1;
  }
  return null;
}

/// 生成问答卡的反向卡源码（互换题面与答案）；不含答案线或任一侧为空时返回 null。
String? reverseCardSource(String source) {
  final sep = findAnswerLine(source);
  if (sep == null) return null;
  final front = source.substring(0, sep.start).trim();
  final back = source.substring(sep.end).trim();
  if (front.isEmpty || back.isEmpty) return null;
  return '$back\n---\n$front';
}

/// 将包含多组编号挖空（`{{c1::...}}`）的卡片拆分为独立排期的多张子卡。
/// 每张子卡仅保留当前组号挖空，其余组号还原为明文；组数不足 2 组时返回空列表。
List<({String group, String source})> splitClozeSubcards(String source) {
  final spans = _scanClozeSpans(source);
  final groups = <String>[];
  for (final span in spans) {
    if (!groups.contains(span.group)) groups.add(span.group);
  }
  if (groups.length < 2) return const [];

  return [
    for (final target in groups)
      (
        group: target,
        source: (() {
          final buf = StringBuffer();
          var cursor = 0;
          for (final span in spans) {
            if (span.start > cursor) {
              buf.write(source.substring(cursor, span.start));
            }
            if (span.group == target) {
              buf.write(source.substring(span.start, span.end));
            } else {
              buf.write(span.plainReplacement);
            }
            cursor = span.end;
          }
          if (cursor < source.length) {
            buf.write(source.substring(cursor));
          }
          return buf.toString();
        })(),
      ),
  ];
}

/// 将包含多个分组的图片遮挡卡片 `![](mask:<id>#1:...;2:...)` 拆分为独立排期的多张子卡。
/// 分组数不足 2 组时返回空列表。
List<({String group, String source})> splitMaskSubcards(String source) {
  final match = _maskTokenRe.firstMatch(source);
  if (match == null) return const [];
  final parsed = ImageMaskData.parse(
    params: ['id/${match[2]!}'],
    body: match[3]!,
  );
  final data = parsed.data;
  if (data == null) return const [];
  final groups = <String>[];
  for (final rect in data.rects) {
    if (!groups.contains(rect.group)) groups.add(rect.group);
  }
  if (groups.length < 2) return const [];

  return [
    for (final target in groups)
      (
        group: target,
        source: source.replaceRange(
          match.start,
          match.end,
          ImageMaskData(
            mediaId: data.mediaId,
            rects: [
              for (final r in data.rects)
                if (r.group == target) r,
            ],
          ).toMarkup(),
        ),
      ),
  ];
}

/// 校验用户输入的正则表达式，拦截超长或明显含嵌套量词的 ReDoS 风险模式。
RegExp compileSafeSearchRegExp(
  String find, {
  bool regex = false,
  bool caseSensitive = false,
}) {
  if (!regex) {
    return RegExp(RegExp.escape(find), caseSensitive: caseSensitive);
  }
  if (find.length > 512) {
    throw const FormatException('正则表达式过长（超过 512 字符），请简化后再试');
  }
  if (_nestedQuantifierRe.hasMatch(find)) {
    throw const FormatException('正则表达式包含嵌套量词，存在回溯卡死风险，请简化后再试');
  }
  return RegExp(find, caseSensitive: caseSensitive, multiLine: true);
}

/// 应用内查找与替换，支持普通文本与正则表达式。
({String result, int matches}) replaceCardText(
  String source,
  String find,
  String replace, {
  bool regex = false,
  bool caseSensitive = false,
}) {
  if (find.isEmpty) return (result: source, matches: 0);
  final pattern = compileSafeSearchRegExp(
    find,
    regex: regex,
    caseSensitive: caseSensitive,
  );
  var count = 0;
  final result = source.replaceAllMapped(pattern, (m) {
    count++;
    if (!regex) return replace;
    return replace.replaceAllMapped(RegExp(r'\$(\d+)'), (g) {
      final idx = int.tryParse(g[1]!) ?? -1;
      if (idx >= 0 && idx <= m.groupCount) return m.group(idx) ?? '';
      return g[0]!;
    });
  });
  return (result: result, matches: count);
}

/// 普通文本忽略排版空白和大小写，带卡片语法的题面则保留原文。
String normalizeDuplicateKey(String source) {
  final normalized = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final separator = findAnswerLine(normalized);
  final question = normalized.substring(0, separator?.start).trim();
  if (question.isEmpty) return '';
  if (CardSyntaxParser().isPlainText(question)) {
    return 'text:${question.replaceAll(RegExp(r'\s+'), ' ').toLowerCase()}';
  }
  return 'markup:$question';
}

/// 在卡片列表中按规范化题面查找重复卡片分组（仅返回含 2 张及以上卡片的组，自动排除同一 noteId 下的不同子卡变体）。
List<List<StudyCard>> findDuplicateGroups(List<StudyCard> cards) {
  final buckets = <String, List<StudyCard>>{};
  for (final card in cards) {
    final key = normalizeDuplicateKey(card.source);
    if (key.isEmpty) continue;
    buckets.putIfAbsent(key, () => []).add(card);
  }
  return [
    for (final group in buckets.values)
      if (isDuplicateGroup(group)) group,
  ];
}

/// 同一笔记下的不同子卡变体不能被当成重复题合并。
bool isDuplicateGroup(List<StudyCard> group) {
  if (group.length < 2) return false;
  final note = group.first.noteId;
  if (note == null || note.isEmpty) return true;
  final variants = <String>{};
  for (final card in group) {
    if (card.noteId != note || !variants.add(card.cardVariant ?? '')) {
      return true;
    }
  }
  return false;
}

/// 按专项练习变式模式动态变换单张卡片源码（仅影响本次练习显示，不改原卡）。
/// 支持：standard / reverse / autoChoice / autoType。
String transformCardForPracticeMode(
  String source,
  String mode, {
  List<String> distractorAnswers = const [],
  int seed = 0,
}) {
  if (mode == 'standard') return source;
  if (mode == 'reverse') {
    return reverseCardSource(source) ?? source;
  }
  final parsed = CardSyntaxParser().parse(source);
  if (parsed.questionChoices.isNotEmpty ||
      parsed.questionMatches.isNotEmpty ||
      parsed.questionTypes.isNotEmpty) {
    return source;
  }
  final sep = findAnswerLine(source);
  if (sep == null) return source;
  final front = source.substring(0, sep.start).trim();
  final back = source.substring(sep.end).trim();
  final answerPlain = parsed.answerText.trim();
  if (front.isEmpty || answerPlain.isEmpty) return source;

  if (mode == 'autoType') {
    // 取答案第一行作为默写目标，完整答案保留在答案线下方作解析。
    final target = answerPlain
        .split('\n')
        .map((s) => s.trim())
        .firstWhere((s) => s.isNotEmpty, orElse: () => answerPlain);
    if (target.length > 80) return source;
    return '$front\n${formatTypeMarkup([target])}\n---\n$back';
  }

  if (mode == 'autoChoice') {
    final targetLine = answerPlain
        .split('\n')
        .map((s) => s.trim())
        .firstWhere((s) => s.isNotEmpty, orElse: () => answerPlain);
    final candidates = <String>[];
    final seen = <String>{targetLine.toLowerCase()};
    for (final raw in distractorAnswers) {
      final line = raw
          .split('\n')
          .map((s) => s.trim())
          .firstWhere((s) => s.isNotEmpty, orElse: () => '');
      if (line.isEmpty || line.length > 100) continue;
      if (seen.add(line.toLowerCase())) {
        candidates.add(line);
      }
    }
    if (candidates.isEmpty) return source;
    final rng = math.Random(seed);
    candidates.shuffle(rng);
    final picked = candidates.take(3).toList();
    final buf = StringBuffer()
      ..writeln(front)
      ..writeln(':::choice')
      ..writeln('* ${escapeCardSyntax(targetLine)}');
    for (final wrong in picked) {
      buf.writeln('- ${escapeCardSyntax(wrong)}');
    }
    buf
      ..writeln(':::')
      ..writeln('---')
      ..write(back);
    return buf.toString();
  }

  return source;
}
