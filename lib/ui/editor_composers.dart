part of 'app.dart';

/// 弹窗编辑回调返回类型：允许区分「保存新内容」与「删除已有块」。
sealed class _ComposerOutcome<T> {
  const _ComposerOutcome();
}

final class _ComposerSaved<T> extends _ComposerOutcome<T> {
  const _ComposerSaved(this.value);
  final T value;
}

final class _ComposerDeleted<T> extends _ComposerOutcome<T> {
  const _ComposerDeleted();
}

/// 仅点击右侧液态玻璃开关本身才触发切换，点击左侧文字说明不会误触。
class _ComposerSwitchRow extends StatelessWidget {
  const _ComposerSwitchRow({
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: TextStyle(fontSize: 15, color: c.onSurface)),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          CommonSwitch(
            value: value,
            semanticLabel: title,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

/// 编辑器图形化制作弹窗的统一内容框架（运行于 FlClash 同源液态玻璃 `showGlassSheet` 内）。
class _ComposerSheetFrame extends StatelessWidget {
  const _ComposerSheetFrame({
    required this.title,
    required this.actionLabel,
    required this.onSubmit,
    required this.children,
    this.error,
    this.onDelete,
  });

  final String title;
  final String actionLabel;
  final VoidCallback onSubmit;
  final List<Widget> children;
  final String? error;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
              ),
              if (onDelete != null)
                IconButton(
                  tooltip: '删除此模块',
                  onPressed: onDelete,
                  icon: Icon(Icons.delete_outline_rounded, color: colors.error),
                ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(context),
                icon: Icon(Icons.close_rounded, color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...children,
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      error!,
                      style: TextStyle(color: colors.error, fontSize: 13),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
          child: FilledButton(onPressed: onSubmit, child: Text(actionLabel)),
        ),
      ],
    );
  }
}

/// 图形化拼写题编辑器：支持多个等价标准答案、提示语与区分大小写开关。
class _TypeComposer extends StatefulWidget {
  const _TypeComposer({
    this.initialBlock,
    this.initialAnswer = '',
    this.initialCaseSensitive = false,
  });

  final CardBlock? initialBlock;
  final String initialAnswer;
  final bool initialCaseSensitive;

  @override
  State<_TypeComposer> createState() => _TypeComposerState();
}

class _TypeComposerState extends State<_TypeComposer> {
  late final List<TextEditingController> _answers;
  late final TextEditingController _hint;
  late bool _caseSensitive;
  String? _error;

  @override
  void initState() {
    super.initState();
    final block = widget.initialBlock;
    if (block != null && block.typeAnswers.isNotEmpty) {
      _answers = [
        for (final a in block.typeAnswers) TextEditingController(text: a),
      ];
      _hint = TextEditingController(text: block.typeHint);
      _caseSensitive = block.typeCaseSensitive;
    } else {
      _answers = [TextEditingController(text: widget.initialAnswer.trim())];
      _hint = TextEditingController();
      _caseSensitive = widget.initialCaseSensitive;
    }
  }

  @override
  void dispose() {
    for (final c in _answers) {
      c.dispose();
    }
    _hint.dispose();
    super.dispose();
  }

  void _submit() {
    final valid = [
      for (final c in _answers)
        if (c.text.trim().isNotEmpty) c.text.trim(),
    ];
    if (valid.isEmpty) {
      setState(() => _error = '请至少填写一个标准答案。');
      return;
    }
    Navigator.pop(
      context,
      _ComposerSaved(
        CardBlock.type(
          id: widget.initialBlock?.id,
          answers: valid,
          hint: _hint.text.trim(),
          caseSensitive: _caseSensitive,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final editing = widget.initialBlock != null;
    return _ComposerSheetFrame(
      title: editing ? '编辑拼写题' : '制作拼写题',
      actionLabel: editing ? '保存修改' : '插入拼写题',
      onDelete: editing
          ? () => Navigator.pop(context, const _ComposerDeleted<CardBlock>())
          : null,
      onSubmit: _submit,
      error: _error,
      children: [
        Text(
          '标准答案',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        for (final (index, controller) in _answers.indexed)
          Padding(
            key: ObjectKey(controller),
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(
                  child: AppFormField(
                    inlineLabel: true,
                    TextField(
                      controller: controller,
                      contextMenuBuilder: glassTextContextMenuBuilder,
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      inputFormatters: [
                        FilteringTextInputFormatter.singleLineFormatter,
                      ],
                      decoration: InputDecoration(
                        labelText: index == 0 ? '标准答案' : '等价答案 ${index + 1}',
                      ),
                    ),
                  ),
                ),
                if (_answers.length > 1)
                  IconButton(
                    tooltip: '删除答案 ${index + 1}',
                    onPressed: () {
                      setState(() => _answers.remove(controller));
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        controller.dispose();
                      });
                    },
                    icon: const Icon(Icons.remove_circle_outline_rounded),
                  ),
              ],
            ),
          ),
        OutlinedButton.icon(
          onPressed: () =>
              setState(() => _answers.add(TextEditingController())),
          icon: const Icon(Icons.add_rounded),
          label: const Text('添加等价答案'),
        ),
        const SizedBox(height: 12),
        AppFormField(
          inlineLabel: true,
          TextField(
            controller: _hint,
            contextMenuBuilder: glassTextContextMenuBuilder,
            inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
            decoration: const InputDecoration(labelText: '提示语（可选）'),
          ),
        ),
        const SizedBox(height: 12),
        _AppearanceCard(
          radius: 18,
          child: _ComposerSwitchRow(
            title: '区分大小写',
            value: _caseSensitive,
            onChanged: (v) => setState(() => _caseSensitive = v),
          ),
        ),
      ],
    );
  }
}

/// 图形化表格编辑器：交互网格增删行列与逐列对齐。
class _TableComposer extends StatefulWidget {
  const _TableComposer({
    this.initialBlock,
    this.initialColumns = 2,
    this.initialRows = 2,
  });

  final CardBlock? initialBlock;
  final int initialColumns;
  final int initialRows;

  @override
  State<_TableComposer> createState() => _TableComposerState();
}

class _TableComposerState extends State<_TableComposer> {
  static const _maxCols = 6;
  static const _maxRows = 16;

  final _hScroll = ScrollController();
  late final List<TextEditingController> _headers;
  late final List<TableAlignment> _alignments;
  late final List<List<TextEditingController>> _rows;
  String? _error;

  @override
  void initState() {
    super.initState();
    final b = widget.initialBlock;
    if (b != null && b.tableHeaders.length >= 2) {
      _headers = [
        for (final h in b.tableHeaders) TextEditingController(text: h),
      ];
      _alignments = [
        for (var i = 0; i < b.tableHeaders.length; i++)
          i < b.tableAlignments.length
              ? b.tableAlignments[i]
              : TableAlignment.left,
      ];
      _rows = [
        for (final r in b.tableRows)
          [
            for (var c = 0; c < b.tableHeaders.length; c++)
              TextEditingController(text: c < r.length ? r[c] : ''),
          ],
      ];
      if (_rows.isEmpty) {
        _rows.add(
          List.generate(_headers.length, (_) => TextEditingController()),
        );
      }
    } else {
      final cols = widget.initialColumns.clamp(2, _maxCols);
      final rows = widget.initialRows.clamp(1, _maxRows);
      if (cols == 2 && rows == 2) {
        _headers = [
          TextEditingController(text: '项目'),
          TextEditingController(text: '说明'),
        ];
        _alignments = [TableAlignment.left, TableAlignment.left];
        _rows = [
          [
            TextEditingController(text: '概念 A'),
            TextEditingController(text: '要点 1'),
          ],
          [
            TextEditingController(text: '概念 B'),
            TextEditingController(text: '要点 2'),
          ],
        ];
      } else {
        _headers = List.generate(cols, (_) => TextEditingController());
        _alignments = List.filled(cols, TableAlignment.left, growable: true);
        _rows = List.generate(
          rows,
          (_) => List.generate(cols, (_) => TextEditingController()),
        );
      }
    }
  }

  @override
  void dispose() {
    _hScroll.dispose();
    for (final h in _headers) {
      h.dispose();
    }
    for (final r in _rows) {
      for (final c in r) {
        c.dispose();
      }
    }
    super.dispose();
  }

  void _addColumn() {
    if (_headers.length >= _maxCols) return;
    setState(() {
      _error = null;
      // 新增列留空并由动态 hintText 显示「列 N」，避免删除中间列后出现编号与文本错位。
      _headers.add(TextEditingController());
      _alignments.add(TableAlignment.left);
      for (final row in _rows) {
        row.add(TextEditingController());
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_hScroll.hasClients) return;
      final maxExtent = _hScroll.position.maxScrollExtent;
      if (maxExtent > 0) {
        final dur = _duration(context, 240);
        if (dur == Duration.zero) {
          _hScroll.jumpTo(maxExtent);
        } else {
          _hScroll.animateTo(
            maxExtent,
            duration: dur,
            curve: Curves.easeOutCubic,
          );
        }
      }
    });
  }

  void _removeColumn(int col) {
    if (_headers.length <= 2) return;
    final removedHeader = _headers[col];
    final removedCells = [for (final row in _rows) row[col]];
    setState(() {
      _error = null;
      _headers.removeAt(col);
      _alignments.removeAt(col);
      for (final row in _rows) {
        row.removeAt(col);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      removedHeader.dispose();
      for (final c in removedCells) {
        c.dispose();
      }
    });
  }

  void _addRow() {
    if (_rows.length >= _maxRows) return;
    setState(() {
      _error = null;
      _rows.add(List.generate(_headers.length, (_) => TextEditingController()));
    });
  }

  void _removeRow(int rowIndex) {
    if (_rows.length <= 1) return;
    final removed = _rows[rowIndex];
    setState(() {
      _error = null;
      _rows.removeAt(rowIndex);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in removed) {
        c.dispose();
      }
    });
  }

  void _cycleAlignment(int col) {
    setState(() {
      _alignments[col] = switch (_alignments[col]) {
        TableAlignment.left => TableAlignment.center,
        TableAlignment.center => TableAlignment.right,
        TableAlignment.right => TableAlignment.left,
      };
    });
  }

  IconData _alignIcon(TableAlignment a) => switch (a) {
    TableAlignment.center => Icons.format_align_center_rounded,
    TableAlignment.right => Icons.format_align_right_rounded,
    TableAlignment.left => Icons.format_align_left_rounded,
  };

  void _submit() {
    final hasAnyHeader = _headers.any((h) => h.text.trim().isNotEmpty);
    final hasAnyCell = _rows.any(
      (r) => r.any((cell) => cell.text.trim().isNotEmpty),
    );
    if (!hasAnyHeader && !hasAnyCell) {
      setState(() => _error = '请至少填写一个表头或单元格内容。');
      return;
    }
    Navigator.pop(
      context,
      _ComposerSaved(
        CardBlock.table(
          id: widget.initialBlock?.id,
          headers: [
            for (var i = 0; i < _headers.length; i++)
              _headers[i].text.trim().isEmpty
                  ? '列 ${i + 1}'
                  : _headers[i].text.trim(),
          ],
          alignments: [..._alignments],
          rows: [
            for (final r in _rows) [for (final c in r) c.text.trim()],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final editing = widget.initialBlock != null;
    final showRowDelete = _rows.length > 1;
    return _ComposerSheetFrame(
      title: editing ? '编辑表格' : '制作表格',
      actionLabel: editing ? '保存修改' : '插入表格',
      onDelete: editing
          ? () => Navigator.pop(context, const _ComposerDeleted<CardBlock>())
          : null,
      onSubmit: _submit,
      error: _error,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${_headers.length} 列 × ${_rows.length} 行',
                style: TextStyle(fontSize: 13, color: c.onSurfaceVariant),
              ),
            ),
            TextButton.icon(
              onPressed: _headers.length < _maxCols ? _addColumn : null,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('加一列'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            final colCount = _headers.length;
            final delSlot = showRowDelete ? 34.0 : 0.0;
            final gaps = colCount * 8.0;
            final fitWidth = (constraints.maxWidth - delSlot - gaps) / colCount;
            // 2 列尽量一屏铺满；3 列及以上保持舒适可编辑宽度并展示横向滚动条。
            final colWidth = math.max(106.0, fitWidth);
            final totalWidth = colCount * (colWidth + 8) + delSlot;
            final needsScroll = totalWidth > constraints.maxWidth + 1;
            return Scrollbar(
              controller: _hScroll,
              thumbVisibility: needsScroll,
              notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
              child: SingleChildScrollView(
                controller: _hScroll,
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.only(bottom: needsScroll ? 8 : 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        for (var col = 0; col < colCount; col++)
                          Container(
                            key: ObjectKey(_headers[col]),
                            width: colWidth,
                            margin: const EdgeInsets.only(right: 8, bottom: 8),
                            padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                            decoration: ShapeDecoration(
                              color: c.primaryContainer.withValues(alpha: .38),
                              shape: RoundedSuperellipseBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '列 ${col + 1}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: c.onPrimaryContainer,
                                        ),
                                      ),
                                    ),
                                    InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: () => _cycleAlignment(col),
                                      child: Padding(
                                        padding: const EdgeInsets.all(4),
                                        child: Icon(
                                          _alignIcon(_alignments[col]),
                                          size: 15,
                                          color: c.onPrimaryContainer,
                                        ),
                                      ),
                                    ),
                                    if (colCount > 2)
                                      InkWell(
                                        borderRadius: BorderRadius.circular(8),
                                        onTap: () => _removeColumn(col),
                                        child: Padding(
                                          padding: const EdgeInsets.all(4),
                                          child: Icon(
                                            Icons.close_rounded,
                                            size: 15,
                                            color: c.onPrimaryContainer,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                AppFormField(
                                  inlineLabel: true,
                                  borderRadius: 12,
                                  showClearButton: false,
                                  TextField(
                                    controller: _headers[col],
                                    contextMenuBuilder:
                                        glassTextContextMenuBuilder,
                                    onChanged: (_) {
                                      if (_error != null) {
                                        setState(() => _error = null);
                                      }
                                    },
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      hintText: '列 ${col + 1}',
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 8,
                                          ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (showRowDelete) const SizedBox(width: 34),
                      ],
                    ),
                    for (var r = 0; r < _rows.length; r++)
                      Padding(
                        key: ObjectKey(_rows[r]),
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            for (var col = 0; col < colCount; col++)
                              Container(
                                key: ObjectKey(_rows[r][col]),
                                width: colWidth,
                                margin: const EdgeInsets.only(right: 8),
                                child: AppFormField(
                                  inlineLabel: true,
                                  borderRadius: 12,
                                  showClearButton: false,
                                  TextField(
                                    controller: _rows[r][col],
                                    contextMenuBuilder:
                                        glassTextContextMenuBuilder,
                                    onChanged: (_) {
                                      if (_error != null) {
                                        setState(() => _error = null);
                                      }
                                    },
                                    style: const TextStyle(fontSize: 13.5),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      hintText: '行${r + 1}',
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 9,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                            if (showRowDelete)
                              SizedBox(
                                width: 34,
                                child: IconButton(
                                  tooltip: '删除第 ${r + 1} 行',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 34,
                                    height: 34,
                                  ),
                                  onPressed: () => _removeRow(r),
                                  icon: const Icon(
                                    Icons.remove_circle_outline_rounded,
                                    size: 19,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 4),
        OutlinedButton.icon(
          onPressed: _rows.length < _maxRows ? _addRow : null,
          icon: const Icon(Icons.add_rounded),
          label: const Text('添加一行'),
        ),
      ],
    );
  }
}

/// 图形化公式编辑器：极简实时 LaTeX 预览 + 常用数学符号快捷按钮。
class _FormulaComposer extends StatefulWidget {
  const _FormulaComposer({
    required this.store,
    this.initialTex = '',
    this.initialInline = false,
    this.initialSymbolTab = '常用',
    this.onTabChanged,
    this.allowModeSwitch = true,
    this.editing = false,
  });

  final AppStore store;
  final String initialTex;
  final bool initialInline;
  final String initialSymbolTab;
  final ValueChanged<String>? onTabChanged;
  final bool allowModeSwitch;
  final bool editing;

  @override
  State<_FormulaComposer> createState() => _FormulaComposerState();
}

class _FormulaComposerState extends State<_FormulaComposer> {
  static const _symbolGroups =
      <String, List<({String label, String insert, int back})>>{
        '常用': [
          (label: '分式', insert: r'\frac{}{}', back: 3),
          (label: '根号', insert: r'\sqrt{}', back: 1),
          (label: '上标', insert: '^{}', back: 1),
          (label: '下标', insert: '_{}', back: 1),
          (label: '±', insert: r'\pm ', back: 0),
          (label: '×', insert: r'\times ', back: 0),
          (label: '÷', insert: r'\div ', back: 0),
          (label: '≠', insert: r'\neq ', back: 0),
          (label: '≤', insert: r'\le ', back: 0),
          (label: '≥', insert: r'\ge ', back: 0),
          (label: '≈', insert: r'\approx ', back: 0),
        ],
        '微积分': [
          (label: '求和', insert: r'\sum_{i=1}^{n}', back: 0),
          (label: '积分', insert: r'\int_{a}^{b}', back: 0),
          (label: '极限', insert: r'\lim_{x \to 0}', back: 0),
          (label: '偏导', insert: r'\frac{\partial }{\partial x}', back: 13),
          (label: '∞', insert: r'\infty ', back: 0),
          (label: '→', insert: r'\to ', back: 0),
          (label: '⇒', insert: r'\Rightarrow ', back: 0),
          (label: '⇔', insert: r'\Leftrightarrow ', back: 0),
          (label: '∈', insert: r'\in ', back: 0),
        ],
        '希腊字母': [
          (label: 'α', insert: r'\alpha ', back: 0),
          (label: 'β', insert: r'\beta ', back: 0),
          (label: 'γ', insert: r'\gamma ', back: 0),
          (label: 'Δ', insert: r'\Delta ', back: 0),
          (label: 'θ', insert: r'\theta ', back: 0),
          (label: 'λ', insert: r'\lambda ', back: 0),
          (label: 'π', insert: r'\pi ', back: 0),
          (label: 'σ', insert: r'\sigma ', back: 0),
          (label: 'ω', insert: r'\omega ', back: 0),
        ],
      };

  late final TextEditingController _tex = TextEditingController(
    text: widget.initialTex,
  );
  late bool _inline = widget.initialInline;
  late String _tab = _symbolGroups.containsKey(widget.initialSymbolTab)
      ? widget.initialSymbolTab
      : '常用';
  String? _error;

  @override
  void dispose() {
    _tex.dispose();
    super.dispose();
  }

  void _insertSymbol(String snippet, int back) {
    final s = _tex.selection;
    final start = s.isValid ? s.start : _tex.text.length;
    final end = s.isValid ? s.end : start;
    final nextText = _tex.text.replaceRange(start, end, snippet);
    final cursor = (start + snippet.length - back).clamp(0, nextText.length);
    setState(() {
      _error = null;
      _tex.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: cursor),
      );
    });
  }

  void _submit() {
    final trimmed = _tex.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _error = '请输入公式内容。');
      return;
    }
    Navigator.pop(
      context,
      _ComposerSaved<({String tex, bool inline})>((
        tex: trimmed,
        inline: _inline,
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final trimmed = _tex.text.trim();
    final symbols = _symbolGroups[_tab]!;
    return _ComposerSheetFrame(
      title: widget.editing ? '编辑公式' : '插入公式',
      actionLabel: widget.editing ? '保存修改' : '插入公式',
      onDelete: widget.editing
          ? () => Navigator.pop(
              context,
              const _ComposerDeleted<({String tex, bool inline})>(),
            )
          : null,
      onSubmit: _submit,
      error: _error,
      children: [
        Container(
          constraints: const BoxConstraints(minHeight: 72),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: ShapeDecoration(
            color:
                Theme.of(context).inputDecorationTheme.fillColor ??
                _settingsCard(c),
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(18),
            ),
          ),
          child: AnimatedSwitcher(
            duration: _duration(context, 180),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: trimmed.isEmpty
                ? Text(
                    '公式预览',
                    key: const ValueKey('formula-empty'),
                    style: TextStyle(
                      fontSize: 13,
                      color: c.onSurfaceVariant.withValues(alpha: .52),
                    ),
                  )
                : KeyedSubtree(
                    key: ValueKey('$_inline:$trimmed'),
                    child: ContentView(
                      source: _inline ? '[E#inline#$trimmed]' : '[E##$trimmed]',
                      store: widget.store,
                      revealed: true,
                      interactive: false,
                      compact: true,
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 12),
        if (widget.allowModeSwitch) ...[
          _GlassSegments<bool>(
            options: const {false: '独立居中', true: '行内公式'},
            value: _inline,
            stretch: true,
            onChanged: (v) => setState(() => _inline = v),
          ),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            for (final group in _symbolGroups.keys) ...[
              if (group != _symbolGroups.keys.first) const SizedBox(width: 6),
              AppChip(
                label: group,
                selected: _tab == group,
                onPressed: () {
                  setState(() => _tab = group);
                  widget.onTabChanged?.call(group);
                },
                fallback: ChoiceChip(
                  label: Text(group),
                  selected: _tab == group,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) {
                    setState(() => _tab = group);
                    widget.onTabChanged?.call(group);
                  },
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final item in symbols)
              AppChip(
                label: item.label,
                onPressed: () => _insertSymbol(item.insert, item.back),
                fallback: ActionChip(
                  label: Text(
                    item.label,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                  backgroundColor: c.surfaceContainerHighest.withValues(
                    alpha: .65,
                  ),
                  side: BorderSide(
                    color: c.outlineVariant.withValues(alpha: .4),
                  ),
                  onPressed: () => _insertSymbol(item.insert, item.back),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        AppFormField(
          TextField(
            controller: _tex,
            minLines: 2,
            maxLines: 5,
            contextMenuBuilder: glassTextContextMenuBuilder,
            onChanged: (_) => setState(() => _error = null),
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 14,
              height: 1.5,
            ),
            decoration: const InputDecoration(
              labelText: '公式表达式（LaTeX）',
              hintText: r'例如：E = mc^2',
            ),
          ),
        ),
      ],
    );
  }
}

/// 图形化代码块编辑器。
class _CodeComposer extends StatefulWidget {
  const _CodeComposer({
    this.initialBlock,
    this.initialCode = '',
    this.initialLanguage = 'dart',
  });

  final CardBlock? initialBlock;
  final String initialCode;
  final String initialLanguage;

  @override
  State<_CodeComposer> createState() => _CodeComposerState();
}

class _CodeComposerState extends State<_CodeComposer> {
  static const _commonLanguages = [
    ('', '纯文本'),
    ('dart', 'Dart'),
    ('python', 'Python'),
    ('javascript', 'JS'),
    ('typescript', 'TS'),
    ('java', 'Java'),
    ('cpp', 'C++'),
    ('sql', 'SQL'),
    ('bash', 'Shell'),
    ('json', 'JSON'),
  ];

  late final TextEditingController _language = TextEditingController(
    text: widget.initialBlock?.codeLanguage ?? widget.initialLanguage,
  );
  late final TextEditingController _code = TextEditingController(
    text: widget.initialBlock?.codeBody ?? widget.initialCode,
  );
  String? _error;

  @override
  void dispose() {
    _language.dispose();
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    if (_code.text.trim().isEmpty) {
      setState(() => _error = '请输入代码内容。');
      return;
    }
    Navigator.pop(
      context,
      _ComposerSaved(
        CardBlock.code(
          id: widget.initialBlock?.id,
          language: _language.text.trim(),
          code: _code.text.trimRight(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentLang = _language.text.trim().toLowerCase();
    final editing = widget.initialBlock != null;
    return _ComposerSheetFrame(
      title: editing ? '编辑代码块' : '插入代码块',
      actionLabel: editing ? '保存修改' : '插入代码块',
      onDelete: editing
          ? () => Navigator.pop(context, const _ComposerDeleted<CardBlock>())
          : null,
      onSubmit: _submit,
      error: _error,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (lang, label) in _commonLanguages) ...[
                if (lang != _commonLanguages.first.$1) const SizedBox(width: 6),
                AppChip(
                  label: label,
                  selected: currentLang == lang,
                  onPressed: () => setState(() => _language.text = lang),
                  fallback: ChoiceChip(
                    label: Text(label),
                    selected: currentLang == lang,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _language.text = lang),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        AppFormField(
          inlineLabel: true,
          TextField(
            controller: _language,
            contextMenuBuilder: glassTextContextMenuBuilder,
            onChanged: (_) => setState(() {}),
            inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
            decoration: const InputDecoration(
              labelText: '编程语言（可选）',
              isDense: true,
            ),
          ),
        ),
        const SizedBox(height: 10),
        AppFormField(
          TextField(
            controller: _code,
            minLines: 4,
            maxLines: 10,
            contextMenuBuilder: glassTextContextMenuBuilder,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 13.5,
              height: 1.5,
            ),
            decoration: const InputDecoration(
              labelText: '代码内容',
              alignLabelWithHint: true,
            ),
          ),
        ),
      ],
    );
  }
}

/// 图形化语音朗读编辑器。
class _SpeakComposer extends StatefulWidget {
  const _SpeakComposer({
    this.initialBlock,
    this.initialText = '',
    this.initialLang = 'auto',
    this.initialRate = 1.0,
  });

  final CardBlock? initialBlock;
  final String initialText;
  final String initialLang;
  final double initialRate;

  @override
  State<_SpeakComposer> createState() => _SpeakComposerState();
}

class _SpeakComposerState extends State<_SpeakComposer> {
  static const _langs = [
    ('auto', '自动'),
    ('en-US', '美式英语'),
    ('en-GB', '英式英语'),
    ('zh-CN', '中文'),
    ('ja-JP', '日语'),
    ('ko-KR', '韩语'),
    ('fr-FR', '法语'),
    ('de-DE', '德语'),
  ];

  late final TextEditingController _text = TextEditingController(
    text: widget.initialBlock?.text ?? widget.initialText,
  );
  late String _lang = widget.initialBlock?.speakLang ?? widget.initialLang;
  late double _rate = widget.initialBlock?.speakRate ?? widget.initialRate;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    if (_text.text.trim().isEmpty) {
      setState(() => _error = '请输入需要朗读的文本。');
      return;
    }
    Navigator.pop(
      context,
      _ComposerSaved(
        CardBlock.speak(
          id: widget.initialBlock?.id,
          text: _text.text.trim(),
          lang: _lang,
          rate: _rate,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final editing = widget.initialBlock != null;
    return _ComposerSheetFrame(
      title: editing ? '编辑朗读' : '插入朗读',
      actionLabel: editing ? '保存修改' : '插入朗读',
      onDelete: editing
          ? () => Navigator.pop(context, const _ComposerDeleted<CardBlock>())
          : null,
      onSubmit: _submit,
      error: _error,
      children: [
        AppFormField(
          TextField(
            controller: _text,
            minLines: 2,
            maxLines: 4,
            contextMenuBuilder: glassTextContextMenuBuilder,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: const InputDecoration(labelText: '朗读文本'),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (code, label) in _langs)
              AppChip(
                label: label,
                selected: _lang == code,
                onPressed: () => setState(() => _lang = code),
                fallback: ChoiceChip(
                  label: Text(label),
                  selected: _lang == code,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _lang = code),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        _AppearanceCard(
          radius: 18,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '语速',
                        style: TextStyle(fontSize: 15, color: c.onSurface),
                      ),
                    ),
                    Text(
                      '${_rate.toStringAsFixed(1)}×',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: c.primary,
                      ),
                    ),
                  ],
                ),
                AppSlider(
                  value: _rate.clamp(0.5, 1.5),
                  min: 0.5,
                  max: 1.5,
                  divisions: 10,
                  label: '${_rate.toStringAsFixed(1)}×',
                  onChanged: (v) => setState(
                    () => _rate = double.parse(v.toStringAsFixed(1)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 图形化挖空插入弹窗（无选区时弹出）。
class _ClozeComposer extends StatefulWidget {
  const _ClozeComposer({required this.initialGroup});

  final int initialGroup;

  @override
  State<_ClozeComposer> createState() => _ClozeComposerState();
}

class _ClozeComposerState extends State<_ClozeComposer> {
  final TextEditingController _answer = TextEditingController();
  final TextEditingController _hint = TextEditingController();
  late int _group = widget.initialGroup.clamp(1, 99);
  String? _error;

  @override
  void dispose() {
    _answer.dispose();
    _hint.dispose();
    super.dispose();
  }

  void _submit() {
    final ans = _answer.text.trim();
    if (ans.isEmpty) {
      setState(() => _error = '请输入挖空答案。');
      return;
    }
    final hint = _hint.text
        .trim()
        .replaceAll(',', '，')
        .replaceAll('#', '＃')
        .replaceAll('\n', ' ');
    final params = hint.isEmpty ? '$_group' : '$_group,hint/$hint';
    Navigator.pop(context, '[F#$params#${escapeCardSyntax(ans)}]');
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _ComposerSheetFrame(
      title: '插入挖空',
      actionLabel: '插入挖空',
      onSubmit: _submit,
      error: _error,
      children: [
        AppFormField(
          inlineLabel: true,
          TextField(
            controller: _answer,
            autofocus: true,
            contextMenuBuilder: glassTextContextMenuBuilder,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
            decoration: const InputDecoration(labelText: '挖空答案'),
          ),
        ),
        const SizedBox(height: 12),
        AppFormField(
          inlineLabel: true,
          TextField(
            controller: _hint,
            contextMenuBuilder: glassTextContextMenuBuilder,
            inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
            decoration: const InputDecoration(labelText: '提示词（可选）'),
          ),
        ),
        const SizedBox(height: 12),
        _AppearanceCard(
          radius: 18,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '挖空组号',
                    style: TextStyle(fontSize: 15, color: colors.onSurface),
                  ),
                ),
                IconButton(
                  tooltip: '减小分组号',
                  color: colors.onSurfaceVariant,
                  onPressed: _group > 1 ? () => setState(() => _group--) : null,
                  icon: const Icon(Icons.remove_circle_outline_rounded),
                ),
                SizedBox(
                  width: 28,
                  child: Text(
                    '$_group',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '增大分组号',
                  color: colors.onSurfaceVariant,
                  onPressed: _group < 99
                      ? () => setState(() => _group++)
                      : null,
                  icon: const Icon(Icons.add_circle_outline_rounded),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
