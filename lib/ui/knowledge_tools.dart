part of 'app.dart';

/// 旗标小图标颜色辅助。
Color? _cardFlagColor(int flag) {
  final hex = cardFlagColorValues[flag];
  return hex == null ? null : Color(hex);
}

/// 复用的多色旗标选择玻璃弹窗。
Future<int?> _pickCardFlag(BuildContext context, {int current = 0}) =>
    showGlassDialog<int>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        const itemShape = RoundedSuperellipseBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        );
        return GlassAlertDialog(
          title: const Text('设置卡片旗标'),
          content: SizedBox(
            width: 280,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(dialogContext).height * .55,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final entry in cardFlagLabels.entries)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                        ),
                        shape: itemShape,
                        leading: entry.key == 0
                            ? Icon(
                                Icons.outlined_flag_rounded,
                                color: colors.onSurfaceVariant,
                              )
                            : Icon(
                                Icons.flag_rounded,
                                color: _cardFlagColor(entry.key),
                              ),
                        title: Text(entry.value),
                        trailing: entry.key == current
                            ? Icon(Icons.check_rounded, color: colors.primary)
                            : null,
                        onTap: () => Navigator.pop(dialogContext, entry.key),
                      ),
                  ],
                ),
              ),
            ),
          ),
          actions: [_dialogCloseAction(dialogContext)],
        );
      },
    );

/// 牌组选项预设管理页：维护可复用的每日上限、目标保留率与最大间隔模板。
class _DeckPresetsPage extends StatefulWidget {
  const _DeckPresetsPage({required this.store});
  final AppStore store;

  @override
  State<_DeckPresetsPage> createState() => _DeckPresetsPageState();
}

class _DeckPresetsPageState extends State<_DeckPresetsPage> {
  Future<List<DeckPreset>>? _future;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _future = widget.store.deckPresets();
  }

  Future<void> _edit([DeckPreset? preset]) async {
    final saved = await showGlassDialog<DeckPreset>(
      context: context,
      builder: (_) => _DeckPresetEditDialog(
        preset: preset,
        defaultLimit: widget.store.preferences.defaultLimit,
      ),
    );
    if (saved == null || !mounted) return;
    await _action(context, () async {
      final affected = await widget.store.saveDeckPreset(saved);
      if (!mounted) return;
      setState(_reload);
      _toast(context, affected > 0 ? '预设已保存，并同步更新了 $affected 副牌组' : '预设已保存');
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return _SettingsDetail(
      title: '牌组选项预设',
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: _GlassToolbar(
            children: [
              IconButton(
                tooltip: '新建选项预设',
                icon: const Icon(Icons.add_rounded),
                onPressed: () => _edit(),
              ),
            ],
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _AppearanceHeader('预设模板', Icons.tune_rounded, top: 4),
          FutureBuilder<List<DeckPreset>>(
            future: _future,
            builder: (context, snapshot) {
              final presets = snapshot.data ?? const <DeckPreset>[];
              if (snapshot.connectionState == ConnectionState.waiting &&
                  presets.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(
                    child: AppProgress(CircularProgressIndicator()),
                  ),
                );
              }
              if (presets.isEmpty) {
                return _AppearanceCard(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 28,
                    ),
                    child: Column(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: c.primaryContainer,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.tune_rounded,
                            color: c.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          '还没有选项预设',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '把常用的新学上限、目标保留率与最大间隔存成模板，方便多副牌组一键复用。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.5,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 16),
                        _GlassGooSurface(
                          child: _GlassChoice(
                            label: '新建选项预设',
                            icon: Icons.add_rounded,
                            onPressed: () => _edit(),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }
              return _AppearanceCard(
                child: Column(
                  children: [
                    for (var i = 0; i < presets.length; i++) ...[
                      if (i > 0) _settingsDivider,
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        leading: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: c.primaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.tune_rounded,
                            size: 20,
                            color: c.onPrimaryContainer,
                          ),
                        ),
                        title: Text(presets[i].name),
                        subtitle: Text(
                          '新学 ${presets[i].newLimit} · 复习 ${presets[i].reviewLimit ?? '不限'} · 保留 ${(presets[i].effectiveTargetRetention * 100).round()}%${presets[i].maxInterval != null ? ' · 上限 ${presets[i].maxInterval}天' : ''}',
                          style: TextStyle(
                            fontSize: 12,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                        onTap: () => _edit(presets[i]),
                        trailing: IconButton(
                          tooltip: '删除预设',
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () => _action(context, () async {
                            final ok = await _confirm(
                              context,
                              '删除预设“${presets[i].name}”？',
                              '已绑定该预设的牌组将保留当前数值，仅解除自动联动。',
                              confirmLabel: '删除',
                              destructive: true,
                            );
                            if (!ok) return;
                            await widget.store.deleteDeckPreset(presets[i].id);
                            if (mounted) setState(_reload);
                          }),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          _settingsFootnote(
            context,
            '在牌组设置中绑定预设后，调整这里的上限、目标保留率或最大间隔会自动同步到所有绑定牌组。',
          ),
        ],
      ),
    );
  }
}

String _filteredDeckScopeKey(String id) => 'filteredDeckSearchScope:$id';

Future<List<StudyCard>> _loadFilteredDeckCards(
  AppStore store,
  FilteredDeck deck,
) async {
  final raw = await store.setting(_filteredDeckScopeKey(deck.id));
  final scope = raw == null ? const <String, dynamic>{} : decodeObject(raw);
  final originalQuery = scope['query'] as String?;
  final deckId = scope['deckId'] as String?;
  if (deckId != null) {
    if (originalQuery != deck.query) {
      final tokens = searchQueryTokens(deck.query).toList();
      // 生成的 deck: 条件只用于展示来源。按名称查询会排除子牌组和共享卡。
      final sourceToken = searchQueryTokens(originalQuery ?? '').firstOrNull;
      tokens.remove(sourceToken);
      final chapter = scope['chapter'] as String?;
      return store.queryCardsBySearch(
        tokens.join(' '),
        deckId: deckId,
        includeSubdecks: true,
        chapter:
            chapter != null &&
                tokens.contains('chapter:${quoteSearchValue(chapter)}')
            ? chapter
            : null,
        focus: scope['focus'] == 'difficult' ? 'difficult' : null,
        limit: deck.limit,
        sort: deck.sort,
      );
    }
    return store.cards(
      deckId: deckId,
      search: scope['search'] as String,
      chapter: scope['chapter'] as String?,
      plan: scope['plan'] as String?,
      tag: scope['tag'] as String?,
      focus: scope['focus'] as String?,
      flag: scope['flag'] as int?,
      limit: deck.limit,
      sort: deck.sort,
    );
  }
  if (originalQuery == deck.query) {
    final search = scope['search'] as String;
    final group = scope['group'] as String;
    final originalOrder = deck.sort == CardSort.original;
    final hits = await store.searchCards(
      search,
      group: group,
      limit: originalOrder ? deck.limit : 0x7fffffff,
    );
    if (originalOrder) return [for (final hit in hits) hit.card];
    final remaining = {for (final hit in hits) hit.card.id: hit.card};
    final ordered = await store.queryCardsBySearch(deck.query, sort: deck.sort);
    return [
      for (final card in ordered) ?remaining.remove(card.id),
      ...remaining.values,
    ].take(deck.limit).toList();
  }
  return store.queryCardsBySearch(
    deck.query,
    limit: deck.limit,
    sort: deck.sort,
  );
}

/// 跨牌组动态筛选牌组管理页。
class _FilteredDecksPage extends StatefulWidget {
  const _FilteredDecksPage({required this.store});
  final AppStore store;

  @override
  State<_FilteredDecksPage> createState() => _FilteredDecksPageState();
}

class _FilteredDecksPageState extends State<_FilteredDecksPage> {
  Future<List<FilteredDeck>>? _future;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _future = widget.store.filteredDecks();
  }

  Future<void> _edit([FilteredDeck? existing]) => _action(context, () async {
    final store = widget.store;
    final raw = existing == null
        ? null
        : await store.setting(_filteredDeckScopeKey(existing.id));
    if (!mounted) return;
    final sourceScope = raw == null ? null : decodeObject(raw);
    final saved = await showGlassDialog<FilteredDeck>(
      context: context,
      builder: (_) => _FilteredDeckEditDialog(
        existing: existing,
        sourceScopeLabel: sourceScope?['label'] as String?,
        fixedDeckScope: sourceScope?['deckId'] != null,
      ),
    );
    if (saved == null || !mounted) return;
    await _action(context, () async {
      final store = widget.store;
      await store.db.transaction(() async {
        if (raw != null && existing?.query != saved.query) {
          await store.clearSetting(_filteredDeckScopeKey(saved.id));
        }
        await store.saveFilteredDeck(saved);
      });
      if (mounted) setState(_reload);
    });
  });

  Future<void> _start(
    FilteredDeck filtered, {
    BuildContext? sourceContext,
    Widget? closedSnapshot,
    BorderRadius? closedRadius,
  }) => _action(context, () async {
    final cards = await _loadFilteredDeckCards(widget.store, filtered);
    if (!mounted) return;
    if (cards.isEmpty) {
      _toast(context, '当前筛选条件没有命中任何卡片');
      return;
    }
    final page = _FilteredStudyPage(
      store: widget.store,
      filteredDeck: filtered,
      initialCards: cards,
    );
    if (sourceContext != null &&
        sourceContext.mounted &&
        closedSnapshot != null) {
      await _openExpandPage(
        sourceContext,
        page: page,
        closed: closedSnapshot,
        closedRadius: closedRadius ?? BorderRadius.circular(24),
      );
    } else {
      await _push(context, page);
    }
    if (mounted) setState(_reload);
  });

  static const _quickPresets =
      <
        ({
          String id,
          String name,
          String subtitle,
          String query,
          IconData icon,
          CardSort sort,
        })
      >[
        (
          id: 'quick-due',
          name: '今日到期速刷',
          subtitle: '跨所有牌组抽取今日已到期卡片，快速过一遍',
          query: 'is:due',
          icon: Icons.bolt_rounded,
          sort: CardSort.due,
        ),
        (
          id: 'quick-hard',
          name: '高难与易忘集中营',
          subtitle: '优先攻克难度偏高或标记反复遗忘的重点卡',
          query: 'prop:d>7',
          icon: Icons.psychology_outlined,
          sort: CardSort.difficulty,
        ),
        (
          id: 'quick-flag',
          name: '红旗重点复习',
          subtitle: '汇总各牌组标有红旗的必背核心卡片',
          query: 'flag:red',
          icon: Icons.flag_outlined,
          sort: CardSort.created,
        ),
        (
          id: 'quick-recent',
          name: '近 7 天新加卡片',
          subtitle: '集中巩固最近一周刚录入的新知识',
          query: 'added:7',
          icon: Icons.new_releases_outlined,
          sort: CardSort.created,
        ),
      ];

  static const _syntaxGuide = <(String token, String desc)>[
    ('tag:标签 / -tag:标签', '包含或排除指定标签（支持层级标签）'),
    ('deck:牌组名', '限定在名称匹配的牌组内检索'),
    ('flag:red / orange / …', '按红、橙、绿、蓝、紫多色旗标筛选'),
    ('is:due / new / leech', '按到期、新卡、反复遗忘、收藏或搁置筛选'),
    ('prop:d>7 / prop:s<10', '按 FSRS 难度或记忆稳定性阈值筛选'),
    ('added:7', '筛选最近 N 天内新建的卡片'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return _SettingsDetail(
      title: '筛选牌组',
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: _GlassToolbar(
            children: [
              IconButton(
                tooltip: '新建筛选牌组',
                icon: const Icon(Icons.add_rounded),
                onPressed: () => _edit(),
              ),
            ],
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _AppearanceHeader(
            '快捷智能组合',
            Icons.auto_awesome_outlined,
            top: 4,
          ),
          _AppearanceCard(
            child: Column(
              children: [
                for (var i = 0; i < _quickPresets.length; i++) ...[
                  if (i > 0) _settingsDivider,
                  Builder(
                    builder: (rowContext) {
                      final p = _quickPresets[i];
                      final deck = FilteredDeck(
                        id: p.id,
                        name: p.name,
                        query: p.query,
                        limit: 30,
                        sort: p.sort,
                        reschedule: false,
                      );
                      final radius = BorderRadius.vertical(
                        top: i == 0 ? const Radius.circular(24) : Radius.zero,
                        bottom: i == _quickPresets.length - 1
                            ? const Radius.circular(24)
                            : Radius.zero,
                      );
                      Widget buildTile({VoidCallback? onTap}) => Material(
                        color: _settingsCard(c),
                        shape: RoundedSuperellipseBorder(borderRadius: radius),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 4,
                          ),
                          leading: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: c.primaryContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              p.icon,
                              size: 20,
                              color: c.onPrimaryContainer,
                            ),
                          ),
                          title: Text(p.name),
                          subtitle: Text(
                            '${p.subtitle}（${p.query}）',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                          onTap: onTap,
                          trailing: IconButton(
                            tooltip: '保存为自定义筛选',
                            icon: Icon(
                              Icons.bookmark_add_outlined,
                              size: 20,
                              color: c.onSurfaceVariant,
                            ),
                            onPressed: () => _edit(
                              FilteredDeck(
                                id: newId(),
                                name: p.name,
                                query: p.query,
                                limit: 30,
                                sort: p.sort,
                                reschedule: false,
                              ),
                            ),
                          ),
                        ),
                      );
                      return buildTile(
                        onTap: () => _start(
                          deck,
                          sourceContext: rowContext,
                          closedRadius: radius,
                          closedSnapshot: buildTile(onTap: () {}),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
          const _AppearanceHeader('我的筛选牌组', Icons.filter_alt_outlined),
          FutureBuilder<List<FilteredDeck>>(
            future: _future,
            builder: (context, snapshot) {
              final items = snapshot.data ?? const <FilteredDeck>[];
              if (items.isEmpty) {
                return _AppearanceCard(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 28,
                    ),
                    child: Column(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: c.secondaryContainer,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.filter_alt_outlined,
                            color: c.onSecondaryContainer,
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          '还没有自定义筛选牌组',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '可直接使用上方快捷组合开刷，或按标签、难度、旗标创建专属复习队列。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.5,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 16),
                        _GlassGooSurface(
                          child: _GlassChoice(
                            label: '新建筛选牌组',
                            icon: Icons.add_rounded,
                            onPressed: () => _edit(),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }
              return _AppearanceCard(
                child: Column(
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) _settingsDivider,
                      Builder(
                        builder: (rowContext) {
                          final item = items[i];
                          final radius = BorderRadius.vertical(
                            top: i == 0
                                ? const Radius.circular(24)
                                : Radius.zero,
                            bottom: i == items.length - 1
                                ? const Radius.circular(24)
                                : Radius.zero,
                          );
                          Widget buildRow({VoidCallback? onTap}) => Material(
                            color: _settingsCard(c),
                            shape: RoundedSuperellipseBorder(
                              borderRadius: radius,
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 6,
                              ),
                              leading: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: item.reschedule
                                      ? c.primaryContainer
                                      : c.secondaryContainer,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  item.reschedule
                                      ? Icons.bolt_rounded
                                      : Icons.filter_list_rounded,
                                  size: 20,
                                  color: item.reschedule
                                      ? c.onPrimaryContainer
                                      : c.onSecondaryContainer,
                                ),
                              ),
                              title: Text(item.name),
                              subtitle: Text(
                                '${item.query.isEmpty ? '全部卡片' : item.query} · 最多 ${item.limit} 张 · ${item.reschedule ? '回写正式排期' : '独立练习'}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: c.onSurfaceVariant,
                                ),
                              ),
                              onTap: onTap,
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: '编辑筛选牌组',
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 20,
                                    ),
                                    onPressed: () => _edit(item),
                                  ),
                                  IconButton(
                                    tooltip: '删除筛选牌组',
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 20,
                                    ),
                                    onPressed: () => _action(context, () async {
                                      final ok = await _confirm(
                                        context,
                                        '删除筛选牌组“${item.name}”？',
                                        '仅删除筛选规则，不会影响原牌组内的任何卡片。',
                                        confirmLabel: '删除',
                                        destructive: true,
                                      );
                                      if (!ok) return;
                                      final store = widget.store;
                                      await store.db.transaction(() async {
                                        await store.clearSetting(
                                          _filteredDeckScopeKey(item.id),
                                        );
                                        await store.deleteFilteredDeck(item.id);
                                      });
                                      if (mounted) setState(_reload);
                                    }),
                                  ),
                                ],
                              ),
                            ),
                          );
                          return buildRow(
                            onTap: () => _start(
                              item,
                              sourceContext: rowContext,
                              closedRadius: radius,
                              closedSnapshot: buildRow(onTap: () {}),
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
          const _AppearanceHeader('组合查询语法速查', Icons.code_rounded),
          _AppearanceCard(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < _syntaxGuide.length; i++) ...[
                    if (i > 0) const Divider(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: ShapeDecoration(
                            color: c.surfaceContainerHighest.withValues(
                              alpha: .7,
                            ),
                            shape: const StadiumBorder(),
                          ),
                          child: Text(
                            _syntaxGuide[i].$1,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: c.onSurface,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                        Text(
                          _syntaxGuide[i].$2,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 动态筛选牌组学习页（支持独立练习或回写正式 FSRS-6 排期）。
class _FilteredStudyPage extends StatefulWidget {
  const _FilteredStudyPage({
    required this.store,
    required this.filteredDeck,
    required this.initialCards,
  });

  final AppStore store;
  final FilteredDeck filteredDeck;
  final List<StudyCard> initialCards;

  @override
  State<_FilteredStudyPage> createState() => _FilteredStudyPageState();
}

class _FilteredStudyPageState extends State<_FilteredStudyPage>
    with WidgetsBindingObserver {
  late final List<StudyCard> _queue = [...widget.initialCards];
  final _answeredIds = <String>{};
  int _completed = 0;
  int _turn = 0;
  bool _revealed = false;
  bool _busy = false;
  RecallGrade? _suggestion;
  bool _hasChoices = false;
  bool _hasMatches = false;
  bool _hasTypes = false;
  var _contentKey = GlobalKey<ContentViewState>();
  final _watch = Stopwatch();
  final _keyboardFocus = FocusNode();
  final _scratchpad = ScratchpadController();
  final _scratchpadOpen = ValueNotifier<bool>(false);
  bool _foreground =
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  StudyCard? get _current => _queue.isEmpty ? null : _queue.first;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _prepareCurrent();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watch.stop();
    _keyboardFocus.dispose();
    _scratchpadOpen.dispose();
    _scratchpad.dispose();
    super.dispose();
  }

  void _syncClock() {
    if (_foreground && !_busy && _current != null) {
      _watch.start();
    } else {
      _watch.stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _contentKey.currentState?.stopAudio();
    _syncClock();
  }

  void _toggleScratchpad() => _scratchpadOpen.value = !_scratchpadOpen.value;

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final grade = switch (key) {
      LogicalKeyboardKey.digit1 ||
      LogicalKeyboardKey.numpad1 => RecallGrade.know,
      LogicalKeyboardKey.digit2 ||
      LogicalKeyboardKey.numpad2 => RecallGrade.vague,
      LogicalKeyboardKey.digit3 ||
      LogicalKeyboardKey.numpad3 => RecallGrade.forgot,
      _ => null,
    };
    final activate =
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    final keyboard = HardwareKeyboard.instance;
    final focus = FocusManager.instance.primaryFocus?.context;
    if ((!activate &&
            grade == null &&
            key != LogicalKeyboardKey.keyD &&
            key != LogicalKeyboardKey.keyR &&
            key != LogicalKeyboardKey.keyH) ||
        (activate && !_keyboardFocus.hasPrimaryFocus) ||
        _current == null ||
        ModalRoute.of(context)?.isCurrent != true ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed ||
        focus?.widget is EditableText ||
        focus?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent || _busy) return KeyEventResult.handled;
    if (key == LogicalKeyboardKey.keyH) {
      return !keyboard.isShiftPressed &&
              !_revealed &&
              _contentKey.currentState?.revealNextHint() == true
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.keyD) {
      _toggleScratchpad();
    } else if (key == LogicalKeyboardKey.keyR) {
      _contentKey.currentState?.replayAudio();
    } else if (_revealed) {
      _grade(grade ?? _suggestion ?? RecallGrade.know);
    } else if (activate) {
      _reveal();
    }
    return KeyEventResult.handled;
  }

  void _prepareCurrent() {
    final c = _current;
    final parsed = c == null ? null : CardSyntaxParser().parse(c.source);
    _hasChoices = parsed != null && parsed.questionChoices.isNotEmpty;
    _hasMatches = parsed != null && parsed.questionMatches.isNotEmpty;
    _hasTypes = parsed != null && parsed.questionTypes.isNotEmpty;
    _revealed = false;
    _suggestion = null;
    _turn++;
    _contentKey = GlobalKey<ContentViewState>();
    _scratchpad.clear();
    if (c == null) _scratchpadOpen.value = false;
    _watch.reset();
    _syncClock();
  }

  Future<void> _editMnemonic(StudyCard card) async {
    if (_busy || _current?.id != card.id) return;
    await _editCardMnemonic(context, widget.store, card, (updated) {
      final index = _queue.indexWhere((item) => item.id == updated.id);
      if (index >= 0) setState(() => _queue[index] = updated);
    });
  }

  void _reveal() {
    if (_busy || _revealed || _current == null) return;
    final content = _contentKey.currentState;
    if ((_hasChoices || _hasMatches || _hasTypes) && content == null) return;
    ChoiceOutcome? choiceOutcome;
    MatchOutcome? matchOutcome;
    var blocked = false;
    if (_hasChoices) {
      choiceOutcome = content!.submitChoices();
      if (choiceOutcome == null) blocked = true;
    }
    if (_hasMatches) {
      matchOutcome = content!.submitMatches();
      if (matchOutcome == null) blocked = true;
    }
    if (blocked) return;
    RecallGrade? sug = choiceOutcome == null
        ? null
        : _choiceGrade(choiceOutcome);
    if (matchOutcome != null) {
      final m = _matchGrade(matchOutcome);
      if (sug == null || m.score < sug.score) sug = m;
    }
    if (_hasTypes) {
      final t = _typeGrade(content!.evaluateQuestionTypes());
      if (t != null && (sug == null || t.score < sug.score)) sug = t;
    }
    setState(() {
      _revealed = true;
      _suggestion = sug;
    });
    if (_hasTypes) _keyboardFocus.requestFocus();
  }

  Future<void> _grade(RecallGrade grade) async {
    final c = _current;
    if (_busy || c == null) return;
    _contentKey.currentState?.stopAudio();
    _watch.stop();
    setState(() => _busy = true);
    try {
      await widget.store.gradeFilteredCard(
        c.id,
        grade,
        reschedule: widget.filteredDeck.reschedule,
        relearning: _answeredIds.contains(c.id),
        elapsedMs: _watch.elapsedMilliseconds,
      );
      if (!mounted) return;
      setState(() {
        _answeredIds.add(c.id);
        final answered = _queue.removeAt(0);
        if (grade == RecallGrade.forgot || grade == RecallGrade.vague) {
          _queue.insert(
            math.min(widget.store.preferences.relearnGap, _queue.length),
            answered,
          );
        } else {
          _completed++;
        }
        _busy = false;
        _prepareCurrent();
      });
    } catch (e, stack) {
      DiagnosticLog.instance.error('筛选牌组评分', e, stack);
      if (mounted) _toast(context, '$e');
    } finally {
      if (mounted && _busy) {
        setState(() => _busy = false);
        _syncClock();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = _current;
    final layout = CardReadingLayout.of(context, widget.store.preferences);
    final c = Theme.of(context).colorScheme;
    final total = widget.initialCards.length;
    final actionStyle = FilledButton.styleFrom(
      shape: const StadiumBorder(),
      minimumSize: const Size(0, 48),
    );
    final page = Scaffold(
      resizeToAvoidBottomInset:
          _hasTypes && !_revealed && ModalRoute.isCurrentOf(context) != false,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        clipBehavior: Clip.none,
        forceMaterialTransparency: true,
        elevation: 0,
        scrolledUnderElevation: 0,
        flexibleSpace: FloatingHeader(
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          overhang: 16,
          child: const SizedBox.expand(),
        ),
        leading: _appearanceBack(context),
        title: Text(
          widget.filteredDeck.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (card != null) ...[
            _GlassToolbar(
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: _scratchpadOpen,
                  builder: (context, open, _) => ScratchpadToggleButton(
                    active: open,
                    controller: _scratchpad,
                    onPressed: _busy ? null : _toggleScratchpad,
                  ),
                ),
                CommonPopupBox(
                  targetBuilder: (open) => IconButton(
                    tooltip: '当前卡片操作',
                    icon: const Icon(Icons.more_horiz_rounded),
                    onPressed: _busy ? null : open,
                  ),
                  popupBuilder: (_) => CommonPopupMenu(
                    items: [_mnemonicMenuItem(card, () => _editMnemonic(card))],
                  ),
                ),
              ],
            ),
            const SizedBox(width: 16),
          ],
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: layout.maxWidth),
            child: card == null
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.check_circle_outline_rounded,
                          size: 56,
                          color: c.primary,
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          '筛选牌组本轮完成',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          widget.filteredDeck.reschedule
                              ? '已完成 $total 张，评分已按 FSRS-6 回写长期排期。'
                              : '已完成 $total 张独立筛选练习，长期排期未改变。',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: c.onSurfaceVariant),
                        ),
                        const SizedBox(height: 24),
                        FilledButton(
                          style: actionStyle,
                          onPressed: () => Navigator.pop(context),
                          child: const Text('返回'),
                        ),
                      ],
                    ),
                  )
                : Column(
                    children: [
                      Padding(
                        padding: layout.progressPadding,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              spacing: 12,
                              runSpacing: 4,
                              children: [
                                _Pill(
                                  widget.filteredDeck.reschedule
                                      ? '正式排期模式'
                                      : '独立练习模式',
                                  icon: widget.filteredDeck.reschedule
                                      ? Icons.bolt_rounded
                                      : Icons.filter_alt_outlined,
                                ),
                                Text(
                                  '$_completed / $total · 剩余 ${_queue.length}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: c.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: layout.gap),
                            _SmoothProgress(
                              value: total == 0 ? 0 : _completed / total,
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ValueListenableBuilder<bool>(
                          valueListenable: _scratchpadOpen,
                          builder: (context, open, child) => ScratchpadOverlay(
                            controller: _scratchpad,
                            active: open,
                            toolbarTop: layout.compact ? 4 : 8,
                            onClose: () => _scratchpadOpen.value = false,
                            child: child!,
                          ),
                          child: AnimatedSwitcher(
                            duration: _duration(context, 240),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            layoutBuilder: (current, previous) => Stack(
                              fit: StackFit.expand,
                              children: [
                                for (final child in previous)
                                  IgnorePointer(
                                    child: ExcludeFocus(child: child),
                                  ),
                                ?current,
                              ],
                            ),
                            child: GestureDetector(
                              key: ValueKey(_turn),
                              behavior: HitTestBehavior.opaque,
                              onTap: _keyboardFocus.requestFocus,
                              child: SingleChildScrollView(
                                padding: layout.pagePadding,
                                child: ReadingCardSurface(
                                  layout: layout,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      ContentView(
                                        key: _contentKey,
                                        source: card.source,
                                        store: widget.store,
                                        revealed: _revealed,
                                        interactive: true,
                                        autoPlay: true,
                                        compact: layout.compact,
                                        showProgressiveHintButton: true,
                                        onTypeSubmitted: _revealed
                                            ? null
                                            : _reveal,
                                      ),
                                      _CardMnemonic(
                                        mnemonic: card.mnemonic,
                                        revealed: _revealed,
                                        onEdit: () => _editMnemonic(card),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: layout.actionPadding,
                        child: _StudyActionSwitcher(
                          revealed: _revealed,
                          reveal: SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              style: actionStyle,
                              onPressed: _reveal,
                              icon: Icon(
                                _hasChoices || _hasMatches
                                    ? Icons.fact_check_outlined
                                    : Icons.visibility_outlined,
                              ),
                              label: Text(
                                _hasChoices || _hasMatches ? '提交答案' : '揭晓答案',
                              ),
                            ),
                          ),
                          rating: Row(
                            children: [
                              for (final (i, g) in _recallChoices.indexed) ...[
                                if (i > 0) const SizedBox(width: 8),
                                Expanded(
                                  child: FilledButton(
                                    style: actionStyle.merge(
                                      FilledButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 14,
                                        ),
                                        backgroundColor: switch (g) {
                                          RecallGrade.forgot =>
                                            c.errorContainer,
                                          RecallGrade.vague =>
                                            c.tertiaryContainer,
                                          _ => c.primaryContainer,
                                        },
                                        foregroundColor: switch (g) {
                                          RecallGrade.forgot =>
                                            c.onErrorContainer,
                                          RecallGrade.vague =>
                                            c.onTertiaryContainer,
                                          _ => c.onPrimaryContainer,
                                        },
                                        side: g == _suggestion
                                            ? BorderSide(
                                                color: switch (g) {
                                                  RecallGrade.forgot =>
                                                    c.onErrorContainer,
                                                  RecallGrade.vague =>
                                                    c.onTertiaryContainer,
                                                  _ => c.onPrimaryContainer,
                                                },
                                                width: 2,
                                              )
                                            : BorderSide.none,
                                      ),
                                    ),
                                    onPressed: _busy ? null : () => _grade(g),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        g.label,
                                        maxLines: 1,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
    return Focus(
      focusNode: _keyboardFocus,
      autofocus: true,
      onKeyEvent: _key,
      child: page,
    );
  }
}

/// 独立持有预设表单控制器生命周期的弹窗，待玻璃退场动画结束后由框架自动 dispose。
class _DeckPresetEditDialog extends StatefulWidget {
  const _DeckPresetEditDialog({this.preset, required this.defaultLimit});
  final DeckPreset? preset;
  final int defaultLimit;

  @override
  State<_DeckPresetEditDialog> createState() => _DeckPresetEditDialogState();
}

class _DeckPresetEditDialogState extends State<_DeckPresetEditDialog> {
  late final _name = TextEditingController(text: widget.preset?.name ?? '');
  late final _newLimit = TextEditingController(
    text: '${widget.preset?.newLimit ?? widget.defaultLimit}',
  );
  late final _reviewLimit = TextEditingController(
    text: '${widget.preset?.reviewLimit ?? ''}',
  );
  late final _maxInterval = TextEditingController(
    text: '${widget.preset?.maxInterval ?? ''}',
  );
  late double _retention =
      widget.preset?.effectiveTargetRetention ?? Fsrs6.targetRetention;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _newLimit.dispose();
    _reviewLimit.dispose();
    _maxInterval.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pct = (_retention * 100).round();
    final preset = widget.preset;
    return GlassAlertDialog(
      title: Text(preset == null ? '新建牌组选项预设' : '编辑选项预设'),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppFormField(
                TextField(
                  controller: _name,
                  contextMenuBuilder: glassTextContextMenuBuilder,
                  decoration: const InputDecoration(
                    labelText: '预设名称',
                    hintText: '如：考研冲刺 / 长期英语',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: AppFormField(
                      showClearButton: false,
                      TextField(
                        controller: _newLimit,
                        keyboardType: TextInputType.number,
                        contextMenuBuilder: glassTextContextMenuBuilder,
                        decoration: const InputDecoration(labelText: '每日新学'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppFormField(
                      showClearButton: false,
                      TextField(
                        controller: _reviewLimit,
                        keyboardType: TextInputType.number,
                        contextMenuBuilder: glassTextContextMenuBuilder,
                        decoration: const InputDecoration(
                          labelText: '每日复习',
                          hintText: '留空不限',
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              AppFormField(
                TextField(
                  controller: _maxInterval,
                  keyboardType: TextInputType.number,
                  contextMenuBuilder: glassTextContextMenuBuilder,
                  decoration: const InputDecoration(
                    labelText: '最大复习间隔（天）',
                    hintText: '留空不限（默认 36500）',
                  ),
                ),
              ),
              _PreferenceSlider(
                padding: const EdgeInsets.only(top: 12),
                title: '目标记忆保留率',
                value: _retention.clamp(
                  Fsrs6.minTargetRetention,
                  Fsrs6.maxTargetRetention,
                ),
                min: Fsrs6.minTargetRetention,
                max: Fsrs6.maxTargetRetention,
                divisions: 27,
                label: '$pct%',
                onChanged: (v) => setState(
                  () => _retention = double.parse(v.toStringAsFixed(2)),
                ),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        _dialogActions(
          context,
          confirmLabel: '保存预设',
          onCancel: () => Navigator.pop(context),
          onConfirm: () {
            final trimmedName = _name.text.trim();
            final n = int.tryParse(_newLimit.text.trim());
            final revRaw = _reviewLimit.text.trim();
            final rev = revRaw.isEmpty ? null : int.tryParse(revRaw);
            final maxRaw = _maxInterval.text.trim();
            final maxInt = maxRaw.isEmpty ? null : int.tryParse(maxRaw);
            if (trimmedName.isEmpty) {
              setState(() => _error = '请填写预设名称');
              return;
            }
            if (n == null || n < 0) {
              setState(() => _error = '每日新学上限须为非负整数');
              return;
            }
            if (revRaw.isNotEmpty && (rev == null || rev < 0)) {
              setState(() => _error = '每日复习上限须为非负整数');
              return;
            }
            if (maxRaw.isNotEmpty &&
                (maxInt == null ||
                    maxInt < Fsrs6.minMaxInterval ||
                    maxInt > Fsrs6.defaultMaxInterval)) {
              setState(() => _error = '最大间隔须在 1–36500 天之间');
              return;
            }
            Navigator.pop(
              context,
              DeckPreset(
                id: preset?.id ?? newId(),
                name: trimmedName,
                newLimit: n,
                reviewLimit: rev,
                targetRetention:
                    (_retention - Fsrs6.targetRetention).abs() < 0.005
                    ? null
                    : _retention,
                maxInterval: maxInt != null && maxInt < Fsrs6.defaultMaxInterval
                    ? maxInt
                    : null,
                params: preset?.params ?? const [],
              ),
            );
          },
        ),
      ],
    );
  }
}

/// 独立持有筛选牌组表单控制器生命周期的弹窗，避免退场动画期提前 dispose。
class _FilteredDeckEditDialog extends StatefulWidget {
  const _FilteredDeckEditDialog({
    this.existing,
    this.initialName,
    this.initialQuery,
    this.initialReschedule,
    this.initialSort,
    this.sourceScopeLabel,
    this.fixedDeckScope = false,
  });
  final FilteredDeck? existing;
  final String? initialName;
  final String? initialQuery;
  final bool? initialReschedule;
  final CardSort? initialSort;
  final String? sourceScopeLabel;
  final bool fixedDeckScope;

  @override
  State<_FilteredDeckEditDialog> createState() =>
      _FilteredDeckEditDialogState();
}

class _FilteredDeckEditDialogState extends State<_FilteredDeckEditDialog> {
  static const _quickTokens = [
    ('is:due', '已到期'),
    ('is:leech', '反复遗忘'),
    ('is:favorite', '已收藏'),
    ('prop:d>7', '高难度'),
    ('flag:red', '红旗'),
    ('added:7', '近7天新增'),
  ];

  late final _name = TextEditingController(
    text: widget.existing?.name ?? widget.initialName ?? '',
  );
  late final _query = TextEditingController(
    text: widget.existing?.query ?? widget.initialQuery ?? 'is:due',
  );
  late final _limit = TextEditingController(
    text: '${widget.existing?.limit ?? 30}',
  );
  late CardSort _sort =
      widget.existing?.sort ?? widget.initialSort ?? CardSort.due;
  late bool _reschedule =
      widget.existing?.reschedule ?? widget.initialReschedule ?? false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _query.dispose();
    _limit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final existing = widget.existing;
    Widget tokenTile(String tok, String label) {
      final parts = searchQueryTokens(_query.text).toList();
      final active = parts.contains(tok);
      return _GlassChoice(
        label: label,
        selected: active,
        compact: true,
        onPressed: () {
          if (active) {
            parts.removeWhere((e) => e == tok);
          } else {
            parts.add(tok);
          }
          _query.text = parts.join(' ');
          _query.selection = TextSelection.collapsed(
            offset: _query.text.length,
          );
          setState(() {});
        },
      );
    }

    return GlassAlertDialog(
      title: Text(existing == null ? '新建筛选牌组' : '编辑筛选牌组'),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 4),
              AppFormField(
                TextField(
                  controller: _name,
                  contextMenuBuilder: glassTextContextMenuBuilder,
                  decoration: const InputDecoration(
                    labelText: '筛选牌组名称',
                    hintText: '如：跨科目高难卡 / 考前红旗汇总',
                  ),
                ),
              ),
              const SizedBox(height: 14),
              AppFormField(
                TextField(
                  controller: _query,
                  minLines: 1,
                  maxLines: 3,
                  contextMenuBuilder: glassTextContextMenuBuilder,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: '查询条件',
                    hintText: '例如：tag:数学 prop:d>7 is:due',
                  ),
                ),
              ),
              if (widget.sourceScopeLabel case final label?)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    widget.fixedDeckScope
                        ? '在「$label」的牌组范围内应用查询条件。'
                        : '沿用「$label」的搜索范围。编辑查询条件后使用新规则。',
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              _GlassGooSurface(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (token, label) in _quickTokens)
                      tokenTile(token, label),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              AppFormField(
                TextField(
                  controller: _limit,
                  keyboardType: TextInputType.number,
                  contextMenuBuilder: glassTextContextMenuBuilder,
                  decoration: const InputDecoration(labelText: '单轮最多抽取（张）'),
                ),
              ),
              const SizedBox(height: 10),
              _AppearanceMenu<CardSort>(
                contentPadding: EdgeInsets.zero,
                title: '抽取排序',
                value: _sort,
                options: {for (final s in CardSort.values) s: s.label},
                onChanged: (v) => setState(() => _sort = v),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '按评分回写长期排期',
                            style: TextStyle(fontSize: 15),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '关闭时仅作独立练习，不影响原排期',
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    CommonSwitch(
                      value: _reschedule,
                      semanticLabel: '按评分回写长期排期',
                      onChanged: (v) => setState(() => _reschedule = v),
                    ),
                  ],
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _error!,
                    style: TextStyle(fontSize: 12, color: colors.error),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        _dialogActions(
          context,
          confirmLabel: '保存',
          onCancel: () => Navigator.pop(context),
          onConfirm: () {
            final trimmedName = _name.text.trim();
            final lim = int.tryParse(_limit.text.trim());
            if (trimmedName.isEmpty) {
              setState(() => _error = '请填写筛选牌组名称');
              return;
            }
            if (lim == null || lim < 1 || lim > 500) {
              setState(() => _error = '抽取数量须在 1–500 之间');
              return;
            }
            Navigator.pop(
              context,
              FilteredDeck(
                id: existing?.id ?? newId(),
                name: trimmedName,
                query: _query.text.trim(),
                limit: lim,
                sort: _sort,
                reschedule: _reschedule,
              ),
            );
          },
        ),
      ],
    );
  }
}

/// 应用内查找与替换弹窗（支持正则、大小写敏感、预览命中数量，执行后可走单步批量撤销）。
Future<int?> _showFindReplaceDialog(
  BuildContext context,
  AppStore store, {
  required String deckId,
  Iterable<String>? cardIds,
}) => showGlassDialog<int>(
  context: context,
  builder: (_) =>
      _FindReplaceDialog(store: store, deckId: deckId, cardIds: cardIds),
);

class _FindReplaceDialog extends StatefulWidget {
  const _FindReplaceDialog({
    required this.store,
    required this.deckId,
    this.cardIds,
  });

  final AppStore store;
  final String deckId;
  final Iterable<String>? cardIds;

  @override
  State<_FindReplaceDialog> createState() => _FindReplaceDialogState();
}

class _FindReplaceDialogState extends State<_FindReplaceDialog> {
  final _findCtrl = TextEditingController();
  final _replaceCtrl = TextEditingController();
  bool _regex = false;
  bool _caseSensitive = false;
  bool _busy = false;
  ({List<CardContentUpdate> updates, int matchCount})? _preview;
  String? _error;

  @override
  void dispose() {
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    super.dispose();
  }

  Future<void> _runPreview() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await widget.store.previewFindReplace(
        widget.deckId,
        find: _findCtrl.text,
        replace: _replaceCtrl.text,
        regex: _regex,
        caseSensitive: _caseSensitive,
        cardIds: widget.cardIds,
      );
      if (!mounted) return;
      setState(() {
        _preview = res;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '表达式无效：$e';
        _preview = null;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return GlassAlertDialog(
      title: Text(widget.cardIds == null ? '牌组查找与替换' : '所选卡片查找与替换'),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppFormField(
                TextField(
                  controller: _findCtrl,
                  contextMenuBuilder: glassTextContextMenuBuilder,
                  onChanged: (_) => setState(() => _preview = null),
                  decoration: const InputDecoration(
                    labelText: '查找内容',
                    hintText: '输入要替换的文字或正则',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              AppFormField(
                TextField(
                  controller: _replaceCtrl,
                  contextMenuBuilder: glassTextContextMenuBuilder,
                  onChanged: (_) => setState(() => _preview = null),
                  decoration: const InputDecoration(
                    labelText: '替换为',
                    hintText: '留空表示删除命中内容',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('使用正则表达式', style: TextStyle(fontSize: 15)),
                    ),
                    CommonSwitch(
                      value: _regex,
                      semanticLabel: '使用正则表达式',
                      onChanged: (v) => setState(() {
                        _regex = v;
                        _preview = null;
                      }),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('区分大小写', style: TextStyle(fontSize: 15)),
                    ),
                    CommonSwitch(
                      value: _caseSensitive,
                      semanticLabel: '区分大小写',
                      onChanged: (v) => setState(() {
                        _caseSensitive = v;
                        _preview = null;
                      }),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.tonalIcon(
                style:
                    FilledButton.styleFrom(
                      shape: const StadiumBorder(),
                      minimumSize: const Size(0, 48),
                      backgroundColor: LiquidGlassScope.of(context)
                          ? glassFillOf(colors)
                          : null,
                      foregroundColor: colors.onSurface,
                    ).merge(
                      LiquidGlassScope.of(context)
                          ? ElasticPress.buttonStyle
                          : null,
                    ),
                onPressed: _busy || _findCtrl.text.isEmpty ? null : _runPreview,
                icon: const Icon(Icons.search_rounded),
                label: const Text('预览命中结果'),
              ),
              if (_preview != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    _preview!.updates.isEmpty
                        ? '未找到需要替换的卡片。'
                        : '将在 ${_preview!.updates.length} 张卡片中替换 ${_preview!.matchCount} 处，学习记录完整保留（可在“用表格修订卡片”页撤销）。',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        _dialogActions(
          context,
          confirmLabel: _preview == null
              ? '请先预览'
              : '替换 ${_preview!.updates.length} 张',
          onCancel: _busy ? null : () => Navigator.pop(context),
          onConfirm: _busy || _preview == null || _preview!.updates.isEmpty
              ? null
              : () async {
                  setState(() {
                    _busy = true;
                    _error = null;
                  });
                  try {
                    final n = await widget.store.applyCardUpdates(
                      widget.deckId,
                      _preview!.updates,
                    );
                    if (mounted && context.mounted) {
                      Navigator.pop(context, n);
                    }
                  } catch (e) {
                    if (mounted) {
                      setState(() {
                        _busy = false;
                        _error = '替换失败：$e';
                      });
                    }
                  }
                },
        ),
      ],
    );
  }
}

/// 牌组库内查重与合并页。
class _DuplicateFinderPage extends StatefulWidget {
  const _DuplicateFinderPage({required this.store, required this.deck});
  final AppStore store;
  final DeckData deck;

  @override
  State<_DuplicateFinderPage> createState() => _DuplicateFinderPageState();
}

class _DuplicateFinderPageState extends State<_DuplicateFinderPage> {
  Future<List<List<StudyCard>>>? _future;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _future = widget.store.findDeckDuplicates(widget.deck.id);
  }

  Future<void> _merge(StudyCard keeper, List<StudyCard> group) =>
      _action(context, () async {
        final others = group.where((card) => card.id != keeper.id).toList();
        final confirmed = await showGlassDialog<bool>(
          context: context,
          builder: (dialogContext) => GlassAlertDialog(
            title: const Text('确认合并重复卡片'),
            content: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(dialogContext).height * .45,
                maxWidth: 360,
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('保留'),
                    SelectableText(
                      keeper.source,
                      contextMenuBuilder: glassTextContextMenuBuilder,
                    ),
                    const Divider(),
                    Text('删除以下 ${others.length} 张卡片及其学习记录'),
                    for (final card in others) ...[
                      const SizedBox(height: 8),
                      SelectableText(
                        card.source,
                        contextMenuBuilder: glassTextContextMenuBuilder,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              _dialogActions(
                dialogContext,
                confirmLabel: '确认合并',
                destructive: true,
                onCancel: () => Navigator.pop(dialogContext),
                onConfirm: () => Navigator.pop(dialogContext, true),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
        final removed = await widget.store.mergeDuplicateGroup(
          keeper.id,
          others.map((card) => card.id),
          expectedSources: {for (final card in group) card.id: card.source},
        );
        if (!mounted) return;
        setState(_reload);
        _toast(context, '已合并标签并删除 $removed 张重复卡');
      });

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return _SettingsDetail(
      title: '查找重复卡片',
      child: FutureBuilder<List<List<StudyCard>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(
              child: AppProgress(CircularProgressIndicator()),
            );
          }
          final groups = snapshot.data ?? const <List<StudyCard>>[];
          if (groups.isEmpty) {
            return _AppearanceCard(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Icon(Icons.verified_outlined, size: 40, color: c.primary),
                    const SizedBox(height: 12),
                    Text(
                      '「${widget.deck.name}」中没有检测到重复题面的卡片。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _settingsFootnote(
                context,
                '共发现 ${groups.length} 组题面相同的重复卡片。点击“保留此卡并合并”会把同组其他卡的标签与收藏合并到该卡并删除其余重复项。',
              ),
              const SizedBox(height: 14),
              for (var g = 0; g < groups.length; g++) ...[
                if (g > 0) const SizedBox(height: 12),
                _AppearanceCard(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '重复组 ${g + 1} · 共 ${groups[g].length} 张',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c.primary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final (idx, item) in groups[g].indexed) ...[
                          if (idx > 0) const Divider(height: 14),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                _short(item.source, 90),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${item.planLabel}${item.firstLearned != null ? ' · 已学' : ' · 新卡'}${item.tags.isEmpty ? '' : ' · ${item.tags.join('、')}'}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: c.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: _GlassGooSurface(
                                  child: _GlassChoice(
                                    compact: true,
                                    label: '保留此卡并合并',
                                    onPressed: () => _merge(item, groups[g]),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
