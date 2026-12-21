part of 'app.dart';

class _BatchEditPage extends StatefulWidget {
  const _BatchEditPage({required this.store, required this.deck});
  final AppStore store;
  final DeckData deck;
  @override
  State<_BatchEditPage> createState() => _BatchEditPageState();
}

class _BatchEditPageState extends State<_BatchEditPage> {
  final _input = TextEditingController();
  CardUpdatePreview? _preview;
  final _excluded = <String>{};
  bool _busy = false;
  int _shown = 20, _appliedCount = 0;
  String _method = 'paste', _previewSource = '粘贴的表格';
  late Future<CardUpdateUndo?> _undo = widget.store.cardUpdateUndo(
    widget.deck.id,
  );

  void _refreshUndo() => _undo = widget.store.cardUpdateUndo(widget.deck.id);
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _previewTable(
    ImportTable table, {
    String source = '粘贴的表格',
  }) async {
    final updates = readCardUpdates(table);
    if (updates.isEmpty) throw const FormatException('表格中没有待更新的内容');
    final preview = await widget.store.previewCardUpdates(
      widget.deck.id,
      updates,
    );
    if (mounted) {
      setState(() {
        _preview = preview;
        _previewSource = source;
        _excluded.clear();
        _shown = 20;
      });
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await operation();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _perform(Future<void> Function() operation) async {
    var succeeded = false;
    await _action(
      context,
      () => _run(() async {
        await operation();
        succeeded = true;
      }),
    );
    return succeeded;
  }

  Future<void> _chooseFile() => _action(
    context,
    () => _run(() async {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv', 'tsv', 'xlsx'],
        withData: true,
      );
      final file = result?.files.firstOrNull;
      if (file?.bytes != null) {
        await _previewTable(
          readTableFile(file!.name, file.bytes!),
          source: file.name,
        );
      }
    }),
  );

  Future<bool> _apply(List<CardUpdateChange> changes) async {
    setState(() => _busy = true);
    var succeeded = false;
    await _action(context, () async {
      _appliedCount = await widget.store.applyCardUpdates(
        widget.deck.id,
        changes.map((c) => c.update).toList(),
      );
      succeeded = true;
    });
    return succeeded;
  }

  void _applied(bool succeeded) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (succeeded) {
        _preview = null;
        _refreshUndo();
      }
    });
    if (succeeded) _toast(context, '已更新 $_appliedCount 张卡片，学习记录已保留，可撤销本次更新');
  }

  Future<void> _undoUpdate(CardUpdateUndo undo) => _action(
    context,
    () => _run(() async {
      if (!await _confirm(
        context,
        '撤销上次批量更新？',
        '恢复这 ${undo.count} 张卡片更新前的内容、章节和标签，学习记录与复习日期保持当前状态。之后又修改过的卡片会跳过。',
      )) {
        return;
      }
      final result = await widget.store.undoCardUpdates(widget.deck.id);
      if (mounted) {
        setState(() {
          _preview = null;
          _refreshUndo();
        });
        _toast(
          context,
          '已恢复 ${result.restored} 张${result.skipped > 0 ? '，${result.skipped} 张之后被修改过，已跳过' : ''}',
        );
      }
    }),
  );

  Widget _row({
    required IconData icon,
    required String title,
    required String subtitle,
    required Widget action,
    VoidCallback? onTap,
  }) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    leading: Icon(icon, size: 22),
    title: Text(title),
    subtitle: Text(subtitle, style: const TextStyle(fontSize: 12, height: 1.5)),
    trailing: action,
    onTap: onTap,
  );

  Widget _stage(Widget child) => AnimatedSize(
    duration: _duration(context, 260),
    alignment: Alignment.topCenter,
    curve: Curves.easeOutCubic,
    clipBehavior: Clip.none,
    child: AnimatedSwitcher(
      duration: _duration(context, 180),
      child: child,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        clipBehavior: Clip.none,
        children: [
          for (final child in previous)
            ExcludeSemantics(child: IgnorePointer(child: child)),
          ?current,
        ],
      ),
    ),
  );

  Widget _diffTag(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  Widget _change(CardUpdateChange change) {
    final meta = <String>[
      if (change.before.chapter != change.after.chapter)
        '章节：${change.before.chapter.isEmpty ? '无' : change.before.chapter} → ${change.after.chapter.isEmpty ? '无' : change.after.chapter}',
      if (!listEquals(change.before.tags, change.after.tags))
        '标签：${change.before.tags.isEmpty ? '无' : change.before.tags.join('、')} → ${change.after.tags.isEmpty ? '无' : change.after.tags.join('、')}',
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: _AppearanceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppCheckboxListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              title: Text(
                _short(change.after.source, 45),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: meta.isEmpty
                  ? null
                  : Text(
                      meta.join('\n'),
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
              value: !_excluded.contains(change.before.id),
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                      v!
                          ? _excluded.remove(change.before.id)
                          : _excluded.add(change.before.id);
                    }),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _diffTag(context, '修改前'),
                  ContentView(
                    source: change.before.source,
                    store: widget.store,
                  ),
                  const SizedBox(height: 14),
                  _diffTag(context, '修改后'),
                  ContentView(source: change.after.source, store: widget.store),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final selected =
        preview?.changes
            .where((c) => !_excluded.contains(c.before.id))
            .toList() ??
        <CardUpdateChange>[];
    return _SettingsDetail(
      title: '用表格修订卡片',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AppearanceHeader(widget.deck.name, Icons.edit_note_rounded),
          _settingsFootnote(context, '集中修订卡片内容、章节与标签，保留学习进度。'),
          const SizedBox(height: 16),
          FutureBuilder<CardUpdateUndo?>(
            future: _undo,
            builder: (_, snapshot) => _stage(
              snapshot.data == null
                  ? const SizedBox.shrink(key: ValueKey('no-undo'))
                  : Padding(
                      key: const ValueKey('undo'),
                      padding: const EdgeInsets.only(bottom: 20),
                      child: _AppearanceCard(
                        child: _row(
                          icon: Icons.history_rounded,
                          title: '撤销上次批量更新',
                          onTap: _busy
                              ? null
                              : () => _undoUpdate(snapshot.data!),
                          subtitle:
                              '${dayKey(snapshot.data!.at)} · ${snapshot.data!.count} 张卡片',
                          action: _GlassChoice(
                            label: '撤销',
                            icon: Icons.undo_rounded,
                            onPressed: _busy
                                ? null
                                : () => _undoUpdate(snapshot.data!),
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          const _AppearanceHeader('准备更新表', Icons.table_view_outlined),
          _AppearanceCard(
            child: Column(
              children: [
                _row(
                  icon: Icons.file_upload_outlined,
                  title: '导出更新表',
                  subtitle: 'CSV 文件，可在 Excel 中编辑',
                  action: _GlassChoice(
                    label: '导出',
                    onPressed: _busy
                        ? null
                        : () => _action(
                            context,
                            () => _run(() async {
                              final cards = await widget.store.cardsForUpdate(
                                widget.deck.id,
                              );
                              await _saveBytes(
                                '${widget.deck.name}-更新表.csv',
                                exportCardUpdates(cards),
                              );
                            }),
                          ),
                  ),
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _row(
                  icon: Icons.copy_all_outlined,
                  title: '复制表格',
                  subtitle: '直接粘贴到 Excel 修改',
                  action: _GlassProgressButton(
                    label: '复制',
                    progressId: 'copy-updates',
                    successLabel: '已复制表格',
                    enabled: !_busy,
                    onPressed: () => _perform(() async {
                      final cards = await widget.store.cardsForUpdate(
                        widget.deck.id,
                      );
                      await Clipboard.setData(
                        ClipboardData(
                          text: cardUpdatesTable(cards, delimiter: '\t'),
                        ),
                      );
                    }),
                    onComplete: (success) {
                      if (success && mounted) {
                        _toast(context, '已复制，可粘贴到 Excel 修改，再粘贴回来预览');
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          const _AppearanceHeader('载入修订内容', Icons.input_rounded),
          _GlassSegments<String>(
            options: const {'paste': '粘贴表格', 'file': '选择文件'},
            value: _method,
            onChanged: (value) {
              if (!_busy) {
                FocusManager.instance.primaryFocus?.unfocus();
                setState(() => _method = value);
              }
            },
            stretch: true,
          ),
          const SizedBox(height: 14),
          _stage(
            _method == 'paste'
                ? Column(
                    key: const ValueKey('paste'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _GlassSurface(
                        child: TextField(
                          controller: _input,
                          minLines: 3,
                          maxLines: 6,
                          enabled: !_busy,
                          contextMenuBuilder: glassTextContextMenuBuilder,
                          decoration: const InputDecoration(
                            labelText: '粘贴更新表',
                            hintText: '粘贴从 Excel 复制的内容或带表头的 CSV',
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: EdgeInsets.all(16),
                          ),
                          onChanged: (_) {
                            if (_preview != null) {
                              setState(() => _preview = null);
                            }
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: _GlassProgressButton(
                          label: '预览粘贴的更新',
                          progressId: 'preview-updates',
                          successLabel: '已生成更新预览',
                          enabled: !_busy,
                          onPressed: () => _perform(
                            () => _previewTable(
                              ImportTable(parseDelimited(_input.text)),
                            ),
                          ),
                          onComplete: (_) {},
                        ),
                      ),
                    ],
                  )
                : _AppearanceCard(
                    child: _row(
                      icon: Icons.upload_file_outlined,
                      title: '载入更新表',
                      subtitle: '支持 CSV、TSV 与 XLSX',
                      action: _GlassChoice(
                        label: '选择',
                        icon: Icons.folder_open_outlined,
                        onPressed: _busy ? null : _chooseFile,
                      ),
                    ),
                  ),
          ),
          _settingsFootnote(context, '保留卡片ID列，用它匹配原卡；卡片内容沿用原有语法。'),
          const SizedBox(height: 20),
          _stage(
            preview == null
                ? const SizedBox.shrink(key: ValueKey('no-preview'))
                : Column(
                    key: const ValueKey('preview'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _AppearanceHeader(
                        '预览并应用',
                        Icons.fact_check_outlined,
                      ),
                      _AppearanceCard(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _previewSource,
                                style: const TextStyle(fontSize: 12),
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _Pill('可更新 ${preview.changes.length} 张'),
                                  _Pill('未变 ${preview.unchanged} 张'),
                                  _Pill('未匹配 ${preview.unmatched.length} 张'),
                                ],
                              ),
                              if (preview.unmatched.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: Text(
                                    '未匹配的 ID 将跳过：${preview.unmatched.take(10).join('、')}${preview.unmatched.length > 10 ? '…' : ''}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      height: 1.6,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              if (preview.changes.length > 1)
                                Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '已选择 ${selected.length} / ${preview.changes.length} 张',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: _busy
                                            ? null
                                            : () => setState(() {
                                                if (_excluded.isEmpty) {
                                                  _excluded.addAll(
                                                    preview.changes.map(
                                                      (c) => c.before.id,
                                                    ),
                                                  );
                                                } else {
                                                  _excluded.clear();
                                                }
                                              }),
                                        child: Text(
                                          _excluded.isEmpty ? '取消全选' : '全选',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (final change in preview.changes.take(_shown))
                        _change(change),
                      if (preview.changes.length > _shown)
                        Align(
                          alignment: AlignmentDirectional.center,
                          child: _GlassChoice(
                            label:
                                '继续查看（还有 ${preview.changes.length - _shown} 张）',
                            onPressed: _busy
                                ? null
                                : () => setState(() => _shown += 20),
                          ),
                        ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: _GlassProgressButton(
                          label: '应用 ${selected.length} 张更新',
                          progressId: 'apply-updates',
                          successLabel: '更新已保存',
                          enabled: !_busy && selected.isNotEmpty,
                          onPressed: () => _apply(selected),
                          onComplete: _applied,
                        ),
                      ),
                      const SizedBox(height: 22),
                    ],
                  ),
          ),
          _AppearanceCard(
            child: AppDisclosureTile(
              key: const PageStorageKey('batch-edit-rules'),
              tilePadding: const EdgeInsets.symmetric(horizontal: 16),
              title: const Text('更新规则'),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '只更新当前牌组中 ID 匹配的卡片，保留评分历史、复习日期、算法状态、收藏与计划状态。\n\n共享在其他牌组的同一张卡会显示更新后的内容。缺少章节或标签列时保留原值，空单元格会清空对应字段。标签用分号分隔，或保留导出的数组格式。\n\n新资料请从牌组的导入入口制卡。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.7,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
