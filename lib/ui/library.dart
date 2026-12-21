part of 'app.dart';

typedef _LibraryData = ({
  List<DeckData> decks,
  Map<String, Map<String, int>> counts,
  Map<String, int> totals,
  int revision,
});

class _LibraryPage extends StatefulWidget {
  const _LibraryPage({super.key, required this.store, this.active = true});
  final AppStore store;
  final bool active;
  @override
  State<_LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<_LibraryPage> {
  static const _recentSearchesKey = 'recentCardSearches';
  String _search = '';
  String _searchInput = '';
  String? _restoredSearch;
  bool _searchOpen = false;
  final _searchRequested = ValueNotifier<bool>(false);
  bool _split = false;
  Timer? _searchTimer;
  Timer? _searchHistoryTimer;
  late Future<List<String>> _recentSearches;
  String? _group, _selected;
  int? _dataRevision;
  Future<_LibraryData>? _data;
  bool _dirty = false;
  List<String>? _order;
  int _savingOrders = 0;

  @override
  void initState() {
    super.initState();
    widget.store.dataRevision.addListener(_onDataChanged);
    _recentSearches = _readRecentSearches();
    _libraryData();
  }

  @override
  void didUpdateWidget(_LibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.dataRevision.removeListener(_onDataChanged);
      widget.store.dataRevision.addListener(_onDataChanged);
      _searchHistoryTimer?.cancel();
      _recentSearches = _readRecentSearches();
      _dataRevision = null;
      _dirty = true;
    }
    if (widget.active &&
        (_dirty || _dataRevision != widget.store.revision || _data == null)) {
      _dirty = false;
      _libraryData();
    }
  }

  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onDataChanged);
    _searchTimer?.cancel();
    _searchHistoryTimer?.cancel();
    _searchRequested.dispose();
    super.dispose();
  }

  void _onDataChanged() {
    if (!widget.active) {
      _dirty = true;
      return;
    }
    if (_dataRevision == widget.store.revision) return;
    setState(() {
      _dirty = false;
      _libraryData();
    });
  }

  void _onSearchChanged(String value) {
    final trimmed = value.trim();
    _searchTimer?.cancel();
    _searchHistoryTimer?.cancel();
    final emptinessChanged = _searchInput.isEmpty != trimmed.isEmpty;
    _searchInput = trimmed;
    _restoredSearch = null;
    if (emptinessChanged || (trimmed.isEmpty && _search.isNotEmpty)) {
      setState(() {
        if (trimmed.isEmpty) _search = '';
      });
    }
    if (trimmed == _search) return;
    _searchTimer = Timer(const Duration(milliseconds: 180), () {
      if (mounted) setState(() => _search = trimmed);
    });
  }

  Future<List<String>> _readRecentSearches() async {
    try {
      final raw = await widget.store.setting(_recentSearchesKey);
      final values = raw == null ? null : jsonDecode(raw);
      if (values is! List) return const [];
      return values
          .whereType<String>()
          .map(_historyQuery)
          .where((s) => s.isNotEmpty)
          .toSet()
          .take(8)
          .toList();
    } on FormatException {
      return const [];
    }
  }

  void _updateRecentSearches(List<String> Function(List<String>) update) {
    final store = widget.store;
    setState(() {
      _recentSearches = _recentSearches.then((recent) async {
        final next = update(recent);
        if (listEquals(recent, next)) return recent;
        try {
          await store.setSetting(_recentSearchesKey, jsonEncode(next));
          return next;
        } catch (error, stack) {
          DiagnosticLog.instance.error('更新搜索历史', error, stack);
          return recent;
        }
      });
    });
  }

  static String _historyQuery(String value) =>
      value.trim().characters.take(240).toString().trimRight();

  void _rememberSearch(String value) {
    _searchHistoryTimer?.cancel();
    final query = _historyQuery(value);
    if (query.isEmpty) return;
    _updateRecentSearches(
      (recent) => [query, ...recent.where((s) => s != query).take(7)],
    );
  }

  void _viewedSearch(String query) {
    if (_searchInput != query) return;
    _searchHistoryTimer?.cancel();
    _searchHistoryTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted && _searchOpen) _rememberSearch(query);
    });
  }

  void _submitSearch(String query) {
    final trimmed = query.trim();
    _searchTimer?.cancel();
    setState(() => _search = _searchInput = trimmed);
    _rememberSearch(trimmed);
  }

  void _restoreSearch(String query) {
    _restoredSearch = query;
    _submitSearch(query);
  }

  bool closeSelectedDeck() {
    if (_selected == null) return false;
    setState(() => _selected = null);
    return true;
  }

  void openSearch() {
    if (!_split) closeSelectedDeck();
    _searchRequested.value = true;
  }

  void openDeckById(String deckId) {
    if (MediaQuery.sizeOf(context).width >= _tabletWidth) {
      setState(() => _selected = deckId);
    } else {
      unawaited(_push(context, _DeckPage(store: widget.store, deckId: deckId)));
    }
  }

  Future<_LibraryData> _libraryData() {
    if (_data == null || _dataRevision != widget.store.revision) {
      _dataRevision = widget.store.revision;
      _data = _readLibraryData();
    }
    return _data!;
  }

  Future<_LibraryData> _readLibraryData() async {
    final revision = widget.store.revision;
    final results = await Future.wait([
      widget.store.decks(),
      widget.store.countsByDeck(),
      widget.store.totalCounts(),
    ]);
    final decks = results[0] as List<DeckData>;
    final rawCounts = results[1] as Map<String, Map<String, int>>;
    const emptyCounts = <String, int>{
      'total': 0,
      'active': 0,
      'library': 0,
      'paused': 0,
      'learned': 0,
    };
    final totals = results[2] as Map<String, int>;
    return (
      decks: decks,
      counts: {
        for (final deck in decks) deck.id: rawCounts[deck.id] ?? emptyCounts,
      },
      totals: totals,
      revision: revision,
    );
  }

  void _reorder(List<String> ids) {
    final previous = _order;
    _savingOrders++;
    // 在落下的同一帧更新顺序，不等 SQLite 写入后再跳回目标位置。
    setState(() => _order = ids);
    _action(context, () async {
      try {
        await widget.store.reorderDecks(ids);
      } catch (_) {
        if (mounted && identical(_order, ids)) {
          setState(() => _order = previous);
        }
        rethrow;
      } finally {
        _savingOrders--;
      }
    });
  }

  Future<void> _refresh() async {
    widget.store.changed();
    await _libraryData();
  }

  @override
  Widget build(BuildContext context) => _Load<_LibraryData>(
    future: _libraryData(),
    builder: (data) => LayoutBuilder(
      builder: (context, constraints) {
        if (_savingOrders == 0 &&
            listEquals(_order, data.decks.map((d) => d.id).toList())) {
          _order = null;
        }
        final byId = {for (final deck in data.decks) deck.id: deck};
        final decks = [
          for (final id in _order ?? const <String>[]) ?byId.remove(id),
          ...byId.values,
        ];
        final groups =
            decks
                .map((d) => d.group)
                .where((g) => g.isNotEmpty)
                .toSet()
                .toList()
              ..sort();
        final activeGroup = groups.contains(_group) ? _group : null;
        final queryLower = _search.trim().toLowerCase();
        final visible = decks
            .where(
              (d) =>
                  (queryLower.isEmpty ||
                      d.name.toLowerCase().contains(queryLower)) &&
                  (activeGroup == null || d.group == activeGroup),
            )
            .toList();
        final tablet = MediaQuery.sizeOf(context).width >= _tabletWidth;
        final split = constraints.maxWidth >= _splitWidth;
        _split = split;
        final masterWidth = split
            ? (constraints.maxWidth * .32).clamp(300.0, 360.0)
            : constraints.maxWidth;
        final selectedDeck = decks.where((d) => d.id == _selected).firstOrNull;
        final selected = selectedDeck != null;
        final list = _PinnedPage(
          title: '牌组',
          toolbar: _RecentSearchToolbar(
            searchRequested: _searchRequested,
            onChanged: _onSearchChanged,
            onSubmit: _submitSearch,
            onOpenChanged: (open) => setState(() => _searchOpen = open),
            restoredQuery: _restoredSearch,
            actions: _GlassToolbar(
              children: [
                _DeckRefreshButton(onRefresh: _refresh),
                _SettingsPageLink(
                  page: _DeckSettingsPage(store: widget.store),
                  radius: BorderRadius.circular(22),
                  surface: false,
                  builder: (open) => IconButton(
                    tooltip: '新建牌组',
                    onPressed: open,
                    icon: const Icon(Icons.add_rounded),
                  ),
                ),
              ],
            ),
          ),
          slivers: [
            if (_searchOpen && _searchInput.isEmpty)
              SliverToBoxAdapter(
                child: FutureBuilder<List<String>>(
                  future: _recentSearches,
                  builder: (context, snapshot) {
                    final recent = snapshot.data ?? const <String>[];
                    if (recent.isEmpty) return const SizedBox.shrink();
                    return _RecentSearches(
                      queries: recent,
                      onSelected: _restoreSearch,
                      onRemoved: (query) => _updateRecentSearches(
                        (recent) => recent.where((s) => s != query).toList(),
                      ),
                      onClear: () => _updateRecentSearches((_) => const []),
                    );
                  },
                ),
              ),
            SliverList.list(
              children: [
                Text(
                  (data.totals['total'] ?? 0) > 0
                      ? '${decks.length} 副牌组 · 已规划 ${data.totals['active'] ?? 0} / ${data.totals['total'] ?? 0}'
                      : '${decks.length} 副牌组',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                if (groups.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _GlassSegments<String?>(
                    options: {null: '全部', for (final g in groups) g: g},
                    value: activeGroup,
                    onChanged: (g) => setState(() => _group = g),
                  ),
                  const SizedBox(height: 20),
                ] else
                  const SizedBox(height: 16),
                if (_search.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      '牌组 · ${visible.length}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                if (visible.isEmpty && _search.trim().isEmpty)
                  _Empty(
                    icon: Icons.layers_outlined,
                    title: decks.isEmpty ? '把知识装进牌组' : '没有找到这个牌组',
                    detail: decks.isEmpty
                        ? '按科目或主题整理卡片，再选择想学习的内容。'
                        : '试试其他关键词，或者切换分组。',
                    action: decks.isEmpty
                        ? _SettingsPageLink(
                            page: _DeckSettingsPage(store: widget.store),
                            radius: BorderRadius.circular(28),
                            surface: false,
                            builder: (open) => FilledButton.icon(
                              onPressed: open,
                              icon: const Icon(Icons.add),
                              label: const Text('新建牌组'),
                            ),
                          )
                        : null,
                  ),
              ],
            ),
            if (decks.isNotEmpty)
              _DeckReorderList(
                store: widget.store,
                counts: data.counts,
                countsRevision: data.revision,
                onReorder: _reorder,
                decks: decks,
                visible: visible,
                selectedId: _selected,
                onSelect: tablet ? openDeckById : null,
              ),
            if (_search.trim().isNotEmpty)
              _LibraryCardResults(
                store: widget.store,
                search: _search.trim(),
                group: activeGroup,
                revision: widget.store.revision,
                onUsed: _rememberSearch,
                onViewed: _viewedSearch,
              ),
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _AppearanceHeader(
                    '更多工具',
                    Icons.widgets_outlined,
                    top: 16,
                  ),
                  _AppearanceCard(
                    child: Column(
                      children: [
                        _SettingsPageLink(
                          page: _ImportPage(store: widget.store),
                          radius: const BorderRadius.vertical(
                            top: Radius.circular(24),
                          ),
                          builder: (open) => _StatusEntryTile(
                            icon: Icons.file_download_outlined,
                            title: '导入卡片',
                            onTap: open,
                          ),
                        ),
                        _settingsDivider,
                        _SettingsPageLink(
                          page: _FilteredDecksPage(store: widget.store),
                          radius: const BorderRadius.vertical(
                            bottom: Radius.circular(24),
                          ),
                          builder: (open) => _StatusEntryTile(
                            icon: Icons.filter_alt_outlined,
                            title: '筛选牌组',
                            onTap: open,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
        return Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: masterWidth,
              child: _NavigationPage(
                active: split || !selected,
                direction: selected ? 1 : -1,
                axis: Axis.horizontal,
                animateInitially: false,
                duration: _duration(context, 240),
                fade: true,
                child: list,
              ),
            ),
            Positioned(
              left: split ? masterWidth + 1 : 0,
              right: 0,
              top: 0,
              bottom: 0,
              child: _NavigationPage(
                active: split || selected,
                direction: selected ? 1 : -1,
                axis: Axis.horizontal,
                animateInitially: false,
                duration: _duration(context, 240),
                fade: true,
                child: _ContentTransition(
                  child: selected
                      ? _DeckPage(
                          key: ValueKey(_selected),
                          store: widget.store,
                          deckId: _selected!,
                          initialDeck: selectedDeck,
                          initialCounts: data.counts[_selected],
                          embedded: true,
                          onClose: closeSelectedDeck,
                        )
                      : split
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: _Empty(
                              icon: Icons.layers_outlined,
                              title: '选择一副牌组，浏览你的知识',
                              detail: '在左侧点选牌组查看卡片，或新建、导入新的牌组。',
                            ),
                          ),
                        )
                      : const SizedBox.expand(),
                ),
              ),
            ),
            if (split)
              Positioned(
                left: masterWidth,
                top: 0,
                bottom: 0,
                child: const VerticalDivider(width: 1),
              ),
          ],
        );
      },
    ),
  );
}

class _DeckReorderList extends StatelessWidget {
  const _DeckReorderList({
    required this.store,
    required this.decks,
    required this.visible,
    this.onSelect,
    required this.counts,
    required this.countsRevision,
    required this.onReorder,
    this.selectedId,
  });

  final AppStore store;
  final List<DeckData> decks;
  final List<DeckData> visible;
  final String? selectedId;
  final ValueChanged<String>? onSelect;
  final Map<String, Map<String, int>> counts;
  final int countsRevision;
  final ValueChanged<List<String>> onReorder;

  /// 判断 [candidate] 是否是 [ancestorId] 的后代牌组（带防环保护）。
  bool _isDescendantOf(
    DeckData candidate,
    String ancestorId,
    Map<String, DeckData> byId,
  ) {
    var cur = candidate.parentDeckId;
    final seen = <String>{candidate.id};
    while (cur != null && cur.isNotEmpty) {
      if (cur == ancestorId) return true;
      if (!seen.add(cur)) break;
      cur = byId[cur]?.parentDeckId;
    }
    return false;
  }

  /// 仅当父牌组在当前可见列表中位于该子牌组之前，且中间未插入非子树节点时才缩进，避免搜索或重排后出现悬空缩进。
  int _visibleDepth(
    int index,
    Map<String, DeckData> byId,
    Map<String, int> visibleIndex,
  ) {
    var depth = 0;
    var cur = visible[index];
    final seen = <String>{cur.id};
    while (depth < 3) {
      final parentId = cur.parentDeckId;
      if (parentId == null || parentId.isEmpty || !seen.add(parentId)) break;
      final parent = byId[parentId];
      final parentPos = visibleIndex[parentId];
      if (parent == null || parentPos == null || parentPos >= index) break;
      var contiguous = true;
      for (var i = parentPos + 1; i < index; i++) {
        if (!_isDescendantOf(visible[i], parentId, byId)) {
          contiguous = false;
          break;
        }
      }
      if (!contiguous) break;
      depth++;
      cur = parent;
    }
    return depth;
  }

  @override
  Widget build(BuildContext context) {
    final byId = {for (final d in decks) d.id: d};
    final visibleIndex = {
      for (var i = 0; i < visible.length; i++) visible[i].id: i,
    };
    final guideColor = Theme.of(context).colorScheme.outlineVariant
        .withValues(alpha: .45);
    return SliverReorderableList(
      itemCount: decks.length,
      onReorderItem: (oldIndex, newIndex) {
        if (oldIndex == newIndex) return;
        final visibleIds = {for (final d in visible) d.id};
        final movedId = decks[oldIndex].id;
        if (!visibleIds.contains(movedId)) return;
        final shifted = [for (final d in decks) d.id];
        shifted.insert(newIndex, shifted.removeAt(oldIndex));
        final visibleOrder = [
          for (final id in shifted)
            if (visibleIds.contains(id)) id,
        ];
        var cursor = 0;
        // 筛选时只交换可见牌组所在的位置，其他牌组留在原位。
        final order = [
          for (final deck in decks)
            visibleIds.contains(deck.id) ? visibleOrder[cursor++] : deck.id,
        ];
        onReorder(order);
      },
      proxyDecorator: (child, index, animation) => AnimatedBuilder(
        animation: animation,
        builder: (context, child) {
          final reduced = MediaQuery.disableAnimationsOf(context);
          final progress = Curves.easeOut.transform(animation.value);
          final lift = reduced ? 0.0 : progress;
          return Transform.scale(
            scale: 1 + lift * .02,
            child: Material(
              color: Colors.transparent,
              elevation: (reduced ? 4 : 6) * progress,
              shape: const RoundedSuperellipseBorder(
                borderRadius: BorderRadius.all(Radius.circular(24)),
              ),
              child: child,
            ),
          );
        },
        child: child,
      ),
      itemBuilder: (context, index) {
        final deck = decks[index];
        final visiblePos = visibleIndex[deck.id];
        final isVisible = visiblePos != null;
        final depth = isVisible
            ? _visibleDepth(visiblePos, byId, visibleIndex)
            : 0;
        final parentName = depth == 0 && deck.parentDeckId != null
            ? byId[deck.parentDeckId!]?.name
            : null;
        final tile = ReorderableDelayedDragStartListener(
          index: index,
          child: _DeckTile(
            store: store,
            deck: deck,
            counts: counts[deck.id]!,
            countsRevision: countsRevision,
            selected: deck.id == selectedId,
            parentLabel: parentName,
            onTap: onSelect == null ? null : () => onSelect!(deck.id),
          ),
        );
        return _AnimatedDeckSlot(
          key: ValueKey(deck.id),
          visible: isVisible,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: depth == 0
                ? tile
                : Stack(
                    children: [
                      Positioned(
                        left: (depth - 1) * 18.0 + 7,
                        top: 10,
                        bottom: 10,
                        child: Container(
                          width: 2,
                          decoration: BoxDecoration(
                            color: guideColor,
                            borderRadius: BorderRadius.circular(1),
                          ),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.only(left: depth * 18.0),
                        child: tile,
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

/// 牌组分组或搜索筛选切换时的单项展开/收起过渡；收起归零后切入 Offstage，兼顾顺滑动画与列表可见性语义。
class _AnimatedDeckSlot extends StatefulWidget {
  const _AnimatedDeckSlot({
    super.key,
    required this.visible,
    required this.child,
  });

  final bool visible;
  final Widget child;

  @override
  State<_AnimatedDeckSlot> createState() => _AnimatedDeckSlotState();
}

class _AnimatedDeckSlotState extends State<_AnimatedDeckSlot>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    value: widget.visible ? 1 : 0,
  );

  @override
  void didUpdateWidget(_AnimatedDeckSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible == widget.visible) return;
    final duration = _duration(context, 240);
    if (duration == Duration.zero) {
      _controller.value = widget.visible ? 1 : 0;
    } else if (widget.visible) {
      _controller.animateTo(1, duration: duration, curve: Curves.easeOutCubic);
    } else {
      _controller.animateTo(0, duration: duration, curve: Curves.easeInCubic);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    child: widget.child,
    builder: (context, child) {
      final v = _controller.value;
      if (v == 0 && !widget.visible) {
        return Offstage(offstage: true, child: child);
      }
      return ExcludeFocus(
        excluding: !widget.visible,
        child: ExcludeSemantics(
          excluding: !widget.visible,
          child: IgnorePointer(
            ignoring: !widget.visible,
            child: Opacity(
              opacity: v,
              child: ClipRect(
                clipBehavior: v == 1 ? Clip.none : Clip.hardEdge,
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: v,
                  child: child,
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
