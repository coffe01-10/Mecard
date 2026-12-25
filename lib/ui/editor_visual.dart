part of 'app.dart';

enum _LivePillKind { cloze, mark, code, math }

class _LivePillSpan {
  const _LivePillSpan({
    required this.start,
    required this.end,
    required this.kind,
    required this.active,
  });

  final int start;
  final int end;
  final _LivePillKind kind;
  final bool active;
}

/// 在聚焦 `TextField` 正下方同帧绘制与 `ContentView` 一致的圆角描边胶囊
/// （直接读取 `RenderEditable.getBoxesForSelection`，零重复排版、零像素偏差）。
class _LivePillBackdrop extends SingleChildRenderObjectWidget {
  const _LivePillBackdrop({
    required this.controller,
    required this.colorScheme,
    required super.child,
  });

  final _LiveCardTextController controller;
  final ColorScheme colorScheme;

  @override
  _RenderLivePillBackdrop createRenderObject(BuildContext context) =>
      _RenderLivePillBackdrop(controller, colorScheme);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderLivePillBackdrop renderObject,
  ) {
    renderObject
      ..controller = controller
      ..colorScheme = colorScheme;
  }
}

class _RenderLivePillBackdrop extends RenderProxyBox {
  _RenderLivePillBackdrop(this._controller, this._colorScheme);

  _LiveCardTextController _controller;
  ColorScheme _colorScheme;

  final Paint _fillPaint = Paint();
  final Paint _strokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.9;

  RenderEditable? _cachedEditable;
  List<_LivePillSpan>? _cachedPills;
  String? _cachedText;
  Size? _cachedEditableSize;
  Matrix4? _cachedTransform;
  ColorScheme? _cachedScheme;
  List<({RRect rrect, Color fill, Color? stroke})>? _cachedShapes;

  set controller(_LiveCardTextController value) {
    if (identical(_controller, value)) return;
    if (attached) _controller.removeListener(markNeedsPaint);
    _controller = value;
    _invalidateCache();
    if (attached) _controller.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  set colorScheme(ColorScheme value) {
    if (_colorScheme == value) return;
    _colorScheme = value;
    _cachedShapes = null;
    markNeedsPaint();
  }

  void _invalidateCache() {
    _cachedPills = null;
    _cachedText = null;
    _cachedShapes = null;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _controller.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _controller.removeListener(markNeedsPaint);
    _cachedEditable = null;
    _invalidateCache();
    super.detach();
  }

  RenderEditable? _findEditable(RenderObject node) {
    if (node is RenderEditable) return node;
    RenderEditable? found;
    node.visitChildren((child) => found ??= _findEditable(child));
    return found;
  }

  RenderEditable? _resolveEditable() {
    final existing = _cachedEditable;
    if (existing != null && existing.attached) return existing;
    return _cachedEditable = _findEditable(this);
  }

  /// 将同一行内因中英混排被切分的相邻 TextBox 合并为连续整行矩形，避免胶囊断节。
  List<Rect> _mergeLineBoxes(List<TextBox> boxes) {
    if (boxes.isEmpty) return const [];
    final merged = <Rect>[];
    for (final box in boxes) {
      final r = box.toRect();
      if (r.width <= 0 || r.height <= 0) continue;
      if (merged.isNotEmpty) {
        final prev = merged.last;
        final overlapY =
            math.min(prev.bottom, r.bottom) - math.max(prev.top, r.top);
        if (overlapY > math.min(prev.height, r.height) * 0.45 &&
            (r.left - prev.right).abs() < 6) {
          merged[merged.length - 1] = prev.expandToInclude(r);
          continue;
        }
      }
      merged.add(r);
    }
    return merged;
  }

  List<({RRect rrect, Color fill, Color? stroke})> _computeShapes(
    RenderEditable editable,
    List<_LivePillSpan> pills,
    int len,
    Matrix4 transform,
    ColorScheme c,
  ) {
    final dark = c.brightness == Brightness.dark;
    final markBg = dark ? const Color(0xFF5A4A10) : const Color(0xFFFFF0A6);
    final shapes = <({RRect rrect, Color fill, Color? stroke})>[];
    for (final pill in pills) {
      final s = pill.start.clamp(0, len);
      final e = pill.end.clamp(0, len);
      if (e <= s) continue;
      final boxes = editable.getBoxesForSelection(
        TextSelection(baseOffset: s, extentOffset: e),
      );
      for (final rawRect in _mergeLineBoxes(boxes)) {
        final rect = MatrixUtils.transformRect(transform, rawRect);
        final (
          double hPad,
          double vInset,
          double radius,
          Color fill,
          Color? stroke,
        ) = switch (pill.kind) {
          _LivePillKind.cloze => (
            4.5,
            1.0,
            8.0,
            c.primaryContainer.withValues(alpha: pill.active ? .26 : .44),
            c.primary.withValues(alpha: pill.active ? .36 : .24),
          ),
          _LivePillKind.mark => (1.5, 1.5, 5.0, markBg, null),
          _LivePillKind.code => (
            4.0,
            1.0,
            6.0,
            c.surfaceContainerHighest.withValues(
              alpha: pill.active ? .52 : .76,
            ),
            c.outlineVariant.withValues(alpha: .45),
          ),
          _LivePillKind.math => (
            4.0,
            1.0,
            6.0,
            c.primaryContainer.withValues(alpha: pill.active ? .18 : .28),
            c.primary.withValues(alpha: .20),
          ),
        };
        final top = math.min(rect.center.dy - 1, rect.top + vInset);
        final bottom = math.max(rect.center.dy + 1, rect.bottom - vInset);
        final pillRect = Rect.fromLTRB(
          rect.left - hPad,
          top,
          rect.right + hPad,
          bottom,
        );
        shapes.add((
          rrect: RRect.fromRectAndRadius(pillRect, Radius.circular(radius)),
          fill: fill,
          stroke: stroke,
        ));
      }
    }
    return shapes;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final pills = _controller.pills;
    final text = _controller.text;
    final len = text.length;
    if (pills.isNotEmpty && len > 0) {
      final editable = _resolveEditable();
      if (editable != null && editable.attached && editable.hasSize) {
        final transform = editable.getTransformTo(this);
        final size = editable.size;
        var shapes = _cachedShapes;
        if (shapes == null ||
            !identical(_cachedPills, pills) ||
            !identical(_cachedText, text) ||
            _cachedEditableSize != size ||
            _cachedTransform != transform ||
            _cachedScheme != _colorScheme) {
          shapes = _computeShapes(
            editable,
            pills,
            len,
            transform,
            _colorScheme,
          );
          _cachedPills = pills;
          _cachedText = text;
          _cachedEditableSize = size;
          _cachedTransform = transform;
          _cachedScheme = _colorScheme;
          _cachedShapes = shapes;
        }
        final canvas = context.canvas;
        final shifted = offset != Offset.zero;
        for (final shape in shapes) {
          final rr = shifted ? shape.rrect.shift(offset) : shape.rrect;
          _fillPaint.color = shape.fill;
          canvas.drawRRect(rr, _fillPaint);
          final stroke = shape.stroke;
          if (stroke != null) {
            _strokePaint.color = stroke;
            canvas.drawRRect(rr, _strokePaint);
          }
        }
      }
    }
    super.paint(context, offset);
  }
}

/// Obsidian Live Preview 风格实时文本输入控制器：
/// - 光标落入某段语法内部时，柔和展开定界符方便编辑；
/// - 光标一旦离开该语法（含刚敲完闭合符或移到别处），立即隐藏特殊语法定界符，
///   在保持字符数与光标索引 1:1 精确对齐的前提下直接呈现加粗、斜体、下划线、
///   删除线、高亮、代码、挖空、行内公式、引用与标题等最终排版样式。
class _LiveCardTextController extends TextEditingController {
  _LiveCardTextController();

  List<_LivePillSpan> pills = const [];

  // 单槽热缓存：避免光标闪烁与父级无关重绘反复运行 24 组大正则。
  TextSpan? _cachedSpan;
  String? _cachedRaw;
  TextSelection? _cachedSel;
  TextRange? _cachedComposing;
  Brightness? _cachedBrightness;
  TextStyle? _cachedBaseStyle;
  Color? _cachedPrimary;
  Color? _cachedOnPrimaryContainer;
  Color? _cachedOnSurfaceVariant;

  static final _inlinePattern = RegExp(
    r'(\[T#([^#\n]+)#([^\]\n]+)\])'
    r'|(\[F#([^#\n]*)#([^\]\n]+)\])'
    r'|(\[E#[^#\n]*#([^\]\n]+)\])'
    r'|(\[(?:Ref|Card)#[^#\n]*#([^\]\n]*)\])'
    r'|(\*\*([^*\n]+)\*\*)'
    r'|(==([^=\n]+)==)'
    r'|(~~([^~\n]+)~~)'
    r'|(`([^`\n]+)`)'
    r'|(\\\((.+?)\\\))'
    r'|(\{\{c\d+::([^}\n]+)\}\})'
    r'|(\*([^*\n]+)\*)',
  );

  static final _blockHeadingTag = RegExp(r'^(\[P#(H[1-4])#)(.*)(\])$');
  static final _mdHeadingPrefix = RegExp(r'^(#{1,4}\s+)(.+)$');
  static final _mdQuotePrefix = RegExp(r'^(>\s+)(.+)$');

  /// 单遍码点快速检测是否包含行内语法起始符；纯文本直接跳过正则引擎。
  static bool _hasInlineSyntaxTrigger(String s) {
    final len = s.length;
    for (var i = 0; i < len; i++) {
      switch (s.codeUnitAt(i)) {
        case 0x5B: // [
        case 0x2A: // *
        case 0x3D: // =
        case 0x7E: // ~
        case 0x60: // `
        case 0x5C: // \
        case 0x7B: // {
          return true;
      }
    }
    return false;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final c = Theme.of(context).colorScheme;
    final dark = c.brightness == Brightness.dark;
    final base = style ?? const TextStyle(fontSize: 16, height: 1.55);
    final raw = text;
    if (raw.isEmpty) {
      pills = const [];
      _cachedSpan = null;
      _cachedRaw = null;
      return TextSpan(style: base, text: raw);
    }

    final sel = value.selection;
    final composingValid =
        withComposing &&
        value.composing.isValid &&
        !value.composing.isCollapsed &&
        value.composing.end <= raw.length;
    final composing = composingValid ? value.composing : TextRange.empty;

    final hit = _cachedSpan;
    if (hit != null &&
        identical(_cachedRaw, raw) &&
        _cachedSel == sel &&
        _cachedComposing == composing &&
        _cachedBrightness == c.brightness &&
        _cachedBaseStyle == base &&
        _cachedPrimary == c.primary &&
        _cachedOnPrimaryContainer == c.onPrimaryContainer &&
        _cachedOnSurfaceVariant == c.onSurfaceVariant) {
      return hit;
    }

    final nextPills = <_LivePillSpan>[];

    final visibleMarkerStyle = base.copyWith(
      color: (base.color ?? c.onSurface).withValues(alpha: .32),
      fontWeight: FontWeight.w400,
      fontStyle: FontStyle.normal,
    );
    const hiddenMarkerStyle = TextStyle(
      fontSize: 0.01,
      height: 0.01,
      letterSpacing: 0,
      color: Colors.transparent,
    );
    const hiddenPadMarkerStyle = TextStyle(
      fontSize: 0.01,
      height: 0.01,
      letterSpacing: 6.5,
      color: Colors.transparent,
    );
    final markFg = dark ? const Color(0xFFFFF3C4) : const Color(0xFF2D2200);

    bool isRangeActive(int start, int end) {
      if (composingValid && composing.start < end && composing.end > start) {
        return true;
      }
      if (!sel.isValid) return false;
      if (sel.isCollapsed) {
        return sel.baseOffset > start && sel.baseOffset < end;
      }
      return sel.start < end && sel.end > start;
    }

    final spans = <InlineSpan>[];

    void pushPlain(String segment, int offset, TextStyle segStyle) {
      if (segment.isEmpty) return;
      if (!composingValid ||
          composing.end <= offset ||
          composing.start >= offset + segment.length) {
        spans.add(TextSpan(text: segment, style: segStyle));
        return;
      }
      final cs = (composing.start - offset).clamp(0, segment.length);
      final ce = (composing.end - offset).clamp(0, segment.length);
      if (cs > 0) {
        spans.add(TextSpan(text: segment.substring(0, cs), style: segStyle));
      }
      if (ce > cs) {
        spans.add(
          TextSpan(
            text: segment.substring(cs, ce),
            style: segStyle.copyWith(
              decoration: segStyle.decoration == null
                  ? TextDecoration.underline
                  : TextDecoration.combine([
                      segStyle.decoration!,
                      TextDecoration.underline,
                    ]),
            ),
          ),
        );
      }
      if (ce < segment.length) {
        spans.add(TextSpan(text: segment.substring(ce), style: segStyle));
      }
    }

    void pushInlineRange(String segment, int baseOffset, TextStyle lineStyle) {
      if (!_hasInlineSyntaxTrigger(segment)) {
        pushPlain(segment, baseOffset, lineStyle);
        return;
      }
      var cursor = 0;

      void pushStyled(
        int matchStart,
        int matchEnd,
        String prefix,
        String body,
        String suffix,
        TextStyle bodyStyle, {
        _LivePillKind? pillKind,
        bool padPill = false,
      }) {
        final active = isRangeActive(matchStart, matchEnd);
        if (pillKind != null) {
          nextPills.add(
            _LivePillSpan(
              start: active ? matchStart : matchStart + prefix.length,
              end: active ? matchEnd : matchStart + prefix.length + body.length,
              kind: pillKind,
              active: active,
            ),
          );
        }
        if (prefix.isNotEmpty) {
          if (active) {
            spans.add(TextSpan(text: prefix, style: visibleMarkerStyle));
          } else if (padPill && prefix.length > 1) {
            spans.add(
              TextSpan(
                text: prefix.substring(0, prefix.length - 1),
                style: hiddenMarkerStyle,
              ),
            );
            spans.add(
              TextSpan(
                text: prefix.substring(prefix.length - 1),
                style: hiddenPadMarkerStyle,
              ),
            );
          } else {
            spans.add(
              TextSpan(
                text: prefix,
                style: padPill ? hiddenPadMarkerStyle : hiddenMarkerStyle,
              ),
            );
          }
        }
        if (body.isNotEmpty) {
          pushPlain(body, matchStart + prefix.length, bodyStyle);
        }
        if (suffix.isNotEmpty) {
          if (active) {
            spans.add(TextSpan(text: suffix, style: visibleMarkerStyle));
          } else if (padPill && suffix.length > 1) {
            spans.add(
              TextSpan(
                text: suffix.substring(0, 1),
                style: hiddenPadMarkerStyle,
              ),
            );
            spans.add(
              TextSpan(text: suffix.substring(1), style: hiddenMarkerStyle),
            );
          } else {
            spans.add(
              TextSpan(
                text: suffix,
                style: padPill ? hiddenPadMarkerStyle : hiddenMarkerStyle,
              ),
            );
          }
        }
      }

      for (final m in _inlinePattern.allMatches(segment)) {
        if (m.start > cursor) {
          pushPlain(
            segment.substring(cursor, m.start),
            baseOffset + cursor,
            lineStyle,
          );
        }
        final full = m[0]!;
        final absStart = baseOffset + m.start;
        final absEnd = baseOffset + m.end;
        if (m[1] != null) {
          final params = m[2]!.split(',');
          final body = m[3]!;
          final prefixLen = 4 + m[2]!.length;
          final isCode = params.contains('C') || params.contains('code');
          final isMark = params.contains('mark');
          final decorations = <TextDecoration>[
            if (params.contains('U')) TextDecoration.underline,
            if (params.contains('S') ||
                params.contains('del') ||
                params.contains('strike'))
              TextDecoration.lineThrough,
          ];
          pushStyled(
            absStart,
            absEnd,
            full.substring(0, prefixLen),
            body,
            ']',
            lineStyle.copyWith(
              fontWeight: params.contains('B') ? FontWeight.w700 : null,
              fontStyle: params.contains('I') ? FontStyle.italic : null,
              decoration: decorations.isEmpty
                  ? null
                  : TextDecoration.combine(decorations),
              color: isMark ? markFg : null,
              fontFamily: isCode ? 'monospace' : null,
            ),
            pillKind: isMark
                ? _LivePillKind.mark
                : isCode
                ? _LivePillKind.code
                : null,
            padPill: isCode,
          );
        } else if (m[4] != null) {
          final body = m[6]!;
          final prefixLen = 4 + m[5]!.length;
          pushStyled(
            absStart,
            absEnd,
            full.substring(0, prefixLen),
            body,
            ']',
            lineStyle.copyWith(
              color: c.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
            pillKind: _LivePillKind.cloze,
            padPill: true,
          );
        } else if (m[7] != null) {
          final body = m[8]!;
          final prefixLen = full.length - body.length - 1;
          pushStyled(
            absStart,
            absEnd,
            full.substring(0, prefixLen),
            body,
            ']',
            lineStyle.copyWith(color: c.primary, fontStyle: FontStyle.italic),
            pillKind: _LivePillKind.math,
            padPill: true,
          );
        } else if (m[9] != null) {
          final body = m[10]!;
          final prefixLen = full.length - body.length - 1;
          pushStyled(
            absStart,
            absEnd,
            full.substring(0, prefixLen),
            body,
            ']',
            lineStyle.copyWith(
              color: c.primary,
              decoration: TextDecoration.underline,
            ),
          );
        } else if (m[11] != null) {
          pushStyled(
            absStart,
            absEnd,
            '**',
            m[12]!,
            '**',
            lineStyle.copyWith(fontWeight: FontWeight.w700),
          );
        } else if (m[13] != null) {
          pushStyled(
            absStart,
            absEnd,
            '==',
            m[14]!,
            '==',
            lineStyle.copyWith(color: markFg),
            pillKind: _LivePillKind.mark,
          );
        } else if (m[15] != null) {
          pushStyled(
            absStart,
            absEnd,
            '~~',
            m[16]!,
            '~~',
            lineStyle.copyWith(decoration: TextDecoration.lineThrough),
          );
        } else if (m[17] != null) {
          pushStyled(
            absStart,
            absEnd,
            '`',
            m[18]!,
            '`',
            lineStyle.copyWith(fontFamily: 'monospace'),
            pillKind: _LivePillKind.code,
            padPill: true,
          );
        } else if (m[19] != null) {
          pushStyled(
            absStart,
            absEnd,
            r'\(',
            m[20]!,
            r'\)',
            lineStyle.copyWith(color: c.primary, fontStyle: FontStyle.italic),
            pillKind: _LivePillKind.math,
            padPill: true,
          );
        } else if (m[21] != null) {
          final body = m[22]!;
          final prefixLen = full.length - body.length - 2;
          pushStyled(
            absStart,
            absEnd,
            full.substring(0, prefixLen),
            body,
            '}}',
            lineStyle.copyWith(
              color: c.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
            pillKind: _LivePillKind.cloze,
            padPill: true,
          );
        } else if (m[23] != null) {
          pushStyled(
            absStart,
            absEnd,
            '*',
            m[24]!,
            '*',
            lineStyle.copyWith(fontStyle: FontStyle.italic),
          );
        } else {
          pushPlain(full, absStart, lineStyle);
        }
        cursor = m.end;
      }

      if (cursor < segment.length) {
        pushPlain(segment.substring(cursor), baseOffset + cursor, lineStyle);
      }
    }

    // 逐行处理块级行首标记（如 `[P#H1#标题]`、`# 标题`、`> 引用`）及行内标记。
    var lineStart = 0;
    while (lineStart <= raw.length) {
      final nl = raw.indexOf('\n', lineStart);
      final lineEnd = nl == -1 ? raw.length : nl;
      final line = raw.substring(lineStart, lineEnd);

      final firstCu = line.isEmpty ? -1 : line.codeUnitAt(0);
      final pHeading = firstCu == 0x5B
          ? _blockHeadingTag.firstMatch(line)
          : null;
      final mdHeading = firstCu == 0x23
          ? _mdHeadingPrefix.firstMatch(line)
          : null;
      final mdQuote = firstCu == 0x3E ? _mdQuotePrefix.firstMatch(line) : null;

      if (pHeading != null) {
        final prefix = pHeading[1]!;
        final level = int.parse(pHeading[2]!.substring(1));
        final body = pHeading[3]!;
        final suffix = pHeading[4]!;
        final boost = switch (level) {
          1 => 6.0,
          2 => 4.0,
          3 => 2.0,
          _ => 1.0,
        };
        final headingStyle = base.copyWith(
          fontSize: (base.fontSize ?? 16) + boost,
          fontWeight: FontWeight.w700,
        );
        final active = isRangeActive(lineStart, lineEnd);
        final marker = active ? visibleMarkerStyle : hiddenMarkerStyle;
        spans.add(TextSpan(text: prefix, style: marker));
        pushInlineRange(body, lineStart + prefix.length, headingStyle);
        spans.add(TextSpan(text: suffix, style: marker));
      } else if (mdHeading != null) {
        final prefix = mdHeading[1]!;
        final body = mdHeading[2]!;
        final level = prefix.trim().length.clamp(1, 4);
        final boost = switch (level) {
          1 => 6.0,
          2 => 4.0,
          3 => 2.0,
          _ => 1.0,
        };
        final headingStyle = base.copyWith(
          fontSize: (base.fontSize ?? 16) + boost,
          fontWeight: FontWeight.w700,
        );
        // 光标落在该行 `# ` 前缀上时展开前缀，移入正文或离开本行即隐藏 `# `。
        final prefixActive =
            (composingValid &&
                composing.start < lineStart + prefix.length &&
                composing.end > lineStart) ||
            (sel.isValid &&
                sel.start <= lineStart + prefix.length &&
                sel.end >= lineStart &&
                (!sel.isCollapsed ||
                    sel.baseOffset <= lineStart + prefix.length));
        spans.add(
          TextSpan(
            text: prefix,
            style: prefixActive ? visibleMarkerStyle : hiddenMarkerStyle,
          ),
        );
        pushInlineRange(body, lineStart + prefix.length, headingStyle);
      } else if (mdQuote != null) {
        final prefix = mdQuote[1]!;
        final body = mdQuote[2]!;
        final quoteStyle = base.copyWith(
          color: c.onSurfaceVariant,
          fontStyle: FontStyle.italic,
        );
        final prefixActive =
            (composingValid &&
                composing.start < lineStart + prefix.length &&
                composing.end > lineStart) ||
            (sel.isValid &&
                sel.start <= lineStart + prefix.length &&
                sel.end >= lineStart &&
                (!sel.isCollapsed ||
                    sel.baseOffset <= lineStart + prefix.length));
        spans.add(
          TextSpan(
            text: prefix,
            style: prefixActive ? visibleMarkerStyle : hiddenMarkerStyle,
          ),
        );
        pushInlineRange(body, lineStart + prefix.length, quoteStyle);
      } else {
        pushInlineRange(line, lineStart, base);
      }

      if (nl == -1) break;
      spans.add(TextSpan(text: '\n', style: base));
      lineStart = nl + 1;
    }

    pills = nextPills;
    final result = TextSpan(style: base, children: spans);
    _cachedSpan = result;
    _cachedRaw = raw;
    _cachedSel = sel;
    _cachedComposing = composing;
    _cachedBrightness = c.brightness;
    _cachedBaseStyle = base;
    _cachedPrimary = c.primary;
    _cachedOnPrimaryContainer = c.onPrimaryContainer;
    _cachedOnSurfaceVariant = c.onSurfaceVariant;
    return result;
  }
}

typedef _VisualBlockCallback = Future<void> Function(
  CardBlock block,
  bool isBack,
  int index,
);

/// Obsidian Live Preview 风格的极简实时渲染写卡纸面：
/// - 与源码输入框共用完全相同的圆角卡片底面，切换零跳动；
/// - 未聚焦段落和已插入的拼写题/表格/匹配题/选择题/公式/代码块/图片等全部无缝呈现最终样式，
///   无套盒、无多余标题条、无与底栏重复的插入按钮；
/// - 点击任意文字段原地无边框编辑，离开或双回车即刻渲染；点击任意图形模块直接二次编辑，
///   长按任意块可调出玻璃菜单排序或删除。
class _VisualCardEditor extends StatefulWidget {
  const _VisualCardEditor({
    super.key,
    required this.store,
    required this.source,
    required this.readOnly,
    required this.onSourceChanged,
    required this.onTypingBoundary,
    required this.onEditBlock,
    required this.onAddMaskToImage,
    this.onCropImage,
    this.onToolbarStateChanged,
  });

  final AppStore store;
  final String source;
  final bool readOnly;
  final void Function(String source, {_VisualTextEdit? edit}) onSourceChanged;
  final VoidCallback onTypingBoundary;
  final _VisualBlockCallback onEditBlock;
  final _VisualBlockCallback onAddMaskToImage;
  final _VisualBlockCallback? onCropImage;
  final VoidCallback? onToolbarStateChanged;

  @override
  State<_VisualCardEditor> createState() => _VisualCardEditorState();
}

class _VisualCardEditorState extends State<_VisualCardEditor> {
  static final _boldPattern = RegExp(
    r'(\[T#B#([^\]\n]+)\])|(\*\*([^*\n]+)\*\*)',
  );
  static final _mdHeadingLine = RegExp(r'^(#{1,4})[ \t]+(.*)$');
  static final _pHeadingLine = RegExp(r'^\[P#H([1-4])#(.*)\]$');

  late CardDocument _doc;
  late String _syncedSource;
  ({CardDocument document, bool isBack, String blockId})? _draggedBlock;

  /// 当前正在原地编辑的文本块（始终复用单个控制器与焦点，零泄漏）。
  String? _editingBlockId;

  /// 最近一次编辑的文本块锚点与光标位置：弹出底部表单（挖空/公式等）短暂失焦后，
  /// 仍能把行内内容精准插回原光标处，而不是强行跳段另起新段。
  String? _lastTextBlockId;
  TextSelection _lastTextSelection = const TextSelection.collapsed(offset: 0);
  TextEditingValue _lastObservedValue = TextEditingValue.empty;
  TextEditingValue? _composingBefore;
  ({TextEditingValue before, bool composed})? _pendingTextChange;

  bool _activeSideIsBack = false;
  bool _switchingBlock = false;
  bool _lastNotifiedHeading = false;
  bool _lastNotifiedBold = false;
  late final _LiveCardTextController _editingController =
      _LiveCardTextController();
  final _editingFocus = FocusNode();

  bool get activeSideIsBack => _activeSideIsBack && _doc.hasBack;
  int get nextClozeGroup => _doc.nextClozeGroup();
  String get syncedSource => _syncedSource;
  bool get hasReversibleSides => _doc.hasReversibleSides;

  /// 当前激活块（或刚失焦锚点块）是否处于标题格式。
  bool get isActiveHeading {
    final loc = _activeOrAnchorTextBlock();
    if (loc == null) return false;
    if (loc.block.kind == CardBlockKind.heading) return true;
    if (loc.block.kind == CardBlockKind.paragraph) {
      final text = _editingBlockId == loc.block.id
          ? _editingController.text
          : loc.block.editableText;
      final sel = _editingBlockId == loc.block.id
          ? _editingController.selection
          : _lastTextSelection;
      final line = _lineRangeAt(
        text,
        sel.isValid ? sel.baseOffset : text.length,
      );
      final slice = text.substring(line.start, line.end);
      return _mdHeadingLine.hasMatch(slice) || _pHeadingLine.hasMatch(slice);
    }
    return false;
  }

  /// 当前光标或选区是否处于加粗语法内部。
  bool get isActiveBold {
    final loc = _activeOrAnchorTextBlock();
    if (loc == null) return false;
    final text = _editingBlockId == loc.block.id
        ? _editingController.text
        : loc.block.editableText;
    final sel = _editingBlockId == loc.block.id
        ? _editingController.selection
        : _lastTextSelection;
    return _findBoldMatchAround(text, sel) != null;
  }

  bool get hasActiveTextSelection {
    final loc = _activeOrAnchorTextBlock();
    if (loc == null) return false;
    final sel = _editingBlockId == loc.block.id
        ? _editingController.selection
        : _lastTextSelection;
    return sel.isValid && !sel.isCollapsed;
  }

  String get selectedTextInActiveBlock {
    final loc = _activeOrAnchorTextBlock();
    if (loc == null) return '';
    final text = _editingBlockId == loc.block.id
        ? _editingController.text
        : loc.block.editableText;
    final sel = _editingBlockId == loc.block.id
        ? _editingController.selection
        : _lastTextSelection;
    if (!sel.isValid || sel.isCollapsed) return '';
    return text.substring(
      sel.start.clamp(0, text.length),
      sel.end.clamp(0, text.length),
    );
  }

  @override
  void initState() {
    super.initState();
    _syncedSource = widget.source;
    _doc = CardDocument.parse(widget.source);
    _editingFocus.addListener(_onFocusChanged);
    _editingController.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(_VisualCardEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source != _syncedSource) {
      syncFromExternalSource(widget.source);
    }
  }

  @override
  void dispose() {
    _editingController.removeListener(_onControllerChanged);
    _editingFocus.removeListener(_onFocusChanged);
    _editingFocus.dispose();
    _editingController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (_editingBlockId != null) {
      final value = _editingController.value;
      final previous = _lastObservedValue;
      _lastObservedValue = value;
      _lastTextBlockId = _editingBlockId;
      _lastTextSelection = value.selection;
      if (!value.composing.isCollapsed) {
        _pendingTextChange = null;
        if (_composingBefore == null) {
          _composingBefore = previous;
          widget.onTypingBoundary();
        }
      } else {
        final composition = _composingBefore;
        _composingBefore = null;
        final before = composition ?? previous;
        if (value.text != previous.text) {
          _pendingTextChange = (before: before, composed: composition != null);
        } else if (value.text != before.text) {
          // 单独清除 composing 范围时 Flutter 不会触发 TextField.onChanged。
          _onActiveTextChanged(value, before.selection, true);
        } else if (!_switchingBlock && value.selection != before.selection) {
          widget.onTypingBoundary();
        }
      }
    }
    _scheduleToolbarNotify();
  }

  void cancelComposition() {
    final before = _composingBefore;
    if (before == null) return;
    _editingController.value = before;
    _pendingTextChange = null;
  }

  void _onUserTextChanged(String text) {
    final change = _pendingTextChange;
    _pendingTextChange = null;
    if (change == null || text == change.before.text) return;
    _onActiveTextChanged(
      _editingController.value,
      change.before.selection,
      change.composed,
    );
  }

  void _scheduleToolbarNotify() {
    final nextHeading = isActiveHeading;
    final nextBold = isActiveBold;
    if (nextHeading == _lastNotifiedHeading && nextBold == _lastNotifiedBold) {
      return;
    }
    _lastNotifiedHeading = nextHeading;
    _lastNotifiedBold = nextBold;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onToolbarStateChanged?.call();
    });
  }

  void _onFocusChanged() {
    if (_switchingBlock) return;
    widget.onTypingBoundary();
    if (!_editingFocus.hasFocus && _editingBlockId != null) {
      // 失焦时自动将刚编辑完的文本段原地渲染为最终样式（同时保留锚点 ID 供弹窗回写）。
      _commitAndFinishEditing();
    } else if (mounted) {
      // 获得焦点时仅同步工具栏状态，不触发冗余全画布 setState，避免阻塞输入法弹出首帧。
      _scheduleToolbarNotify();
    }
  }

  /// 外部修改源码时重建画布，单块文本回放尽量保持原位编辑。
  void syncFromExternalSource(
    String source, {
    bool keepEditing = false,
    _VisualTextEdit? edit,
    bool redo = false,
  }) {
    if (_syncedSource == source) return;
    final previous = _doc;
    final activeId = _editingBlockId;
    final active = keepEditing && _editingFocus.hasFocus && activeId != null
        ? _locateBlock(activeId)
        : null;
    final selection = _editingController.selection;
    _syncedSource = source;
    _doc = CardDocument.parse(source);
    _editingBlockId = null;
    _lastTextBlockId = null;
    _composingBefore = null;
    _pendingTextChange = null;
    _switchingBlock = false;
    if (active != null && previous.hasBack == _doc.hasBack) {
      final side = active.isBack ? _doc.back : _doc.front;
      final index = active.index;
      final frontMatches = _matchesExcept(
        previous.front,
        _doc.front,
        active.isBack ? null : index,
      );
      final backMatches = _matchesExcept(
        previous.back,
        _doc.back,
        active.isBack ? index : null,
      );
      if (frontMatches &&
          backMatches &&
          side[index].kind == active.block.kind &&
          side[index].level == active.block.level) {
        // 保留既有块 ID 与相邻块实例，避免回放时销毁正在输入的 TextField 导致软键盘/IME 断连。
        final kept = active.block.withEditedText(side[index].editableText);
        final nextFront = [...previous.front];
        final nextBack = [...previous.back];
        if (active.isBack) {
          nextBack[index] = kept;
        } else {
          nextFront[index] = kept;
        }
        _doc = CardDocument(
          front: nextFront,
          back: nextBack,
          hasBack: _doc.hasBack,
        );
        final restoredSelection =
            edit != null &&
                edit.isBack == active.isBack &&
                edit.blockIndex == index
            ? (redo ? edit.after : edit.before)
            : selection;
        _startEditing(
          kept,
          isBack: active.isBack,
          initialSelection: restoredSelection,
        );
        return;
      }
    }
    _editingFocus.unfocus();
    if (!_doc.hasBack) _activeSideIsBack = false;
    if (mounted) setState(() {});
    _scheduleToolbarNotify();
  }

  bool _matchesExcept(
    List<CardBlock> before,
    List<CardBlock> after,
    int? index,
  ) {
    if (before.length != after.length) return false;
    for (var blockIndex = 0; blockIndex < before.length; blockIndex++) {
      if (blockIndex != index &&
          before[blockIndex].toSource() != after[blockIndex].toSource()) {
        return false;
      }
    }
    return true;
  }

  ({bool isBack, int index, CardBlock block})? _locateBlock(String id) {
    for (var i = 0; i < _doc.front.length; i++) {
      if (_doc.front[i].id == id) {
        return (isBack: false, index: i, block: _doc.front[i]);
      }
    }
    for (var i = 0; i < _doc.back.length; i++) {
      if (_doc.back[i].id == id) {
        return (isBack: true, index: i, block: _doc.back[i]);
      }
    }
    return null;
  }

  ({bool isBack, int index, CardBlock block})? _activeOrAnchorTextBlock({
    bool? targetBack,
  }) {
    for (final id in [_editingBlockId, _lastTextBlockId]) {
      if (id == null) continue;
      final loc = _locateBlock(id);
      if (loc != null &&
          loc.block.isTextual &&
          (targetBack == null || loc.isBack == targetBack)) {
        return loc;
      }
    }
    return null;
  }

  ({bool isBack, int index, CardBlock block, TextSelection selection})?
  _resolveInlineTargetBlock({
    bool? targetBack,
    bool fallbackToSideLast = true,
  }) {
    final active = _activeOrAnchorTextBlock(targetBack: targetBack);
    if (active != null) {
      final text = _editingBlockId == active.block.id
          ? _editingController.text
          : active.block.editableText;
      final rawSel = _editingBlockId == active.block.id
          ? _editingController.selection
          : _lastTextSelection;
      final clamped = rawSel.isValid
          ? TextSelection(
              baseOffset: rawSel.baseOffset.clamp(0, text.length),
              extentOffset: rawSel.extentOffset.clamp(0, text.length),
            )
          : TextSelection.collapsed(offset: text.length);
      return (
        isBack: active.isBack,
        index: active.index,
        block: active.block,
        selection: clamped,
      );
    }
    if (!fallbackToSideLast) return null;
    final toBack = targetBack ?? activeSideIsBack;
    final list = toBack ? _doc.back : _doc.front;
    if (list.isNotEmpty && list.last.isTextual) {
      final block = list.last;
      return (
        isBack: toBack,
        index: list.length - 1,
        block: block,
        selection: TextSelection.collapsed(offset: block.editableText.length),
      );
    }
    return null;
  }

  ({int start, int end}) _lineRangeAt(String text, int offset) {
    final pos = offset.clamp(0, text.length);
    final prevNl = pos == 0 ? -1 : text.lastIndexOf('\n', pos - 1);
    final nextNl = text.indexOf('\n', pos);
    return (start: prevNl + 1, end: nextNl == -1 ? text.length : nextNl);
  }

  RegExpMatch? _findBoldMatchAround(String text, TextSelection sel) {
    if (!sel.isValid) return null;
    final s = sel.start.clamp(0, text.length);
    final e = sel.end.clamp(0, text.length);
    for (final m in _boldPattern.allMatches(text)) {
      if (s == e) {
        if (s > m.start && s < m.end) return m;
      } else {
        if (s >= m.start && e <= m.end) return m;
      }
    }
    return null;
  }

  void _commitDoc(
    CardDocument next, {
    _VisualTextEdit? edit,
    bool rebuildSelf = true,
  }) {
    _doc = next;
    final serialized = _doc.toSource();
    _syncedSource = serialized;
    widget.onSourceChanged(serialized, edit: edit);
    if (rebuildSelf && mounted) setState(() {});
    _scheduleToolbarNotify();
  }

  void _startEditing(
    CardBlock block, {
    required bool isBack,
    TextSelection? initialSelection,
  }) {
    if (widget.readOnly || !block.isTextual) return;
    _switchingBlock = true;
    _composingBefore = null;
    final prevId = _editingBlockId;
    _editingBlockId = block.id;
    _lastTextBlockId = block.id;
    _activeSideIsBack = isBack;
    if (prevId != null && prevId != block.id) {
      _reparseBlockById(prevId);
    }
    final text = block.editableText;
    final sel = initialSelection == null
        ? TextSelection.collapsed(offset: text.length)
        : _clampEditorSelection(initialSelection, text.length);
    _lastTextSelection = sel;
    _editingController.value = TextEditingValue(text: text, selection: sel);
    _pendingTextChange = null;
    if (mounted) setState(() {});
    _scheduleToolbarNotify();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _switchingBlock = false;
      if (mounted && _editingBlockId == block.id) {
        if (!_editingFocus.hasFocus) {
          _editingFocus.requestFocus();
        }
        if (_editingController.text == text &&
            _editingController.value.composing.isCollapsed &&
            _editingController.selection != sel) {
          _editingController.value = TextEditingValue(
            text: text,
            selection: sel,
          );
        }
      }
    });
  }

  /// 离开文本块时将 Markdown/块语法（如 `# 标题`、`> 引用`、`- 列表`）原地转成结构渲染。
  /// 普通无结构变化段落保留原 ID，避免失焦后冲毁最近编辑锚点。
  void _reparseBlockById(String id) {
    final loc = _locateBlock(id);
    if (loc == null || !loc.block.isTextual) return;
    final trimmed = loc.block.editableText.trim();
    if (trimmed.isEmpty) {
      removeBlockAt(loc.isBack, loc.index);
      return;
    }
    if (loc.block.kind == CardBlockKind.paragraph) {
      final parsed = CardDocument.parse(loc.block.editableText).front;
      if (parsed.isEmpty) return;
      if (parsed.length == 1 && parsed.single.kind == CardBlockKind.paragraph) {
        return;
      }
      final front = [..._doc.front];
      final back = [..._doc.back];
      final list = loc.isBack ? back : front;
      list.replaceRange(loc.index, loc.index + 1, parsed);
      if (_lastTextBlockId == id) {
        final replacement = parsed.lastWhere(
          (b) => b.isTextual,
          orElse: () => parsed.last,
        );
        _lastTextBlockId = replacement.isTextual ? replacement.id : null;
        if (replacement.isTextual) {
          _lastTextSelection = TextSelection.collapsed(
            offset: replacement.editableText.length,
          );
        }
      }
      _commitDoc(CardDocument(front: front, back: back, hasBack: _doc.hasBack));
    }
  }

  void _commitAndFinishEditing({bool reparse = true}) {
    final id = _editingBlockId;
    if (id == null) return;
    cancelComposition();
    _lastTextBlockId = id;
    _lastTextSelection = _editingController.selection;
    _editingBlockId = null;
    if (reparse) _reparseBlockById(id);
    _editingFocus.unfocus();
    if (mounted) setState(() {});
    _scheduleToolbarNotify();
  }

  void _onActiveTextChanged(
    TextEditingValue value,
    TextSelection previousSelection,
    bool composed,
  ) {
    final id = _editingBlockId;
    if (id == null) return;
    final loc = _locateBlock(id);
    if (loc == null) return;
    final nextText = value.text;

    // 1. 标题块内按回车：自动结束标题并在下方开启普通正文段落继续书写。
    if (loc.block.kind == CardBlockKind.heading && nextText.contains('\n')) {
      final nl = nextText.indexOf('\n');
      final head = nextText.substring(0, nl);
      final tail = nextText.substring(nl + 1);
      final front = [..._doc.front];
      final back = [..._doc.back];
      final list = loc.isBack ? back : front;
      if (head.trim().isEmpty) {
        final plain = CardBlock.paragraph(tail, id: loc.block.id);
        list[loc.index] = plain;
        _editingBlockId = null;
        _commitDoc(
          CardDocument(front: front, back: back, hasBack: _doc.hasBack),
        );
        _startEditing(
          plain,
          isBack: loc.isBack,
          initialSelection: const TextSelection.collapsed(offset: 0),
        );
      } else {
        list[loc.index] = loc.block.withEditedText(head);
        final nextPara = CardBlock.paragraph(tail);
        list.insert(loc.index + 1, nextPara);
        _editingBlockId = null;
        _commitDoc(
          CardDocument(front: front, back: back, hasBack: _doc.hasBack),
        );
        _startEditing(
          nextPara,
          isBack: loc.isBack,
          initialSelection: const TextSelection.collapsed(offset: 0),
        );
      }
      return;
    }

    // 2. 快捷体验：在正面输入独立一行 `---` 并回车，立刻划出答案线并跳到背面继续写。
    if (!loc.isBack &&
        !_doc.hasBack &&
        loc.block.kind == CardBlockKind.paragraph &&
        (nextText == '---\n' || nextText.endsWith('\n---\n'))) {
      final before = nextText == '---\n'
          ? ''
          : nextText.substring(0, nextText.length - 5).trimRight();
      final front = [..._doc.front];
      if (before.isEmpty) {
        front.removeAt(loc.index);
      } else {
        final parsedFront = CardDocument.parse(before).front;
        front.replaceRange(
          loc.index,
          loc.index + 1,
          parsedFront.isEmpty
              ? [loc.block.withEditedText(before)]
              : parsedFront,
        );
      }
      final firstBack = CardBlock.paragraph('');
      _editingBlockId = null;
      _activeSideIsBack = true;
      _commitDoc(CardDocument(front: front, back: [firstBack], hasBack: true));
      _startEditing(firstBack, isBack: true);
      return;
    }

    // 3. 普通段首行写完 `# 标题` / `[P#H1#标题]` 后按回车，立即拆成独立标题块 + 下方正文段。
    if (loc.block.kind == CardBlockKind.paragraph && nextText.contains('\n')) {
      final nl = nextText.indexOf('\n');
      final firstLine = nextText.substring(0, nl);
      final rest = nextText.substring(nl + 1);
      final mdMatch = _mdHeadingLine.firstMatch(firstLine);
      final pMatch = mdMatch == null
          ? _pHeadingLine.firstMatch(firstLine)
          : null;
      if ((mdMatch != null && mdMatch[2]!.trim().isNotEmpty) ||
          (pMatch != null && pMatch[2]!.trim().isNotEmpty)) {
        final level = mdMatch != null
            ? mdMatch[1]!.length.clamp(1, 4)
            : int.parse(pMatch![1]!);
        final titleText = (mdMatch != null ? mdMatch[2]! : pMatch![2]!).trim();
        final heading = CardBlock.heading(level: level, text: titleText);
        final nextPara = CardBlock.paragraph(rest);
        final front = [..._doc.front];
        final back = [..._doc.back];
        final list = loc.isBack ? back : front;
        list.replaceRange(loc.index, loc.index + 1, [heading, nextPara]);
        _editingBlockId = null;
        _commitDoc(
          CardDocument(front: front, back: back, hasBack: _doc.hasBack),
        );
        _startEditing(
          nextPara,
          isBack: loc.isBack,
          initialSelection: TextSelection.collapsed(offset: rest.length),
        );
        return;
      }
    }

    // 4. 连续双回车：将当前已写完的一段即刻转为实时渲染样式，并在下方无缝开启下一段。
    if (loc.block.kind == CardBlockKind.paragraph &&
        nextText.endsWith('\n\n') &&
        nextText.trim().isNotEmpty) {
      final completed = nextText.substring(0, nextText.length - 2);
      final parsed = CardDocument.parse(completed).front;
      final front = [..._doc.front];
      final back = [..._doc.back];
      final list = loc.isBack ? back : front;
      final newParagraph = CardBlock.paragraph('');
      list.replaceRange(loc.index, loc.index + 1, [...parsed, newParagraph]);
      _editingBlockId = null;
      _commitDoc(CardDocument(front: front, back: back, hasBack: _doc.hasBack));
      _startEditing(newParagraph, isBack: loc.isBack);
      return;
    }

    final updated = loc.block.withEditedText(nextText);
    _replaceBlock(
      loc.isBack,
      loc.index,
      updated,
      edit: (
        blockId: id,
        isBack: loc.isBack,
        blockIndex: loc.index,
        before: previousSelection,
        after: value.selection,
        composed: composed,
      ),
    );
  }

  void _replaceBlock(
    bool isBack,
    int index,
    CardBlock updated, {
    _VisualTextEdit? edit,
  }) {
    final front = [..._doc.front];
    final back = [..._doc.back];
    if (isBack) {
      if (index < 0 || index >= back.length) return;
      back[index] = updated;
    } else {
      if (index < 0 || index >= front.length) return;
      front[index] = updated;
    }
    _commitDoc(
      CardDocument(front: front, back: back, hasBack: _doc.hasBack),
      edit: edit,
      rebuildSelf: edit == null,
    );
  }

  void updateBlockAt(bool isBack, int index, CardBlock updated) {
    _replaceBlock(isBack, index, updated);
  }

  void removeBlockAt(bool isBack, int index) {
    final front = [..._doc.front];
    final back = [..._doc.back];
    CardBlock? removed;
    if (isBack) {
      if (index < 0 || index >= back.length) return;
      removed = back.removeAt(index);
    } else {
      if (index < 0 || index >= front.length) return;
      removed = front.removeAt(index);
    }
    if (removed.id == _editingBlockId) {
      _editingBlockId = null;
      _editingFocus.unfocus();
    }
    if (removed.id == _lastTextBlockId) {
      _lastTextBlockId = null;
    }
    _commitDoc(CardDocument(front: front, back: back, hasBack: _doc.hasBack));
  }

  void _moveBlock(bool isBack, int index, int delta) {
    final list = isBack ? [..._doc.back] : [..._doc.front];
    final nextIndex = index + delta;
    if (nextIndex < 0 || nextIndex >= list.length) return;
    final item = list.removeAt(index);
    list.insert(nextIndex, item);
    _commitSide(isBack, list);
  }

  void _commitSide(bool isBack, List<CardBlock> blocks) {
    _commitDoc(
      isBack
          ? CardDocument(front: _doc.front, back: blocks, hasBack: _doc.hasBack)
          : CardDocument(front: blocks, back: _doc.back, hasBack: _doc.hasBack),
    );
  }

  void duplicateBlockAt(bool isBack, int index) {
    final blocks = isBack ? [..._doc.back] : [..._doc.front];
    blocks.insert(index + 1, _duplicateBlock(blocks[index]));
    _commitSide(isBack, blocks);
  }

  CardBlock _duplicateBlock(CardBlock block) {
    final raw = block.rawSource;
    // Factories copy list storage and assign a fresh ID while preserving verbatim syntax.
    return switch (block.kind) {
      CardBlockKind.paragraph => CardBlock.paragraph(
        block.text,
        rawSource: raw,
      ),
      CardBlockKind.heading => CardBlock.heading(
        level: block.level,
        text: block.text,
        rawSource: raw,
      ),
      CardBlockKind.quote => CardBlock.quote(block.text, rawSource: raw),
      CardBlockKind.bulletList => CardBlock.bulletList(
        block.items,
        rawSource: raw,
      ),
      CardBlockKind.orderedList => CardBlock.orderedList(
        block.items,
        rawSource: raw,
      ),
      CardBlockKind.choice => CardBlock.choice(
        options: block.choiceOptions,
        multi: block.choiceMulti,
        fixed: block.choiceFixed,
        rawSource: raw,
      ),
      CardBlockKind.match => CardBlock.match(
        pairs: block.matchPairs,
        fixed: block.matchFixed,
        rawSource: raw,
      ),
      CardBlockKind.type => CardBlock.type(
        answers: block.typeAnswers,
        hint: block.typeHint,
        caseSensitive: block.typeCaseSensitive,
        rawSource: raw,
      ),
      CardBlockKind.table => CardBlock.table(
        headers: block.tableHeaders,
        alignments: block.tableAlignments,
        rows: block.tableRows,
        rawSource: raw,
      ),
      CardBlockKind.formula => CardBlock.formula(
        block.formulaTex,
        rawSource: raw,
      ),
      CardBlockKind.code => CardBlock.code(
        code: block.codeBody,
        language: block.codeLanguage,
        rawSource: raw,
      ),
      CardBlockKind.image => CardBlock.image(block.mediaId, rawSource: raw),
      CardBlockKind.mask => CardBlock.mask(
        ImageMaskData(
          mediaId: block.mediaId,
          rects: List<ImageMaskRect>.unmodifiable(block.maskData!.rects),
        ),
        rawSource: raw,
      ),
      CardBlockKind.audio => CardBlock.audio(
        mediaId: block.mediaId,
        label: block.audioLabel,
        rawSource: raw,
      ),
      CardBlockKind.speak => CardBlock.speak(
        text: block.text,
        lang: block.speakLang,
        rate: block.speakRate,
        rawSource: raw,
      ),
      CardBlockKind.reference => CardBlock.reference(
        cardId: block.referenceId,
        label: block.referenceLabel,
        embed: block.referenceEmbed,
        rawSource: raw,
      ),
    };
  }

  void moveBlockToOtherSide(bool isBack, int index) {
    final front = [..._doc.front];
    final back = [..._doc.back];
    final block = (isBack ? back : front).removeAt(index);
    (isBack ? front : back).add(block);
    _activeSideIsBack = !isBack;
    _lastTextBlockId = null;
    _commitDoc(CardDocument(front: front, back: back, hasBack: true));
  }

  /// 插入新块到当前激活面的光标/锚点之后或末尾。
  void insertBlock(
    CardBlock block, {
    bool? targetBack,
    bool focusIfTextual = false,
  }) => _insertBlocks(
    [block],
    targetBack: targetBack,
    focusIfTextual: focusIfTextual,
  );

  void insertImages(List<String> mediaIds, {bool? targetBack}) => _insertBlocks(
    [for (final id in mediaIds) CardBlock.image(id)],
    targetBack: targetBack,
  );

  void _insertBlocks(
    List<CardBlock> blocks, {
    bool? targetBack,
    bool focusIfTextual = false,
  }) {
    final block = blocks.first;
    final toBack = targetBack ?? activeSideIsBack;
    final hasBack = _doc.hasBack || toBack;
    final front = [..._doc.front];
    final back = [..._doc.back];
    final list = toBack ? back : front;

    var insertAt = list.length;
    final anchorId = _editingBlockId ?? _lastTextBlockId;
    if (anchorId != null) {
      final loc = _locateBlock(anchorId);
      if (loc != null && loc.isBack == toBack) {
        if (!block.isTextual &&
            loc.block.isTextual &&
            loc.block.editableText.trim().isEmpty) {
          list.removeAt(loc.index);
          insertAt = loc.index;
        } else {
          insertAt = loc.index + 1;
        }
      }
    }
    list.insertAll(insertAt, blocks);
    _activeSideIsBack = toBack;
    if (!block.isTextual) {
      // 插入非文本模块后清空文本锚点，避免后续行内插入意外跳回上方旧段落。
      _lastTextBlockId = null;
    }
    if (!focusIfTextual) {
      _editingBlockId = null;
      _editingFocus.unfocus();
    }
    if (focusIfTextual && block.isTextual) {
      _commitDoc(
        CardDocument(front: front, back: back, hasBack: hasBack),
        rebuildSelf: false,
      );
      _startEditing(block, isBack: toBack);
      return;
    }
    _commitDoc(CardDocument(front: front, back: back, hasBack: hasBack));
  }

  /// 切换当前选区或光标处的加粗格式：已在加粗语法内则一键取消，否则原地加粗，不跳段。
  void toggleBoldFormat({String placeholder = '内容', bool? targetBack}) {
    final target = _resolveInlineTargetBlock(
      targetBack: targetBack,
      fallbackToSideLast: true,
    );
    if (target == null) {
      wrapInlineFormat(
        '[T#B#',
        ']',
        placeholder: placeholder,
        targetBack: targetBack,
      );
      return;
    }
    final text = _editingBlockId == target.block.id
        ? _editingController.text
        : target.block.editableText;
    final sel = target.selection;
    final match = _findBoldMatchAround(text, sel);
    if (match != null) {
      final isTag = match[1] != null;
      final prefixLen = isTag ? 5 : 2;
      final body = isTag ? match[2]! : match[4]!;
      final nextText = text.replaceRange(match.start, match.end, body);
      final newBase = (sel.baseOffset - prefixLen).clamp(
        match.start,
        match.start + body.length,
      );
      final newExtent = (sel.extentOffset - prefixLen).clamp(
        match.start,
        match.start + body.length,
      );
      final nextSel = TextSelection(
        baseOffset: newBase,
        extentOffset: newExtent,
      );
      final updated = target.block.withEditedText(nextText);
      _replaceBlock(target.isBack, target.index, updated);
      _startEditing(updated, isBack: target.isBack, initialSelection: nextSel);
      return;
    }
    wrapInlineFormat(
      '[T#B#',
      ']',
      placeholder: placeholder,
      targetBack: targetBack,
    );
  }

  /// 对当前聚焦/锚点/末尾文本块选区应用行内格式，不强制跳段。
  void wrapInlineFormat(
    String prefix,
    String suffix, {
    String placeholder = '内容',
    bool? targetBack,
  }) {
    final toBack = targetBack ?? activeSideIsBack;
    final target = _resolveInlineTargetBlock(
      targetBack: targetBack,
      fallbackToSideLast: true,
    );
    if (target == null) {
      final newBlock = CardBlock.paragraph('$prefix$placeholder$suffix');
      insertBlock(newBlock, targetBack: toBack, focusIfTextual: true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _editingBlockId != newBlock.id) return;
        _editingController.selection = TextSelection(
          baseOffset: prefix.length,
          extentOffset: prefix.length + placeholder.length,
        );
      });
      return;
    }
    final text = _editingBlockId == target.block.id
        ? _editingController.text
        : target.block.editableText;
    final start = target.selection.start.clamp(0, text.length);
    final end = target.selection.end.clamp(0, text.length);
    final selected = start == end ? placeholder : text.substring(start, end);
    final nextText = text.replaceRange(start, end, '$prefix$selected$suffix');
    final nextSel = TextSelection(
      baseOffset: start + prefix.length,
      extentOffset: start + prefix.length + selected.length,
    );
    final updated = target.block.withEditedText(nextText);
    _replaceBlock(target.isBack, target.index, updated);
    _startEditing(updated, isBack: target.isBack, initialSelection: nextSel);
  }

  /// 原地将挖空/行内公式插入到当前光标或正在书写的文本末尾，避免跳段另起新段。
  void insertInlineSnippet(String snippet, {bool? targetBack}) {
    final toBack = targetBack ?? activeSideIsBack;
    final target = _resolveInlineTargetBlock(
      targetBack: targetBack,
      fallbackToSideLast: true,
    );
    if (target == null) {
      insertBlock(
        CardBlock.paragraph(snippet),
        targetBack: toBack,
        focusIfTextual: true,
      );
      return;
    }
    final text = _editingBlockId == target.block.id
        ? _editingController.text
        : target.block.editableText;
    final start = target.selection.start.clamp(0, text.length);
    final end = target.selection.end.clamp(0, text.length);
    final nextText = text.replaceRange(start, end, snippet);
    final nextSel = TextSelection.collapsed(offset: start + snippet.length);
    final updated = target.block.withEditedText(nextText);
    _replaceBlock(target.isBack, target.index, updated);
    _startEditing(updated, isBack: target.isBack, initialSelection: nextSel);
  }

  /// 点击底部「标题」按钮：
  /// - 当前是标题块（或带 `# ` / `[P#H1#...]` 标题语法）时，立即取消标题格式还原为普通正文；
  /// - 当前是普通单行段时原地转 H1，多行段时只把光标所在行拆成 H1；
  /// - 未激活任何文本块时新建空 H1 块（再点一次即可取消还原为空段落）。
  void toggleHeadingOnActiveBlock() {
    final target = _resolveInlineTargetBlock(fallbackToSideLast: false);
    if (target != null) {
      final block = target.block;
      final text = _editingBlockId == block.id
          ? _editingController.text
          : block.editableText;
      final sel = target.selection;

      // 1. 已是标题块 -> 立即取消标题格式，还原普通段落并保留文字与光标位置。
      if (block.kind == CardBlockKind.heading) {
        final restored = CardBlock.paragraph(text, id: block.id);
        _replaceBlock(target.isBack, target.index, restored);
        _startEditing(restored, isBack: target.isBack, initialSelection: sel);
        return;
      }

      // 2. 普通段落：只处理光标所在行，支持取消 `# ` / `[P#H1#...]` 或把当前行转为标题。
      if (block.kind == CardBlockKind.paragraph) {
        final line = _lineRangeAt(text, sel.baseOffset);
        final lineText = text.substring(line.start, line.end);

        // 2a. 光标所在行已手写 `# 标题` 或 `[P#H1#标题]` -> 剥离标记取消标题。
        final mdMatch = _mdHeadingLine.firstMatch(lineText);
        final pMatch = mdMatch == null
            ? _pHeadingLine.firstMatch(lineText)
            : null;
        if (mdMatch != null || pMatch != null) {
          final stripped = mdMatch != null ? mdMatch[2]! : pMatch![2]!;
          final prefixLen = mdMatch != null ? mdMatch[1]!.length : 6;
          final nextText = text.replaceRange(line.start, line.end, stripped);
          final nextOffset = (sel.baseOffset - prefixLen).clamp(
            line.start,
            line.start + stripped.length,
          );
          final updated = block.withEditedText(nextText);
          _replaceBlock(target.isBack, target.index, updated);
          _startEditing(
            updated,
            isBack: target.isBack,
            initialSelection: TextSelection.collapsed(offset: nextOffset),
          );
          return;
        }

        // 2b. 单行段落 -> 原地转为 H1 标题块。
        if (!text.contains('\n')) {
          final heading = CardBlock.heading(level: 1, text: text, id: block.id);
          _replaceBlock(target.isBack, target.index, heading);
          _startEditing(heading, isBack: target.isBack, initialSelection: sel);
          return;
        }

        // 2c. 多行段落 -> 仅将光标所在行拆成独立 H1 标题块，不破坏其余正文行。
        final before = line.start > 0 ? text.substring(0, line.start - 1) : '';
        final after = line.end < text.length
            ? text.substring(line.end + 1)
            : '';
        final heading = CardBlock.heading(level: 1, text: lineText);
        final replacement = <CardBlock>[
          if (before.isNotEmpty) CardBlock.paragraph(before),
          heading,
          if (after.isNotEmpty) CardBlock.paragraph(after),
        ];
        final front = [..._doc.front];
        final back = [..._doc.back];
        final list = target.isBack ? back : front;
        list.replaceRange(target.index, target.index + 1, replacement);
        _editingBlockId = null;
        _commitDoc(
          CardDocument(front: front, back: back, hasBack: _doc.hasBack),
        );
        final offsetInLine = (sel.baseOffset - line.start).clamp(
          0,
          lineText.length,
        );
        _startEditing(
          heading,
          isBack: target.isBack,
          initialSelection: TextSelection.collapsed(offset: offsetInLine),
        );
        return;
      }

      // 3. 引用或列表块 -> 转为标题块。
      final converted = block.convertTextStyle(
        CardBlockKind.heading,
        nextLevel: 1,
      );
      _replaceBlock(target.isBack, target.index, converted);
      _startEditing(converted, isBack: target.isBack);
      return;
    }

    insertBlock(
      CardBlock.heading(level: 1, text: ''),
      targetBack: activeSideIsBack,
      focusIfTextual: true,
    );
  }

  /// 点击底部「答案线」按钮：无背面时划出答案线并聚焦背面书写，已有则跳至背面。
  /// 保存并继续下一张后自动将焦点落回首段正面输入框，连续输入不中断。
  void focusFirstFrontBlock() {
    if (_doc.front.isNotEmpty && _doc.front.first.isTextual) {
      _activeSideIsBack = false;
      _startEditing(_doc.front.first, isBack: false);
    }
  }

  void enableOrFocusBackSide() {
    if (!_doc.hasBack) {
      if (_editingBlockId != null) _commitAndFinishEditing();
      final firstBack = CardBlock.paragraph('');
      _activeSideIsBack = true;
      _commitDoc(
        CardDocument(front: _doc.front, back: [firstBack], hasBack: true),
      );
      _startEditing(firstBack, isBack: true);
      return;
    }
    _activeSideIsBack = true;
    if (_doc.back.isEmpty) {
      insertBlock(
        CardBlock.paragraph(''),
        targetBack: true,
        focusIfTextual: true,
      );
    } else if (_doc.back.last.isTextual) {
      _startEditing(_doc.back.last, isBack: true);
    } else {
      insertBlock(
        CardBlock.paragraph(''),
        targetBack: true,
        focusIfTextual: true,
      );
    }
  }

  /// 点击画布末尾空白区域时，如 Obsidian 般自然聚焦末尾段或新起一段续写。
  void _focusEndOfCanvas() {
    if (widget.readOnly) return;
    if (_editingBlockId != null) {
      _commitAndFinishEditing();
      return;
    }
    final toBack = _doc.hasBack;
    final list = toBack ? _doc.back : _doc.front;
    if (list.isNotEmpty && list.last.isTextual) {
      _startEditing(list.last, isBack: toBack);
    } else {
      insertBlock(
        CardBlock.paragraph(''),
        targetBack: toBack,
        focusIfTextual: true,
      );
    }
  }

  bool _canVisualEdit(CardBlock block) =>
      block.kind == CardBlockKind.choice ||
      block.kind == CardBlockKind.match ||
      block.kind == CardBlockKind.type ||
      block.kind == CardBlockKind.table ||
      block.kind == CardBlockKind.formula ||
      block.kind == CardBlockKind.code ||
      block.kind == CardBlockKind.mask ||
      block.kind == CardBlockKind.speak;

  /// 长按任意块或轻点无编辑弹窗块时，弹出原生玻璃操作菜单（排序/遮挡/删除）。
  Future<void> _openBlockActions(CardBlock requested) async {
    if (widget.readOnly) return;
    _commitAndFinishEditing();
    final location = _locateBlock(requested.id);
    if (location == null) return;
    final (:block, :isBack, :index) = location;
    final count = (isBack ? _doc.back : _doc.front).length;
    if (_activeSideIsBack != isBack) setState(() => _activeSideIsBack = isBack);
    final action = await showGlassDialog<String>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        const itemShape = RoundedSuperellipseBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        );
        return GlassAlertDialog(
          title: Text(block.displayLabel),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (block.isTextual || _canVisualEdit(block))
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text('编辑内容'),
                    shape: itemShape,
                    onTap: () => Navigator.pop(dialogContext, 'edit'),
                  ),
                if (block.kind == CardBlockKind.image)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: const Icon(Icons.open_in_full_rounded),
                    title: const Text('查看原图'),
                    shape: itemShape,
                    onTap: () => Navigator.pop(dialogContext, 'preview'),
                  ),
                if (block.kind == CardBlockKind.image &&
                    widget.onCropImage != null)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: const Icon(Icons.crop_rotate_rounded),
                    title: const Text('裁切与矫正'),
                    shape: itemShape,
                    onTap: () => Navigator.pop(dialogContext, 'crop'),
                  ),
                if (block.kind == CardBlockKind.image)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: const Icon(Icons.grid_on_rounded),
                    title: const Text('制作图片遮挡'),
                    shape: itemShape,
                    onTap: () => Navigator.pop(dialogContext, 'mask'),
                  ),
                if (index > 0)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: const Icon(Icons.arrow_upward_rounded),
                    title: const Text('上移一段'),
                    shape: itemShape,
                    onTap: () => Navigator.pop(dialogContext, 'up'),
                  ),
                if (index < count - 1)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: const Icon(Icons.arrow_downward_rounded),
                    title: const Text('下移一段'),
                    shape: itemShape,
                    onTap: () => Navigator.pop(dialogContext, 'down'),
                  ),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  leading: const Icon(Icons.copy_rounded),
                  title: const Text('复制此块'),
                  shape: itemShape,
                  onTap: () => Navigator.pop(dialogContext, 'duplicate'),
                ),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  leading: const Icon(Icons.swap_vert_rounded),
                  title: Text(isBack ? '移到正面' : '移到背面'),
                  shape: itemShape,
                  onTap: () => Navigator.pop(dialogContext, 'other-side'),
                ),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  leading: Icon(
                    Icons.delete_outline_rounded,
                    color: colors.error,
                  ),
                  title: Text('删除', style: TextStyle(color: colors.error)),
                  shape: itemShape,
                  onTap: () => Navigator.pop(dialogContext, 'delete'),
                ),
              ],
            ),
          ),
          actions: [_dialogCloseAction(dialogContext)],
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'edit':
        if (block.isTextual) {
          _startEditing(block, isBack: isBack);
        } else {
          await widget.onEditBlock(block, isBack, index);
        }
      case 'preview':
        final mediaId = block.mediaId;
        if (mediaId.isNotEmpty) {
          final side = isBack ? _doc.back : _doc.front;
          var start = index;
          var end = index;
          while (start > 0 && side[start - 1].kind == CardBlockKind.image) {
            start--;
          }
          while (end + 1 < side.length &&
              side[end + 1].kind == CardBlockKind.image) {
            end++;
          }
          final items = <FullscreenImageItem>[];
          var initial = 0;
          for (var k = start; k <= end; k++) {
            final id = side[k].mediaId;
            if (id.isEmpty) continue;
            final b = await widget.store.media(id);
            if (b == null) continue;
            if (k == index) initial = items.length;
            items.add(FullscreenImageItem(bytes: b));
          }
          if (items.isNotEmpty && mounted) {
            await showAdaptiveFullscreenImage(
              context: context,
              bytes: items[initial].bytes,
              gallery: items,
              initialIndex: initial,
            );
          }
        }
      case 'crop':
        await widget.onCropImage?.call(block, isBack, index);
      case 'mask':
        await widget.onAddMaskToImage(block, isBack, index);
      case 'up':
        _moveBlock(isBack, index, -1);
      case 'down':
        _moveBlock(isBack, index, 1);
      case 'duplicate':
        duplicateBlockAt(isBack, index);
      case 'other-side':
        moveBlockToOtherSide(isBack, index);
      case 'delete':
        removeBlockAt(isBack, index);
    }
  }

  /// 长按答案分割线提供「互换正反面 / 移除答案线」操作。
  Future<void> _openDividerActions() async {
    if (widget.readOnly || !_doc.hasBack) return;
    final action = await showGlassDialog<String>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        const itemShape = RoundedSuperellipseBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        );
        return GlassAlertDialog(
          title: const Text('答案分隔线'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                leading: const Icon(Icons.swap_vert_rounded),
                title: const Text('互换正反面'),
                shape: itemShape,
                onTap: () => Navigator.pop(dialogContext, 'swap'),
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: colors.error,
                ),
                title: Text('移除答案分隔线', style: TextStyle(color: colors.error)),
                shape: itemShape,
                onTap: () => Navigator.pop(dialogContext, 'merge'),
              ),
            ],
          ),
          actions: [_dialogCloseAction(dialogContext)],
        );
      },
    );
    if (!mounted || action == null) return;
    if (action == 'swap') {
      _editingBlockId = null;
      _editingFocus.unfocus();
      _commitDoc(_doc.swapFrontBack());
    } else if (action == 'merge') {
      _editingBlockId = null;
      _editingFocus.unfocus();
      _activeSideIsBack = false;
      _commitDoc(
        CardDocument(
          front: [..._doc.front, ..._doc.back],
          back: const [],
          hasBack: false,
        ),
      );
    }
  }

  Widget _buildBlockItem(
    CardBlock block,
    bool isBack, {
    bool dragPreview = false,
  }) {
    final c = Theme.of(context).colorScheme;
    final editing = !dragPreview && _editingBlockId == block.id;
    final fontSize = widget.store.preferences.fontSize;

    // 1. 当前聚焦编辑的文本块：无边框透明原位输入框，字号与最终渲染态一致，边写边出样式。
    if (block.isTextual && editing) {
      final headingBoost = block.kind == CardBlockKind.heading
          ? switch (block.level) {
              1 => 6.0,
              2 => 4.0,
              3 => 2.0,
              _ => 1.0,
            }
          : 0.0;
      final style = TextStyle(
        fontSize: fontSize + headingBoost,
        height: 1.55,
        fontWeight: block.kind == CardBlockKind.heading
            ? FontWeight.w700
            : FontWeight.normal,
        color: block.kind == CardBlockKind.quote
            ? c.onSurfaceVariant
            : c.onSurface,
      );
      return Padding(
        padding: EdgeInsets.only(
          left: block.kind == CardBlockKind.quote ? 12 : 0,
          top: headingBoost > 0 ? 6 : 2,
          bottom: 2,
        ),
        child: DecoratedBox(
          decoration: block.kind == CardBlockKind.quote
              ? BoxDecoration(
                  border: Border(
                    left: BorderSide(
                      color: c.primary.withValues(alpha: .7),
                      width: 3,
                    ),
                  ),
                )
              : const BoxDecoration(),
          child: Padding(
            padding: EdgeInsets.only(
              left: block.kind == CardBlockKind.quote ? 10 : 0,
            ),
            child: _LivePillBackdrop(
              controller: _editingController,
              colorScheme: c,
              child: TextField(
                key: ValueKey('edit-${block.id}'),
                controller: _editingController,
                focusNode: _editingFocus,
                autofocus: !widget.readOnly,
                readOnly: widget.readOnly,
                minLines: 1,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                contextMenuBuilder: glassTextContextMenuBuilder,
                onChanged: _onUserTextChanged,
                style: style,
                decoration: InputDecoration(
                  filled: false,
                  fillColor: Colors.transparent,
                  hoverColor: Colors.transparent,
                  focusColor: Colors.transparent,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 4),
                  hintText: isBack ? '在这里写下答案…' : '你想记住的问题是什么？',
                ),
              ),
            ),
          ),
        ),
      );
    }

    // 2. 非聚焦文本块与所有图形块：纯净无缝实时渲染，无套盒、无悬停灰色阴影区块。
    final source = block.toSource();
    return MouseRegion(
      cursor: widget.readOnly
          ? SystemMouseCursors.basic
          : (block.isTextual
                ? SystemMouseCursors.text
                : SystemMouseCursors.click),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.readOnly
            ? null
            : () {
                if (block.isTextual) {
                  _startEditing(block, isBack: isBack);
                } else {
                  if (_activeSideIsBack != isBack) {
                    setState(() => _activeSideIsBack = isBack);
                  }
                  if (_canVisualEdit(block)) {
                    _commitAndFinishEditing();
                    final location = _locateBlock(block.id);
                    if (location != null) {
                      widget.onEditBlock(block, isBack, location.index);
                    }
                  } else {
                    _openBlockActions(block);
                  }
                }
              },
        onLongPress: widget.readOnly
            ? null
            : () {
                AppHaptics.light(context);
                _openBlockActions(block);
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: source.trim().isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    isBack ? '在这里写下答案…' : '你想记住的问题是什么？',
                    style: TextStyle(
                      fontSize: fontSize,
                      height: 1.55,
                      color: c.onSurfaceVariant.withValues(alpha: .55),
                    ),
                  ),
                )
              : RepaintBoundary(
                  child: ContentView(
                    source: source,
                    store: widget.store,
                    revealed: true,
                    interactive: false,
                    compact: true,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _buildSideBlocks(
    List<CardBlock> blocks,
    bool isBack,
    Color paperColor,
  ) {
    // Each consecutive image gallery occupies one drag row. Its items still
    // keep their own block IDs and can be moved individually from the menu.
    final ranges = <({int start, int end})>[];
    for (var start = 0; start < blocks.length;) {
      var end = start + 1;
      if (blocks[start].kind == CardBlockKind.image) {
        while (end < blocks.length && blocks[end].kind == CardBlockKind.image) {
          end++;
        }
      }
      ranges.add((start: start, end: end));
      start = end;
    }
    final hasMultipleRows = ranges.length > 1;
    Widget buildRow(int rowIndex, {bool dragPreview = false}) {
      final (:start, :end) = ranges[rowIndex];
      final block = blocks[start];
      final isGallery = end - start > 1;
      final key = isGallery
          ? ValueKey('visual-gallery-\${block.id}')
          : ValueKey(block.id);
      final content = isGallery
          ? RepaintBoundary(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: AdaptiveMediaGallery(
                  mediaIds: [
                    for (var i = start; i < end; i++) blocks[i].mediaId,
                  ],
                  store: widget.store,
                  compact: true,
                  onTapItem: widget.readOnly
                      ? null
                      : (i) => _openBlockActions(blocks[start + i]),
                  onLongPressItem: widget.readOnly
                      ? null
                      : (i) {
                          AppHaptics.light(context);
                          _openBlockActions(blocks[start + i]);
                        },
                ),
              ),
            )
          : _buildBlockItem(block, isBack, dragPreview: dragPreview);
      if (!hasMultipleRows) return KeyedSubtree(key: key, child: content);
      final handle = MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: SizedBox(
          width: 34,
          height: 36,
          child: Icon(
            Icons.drag_indicator_rounded,
            size: 18,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
      return Row(
        key: key,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: content),
          if (dragPreview)
            handle
          else
            ReorderableDelayedDragStartListener(
              key: ValueKey('drag-\${block.id}'),
              index: rowIndex,
              child: Tooltip(
                message: isGallery ? '长按拖动整组图片' : '长按拖动排序',
                triggerMode: TooltipTriggerMode.manual,
                child: handle,
              ),
            ),
        ],
      );
    }

    if (!hasMultipleRows) {
      return SliverList.builder(
        key: ValueKey(('blocks', isBack)),
        itemCount: ranges.length,
        itemBuilder: (_, index) => buildRow(index),
      );
    }
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return SliverReorderableList(
      key: ValueKey(('reorderable-blocks', isBack)),
      itemCount: ranges.length,
      itemBuilder: (_, index) => buildRow(index),
      // Text input is already committed as it changes. Keep its row intact
      // while Flutter holds the drag indices, even if it contains block syntax.
      onReorderStart: (index) {
        final id = blocks[ranges[index].start].id;
        _commitAndFinishEditing(reparse: false);
        _draggedBlock = (document: _doc, isBack: isBack, blockId: id);
      },
      proxyDecorator: (child, index, animation) {
        final (:start, :end) = ranges[index];
        final proxy = end - start == 1 && blocks[start].isTextual
            ? buildRow(index, dragPreview: true)
            : child;
        return AnimatedBuilder(
          animation: animation,
          child: proxy,
          builder: (_, child) => Material(
            color: paperColor,
            borderRadius: BorderRadius.circular(12),
            elevation: reducedMotion ? 0 : 4 * animation.value,
            child: child,
          ),
        );
      },
      onReorderItem: (oldIndex, newIndex) {
        final drag = _draggedBlock;
        _draggedBlock = null;
        if (widget.readOnly ||
            drag == null ||
            drag.isBack != isBack ||
            !identical(drag.document, _doc)) {
          return;
        }
        final (:start, :end) = ranges[oldIndex];
        final side = isBack ? _doc.back : _doc.front;
        if (side[start].id != drag.blockId) return;
        _commitAndFinishEditing(reparse: false);
        if (!identical(drag.document, _doc)) return;
        final target = ranges[newIndex];
        final reordered = [...side];
        final moved = reordered.sublist(start, end);
        reordered.removeRange(start, end);
        final insertAt = oldIndex < newIndex
            ? target.end - moved.length
            : target.start;
        reordered.insertAll(insertAt, moved);
        _activeSideIsBack = isBack;
        _commitSide(isBack, reordered);
      },
    );
  }

  Widget _emptySide({bool? isBack}) {
    final empty = isBack == null;
    final colors = Theme.of(context).colorScheme;
    return SliverToBoxAdapter(
      child: MouseRegion(
        cursor: widget.readOnly
            ? SystemMouseCursors.basic
            : SystemMouseCursors.text,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.readOnly
              ? null
              : () => insertBlock(
                  CardBlock.paragraph(''),
                  targetBack: isBack ?? false,
                  focusIfTextual: true,
                ),
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: isBack == false ? 6 : 4),
            child: Text(
              switch (isBack) {
                null => '写下问题，点底部工具栏插入格式或题型\n输入 --- 划分背面答案',
                false => '你想记住的问题是什么？',
                true => '在这里写下答案…',
              },
              style: TextStyle(
                fontSize: widget.store.preferences.fontSize,
                height: empty ? 1.7 : 1.55,
                color: colors.onSurfaceVariant.withValues(
                  alpha: empty ? .58 : .55,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _answerDivider() {
    final colors = Theme.of(context).colorScheme;
    return SliverToBoxAdapter(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: () {
          AppHaptics.light(context);
          _openDividerActions();
        },
        onTap: () => setState(() => _activeSideIsBack = true),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              Expanded(child: Divider(color: colors.outlineVariant)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  '解 答',
                  style: TextStyle(
                    fontSize: 11,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(child: Divider(color: colors.outlineVariant)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final paperColor =
        Theme.of(context).inputDecorationTheme.fillColor ?? _settingsCard(c);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: RepaintBoundary(
        child: Material(
          color: paperColor,
          surfaceTintColor: Colors.transparent,
          shape: const RoundedSuperellipseBorder(
            borderRadius: BorderRadius.all(Radius.circular(18)),
          ),
          clipBehavior: Clip.antiAlias,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _focusEndOfCanvas,
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                  sliver: SliverMainAxisGroup(
                    slivers: [
                      if (_doc.front.isEmpty)
                        _emptySide(isBack: _doc.hasBack ? false : null)
                      else
                        _buildSideBlocks(_doc.front, false, paperColor),
                      if (_doc.hasBack) ...[
                        _answerDivider(),
                        if (_doc.back.isEmpty)
                          _emptySide(isBack: true)
                        else
                          _buildSideBlocks(_doc.back, true, paperColor),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
