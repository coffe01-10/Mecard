part of 'app.dart';

TextSelection _clampEditorSelection(TextSelection selection, int length) {
  if (!selection.isValid) return TextSelection.collapsed(offset: length);
  return TextSelection(
    baseOffset: selection.baseOffset.clamp(0, length),
    extentOffset: selection.extentOffset.clamp(0, length),
    affinity: selection.affinity,
    isDirectional: selection.isDirectional,
  );
}

TextEditingValue _editorSnapshot(TextEditingValue value) => TextEditingValue(
  text: value.text,
  selection: _clampEditorSelection(value.selection, value.text.length),
);

typedef _CardDraftFields = ({String tags, String chapter, bool restored});
typedef _CardDraftChange = ({
  _CardDraftFields before,
  _CardDraftFields after,
  List<String> addedTags,
});
typedef _VisualTextEdit = ({
  String blockId,
  bool isBack,
  int blockIndex,
  TextSelection before,
  TextSelection after,
  bool composed,
});

class _CardEditStep {
  const _CardEditStep(this.before, this.after, this.draft, this.visual);

  final TextEditingValue before;
  final TextEditingValue after;
  final _CardDraftChange? draft;
  final _VisualTextEdit? visual;
}

class _CardEditHistory {
  _CardEditHistory(TextEditingValue initial)
    : _current = _editorSnapshot(initial);

  static const _limit = 50;
  static const _typingWindow = Duration(milliseconds: 700);

  final _undo = <_CardEditStep>[];
  final _redo = <_CardEditStep>[];
  TextEditingValue _current;
  TextEditingValue? _composingBefore;
  ({Object target, int direction, DateTime time})? _typing;

  TextEditingValue? get composingBefore => _composingBefore;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  _CardEditStep? get lastUndo => canUndo ? _undo.last : null;

  void endTyping() => _typing = null;

  void reset(TextEditingValue value) {
    _current = _editorSnapshot(value);
    _composingBefore = null;
    _undo.clear();
    _redo.clear();
    endTyping();
  }

  _CardEditStep? record(
    TextEditingValue value, {
    Object? typingTarget,
    bool composing = false,
    _CardDraftChange? draft,
    _VisualTextEdit? visual,
  }) {
    if (composing) {
      _composingBefore ??= _current;
      endTyping();
      return null;
    }
    final composition = _composingBefore;
    _composingBefore = null;
    final before = composition ?? _current;
    final after = _current = _editorSnapshot(value);
    if (before.text == after.text && draft == null) {
      if (before.selection != after.selection) endTyping();
      return null;
    }

    final delta = after.text.length - before.text.length;
    final direction = delta.sign;
    final previous = _typing;
    final now = DateTime.now();
    final sameRun =
        previous != null &&
        previous.target == typingTarget &&
        now.difference(previous.time) <= _typingWindow;
    final typing =
        typingTarget != null &&
        composition == null &&
        !(visual?.composed ?? false) &&
        delta != 0 &&
        delta.abs() <= 2 &&
        (visual?.before ?? before.selection).isCollapsed &&
        (visual?.after ?? after.selection).isCollapsed;
    final merge = typing && sameRun && previous.direction == direction;

    _redo.clear();
    final merged = merge ? _undo.removeLast() : null;
    final start = merged?.before ?? before;
    if (start.text == after.text && draft == null) {
      endTyping();
      return null;
    }
    final firstVisual = merged?.visual;
    final visualEdit = visual != null && firstVisual != null
        ? (
            blockId: visual.blockId,
            isBack: visual.isBack,
            blockIndex: visual.blockIndex,
            before: firstVisual.before,
            after: visual.after,
            composed: visual.composed,
          )
        : visual;
    final step = _CardEditStep(start, after, draft, visualEdit);
    _undo.add(step);
    if (_undo.length > _limit) _undo.removeAt(0);
    _typing = typingTarget != null && typing
        ? (target: typingTarget, direction: direction, time: now)
        : null;
    return step;
  }

  _CardEditStep? undo() {
    if (!canUndo) return null;
    endTyping();
    final step = _undo.removeLast();
    _redo.add(step);
    _current = step.before;
    return step;
  }

  _CardEditStep? redo() {
    if (!canRedo) return null;
    endTyping();
    final step = _redo.removeLast();
    _undo.add(step);
    _current = step.after;
    return step;
  }
}

/// 写卡页首行带滑动滑块动画的紧凑双态切换胶囊（与 `_Pill` 同高度、同圆角、同色系）。
class _EditorModePill extends StatelessWidget {
  const _EditorModePill({required this.visualMode, required this.onChanged});

  final bool visualMode;
  final ValueChanged<bool> onChanged;

  static ({
    TextScaler scaler,
    TextDirection dir,
    double cellWidth,
    double innerHeight,
  })?
  _metricsCache;

  static ({double cellWidth, double innerHeight}) _measure(
    TextScaler scaler,
    TextDirection dir,
  ) {
    final cached = _metricsCache;
    if (cached != null && cached.scaler == scaler && cached.dir == dir) {
      return (cellWidth: cached.cellWidth, innerHeight: cached.innerHeight);
    }
    const labelStyle = TextStyle(fontSize: 11, fontWeight: FontWeight.w600);
    var widest = 0.0;
    var textHeight = 0.0;
    for (final label in const ['实时', '源码']) {
      final p = TextPainter(
        text: TextSpan(text: label, style: labelStyle),
        textDirection: dir,
        textScaler: scaler,
      )..layout();
      widest = math.max(widest, p.width);
      textHeight = math.max(textHeight, p.height);
      p.dispose();
    }
    final cellWidth = math.max(32.0, widest + 16);
    final innerHeight = math.max(22.0, textHeight + 8);
    _metricsCache = (
      scaler: scaler,
      dir: dir,
      cellWidth: cellWidth,
      innerHeight: innerHeight,
    );
    return (cellWidth: cellWidth, innerHeight: innerHeight);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final dur = _duration(context, 240);
    final metrics = _measure(
      MediaQuery.textScalerOf(context),
      Directionality.of(context),
    );
    final cellWidth = metrics.cellWidth;
    final innerHeight = metrics.innerHeight;

    Widget item(String label, bool target) {
      final selected = visualMode == target;
      return Semantics(
        button: true,
        selected: selected,
        label: '$label模式',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(target),
            child: SizedBox(
              width: cellWidth,
              height: innerHeight,
              child: Center(
                child: AnimatedDefaultTextStyle(
                  duration: dur,
                  curve: Curves.easeOutCubic,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? c.onPrimaryContainer : c.onSurfaceVariant,
                  ),
                  child: Text(label),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return GestureDetector(
      onHorizontalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v < -80) onChanged(true);
        if (v > 80) onChanged(false);
      },
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: c.surfaceContainerHighest.withValues(alpha: .65),
          borderRadius: BorderRadius.circular(10),
        ),
        child: SizedBox(
          width: cellWidth * 2,
          height: innerHeight,
          child: Stack(
            children: [
              AnimatedAlign(
                duration: dur,
                curve: Curves.easeOutCubic,
                alignment: visualMode
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                child: Container(
                  width: cellWidth,
                  height: innerHeight,
                  decoration: BoxDecoration(
                    color: c.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [item('实时', true), item('源码', false)],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 与 `_Pill` 和 `_EditorModePill` 同套设计语言的「放弃草稿」紧凑胶囊按钮。
class _DiscardDraftPill extends StatelessWidget {
  const _DiscardDraftPill({required this.enabled, required this.onTap});

  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final dur = _duration(context, 180);
    return Semantics(
      button: true,
      enabled: enabled,
      label: '放弃草稿',
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? onTap : null,
          child: AnimatedContainer(
            duration: dur,
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: enabled
                  ? c.secondaryContainer.withValues(alpha: .6)
                  : c.surfaceContainerHighest.withValues(alpha: .42),
              borderRadius: BorderRadius.circular(10),
            ),
            child: AnimatedDefaultTextStyle(
              duration: dur,
              style: TextStyle(
                fontSize: 11,
                fontWeight: enabled ? FontWeight.w500 : FontWeight.w400,
                color: enabled
                    ? c.onSecondaryContainer
                    : c.onSurfaceVariant.withValues(alpha: .48),
              ),
              child: const Text('放弃草稿'),
            ),
          ),
        ),
      ),
    );
  }
}
