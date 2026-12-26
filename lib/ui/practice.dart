part of 'app.dart';

class _FavoriteButton extends StatefulWidget {
  const _FavoriteButton({
    required this.store,
    required this.card,
    this.grouped = false,
  });
  final AppStore store;
  final StudyCard card;
  final bool grouped;
  @override
  State<_FavoriteButton> createState() => _FavoriteButtonState();
}

class _FavoriteButtonState extends State<_FavoriteButton> {
  late bool _favorite = widget.card.favorite;
  bool _busy = false;
  bool _interacted = false;

  @override
  void didUpdateWidget(_FavoriteButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.card.id != widget.card.id) {
      _favorite = widget.card.favorite;
      _interacted = false;
    } else if (oldWidget.card.favorite != widget.card.favorite) {
      _favorite = widget.card.favorite;
    }
  }

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      _favorite ? Icons.star_rounded : Icons.star_outline_rounded,
      key: ValueKey(_favorite),
    );
    final button = IconButton(
      tooltip: _favorite ? '取消收藏' : '收藏卡片',
      isSelected: _favorite,
      // 列表静止滚动时直接渲染轻量图标，仅点击切换后才启用过渡动画，消除每行常驻 AnimatedSwitcher 开销。
      icon: _interacted
          ? AnimatedSwitcher(
              duration: _duration(context, 180),
              switchInCurve: Curves.easeOutCubic,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: Tween<double>(begin: .8, end: 1).animate(animation),
                  child: child,
                ),
              ),
              child: icon,
            )
          : icon,
      onPressed: _busy
          ? null
          : () => _action(context, () async {
              setState(() {
                _busy = true;
                _interacted = true;
              });
              final selected = !_favorite;
              final id = widget.card.id;
              AppHaptics.selection(context);
              try {
                await widget.store.setFavorite(id, selected);
                if (mounted && widget.card.id == id) {
                  setState(() => _favorite = selected);
                }
              } finally {
                if (mounted) setState(() => _busy = false);
              }
            }),
    );
    return button;
  }
}

class _PracticeSetupPage extends StatefulWidget {
  const _PracticeSetupPage({
    required this.store,
    required this.deck,
    this.focus,
    this.chapter,
    this.tag,
  });
  final AppStore store;
  final DeckData deck;
  final String? focus;
  final String? chapter;
  final String? tag;
  @override
  State<_PracticeSetupPage> createState() => _PracticeSetupPageState();
}

class _PracticeSetupPageState extends State<_PracticeSetupPage> {
  static const _allSentinel = '__all';
  late String _focus = widget.focus ?? 'all';
  late String _chapter = widget.chapter ?? _allSentinel;
  late String _tag = widget.tag ?? _allSentinel;
  late String _limit = '${widget.store.preferences.practiceLimit}';
  late bool _shuffle = widget.store.preferences.practiceShuffle;
  String _mode = 'standard';
  bool _busy = false;
  late Future<PracticeSession?> _session = widget.store.practiceSession();
  late Future<List<String>> _chapters = widget.store.planningChapters(
    widget.deck.id,
  );
  late Future<List<String>> _tags = widget.store.tags(widget.deck.id);
  late Future<List<StudyCard>> _preview = _previewCards();

  String? get _effectiveChapter => _chapter == _allSentinel ? null : _chapter;
  String? get _effectiveTag => _tag == _allSentinel ? null : _tag;

  Future<List<StudyCard>> _previewCards() => widget.store.cards(
    deckId: widget.deck.id,
    focus: _focus == 'all' ? null : _focus,
    chapter: _effectiveChapter,
    tag: _effectiveTag,
    limit: int.parse(_limit),
  );

  Future<void> _open() async {
    await _push(context, _PracticePage(store: widget.store));
    if (mounted) {
      setState(() {
        _session = widget.store.practiceSession();
        _chapters = widget.store.planningChapters(widget.deck.id);
        _tags = widget.store.tags(widget.deck.id);
        _preview = _previewCards();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final limitInt = int.tryParse(_limit) ?? 20;
    return _SettingsDetail(
      title: '专项练习',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AppearanceHeader(widget.deck.name, Icons.school_outlined, top: 4),
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _AppearanceCard(
              child: _SettingsPageLink(
                page: _ExamPlanPage(store: widget.store, deck: widget.deck),
                radius: BorderRadius.circular(24),
                // 返回动画中的入口也显示考试计划的最新进度。
                builder: (onTap) => ListenableBuilder(
                  listenable: widget.store,
                  // 读取进度期间保留上一帧内容，不闪加载指示，也不改变行高。
                  builder: (_, _) => FutureBuilder<ExamProgress?>(
                    future: widget.store.examProgress(widget.deck.id),
                    builder: (context, snapshot) {
                      final progress = snapshot.data;
                      return _StatusEntryTile(
                        icon: Icons.event_note_rounded,
                        title: '按考试计划练习',
                        badge: progress == null ? null : _examBadge(progress),
                        badgeHighlight: progress != null && !progress.overdue,
                        subtitle: progress == null
                            ? null
                            : _examSubtitle(progress),
                        onTap: onTap,
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _AppearanceCard(
              child: _SettingsPageLink(
                page: _ExamQuizSetupPage(
                  store: widget.store,
                  deck: widget.deck,
                  focus: _focus,
                  chapter: _effectiveChapter,
                  tag: _effectiveTag,
                ),
                radius: BorderRadius.circular(24),
                builder: (onTap) => _StatusEntryTile(
                  icon: Icons.timer_outlined,
                  title: '限时模考',
                  onTap: onTap,
                ),
              ),
            ),
          ),
          FutureBuilder<PracticeSession?>(
            future: _session,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Text('加载失败：${snapshot.error}');
              final session = snapshot.data;
              return session == null ||
                      (session.deckId != widget.deck.id &&
                          session.queue.isEmpty)
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: _AppearanceCard(
                        child: _StatusEntryTile(
                          icon: Icons.play_circle_outline_rounded,
                          title: session.queue.isEmpty ? '查看上次练习结果' : '继续上次练习',
                          badge: '${session.completed} / ${session.total} 张',
                          onTap: _open,
                        ),
                      ),
                    );
            },
          ),
          _AppearanceCard(
            child: Column(
              children: [
                _AppearanceMenu(
                  title: '练习范围',
                  value: _focus,
                  options: const {
                    'all': '全部卡片',
                    'favorite': '收藏卡片',
                    'difficult': '最近难卡',
                    'leech': '反复遗忘卡片',
                  },
                  onChanged: (v) => setState(() {
                    DiagnosticLog.instance.event('专项练习', '切换范围：$v');
                    _focus = v;
                    _preview = _previewCards();
                  }),
                ),
                FutureBuilder<List<String>>(
                  future: _chapters,
                  builder: (context, snapshot) {
                    final list = snapshot.data ?? widget.deck.chapters;
                    if (list.isEmpty && _chapter == _allSentinel) {
                      return const SizedBox.shrink();
                    }
                    final options = <String, String>{
                      _allSentinel: '所有章节',
                      '': '未分类',
                      for (final ch in list) ch: ch,
                    };
                    final selected = options.containsKey(_chapter)
                        ? _chapter
                        : _allSentinel;
                    return Column(
                      children: [
                        _settingsDivider,
                        _AppearanceMenu<String>(
                          title: '按章节筛选',
                          value: selected,
                          options: options,
                          onChanged: (v) => setState(() {
                            DiagnosticLog.instance.event('专项练习', '切换章节：$v');
                            _chapter = v;
                            _preview = _previewCards();
                          }),
                        ),
                      ],
                    );
                  },
                ),
                FutureBuilder<List<String>>(
                  future: _tags,
                  builder: (context, snapshot) {
                    final list = snapshot.data ?? const <String>[];
                    if (list.isEmpty && _tag == _allSentinel) {
                      return const SizedBox.shrink();
                    }
                    final options = <String, String>{
                      _allSentinel: '所有标签',
                      for (final t in list) t: t,
                    };
                    final selected = options.containsKey(_tag)
                        ? _tag
                        : _allSentinel;
                    return Column(
                      children: [
                        _settingsDivider,
                        _AppearanceMenu<String>(
                          title: '按标签筛选',
                          value: selected,
                          options: options,
                          onChanged: (v) => setState(() {
                            DiagnosticLog.instance.event('专项练习', '切换标签：$v');
                            _tag = v;
                            _preview = _previewCards();
                          }),
                        ),
                      ],
                    );
                  },
                ),
                _settingsDivider,
                _AppearanceMenu<String>(
                  title: '出题模式',
                  value: _mode,
                  options: const {
                    'standard': '标准原卡',
                    'reverse': '反面考正面',
                    'autoChoice': '自动四选一',
                    'autoType': '自动拼写默写',
                  },
                  onChanged: (v) => setState(() => _mode = v),
                ),
                _settingsDivider,
                _AppearanceMenu<String>(
                  title: '本轮数量',
                  value: _limit,
                  options: {
                    '10': '10 张',
                    '20': '20 张',
                    '30': '30 张',
                    '50': '50 张',
                    if (!const [10, 20, 30, 50].contains(limitInt))
                      _limit: '$_limit 张',
                    'custom': '自定义…',
                  },
                  onChanged: (v) => _action(context, () async {
                    if (v == 'custom') {
                      final raw = await _textPrompt(
                        context,
                        '自定义本轮数量',
                        initial: _limit,
                        hint: '输入 1–500 之间的整数',
                      );
                      if (raw == null || raw.trim().isEmpty) return;
                      final n = int.tryParse(raw.trim());
                      if (n == null || n < 1 || n > 500) {
                        throw const FormatException('请输入 1–500 之间的整数');
                      }
                      if (!mounted) return;
                      setState(() {
                        DiagnosticLog.instance.event('专项练习', '自定义数量：$n');
                        _limit = '$n';
                        _preview = _previewCards();
                      });
                    } else {
                      setState(() {
                        DiagnosticLog.instance.event('专项练习', '切换数量：$v');
                        _limit = v;
                        _preview = _previewCards();
                      });
                    }
                  }),
                ),
                _settingsDivider,
                GlassSwitchListTile(
                  title: const Text('随机顺序'),
                  value: _shuffle,
                  onChanged: (v) => setState(() => _shuffle = v),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: LayoutBuilder(
              builder: (context, constraints) {
                const empty = '当前范围没有卡片，可调整筛选条件后再试。';
                String summary(int count) => '本轮将练习 $count 张卡片 · 独立进度，不改变正式排期';
                final style = TextStyle(
                  fontSize: 12.5,
                  height: 1.6,
                  color: c.onSurfaceVariant,
                );
                final painter = TextPainter(
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                );
                var height = 0.0;
                for (final text in [empty, summary(500)]) {
                  painter.text = TextSpan(
                    text: text,
                    style: DefaultTextStyle.of(context).style.merge(style),
                  );
                  painter.layout(maxWidth: constraints.maxWidth);
                  height = math.max(height, painter.height);
                }
                painter.dispose();
                return SizedBox(
                  height: height,
                  child: FutureBuilder<List<StudyCard>>(
                    future: _preview,
                    builder: (context, snapshot) {
                      final text = snapshot.hasError
                          ? '读取失败：${snapshot.error}'
                          : snapshot.data == null
                          ? '正在读取练习范围…'
                          : snapshot.data!.isEmpty
                          ? empty
                          : summary(snapshot.data!.length);
                      return _ContentTransition(
                        child: Align(
                          key: ValueKey(text),
                          alignment: Alignment.centerLeft,
                          child: Text(text, style: style),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              shape: const StadiumBorder(),
              minimumSize: const Size(0, 48),
            ),
            onPressed: _busy
                ? null
                : () => _action(context, () async {
                    setState(() => _busy = true);
                    try {
                      await widget.store.startPractice(
                        widget.deck.id,
                        focus: _focus == 'all' ? null : _focus,
                        chapter: _effectiveChapter,
                        tag: _effectiveTag,
                        limit: int.parse(_limit),
                        shuffle: _shuffle,
                        mode: _mode,
                      );
                      if (mounted) await _open();
                    } finally {
                      if (mounted) setState(() => _busy = false);
                    }
                  }),
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(_busy ? '正在准备…' : '开始新一轮练习'),
          ),
        ],
      ),
    );
  }
}

class _PracticePage extends StatefulWidget {
  const _PracticePage({required this.store});
  final AppStore store;
  @override
  State<_PracticePage> createState() => _PracticePageState();
}

class _PracticePageState extends State<_PracticePage>
    with WidgetsBindingObserver {
  PracticeSession? _session;
  StudyCard? _card;
  String _displaySource = '';
  final _elapsed = Stopwatch();
  bool _busy = true, _revealed = false;
  bool _enrollingMistakes = false;
  bool _hasChoices = false;
  bool _hasMatches = false;
  bool _hasTypes = false;
  RecallGrade? _choiceSuggestion;
  var _contentKey = GlobalKey<ContentViewState>();
  int _turn = 0;
  final _keyboardFocus = FocusNode();
  final _scratchpad = ScratchpadController();
  final _scratchpadOpen = ValueNotifier<bool>(false);
  bool _foreground =
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  void _setScratchpadOpen(bool open) {
    if (_scratchpadOpen.value == open) return;
    _scratchpadOpen.value = open;
  }

  void _toggleScratchpad() => _setScratchpadOpen(!_scratchpadOpen.value);

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final handled =
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.keyD ||
        key == LogicalKeyboardKey.keyR ||
        key == LogicalKeyboardKey.digit1 ||
        key == LogicalKeyboardKey.digit2 ||
        key == LogicalKeyboardKey.digit3 ||
        key == LogicalKeyboardKey.numpad1 ||
        key == LogicalKeyboardKey.numpad2 ||
        key == LogicalKeyboardKey.numpad3;
    final focus = FocusManager.instance.primaryFocus?.context;
    if (!handled ||
        _card == null ||
        ModalRoute.of(context)?.isCurrent != true ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        focus?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent || _busy) return KeyEventResult.handled;
    if (key == LogicalKeyboardKey.keyD) {
      _toggleScratchpad();
    } else if (key == LogicalKeyboardKey.keyR) {
      _contentKey.currentState?.replayAudio();
    } else if (key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (!_revealed) {
        _reveal();
      } else if (key == LogicalKeyboardKey.space) {
        _grade(RecallGrade.know);
      }
    } else if (_revealed) {
      final grade =
          (key == LogicalKeyboardKey.digit1 ||
              key == LogicalKeyboardKey.numpad1)
          ? RecallGrade.know
          : (key == LogicalKeyboardKey.digit2 ||
                key == LogicalKeyboardKey.numpad2)
          ? RecallGrade.vague
          : RecallGrade.forgot;
      _grade(grade);
    }
    return KeyEventResult.handled;
  }

  void _syncClock() {
    if (_foreground && !_busy && _card != null) {
      _elapsed.start();
    } else {
      _elapsed.stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _contentKey.currentState?.stopAudio();
    _syncClock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(LiveActivityService.clear('practice'));
    _elapsed.stop();
    _keyboardFocus.dispose();
    _scratchpad.dispose();
    _scratchpadOpen.dispose();
    super.dispose();
  }

  static double? _progress(PracticeSession? session) =>
      session == null || session.total == 0
      ? null
      : (session.completed + session.skipped) / session.total;

  void _syncLiveActivity() {
    if (!LiveActivityService.supported) return;
    final session = _session;
    final card = _card;
    if (!widget.store.preferences.liveActivity ||
        session == null ||
        session.queue.isEmpty ||
        card == null) {
      unawaited(LiveActivityService.clear('practice'));
      return;
    }
    final modeBadge = switch (session.mode) {
      'reverse' => '反向练习',
      'autoChoice' => '自动四选一',
      'autoType' => '自动拼写',
      _ => '专项练习',
    };
    final done = session.completed + session.skipped;
    final title = widget.store.cachedDeck(card.deckId)?.name ?? '专项练习';
    unawaited(
      LiveActivityService.update(
        'practice',
        LiveActivityPayload(
          mode: LiveActivityMode.practice,
          title: title,
          subtitle:
              '已练 $done / ${session.total} 张 · 剩余 ${session.queue.length} 张',
          badge: modeBadge,
          completed: done,
          total: session.total,
          remaining: session.queue.length,
          progress: _progress(session) ?? 0.0,
          deepLink: 'mecard://practice',
        ),
        enabled: widget.store.preferences.liveActivity,
      ),
    );
  }

  String? _distractorDeckId;
  Map<String, String>? _distractorPool;

  Future<void> _load() async {
    _contentKey.currentState?.stopAudio();
    try {
      final session = await widget.store.preparePractice();
      final card = session == null || session.queue.isEmpty
          ? null
          : await widget.store.card(session.queue.first);
      var displaySource = card?.source ?? '';
      if (card != null && session != null && session.mode != 'standard') {
        List<String> distractors = const <String>[];
        if (session.mode == 'autoChoice') {
          // 会话内按牌组一次性采样并缓存答案池，避免每切一张卡重复随机全表扫描并解析 80 张卡片。
          if (_distractorPool == null || _distractorDeckId != card.deckId) {
            _distractorDeckId = card.deckId;
            _distractorPool = await widget.store.deckAnswerPool(card.deckId);
          }
          distractors = [
            for (final entry in _distractorPool!.entries)
              if (entry.key != card.id) entry.value,
          ];
        }
        displaySource = transformCardForPracticeMode(
          card.source,
          session.mode,
          distractorAnswers: distractors,
          seed: card.id.hashCode ^ session.attempts,
        );
      }
      if (mounted) {
        final justCompleted =
            _session != null &&
            _session!.queue.isNotEmpty &&
            session != null &&
            session.queue.isEmpty;
        // 切换卡片或进入练习完成页时自动清空草稿笔迹。
        _scratchpad.clear();
        setState(() {
          _session = session;
          _card = card;
          _displaySource = displaySource;
          if (session == null || session.queue.isEmpty || card == null) {
            _scratchpadOpen.value = false;
          }
          _turn++;
          _revealed = false;
          final parsedCard = card == null
              ? null
              : CardSyntaxParser().parse(displaySource);
          _hasChoices =
              parsedCard != null && parsedCard.questionChoices.isNotEmpty;
          _hasMatches =
              parsedCard != null && parsedCard.questionMatches.isNotEmpty;
          _hasTypes = parsedCard != null && parsedCard.questionTypes.isNotEmpty;
          _choiceSuggestion = null;
          _contentKey = GlobalKey<ContentViewState>();
          _busy = false;
          _elapsed.reset();
          _syncClock();
        });
        _syncLiveActivity();
        if (justCompleted) AppHaptics.medium(context);
      }
    } catch (e, stack) {
      DiagnosticLog.instance.error('加载专项练习', e, stack);
      if (mounted) {
        setState(() => _busy = false);
        _toast(context, '$e');
      }
    }
  }

  void _reveal() {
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
    RecallGrade? suggestion = choiceOutcome == null
        ? null
        : _choiceGrade(choiceOutcome);
    if (matchOutcome != null) {
      final matchSuggestion = _matchGrade(matchOutcome);
      if (suggestion == null || matchSuggestion.score < suggestion.score) {
        suggestion = matchSuggestion;
      }
    }
    if (_hasTypes) {
      final typeSuggestion = _typeGrade(content!.evaluateQuestionTypes());
      if (typeSuggestion != null &&
          (suggestion == null || typeSuggestion.score < suggestion.score)) {
        suggestion = typeSuggestion;
      }
    }
    AppHaptics.light(context);
    setState(() {
      _revealed = true;
      _choiceSuggestion = suggestion;
    });
  }

  Future<void> _grade(RecallGrade grade) async {
    if (_busy) return;
    if (grade == RecallGrade.forgot) {
      AppHaptics.light(context);
    } else {
      AppHaptics.selection(context);
    }
    _contentKey.currentState?.stopAudio();
    await _action(context, () async {
      if (!mounted) return;
      setState(() => _busy = true);
      try {
        _elapsed.stop();
        await widget.store.gradePractice(
          grade,
          elapsedMs: _elapsed.elapsedMilliseconds,
        );
        await _load();
      } finally {
        if (mounted) {
          setState(() => _busy = false);
          _syncClock();
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final card = _card;
    final layout = CardReadingLayout.of(context, widget.store.preferences);
    final c = Theme.of(context).colorScheme;
    return Focus(
      focusNode: _keyboardFocus,
      autofocus: true,
      onKeyEvent: _key,
      child: PopScope(
        canPop: !_busy,
        child: Scaffold(
          extendBodyBehindAppBar: true,
          backgroundColor: _settingsCanvas(c),
          appBar: AppBar(
            clipBehavior: Clip.none,
            forceMaterialTransparency: true,
            elevation: 0,
            scrolledUnderElevation: 0,
            flexibleSpace: FloatingHeader(
              backgroundColor: _settingsCanvas(c),
              overhang: 16,
              child: const SizedBox.expand(),
            ),
            leading: _appearanceBack(context),
            title: Text(session?.queue.isEmpty == true ? '练习完成' : '专项练习'),
            actions: [
              if (card != null) ...[
                _GlassToolbar(
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: _scratchpadOpen,
                      builder: (context, open, _) => ScratchpadToggleButton(
                        active: open,
                        controller: _scratchpad,
                        shortcutHint: 'D',
                        onPressed: _busy ? null : _toggleScratchpad,
                      ),
                    ),
                    _FavoriteButton(
                      store: widget.store,
                      card: card,
                      grouped: true,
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
                child: _ContentTransition(
                  child: KeyedSubtree(
                    key: ValueKey(
                      session == null ||
                              card == null && session.queue.isNotEmpty
                          ? 'loading'
                          : session.queue.isEmpty
                          ? 'complete'
                          : 'practice',
                    ),
                    child: session == null
                        ? Center(
                            child: _busy
                                ? const AppProgress(CircularProgressIndicator())
                                : TextButton(
                                    onPressed: _load,
                                    child: const Text('重新加载练习'),
                                  ),
                          )
                        : session.queue.isEmpty
                        ? _summary(session)
                        : card == null
                        ? const Center(
                            child: AppProgress(CircularProgressIndicator()),
                          )
                        : Column(
                            children: [
                              Expanded(
                                child: ValueListenableBuilder<bool>(
                                  valueListenable: _scratchpadOpen,
                                  builder: (context, open, child) =>
                                      ScratchpadOverlay(
                                        controller: _scratchpad,
                                        active: open,
                                        toolbarTop: layout.compact ? 4 : 8,
                                        onClose: () =>
                                            _setScratchpadOpen(false),
                                        child: child!,
                                      ),
                                  child: Column(
                                    children: [
                                      ValueListenableBuilder<bool>(
                                        valueListenable: _scratchpadOpen,
                                        builder: (context, open, child) =>
                                            AnimatedOpacity(
                                              opacity: open ? 0 : 1,
                                              duration: _duration(context, 180),
                                              child: child,
                                            ),
                                        child: Padding(
                                          padding: layout.progressPadding,
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              Text(
                                                '已掌握 ${session.completed} / ${session.total} 张 · 已作答 ${session.attempts} 次${switch (session.mode) {
                                                  'reverse' => ' · 反面考正面',
                                                  'autoChoice' => ' · 自动四选一',
                                                  'autoType' => ' · 自动拼写',
                                                  _ => '',
                                                }}',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: c.onSurfaceVariant,
                                                ),
                                              ),
                                              SizedBox(height: layout.gap),
                                              _SmoothProgress(
                                                value: _progress(session)!,
                                                minHeight: 4,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: AnimatedSwitcher(
                                          duration: _duration(context, 260),
                                          switchInCurve: Curves.easeOutCubic,
                                          switchOutCurve: Curves.easeInCubic,
                                          layoutBuilder: (current, previous) =>
                                              Stack(
                                                fit: StackFit.expand,
                                                children: [
                                                  for (final child in previous)
                                                    IgnorePointer(child: child),
                                                  ?current,
                                                ],
                                              ),
                                          child: ValueListenableBuilder<bool>(
                                            key: ValueKey(_turn),
                                            valueListenable: _scratchpadOpen,
                                            builder: (context, open, child) =>
                                                SingleChildScrollView(
                                                  physics: open
                                                      ? const NeverScrollableScrollPhysics()
                                                      : null,
                                                  padding: layout.pagePadding,
                                                  child: child,
                                                ),
                                            child: ReadingCardSurface(
                                              layout: layout,
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.stretch,
                                                children: [
                                                  ContentView(
                                                    key: _contentKey,
                                                    source: _displaySource,
                                                    store: widget.store,
                                                    revealed: _revealed,
                                                    autoPlay: true,
                                                    compact: layout.compact,
                                                    onTypeSubmitted: _revealed
                                                        ? null
                                                        : _reveal,
                                                  ),
                                                  SizedBox(
                                                    height: layout.compact
                                                        ? 8
                                                        : 16,
                                                  ),
                                                  if (!_revealed &&
                                                      widget
                                                          .store
                                                          .preferences
                                                          .showRecallHint)
                                                    Text(
                                                      _hasChoices
                                                          ? '选择答案，提交后查看解析'
                                                          : _hasMatches
                                                          ? '点击左右两项完成配对，提交后查看解析'
                                                          : _hasTypes
                                                          ? '输入拼写后回车或点击揭晓核对'
                                                          : '先主动回忆，再揭晓答案',
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        color:
                                                            c.onSurfaceVariant,
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              Padding(
                                padding: layout.actionPadding,
                                child: IgnorePointer(
                                  ignoring: _busy,
                                  child: _StudyActionSwitcher(
                                    revealed: _revealed,
                                    rating: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          _choiceSuggestion != null
                                              ? '建议评分：${_choiceSuggestion!.label} · 可按实际记忆调整'
                                              : '专项练习不会改变长期排期',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: c.onSurfaceVariant,
                                          ),
                                        ),
                                        SizedBox(
                                          height: layout.compact ? 6 : 12,
                                        ),
                                        Row(
                                          children: [
                                            for (final (index, grade)
                                                in _recallChoices.indexed) ...[
                                              if (index > 0)
                                                const SizedBox(width: 8),
                                              Expanded(
                                                child: Builder(
                                                  builder: (_) {
                                                    final colors = switch (grade) {
                                                      RecallGrade.forgot => (
                                                        c.errorContainer,
                                                        c.onErrorContainer,
                                                      ),
                                                      RecallGrade.vague => (
                                                        c.tertiaryContainer,
                                                        c.onTertiaryContainer,
                                                      ),
                                                      RecallGrade.know => (
                                                        c.primaryContainer,
                                                        c.onPrimaryContainer,
                                                      ),
                                                      RecallGrade.familiar => (
                                                        c.secondaryContainer,
                                                        c.onSecondaryContainer,
                                                      ),
                                                    };
                                                    return FilledButton(
                                                      style: FilledButton.styleFrom(
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 8,
                                                              vertical: 14,
                                                            ),
                                                        backgroundColor:
                                                            colors.$1,
                                                        foregroundColor:
                                                            colors.$2,
                                                        side:
                                                            grade ==
                                                                _choiceSuggestion
                                                            ? BorderSide(
                                                                color:
                                                                    colors.$2,
                                                                width: 2,
                                                              )
                                                            : BorderSide.none,
                                                      ),
                                                      onPressed: () =>
                                                          _grade(grade),
                                                      child: Column(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          Text(
                                                            grade.label,
                                                            style:
                                                                const TextStyle(
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w700,
                                                                ),
                                                          ),
                                                          if (!layout
                                                              .compact) ...[
                                                            const SizedBox(
                                                              height: 4,
                                                            ),
                                                            Text(
                                                              grade ==
                                                                          RecallGrade
                                                                              .forgot ||
                                                                      grade ==
                                                                          RecallGrade
                                                                              .vague
                                                                  ? '稍后再来'
                                                                  : '完成这张',
                                                              style:
                                                                  const TextStyle(
                                                                    fontSize:
                                                                        10,
                                                                  ),
                                                            ),
                                                          ],
                                                        ],
                                                      ),
                                                    );
                                                  },
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ),
                                    reveal: SizedBox(
                                      width: double.infinity,
                                      child: FilledButton.icon(
                                        onPressed: _reveal,
                                        icon: Icon(
                                          _hasChoices || _hasMatches
                                              ? Icons.fact_check_outlined
                                              : Icons.visibility_outlined,
                                        ),
                                        label: Text(
                                          _hasChoices || _hasMatches
                                              ? '提交答案'
                                              : '揭晓答案',
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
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
    );
  }

  Future<void> _enrollMistakes(List<String> ids) async {
    if (_enrollingMistakes) return;
    setState(() => _enrollingMistakes = true);
    try {
      await _action(context, () async {
        final spreadDays = await _chooseEnrollmentSpread(
          context,
          widget.store,
          ids,
        );
        if (!mounted || spreadDays == null) return;
        await widget.store.enroll(ids, spreadDays: spreadDays);
        if (mounted) _toast(context, '已把 ${ids.length} 张错题加入计划');
      });
    } finally {
      if (mounted) setState(() => _enrollingMistakes = false);
    }
  }

  Widget _summary(PracticeSession session) => _CompletionView(
    store: widget.store,
    label: '专项练习完成',
    children: [
      const Text(
        '又巩固了一轮',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 24),
      _AppearanceCard(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('掌握 ${session.completed} 张 · 作答 ${session.attempts} 次'),
              const SizedBox(height: 12),
              Text(
                '首次回忆正确 ${session.firstRecalled} / ${session.answered.length} 张',
              ),
              if (session.skipped > 0) Text('跳过 ${session.skipped} 张已删除的卡片'),
              const SizedBox(height: 12),
              const Text('每日任务和长期复习排期保持原样。', style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
      ),
      if (session.mistakes.isNotEmpty)
        _PracticeMistakesSection(
          store: widget.store,
          mistakes: session.mistakes,
          enrolling: _enrollingMistakes,
          onEnroll: _enrollMistakes,
        ),
      const SizedBox(height: 24),
      FilledButton(
        onPressed: () => Navigator.maybePop(context),
        child: const Text('完成'),
      ),
    ],
  );
}

/// 专项练习完成页错题汇总与计划外入队入口：按数据版本缓存批量查询，避免重建时重复查库。
class _PracticeMistakesSection extends StatefulWidget {
  const _PracticeMistakesSection({
    required this.store,
    required this.mistakes,
    required this.enrolling,
    required this.onEnroll,
  });

  final AppStore store;
  final List<String> mistakes;
  final bool enrolling;
  final ValueChanged<List<String>> onEnroll;

  @override
  State<_PracticeMistakesSection> createState() =>
      _PracticeMistakesSectionState();
}

class _PracticeMistakesSectionState extends State<_PracticeMistakesSection> {
  List<StudyCard> _cards = const [];
  List<String> _outsidePlan = const [];
  int _revision = -1;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    widget.store.dataRevision.addListener(_onStoreChanged);
    _reload();
  }

  @override
  void didUpdateWidget(_PracticeMistakesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.dataRevision.removeListener(_onStoreChanged);
      widget.store.dataRevision.addListener(_onStoreChanged);
      _revision = -1;
    }
    if (!listEquals(oldWidget.mistakes, widget.mistakes)) {
      _revision = -1;
    }
    _reload();
  }

  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() => _reload();

  Future<void> _reload() async {
    final rev = widget.store.dataRevision.value;
    if (_revision == rev) return;
    _revision = rev;
    final gen = ++_generation;
    final ids = widget.mistakes;
    final results = await Future.wait<Object?>([
      Future.wait([for (final id in ids) widget.store.card(id)]),
      widget.store.outsidePlan(ids),
    ]);
    if (!mounted || gen != _generation) return;
    final loadedCards = (results[0] as List<StudyCard?>)
        .whereType<StudyCard>()
        .toList();
    final outside = results[1] as List<String>;
    setState(() {
      _cards = loadedCards;
      _outsidePlan = outside;
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _AppearanceHeader('本轮需巩固', Icons.psychology_outlined),
      _AppearanceCard(
        child: Column(
          children: [
            for (final card in _cards)
              ListTile(
                title: Text(
                  _short(card.source, 80),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: _FavoriteButton(store: widget.store, card: card),
                onTap: () => _push(
                  context,
                  _CardPage(
                    store: widget.store,
                    cardId: card.id,
                    cardIds: widget.mistakes,
                  ),
                ),
              ),
          ],
        ),
      ),
      // 练习可以包含计划外的资料，答错的卡片正适合进入长期复习。
      if (_outsidePlan.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: OutlinedButton.icon(
            onPressed: widget.enrolling
                ? null
                : () => widget.onEnroll(_outsidePlan),
            icon: const Icon(Icons.playlist_add_rounded),
            label: Text('把 ${_outsidePlan.length} 张计划外错题加入计划'),
          ),
        ),
    ],
  );
}
