part of 'app.dart';

/// 搜索结果关键词全量高亮辅助，供全局搜卡与牌组内搜卡复用。
List<TextSpan> _highlightSearchSpans(
  String text,
  String query,
  TextStyle base,
  ColorScheme c,
) {
  if (query.isEmpty || text.isEmpty) {
    return [TextSpan(text: text, style: base)];
  }
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) {
    return [TextSpan(text: text, style: base)];
  }
  final lower = text.toLowerCase();
  final mark = base.merge(
    TextStyle(
      backgroundColor: c.primaryContainer,
      color: c.onPrimaryContainer,
      fontWeight: FontWeight.w600,
    ),
  );
  final spans = <TextSpan>[];
  var cursor = 0;
  while (cursor < text.length) {
    final at = lower.indexOf(needle, cursor);
    if (at < 0) {
      spans.add(TextSpan(text: text.substring(cursor), style: base));
      break;
    }
    if (at > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, at), style: base));
    }
    final end = at + needle.length;
    spans.add(TextSpan(text: text.substring(at, end), style: mark));
    cursor = end;
  }
  return spans;
}

// 复用现有搜索转场与输入控制器，历史复填时保留焦点和动画状态。
class _RecentSearchToolbar extends _LibraryToolbar {
  const _RecentSearchToolbar({
    required super.actions,
    required super.onChanged,
    required this.searchRequested,
    required this.onOpenChanged,
    required this.onSubmit,
    required this.restoredQuery,
  });

  final ValueChanged<bool> onOpenChanged;
  final ValueChanged<String> onSubmit;
  final String? restoredQuery;
  final ValueNotifier<bool> searchRequested;

  @override
  State<_LibraryToolbar> createState() => _RecentSearchToolbarState();
}

class _RecentSearchToolbarState extends _LibraryToolbarState {
  _RecentSearchToolbar get _historyToolbar => widget as _RecentSearchToolbar;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_finishEditing);
    _historyToolbar.searchRequested.addListener(_openOnRequest);
    _openOnRequest();
  }

  void _openOnRequest() {
    if (!_historyToolbar.searchRequested.value) return;
    final binding = WidgetsBinding.instance;
    // 首次切到牌组时，工具栏随数据库读取完成后才挂载。
    binding.addPostFrameCallback((_) {
      if (!mounted || !_historyToolbar.searchRequested.value) return;
      _historyToolbar.searchRequested.value = false;
      _activate();
    });
    binding.ensureVisualUpdate();
  }

  void _finishEditing() {
    if (_open && !_focus.hasFocus && _text.text.trim().isNotEmpty) {
      _historyToolbar.onSubmit(_text.text);
    }
  }

  @override
  void _activate() {
    final wasOpen = _open;
    super._activate();
    if (!wasOpen) _historyToolbar.onOpenChanged(true);
  }

  @override
  void _close() {
    final wasOpen = _open;
    super._close();
    if (wasOpen) _historyToolbar.onOpenChanged(false);
  }

  @override
  void didUpdateWidget(_LibraryToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final query = _historyToolbar.restoredQuery;
    if (query == null || query == _text.text) return;
    _text.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _historyToolbar.searchRequested.removeListener(_openOnRequest);
    _focus.removeListener(_finishEditing);
    super.dispose();
  }
}

class _RecentSearches extends StatelessWidget {
  const _RecentSearches({
    required this.queries,
    required this.onSelected,
    required this.onRemoved,
    required this.onClear,
  });

  final List<String> queries;
  final ValueChanged<String> onSelected;
  final ValueChanged<String> onRemoved;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => TextFieldTapRegion(
    child: Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              const Text('最近搜索', style: TextStyle(fontWeight: FontWeight.w600)),
              TextButton(onPressed: onClear, child: const Text('清空')),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final query in queries)
                AppChip(
                  label: query,
                  onPressed: () => onSelected(query),
                  onDeleted: () => onRemoved(query),
                  deleteSemanticLabel: '移除搜索记录「$query」',
                  fallback: InputChip(
                    label: Text(
                      query,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: () => onSelected(query),
                    deleteButtonTooltipMessage: '移除搜索记录「$query」',
                    onDeleted: () => onRemoved(query),
                  ),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _LibraryCardResults extends StatefulWidget {
  const _LibraryCardResults({
    required this.store,
    required this.search,
    required this.group,
    required this.revision,
    this.onSelected,
    this.onViewed,
    this.onUsed,
  });
  final AppStore store;
  final String search;
  final String? group;
  final int revision;
  final ValueChanged<StudyCard>? onSelected;
  final ValueChanged<String>? onViewed, onUsed;

  @override
  State<_LibraryCardResults> createState() => _LibraryCardResultsState();
}

class _LibraryCardResultsState extends State<_LibraryCardResults> {
  int _limit = 60;
  late Future<List<CardSearchHit>> _results;

  void _load() {
    final query = widget.search;
    final results = widget.store.searchCards(
      query,
      group: widget.group,
      limit: _limit,
    );
    _results = results.then((rows) {
      if (mounted && widget.search == query && rows.isNotEmpty) {
        widget.onViewed?.call(query);
      }
      return rows;
    });
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_LibraryCardResults oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.search != widget.search ||
        oldWidget.group != widget.group ||
        oldWidget.revision != widget.revision) {
      _limit = 60;
      _load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<CardSearchHit>>(
    key: ValueKey((widget.search, widget.group)),
    future: _results,
    builder: (context, snapshot) {
      final rows = snapshot.data ?? const <CardSearchHit>[];
      final loading = snapshot.connectionState == ConnectionState.waiting;
      return SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 12),
              child: Text(
                '卡片 · ${rows.length}${rows.length == _limit ? '+' : ''}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
          if (snapshot.hasError)
            const SliverToBoxAdapter(child: Text('搜索失败，请重新输入或重试。'))
          else if (loading && !snapshot.hasData)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Center(
                  child: AppProgress(CircularProgressIndicator(strokeWidth: 2)),
                ),
              ),
            )
          else if (rows.isEmpty)
            const SliverToBoxAdapter(child: Text('没有匹配的卡片，试试其他内容或标签。'))
          else ...[
            if (widget.onUsed != null && !loading)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _SearchStudyActions(
                    store: widget.store,
                    name: '搜索练习 · ${_short(widget.search, 24)}',
                    query: _searchQueryText(widget.search),
                    scope: {
                      'label': widget.group ?? '全局搜索',
                      'group': widget.group,
                      'search': widget.search,
                    },
                    count: rows.length,
                    loadCards: () async => [for (final row in rows) row.card],
                    onUsed: () => widget.onUsed?.call(widget.search),
                  ),
                ),
              ),
            SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final hit = rows[index];
                final c = Theme.of(context).colorScheme;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Builder(
                    builder: (itemContext) {
                      Widget buildHitCard({VoidCallback? onTap}) => Material(
                        color: _settingsCard(c),
                        shape: const RoundedSuperellipseBorder(
                          borderRadius: BorderRadius.all(Radius.circular(20)),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          leading: Icon(Icons.style_outlined, color: c.primary),
                          title: Text.rich(
                            TextSpan(
                              children: _highlightSearchSpans(
                                _short(hit.card.source, 140),
                                widget.search,
                                TextStyle(color: c.onSurface),
                                c,
                              ),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text.rich(
                            TextSpan(
                              children: _highlightSearchSpans(
                                [
                                  hit.deckNames.join(' / '),
                                  if (hit.card.chapter.isNotEmpty)
                                    hit.card.chapter,
                                  if (hit.card.tags.isNotEmpty)
                                    hit.card.tags.join(' / '),
                                ].join(' · '),
                                widget.search,
                                TextStyle(color: c.onSurfaceVariant),
                                c,
                              ),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: onTap,
                        ),
                      );
                      return buildHitCard(
                        onTap: () {
                          widget.onUsed?.call(widget.search);
                          if (widget.onSelected != null) {
                            widget.onSelected!(hit.card);
                          } else {
                            _openExpandPage(
                              itemContext,
                              closedRadius: BorderRadius.circular(20),
                              closed: buildHitCard(onTap: () {}),
                              page: _CardPage(
                                store: widget.store,
                                cardId: hit.card.id,
                                cardIds: [for (final r in rows) r.card.id],
                              ),
                            );
                          }
                        },
                      );
                    },
                  ),
                );
              },
            ),
          ],
          if (rows.length == _limit || (loading && rows.isNotEmpty))
            SliverToBoxAdapter(
              child: TextButton(
                onPressed: loading
                    ? null
                    : () => setState(() {
                        _limit += 60;
                        _load();
                      }),
                child: Text(loading ? '正在加载…' : '加载更多卡片'),
              ),
            ),
        ],
      );
    },
  );
}

String _quotedSearchValue(String value) => '"${value.replaceAll('"', '')}"';

String _searchQueryText(String search) =>
    parseSearchQuery(search).hasStructuredFilters ||
        !RegExp(r'\s').hasMatch(search)
    ? search
    : _quotedSearchValue(search);

class _SearchStudyActions extends StatefulWidget {
  const _SearchStudyActions({
    super.key,
    required this.store,
    required this.name,
    required this.query,
    required this.count,
    required this.loadCards,
    required this.scope,
    this.onUsed,
    this.sort = CardSort.original,
  });

  final AppStore store;
  final String name, query;
  final int count;
  final Future<List<StudyCard>> Function() loadCards;
  final Map<String, Object?> scope;
  final VoidCallback? onUsed;
  final CardSort sort;

  @override
  State<_SearchStudyActions> createState() => _SearchStudyActionsState();
}

class _SearchStudyActionsState extends State<_SearchStudyActions> {
  bool _starting = false;

  Future<void> _practice() async {
    final config = widget;
    config.onUsed?.call();
    setState(() => _starting = true);
    await _action(context, () async {
      final cards = await config.loadCards();
      if (!mounted) return;
      if (cards.isEmpty) {
        _toast(context, '当前筛选条件没有命中任何卡片');
        return;
      }
      await _push(
        context,
        _FilteredStudyPage(
          store: config.store,
          filteredDeck: FilteredDeck(
            id: 'adhoc-search',
            name: config.name,
            query: config.query,
            limit: cards.length,
            reschedule: false,
            sort: config.sort,
          ),
          initialCards: cards,
        ),
      );
    });
    if (mounted) setState(() => _starting = false);
  }

  Future<void> _save() => _action(context, () async {
    final config = widget;
    final source = context;
    config.onUsed?.call();
    final saved = await showGlassDialog<FilteredDeck>(
      context: source,
      builder: (_) => _FilteredDeckEditDialog(
        initialName: config.name,
        initialQuery: config.query,
        initialReschedule: false,
        initialSort: config.sort,
        sourceScopeLabel: config.scope['label'] as String,
        fixedDeckScope: config.scope['deckId'] != null,
      ),
    );
    if (saved == null) return;
    final store = config.store;
    if (config.scope['deckId'] != null || saved.query == config.query) {
      await store.setSetting(
        _filteredDeckScopeKey(saved.id),
        jsonEncode({...config.scope, 'query': config.query}),
      );
    }
    await store.saveFilteredDeck(saved);
    if (source.mounted) _toast(source, '已保存筛选牌组「${saved.name}」');
  });

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 6,
    children: [
      _GlassChoice(
        compact: true,
        icon: Icons.play_arrow_rounded,
        label: '练习这 ${widget.count} 张',
        onPressed: _starting ? null : _practice,
      ),
      _GlassChoice(
        compact: true,
        icon: Icons.playlist_add_rounded,
        label: '存为筛选牌组',
        onPressed: _starting ? null : _save,
      ),
    ],
  );
}
