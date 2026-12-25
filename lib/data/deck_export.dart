import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:mime/mime.dart';

import '../content/card_syntax.dart';
import '../content/image_mask.dart';
import '../content/latex_mathml.dart';
import '../domain/entities.dart';
import 'app_store.dart';
import 'sqlite_bytes.dart';

final _ctrlSpaceRe = RegExp(r'[\x00-\x20]+');
final _invalidFileCharRe = RegExp(r'[\\/:*?"<>|\r\n\x00-\x1f]+');
final _whitespaceRe = RegExp(r'\s+');
final _trimDotSpaceRe = RegExp(r'^[.\s]+|[.\s]+$');
final _ankiClozeOrdRe = RegExp(r'\{\{c(\d+)::');
final _safeMimeRe = RegExp(
  r'^[a-zA-Z0-9][a-zA-Z0-9!#$&^_.+-]*/[a-zA-Z0-9][a-zA-Z0-9!#$&^_.+-]*$',
);

/// 单遍流式写入 HTML 转义文本，无特殊字符时零中间字符串分配。
void _writeEscHtml(StringBuffer out, String s, {bool replaceNewlines = false}) {
  final len = s.length;
  var last = 0;
  for (var i = 0; i < len; i++) {
    String? rep;
    switch (s.codeUnitAt(i)) {
      case 0x26: // &
        rep = '&amp;';
      case 0x3C: // <
        rep = '&lt;';
      case 0x3E: // >
        rep = '&gt;';
      case 0x22: // "
        rep = '&quot;';
      case 0x27: // '
        rep = '&#39;';
      case 0x0A: // \n
        if (replaceNewlines) rep = '<br>';
    }
    if (rep != null) {
      if (i > last) out.write(s.substring(last, i));
      out.write(rep);
      last = i + 1;
    }
  }
  if (last == 0) {
    out.write(s);
  } else if (last < len) {
    out.write(s.substring(last));
  }
}

/// 单遍流式写入 HTML 转义且 ASCII 转小写的文本（供 `data-search` 零中间分配写入）。
void _writeLowerEscHtml(StringBuffer out, String s) {
  final len = s.length;
  var last = 0;
  for (var i = 0; i < len; i++) {
    final c = s.codeUnitAt(i);
    String? rep;
    if (c >= 0x41 && c <= 0x5A) {
      if (i > last) out.write(s.substring(last, i));
      out.writeCharCode(c + 32);
      last = i + 1;
      continue;
    }
    switch (c) {
      case 0x26:
        rep = '&amp;';
      case 0x3C:
        rep = '&lt;';
      case 0x3E:
        rep = '&gt;';
      case 0x22:
        rep = '&quot;';
      case 0x27:
        rep = '&#39;';
    }
    if (rep != null) {
      if (i > last) out.write(s.substring(last, i));
      out.write(rep);
      last = i + 1;
    }
  }
  if (last == 0) {
    out.write(s);
  } else if (last < len) {
    out.write(s.substring(last));
  }
}

/// 校验 HTML 链接协议白名单，拦截 `javascript:` / `data:` / `vbscript:` 等注入。
String? _safeHref(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final compact = trimmed.replaceAll(_ctrlSpaceRe, '').toLowerCase();
  if (compact.startsWith('http://') ||
      compact.startsWith('https://') ||
      compact.startsWith('mailto:') ||
      compact.startsWith('#')) {
    return trimmed;
  }
  final colon = compact.indexOf(':');
  final slash = compact.indexOf('/');
  final query = compact.indexOf('?');
  final hash = compact.indexOf('#');
  if (colon >= 0 &&
      (slash < 0 || colon < slash) &&
      (query < 0 || colon < query) &&
      (hash < 0 || colon < hash)) {
    return null;
  }
  return trimmed;
}

const _windowsReservedNames = <String>{
  'CON',
  'PRN',
  'AUX',
  'NUL',
  'COM1',
  'COM2',
  'COM3',
  'COM4',
  'COM5',
  'COM6',
  'COM7',
  'COM8',
  'COM9',
  'LPT1',
  'LPT2',
  'LPT3',
  'LPT4',
  'LPT5',
  'LPT6',
  'LPT7',
  'LPT8',
  'LPT9',
};

/// 清洗导出文件名或路径段，去除 Windows/POSIX 非法字符、路径穿越 `..` 及系统保留设备名。
String sanitizeExportFileName(String raw, {String fallback = 'untitled'}) {
  var cleaned = raw
      .trim()
      .replaceAll(_invalidFileCharRe, '_')
      .replaceAll(_whitespaceRe, ' ')
      .replaceAll(_trimDotSpaceRe, '');
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    cleaned = fallback;
  }
  final dot = cleaned.indexOf('.');
  final stem = (dot > 0 ? cleaned.substring(0, dot) : cleaned).toUpperCase();
  if (_windowsReservedNames.contains(stem)) {
    cleaned = '_$cleaned';
  }
  if (cleaned.length > 120) {
    cleaned = cleaned.substring(0, 120).trimRight();
  }
  return cleaned.isEmpty ? fallback : cleaned;
}

String _safeFileSegment(String raw, {String fallback = 'untitled'}) =>
    sanitizeExportFileName(raw, fallback: fallback);

Uint8List _encodeZipArchive(Archive archive) =>
    Uint8List.fromList(ZipEncoder().encode(archive));

class _MediaCollector {
  final Map<String, ({String fileName, Uint8List bytes})> byId = {};
  final Map<String, int> refCounts = {};
  final Map<String, String> _dataUriCache = {};
  final Set<String> _usedNames = {};
  final Set<String> _missingIds = {};

  /// 提取单卡中 `![...](media:|mask:|audio:<id>)` 引用的媒体 ID 并累计到全局集合与引用计数。
  static final _mediaRefRe = RegExp(
    r'!\[(?:\\.|[^\]\n])*\]\((?:media|mask|audio):([^)#\s\n]+)(?:#[^)\n]*)?\)',
  );

  void _collectMediaIds(String source, Set<String> ids) {
    for (final match in _mediaRefRe.allMatches(source)) {
      final id = match[1]!;
      refCounts[id] = (refCounts[id] ?? 0) + 1;
      ids.add(id);
    }
  }

  /// 单条 SQL `json_each` 批量预加载全部卡片引用的媒体，消除 N+1 数据库往返，并统计引用频次。
  Future<void> prefetch(AppStore store, Iterable<StudyCard> cards) async {
    final ids = <String>{};
    for (final c in cards) {
      if (mayContainMediaRef(c.source)) {
        _collectMediaIds(c.source, ids);
      }
    }
    ids.removeWhere((id) => byId.containsKey(id) || _missingIds.contains(id));
    if (ids.isEmpty) return;
    final rows = await store.db.rows(
      'SELECT id, name, bytes FROM media WHERE id IN (SELECT value FROM json_each(?))',
      [jsonEncode(ids.toList())],
    );
    final found = <String>{};
    for (final row in rows) {
      final id = row['id'] as String;
      found.add(id);
      final rawName = (row['name'] as String? ?? 'media.bin').trim();
      final bytes = row['bytes'] as Uint8List;
      _register(id, rawName, bytes);
    }
    for (final id in ids) {
      if (!found.contains(id)) _missingIds.add(id);
    }
  }

  String _register(String mediaId, String rawName, Uint8List bytes) {
    final base = _safeFileSegment(rawName, fallback: 'media_$mediaId.bin');
    final dot = base.lastIndexOf('.');
    final stem = dot > 0 ? base.substring(0, dot) : base;
    final ext = dot > 0 ? base.substring(dot) : '';
    var candidate = base;
    var n = 2;
    while (_usedNames.contains(candidate.toLowerCase())) {
      candidate = '${stem}_$n$ext';
      n++;
    }
    _usedNames.add(candidate.toLowerCase());
    byId[mediaId] = (fileName: candidate, bytes: bytes);
    return candidate;
  }

  /// 同步读取预加载后的安全文件名（prefetch 已一次性拉取全部卡片引用的媒体）。
  String? cachedFileName(String? mediaId) {
    if (mediaId == null || mediaId.isEmpty) return null;
    return byId[mediaId]?.fileName;
  }

  /// 按媒体 ID 懒计算并缓存 `data:<mime>;base64,...`，同一媒体被多卡引用只编码 1 次。
  String? dataUriFor(String mediaId, {String fallbackMime = 'image/png'}) {
    final cached = _dataUriCache[mediaId];
    if (cached != null) return cached;
    final entry = byId[mediaId];
    if (entry == null) return null;
    final detected =
        lookupMimeType(entry.fileName, headerBytes: entry.bytes) ??
        fallbackMime;
    final safeMime = _safeMimeRe.hasMatch(detected) ? detected : fallbackMime;
    final uri = 'data:$safeMime;base64,${base64Encode(entry.bytes)}';
    _dataUriCache[mediaId] = uri;
    return uri;
  }
}

bool _hasRenderableNodes(List<ContentNode> nodes, int start, int end) {
  for (var i = start; i < end; i++) {
    final n = nodes[i];
    if (n.kind != 'text' || n.text.trim().isNotEmpty) return true;
  }
  return false;
}

/// 纯同步流式将节点切片渲染为 Anki / 离线可打印 HTML，消除节点级 async 微任务与中间缓冲拷贝。
void _writeNodesToHtmlSync(
  StringBuffer buf,
  List<ContentNode> nodes,
  _MediaCollector media, {
  required bool forAnki,
  bool inlineBase64Media = false,
  Map<String, String>? sharedMediaKeys,
  Map<String, String>? sharedMediaPool,
  int start = 0,
  int? end,
}) {
  final limit = end ?? nodes.length;

  void writeImgTag(String id, String fileName) {
    final sharedKey = sharedMediaKeys?[id];
    if (sharedKey != null) {
      sharedMediaPool!.putIfAbsent(
        sharedKey,
        () => media.dataUriFor(id, fallbackMime: 'image/png')!,
      );
      buf
        ..write('<img data-mid="')
        ..write(sharedKey)
        ..write('" alt="');
      _writeEscHtml(buf, fileName);
      buf.write('" loading="lazy">');
    } else {
      final uri = media.dataUriFor(id, fallbackMime: 'image/png')!;
      buf
        ..write('<img src="')
        ..write(uri)
        ..write('" alt="');
      _writeEscHtml(buf, fileName);
      buf.write('" loading="lazy">');
    }
  }

  void writeNode(ContentNode n) {
    final kind = n.kind;
    if (kind == 'text') {
      _writeEscHtml(buf, n.text, replaceNewlines: true);
      return;
    }
    if (kind == 'E') {
      final inline = n.params.contains('inline');
      if (forAnki) {
        buf.write(inline ? r'\(' : r'\[');
        _writeEscHtml(buf, n.text);
        buf.write(inline ? r'\)' : r'\]');
      } else {
        buf.write(
          inline ? '<span class="math-inline">' : '<div class="math-block">',
        );
        writeLatexAsMathMl(buf, n.text, displayBlock: !inline);
        buf.write(inline ? '</span>' : '</div>');
      }
      return;
    }
    if (kind == 'F') {
      final group = int.tryParse(n.params.firstOrNull ?? '1') ?? 1;
      final hint = n.param('hint/');
      if (forAnki) {
        buf
          ..write('{{c')
          ..write(group)
          ..write('::');
        if (n.children.isNotEmpty) {
          _writeNodesToHtmlSync(
            buf,
            n.children,
            media,
            forAnki: true,
            inlineBase64Media: inlineBase64Media,
          );
        } else {
          _writeEscHtml(buf, n.text);
        }
        if (hint != null && hint.isNotEmpty) {
          buf.write('::');
          _writeEscHtml(buf, hint);
        }
        buf.write('}}');
      } else {
        final placeholder = hint != null && hint.isNotEmpty ? hint : '空 $group';
        buf
          ..write('<span class="cloze" data-group="')
          ..write(group)
          ..write('" data-hint="');
        _writeEscHtml(buf, placeholder);
        buf.write(
          '" tabindex="0" role="button" onclick="this.classList.toggle(\'peek\')">',
        );
        if (n.children.isNotEmpty) {
          _writeNodesToHtmlSync(
            buf,
            n.children,
            media,
            forAnki: false,
            inlineBase64Media: inlineBase64Media,
            sharedMediaKeys: sharedMediaKeys,
            sharedMediaPool: sharedMediaPool,
          );
        } else {
          _writeEscHtml(buf, n.text);
        }
        buf.write('</span>');
      }
      return;
    }
    if (kind == 'Pic' || kind == 'Mask') {
      final id = n.param('id/');
      final fileName = media.cachedFileName(id);
      if (fileName == null) {
        buf.write('<span class="missing-media">[图片未找到]</span>');
        return;
      }
      if (inlineBase64Media) {
        if (kind == 'Mask') {
          final rects = n.mask?.rects ?? parseImageMaskRects(n.text).rects;
          if (rects.isNotEmpty) {
            buf.write('<figure class="media"><div class="mask-stage">');
            writeImgTag(id!, fileName);
            for (var i = 0; i < rects.length; i++) {
              final r = rects[i];
              buf
                ..write('<button type="button" class="mask-box" style="left:')
                ..write((r.x * 100).toStringAsFixed(2))
                ..write('%;top:')
                ..write((r.y * 100).toStringAsFixed(2))
                ..write('%;width:')
                ..write((r.width * 100).toStringAsFixed(2))
                ..write('%;height:')
                ..write((r.height * 100).toStringAsFixed(2))
                ..write(
                  '%" onclick="this.classList.toggle(\'peek\')" title="点击切换遮挡 ',
                );
              _writeEscHtml(buf, r.group);
              buf.write('"><span>');
              _writeEscHtml(buf, r.group);
              buf.write('</span></button>');
            }
            buf.write('</div></figure>');
            return;
          }
        }
        buf.write('<figure class="media">');
        writeImgTag(id!, fileName);
        buf.write('</figure>');
      } else {
        buf.write('<img src="');
        _writeEscHtml(buf, fileName);
        buf.write('">');
      }
      return;
    }
    if (kind == 'Audio') {
      final id = n.param('id/');
      final fileName = media.cachedFileName(id);
      if (forAnki && fileName != null) {
        buf
          ..write('[sound:')
          ..write(fileName)
          ..write(']');
      } else if (inlineBase64Media &&
          id != null &&
          media.byId.containsKey(id)) {
        final entry = media.byId[id]!;
        final label = n.text.isEmpty ? entry.fileName : n.text;
        buf.write('<div class="audio-card"><div class="audio-label">🔊 ');
        _writeEscHtml(buf, label);
        final sharedKey = sharedMediaKeys?[id];
        if (sharedKey != null) {
          sharedMediaPool!.putIfAbsent(
            sharedKey,
            () => media.dataUriFor(id, fallbackMime: 'audio/mpeg')!,
          );
          buf
            ..write('</div><audio controls preload="none" data-mid="')
            ..write(sharedKey)
            ..write('"></audio></div>');
        } else {
          final uri = media.dataUriFor(id, fallbackMime: 'audio/mpeg')!;
          buf
            ..write('</div><audio controls preload="none" src="')
            ..write(uri)
            ..write('"></audio></div>');
        }
      } else {
        buf.write('<span class="audio-pill">🔊 ');
        _writeEscHtml(buf, n.text.isEmpty ? (fileName ?? '音频') : n.text);
        buf.write('</span>');
      }
      return;
    }
    if (kind == 'Speak') {
      if (forAnki) {
        buf.write('<span>🔊 ');
        _writeEscHtml(buf, n.text);
        buf.write('</span>');
      } else {
        final lang = n.param('lang/') ?? 'auto';
        buf.write('<button type="button" class="speak-pill" data-text="');
        _writeEscHtml(buf, n.text);
        buf.write('" data-lang="');
        _writeEscHtml(buf, lang);
        buf.write('" onclick="speakCard(this)">🔊 ');
        _writeEscHtml(buf, n.text);
        buf.write('</button>');
      }
      return;
    }
    if (kind == 'Code') {
      final lang = n.params.firstOrNull ?? '';
      if (forAnki) {
        buf.write('<pre><code');
        if (lang.isNotEmpty) {
          buf.write(' class="lang-');
          _writeEscHtml(buf, lang);
          buf.write('"');
        }
        buf.write('>');
        _writeEscHtml(buf, n.text);
        buf.write('</code></pre>');
      } else {
        final langLabel = lang.isEmpty ? 'CODE' : lang.toUpperCase();
        buf.write('<div class="code-card"><div class="code-bar"><span>');
        _writeEscHtml(buf, langLabel);
        buf.write(
          '</span><button type="button" class="copy-btn" onclick="copyCode(this)">复制</button></div><pre><code',
        );
        if (lang.isNotEmpty) {
          buf.write(' class="lang-');
          _writeEscHtml(buf, lang);
          buf.write('"');
        }
        buf.write('>');
        _writeEscHtml(buf, n.text);
        buf.write('</code></pre></div>');
      }
      return;
    }
    if (kind == 'Quote') {
      buf.write('<blockquote>');
      _writeNodesToHtmlSync(
        buf,
        n.children,
        media,
        forAnki: forAnki,
        inlineBase64Media: inlineBase64Media,
        sharedMediaKeys: sharedMediaKeys,
        sharedMediaPool: sharedMediaPool,
      );
      buf.write('</blockquote>');
      return;
    }
    if (n.table != null) {
      final t = n.table!;
      String alignAttr(int col) {
        if (col >= t.alignments.length) return '';
        return switch (t.alignments[col]) {
          TableAlignment.center => ' style="text-align:center"',
          TableAlignment.right => ' style="text-align:right"',
          TableAlignment.left => ' style="text-align:left"',
        };
      }

      if (!forAnki) buf.write('<div class="table-wrap">');
      buf.write('<table><thead><tr>');
      for (var c = 0; c < t.headers.length; c++) {
        buf
          ..write('<th')
          ..write(alignAttr(c))
          ..write('>');
        _writeNodesToHtmlSync(
          buf,
          t.headers[c],
          media,
          forAnki: forAnki,
          inlineBase64Media: inlineBase64Media,
          sharedMediaKeys: sharedMediaKeys,
          sharedMediaPool: sharedMediaPool,
        );
        buf.write('</th>');
      }
      buf.write('</tr></thead><tbody>');
      for (final r in t.rows) {
        buf.write('<tr>');
        for (var c = 0; c < t.headers.length; c++) {
          buf
            ..write('<td')
            ..write(alignAttr(c))
            ..write('>');
          if (c < r.length) {
            _writeNodesToHtmlSync(
              buf,
              r[c],
              media,
              forAnki: forAnki,
              inlineBase64Media: inlineBase64Media,
              sharedMediaKeys: sharedMediaKeys,
              sharedMediaPool: sharedMediaPool,
            );
          }
          buf.write('</td>');
        }
        buf.write('</tr>');
      }
      buf.write('</tbody></table>');
      if (!forAnki) buf.write('</div>');
      return;
    }
    if (n.choice != null) {
      final q = n.choice!;
      if (forAnki) {
        buf.write('<ul class="choice">');
        for (final opt in q.options) {
          buf.write(opt.correct ? '<li><strong>[✓]</strong> ' : '<li>[ ] ');
          _writeNodesToHtmlSync(
            buf,
            opt.nodes,
            media,
            forAnki: true,
            inlineBase64Media: inlineBase64Media,
          );
          buf.write('</li>');
        }
        buf.write('</ul>');
        return;
      }
      buf
        ..write('<div class="q-box q-choice"><div class="q-head">')
        ..write(q.multi ? '多选题' : '单选题')
        ..write('</div><ul class="choice-list">');
      for (var i = 0; i < q.options.length; i++) {
        final opt = q.options[i];
        final letter = String.fromCharCode(65 + (i % 26));
        buf
          ..write(
            opt.correct
                ? '<li class="choice-item is-correct"><span class="opt-key">'
                : '<li class="choice-item"><span class="opt-key">',
          )
          ..write(letter)
          ..write('</span><span class="opt-body">');
        _writeNodesToHtmlSync(
          buf,
          opt.nodes,
          media,
          forAnki: false,
          inlineBase64Media: inlineBase64Media,
          sharedMediaKeys: sharedMediaKeys,
          sharedMediaPool: sharedMediaPool,
        );
        buf.write(
          opt.correct
              ? '</span><span class="opt-mark" aria-label="正确答案">✓</span></li>'
              : '</span></li>',
        );
      }
      buf.write('</ul></div>');
      return;
    }
    if (n.matchQuestion != null) {
      final pairs = n.matchQuestion!.pairs;
      if (forAnki) {
        buf.write(
          '<table><thead><tr><th>题目项</th><th>对应答案</th></tr></thead><tbody>',
        );
        for (final pair in pairs) {
          buf.write('<tr><td>');
          _writeNodesToHtmlSync(
            buf,
            pair.leftNodes,
            media,
            forAnki: true,
            inlineBase64Media: inlineBase64Media,
          );
          buf.write('</td><td>');
          _writeNodesToHtmlSync(
            buf,
            pair.rightNodes,
            media,
            forAnki: true,
            inlineBase64Media: inlineBase64Media,
          );
          buf.write('</td></tr>');
        }
        buf.write('</tbody></table>');
        return;
      }
      buf
        ..write('<div class="q-box q-match"><div class="q-head">匹配题 · ')
        ..write(pairs.length)
        ..write(' 组</div><div class="match-list">');
      for (var i = 0; i < pairs.length; i++) {
        buf
          ..write(
            '<div class="match-row" onclick="this.classList.toggle(\'peek\')"><span class="match-idx">',
          )
          ..write(i + 1)
          ..write('</span><span class="match-left">');
        _writeNodesToHtmlSync(
          buf,
          pairs[i].leftNodes,
          media,
          forAnki: false,
          inlineBase64Media: inlineBase64Media,
          sharedMediaKeys: sharedMediaKeys,
          sharedMediaPool: sharedMediaPool,
        );
        buf.write(
          '</span><span class="match-arrow">⇄</span><span class="match-right">',
        );
        _writeNodesToHtmlSync(
          buf,
          pairs[i].rightNodes,
          media,
          forAnki: false,
          inlineBase64Media: inlineBase64Media,
          sharedMediaKeys: sharedMediaKeys,
          sharedMediaPool: sharedMediaPool,
        );
        buf.write('</span></div>');
      }
      buf.write('</div></div>');
      return;
    }
    if (n.typeQuestion != null) {
      final tq = n.typeQuestion!;
      if (forAnki) {
        buf.write('{{c1::');
        _writeEscHtml(buf, tq.primaryAnswer);
        buf.write('}}');
      } else {
        final rawHint = (tq.hint ?? '').trim();
        final hintText = rawHint.isEmpty ? '拼写答案' : rawHint;
        buf
          ..write(
            '<div class="q-box q-type" onclick="this.classList.toggle(\'peek\')"><span class="q-type-label">拼写',
          )
          ..write(tq.caseSensitive ? ' · 区分大小写' : '')
          ..write('</span><span class="q-type-ans" data-hint="');
        _writeEscHtml(buf, hintText);
        buf.write('">');
        _writeEscHtml(buf, tq.primaryAnswer);
        if (tq.answers.length > 1) {
          buf.write(' <span class="type-alt">(');
          for (var i = 1; i < tq.answers.length; i++) {
            if (i > 1) buf.write(' / ');
            _writeEscHtml(buf, tq.answers[i]);
          }
          buf.write(')</span>');
        }
        buf.write('</span></div>');
      }
      return;
    }
    if (kind == 'Ref') {
      final refId = n.param('id/') ?? '';
      final label = n.text.trim().isEmpty ? '关联卡片' : n.text.trim();
      if (forAnki) {
        _writeEscHtml(buf, label);
      } else {
        buf.write('<a class="ref-chip" href="');
        if (refId.isEmpty) {
          buf.write('#');
        } else {
          buf.write('#card-');
          _writeEscHtml(buf, refId);
        }
        buf.write('">↗ ');
        _writeEscHtml(buf, label);
        buf.write('</a>');
      }
      return;
    }
    if (kind == 'P') {
      String openTag;
      String closeTag;
      if (n.params.contains('H1')) {
        openTag = '<h1>';
        closeTag = '</h1>';
      } else if (n.params.contains('H2')) {
        openTag = '<h2>';
        closeTag = '</h2>';
      } else if (n.params.contains('H3')) {
        openTag = '<h3>';
        closeTag = '</h3>';
      } else if (n.params.contains('H4')) {
        openTag = '<h4>';
        closeTag = '</h4>';
      } else if (n.params.contains('L')) {
        openTag = '<p>• ';
        closeTag = '</p>';
      } else if (n.param('OL/') case final numStr?) {
        buf.write('<p>');
        _writeEscHtml(buf, numStr);
        buf.write('. ');
        _writeNodesToHtmlSync(
          buf,
          n.children,
          media,
          forAnki: forAnki,
          inlineBase64Media: inlineBase64Media,
          sharedMediaKeys: sharedMediaKeys,
          sharedMediaPool: sharedMediaPool,
        );
        buf.write('</p>');
        return;
      } else if (n.params.contains('center')) {
        openTag = '<p style="text-align:center">';
        closeTag = '</p>';
      } else if (n.params.contains('right')) {
        openTag = '<p style="text-align:right">';
        closeTag = '</p>';
      } else {
        openTag = '<p>';
        closeTag = '</p>';
      }
      buf.write(openTag);
      _writeNodesToHtmlSync(
        buf,
        n.children,
        media,
        forAnki: forAnki,
        inlineBase64Media: inlineBase64Media,
        sharedMediaKeys: sharedMediaKeys,
        sharedMediaPool: sharedMediaPool,
      );
      buf.write(closeTag);
      return;
    }
    if (kind == 'T') {
      final hasCode = n.params.contains('C') || n.params.contains('code');
      final hasB = n.params.contains('B');
      final hasI = n.params.contains('I');
      final hasU = n.params.contains('U');
      final hasS = n.params.contains('S') || n.params.contains('del');
      final hasMark = n.params.contains('mark');
      final hasUp = n.params.contains('up');
      final hasDown = n.params.contains('down');
      final fg = n.param('fg/');
      final bg = n.param('bg/');
      final rawLink = n.param('link/');
      final safeLink = rawLink == null ? null : _safeHref(rawLink);
      final hasColorSpan = fg != null || bg != null;

      if (safeLink != null) {
        buf.write('<a href="');
        _writeEscHtml(buf, safeLink);
        buf.write('">');
      }
      if (hasColorSpan) {
        buf.write('<span style="');
        if (fg != null) {
          buf
            ..write('color:')
            ..write(fg)
            ..write(';');
        }
        if (bg != null) {
          buf
            ..write('background-color:')
            ..write(bg)
            ..write(';padding:0 2px;border-radius:3px;');
        }
        buf.write('">');
      }
      if (hasMark) buf.write('<mark>');
      if (hasS) buf.write('<s>');
      if (hasU) buf.write('<u>');
      if (hasI) buf.write('<i>');
      if (hasB) buf.write('<b>');
      if (hasUp) buf.write('<sup>');
      if (hasDown) buf.write('<sub>');
      if (hasCode) buf.write('<code>');

      if (n.children.isNotEmpty) {
        _writeNodesToHtmlSync(
          buf,
          n.children,
          media,
          forAnki: forAnki,
          inlineBase64Media: inlineBase64Media,
          sharedMediaKeys: sharedMediaKeys,
          sharedMediaPool: sharedMediaPool,
        );
      } else {
        _writeEscHtml(buf, n.text);
      }

      if (hasCode) buf.write('</code>');
      if (hasDown) buf.write('</sub>');
      if (hasUp) buf.write('</sup>');
      if (hasB) buf.write('</b>');
      if (hasI) buf.write('</i>');
      if (hasU) buf.write('</u>');
      if (hasS) buf.write('</s>');
      if (hasMark) buf.write('</mark>');
      if (hasColorSpan) buf.write('</span>');
      if (safeLink != null) buf.write('</a>');
      return;
    }
    _writeEscHtml(buf, n.text);
  }

  for (var i = start; i < limit; i++) {
    writeNode(nodes[i]);
  }
}

/// 导出为标准 Anki `.apkg` 牌组包（全平台内存 SQLite 生成，兼容 Anki 桌面/移动端与 Mecard 重导入）。
Future<Uint8List> exportDeckAsApkg(AppStore store, String deckId) async {
  final deck = await store.deck(deckId);
  if (deck == null) throw const FormatException('牌组不存在');
  final cards = await store.cardsForUpdate(deckId);
  final media = _MediaCollector();
  await media.prefetch(store, cards);
  final parser = CardSyntaxParser();
  final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;

  // 收集所有章节子牌组并分配唯一 deckId
  final subDecks = <String, int>{'': 1000};
  var nextDid = 1001;
  for (final c in cards) {
    if (c.chapter.isNotEmpty && !subDecks.containsKey(c.chapter)) {
      subDecks[c.chapter] = nextDid++;
    }
  }

  final decksJson = <String, dynamic>{
    for (final e in subDecks.entries)
      '${e.value}': {
        'id': e.value,
        'name': e.key.isEmpty ? deck.name : '${deck.name}::${e.key}',
        'mod': nowSec,
        'usn': -1,
        'desc': e.key.isEmpty ? deck.description : '',
        'dyn': 0,
        'collapsed': false,
      },
  };

  final modelsJson = <String, dynamic>{
    '1': {
      'id': 1,
      'name': 'Mecard Basic',
      'type': 0,
      'mod': nowSec,
      'usn': -1,
      'sortf': 0,
      'did': 1000,
      'css': '.card { font-family: -apple-system, BlinkMacSystemFont, sans-serif; font-size: 18px; line-height: 1.6; }',
      'flds': [
        {
          'name': 'Front',
          'ord': 0,
          'sticky': false,
          'rtl': false,
          'font': 'Arial',
          'size': 20,
        },
        {
          'name': 'Back',
          'ord': 1,
          'sticky': false,
          'rtl': false,
          'font': 'Arial',
          'size': 20,
        },
      ],
      'tmpls': [
        {
          'name': 'Card 1',
          'ord': 0,
          'qfmt': '{{Front}}',
          'afmt': '{{FrontSide}}<hr id=answer>{{Back}}',
          'bqfmt': '',
          'bafmt': '',
        },
      ],
    },
    '2': {
      'id': 2,
      'name': 'Mecard Cloze',
      'type': 1,
      'mod': nowSec,
      'usn': -1,
      'sortf': 0,
      'did': 1000,
      'css': '.card { font-family: -apple-system, BlinkMacSystemFont, sans-serif; font-size: 18px; line-height: 1.6; } .cloze { font-weight: bold; color: #2563eb; }',
      'flds': [
        {
          'name': 'Text',
          'ord': 0,
          'sticky': false,
          'rtl': false,
          'font': 'Arial',
          'size': 20,
        },
        {
          'name': 'Extra',
          'ord': 1,
          'sticky': false,
          'rtl': false,
          'font': 'Arial',
          'size': 20,
        },
      ],
      'tmpls': [
        {
          'name': 'Cloze',
          'ord': 0,
          'qfmt': '{{cloze:Text}}',
          'afmt': '{{cloze:Text}}<br><hr id=answer>{{Extra}}',
          'bqfmt': '',
          'bafmt': '',
        },
      ],
    },
  };

  // 先在 Dart 异步阶段把每张卡渲染好并解析完所需媒体，再同步写入内存 SQLite。
  final prepared =
      <
        ({
          int nid,
          int mid,
          int did,
          String flds,
          String tags,
          String sfld,
          List<int> clozeOrds,
        })
      >[];

  final baseId = DateTime.now().millisecondsSinceEpoch;
  final qBuf = StringBuffer();
  final aBuf = StringBuffer();
  for (var i = 0; i < cards.length; i++) {
    final c = cards[i];
    final parsed = parser.parse(c.source);
    final nodes = parsed.nodes;
    var ansIdx = nodes.length;
    for (var j = 0; j < nodes.length; j++) {
      if (nodes[j].kind == 'answer') {
        ansIdx = j;
        break;
      }
    }

    qBuf.clear();
    _writeNodesToHtmlSync(qBuf, nodes, media, forAnki: true, end: ansIdx);
    final frontHtml = qBuf.toString();

    String backHtml;
    if (ansIdx + 1 < nodes.length) {
      aBuf.clear();
      _writeNodesToHtmlSync(
        aBuf,
        nodes,
        media,
        forAnki: true,
        start: ansIdx + 1,
      );
      backHtml = aBuf.toString();
    } else {
      backHtml = '';
    }

    final clozeMatches = _ankiClozeOrdRe.allMatches(frontHtml);
    final clozeOrds = {
      for (final m in clozeMatches) (int.tryParse(m[1] ?? '1') ?? 1) - 1,
    }.where((o) => o >= 0).toList()..sort();
    final isCloze = clozeOrds.isNotEmpty;
    final cleanTags = c.tags
        .map((t) => t.trim().replaceAll(_whitespaceRe, '_'))
        .where((t) => t.isNotEmpty)
        .toList();

    prepared.add((
      nid: baseId + i * 10,
      mid: isCloze ? 2 : 1,
      did: subDecks[c.chapter] ?? 1000,
      flds: '$frontHtml\x1f$backHtml',
      tags: cleanTags.isEmpty ? '' : ' ${cleanTags.join(' ')} ',
      sfld: parsed.questionText.trim(),
      clozeOrds: isCloze ? clozeOrds : const [0],
    ));
  }

  final sqliteBytes = await writeSqliteBytes((db) {
    db.execute('PRAGMA synchronous = OFF');
    db.execute('PRAGMA journal_mode = MEMORY');
    db.execute('BEGIN TRANSACTION');
    try {
      db.execute(
        'CREATE TABLE col (id INTEGER PRIMARY KEY, crt INTEGER NOT NULL, mod INTEGER NOT NULL, scm INTEGER NOT NULL, ver INTEGER NOT NULL, dty INTEGER NOT NULL, usn INTEGER NOT NULL, ls INTEGER NOT NULL, conf TEXT NOT NULL, models TEXT NOT NULL, decks TEXT NOT NULL, dconf TEXT NOT NULL, tags TEXT NOT NULL)',
      );
      db.execute(
        'CREATE TABLE notes (id INTEGER PRIMARY KEY, guid TEXT NOT NULL, mid INTEGER NOT NULL, mod INTEGER NOT NULL, usn INTEGER NOT NULL, tags TEXT NOT NULL, flds TEXT NOT NULL, sfld TEXT NOT NULL, csum INTEGER NOT NULL, flags INTEGER NOT NULL, data TEXT NOT NULL)',
      );
      db.execute(
        'CREATE TABLE cards (id INTEGER PRIMARY KEY, nid INTEGER NOT NULL, did INTEGER NOT NULL, ord INTEGER NOT NULL, mod INTEGER NOT NULL, usn INTEGER NOT NULL, type INTEGER NOT NULL, queue INTEGER NOT NULL, due INTEGER NOT NULL, ivl INTEGER NOT NULL, factor INTEGER NOT NULL, reps INTEGER NOT NULL, lapses INTEGER NOT NULL, left INTEGER NOT NULL, odue INTEGER NOT NULL, odid INTEGER NOT NULL, flags INTEGER NOT NULL, data TEXT NOT NULL)',
      );
      db.execute(
        'CREATE TABLE revlog (id INTEGER PRIMARY KEY, cid INTEGER NOT NULL, usn INTEGER NOT NULL, ease INTEGER NOT NULL, ivl INTEGER NOT NULL, lastIvl INTEGER NOT NULL, factor INTEGER NOT NULL, time INTEGER NOT NULL, type INTEGER NOT NULL)',
      );
      db.execute(
        'CREATE TABLE graves (usn INTEGER NOT NULL, oid INTEGER NOT NULL, type INTEGER NOT NULL)',
      );

      db.execute('INSERT INTO col VALUES (1,?,?,?,11,0,0,0,?,?,?,?,?)', [
        nowSec,
        nowSec * 1000,
        nowSec * 1000,
        jsonEncode({'schedVer': 2}),
        jsonEncode(modelsJson),
        jsonEncode(decksJson),
        jsonEncode({}),
        jsonEncode({}),
      ]);

      final insertNote = db.prepare(
        'INSERT INTO notes VALUES (?,?,?,?,?,?,?,?,?,?,?)',
      );
      final insertCard = db.prepare(
        'INSERT INTO cards VALUES (?,?,?,?,?,?,0,0,?,0,0,0,0,0,0,0,0,\'\')',
      );
      var cardIdSeq = baseId + 500000;
      try {
        for (final item in prepared) {
          insertNote.execute([
            item.nid,
            'mc_${item.nid}',
            item.mid,
            nowSec,
            -1,
            item.tags,
            item.flds,
            item.sfld,
            item.sfld.hashCode & 0x7fffffff,
            0,
            '',
          ]);
          for (final ord in item.clozeOrds) {
            insertCard.execute([
              cardIdSeq++,
              item.nid,
              item.did,
              ord,
              nowSec,
              -1,
              cardIdSeq,
            ]);
          }
        }
      } finally {
        insertNote.close();
        insertCard.close();
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  });

  final archive = Archive();
  archive.addFile(
    ArchiveFile('collection.anki2', sqliteBytes.length, sqliteBytes),
  );
  final mediaMap = <String, String>{};
  var mediaIndex = 0;
  for (final entry in media.byId.values) {
    final key = '${mediaIndex++}';
    mediaMap[key] = entry.fileName;
    archive.addFile(
      ArchiveFile.noCompress(key, entry.bytes.length, entry.bytes),
    );
  }
  final mediaJsonBytes = utf8.encode(jsonEncode(mediaMap));
  archive.addFile(ArchiveFile('media', mediaJsonBytes.length, mediaJsonBytes));

  return kIsWeb
      ? _encodeZipArchive(archive)
      : compute(_encodeZipArchive, archive);
}

/// 导出为 Obsidian 兼容 Markdown 笔记包（按章节分 `.md` 文件 + `assets/` 媒体目录，打包 `.zip`）。
Future<Uint8List> exportDeckAsMarkdownZip(AppStore store, String deckId) async {
  final deck = await store.deck(deckId);
  if (deck == null) throw const FormatException('牌组不存在');
  final cards = await store.cardsForUpdate(deckId);
  final media = _MediaCollector();
  await media.prefetch(store, cards);
  final parser = CardSyntaxParser();

  String toMarkdown(String source) {
    final parsed = parser.parse(source);
    final buf = StringBuffer();
    for (final n in parsed.nodes) {
      if (n.kind == 'answer') {
        buf.write('\n---\n');
      } else if (n.kind == 'Pic' || n.kind == 'Mask') {
        final fileName = media.cachedFileName(n.param('id/'));
        buf.write(
          fileName == null ? '[图片]\n' : '![$fileName](assets/$fileName)\n',
        );
      } else if (n.kind == 'Audio') {
        final fileName = media.cachedFileName(n.param('id/'));
        buf.write(fileName == null ? '[音频]\n' : '![[$fileName]]\n');
      } else if (n.kind == 'Code') {
        final lang = n.params.firstOrNull ?? '';
        buf.write('\n```$lang\n${n.text}\n```\n');
      } else if (n.kind == 'E') {
        final inline = n.params.contains('inline');
        buf.write(inline ? '\$${n.text}\$' : '\n\$\$\n${n.text}\n\$\$\n');
      } else if (n.kind == 'F') {
        buf.write('==${n.text}==');
      } else if (n.kind == 'Quote') {
        buf.write('\n${n.text.split('\n').map((l) => '> $l').join('\n')}\n');
      } else if (n.kind == 'P') {
        final inner = n.children.map((c) => c.text).join();
        if (n.params.contains('H1')) {
          buf.write('\n# $inner\n');
        } else if (n.params.contains('H2')) {
          buf.write('\n## $inner\n');
        } else if (n.params.contains('H3')) {
          buf.write('\n### $inner\n');
        } else if (n.params.contains('L')) {
          buf.write('- $inner\n');
        } else if (n.param('OL/') case final numStr?) {
          buf.write('$numStr. $inner\n');
        } else {
          buf.write('$inner\n');
        }
      } else if (n.kind == 'T') {
        var text = n.text;
        if (n.params.contains('C')) text = '`$text`';
        if (n.params.contains('B')) text = '**$text**';
        if (n.params.contains('I')) text = '*$text*';
        if (n.params.contains('S')) text = '~~$text~~';
        if (n.params.contains('mark')) text = '==$text==';
        if (n.param('link/') case final link?) text = '[$text]($link)';
        buf.write(text);
      } else if (n.choice != null) {
        for (final opt in n.choice!.options) {
          buf.write('${opt.correct ? '- [x] ' : '- [ ] '}${opt.text}\n');
        }
      } else if (n.matchQuestion != null) {
        buf.write('| 题目项 | 对应答案 |\n| --- | --- |\n');
        for (final p in n.matchQuestion!.pairs) {
          buf.write('| ${p.leftText} | ${p.rightText} |\n');
        }
      } else if (n.table != null) {
        buf.write('\n${n.text}\n');
      } else if (n.typeQuestion != null) {
        buf.write('==${n.typeQuestion!.primaryAnswer}==');
      } else {
        buf.write(n.text);
      }
    }
    return buf.toString().trim();
  }

  final byChapter = <String, List<StudyCard>>{};
  for (final c in cards) {
    byChapter
        .putIfAbsent(c.chapter.isEmpty ? '未分类' : c.chapter, () => [])
        .add(c);
  }

  final archive = Archive();
  final indexBuf = StringBuffer()
    ..writeln('# ${deck.name}')
    ..writeln()
    ..writeln('> 共 ${cards.length} 张卡片 · 导出自 Mecard')
    ..writeln();

  final usedMdNames = <String>{'readme.md'};
  for (final entry in byChapter.entries) {
    final baseStem = _safeFileSegment(entry.key, fallback: 'chapter');
    var stem = baseStem;
    var suffix = 2;
    while (!usedMdNames.add('${stem.toLowerCase()}.md')) {
      stem = '${baseStem}_$suffix';
      suffix++;
    }
    final fileName = '$stem.md';
    indexBuf.writeln('- [[$stem]] (${entry.value.length} 张)');
    final md = StringBuffer()
      ..writeln('---')
      ..writeln('deck: "${deck.name.replaceAll('"', '\\"')}"')
      ..writeln('chapter: "${entry.key.replaceAll('"', '\\"')}"')
      ..writeln('---')
      ..writeln()
      ..writeln('# ${entry.key}')
      ..writeln();
    for (var i = 0; i < entry.value.length; i++) {
      final card = entry.value[i];
      if (i > 0) md.writeln('\n===CARD===\n');
      if (card.tags.isNotEmpty) {
        md.writeln(card.tags.map((t) => '#$t').join(' '));
        md.writeln();
      }
      md.writeln(toMarkdown(card.source));
    }
    final bytes = utf8.encode(md.toString());
    archive.addFile(ArchiveFile(fileName, bytes.length, bytes));
  }

  final readmeBytes = utf8.encode(indexBuf.toString());
  archive.addFile(ArchiveFile('README.md', readmeBytes.length, readmeBytes));
  for (final m in media.byId.values) {
    archive.addFile(
      ArchiveFile.noCompress('assets/${m.fileName}', m.bytes.length, m.bytes),
    );
  }
  return kIsWeb
      ? _encodeZipArchive(archive)
      : compute(_encodeZipArchive, archive);
}

/// 导出为离线交互式可打印讲义 / 错题本 `.html`：
/// - 离线原生 MathML 渲染全部 LaTeX 公式（零外部 CDN，断网与打印 PDF 均矢量高清）；
/// - 完整还原表格对齐、图片遮挡、单选/多选、匹配题、拼写题、音频与朗读、代码块与引用跳转；
/// - 内置搜索过滤、章节筛选、自测隐藏答案（支持单卡/单空/单遮挡点击揭晓）、深浅主题与 A4 打印样式。
Future<Uint8List> exportDeckAsPrintableHtml(
  AppStore store,
  String deckId, {
  bool onlyDifficultOrFavorite = false,
}) async {
  final deck = await store.deck(deckId);
  if (deck == null) throw const FormatException('牌组不存在');
  var cards = await store.cardsForUpdate(deckId);
  if (onlyDifficultOrFavorite) {
    cards = cards
        .where((c) => c.favorite || c.tags.contains('反复遗忘') || c.flag > 0)
        .toList();
  }
  final media = _MediaCollector();
  await media.prefetch(store, cards);
  final input = (
    deckName: deck.name,
    deckDescription: deck.description,
    onlyDifficultOrFavorite: onlyDifficultOrFavorite,
    cards: cards,
    mediaById: Map<String, ({String fileName, Uint8List bytes})>.from(
      media.byId,
    ),
    refCounts: Map<String, int>.from(media.refCounts),
    now: DateTime.now(),
  );
  return kIsWeb || cards.length < 80
      ? _renderPrintableHtmlWorker(input)
      : compute(_renderPrintableHtmlWorker, input);
}

Uint8List _renderPrintableHtmlWorker(
  ({
    String deckName,
    String deckDescription,
    bool onlyDifficultOrFavorite,
    List<StudyCard> cards,
    Map<String, ({String fileName, Uint8List bytes})> mediaById,
    Map<String, int> refCounts,
    DateTime now,
  })
  input,
) {
  final cards = input.cards;
  final media = _MediaCollector()
    ..byId.addAll(input.mediaById)
    ..refCounts.addAll(input.refCounts);
  final parser = CardSyntaxParser();

  final byChapter = <String, List<StudyCard>>{};
  for (final c in cards) {
    byChapter
        .putIfAbsent(c.chapter.isEmpty ? '未分类' : c.chapter, () => [])
        .add(c);
  }

  // 被多卡重复引用的较大媒体（≥ 4KB）抽离到文末共享池，避免 Base64 重复拷贝与输出文件体积膨胀。
  final sharedMediaKeys = <String, String>{};
  final sharedMediaPool = <String, String>{};
  var sharedSeq = 0;
  for (final e in media.byId.entries) {
    if ((media.refCounts[e.key] ?? 0) >= 2 && e.value.bytes.length >= 4096) {
      sharedMediaKeys[e.key] = 'm${sharedSeq++}';
    }
  }

  final now = input.now;
  final exportDate =
      '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  final modeLabel = input.onlyDifficultOrFavorite ? '精选错题与重点讲义' : '完整复习讲义';
  final trimmedDesc = input.deckDescription.trim();

  final out = StringBuffer()
    ..write(
      '<!DOCTYPE html>\n<html lang="zh-CN">\n<head>\n<meta charset="utf-8">\n'
      '<meta name="viewport" content="width=device-width, initial-scale=1">\n<title>',
    );
  _writeEscHtml(out, input.deckName);
  out
    ..write(' — Mecard 讲义</title>\n')
    ..write(_printableHtmlStyleAndNav)
    ..write('<header class="hero">\n  <div class="hero-kicker">Mecard 离线讲义 · ')
    ..write(modeLabel)
    ..write('</div>\n  <h1>');
  _writeEscHtml(out, input.deckName);
  out.write('</h1>\n');
  if (trimmedDesc.isNotEmpty) {
    out.write('  <p class="hero-desc">');
    _writeEscHtml(out, trimmedDesc);
    out.write('</p>\n');
  }
  out
    ..write(
      '  <div class="hero-stats">\n    <span>卡片 <strong id="visibleCount">',
    )
    ..write(cards.length)
    ..write('</strong> / ')
    ..write(cards.length)
    ..write(' 张</span>\n    <span>章节 <strong>')
    ..write(byChapter.length)
    ..write('</strong> 个</span>\n    <span>导出日期 <strong>')
    ..write(exportDate)
    ..write('</strong></span>\n  </div>\n</header>\n');

  if (byChapter.length > 1) {
    out
      ..write(
        '<div class="toc"><button type="button" class="toc-chip active" data-chapter="all" onclick="filterChapter(\'all\', this)">'
        '<span>全部章节</span><span class="toc-cnt">',
      )
      ..write(cards.length)
      ..write('</span></button>');
    var tocIdx = 0;
    for (final entry in byChapter.entries) {
      tocIdx++;
      final chapterKey = 'ch-$tocIdx';
      out
        ..write('<button type="button" class="toc-chip" data-chapter="')
        ..write(chapterKey)
        ..write('" onclick="filterChapter(\'')
        ..write(chapterKey)
        ..write('\', this)"><span>');
      _writeEscHtml(out, entry.key);
      out
        ..write('</span><span class="toc-cnt">')
        ..write(entry.value.length)
        ..write('</span></button>\n');
    }
    out.write('</div>\n');
  }

  if (cards.isEmpty) {
    out.write('<div class="empty-tip">当前范围内暂无可导出的卡片。</div>\n');
  } else {
    var index = 0;
    var chapterIdx = 0;
    for (final entry in byChapter.entries) {
      chapterIdx++;
      final chapterKey = 'ch-$chapterIdx';
      final chapterLower = entry.key.toLowerCase();
      out
        ..write('<section class="chapter" id="')
        ..write(chapterKey)
        ..write('" data-chapter="')
        ..write(chapterKey)
        ..write('">\n<div class="chapter-head"><h2>');
      _writeEscHtml(out, entry.key);
      out
        ..write('</h2><span class="chapter-cnt">')
        ..write(entry.value.length)
        ..write(' 张</span></div>\n');

      for (final c in entry.value) {
        index++;
        final parsed = parser.parse(c.source);
        final nodes = parsed.nodes;
        var ansIdx = nodes.length;
        for (var j = 0; j < nodes.length; j++) {
          if (nodes[j].kind == 'answer') {
            ansIdx = j;
            break;
          }
        }
        final hasBack =
            ansIdx + 1 < nodes.length &&
            _hasRenderableNodes(nodes, ansIdx + 1, nodes.length);

        out.write('<article class="card" id="card-');
        _writeEscHtml(out, c.id);
        out
          ..write('" data-chapter="')
          ..write(chapterKey)
          ..write('" data-search="');
        _writeEscHtml(out, chapterLower);
        for (final t in c.tags) {
          out.write(' ');
          _writeLowerEscHtml(out, t);
        }
        out.write(' ');
        _writeLowerEscHtml(out, parsed.plainText);
        out.write(
          '">\n  <div class="meta">\n    <div class="meta-left">\n      <span class="num">',
        );
        if (index < 10) out.write('0');
        out
          ..write(index)
          ..write('</span>');
        if (c.favorite) {
          out.write('<span class="fav" title="已收藏">★</span>');
        }
        for (final t in c.tags) {
          out.write('<span class="tag">#');
          _writeEscHtml(out, t);
          out.write('</span>');
        }
        out.write(
          '</div>\n    <button type="button" class="card-reveal-btn" onclick="toggleCardReveal(this)">显示本题答案</button>\n'
          '  </div>\n  <div class="front">',
        );
        _writeNodesToHtmlSync(
          out,
          nodes,
          media,
          forAnki: false,
          inlineBase64Media: true,
          sharedMediaKeys: sharedMediaKeys.isEmpty ? null : sharedMediaKeys,
          sharedMediaPool: sharedMediaKeys.isEmpty ? null : sharedMediaPool,
          end: ansIdx,
        );
        out.write('</div>\n');
        if (hasBack) {
          out.write(
            '  <div class="back"><div class="back-label"><span>解 答</span></div><div class="back-body">',
          );
          _writeNodesToHtmlSync(
            out,
            nodes,
            media,
            forAnki: false,
            inlineBase64Media: true,
            sharedMediaKeys: sharedMediaKeys.isEmpty ? null : sharedMediaKeys,
            sharedMediaPool: sharedMediaKeys.isEmpty ? null : sharedMediaPool,
            start: ansIdx + 1,
          );
          out.write('</div></div>\n');
        }
        out.write('</article>\n');
      }
      out.write('</section>\n');
    }
  }

  out.write(
    '<div id="noMatch" class="empty-tip hidden">没有找到匹配该条件的卡片。</div>\n'
    '</main>\n<script>\n',
  );
  if (sharedMediaPool.isNotEmpty) {
    out.write('const __M={');
    var first = true;
    for (final e in sharedMediaPool.entries) {
      if (!first) out.write(',');
      first = false;
      out
        ..write('"')
        ..write(e.key)
        ..write('":"')
        ..write(e.value)
        ..write('"');
    }
    out.write(
      '};\n'
      'document.querySelectorAll(\'[data-mid]\').forEach((el)=>{const u=__M[el.dataset.mid];if(u)el.src=u;});\n',
    );
  }
  out
    ..write('const __EMPTY=')
    ..write(cards.isEmpty ? 'true' : 'false')
    ..write(';\n')
    ..write(_printableHtmlScriptTail);

  return utf8.encode(out.toString());
}

const _printableHtmlStyleAndNav = '''<style>
  :root {
    color-scheme: light;
    --bg: #f3f5fa;
    --surface: #ffffff;
    --surface-soft: #f7f9fc;
    --surface-muted: #eef2f8;
    --text: #182032;
    --text-muted: #5c687e;
    --border: rgba(24, 32, 50, 0.10);
    --border-strong: rgba(24, 32, 50, 0.16);
    --accent: #3b5bdb;
    --accent-soft: rgba(59, 91, 219, 0.11);
    --accent-text: #2b44a8;
    --success: #16a34a;
    --success-soft: rgba(22, 163, 74, 0.11);
    --mark-bg: #fff0a6;
    --mark-fg: #2d2200;
    --glass: rgba(255, 255, 255, 0.78);
    --shadow: 0 2px 10px rgba(24, 32, 50, 0.04), 0 1px 2px rgba(24, 32, 50, 0.04);
    --shadow-float: 0 8px 30px rgba(24, 32, 50, 0.09);
  }
  :root[data-theme="dark"] {
    color-scheme: dark;
    --bg: #0f131c;
    --surface: #171d2a;
    --surface-soft: #1d2536;
    --surface-muted: #242e42;
    --text: #e8edf7;
    --text-muted: #96a3ba;
    --border: rgba(226, 234, 248, 0.10);
    --border-strong: rgba(226, 234, 248, 0.18);
    --accent: #7aa2ff;
    --accent-soft: rgba(122, 162, 255, 0.16);
    --accent-text: #b7ceff;
    --success: #4ade80;
    --success-soft: rgba(74, 222, 128, 0.14);
    --mark-bg: #5a4a10;
    --mark-fg: #fff3c4;
    --glass: rgba(23, 29, 42, 0.80);
    --shadow: 0 2px 12px rgba(0, 0, 0, 0.25);
    --shadow-float: 0 10px 32px rgba(0, 0, 0, 0.42);
  }
  * { box-sizing: border-box; }
  html { scroll-behavior: smooth; }
  body {
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", sans-serif;
    color: var(--text);
    background: var(--bg);
    margin: 0;
    padding: 0 16px 64px;
    line-height: 1.7;
    -webkit-font-smoothing: antialiased;
  }
  .topbar {
    position: sticky;
    top: 12px;
    z-index: 30;
    max-width: 880px;
    margin: 14px auto 20px;
    padding: 10px 14px;
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 10px;
    background: var(--glass);
    backdrop-filter: blur(18px) saturate(160%);
    -webkit-backdrop-filter: blur(18px) saturate(160%);
    border: 1px solid var(--border);
    border-radius: 20px;
    box-shadow: var(--shadow-float);
  }
  .search-wrap {
    position: relative;
    flex: 1 1 200px;
    min-width: 160px;
  }
  .search-wrap input {
    width: 100%;
    padding: 8px 12px 8px 34px;
    border-radius: 12px;
    border: 1px solid var(--border);
    background: var(--surface-soft);
    color: var(--text);
    font-size: 13.5px;
    outline: none;
    transition: border-color .16s ease, background .16s ease;
  }
  .search-wrap input:focus {
    border-color: var(--accent);
    background: var(--surface);
  }
  .search-icon {
    position: absolute;
    left: 11px;
    top: 50%;
    transform: translateY(-50%);
    font-size: 13px;
    color: var(--text-muted);
    pointer-events: none;
  }
  .tools { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
  .btn {
    appearance: none;
    padding: 7px 13px;
    border-radius: 12px;
    border: 1px solid var(--border);
    background: var(--surface);
    color: var(--text);
    cursor: pointer;
    font-size: 13px;
    font-weight: 500;
    transition: background .16s ease, border-color .16s ease, transform .12s ease;
  }
  .btn:hover { border-color: var(--border-strong); background: var(--surface-soft); }
  .btn:active { transform: scale(.98); }
  .btn.active { background: var(--accent-soft); color: var(--accent-text); border-color: transparent; font-weight: 600; }
  .btn.primary { background: var(--accent); color: #fff; border-color: transparent; font-weight: 600; }
  .btn.primary:hover { filter: brightness(1.06); }
  .wrap { max-width: 880px; margin: 0 auto; }
  .hero {
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: 24px;
    padding: 26px 28px 22px;
    margin-bottom: 18px;
    box-shadow: var(--shadow);
  }
  .hero-kicker {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    font-size: 12px;
    font-weight: 600;
    color: var(--accent-text);
    background: var(--accent-soft);
    padding: 3px 10px;
    border-radius: 999px;
    margin-bottom: 10px;
  }
  .hero h1 { margin: 0; font-size: 28px; line-height: 1.3; letter-spacing: -0.02em; }
  .hero-desc { margin: 8px 0 0; color: var(--text-muted); font-size: 14.5px; }
  .hero-stats {
    display: flex;
    flex-wrap: wrap;
    gap: 16px;
    margin-top: 16px;
    padding-top: 14px;
    border-top: 1px solid var(--border);
    font-size: 13px;
    color: var(--text-muted);
  }
  .hero-stats strong { color: var(--text); font-weight: 600; }
  .toc {
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
    margin-bottom: 20px;
  }
  .toc-chip {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    padding: 6px 12px;
    border-radius: 999px;
    border: 1px solid var(--border);
    background: var(--surface);
    color: var(--text-muted);
    font-size: 12.5px;
    cursor: pointer;
    transition: all .16s ease;
  }
  .toc-chip:hover { color: var(--text); border-color: var(--border-strong); }
  .toc-chip.active { background: var(--accent-soft); color: var(--accent-text); border-color: transparent; font-weight: 600; }
  .toc-cnt { font-size: 11px; opacity: .75; font-variant-numeric: tabular-nums; }
  .chapter { margin-bottom: 28px; }
  .chapter-head {
    display: flex;
    align-items: baseline;
    justify-content: space-between;
    gap: 12px;
    margin: 26px 4px 12px;
    padding-bottom: 8px;
    border-bottom: 1px solid var(--border);
    break-after: avoid;
  }
  .chapter-head h2 { margin: 0; font-size: 18px; font-weight: 700; letter-spacing: -0.01em; }
  .chapter-cnt { font-size: 12.5px; color: var(--text-muted); font-variant-numeric: tabular-nums; }
  .card {
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: 20px;
    padding: 20px 22px;
    margin-bottom: 14px;
    box-shadow: var(--shadow);
    break-inside: avoid;
    scroll-margin-top: 86px;
  }
  .meta {
    display: flex;
    justify-content: space-between;
    align-items: center;
    gap: 8px;
    margin-bottom: 12px;
  }
  .meta-left {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 6px;
    font-size: 12px;
    color: var(--text-muted);
  }
  .num {
    font-weight: 700;
    font-size: 11.5px;
    font-variant-numeric: tabular-nums;
    color: var(--accent-text);
    background: var(--accent-soft);
    padding: 2px 8px;
    border-radius: 8px;
  }
  .fav { color: #f59e0b; font-size: 14px; line-height: 1; }
  .tag {
    background: var(--surface-muted);
    color: var(--text-muted);
    padding: 2px 8px;
    border-radius: 8px;
    font-size: 11.5px;
  }
  .card-reveal-btn {
    display: none;
    padding: 4px 10px;
    border-radius: 999px;
    border: 1px solid var(--border);
    background: var(--surface-soft);
    color: var(--accent-text);
    font-size: 12px;
    font-weight: 500;
    cursor: pointer;
  }
  body.hide-answers .card-reveal-btn { display: inline-flex; }
  .front { font-size: 15.5px; }
  .front > :first-child, .back-body > :first-child { margin-top: 0; }
  .front > :last-child, .back-body > :last-child { margin-bottom: 0; }
  .front h1, .back-body h1 { font-size: 1.32em; margin: 12px 0 8px; line-height: 1.35; }
  .front h2, .back-body h2 { font-size: 1.18em; margin: 12px 0 6px; line-height: 1.4; }
  .front h3, .back-body h3 { font-size: 1.08em; margin: 10px 0 6px; }
  .front h4, .back-body h4 { font-size: 1em; margin: 8px 0 4px; color: var(--text-muted); }
  p { margin: 8px 0; }
  .back { margin-top: 16px; }
  .back-label {
    display: flex;
    align-items: center;
    gap: 10px;
    margin-bottom: 10px;
    font-size: 11px;
    letter-spacing: 0.16em;
    color: var(--text-muted);
  }
  .back-label::before, .back-label::after {
    content: "";
    flex: 1;
    height: 1px;
    background: var(--border);
  }
  .back-body { font-size: 15px; color: var(--text); }
  /* 隐藏答案（自测模式） */
  body.hide-answers .card:not(.revealed) .back { display: none; }
  .cloze {
    display: inline-block;
    background: var(--accent-soft);
    color: var(--accent-text);
    padding: 0 7px;
    border-radius: 7px;
    font-weight: 600;
    cursor: pointer;
    transition: all .16s ease;
  }
  body.hide-answers .card:not(.revealed) .cloze:not(.peek) {
    background: var(--surface-muted);
    color: transparent;
    position: relative;
    min-width: 44px;
    user-select: none;
  }
  body.hide-answers .card:not(.revealed) .cloze:not(.peek)::after {
    content: attr(data-hint);
    position: absolute;
    inset: 0;
    display: flex;
    align-items: center;
    justify-content: center;
    color: var(--text-muted);
    font-size: 11.5px;
    font-weight: 500;
  }
  /* 离线 MathML 公式样式 */
  math {
    font-family: "Cambria Math", "STIX Two Math", "Latin Modern Math", "Apple Symbols", serif;
    font-size: 1.06em;
  }
  .math-inline {
    display: inline-block;
    padding: 0 3px;
    vertical-align: middle;
  }
  .math-block {
    margin: 12px 0;
    padding: 14px 16px;
    background: var(--surface-soft);
    border: 1px solid var(--border);
    border-radius: 14px;
    overflow-x: auto;
    text-align: center;
  }
  .math-block math { font-size: 1.18em; }
  mark { background: var(--mark-bg); color: var(--mark-fg); padding: 1px 4px; border-radius: 4px; }
  code {
    font-family: ui-monospace, SFMono-Regular, "JetBrains Mono", Consolas, monospace;
    font-size: 0.88em;
    background: var(--surface-muted);
    padding: 2px 6px;
    border-radius: 6px;
  }
  .code-card {
    margin: 12px 0;
    border: 1px solid var(--border);
    border-radius: 14px;
    overflow: hidden;
    background: var(--surface-soft);
  }
  .code-bar {
    display: flex;
    justify-content: space-between;
    align-items: center;
    padding: 6px 12px;
    font-size: 11px;
    font-weight: 600;
    letter-spacing: 0.05em;
    color: var(--text-muted);
    background: var(--surface-muted);
    border-bottom: 1px solid var(--border);
  }
  .copy-btn {
    padding: 2px 8px;
    border-radius: 6px;
    border: 1px solid var(--border);
    background: var(--surface);
    color: var(--text-muted);
    font-size: 11px;
    cursor: pointer;
  }
  .copy-btn:hover { color: var(--text); }
  .code-card pre {
    margin: 0;
    padding: 12px 14px;
    overflow-x: auto;
    font-size: 13px;
    line-height: 1.55;
  }
  .code-card pre code { background: none; padding: 0; font-size: inherit; }
  blockquote {
    margin: 10px 0;
    padding: 8px 14px;
    border-left: 3px solid var(--accent);
    background: var(--surface-soft);
    border-radius: 0 12px 12px 0;
    color: var(--text-muted);
  }
  .table-wrap {
    margin: 12px 0;
    border: 1px solid var(--border);
    border-radius: 14px;
    overflow-x: auto;
    background: var(--surface);
  }
  table { border-collapse: collapse; width: 100%; font-size: 14px; }
  th, td { border-bottom: 1px solid var(--border); border-right: 1px solid var(--border); padding: 9px 12px; }
  th:last-child, td:last-child { border-right: none; }
  tbody tr:last-child td { border-bottom: none; }
  th { background: var(--surface-muted); font-weight: 600; }
  tbody tr:nth-child(even) { background: var(--surface-soft); }
  /* 题型卡片 */
  .q-box {
    margin: 12px 0;
    padding: 12px 14px;
    background: var(--surface-soft);
    border: 1px solid var(--border);
    border-radius: 16px;
  }
  .q-head {
    font-size: 12px;
    font-weight: 600;
    color: var(--text-muted);
    margin-bottom: 8px;
  }
  .choice-list { list-style: none; margin: 0; padding: 0; display: grid; gap: 7px; }
  .choice-item {
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 8px 12px;
    border-radius: 12px;
    border: 1px solid var(--border);
    background: var(--surface);
  }
  .opt-key {
    width: 24px;
    height: 24px;
    flex-shrink: 0;
    border-radius: 8px;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    font-size: 12px;
    font-weight: 700;
    background: var(--surface-muted);
    color: var(--text-muted);
  }
  .opt-body { flex: 1; }
  .opt-mark { color: var(--success); font-weight: 700; font-size: 14px; }
  .choice-item.is-correct { background: var(--success-soft); border-color: rgba(22, 163, 74, 0.28); }
  .choice-item.is-correct .opt-key { background: var(--success); color: #fff; }
  body.hide-answers .card:not(.revealed) .choice-item.is-correct {
    background: var(--surface);
    border-color: var(--border);
  }
  body.hide-answers .card:not(.revealed) .choice-item.is-correct .opt-key {
    background: var(--surface-muted);
    color: var(--text-muted);
  }
  body.hide-answers .card:not(.revealed) .choice-item.is-correct .opt-mark { display: none; }
  .match-list { display: grid; gap: 7px; }
  .match-row {
    display: grid;
    grid-template-columns: 24px 1fr auto 1fr;
    align-items: center;
    gap: 8px;
    padding: 8px 12px;
    border-radius: 12px;
    background: var(--surface);
    border: 1px solid var(--border);
    cursor: pointer;
  }
  .match-idx {
    width: 22px;
    height: 22px;
    border-radius: 999px;
    background: var(--accent-soft);
    color: var(--accent-text);
    font-size: 11.5px;
    font-weight: 700;
    display: inline-flex;
    align-items: center;
    justify-content: center;
  }
  .match-arrow { color: var(--text-muted); font-size: 13px; }
  .match-right { font-weight: 500; transition: filter .16s ease, opacity .16s ease; }
  body.hide-answers .card:not(.revealed) .match-row:not(.peek) .match-right {
    color: transparent;
    background: var(--surface-muted);
    border-radius: 6px;
    user-select: none;
  }
  .q-type {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    cursor: pointer;
  }
  .q-type-label { font-size: 12px; font-weight: 600; color: var(--text-muted); }
  .q-type-ans {
    font-weight: 600;
    color: var(--accent-text);
    background: var(--accent-soft);
    padding: 3px 10px;
    border-radius: 9px;
  }
  .type-alt { font-weight: 400; font-size: 12.5px; opacity: .8; }
  body.hide-answers .card:not(.revealed) .q-type:not(.peek) .q-type-ans {
    background: var(--surface-muted);
    color: transparent;
    position: relative;
    min-width: 90px;
  }
  body.hide-answers .card:not(.revealed) .q-type:not(.peek) .q-type-ans::after {
    content: attr(data-hint);
    position: absolute;
    inset: 0;
    display: flex;
    align-items: center;
    justify-content: center;
    color: var(--text-muted);
    font-size: 12px;
    font-weight: 500;
  }
  /* 媒体、遮挡、音频、引用 */
  figure.media { margin: 12px 0; text-align: center; }
  figure.media img { max-width: 100%; max-height: 360px; border-radius: 12px; display: block; margin: 0 auto; }
  .mask-stage { position: relative; display: inline-block; max-width: 100%; line-height: 0; }
  .mask-stage img { display: block; max-width: 100%; max-height: 380px; border-radius: 12px; }
  .mask-box {
    position: absolute;
    padding: 0;
    border: 2px solid var(--accent);
    border-radius: 8px;
    background: rgba(59, 91, 219, 0.16);
    color: var(--accent-text);
    font-size: 11px;
    font-weight: 700;
    cursor: pointer;
    display: flex;
    align-items: flex-start;
    justify-content: flex-start;
    transition: background .16s ease;
  }
  .mask-box span {
    background: var(--accent);
    color: #fff;
    border-radius: 5px;
    padding: 1px 5px;
    margin: 2px;
    line-height: 1.2;
  }
  body.hide-answers .card:not(.revealed) .mask-box:not(.peek) {
    background: var(--accent);
    align-items: center;
    justify-content: center;
  }
  body.hide-answers .card:not(.revealed) .mask-box:not(.peek) span {
    background: rgba(255, 255, 255, 0.22);
    font-size: 13px;
    padding: 2px 7px;
  }
  .audio-card {
    margin: 10px 0;
    padding: 10px 14px;
    border-radius: 14px;
    border: 1px solid var(--border);
    background: var(--surface-soft);
  }
  .audio-label { font-size: 12.5px; color: var(--text-muted); margin-bottom: 6px; }
  .audio-card audio { width: 100%; height: 36px; }
  .audio-pill, .speak-pill, .ref-chip {
    display: inline-flex;
    align-items: center;
    gap: 5px;
    padding: 4px 11px;
    border-radius: 999px;
    border: 1px solid var(--border);
    background: var(--surface-soft);
    color: var(--accent-text);
    font-size: 13px;
    font-weight: 500;
    text-decoration: none;
    cursor: pointer;
  }
  .empty-tip {
    text-align: center;
    padding: 48px 20px;
    color: var(--text-muted);
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: 20px;
  }
  .hidden { display: none !important; }
  @page { margin: 14mm 12mm; }
  @media print {
    :root, :root[data-theme="dark"] {
      color-scheme: light;
      --bg: #fff;
      --surface: #fff;
      --surface-soft: #f8fafc;
      --surface-muted: #f1f5f9;
      --text: #111827;
      --text-muted: #4b5563;
      --border: #d1d5db;
      --accent: #2563eb;
      --accent-soft: #eff6ff;
      --accent-text: #1d4ed8;
    }
    body { background: #fff; padding: 0; }
    .topbar, .toc, .copy-btn, .card-reveal-btn { display: none !important; }
    .hero, .card { box-shadow: none; border-color: #d1d5db; }
    .hero { padding: 16px 18px; }
    .card { padding: 14px 16px; }
    .audio-card audio { display: none; }
  }
</style>
</head>
<body>
<nav class="topbar" aria-label="讲义工具栏">
  <div class="search-wrap">
    <span class="search-icon">⌕</span>
    <input id="searchInput" type="search" placeholder="搜索卡片、标签或章节…" oninput="applyFilters()">
  </div>
  <div class="tools">
    <button type="button" class="btn" id="quizBtn" onclick="toggleAnswers()">自测隐藏答案</button>
    <button type="button" class="btn" id="themeBtn" onclick="toggleTheme()">深色</button>
    <button type="button" class="btn primary" onclick="window.print()">打印 / PDF</button>
  </div>
</nav>
<main class="wrap">
''';

const _printableHtmlScriptTail = '''  let activeChapter = 'all';
  function toggleAnswers() {
    const hiding = document.body.classList.toggle('hide-answers');
    const btn = document.getElementById('quizBtn');
    btn.classList.toggle('active', hiding);
    btn.textContent = hiding ? '显示全部答案' : '自测隐藏答案';
    if (!hiding) {
      document.querySelectorAll('.card.revealed').forEach((el) => {
        el.classList.remove('revealed');
        const b = el.querySelector('.card-reveal-btn');
        if (b) b.textContent = '显示本题答案';
      });
      document.querySelectorAll('.peek').forEach((el) => el.classList.remove('peek'));
    }
  }
  function toggleCardReveal(btn) {
    const card = btn.closest('.card');
    if (!card) return;
    const revealed = card.classList.toggle('revealed');
    btn.textContent = revealed ? '隐藏本题答案' : '显示本题答案';
  }
  function toggleTheme() {
    const root = document.documentElement;
    const dark = root.getAttribute('data-theme') !== 'dark';
    root.setAttribute('data-theme', dark ? 'dark' : 'light');
    document.getElementById('themeBtn').textContent = dark ? '浅色' : '深色';
  }
  function filterChapter(ch, chip) {
    activeChapter = ch;
    document.querySelectorAll('.toc-chip').forEach((el) => el.classList.toggle('active', el === chip));
    applyFilters();
  }
  function applyFilters() {
    const q = (document.getElementById('searchInput')?.value || '').trim().toLowerCase();
    let visible = 0;
    document.querySelectorAll('.chapter').forEach((sec) => {
      const chMatch = activeChapter === 'all' || sec.dataset.chapter === activeChapter;
      let secCount = 0;
      sec.querySelectorAll('.card').forEach((card) => {
        const textMatch = !q || (card.dataset.search || '').includes(q);
        const show = chMatch && textMatch;
        card.classList.toggle('hidden', !show);
        if (show) { secCount++; visible++; }
      });
      sec.classList.toggle('hidden', secCount === 0);
    });
    const cntEl = document.getElementById('visibleCount');
    if (cntEl) cntEl.textContent = String(visible);
    const emptyEl = document.getElementById('noMatch');
    if (emptyEl) emptyEl.classList.toggle('hidden', visible > 0 || __EMPTY);
  }
  function copyCode(btn) {
    const code = btn.closest('.code-card')?.querySelector('code')?.innerText || '';
    const done = () => { btn.textContent = '已复制'; setTimeout(() => { btn.textContent = '复制'; }, 1400); };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(code).then(done).catch(() => {});
    }
  }
  function speakCard(btn) {
    if (!('speechSynthesis' in window)) return;
    window.speechSynthesis.cancel();
    const u = new SpeechSynthesisUtterance(btn.dataset.text || '');
    if (btn.dataset.lang && btn.dataset.lang !== 'auto') u.lang = btn.dataset.lang;
    window.speechSynthesis.speak(u);
  }
</script>
</body>
</html>''';
