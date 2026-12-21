part of 'app.dart';

class _DeckToolsSliver extends SingleChildRenderObjectWidget {
  const _DeckToolsSliver({
    super.key,
    required this.vsync,
    required this.snapConfiguration,
    required super.child,
  });

  final TickerProvider vsync;
  final FloatingHeaderSnapConfiguration snapConfiguration;

  @override
  _RenderDeckToolsSliver createRenderObject(BuildContext context) =>
      _RenderDeckToolsSliver(vsync, snapConfiguration);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderDeckToolsSliver renderObject,
  ) {
    renderObject
      ..vsync = vsync
      ..snapConfiguration = snapConfiguration;
  }
}

class _RenderDeckToolsSliver extends RenderSliverFloatingPersistentHeader {
  _RenderDeckToolsSliver(
    TickerProvider vsync,
    FloatingHeaderSnapConfiguration snap,
  ) : super(
        vsync: vsync,
        snapConfiguration: snap,
        showOnScreenConfiguration: null,
      );

  @override
  double get minExtent => maxExtent;
  @override
  double get maxExtent => childExtent;

  @override
  void performLayout() {
    // 工具区由内容决定高度，整块平移，不能在收起时压缩内部控件。
    child!.layout(constraints.asBoxConstraints(), parentUsesSize: true);
    super.performLayout();
  }

  @override
  void layoutChild(
    double scrollOffset,
    double maxExtent, {
    bool overlapsContent = false,
  }) {
    // 已在 performLayout 中完成自然高度的布局，复用本次测量。
  }
}

/// 牌组列表单行预览跨页有界 LRU 缓存与共享解析器：
/// 1. 退出再进牌组免重复解析；
/// 2. 纯文本问答卡走零 AST 极速切分通道，不挤占富文本 AST 缓存。
final _deckPreviewParser = CardSyntaxParser();
final _deckFastAnswerSepRe = RegExp(r'^---[ \t]*\r?$', multiLine: true);
final _deckPreviewLru =
    <String, ({String source, String question, String answer})>{};
const _deckPreviewLruCap = 1200;

({String question, String answer}) _resolveDeckCardPreview(StudyCard card) {
  final hit = _deckPreviewLru.remove(card.id);
  if (hit != null &&
      (identical(hit.source, card.source) || hit.source == card.source)) {
    _deckPreviewLru[card.id] = hit;
    return (question: hit.question, answer: hit.answer);
  }
  final String question;
  final String rawAnswer;
  final src = card.source;
  if (!_deckPreviewParser.hasRichSyntax(src)) {
    final sep = _deckFastAnswerSepRe.firstMatch(src);
    if (sep == null) {
      question = src.replaceAll(_whitespacePattern, ' ').trim();
      rawAnswer = '';
    } else {
      question = src
          .substring(0, sep.start)
          .replaceAll(_whitespacePattern, ' ')
          .trim();
      rawAnswer = src
          .substring(sep.end)
          .replaceAll(_whitespacePattern, ' ')
          .trim();
    }
  } else {
    final parsed = _deckPreviewParser.parse(src);
    question = parsed.questionText.replaceAll(_whitespacePattern, ' ').trim();
    rawAnswer = parsed.answerText.replaceAll(_whitespacePattern, ' ').trim();
  }
  final answer = rawAnswer.length > 140
      ? () {
          final chars = rawAnswer.characters;
          return chars.length > 140 ? '${chars.take(140)}…' : rawAnswer;
        }()
      : rawAnswer;
  _deckPreviewLru[card.id] = (source: src, question: question, answer: answer);
  if (_deckPreviewLru.length > _deckPreviewLruCap) {
    _deckPreviewLru.remove(_deckPreviewLru.keys.first);
  }
  return (question: question, answer: answer);
}

/// 缓存筛选栏按钮测量宽度，避免勾选卡片/切换态/滚动重建时重复创建并排版 TextPainter。
final _filterBarWidthsCache = <Object, List<double>>{};
const _filterBarWidthsCacheCap = 24;

/// 固定标签完整显示，章节与标签菜单保留稳定宽度；窄屏和大字号可横向浏览。
class _DeckFilterBar extends StatelessWidget {
  const _DeckFilterBar({
    required this.children,
    this.clear,
    this.padding = EdgeInsets.zero,
    this.backgroundColor,
  });

  final List<Widget> children;
  final Widget? clear;
  final EdgeInsetsGeometry padding;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final direction = Directionality.of(context);
      final scaler = MediaQuery.textScalerOf(context);
      final resolvedPadding = padding.resolve(direction);
      final availableWidth = math.max(
        0.0,
        constraints.maxWidth - resolvedPadding.horizontal,
      );
      final style = Theme.of(context).textTheme.labelLarge
          ?.merge(TextButtonTheme.of(context).style?.textStyle?.resolve({}));
      final sigBuf = StringBuffer();
      for (final child in children) {
        if (child is _GlassChoice) {
          sigBuf
            ..write('C:')
            ..write(child.compact ? '1' : '0')
            ..write(child.icon == null ? '0' : '1')
            ..write(':')
            ..write(child.label)
            ..write('|');
        } else if (child is _ActionMenu<dynamic>) {
          sigBuf
            ..write('M:')
            ..write(child.compact ? '1' : '0')
            ..write('|');
        } else {
          sigBuf.write('O|');
        }
      }
      final cacheKey = (
        direction,
        scaler.scale(14.0),
        style?.fontSize,
        style?.fontWeight,
        style?.fontFamily,
        style?.letterSpacing,
        sigBuf.toString(),
      );
      var widths = _filterBarWidthsCache.remove(cacheKey);
      if (widths != null) {
        _filterBarWidthsCache[cacheKey] = widths;
      } else {
        final painter = TextPainter(
          textDirection: direction,
          textScaler: scaler,
          maxLines: 1,
        );
        double measure(String text) {
          painter.text = TextSpan(text: text, style: style);
          painter.layout();
          return painter.width.ceilToDouble();
        }

        // 下拉菜单沿用固定 3 字样本宽度，避免选成长名称时挤动相邻入口，也确保中文不截断成空白。
        final choiceMinWidth = math.max(66.0, measure('收藏') + 40.0);
        final menuSample = measure('未分类');
        widths = List<double>.generate(children.length, (i) {
          final child = children[i];
          if (child is _GlassChoice) {
            final paddingWidth = child.compact ? 16.0 : 32.0;
            final iconWidth = child.icon == null
                ? 0.0
                : (child.compact ? 22.0 : 26.0);
            return math.max(
              choiceMinWidth,
              measure(child.label) + iconWidth + paddingWidth + 2.0,
            );
          }
          if (child is _ActionMenu<dynamic>) {
            final chrome = child.compact ? 34.0 : 48.0;
            return math.max(74.0, menuSample + chrome);
          }
          return math.max(74.0, menuSample + 34.0);
        });
        painter.dispose();
        _filterBarWidthsCache[cacheKey] = widths;
        if (_filterBarWidthsCache.length > _filterBarWidthsCacheCap) {
          _filterBarWidthsCache.remove(_filterBarWidthsCache.keys.first);
        }
      }
      final extra = math.max(
        0.0,
        (availableWidth -
                8 * (children.length - 1) -
                widths.fold(0.0, (a, b) => a + b)) /
            children.length,
      );
      return _HorizontalGlassScroll(
        backgroundColor:
            backgroundColor ?? Theme.of(context).scaffoldBackgroundColor,
        padding: resolvedPadding,
        child: _GlassGooSurface(
          enabled: children.length + (clear == null ? 0 : 1) <= 6,
          child: Row(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                SizedBox(
                  width: math.max(
                    widths[i],
                    math.min(140.0, widths[i] + extra),
                  ),
                  child: children[i],
                ),
              ],
              if (clear != null) ...[const SizedBox(width: 8), clear!],
            ],
          ),
        ),
      );
    },
  );
}

/// 所有加入计划的入口共用到期提示；取消时不修改卡片。
Future<int?> _chooseEnrollmentSpread(
  BuildContext context,
  AppStore store,
  List<String> ids,
) async {
  final overdue = await store.overdueOutsidePlan(ids);
  if (!context.mounted) return null;
  if (overdue.isEmpty) return 0;
  return showGlassDialog<int>(
    context: context,
    builder: (c) => GlassAlertDialog(
      title: Text('${overdue.length} 张卡片已经到期'),
      content: const Text(
        '这些卡片在“暂停”或“未加入”期间到期。分散到之后几天，可以避免今天的复习量突然增加；复习间隔仍按上次复习计算。',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
        TextButton(
          onPressed: () => Navigator.pop(c, 0),
          child: const Text('今天全部复习'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, 7),
          child: const Text('分散到 7 天'),
        ),
      ],
    ),
  );
}

class _DeckPage extends StatefulWidget {
  const _DeckPage({
    super.key,
    required this.store,
    required this.deckId,
    this.initialDeck,
    this.initialCounts,
    this.embedded = false,
    this.onClose,
  });
  final AppStore store;
  final String deckId;
  final DeckData? initialDeck;
  final Map<String, int>? initialCounts;
  final bool embedded;
  final VoidCallback? onClose;
  @override
  State<_DeckPage> createState() => _DeckPageState();
}

class _DeckPageState extends State<_DeckPage> with TickerProviderStateMixin {
  String _search = '';
  String? _chapter, _plan, _tag, _focus;
  int? _flag;
  CardSort _sort = CardSort.original;
  final _selected = <String>{};
  int _lastSelectedCount = 0;
  List<String> _pendingEnrollIds = const [];
  final _scroll = ScrollController();
  final _listKey = GlobalKey();
  final _rowsKey = GlobalKey();
  final _toolsKey = GlobalKey();
  final _batchProgressKey = GlobalKey<_GlassProgressButtonState>();
  final _enrollProgressKey = GlobalKey<_GlassProgressButtonState>();
  bool _checkingEnroll = false;
  bool _toolsDragging = false;
  bool _toolsOverflow = false;
  Timer? _selectionTimer;
  int? _selectionPointer;
  int? _selectionAnchor;
  int? _selectionEnd;
  Offset? _selectionPosition;
  Set<String> _selectionBefore = {};
  bool _selectionValue = true;
  List<StudyCard> _cards = [];
  DeckData? _deck;
  List<String> _tags = [];
  List<({String tag, String label, int depth})> _tagMenuItems = const [];
  int? _tagsRevision;
  bool _loading = false, _more = true;
  bool _enrolling = false;
  Future<void>? _refreshing;
  int _generation = 0;
  int? _total;
  Map<String, int>? _counts;
  Timer? _searchTimer;
  bool _filtering = false;
  late final _resultsFade = AnimationController(vsync: this, value: 1);
  @override
  void initState() {
    super.initState();
    // 首帧同步复用调用方与 AppStore 已预热的牌组元数据、计数、排序与标签，避免进入瞬间白屏或数字闪烁。
    _deck = widget.initialDeck ?? widget.store.cachedDeck(widget.deckId);
    _counts = widget.initialCounts ?? widget.store.cachedCounts(widget.deckId);
    _total = _counts?['total'];
    _sort = widget.store.cachedCardSort(widget.deckId) ?? CardSort.original;
    final cachedTags = widget.store.cachedTags(widget.deckId);
    if (cachedTags != null) {
      _tags = cachedTags;
      _tagMenuItems = buildHierarchicalTagMenu(cachedTags);
      _tagsRevision = widget.store.revision;
    }
    widget.store.dataRevision.addListener(_refresh);
    _refresh();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 480) _loadMore();
    });
  }

  @override
  void dispose() {
    _endSelection();
    _searchTimer?.cancel();
    widget.store.dataRevision.removeListener(_refresh);
    _scroll.dispose();
    _resultsFade.dispose();
    super.dispose();
  }

  void _refresh() {
    _endSelection();
    _generation++;
    if (_filtering) _resultsFade.stop();
    _loading = false;
    _refreshing = _loadMore(replace: true);
  }

  Future<void> _loadTagsDeferred(int revision) async {
    try {
      final tags = await widget.store.tags(widget.deckId);
      if (!mounted || widget.store.revision != revision) return;
      _tagsRevision = revision;
      if (!listEquals(tags, _tags)) {
        setState(() {
          _tags = tags;
          _tagMenuItems = buildHierarchicalTagMenu(tags);
        });
      }
    } catch (_) {
      // 标签筛选加载失败不阻断卡片浏览。
    }
  }

  Future<void> _loadMore({bool replace = false}) async {
    if (_loading || (!replace && !_more)) return;
    final gen = _generation;
    // 首次进入只取 40 张即可铺满 2~3 屏，减轻跨 Isolate 反序列化与首帧构建负担；后续滚动按 60 张续载。
    final limit = replace
        ? (_cards.isEmpty ? 40 : math.max(60, _cards.length))
        : 60;
    _loading = true;
    try {
      final sort =
          widget.store.cachedCardSort(widget.deckId) ??
          await widget.store.cardSort(widget.deckId);
      if (!mounted || gen != _generation) return;
      final revision = widget.store.revision;
      // 并行取卡片、牌组信息与牌组计数（其中已预热的 deck/counts 直接零 SQL 命中内存缓存）；
      // 耗时最重的 tags 扫描移出首屏主路径，改为异步独立回填，彻底消除首次进牌组阻塞。
      final cardsFuture = widget.store.cards(
        deckId: widget.deckId,
        search: _search,
        chapter: _chapter,
        plan: _plan,
        tag: _tag,
        focus: _focus,
        flag: _flag,
        sort: sort,
        offset: replace ? 0 : _cards.length,
        limit: limit,
      );
      final deckFuture = replace
          ? widget.store.deck(widget.deckId)
          : Future<DeckData?>.value(_deck);
      final countsFuture = replace
          ? widget.store.counts(widget.deckId)
          : Future<Map<String, int>?>.value(_counts);
      final stage = await Future.wait<Object?>([
        cardsFuture,
        deckFuture,
        countsFuture,
      ]);
      if (!mounted || gen != _generation) return;
      final values = stage[0]! as List<StudyCard>;
      final deck = stage[1] as DeckData?;
      final counts = stage[2] as Map<String, int>?;
      // 首次查询不足一页时已经知道总数，避免为同一筛选再扫一次全库；
      // 满页时 cardCount 对无筛选单牌组也会直接命中 countsByDeck 内存缓存。
      final total = !replace
          ? _total
          : values.length < limit
          ? values.length
          : await widget.store.cardCount(
              deckId: widget.deckId,
              search: _search,
              chapter: _chapter,
              plan: _plan,
              tag: _tag,
              focus: _focus,
              flag: _flag,
            );
      if (!mounted || gen != _generation) return;
      final cachedTags = widget.store.cachedTags(widget.deckId);
      final filtering = replace && _filtering;
      if (filtering) {
        await _resultsFade
            .animateTo(
              0,
              duration: _duration(context, 100),
              curve: Curves.easeInCubic,
            )
            .orCancel;
      }
      if (mounted && gen == _generation) {
        setState(() {
          _cards = replace ? values : [..._cards, ...values];
          _more =
              values.length == limit &&
              (total == null || _cards.length < total);
          _total = total;
          _counts = counts;
          _deck = deck;
          if (cachedTags != null) {
            if (!listEquals(cachedTags, _tags)) {
              _tags = cachedTags;
              _tagMenuItems = buildHierarchicalTagMenu(cachedTags);
            }
            _tagsRevision = revision;
          }
          _sort = sort;
          _loading = false;
          _filtering = false;
        });
        if (cachedTags == null && _tagsRevision != revision) {
          unawaited(_loadTagsDeferred(revision));
        }
        if (filtering) {
          _scroll.jumpTo(0);
          _resultsFade.animateTo(
            1,
            duration: _duration(context, 220),
            curve: Curves.easeOutCubic,
          );
        }
      }
    } on TickerCanceled {
      // 新筛选接手当前透明度，或页面已离开。
    } catch (e, stack) {
      DiagnosticLog.instance.error('加载牌组卡片', e, stack);
      if (mounted && gen == _generation) {
        setState(() {
          _loading = false;
          _filtering = false;
        });
        _resultsFade.animateTo(1, duration: _duration(context, 220));
        _toast(context, '$e');
      }
    }
  }

  void _filter(VoidCallback update) {
    if (_enrolling) return;
    _searchTimer?.cancel();
    setState(() {
      update();
      _filtering = true;
    });
    _refresh();
  }

  /// 输入时稍等片刻再查询，连续打字不会每个字母都重排一次列表；清空时立即响应。
  void _searchChanged(String value) {
    final query = value.trim();
    _searchTimer?.cancel();
    if (query == _search) return;
    if (query.isEmpty) {
      _filter(() => _search = '');
      return;
    }
    _searchTimer = Timer(
      const Duration(milliseconds: 220),
      () => _filter(() => _search = query),
    );
  }

  bool get _filtered =>
      _search.isNotEmpty ||
      _chapter != null ||
      _plan != null ||
      _tag != null ||
      _focus != null ||
      _flag != null;

  Widget _filteredStudyActions(DeckData deck) {
    final search = _search;
    final chapter = _chapter;
    final plan = _plan;
    final tag = _tag;
    final focus = _focus;
    final flag = _flag;
    final sort = _sort;
    final count = _total ?? _cards.length;
    final query = [
      'deck:${quoteSearchValue(deck.name)}',
      if (tag != null) 'tag:${quoteSearchValue(tag)}',
      if (chapter != null && chapter.isNotEmpty)
        'chapter:${quoteSearchValue(chapter)}',
      if (flag != null) 'flag:$flag',
      if (plan != null) 'is:$plan',
      if (focus == 'favorite' || focus == 'leech') 'is:$focus',
      if (search.isNotEmpty) _searchQueryText(search),
    ].join(' ');
    return _SearchStudyActions(
      key: ValueKey((search, chapter, plan, tag, focus, flag)),
      store: widget.store,
      name: '${deck.name} · 筛选练习',
      query: query,
      count: count,
      sort: sort,
      scope: {
        'label': focus == 'difficult' ? '${deck.name} · 难卡' : deck.name,
        'deckId': deck.id,
        'search': search,
        'chapter': chapter,
        'plan': plan,
        'tag': tag,
        'focus': focus,
        'flag': flag,
      },
      loadCards: () => widget.store.cards(
        deckId: deck.id,
        search: search,
        chapter: chapter,
        plan: plan,
        tag: tag,
        focus: focus,
        flag: flag,
        sort: sort,
        limit: count,
      ),
    );
  }

  void _clearFilters() => _filter(() {
    _chapter = null;
    _plan = null;
    _tag = null;
    _focus = null;
    _flag = null;
  });

  double get _rowExtent =>
      math.max(56, MediaQuery.textScalerOf(context).scale(14) * 1.4 + 20);

  _RenderDeckToolsSliver? get _toolsRenderer =>
      _toolsKey.currentContext?.findRenderObject() as _RenderDeckToolsSliver?;

  bool _toolsScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    final direction = _scroll.position.userScrollDirection;
    if (notification is ScrollStartNotification) {
      _toolsDragging = notification.dragDetails != null;
      _toolsRenderer?.maybeStopSnapAnimation(direction);
    } else if (notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle) {
      _toolsRenderer?.updateScrollStartDirection(notification.direction);
    } else if (notification is ScrollEndNotification) {
      // 滚轮每一格都会发出结束通知，仅触摸拖动结束后才自动停靠。
      if (_toolsDragging) _toolsRenderer?.maybeStartSnapAnimation(direction);
      _toolsDragging = false;
    }
    return false;
  }

  void _beginSelection(int index, Offset position) {
    _selectionTimer?.cancel();
    _selectionAnchor = index;
    _selectionEnd = null;
    _selectionPosition = position;
    _selectionBefore = Set.of(_selected);
    _selectionValue = !_selected.contains(_cards[index].id);
    _paintSelection();
    _selectionTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final listContext = _listKey.currentContext;
      final box = listContext?.findRenderObject() as RenderBox?;
      final position = _selectionPosition;
      if (box == null ||
          listContext == null ||
          position == null ||
          !_scroll.hasClients) {
        return;
      }
      final y = box.globalToLocal(position).dy;
      const edge = 40.0;
      final padding = MediaQuery.paddingOf(listContext);
      // extendBodyBehindAppBar 已将顶栏高度计入列表的 padding.top，避免重复叠加。
      final topEdge = padding.top + edge;
      final bottomEdge = padding.bottom + edge;
      final speed = y < topEdge
          ? -10 * ((topEdge - y) / edge).clamp(0.0, 1.0)
          : y > box.size.height - bottomEdge
          ? 10 * ((y - (box.size.height - bottomEdge)) / edge).clamp(0.0, 1.0)
          : 0.0;
      if (speed == 0) return;
      final offset = (_scroll.offset + speed).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      if (offset != _scroll.offset) {
        _scroll.jumpTo(offset);
        _paintSelection();
      }
    });
  }

  void _paintSelection() {
    final anchor = _selectionAnchor;
    final position = _selectionPosition;
    final box = _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (anchor == null || position == null || box == null || _cards.isEmpty) {
      return;
    }
    final rows = _rowsKey.currentContext?.findRenderObject() as RenderSliver?;
    if (rows == null) return;
    // 使用卡片 sliver 的实际坐标，浮动工具区显露时也不会选错行。
    final local = MatrixUtils.transformPoint(
      Matrix4.inverted(rows.getTransformTo(null)),
      position,
    );
    final index = ((local.dy + rows.constraints.scrollOffset) / _rowExtent)
        .floor()
        .clamp(0, _cards.length - 1);
    if (_selectionEnd == index) return;
    _selectionEnd = index;
    AppHaptics.selection(context);
    final range = _cards
        .sublist(math.min(anchor, index), math.max(anchor, index) + 1)
        .map((card) => card.id);
    setState(() {
      _selected
        ..clear()
        ..addAll(_selectionBefore);
      if (_selectionValue) {
        _selected.addAll(range);
      } else {
        _selected.removeAll(range);
      }
    });
  }

  void _endSelection() {
    _selectionTimer?.cancel();
    _selectionTimer = null;
    _selectionPointer = null;
    _selectionAnchor = null;
    _selectionEnd = null;
    _selectionPosition = null;
    _selectionBefore = {};
  }

  Future<void> _batch(String operation) async {
    final ids = _selected.toList();
    await _action(context, () async {
      late Future<void> Function() action;
      if (operation == 'delete') {
        if (!await _confirm(
          context,
          '删除 ${ids.length} 张卡片？',
          '这些卡片及其学习记录将被删除。',
        )) {
          return;
        }
        action = () => widget.store.deleteCards(ids);
      } else if (operation == 'move' || operation == 'shareDeck') {
        final others = (await widget.store.decks())
            .where((d) => d.id != widget.deckId)
            .toList();
        if (!mounted) return;
        final isShare = operation == 'shareDeck';
        final id = await showGlassDialog<String>(
          context: context,
          builder: (c) => GlassAlertDialog(
            title: Text(isShare ? '共享到牌组' : '移动到牌组'),
            content: SizedBox(
              width: 320,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(c).height * .45,
                ),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (others.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('还没有其他牌组。先新建一个，再把卡片关联过去。'),
                      )
                    else
                      ...others.map(
                        (d) => ListTile(
                          title: Text(d.name),
                          onTap: () => Navigator.pop(c, d.id),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('取消'),
              ),
            ],
          ),
        );
        if (id == null) return;
        action = isShare
            ? () async {
                final n = await widget.store.shareCardsToDeck(ids, id);
                if (mounted) _toast(context, '已共享 $n 张卡片到目标牌组（共用同一记忆进度）');
              }
            : () => widget.store.moveCards(
                ids,
                fromDeckId: widget.deckId,
                toDeckId: id,
              );
      } else if (operation == 'flag') {
        final flag = await _pickCardFlag(context);
        if (flag == null) return;
        action = () => widget.store.setCardFlag(ids, flag);
      } else if (operation == 'reverse') {
        action = () async {
          final created = await widget.store.createReverseCards(ids);
          if (mounted) {
            _toast(
              context,
              created > 0
                  ? '已为 $created 张问答卡生成反向卡（已关联为同源兄弟卡）'
                  : '所选卡片中没有可互换正反面的问答卡（需含 --- 分隔线）',
            );
          }
        };
      } else if (operation == 'splitSubcards') {
        action = () async {
          final res = await widget.store.splitCardsIntoSubcards(ids);
          if (mounted) {
            _toast(
              context,
              res.createdSubcards > 0
                  ? '已将 ${res.sourceCards} 张卡拆分为 ${res.createdSubcards} 张独立排期子卡'
                  : '所选卡片中没有包含 2 组及以上的挖空或图片遮挡',
            );
          }
        };
      } else if (operation == 'findReplace') {
        final replaced = await _showFindReplaceDialog(
          context,
          widget.store,
          deckId: widget.deckId,
          cardIds: ids,
        );
        if (replaced == null || !mounted) return;
        _toast(context, '已替换 $replaced 张卡片内容');
        setState(() => _selected.clear());
        return;
      } else if (operation == 'addTags' || operation == 'removeTags') {
        final value = await _textPrompt(
          context,
          operation == 'addTags' ? '批量添加标签' : '批量移除标签',
          hint: '用逗号分隔；只修改填写的标签',
        );
        if (value == null || value.trim().isEmpty) return;
        final tags = value.split(RegExp('[,，]'));
        action = () async {
          await widget.store.editTags(
            ids,
            add: operation == 'addTags' ? tags : const [],
            remove: operation == 'removeTags' ? tags : const [],
          );
        };
      } else if (operation == 'reschedule') {
        final due = await _pickRescheduleDate(context, count: ids.length);
        if (due == null) return;
        action = () => widget.store.rescheduleCards(ids, due);
      } else if (operation == 'reset') {
        if (!await _confirm(
          context,
          '重置 ${ids.length} 张卡片的学习进度？',
          '这些卡片将恢复为未学习的新卡状态，后续按新卡重新排期；历史累计学习时间与次数仍会保留。',
          confirmLabel: '重置进度',
          destructive: true,
        )) {
          return;
        }
        action = () => widget.store.resetCardsProgress(ids);
      } else if (operation == 'chapter') {
        final chapter = await _textPrompt(context, '移动到章节', hint: '留空表示未分类');
        if (chapter == null) return;
        action = () async {
          final currentDeck = _deck;
          if (currentDeck != null &&
              chapter.isNotEmpty &&
              !currentDeck.chapters.contains(chapter)) {
            await widget.store.putDeck(
              DeckData.fromJson({
                ...currentDeck.toJson(),
                'chapters': [...currentDeck.chapters, chapter],
              }),
            );
          }
          await widget.store.bulkUpdate(ids, {'chapter': chapter});
        };
      } else {
        action = () => widget.store.bulkUpdate(ids, {'plan': operation});
      }
      if (!mounted) return;
      // 菜单在回到圆形入口后才调用此回调，随后由入口接续加载和完成动画。
      final progressState = _batchProgressKey.currentState;
      if (progressState != null) {
        await progressState.run(() => _applySelection(action));
      } else {
        await _applySelection(action);
      }
    });
  }

  /// 暂停或移出期间已到期的卡片，恢复时可以分几天回到任务，避免一次压到今天。
  Future<void> _enroll() async {
    if (_checkingEnroll) return;
    _checkingEnroll = true;
    try {
      await _action(context, _confirmEnroll);
    } finally {
      _checkingEnroll = false;
    }
  }

  Future<void> _confirmEnroll() async {
    final ids = _selected.toList();
    _pendingEnrollIds = ids;
    final spreadDays = await _chooseEnrollmentSpread(
      context,
      widget.store,
      ids,
    );
    if (!mounted || spreadDays == null) return;
    final enrollState = _enrollProgressKey.currentState;
    if (enrollState != null) {
      await enrollState.run(
        () => _applySelection(
          () => widget.store.enroll(ids, spreadDays: spreadDays),
        ),
      );
    } else {
      await _applySelection(
        () => widget.store.enroll(ids, spreadDays: spreadDays),
      );
    }
  }

  Future<bool> _applySelection(Future<void> Function() action) async {
    _endSelection();
    setState(() {
      _enrolling = true;
    });
    try {
      await action();
      await _refreshing;
      if (!mounted) return false;
      return true;
    } catch (e, stack) {
      DiagnosticLog.instance.error('批量操作', e, stack);
      if (mounted) _toast(context, '$e');
      return false;
    }
  }

  Future<void> _syncLinkedNotes(DeckData deck) async {
    if (!canDirectSyncLocalNotes) {
      if (!mounted) return;
      final openImport = await _confirm(
        context,
        '同步 Markdown / Obsidian 笔记',
        '浏览器环境无法自动重读本机路径。是否打开 Markdown 导入页重新选择 .md 文件进行无损增量对比？',
      );
      if (openImport && mounted) {
        await _push(
          context,
          _ImportPage(
            store: widget.store,
            deckId: deck.id,
            initialKind: 'markdown',
          ),
        );
      }
      return;
    }

    final linkedPaths = await widget.store.linkedMarkdownPaths(deck.id);
    final boundFolder = deck.noteFolder.trim();
    if (!mounted) return;

    final action = await showGlassDialog<String>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        final hasSource = linkedPaths.isNotEmpty || boundFolder.isNotEmpty;
        return GlassAlertDialog(
          title: const Text('同步关联笔记'),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (boundFolder.isNotEmpty)
                  Text(
                    '已绑定目录：$boundFolder',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                if (linkedPaths.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(
                      top: boundFolder.isNotEmpty ? 4 : 0,
                    ),
                    child: Text(
                      '卡片已关联 ${linkedPaths.length} 个本地笔记文件',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (!hasSource)
                  Text(
                    '当前牌组还没有绑定本地笔记目录，也没有带本地路径的笔记卡片。可以绑定一个 Obsidian / Markdown 文件夹实现一键批量增量同步。',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.6,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                const SizedBox(height: 12),
                if (hasSource) ...[
                  FilledButton.icon(
                    onPressed: () => Navigator.pop(dialogContext, 'sync'),
                    icon: const Icon(Icons.sync_rounded),
                    label: const Text('立即重读并对比差异'),
                  ),
                  const SizedBox(height: 8),
                ],
                FilledButton.tonalIcon(
                  onPressed: () => Navigator.pop(dialogContext, 'bindFolder'),
                  icon: const Icon(Icons.folder_open_rounded),
                  label: Text(
                    boundFolder.isEmpty ? '绑定笔记文件夹并同步' : '更换绑定的笔记文件夹',
                  ),
                ),
                if (boundFolder.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, 'unbind'),
                    child: const Text('解除目录绑定'),
                  ),
                ],
                if (!hasSource) ...[
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, 'import'),
                    child: const Text('改为手动选择单个 .md 文件'),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
    if (action == null || !mounted) return;

    if (action == 'import') {
      await _push(
        context,
        _ImportPage(
          store: widget.store,
          deckId: deck.id,
          initialKind: 'markdown',
        ),
      );
      return;
    }

    if (action == 'unbind') {
      await widget.store.setDeckNoteFolder(deck.id, '');
      if (mounted) _toast(context, '已解除笔记目录绑定');
      return;
    }

    var targetFolder = boundFolder;
    if (action == 'bindFolder') {
      final picked = await FilePicker.platform.getDirectoryPath(
        dialogTitle: '选择要绑定的 Markdown / Obsidian 笔记文件夹',
      );
      if (picked == null || picked.trim().isEmpty || !mounted) return;
      targetFolder = picked.trim();
      await widget.store.setDeckNoteFolder(deck.id, targetFolder);
    }

    final folderFiles = targetFolder.isEmpty
        ? const <String>[]
        : await scanLocalMarkdownFolder(targetFolder);
    final allPaths = <String>{...folderFiles, ...linkedPaths}.toList();
    if (allPaths.isEmpty) {
      if (mounted) _toast(context, '未在关联路径或目录中找到 .md 文件');
      return;
    }
    final result = await parseLocalMarkdownFiles(allPaths, title: deck.name);
    if (!mounted) return;
    if (result.entries.isEmpty) {
      _toast(context, '重读了 ${allPaths.length} 个文件，未识别到卡片');
      return;
    }
    await _push(
      context,
      _ImportPage(
        store: widget.store,
        deckId: deck.id,
        initialKind: 'markdown',
        initialMarkdownResult: result,
        initialMarkdownFolder: targetFolder,
      ),
    );
  }

  /// 单行预览：题面醒目、答案弱化，搜索时标出所有命中的关键词。
  Widget _cardPreview(StudyCard card, ColorScheme c) {
    final (:question, :answer) = _resolveDeckCardPreview(card);
    final qText = question.isEmpty ? '（空白题面）' : question;
    final qStyle = TextStyle(color: c.onSurface, fontWeight: FontWeight.w600);
    final aStyle = TextStyle(color: c.onSurfaceVariant);

    if (_search.isEmpty) {
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(text: qText, style: qStyle),
            if (answer.isNotEmpty) ...[
              const TextSpan(text: '  '),
              TextSpan(text: answer, style: aStyle),
            ],
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14, height: 1.4),
      );
    }

    return Text.rich(
      TextSpan(
        children: [
          ..._highlightSearchSpans(qText, _search, qStyle, c),
          if (answer.isNotEmpty) ...[
            const TextSpan(text: '  '),
            ..._highlightSearchSpans(answer, _search, aStyle, c),
          ],
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 14, height: 1.4),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _deck;
    final c = Theme.of(context).colorScheme;
    final pageBackground = _settingsCanvas(c);
    final topInset = MediaQuery.paddingOf(context).top + kToolbarHeight;
    final footerHeight = math.max(
      48.0,
      MediaQuery.textScalerOf(context).scale(14) * 1.5 + 20,
    );
    return Scaffold(
      extendBodyBehindAppBar: true,
      extendBody: true,
      backgroundColor: pageBackground,
      appBar: AppBar(
        clipBehavior: Clip.none,
        forceMaterialTransparency: true,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: _systemBarStyle(Theme.of(context).brightness),
        flexibleSpace: FloatingHeader(
          backgroundColor: pageBackground,
          overhang: 16,
          child: const SizedBox.expand(),
        ),
        automaticallyImplyLeading: !widget.embedded || widget.onClose != null,
        leading: widget.onClose != null
            ? _appearanceBack(context, onPressed: widget.onClose)
            : widget.embedded
            ? null
            : _appearanceBack(context),
        title: Text(d?.name ?? '牌组'),
        actions: [
          _GlassGooSurface(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (d != null) ...[
                  _GlassToolbar(
                    children: [
                      _SettingsPageLink(
                        page: _PracticeSetupPage(
                          store: widget.store,
                          deck: d,
                          focus: _focus,
                          chapter: _chapter,
                          tag: _tag,
                        ),
                        radius: BorderRadius.circular(22),
                        surface: false,
                        builder: (open) => IconButton(
                          tooltip: '专项练习',
                          icon: const Icon(Icons.school_outlined),
                          onPressed: open,
                        ),
                      ),
                      _SettingsPageLink(
                        page: _DeckSettingsPage(store: widget.store, deck: d),
                        radius: BorderRadius.circular(22),
                        surface: false,
                        builder: (open) => IconButton(
                          tooltip: '牌组设置',
                          icon: const Icon(Icons.tune_rounded),
                          onPressed: open,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 8),
                ],
                _ActionMenu<String>(
                  destructive: const {'delete'},
                  pages: {
                    if (d != null) ...{
                      'exam': _ExamPlanPage(store: widget.store, deck: d),
                      'update': _BatchEditPage(store: widget.store, deck: d),
                      'chapters': _ChapterManagerPage(
                        store: widget.store,
                        deckId: d.id,
                        onChanged: (from, to) => _filter(() {
                          if (_chapter == from) {
                            _chapter = to.isEmpty ? null : to;
                          }
                        }),
                      ),
                      'sort': _CardSortPage(store: widget.store, deckId: d.id),
                    },
                  },
                  onSelected: (v) => _action(context, () async {
                    if (v == 'syncNotes' && d != null) {
                      await _syncLinkedNotes(d);
                      return;
                    }
                    if (v == 'tools' && d != null) {
                      if (!context.mounted) return;
                      final tool = await showGlassDialog<String>(
                        context: context,
                        builder: (dialogContext) => GlassAlertDialog(
                          title: const Text('整理与查重工具'),
                          content: SizedBox(
                            width: 300,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ListTile(
                                  leading: const Icon(
                                    Icons.find_replace_rounded,
                                  ),
                                  title: const Text('查找与替换'),
                                  subtitle: const Text('支持正则与批量撤销'),
                                  onTap: () =>
                                      Navigator.pop(dialogContext, 'find'),
                                ),
                                ListTile(
                                  leading: const Icon(
                                    Icons.filter_none_rounded,
                                  ),
                                  title: const Text('查找重复卡片'),
                                  subtitle: const Text('规范化题面识别并一键合并'),
                                  onTap: () =>
                                      Navigator.pop(dialogContext, 'dup'),
                                ),
                              ],
                            ),
                          ),
                          actions: [_dialogCloseAction(dialogContext)],
                        ),
                      );
                      if (tool == null || !context.mounted) return;
                      if (tool == 'find') {
                        final n = await _showFindReplaceDialog(
                          context,
                          widget.store,
                          deckId: d.id,
                        );
                        if (n != null && context.mounted) {
                          _toast(context, '已替换 $n 张卡片内容');
                        }
                      } else if (tool == 'dup') {
                        await _push(
                          context,
                          _DuplicateFinderPage(store: widget.store, deck: d),
                        );
                      }
                      return;
                    }
                    if (v == 'chapter') {
                      final name = await _textPrompt(context, '新建章节');
                      if (name != null &&
                          name.isNotEmpty &&
                          d != null &&
                          !d.chapters.contains(name)) {
                        await widget.store.putDeck(
                          DeckData.fromJson({
                            ...d.toJson(),
                            'chapters': [...d.chapters, name],
                          }),
                        );
                      }
                    }
                    if (v == 'share') {
                      final safeShareName = sanitizeExportFileName(
                        d?.name ?? 'deck',
                        fallback: 'deck',
                      );
                      await _saveBytes(
                        '$safeShareName.$deckPackageExtension',
                        await widget.store.exportDeckPackage(widget.deckId),
                      );
                    }
                    if (v == 'exportMore' && d != null) {
                      if (!context.mounted) return;
                      final fmt = await showGlassDialog<String>(
                        context: context,
                        builder: (dialogContext) {
                          final colors = Theme.of(dialogContext).colorScheme;
                          const itemShape = RoundedSuperellipseBorder(
                            borderRadius: BorderRadius.all(Radius.circular(16)),
                          );
                          Widget row(
                            String key,
                            IconData icon,
                            String title,
                            String sub,
                          ) => ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                            ),
                            leading: Icon(icon, size: 20),
                            title: Text(title),
                            subtitle: Text(
                              sub,
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            shape: itemShape,
                            onTap: () => Navigator.pop(dialogContext, key),
                          );
                          return GlassAlertDialog(
                            title: const Text('导出更多格式'),
                            content: SizedBox(
                              width: 310,
                              child: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    row(
                                      'apkg',
                                      Icons.style_outlined,
                                      'Anki 牌组包（.apkg）',
                                      '兼容 Anki 桌面与移动端，含媒体与挖空',
                                    ),
                                    row(
                                      'md',
                                      Icons.article_outlined,
                                      'Markdown 笔记包（.zip）',
                                      '按章节拆分 .md 与 assets 媒体，适配 Obsidian',
                                    ),
                                    row(
                                      'html',
                                      Icons.print_outlined,
                                      '可打印讲义（.html）',
                                      '支持隐藏答案并一键打印 / 另存为 PDF',
                                    ),
                                    row(
                                      'htmlWrong',
                                      Icons.bookmark_border_rounded,
                                      '错题与重点讲义（.html）',
                                      '仅导出收藏、反复遗忘或带旗标的卡片',
                                    ),
                                    row(
                                      'txt',
                                      Icons.code_rounded,
                                      '卡片语法文本（.txt）',
                                      '保留完整卡片语法源码',
                                    ),
                                    row(
                                      'plain',
                                      Icons.notes_rounded,
                                      '纯文本（.txt）',
                                      '去除格式标记的阅读纯文本',
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            actions: [_dialogCloseAction(dialogContext)],
                          );
                        },
                      );
                      if (fmt == null || !context.mounted) return;
                      final baseName = sanitizeExportFileName(
                        d.name,
                        fallback: 'deck',
                      );
                      if (fmt == 'apkg') {
                        final bytes = await exportDeckAsApkg(
                          widget.store,
                          widget.deckId,
                        );
                        await _saveBytes('$baseName.apkg', bytes);
                      } else if (fmt == 'md') {
                        final bytes = await exportDeckAsMarkdownZip(
                          widget.store,
                          widget.deckId,
                        );
                        await _saveBytes('$baseName-markdown.zip', bytes);
                      } else if (fmt == 'html' || fmt == 'htmlWrong') {
                        final bytes = await exportDeckAsPrintableHtml(
                          widget.store,
                          widget.deckId,
                          onlyDifficultOrFavorite: fmt == 'htmlWrong',
                        );
                        await _saveBytes(
                          fmt == 'htmlWrong'
                              ? '$baseName-错题本.html'
                              : '$baseName-讲义.html',
                          bytes,
                        );
                      } else if (fmt == 'txt' || fmt == 'plain') {
                        final rows = await widget.store.db.rows(
                          'SELECT cards.source FROM cards JOIN card_decks ON card_decks.card_id=cards.id WHERE card_decks.deck_id=? ORDER BY cards.rowid',
                          [widget.deckId],
                        );
                        final content = rows
                            .map(
                              (r) => fmt == 'plain'
                                  ? CardSyntaxParser()
                                        .parse(r['source'])
                                        .plainText
                                  : r['source'],
                            )
                            .join('\n\n===CARD===\n\n');
                        await _saveBytes(
                          '$baseName.txt',
                          Uint8List.fromList(utf8.encode(content)),
                        );
                      }
                      if (context.mounted) {
                        _toast(context, '导出文件已准备好');
                      }
                    }
                    if (v == 'delete' &&
                        context.mounted &&
                        await _confirm(
                          context,
                          '删除整副牌组？',
                          '牌组中的卡片和学习记录将一起删除。',
                        )) {
                      await widget.store.deleteDeck(widget.deckId);
                      if (context.mounted) {
                        if (widget.embedded) {
                          widget.onClose?.call();
                        } else {
                          Navigator.pop(context);
                        }
                      }
                    }
                  }),
                  options: {
                    'exam': '考试计划',
                    'syncNotes': '同步关联笔记',
                    'chapter': '新建章节',
                    'chapters': '管理章节',
                    'sort': '排序：${_sort.label}',
                    'update': '用表格修订卡片',
                    'tools': '查找替换与查重…',
                    'share': '导出分享包',
                    'exportMore': '导出更多格式…',
                    'delete': '删除牌组',
                  },
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final bottomInset = MediaQuery.paddingOf(context).bottom;
          return IgnorePointer(
            ignoring: _enrolling,
            child: Listener(
              // 起始行会被懒加载列表回收，拖选的移动和松手由稳定的外层接收。
              onPointerMove: (event) {
                if (event.pointer != _selectionPointer ||
                    _selectionAnchor == null) {
                  return;
                }
                _selectionPosition = event.position;
                _paintSelection();
              },
              onPointerUp: (event) {
                if (event.pointer == _selectionPointer) {
                  _endSelection();
                }
              },
              onPointerCancel: (event) {
                if (event.pointer == _selectionPointer) {
                  _endSelection();
                }
              },
              child: NotificationListener<ScrollNotification>(
                onNotification: _toolsScrollNotification,
                child: CustomScrollView(
                  key: _listKey,
                  controller: _scroll,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(360),
                  slivers: [
                    // 工具区跟随滚动位移，浮起时不再挤压卡片列表的视口，底部通过渐变羽化衔接卡片列表。
                    _DeckToolsSliver(
                      key: _toolsKey,
                      vsync: this,
                      snapConfiguration: FloatingHeaderSnapConfiguration(
                        duration: _duration(context, 260),
                        curve: Curves.easeInOutCubic,
                      ),
                      child: FloatingHeader(
                        backgroundColor: pageBackground,
                        fadeStart: 0.82,
                        overhang: 20,
                        child: Padding(
                          padding: EdgeInsets.only(top: topInset),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: math.max(
                                0,
                                constraints.maxHeight -
                                    topInset -
                                    bottomInset -
                                    _rowExtent,
                              ),
                            ),
                            child: NotificationListener<ScrollMetricsNotification>(
                              onNotification: (notification) {
                                if (notification.depth == 0 &&
                                    notification.metrics.axis ==
                                        Axis.vertical) {
                                  final overflow =
                                      notification.metrics.maxScrollExtent >
                                      0.5;
                                  if (overflow != _toolsOverflow) {
                                    setState(() => _toolsOverflow = overflow);
                                  }
                                }
                                return false;
                              },
                              child: SingleChildScrollView(
                                clipBehavior: _toolsOverflow
                                    ? Clip.hardEdge
                                    : Clip.none,
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    0,
                                    8,
                                    0,
                                    12,
                                  ),
                                  child: LiquidGlassGroup(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 20,
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              if (d?.description.isNotEmpty ??
                                                  false)
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        bottom: 14,
                                                      ),
                                                  child: Text(
                                                    d!.description,
                                                    style: TextStyle(
                                                      color: c.onSurfaceVariant,
                                                    ),
                                                  ),
                                                ),
                                              _GlassGooSurface(
                                                child: Row(
                                                  children: [
                                                    Expanded(
                                                      child: d == null
                                                          ? const _GlassChoice(
                                                              label: '写卡片',
                                                              onPressed: null,
                                                              icon: Icons
                                                                  .add_rounded,
                                                            )
                                                          : _SettingsPageLink(
                                                              page: _EditorPage(
                                                                store: widget
                                                                    .store,
                                                                deck: d,
                                                                chapter:
                                                                    _chapter ??
                                                                    '',
                                                              ),
                                                              radius:
                                                                  BorderRadius.circular(
                                                                    24,
                                                                  ),
                                                              surface: false,
                                                              builder: (open) =>
                                                                  _GlassChoice(
                                                                    label:
                                                                        '写卡片',
                                                                    onPressed:
                                                                        open,
                                                                    icon: Icons
                                                                        .add_rounded,
                                                                  ),
                                                            ),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    Expanded(
                                                      child: _SettingsPageLink(
                                                        page: _ImportPage(
                                                          store: widget.store,
                                                          deckId: widget.deckId,
                                                        ),
                                                        radius:
                                                            BorderRadius.circular(
                                                              24,
                                                            ),
                                                        surface: false,
                                                        builder: (open) =>
                                                            _GlassChoice(
                                                              label: '导入',
                                                              onPressed: open,
                                                              icon: Icons
                                                                  .file_download_outlined,
                                                            ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(height: 14),
                                              _GlassSearchField(
                                                onChanged: _searchChanged,
                                                hint: '搜索内容或标签',
                                                dense: true,
                                              ),
                                              const SizedBox(height: 10),
                                              _GlassSegments<String?>(
                                                options: const {
                                                  null: '全部',
                                                  ...cardPlanLabels,
                                                },
                                                value: _plan,
                                                stretch: true,
                                                onChanged: (value) => _filter(
                                                  () => _plan = value,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        Builder(
                                          builder: (context) {
                                            // 快捷筛选栏默认最多保留 4 项，避免窄屏拥挤；支持用户自定义常驻项。
                                            const allFilterDefs =
                                                <
                                                  String,
                                                  (String label, IconData icon)
                                                >{
                                                  'favorite': (
                                                    '收藏',
                                                    Icons.star_outline_rounded,
                                                  ),
                                                  'difficult': (
                                                    '难卡',
                                                    Icons.psychology_outlined,
                                                  ),
                                                  'chapter': (
                                                    '章节',
                                                    Icons.folder_outlined,
                                                  ),
                                                  'tag': (
                                                    '标签',
                                                    Icons.label_outline_rounded,
                                                  ),
                                                  'flag': (
                                                    '旗标',
                                                    Icons.flag_outlined,
                                                  ),
                                                  'leech': (
                                                    '反复遗忘',
                                                    Icons.repeat_rounded,
                                                  ),
                                                };
                                            bool filterAvailable(String key) =>
                                                key != 'tag' ||
                                                _tags.isNotEmpty;
                                            bool filterActive(String key) =>
                                                switch (key) {
                                                  'favorite' =>
                                                    _focus == 'favorite',
                                                  'difficult' =>
                                                    _focus == 'difficult',
                                                  'chapter' => _chapter != null,
                                                  'tag' => _tag != null,
                                                  'flag' => _flag != null,
                                                  'leech' => _focus == 'leech',
                                                  _ => false,
                                                };

                                            final configured = widget
                                                .store
                                                .preferences
                                                .deckFilterChips;
                                            final preferred = configured.isEmpty
                                                ? Preferences
                                                      .defaultDeckFilterChips
                                                : configured;
                                            final visibleKeys = <String>[];
                                            for (final key in preferred) {
                                              if (allFilterDefs.containsKey(
                                                    key,
                                                  ) &&
                                                  filterAvailable(key) &&
                                                  !visibleKeys.contains(key)) {
                                                visibleKeys.add(key);
                                                if (visibleKeys.length == 4) {
                                                  break;
                                                }
                                              }
                                            }
                                            // 若从“更多”菜单激活了非常驻筛选，临时显露便于随时调整或取消。
                                            for (final key
                                                in allFilterDefs.keys) {
                                              if (filterActive(key) &&
                                                  filterAvailable(key) &&
                                                  !visibleKeys.contains(key)) {
                                                visibleKeys.add(key);
                                              }
                                            }
                                            final hiddenKeys = [
                                              for (final key
                                                  in allFilterDefs.keys)
                                                if (filterAvailable(key) &&
                                                    !visibleKeys.contains(key))
                                                  key,
                                            ];

                                            Future<void>
                                            openCustomizeDialog() async {
                                              final draft = [
                                                for (final key in preferred)
                                                  if (allFilterDefs.containsKey(
                                                    key,
                                                  ))
                                                    key,
                                              ];
                                              final saved = await showGlassDialog<List<String>>(
                                                context: context,
                                                builder: (dialogContext) => StatefulBuilder(
                                                  builder: (context, setDialogState) => GlassAlertDialog(
                                                    title: const Text('自定义筛选栏'),
                                                    content: SizedBox(
                                                      width: 300,
                                                      child: SingleChildScrollView(
                                                        child: Column(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          crossAxisAlignment:
                                                              CrossAxisAlignment
                                                                  .stretch,
                                                          children: [
                                                            Padding(
                                                              padding:
                                                                  const EdgeInsets.only(
                                                                    bottom: 8,
                                                                  ),
                                                              child: Text(
                                                                '选择常驻在快捷筛选栏的项目（建议保留 4 项，未勾选的仍可在右侧菜单快速使用）。',
                                                                style: TextStyle(
                                                                  fontSize: 12,
                                                                  height: 1.5,
                                                                  color: Theme.of(
                                                                    context,
                                                                  ).colorScheme.onSurfaceVariant,
                                                                ),
                                                              ),
                                                            ),
                                                            for (final entry
                                                                in allFilterDefs
                                                                    .entries)
                                                              GlassSwitchListTile(
                                                                contentPadding:
                                                                    EdgeInsets
                                                                        .zero,
                                                                title: Text(
                                                                  entry
                                                                      .value
                                                                      .$1,
                                                                ),
                                                                value: draft
                                                                    .contains(
                                                                      entry.key,
                                                                    ),
                                                                onChanged: (v) {
                                                                  setDialogState(() {
                                                                    if (v) {
                                                                      if (!draft
                                                                          .contains(
                                                                            entry.key,
                                                                          )) {
                                                                        draft.add(
                                                                          entry
                                                                              .key,
                                                                        );
                                                                      }
                                                                    } else if (draft
                                                                            .length >
                                                                        1) {
                                                                      draft.remove(
                                                                        entry
                                                                            .key,
                                                                      );
                                                                    }
                                                                  });
                                                                },
                                                              ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                    actions: [
                                                      _dialogActions(
                                                        dialogContext,
                                                        confirmLabel: '保存',
                                                        onCancel: () =>
                                                            Navigator.pop(
                                                              dialogContext,
                                                            ),
                                                        onConfirm: () =>
                                                            Navigator.pop(
                                                              dialogContext,
                                                              [...draft],
                                                            ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              );
                                              if (saved == null || !mounted) {
                                                return;
                                              }
                                              await _action(
                                                this.context,
                                                () async {
                                                  widget.store
                                                      .updatePreferences(
                                                        (p) =>
                                                            p.deckFilterChips =
                                                                saved,
                                                      );
                                                  await widget.store
                                                      .savePreferences();
                                                  if (mounted) setState(() {});
                                                },
                                              );
                                            }

                                            Widget buildFilterChip(String key) {
                                              switch (key) {
                                                case 'favorite':
                                                  return _GlassChoice.filter(
                                                    icon: Icons
                                                        .star_outline_rounded,
                                                    label: '收藏',
                                                    selected:
                                                        _focus == 'favorite',
                                                    onPressed: () => _filter(
                                                      () => _focus =
                                                          _focus == 'favorite'
                                                          ? null
                                                          : 'favorite',
                                                    ),
                                                  );
                                                case 'difficult':
                                                  return _GlassChoice.filter(
                                                    icon: Icons
                                                        .psychology_outlined,
                                                    label: '难卡',
                                                    selected:
                                                        _focus == 'difficult',
                                                    onPressed: () => _filter(
                                                      () => _focus =
                                                          _focus == 'difficult'
                                                          ? null
                                                          : 'difficult',
                                                    ),
                                                  );
                                                case 'chapter':
                                                  return _ActionMenu<String>(
                                                    tooltip: '按章节筛选',
                                                    compact: true,
                                                    highlighted:
                                                        _chapter != null,
                                                    selected:
                                                        _chapter ?? '__all',
                                                    onSelected: (s) => _filter(
                                                      () => _chapter =
                                                          s == '__all'
                                                          ? null
                                                          : s,
                                                    ),
                                                    options: {
                                                      '__all': '所有章节',
                                                      '': '未分类',
                                                      for (final s
                                                          in d?.chapters ??
                                                              <String>[])
                                                        s: s,
                                                    },
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      mainAxisAlignment:
                                                          MainAxisAlignment
                                                              .center,
                                                      children: [
                                                        Flexible(
                                                          child: PopupValueText(
                                                            _chapter == null
                                                                ? '章节'
                                                                : _chapter!
                                                                      .isEmpty
                                                                ? '未分类'
                                                                : _chapter!,
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                          width: 2,
                                                        ),
                                                        const Icon(
                                                          Icons
                                                              .expand_more_rounded,
                                                          size: 14,
                                                        ),
                                                      ],
                                                    ),
                                                  );
                                                case 'tag':
                                                  final tagItems =
                                                      _tagMenuItems;
                                                  return _ActionMenu<String>(
                                                    tooltip: '按标签筛选',
                                                    compact: true,
                                                    highlighted: _tag != null,
                                                    selected: _tag ?? '__all',
                                                    onSelected: (s) => _filter(
                                                      () => _tag = s == '__all'
                                                          ? null
                                                          : s,
                                                    ),
                                                    options: {
                                                      '__all': '所有标签',
                                                      for (final item
                                                          in tagItems)
                                                        item.tag:
                                                            '${'　' * item.depth}${item.depth > 0 ? '└ ' : ''}${item.label}',
                                                    },
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      mainAxisAlignment:
                                                          MainAxisAlignment
                                                              .center,
                                                      children: [
                                                        Flexible(
                                                          child: PopupValueText(
                                                            _tag ?? '标签',
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                          width: 2,
                                                        ),
                                                        const Icon(
                                                          Icons
                                                              .expand_more_rounded,
                                                          size: 14,
                                                        ),
                                                      ],
                                                    ),
                                                  );
                                                case 'flag':
                                                  return _ActionMenu<int>(
                                                    tooltip: '按旗标筛选',
                                                    compact: true,
                                                    highlighted: _flag != null,
                                                    selected: _flag ?? 0,
                                                    onSelected: (v) => _filter(
                                                      () => _flag = v == 0
                                                          ? null
                                                          : v,
                                                    ),
                                                    options: {
                                                      0: '全部旗标',
                                                      for (
                                                        var f = 1;
                                                        f <= 5;
                                                        f++
                                                      )
                                                        f: cardFlagLabels[f]!,
                                                    },
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      mainAxisAlignment:
                                                          MainAxisAlignment
                                                              .center,
                                                      children: [
                                                        if (_flag != null) ...[
                                                          Icon(
                                                            Icons.flag_rounded,
                                                            size: 14,
                                                            color:
                                                                _cardFlagColor(
                                                                  _flag!,
                                                                ),
                                                          ),
                                                          const SizedBox(
                                                            width: 2,
                                                          ),
                                                        ],
                                                        Flexible(
                                                          child: PopupValueText(
                                                            _flag == null
                                                                ? '旗标'
                                                                : cardFlagShortLabels[_flag!]!,
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                          width: 2,
                                                        ),
                                                        const Icon(
                                                          Icons
                                                              .expand_more_rounded,
                                                          size: 14,
                                                        ),
                                                      ],
                                                    ),
                                                  );
                                                case 'leech':
                                                default:
                                                  return _GlassChoice.filter(
                                                    icon: Icons.repeat_rounded,
                                                    label: '反复遗忘',
                                                    selected: _focus == 'leech',
                                                    onPressed: () => _filter(
                                                      () => _focus =
                                                          _focus == 'leech'
                                                          ? null
                                                          : 'leech',
                                                    ),
                                                  );
                                              }
                                            }

                                            List<CommonPopupMenuItem>
                                            moreMenuItems() {
                                              final items =
                                                  <CommonPopupMenuItem>[];
                                              for (final key in hiddenKeys) {
                                                switch (key) {
                                                  case 'favorite':
                                                    items.add(
                                                      CommonPopupMenuItem(
                                                        label: '只看收藏',
                                                        glyph: Icons
                                                            .star_outline_rounded,
                                                        checked:
                                                            _focus ==
                                                            'favorite',
                                                        onPressed: () =>
                                                            _filter(
                                                              () => _focus =
                                                                  _focus ==
                                                                      'favorite'
                                                                  ? null
                                                                  : 'favorite',
                                                            ),
                                                      ),
                                                    );
                                                  case 'difficult':
                                                    items.add(
                                                      CommonPopupMenuItem(
                                                        label: '只看难卡',
                                                        glyph: Icons
                                                            .psychology_outlined,
                                                        checked:
                                                            _focus ==
                                                            'difficult',
                                                        onPressed: () =>
                                                            _filter(
                                                              () => _focus =
                                                                  _focus == 'difficult'
                                                                  ? null
                                                                  : 'difficult',
                                                            ),
                                                      ),
                                                    );
                                                  case 'leech':
                                                    items.add(
                                                      CommonPopupMenuItem(
                                                        label: '只看反复遗忘',
                                                        glyph: Icons
                                                            .repeat_rounded,
                                                        checked:
                                                            _focus == 'leech',
                                                        onPressed: () =>
                                                            _filter(
                                                              () => _focus =
                                                                  _focus ==
                                                                      'leech'
                                                                  ? null
                                                                  : 'leech',
                                                            ),
                                                      ),
                                                    );
                                                  case 'chapter':
                                                    items.add(
                                                      CommonPopupMenuItem(
                                                        label: '按章节筛选',
                                                        glyph: Icons
                                                            .folder_outlined,
                                                        subItems: [
                                                          CommonPopupMenuItem(
                                                            label: '所有章节',
                                                            checked:
                                                                _chapter ==
                                                                null,
                                                            onPressed: () =>
                                                                _filter(
                                                                  () =>
                                                                      _chapter =
                                                                          null,
                                                                ),
                                                          ),
                                                          CommonPopupMenuItem(
                                                            label: '未分类',
                                                            checked:
                                                                _chapter == '',
                                                            onPressed: () =>
                                                                _filter(
                                                                  () =>
                                                                      _chapter =
                                                                          '',
                                                                ),
                                                          ),
                                                          for (final s
                                                              in d?.chapters ??
                                                                  <String>[])
                                                            CommonPopupMenuItem(
                                                              label: s,
                                                              checked:
                                                                  _chapter == s,
                                                              onPressed: () =>
                                                                  _filter(
                                                                    () =>
                                                                        _chapter =
                                                                            s,
                                                                  ),
                                                            ),
                                                        ],
                                                      ),
                                                    );
                                                  case 'tag':
                                                    final tagItems =
                                                        _tagMenuItems;
                                                    items.add(
                                                      CommonPopupMenuItem(
                                                        label: '按标签筛选',
                                                        glyph: Icons
                                                            .label_outline_rounded,
                                                        subItems: [
                                                          CommonPopupMenuItem(
                                                            label: '所有标签',
                                                            checked:
                                                                _tag == null,
                                                            onPressed: () =>
                                                                _filter(
                                                                  () => _tag =
                                                                      null,
                                                                ),
                                                          ),
                                                          for (final item
                                                              in tagItems)
                                                            CommonPopupMenuItem(
                                                              label:
                                                                  '${'　' * item.depth}${item.depth > 0 ? '└ ' : ''}${item.label}',
                                                              checked:
                                                                  _tag ==
                                                                  item.tag,
                                                              onPressed: () =>
                                                                  _filter(
                                                                    () => _tag =
                                                                        item.tag,
                                                                  ),
                                                            ),
                                                        ],
                                                      ),
                                                    );
                                                  case 'flag':
                                                    items.add(
                                                      CommonPopupMenuItem(
                                                        label: '按旗标筛选',
                                                        glyph:
                                                            Icons.flag_outlined,
                                                        subItems: [
                                                          CommonPopupMenuItem(
                                                            label: '全部旗标',
                                                            checked:
                                                                _flag == null,
                                                            onPressed: () =>
                                                                _filter(
                                                                  () => _flag =
                                                                      null,
                                                                ),
                                                          ),
                                                          for (
                                                            var f = 1;
                                                            f <= 5;
                                                            f++
                                                          )
                                                            CommonPopupMenuItem(
                                                              label:
                                                                  cardFlagLabels[f]!,
                                                              checked:
                                                                  _flag == f,
                                                              onPressed: () =>
                                                                  _filter(
                                                                    () =>
                                                                        _flag =
                                                                            f,
                                                                  ),
                                                            ),
                                                        ],
                                                      ),
                                                    );
                                                }
                                              }
                                              items.add(
                                                CommonPopupMenuItem(
                                                  section: items.isEmpty
                                                      ? null
                                                      : const CommonPopupMenuSection(),
                                                  label: '自定义筛选栏…',
                                                  glyph: Icons.tune_rounded,
                                                  onPressed:
                                                      openCustomizeDialog,
                                                ),
                                              );
                                              return items;
                                            }

                                            return _DeckFilterBar(
                                              backgroundColor: pageBackground,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 20,
                                                  ),
                                              clear:
                                                  _chapter != null ||
                                                      _tag != null ||
                                                      _focus != null ||
                                                      _flag != null
                                                  ? _GlassChoice.filter(
                                                      label: '清除',
                                                      icon: Icons.close_rounded,
                                                      onPressed: () =>
                                                          _filter(() {
                                                            _chapter = null;
                                                            _tag = null;
                                                            _focus = null;
                                                            _flag = null;
                                                          }),
                                                    )
                                                  : null,
                                              children: [
                                                for (final key in visibleKeys)
                                                  buildFilterChip(key),
                                                CommonPopupBox(
                                                  popupBuilder: (_) =>
                                                      CommonPopupMenu(
                                                        items: moreMenuItems(),
                                                      ),
                                                  targetBuilder: (open) => _GlassGroup(
                                                    pill: true,
                                                    child: IconButton(
                                                      tooltip: '更多筛选与自定义',
                                                      onPressed: open,
                                                      style:
                                                          IconButton.styleFrom(
                                                            fixedSize:
                                                                const Size.square(
                                                                  44,
                                                                ),
                                                            minimumSize:
                                                                const Size.square(
                                                                  44,
                                                                ),
                                                            padding:
                                                                EdgeInsets.zero,
                                                            iconSize: 18,
                                                            foregroundColor:
                                                                c.onSurface,
                                                            backgroundColor:
                                                                Colors
                                                                    .transparent,
                                                            tapTargetSize:
                                                                MaterialTapTargetSize
                                                                    .shrinkWrap,
                                                          ).merge(
                                                            LiquidGlassScope.of(
                                                                  context,
                                                                )
                                                                ? ElasticPress
                                                                      .buttonStyle
                                                                : null,
                                                          ),
                                                      icon: const Icon(
                                                        Icons.tune_rounded,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            );
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: _Reveal(
                        visible: _focus == 'leech',
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                          child: Text(
                            '已标记反复遗忘，可勾选后批量移除',
                            style: TextStyle(
                              fontSize: 12,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                    SliverIgnorePointer(
                      ignoring: _filtering,
                      sliver: SliverFadeTransition(
                        opacity: _resultsFade,
                        sliver: SliverMainAxisGroup(
                          slivers: [
                            if (d != null && _filtered && _cards.isNotEmpty)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    4,
                                    20,
                                    4,
                                  ),
                                  child: _filteredStudyActions(d),
                                ),
                              ),
                            if (_cards.isEmpty && !_loading)
                              SliverFillRemaining(
                                hasScrollBody: false,
                                child: Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    20,
                                    20,
                                    20,
                                    bottomInset + 20,
                                  ),
                                  child: _Empty(
                                    icon: _search.isNotEmpty
                                        ? Icons.search_off_rounded
                                        : _filtered
                                        ? Icons.filter_alt_off_outlined
                                        : Icons.note_add_outlined,
                                    title: _search.isNotEmpty
                                        ? '没有找到“$_search”'
                                        : _filtered
                                        ? '当前筛选没有卡片'
                                        : '这里还没有卡片',
                                    detail: _focus == 'favorite'
                                        ? '点亮卡片右侧的星标，把重点收进收藏。'
                                        : _focus == 'difficult'
                                        ? '最近一次正式评分为“忘记”或“模糊”的卡片会出现在这里。'
                                        : _focus == 'leech'
                                        ? '达到学习偏好中设定的遗忘次数后，会自动添加“反复遗忘”标签。'
                                        : _search.isNotEmpty
                                        ? '可以搜索单词、释义或标签，也可以换个关键词试试。'
                                        : _filtered
                                        ? '换个筛选条件，或清除筛选查看全部卡片。'
                                        : '新建或导入卡片后，勾选卡片即可加入学习计划。',
                                    action:
                                        _chapter != null ||
                                            _plan != null ||
                                            _tag != null ||
                                            _focus != null ||
                                            _flag != null
                                        ? _GlassChoice(
                                            label: '清除筛选',
                                            icon: Icons.filter_alt_off_outlined,
                                            onPressed: _clearFilters,
                                          )
                                        : null,
                                  ),
                                ),
                              )
                            else
                              SliverPadding(
                                padding: EdgeInsets.fromLTRB(
                                  12,
                                  8,
                                  12,
                                  bottomInset + 12,
                                ),
                                sliver: SliverFixedExtentList(
                                  key: _rowsKey,
                                  itemExtent: _rowExtent,
                                  delegate: SliverChildBuilderDelegate((
                                    context,
                                    i,
                                  ) {
                                    if (i == _cards.length) {
                                      return const Padding(
                                        padding: EdgeInsets.all(12),
                                        child: Center(
                                          child: AppProgress(
                                            CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          ),
                                        ),
                                      );
                                    }
                                    final card = _cards[i];
                                    final isSelected = _selected.contains(
                                      card.id,
                                    );
                                    final showPlanLabel =
                                        _plan == null && card.plan != 'library';
                                    Widget buildRowCard({
                                      VoidCallback? onTap,
                                      VoidCallback? onLongPress,
                                      bool interactive = true,
                                    }) {
                                      final flagWidget = card.flag > 0
                                          ? Padding(
                                              key: ValueKey(
                                                'flag-${card.flag}',
                                              ),
                                              padding: const EdgeInsets.only(
                                                right: 6,
                                              ),
                                              child: Icon(
                                                Icons.flag_rounded,
                                                size: 15,
                                                color: _cardFlagColor(
                                                  card.flag,
                                                ),
                                              ),
                                            )
                                          : const SizedBox.shrink(
                                              key: ValueKey('flag-none'),
                                            );
                                      final planWidget = showPlanLabel
                                          ? Padding(
                                              key: ValueKey(
                                                'plan-${card.plan}',
                                              ),
                                              padding: const EdgeInsets.only(
                                                left: 8,
                                              ),
                                              child: Text(
                                                card.planLabel,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: card.plan == 'paused'
                                                      ? c.onSurfaceVariant
                                                      : c.primary,
                                                ),
                                              ),
                                            )
                                          : const SizedBox.shrink(
                                              key: ValueKey('plan-none'),
                                            );
                                      return Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 3,
                                        ),
                                        child: Material(
                                          animationDuration: _duration(
                                            context,
                                            200,
                                          ),
                                          clipBehavior: Clip.antiAlias,
                                          shape:
                                              const RoundedSuperellipseBorder(
                                                borderRadius: BorderRadius.all(
                                                  Radius.circular(16),
                                                ),
                                              ),
                                          color: isSelected
                                              ? c.secondaryContainer
                                              : _settingsCard(c),
                                          child: InkWell(
                                            onTap: onTap,
                                            onLongPress: onLongPress,
                                            child: Row(
                                              children: [
                                                Listener(
                                                  onPointerDown: interactive
                                                      ? (event) {
                                                          _selectionPointer ??=
                                                              event.pointer;
                                                        }
                                                      : null,
                                                  child: GestureDetector(
                                                    behavior:
                                                        HitTestBehavior.opaque,
                                                    onVerticalDragStart:
                                                        interactive
                                                        ? (
                                                            event,
                                                          ) => _beginSelection(
                                                            i,
                                                            event
                                                                .globalPosition,
                                                          )
                                                        : null,
                                                    child: SizedBox(
                                                      width: 44,
                                                      height: double.infinity,
                                                      child: AppCheckbox(
                                                        value: isSelected,
                                                        onChanged: interactive
                                                            ? (checked) {
                                                                if (!LiquidGlassScope.modernOf(
                                                                  context,
                                                                )) {
                                                                  AppHaptics.selection(
                                                                    context,
                                                                  );
                                                                }
                                                                setState(() {
                                                                  checked!
                                                                      ? _selected.add(
                                                                          card.id,
                                                                        )
                                                                      : _selected.remove(
                                                                          card.id,
                                                                        );
                                                                });
                                                              }
                                                            : (_) {},
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                flagWidget,
                                                Expanded(
                                                  child: Tooltip(
                                                    message:
                                                        '${card.chapter.isEmpty ? '未分类' : card.chapter} · ${card.planLabel}${card.tags.isEmpty ? '' : ' · ${card.tags.join(' / ')}'}',
                                                    child: _cardPreview(
                                                      card,
                                                      c,
                                                    ),
                                                  ),
                                                ),
                                                planWidget,
                                                _FavoriteButton(
                                                  store: widget.store,
                                                  card: card,
                                                ),
                                                const SizedBox(width: 4),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    }

                                    return RepaintBoundary(
                                      key: ValueKey(card.id),
                                      child: Builder(
                                        builder: (rowContext) => buildRowCard(
                                          onTap: () {
                                            final deckId = widget.deckId;
                                            final search = _search;
                                            final chapter = _chapter;
                                            final plan = _plan;
                                            final tag = _tag;
                                            final focus = _focus;
                                            final flag = _flag;
                                            final sort = _sort;
                                            _openExpandPage(
                                              rowContext,
                                              closedRadius:
                                                  BorderRadius.circular(16),
                                              closed: buildRowCard(
                                                onTap: () {},
                                                interactive: false,
                                              ),
                                              page: _CardPage(
                                                store: widget.store,
                                                cardId: card.id,
                                                cardIds: [
                                                  for (final item in _cards)
                                                    item.id,
                                                ],
                                                totalCount: _total,
                                                loadMoreIds: _more
                                                    ? (offset) async {
                                                        final next =
                                                            await widget.store
                                                                .cards(
                                                                  deckId:
                                                                      deckId,
                                                                  search:
                                                                      search,
                                                                  chapter:
                                                                      chapter,
                                                                  plan: plan,
                                                                  tag: tag,
                                                                  focus: focus,
                                                                  flag: flag,
                                                                  sort: sort,
                                                                  offset:
                                                                      offset,
                                                                  limit: 60,
                                                                );
                                                        return [
                                                          for (final item
                                                              in next)
                                                            item.id,
                                                        ];
                                                      }
                                                    : null,
                                              ),
                                            );
                                          },
                                          onLongPress: () {
                                            AppHaptics.light(context);
                                            setState(
                                              () => _selected.add(card.id),
                                            );
                                          },
                                        ),
                                      ),
                                    );
                                  }, childCount: _cards.length + (_more ? 1 : 0)),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
      bottomNavigationBar: FloatingHeader(
        backgroundColor: pageBackground,
        reverse: true,
        fadeStart: 0.52,
        overhang: 24,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: SizedBox(
              height: footerHeight,
              child: Builder(
                builder: (context) {
                  if (_selected.isNotEmpty) {
                    _lastSelectedCount = _selected.length;
                  }
                  final displaySelectedCount = _selected.isNotEmpty
                      ? _selected.length
                      : math.max(1, _lastSelectedCount);
                  return _DeckFooterSwitcher(
                    selected: _selected.isNotEmpty,
                    selectedChild: _GlassGooSurface(
                      enabled: true,
                      child: Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: IgnorePointer(
                                ignoring: _enrolling,
                                child: _GlassChoice(
                                  label: '取消 $displaySelectedCount',
                                  onPressed: () {
                                    _endSelection();
                                    setState(() => _selected.clear());
                                  },
                                ),
                              ),
                            ),
                          ),
                          _GlassProgressButton(
                            key: _enrollProgressKey,
                            label: '加入计划',
                            keepSuccessOnComplete:
                                _plan != null && _plan != 'active',
                            active: _selected.isNotEmpty,
                            enabled: !_enrolling,
                            onIdlePressed: _enroll,
                            onComplete: (success) => setState(() {
                              _enrolling = false;
                              // 在「未加入 / 暂停」筛选下加入计划后卡片会移出当前视图，清理已移出项防止残留幽灵选择。
                              if (success &&
                                  _plan != null &&
                                  _plan != 'active') {
                                _selected.removeAll(_pendingEnrollIds);
                              }
                              _pendingEnrollIds = const [];
                            }),
                          ),
                          const SizedBox(width: 8),
                          IgnorePointer(
                            ignoring: _enrolling,
                            child: CommonPopupBox(
                              enabled: !_enrolling && _selected.isNotEmpty,
                              targetBuilder: (open) => Tooltip(
                                message: '批量操作',
                                child: _GlassProgressButton(
                                  key: _batchProgressKey,
                                  label: '批量操作',
                                  progressId: 'batch',
                                  successLabel: '操作完成',
                                  idleIcon: Icons.more_vert_rounded,
                                  keepSuccessOnComplete: true,
                                  active: _selected.isNotEmpty,
                                  enabled: !_enrolling,
                                  onIdlePressed: open,
                                  onComplete: (success) => setState(() {
                                    _enrolling = false;
                                    if (success) _selected.clear();
                                  }),
                                ),
                              ),
                              popupBuilder: (_) => CommonPopupMenu(
                                items: [
                                  CommonPopupMenuItem(
                                    label: '暂停学习',
                                    glyph: Icons.pause_circle_outline_rounded,
                                    onPressed: () => _batch('paused'),
                                  ),
                                  CommonPopupMenuItem(
                                    label: '设为未加入',
                                    glyph: Icons.remove_circle_outline_rounded,
                                    onPressed: () => _batch('library'),
                                  ),
                                  CommonPopupMenuItem(
                                    label: '进度与排期',
                                    glyph: Icons.event_repeat_rounded,
                                    subItems: [
                                      CommonPopupMenuItem(
                                        label: '调整到期日',
                                        glyph: Icons.event_outlined,
                                        onPressed: () => _batch('reschedule'),
                                      ),
                                      CommonPopupMenuItem(
                                        label: '重置学习进度',
                                        glyph: Icons.restart_alt_rounded,
                                        onPressed: () => _batch('reset'),
                                      ),
                                    ],
                                  ),
                                  CommonPopupMenuItem(
                                    section: const CommonPopupMenuSection(),
                                    label: '移动到牌组',
                                    glyph: Icons.drive_file_move_outlined,
                                    onPressed: () => _batch('move'),
                                  ),
                                  CommonPopupMenuItem(
                                    label: '移动到章节',
                                    glyph: Icons.folder_outlined,
                                    onPressed: () => _batch('chapter'),
                                  ),
                                  CommonPopupMenuItem(
                                    label: '标签与标记',
                                    glyph: Icons.label_outline_rounded,
                                    subItems: [
                                      CommonPopupMenuItem(
                                        label: '批量添加标签',
                                        glyph: Icons.add_rounded,
                                        onPressed: () => _batch('addTags'),
                                      ),
                                      CommonPopupMenuItem(
                                        label: '批量移除标签',
                                        glyph: Icons.remove_rounded,
                                        onPressed: () => _batch('removeTags'),
                                      ),
                                      CommonPopupMenuItem(
                                        label: '设置旗标',
                                        glyph: Icons.flag_outlined,
                                        onPressed: () => _batch('flag'),
                                      ),
                                      CommonPopupMenuItem(
                                        label: '共享到牌组',
                                        glyph: Icons.link_rounded,
                                        onPressed: () => _batch('shareDeck'),
                                      ),
                                    ],
                                  ),
                                  CommonPopupMenuItem(
                                    label: '卡片加工',
                                    glyph: Icons.auto_fix_high_outlined,
                                    subItems: [
                                      CommonPopupMenuItem(
                                        label: '生成反向卡',
                                        glyph: Icons.swap_horiz_rounded,
                                        onPressed: () => _batch('reverse'),
                                      ),
                                      CommonPopupMenuItem(
                                        label: '拆分为独立子卡',
                                        glyph: Icons.call_split_rounded,
                                        onPressed: () =>
                                            _batch('splitSubcards'),
                                      ),
                                      CommonPopupMenuItem(
                                        label: '查找与替换',
                                        glyph: Icons.find_replace_rounded,
                                        onPressed: () => _batch('findReplace'),
                                      ),
                                    ],
                                  ),
                                  CommonPopupMenuItem(
                                    section: const CommonPopupMenuSection(),
                                    label: '删除所选',
                                    glyph: Icons.delete_outline_rounded,
                                    danger: true,
                                    onPressed: () => _batch('delete'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    idleChild: _GlassGooSurface(
                      enabled: false,
                      child: Row(
                        children: [
                          _GlassChoice(
                            label: '全选筛选结果',
                            onPressed: _cards.isEmpty
                                ? null
                                : () => _action(context, () async {
                                    final snapSearch = _search;
                                    final snapChapter = _chapter;
                                    final snapPlan = _plan;
                                    final snapTag = _tag;
                                    final snapFocus = _focus;
                                    final snapFlag = _flag;
                                    final snapRev = widget.store.revision;
                                    final ids = await widget.store.cardIds(
                                      deckId: widget.deckId,
                                      search: snapSearch,
                                      chapter: snapChapter,
                                      plan: snapPlan,
                                      tag: snapTag,
                                      focus: snapFocus,
                                      flag: snapFlag,
                                    );
                                    if (!mounted) return;
                                    if (_search != snapSearch ||
                                        _chapter != snapChapter ||
                                        _plan != snapPlan ||
                                        _tag != snapTag ||
                                        _focus != snapFocus ||
                                        _flag != snapFlag ||
                                        widget.store.revision != snapRev) {
                                      return;
                                    }
                                    setState(() => _selected.addAll(ids));
                                  }),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              _total == null
                                  ? ''
                                  : _filtered
                                  ? '筛选出 $_total 张'
                                  : _counts != null
                                  ? '已规划 ${_counts!['active'] ?? 0} / ${_counts!['total'] ?? _total} 张'
                                  : '共 $_total 张',
                              textAlign: TextAlign.end,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 牌组底部栏在未选态与选择态之间做液态玻璃交叉淡入淡出和轻位移过渡。
/// 静止时仅挂载当前分支（无额外离场图层），过渡中复用同一子树，支持中途反向且不产生 GlobalKey 冲突。
class _DeckFooterSwitcher extends StatefulWidget {
  const _DeckFooterSwitcher({
    required this.selected,
    required this.idleChild,
    required this.selectedChild,
  });

  final bool selected;
  final Widget idleChild;
  final Widget selectedChild;

  @override
  State<_DeckFooterSwitcher> createState() => _DeckFooterSwitcherState();
}

class _DeckFooterSwitcherState extends State<_DeckFooterSwitcher>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    value: widget.selected ? 1.0 : 0.0,
  );
  late final _idleOpacity = ReverseAnimation(_controller);

  @override
  void didUpdateWidget(_DeckFooterSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected) return;
    final duration = _duration(context, 240);
    if (duration == Duration.zero) {
      _controller.value = widget.selected ? 1.0 : 0.0;
    } else if (widget.selected) {
      _controller.animateTo(
        1.0,
        duration: duration,
        curve: Curves.easeOutCubic,
      );
    } else {
      _controller.animateTo(
        0.0,
        duration: duration,
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _transitionLayer({
    required Key key,
    required Widget child,
    required Animation<double> opacity,
    required double dy,
    required bool interactive,
  }) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return KeyedSubtree(
      key: key,
      child: ExcludeFocus(
        excluding: !interactive,
        child: ExcludeSemantics(
          excluding: !interactive,
          child: IgnorePointer(
            ignoring: !interactive,
            child: LiquidGlassFade(
              opacity: opacity,
              child: Transform.translate(
                offset: Offset(0, reduced ? 0.0 : dy),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, _) {
      final t = _controller.value;
      final showIdle = !widget.selected || t < 1.0;
      final showSelected = widget.selected || t > 0.0;
      return Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          if (showIdle)
            _transitionLayer(
              key: const ValueKey('deck-footer-idle'),
              child: widget.idleChild,
              opacity: _idleOpacity,
              dy: -6.0 * t,
              interactive: !widget.selected,
            ),
          if (showSelected)
            _transitionLayer(
              key: const ValueKey('deck-footer-selected'),
              child: widget.selectedChild,
              opacity: _controller,
              dy: 6.0 * (1.0 - t),
              interactive: widget.selected,
            ),
        ],
      );
    },
  );
}
