part of 'app.dart';

List<String> _cardTagsFromText(String text) =>
    mergeCardTemplateTags(text.split(RegExp('[,，]')), const []);

Future<bool?> _chooseCardTemplateInsertion(BuildContext context) async {
  Future<bool?>? closed;
  final append = await showGlassDialog<bool>(
    context: context,
    builder: (dialogContext) {
      closed = ModalRoute.of<bool>(dialogContext)?.completed;
      final colors = Theme.of(dialogContext).colorScheme;
      final glass = LiquidGlassScope.of(dialogContext);
      final primaryStyle = FilledButton.styleFrom(
        shape: const StadiumBorder(),
        minimumSize: const Size(0, 48),
      ).merge(glass ? ElasticPress.buttonStyle : null);
      final secondaryStyle = FilledButton.styleFrom(
        shape: const StadiumBorder(),
        minimumSize: const Size(0, 48),
        backgroundColor: glass
            ? glassFillOf(colors)
            : colors.secondaryContainer,
        foregroundColor: glass ? colors.onSurface : colors.onSecondaryContainer,
      ).merge(glass ? ElasticPress.buttonStyle : null);
      return GlassAlertDialog(
        title: const Text('套用卡片模板'),
        scrollable: true,
        content: const Text('当前卡片已有正文，请选择套用方式。'),
        actions: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(
                style: primaryStyle,
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('追加到末尾', textAlign: TextAlign.center),
              ),
              const SizedBox(height: 8),
              FilledButton.tonal(
                style: secondaryStyle,
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('替换当前内容', textAlign: TextAlign.center),
              ),
              const SizedBox(height: 8),
              _dialogCloseAction(dialogContext),
            ],
          ),
        ],
      );
    },
  );
  await closed;
  return append;
}

typedef _TemplateCardSnapshot = ({String source, List<String> tags});

Future<CardTemplate?> _showCardTemplateLibrary(
  BuildContext context,
  AppStore store, {
  _TemplateCardSnapshot Function()? onReadCard,
}) async {
  Future<CardTemplate?>? closed;
  final template = await showGlassSheet<CardTemplate>(
    context: context,
    builder: (sheetContext) {
      closed = ModalRoute.of<CardTemplate>(sheetContext)?.completed;
      return _CardTemplateLibrary(store: store, onReadCard: onReadCard);
    },
  );
  await closed;
  return template;
}

enum _CardTemplateAction { edit, copy, delete }

class _CardTemplateLibrary extends StatefulWidget {
  const _CardTemplateLibrary({required this.store, this.onReadCard});

  final AppStore store;
  final _TemplateCardSnapshot Function()? onReadCard;

  @override
  State<_CardTemplateLibrary> createState() => _CardTemplateLibraryState();
}

class _CardTemplateLibraryState extends State<_CardTemplateLibrary> {
  late Future<List<CardTemplate>> _templates = widget.store.allCardTemplates();
  final _search = TextEditingController();
  final _scroll = ScrollController();
  String _query = '';
  bool _emptyCard = false;

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _reload({bool showSaved = false}) {
    if (!mounted) return;
    if (showSaved) {
      _search.clear();
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    setState(() {
      if (showSaved) _query = '';
      _templates = widget.store.allCardTemplates();
    });
  }

  Future<void> _saveCurrent() async {
    final card = widget.onReadCard!();
    if (card.source.trim().isEmpty) {
      setState(() => _emptyCard = true);
      return;
    }
    await _openForm(
      title: '存为模板',
      initial: CardTemplate(
        id: '',
        name: '',
        content: card.source,
        suggestedTags: card.tags,
      ),
      editDetails: false,
    );
  }

  Future<void> _openForm({
    required String title,
    required CardTemplate initial,
    String? id,
    bool editDetails = true,
  }) async {
    final saved = await showGlassDialog<bool>(
      context: context,
      builder: (_) => _CardTemplateForm(
        store: widget.store,
        title: title,
        initial: initial,
        id: id,
        editDetails: editDetails,
      ),
    );
    if (saved == true) _reload(showSaved: true);
  }

  Future<void> _delete(CardTemplate template) async {
    final confirmed = await showGlassDialog<bool>(
      context: context,
      builder: (dialogContext) => GlassAlertDialog(
        title: const Text('删除模板'),
        scrollable: true,
        content: Text('确定删除「${template.name}」？'),
        actions: [
          _dialogActions(
            dialogContext,
            confirmLabel: '删除',
            destructive: true,
            onCancel: () => Navigator.pop(dialogContext),
            onConfirm: () => Navigator.pop(dialogContext, true),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _action(context, () async {
      await widget.store.deleteCustomCardTemplate(template.id);
      _reload();
    });
  }

  Widget _templateTile(CardTemplate template) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.all(Radius.circular(16)),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: colors.surfaceContainerHighest.withValues(alpha: .42),
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          key: ValueKey(template.id),
          contentPadding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
          horizontalTitleGap: 8,
          shape: shape,
          title: Text(
            template.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  if (template.category != '自定义' || template.builtin)
                    DecoratedBox(
                      decoration: ShapeDecoration(
                        color: colors.primaryContainer.withValues(alpha: .65),
                        shape: const StadiumBorder(),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Text(
                          template.category,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: colors.onPrimaryContainer,
                          ),
                        ),
                      ),
                    ),
                  _Pill(template.builtin ? '内置' : '自定义'),
                ],
              ),
              if (template.description.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  template.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
          onTap: () => Navigator.pop(context, template),
          trailing: _ActionMenu<_CardTemplateAction>(
            tooltip: '模板操作：${template.name}',
            options: template.builtin
                ? const {_CardTemplateAction.copy: '复制为自定义'}
                : const {
                    _CardTemplateAction.edit: '编辑模板',
                    _CardTemplateAction.delete: '删除模板',
                  },
            icons: const {
              _CardTemplateAction.copy: Icons.content_copy_rounded,
              _CardTemplateAction.edit: Icons.edit_outlined,
              _CardTemplateAction.delete: Icons.delete_outline_rounded,
            },
            destructive: const {_CardTemplateAction.delete},
            onSelected: (action) => switch (action) {
              _CardTemplateAction.edit => _openForm(
                title: '编辑模板',
                initial: template,
                id: template.id,
              ),
              _CardTemplateAction.copy => _openForm(
                title: '复制为自定义',
                initial: template.copyWith(name: '${template.name}副本'),
              ),
              _CardTemplateAction.delete => _delete(template),
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<CardTemplate>>(
    future: _templates,
    builder: (context, snapshot) {
      final matches = [
        for (final item in snapshot.data ?? const <CardTemplate>[])
          if ([
            item.name,
            item.category,
            item.description,
          ].any((field) => field.toLowerCase().contains(_query)))
            item,
      ];
      final custom = matches.where((item) => !item.builtin);
      final builtin = matches.where((item) => item.builtin);
      final colors = Theme.of(context).colorScheme;
      final glass = LiquidGlassScope.of(context);
      return ListView(
        controller: _scroll,
        shrinkWrap: true,
        primary: false,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '卡片模板库',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const SizedBox(width: 8),
              _GlassToolbar(
                children: [
                  IconButton(
                    tooltip: '关闭模板库',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ],
          ),
          if (widget.onReadCard != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonalIcon(
                  onPressed: _saveCurrent,
                  style: FilledButton.styleFrom(
                    shape: const StadiumBorder(),
                    minimumSize: const Size(0, 48),
                    backgroundColor: glass ? glassFillOf(colors) : null,
                    foregroundColor: glass ? colors.onSurface : null,
                  ).merge(glass ? ElasticPress.buttonStyle : null),
                  icon: const Icon(Icons.bookmark_add_outlined, size: 20),
                  label: const Text('当前存为模板'),
                ),
              ),
            ),
          if (_emptyCard)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('写下一点正文后，就可以存为模板。'),
            ),
          const SizedBox(height: 12),
          AppFormField(
            inlineLabel: true,
            height: 44,
            TextField(
              controller: _search,
              contextMenuBuilder: glassTextContextMenuBuilder,
              decoration: const InputDecoration(
                hintText: '搜索模板',
                prefixIcon: Icon(Icons.search_rounded),
                isDense: true,
              ),
              onChanged: (value) => setState(() {
                _query = value.trim().toLowerCase();
              }),
            ),
          ),
          if (!snapshot.hasData)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(snapshot.hasError ? '无法读取模板' : '正在读取模板…'),
            )
          else if (_query.isNotEmpty && matches.isEmpty)
            const Padding(padding: EdgeInsets.all(12), child: Text('没有匹配的模板'))
          else ...[
            if (_query.isEmpty || custom.isNotEmpty) ...[
              const _AppearanceHeader(
                '我的模板',
                Icons.bookmarks_outlined,
                top: 16,
              ),
              if (custom.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text('还没有自定义模板'),
                ),
              for (final template in custom) _templateTile(template),
            ],
            if (builtin.isNotEmpty) ...[
              const _AppearanceHeader(
                '内置精选',
                Icons.auto_awesome_outlined,
                top: 16,
              ),
              for (final template in builtin) _templateTile(template),
            ],
          ],
        ],
      );
    },
  );
}

class _CardTemplateForm extends StatefulWidget {
  const _CardTemplateForm({
    required this.store,
    required this.title,
    required this.initial,
    required this.id,
    required this.editDetails,
  });

  final AppStore store;
  final String title;
  final CardTemplate initial;
  final String? id;
  final bool editDetails;

  @override
  State<_CardTemplateForm> createState() => _CardTemplateFormState();
}

class _CardTemplateFormState extends State<_CardTemplateForm> {
  final _form = GlobalKey<FormState>();
  late CardTemplate _template = widget.initial;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    final form = _form.currentState!;
    if (_saving || !form.validate()) return;
    form.save();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.saveCustomCardTemplate(
        id: widget.id,
        name: _template.name,
        description: _template.description,
        category: _template.category,
        content: _template.content,
        suggestedTags: _template.suggestedTags,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error, stack) {
      DiagnosticLog.instance.error('保存卡片模板', error, stack);
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '模板未保存，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: GlassAlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                initialValue: widget.initial.name,
                contextMenuBuilder: glassTextContextMenuBuilder,
                decoration: const InputDecoration(labelText: '模板名称'),
                validator: (value) =>
                    (value ?? '').trim().isEmpty ? '请输入模板名称' : null,
                onSaved: (value) => _template = _template.copyWith(name: value),
              ),
              const SizedBox(height: 8),
              TextFormField(
                initialValue: widget.initial.description,
                contextMenuBuilder: glassTextContextMenuBuilder,
                decoration: const InputDecoration(labelText: '简介'),
                maxLines: 2,
                onSaved: (value) =>
                    _template = _template.copyWith(description: value),
              ),
              if (widget.editDetails) ...[
                const SizedBox(height: 8),
                TextFormField(
                  initialValue: widget.initial.category,
                  contextMenuBuilder: glassTextContextMenuBuilder,
                  decoration: const InputDecoration(labelText: '分类'),
                  onSaved: (value) =>
                      _template = _template.copyWith(category: value),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  initialValue: widget.initial.content,
                  contextMenuBuilder: glassTextContextMenuBuilder,
                  decoration: const InputDecoration(labelText: '模板正文'),
                  minLines: 3,
                  maxLines: 6,
                  validator: (value) =>
                      (value ?? '').trim().isEmpty ? '请输入模板正文' : null,
                  onSaved: (value) =>
                      _template = _template.copyWith(content: value),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  initialValue: widget.initial.suggestedTags.join(', '),
                  contextMenuBuilder: glassTextContextMenuBuilder,
                  decoration: const InputDecoration(
                    labelText: '建议标签',
                    hintText: '用逗号分隔',
                  ),
                  onSaved: (value) => _template = _template.copyWith(
                    suggestedTags: _cardTagsFromText(value ?? ''),
                  ),
                ),
              ],
              if (_error case final error?) ...[
                const SizedBox(height: 8),
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        _dialogActions(
          context,
          confirmLabel: _saving ? '正在保存…' : '保存模板',
          onCancel: _saving ? null : () => Navigator.pop(context),
          onConfirm: _saving ? null : _save,
        ),
      ],
    ),
  );
}
