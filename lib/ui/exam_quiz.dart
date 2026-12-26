part of 'app.dart';

@visibleForTesting
Widget examQuizSetupForTesting({
  required AppStore store,
  required DeckData deck,
  required Duration customDuration,
}) => _ExamQuizSetupPage(
  store: store,
  deck: deck,
  customDuration: customDuration,
);

class _ExamQuizSetupPage extends StatefulWidget {
  const _ExamQuizSetupPage({
    required this.store,
    required this.deck,
    this.focus,
    this.chapter,
    this.tag,
    this.customDuration,
  });

  final AppStore store;
  final DeckData deck;
  final String? focus, chapter, tag;
  final Duration? customDuration;

  @override
  State<_ExamQuizSetupPage> createState() => _ExamQuizSetupPageState();
}

class _ExamQuizSetupPageState extends State<_ExamQuizSetupPage> {
  static const _focusOptions = {
    'all': '全部卡片',
    'favorite': '收藏卡片',
    'difficult': '最近难卡',
    'leech': '反复遗忘卡片',
  };
  late String _focus = _focusOptions.containsKey(widget.focus)
      ? widget.focus!
      : 'all';
  late String? _chapter = widget.chapter;
  late String? _tag = widget.tag;
  late final _chapters = widget.store.planningChapters(widget.deck.id);
  late final _tags = widget.store.tags(widget.deck.id);
  late Future<int> _count = _countCards();
  late int _minutes = widget.customDuration == null ? 0 : -1;
  int _limit = 20;
  bool _shuffle = true;
  bool _busy = false;

  String? get _focusFilter => _focus == 'all' ? null : _focus;
  Duration? get _timeLimit => switch (_minutes) {
    -1 => widget.customDuration,
    0 => null,
    _ => Duration(minutes: _minutes),
  };

  Future<int> _countCards() => widget.store.cardCount(
    deckId: widget.deck.id,
    focus: _focusFilter,
    chapter: _chapter,
    tag: _tag,
  );

  void _setFilter(VoidCallback change) => setState(() {
    change();
    _count = _countCards();
  });

  Future<void> _start() async {
    if (_busy) return;
    setState(() => _busy = true);
    final timeLimit = _timeLimit;
    await _action(context, () async {
      try {
        final cards = await widget.store.cards(
          deckId: widget.deck.id,
          focus: _focusFilter,
          chapter: _chapter,
          tag: _tag,
          limit: _limit,
          randomOrder: _shuffle,
        );
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        if (cards.isNotEmpty) {
          await _push(
            context,
            _ExamQuizPage(
              store: widget.store,
              cards: cards,
              timeLimit: timeLimit,
            ),
          );
        }
        if (mounted) setState(() => _count = _countCards());
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) => _SettingsDetail(
    title: '限时模考',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: _ExamBadge(widget.deck.name, Icons.layers_outlined),
        ),
        const SizedBox(height: 12),
        FutureBuilder<int>(
          future: _count,
          builder: (context, snapshot) {
            final count = snapshot.connectionState == ConnectionState.done
                ? snapshot.data
                : null;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton(
                  style: _examButtonStyle,
                  onPressed: _busy || count == null || count == 0
                      ? null
                      : _start,
                  child: Text(_busy ? '正在准备…' : '开始模考'),
                ),
                const SizedBox(height: 8),
                Text(
                  snapshot.hasError
                      ? '读取模考范围失败'
                      : count == null
                      ? '正在读取模考范围…'
                      : '当前条件共命中 $count 张卡片',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (count == 0) _settingsFootnote(context, '当前范围没有卡片，请调整筛选条件。'),
              ],
            );
          },
        ),
        const _AppearanceHeader('模考设置', Icons.tune_rounded, top: 16),
        _AppearanceCard(
          child: Column(
            children: [
              _AppearanceMenu(
                title: '模考范围',
                value: _focus,
                options: _focusOptions,
                onChanged: (value) => _setFilter(() => _focus = value),
              ),
              _settingsDivider,
              FutureBuilder<List<String>>(
                future: _chapters,
                builder: (_, snapshot) => _AppearanceMenu<String?>(
                  title: '章节',
                  value: _chapter,
                  options: {
                    null: '所有章节',
                    '': '未分类',
                    for (final chapter in snapshot.data ?? widget.deck.chapters)
                      if (chapter.isNotEmpty) chapter: chapter,
                    if (_chapter != null && _chapter!.isNotEmpty)
                      _chapter: _chapter!,
                  },
                  onChanged: (value) => _setFilter(() => _chapter = value),
                ),
              ),
              _settingsDivider,
              FutureBuilder<List<String>>(
                future: _tags,
                builder: (_, snapshot) => _AppearanceMenu<String?>(
                  title: '标签',
                  value: _tag,
                  options: {
                    null: '所有标签',
                    for (final tag in snapshot.data ?? const <String>[])
                      tag: tag,
                    ?_tag: ?_tag,
                  },
                  onChanged: (value) => _setFilter(() => _tag = value),
                ),
              ),
              _settingsDivider,
              _AppearanceMenu(
                title: '题量',
                value: _limit,
                options: const {10: '10 题', 20: '20 题', 30: '30 题', 50: '50 题'},
                onChanged: (value) => setState(() => _limit = value),
              ),
              _settingsDivider,
              _AppearanceMenu(
                title: '倒计时',
                value: _minutes,
                options: {
                  0: '不限时',
                  10: '10 分钟',
                  15: '15 分钟',
                  30: '30 分钟',
                  60: '60 分钟',
                  if (widget.customDuration case final duration?)
                    -1: _examClockText(duration.inSeconds),
                },
                onChanged: (value) => setState(() => _minutes = value),
              ),
              _settingsDivider,
              GlassSwitchListTile(
                title: const Text('随机打乱顺序'),
                value: _shuffle,
                onChanged: (value) => setState(() => _shuffle = value),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

final _examButtonStyle = FilledButton.styleFrom(
  shape: const StadiumBorder(),
  minimumSize: const Size(0, 48),
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  visualDensity: VisualDensity.standard,
);

/// 沿用 `_GlassChoice` 的纯正液态玻璃胶囊按钮：
/// - 常态为通透液态玻璃，禁用仅降文字透明度，不叠灰色实心块；
/// - 强调/选中态使用 `tintedControlStyleOf` 着色玻璃，随全局透明度自适应前景色。
class _ExamGlassButton extends StatelessWidget {
  const _ExamGlassButton({
    required this.label,
    required this.onPressed,
    this.emphasized = false,
    this.selected = false,
    this.horizontalPadding = 10,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool emphasized;
  final bool selected;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final glass = LiquidGlassScope.of(context);
    final active = emphasized || selected;
    final tint = active ? colors.primary : null;
    final tintedAlpha = active && glass
        ? LiquidGlassScope.tintedControlStyleOf(context, colors.primary).tint.a
        : 1.0;
    final enabledForeground = !active
        ? colors.onSurface
        : tintedAlpha >= .45
        ? colors.onPrimary
        : colors.primary;
    final disabledForeground = colors.onSurface.withValues(alpha: .38);
    return _GlassGroup(
      pill: true,
      tintColor: onPressed == null ? null : tint,
      child: TextButton(
        style: TextButton.styleFrom(
          shape: const StadiumBorder(),
          foregroundColor: enabledForeground,
          disabledForegroundColor: disabledForeground,
          backgroundColor: Colors.transparent,
          disabledBackgroundColor: Colors.transparent,
          minimumSize: const Size(44, 48),
          padding: EdgeInsets.symmetric(
            horizontal: horizontalPadding,
            vertical: 10,
          ),
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ).merge(glass ? ElasticPress.buttonStyle : null),
        onPressed: onPressed,
        child: Text(label, textAlign: TextAlign.center),
      ),
    );
  }
}

String _examClockText(int seconds) {
  final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
  final rest = (seconds % 60).toString().padLeft(2, '0');
  return '$minutes:$rest';
}

enum _ExamStatus {
  correct('答对'),
  vague('模糊'),
  incorrect('答错'),
  unanswered('未答');

  const _ExamStatus(this.label);
  final String label;

  static _ExamStatus fromGrade(RecallGrade grade) => switch (grade) {
    RecallGrade.know || RecallGrade.familiar => correct,
    RecallGrade.vague => vague,
    RecallGrade.forgot => incorrect,
  };
}

typedef _ExamResult = ({
  StudyCard card,
  String summary,
  _ExamStatus status,
  bool marked,
});

class _ExamQuestion {
  _ExamQuestion(this.card);

  final StudyCard card;
  final contentKey = GlobalKey<ContentViewState>();
  late final _parsed = CardSyntaxParser().parse(card.source);
  late final _hasChoices = _parsed.questionChoices.isNotEmpty;
  late final _hasMatches = _parsed.questionMatches.isNotEmpty;
  late final _hasTypes = _parsed.questionTypes.isNotEmpty;
  bool get objective => _hasChoices || _hasMatches || _hasTypes;
  bool marked = false;
  _ExamStatus? selfAssessment;
  bool get answered =>
      selfAssessment != null ||
      (contentKey.currentState?.objectiveAnswerProgress.started ?? false);

  void stopAudio() => contentKey.currentState?.stopAudio();

  _ExamResult finish() {
    var status = selfAssessment ?? _ExamStatus.unanswered;
    final content = contentKey.currentState;
    final progress = content?.objectiveAnswerProgress;
    if (content != null && progress != null && progress.started) {
      final grades = [
        if (content.submitChoices(allowIncomplete: true) case final choice?)
          _choiceGrade(choice),
        if (content.submitMatches(allowIncomplete: true) case final match?)
          _matchGrade(match),
        ?_typeGrade(content.evaluateQuestionTypes()),
        if (!progress.complete) RecallGrade.vague,
      ];
      if (grades.isNotEmpty) {
        status = _ExamStatus.fromGrade(
          grades.reduce((a, b) => a.score <= b.score ? a : b),
        );
      }
    }

    final front = maskedContentText(
      _parsed.nodes
          .takeWhile((node) => node.kind != 'answer')
          .where(
            (node) =>
                node.choice == null &&
                node.matchQuestion == null &&
                node.typeQuestion == null,
          ),
    ).replaceAll(_whitespacePattern, ' ').trim();
    final summary = front.isEmpty
        ? [
            if (_hasChoices) '选择题',
            if (_hasMatches) '匹配题',
            if (_hasTypes) '拼写题',
          ].join(' / ')
        : front;
    return (card: card, summary: summary, status: status, marked: marked);
  }
}

class _ExamQuizPage extends StatefulWidget {
  const _ExamQuizPage({
    required this.store,
    required this.cards,
    required this.timeLimit,
  });

  final AppStore store;
  final List<StudyCard> cards;
  final Duration? timeLimit;

  @override
  State<_ExamQuizPage> createState() => _ExamQuizPageState();
}

class _ExamQuizPageState extends State<_ExamQuizPage>
    with WidgetsBindingObserver {
  late final _questions = widget.cards.map(_ExamQuestion.new).toList();
  final _visited = <int>{0};
  final _keyboardFocus = FocusNode();
  final _scratchpad = ScratchpadController();
  final _elapsed = WidgetsBinding.instance.samplingClock.stopwatch();
  late final _clock = ValueNotifier(widget.timeLimit ?? Duration.zero);
  Timer? _timer;
  List<_ExamResult>? _results;
  int _index = 0;
  bool _scratchOpen = false;
  bool _dialogOpen = false;
  DateTime? _examDeadline;
  bool _examUrgentNotified = false;

  _ExamQuestion get _current => _questions[_index];
  int get _answered => _questions.where((q) => q.answered).length;
  Duration? get _remaining => switch (widget.timeLimit) {
    final limit? => limit - _elapsed.elapsed,
    null => null,
  };

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    if (binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed) {
      _elapsed.start();
      _refreshExamDeadline();
      _scheduleTimer();
      _syncLiveActivity();
    }
  }

  void _refreshExamDeadline() {
    final remaining = _remaining;
    _examDeadline = remaining == null ? null : DateTime.now().add(remaining);
  }

  String _formatExamClock(Duration d) {
    final sec = d.inSeconds.clamp(0, 99 * 3600);
    final m = sec ~/ 60;
    final s = sec % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  void _syncLiveActivity({bool paused = false}) {
    if (!LiveActivityService.supported) return;
    if (!widget.store.preferences.liveActivity || _results != null) {
      unawaited(LiveActivityService.clear('exam'));
      return;
    }
    final remaining = _remaining;
    final limit = widget.timeLimit;
    final urgent = remaining != null && remaining <= const Duration(minutes: 2);
    final total = _questions.length;
    final answered = _answered;
    final title = widget.cards.isNotEmpty
        ? (widget.store.cachedDeck(widget.cards.first.deckId)?.name ?? '限时模考')
        : '限时模考';
    final deadline = !paused ? _examDeadline : null;
    final startMs = deadline != null && limit != null
        ? deadline.subtract(limit).millisecondsSinceEpoch
        : null;
    unawaited(
      LiveActivityService.update(
        'exam',
        LiveActivityPayload(
          mode: LiveActivityMode.exam,
          title: title,
          subtitle: paused
              ? '模考已暂停 · 第 ${_index + 1}/$total 题'
              : '第 ${_index + 1}/$total 题 · 已答 $answered 题',
          badge: limit != null ? (urgent ? '即将交卷' : '限时模考') : '模拟测验',
          completed: answered,
          total: total,
          remaining: (total - answered).clamp(0, total),
          progress: total > 0 ? (answered / total).clamp(0.0, 1.0) : 0.0,
          timerStartEpochMs: startMs,
          timerEndEpochMs: deadline?.millisecondsSinceEpoch,
          countsDown: deadline != null,
          paused: paused && remaining != null,
          pausedClockText: paused && remaining != null
              ? _formatExamClock(remaining)
              : null,
          urgent: urgent,
          deepLink: 'mecard://exam',
        ),
        enabled: widget.store.preferences.liveActivity,
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_results != null) return;
    if (state == AppLifecycleState.resumed) {
      _elapsed.start();
      _refreshExamDeadline();
      _scheduleTimer();
      _syncLiveActivity();
    } else {
      _elapsed.stop();
      _examDeadline = null;
      _timer?.cancel();
      _current.stopAudio();
      _syncLiveActivity(paused: true);
    }
  }

  void _scheduleTimer() {
    _timer?.cancel();
    final remaining = _remaining;
    if (remaining == null) return;
    final microseconds = remaining.inMicroseconds;
    final untilNextSecond =
        (microseconds - 1) % Duration.microsecondsPerSecond + 1;
    _timer = Timer(
      Duration(microseconds: microseconds <= 0 ? 0 : untilNextSecond),
      () {
        final remaining = _remaining!;
        if (remaining <= Duration.zero) {
          _finish();
        } else {
          _clock.value = remaining;
          if (!_examUrgentNotified && remaining <= const Duration(minutes: 2)) {
            _examUrgentNotified = true;
            _syncLiveActivity();
          }
          _scheduleTimer();
        }
      },
    );
  }

  void _onObjectiveProgressChanged() {
    if (_results == null) {
      setState(() {});
      _syncLiveActivity();
    }
  }

  void _goTo(int index) {
    if (index == _index || index < 0 || index >= _questions.length) return;
    _current.stopAudio();
    _scratchpad.clear();
    _keyboardFocus.requestFocus();
    setState(() {
      _index = index;
      _visited.add(index);
    });
    _syncLiveActivity();
  }

  void _toggleMark() {
    AppHaptics.selection(context);
    setState(() => _current.marked = !_current.marked);
  }

  void _toggleScratchpad() => setState(() => _scratchOpen = !_scratchOpen);

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (event is! KeyDownEvent ||
        _dialogOpen ||
        ModalRoute.of(context)?.isCurrent != true ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed ||
        focused?.widget is EditableText ||
        focused?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        _goTo(_index - 1);
      case LogicalKeyboardKey.arrowRight:
        _goTo(_index + 1);
      case LogicalKeyboardKey.keyM:
        _toggleMark();
      case LogicalKeyboardKey.keyG:
        _showAnswerGrid();
      case LogicalKeyboardKey.keyD:
        _toggleScratchpad();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _showAnswerGrid() async {
    if (_dialogOpen || _results != null) return;
    _keyboardFocus.requestFocus();
    _dialogOpen = true;
    Future<int?>? closed;
    final picked = await showGlassSheet<int>(
      context: context,
      builder: (context) {
        closed = ModalRoute.of<int>(context)?.completed;
        return Padding(
          key: const ValueKey('exam-answer-sheet'),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '答题卡 $_answered / ${_questions.length}',
                semanticsLabel: '答题卡，已答 $_answered 题，共 ${_questions.length} 题',
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontSize: 20, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              Flexible(child: _answerGrid(context)),
              const SizedBox(height: 12),
              _dialogActions(
                context,
                cancelLabel: '关闭',
                confirmLabel: '提前交卷',
                onCancel: () => Navigator.pop(context),
                onConfirm: () => Navigator.pop(context, -1),
              ),
            ],
          ),
        );
      },
    );
    if (mounted && _results == null && picked != null && picked >= 0) {
      _goTo(picked);
    }
    await closed;
    _dialogOpen = false;
    if (mounted && _results == null && picked == -1) {
      await _requestSubmit();
    }
  }

  Widget _answerGrid(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * .42,
    ),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _ExamBadge.status(
                '已答',
                _ExamStatus.correct,
                icon: Icons.check_rounded,
              ),
              _ExamBadge.status(
                '未答',
                _ExamStatus.unanswered,
                icon: Icons.circle_outlined,
              ),
              _ExamBadge.status(
                '待复查',
                _ExamStatus.vague,
                icon: Icons.flag_rounded,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (index, question) in _questions.indexed)
                _answerGridCell(context, index, question),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _answerGridCell(
    BuildContext context,
    int index,
    _ExamQuestion question,
  ) {
    final colors = Theme.of(context).colorScheme;
    final current = index == _index;
    final (fill, foreground) = current
        ? (colors.primary, colors.onPrimary)
        : question.answered
        ? (colors.primaryContainer, colors.onPrimaryContainer)
        : question.marked
        ? (colors.tertiaryContainer, colors.onTertiaryContainer)
        : (colors.surfaceContainerHighest, colors.onSurfaceVariant);
    return Semantics(
      label:
          '第 ${index + 1} 题，${question.answered ? '已答' : '未答'}'
          '${question.marked ? '，待复查' : ''}',
      selected: current,
      child: TextButton(
        style: TextButton.styleFrom(
          shape: AppShape.all(14),
          foregroundColor: foreground,
          backgroundColor: fill,
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        onPressed: () => Navigator.pop(context, index),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${index + 1}'),
            const SizedBox(width: 3),
            Icon(
              question.answered ? Icons.check_rounded : Icons.circle_outlined,
              size: 13,
            ),
            if (question.marked) ...[
              const SizedBox(width: 3),
              const Icon(Icons.flag_rounded, size: 13),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _requestExit() async {
    if (_dialogOpen || _results != null) return;
    if (_answered > 0) {
      _dialogOpen = true;
      final confirmed = await _confirm(
        context,
        '退出模考？',
        '本次作答将被清除。',
        confirmLabel: '退出模考',
        destructive: true,
      );
      _dialogOpen = false;
      if (!confirmed || !mounted || _results != null) return;
    }
    _timer?.cancel();
    _elapsed.stop();
    Navigator.of(context).pop();
  }

  Future<void> _requestSubmit() async {
    if (_dialogOpen || _results != null) return;
    final missing = _questions.length - _answered;
    if (missing > 0) {
      _dialogOpen = true;
      final confirmed = await _confirm(
        context,
        '确认交卷',
        '还有 $missing 题未作答，确认交卷？',
        confirmLabel: '交卷',
      );
      _dialogOpen = false;
      if (!confirmed || !mounted || _results != null) return;
    }
    _finish();
  }

  void _finish() {
    if (!mounted || _results != null) return;
    _timer?.cancel();
    _elapsed.stop();
    _current.stopAudio();
    unawaited(LiveActivityService.clear('exam'));
    AppHaptics.medium(context);
    // 提交会解锁 ContentView 的判定样式。同一帧卸载考场，
    // 避免任何已评分的题面经由转场或退场帧显示。
    setState(() => _results = _questions.map((q) => q.finish()).toList());
    final examRoute = ModalRoute.of(context);
    if (examRoute != null && examRoute.isActive && !examRoute.isCurrent) {
      Navigator.of(context).popUntil((route) => identical(route, examRoute));
    }
  }

  @override
  void dispose() {
    final binding = WidgetsBinding.instance;
    binding.removeObserver(this);
    unawaited(LiveActivityService.clear('exam'));
    _timer?.cancel();
    _elapsed.stop();
    _clock.dispose();
    _keyboardFocus.dispose();
    _scratchpad.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    if (results != null) {
      final limit = widget.timeLimit;
      final elapsed = _elapsed.elapsed;
      return _ExamQuizReportPage(
        store: widget.store,
        results: results,
        elapsed: limit != null && elapsed > limit ? limit : elapsed,
        timeLimit: limit,
      );
    }
    final colors = Theme.of(context).colorScheme;
    final canvas = _settingsCanvas(colors);
    final layout = CardReadingLayout.of(context, widget.store.preferences);
    final timed = widget.timeLimit != null;
    final scaler = MediaQuery.textScalerOf(context);
    final titleHeight = scaler.scale(20) * 1.25;
    final clockHeight = math.max(14.0, scaler.scale(12) * 1.25) + 4;
    final toolbarHeight = math.max(
      timed ? 72.0 : kToolbarHeight,
      16 + titleHeight + (timed ? clockHeight : 0),
    );
    return Focus(
      focusNode: _keyboardFocus,
      autofocus: true,
      onKeyEvent: _key,
      child: PopScope<void>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _requestExit();
        },
        child: Scaffold(
          backgroundColor: canvas,
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            clipBehavior: Clip.none,
            forceMaterialTransparency: true,
            elevation: 0,
            scrolledUnderElevation: 0,
            flexibleSpace: FloatingHeader(
              backgroundColor: canvas,
              overhang: 16,
              child: const SizedBox.expand(),
            ),
            toolbarHeight: toolbarHeight,
            leading: _appearanceBack(context, onPressed: _requestExit),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    '第 ${_index + 1} / ${_questions.length} 题',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 20,
                      height: 1.25,
                      fontWeight: FontWeight.w500,
                      color: colors.onSurface,
                    ),
                  ),
                ),
                if (timed) ...[
                  const SizedBox(height: 2),
                  Semantics(
                    label: '剩余时间',
                    child: ValueListenableBuilder(
                      valueListenable: _clock,
                      builder: (_, remaining, _) {
                        final warning = remaining < const Duration(minutes: 1);
                        final color = warning
                            ? colors.error
                            : colors.onSurfaceVariant;
                        return FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.timer_outlined,
                                size: 14,
                                color: color,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _examClockText(
                                  (remaining.inMicroseconds /
                                          Duration.microsecondsPerSecond)
                                      .ceil(),
                                ),
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.25,
                                  fontWeight: warning
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  color: color,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              _GlassToolbar(
                children: [
                  ScratchpadToggleButton(
                    controller: _scratchpad,
                    active: _scratchOpen,
                    onPressed: _toggleScratchpad,
                    shortcutHint: 'D',
                  ),
                  IconButton(
                    tooltip: _current.marked ? '取消待复查 · 按 M' : '标记待复查 · 按 M',
                    isSelected: _current.marked,
                    icon: const Icon(Icons.flag_outlined),
                    selectedIcon: Icon(
                      Icons.flag_rounded,
                      color: colors.primary,
                    ),
                    onPressed: _toggleMark,
                  ),
                ],
              ),
              const SizedBox(width: 16),
            ],
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: layout.maxWidth),
                child: Column(
                  children: [
                    Expanded(
                      child: ScratchpadOverlay(
                        controller: _scratchpad,
                        active: _scratchOpen,
                        onClose: _toggleScratchpad,
                        child: IndexedStack(
                          index: _index,
                          sizing: StackFit.expand,
                          children: [
                            for (
                              var index = 0;
                              index < _questions.length;
                              index++
                            )
                              if (_visited.contains(index))
                                _questionBody(index, layout)
                              else
                                const SizedBox.shrink(),
                          ],
                        ),
                      ),
                    ),
                    _bottomBar(layout),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _questionBody(int index, CardReadingLayout layout) {
    final question = _questions[index];
    return TickerMode(
      enabled: index == _index,
      child: SingleChildScrollView(
        primary: false,
        padding: layout.pagePadding.add(
          const EdgeInsets.only(top: 12, bottom: 8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ReadingCardSurface(
              layout: layout,
              child: ContentView(
                key: question.contentKey,
                source: question.card.source,
                store: widget.store,
                revealed: false,
                compact: layout.compact,
                lockClozeAndMaskReveal: true,
                onObjectiveProgressChanged: _onObjectiveProgressChanged,
              ),
            ),
            if (!question.objective)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _assessmentBar(question),
              ),
          ],
        ),
      ),
    );
  }

  Widget _assessmentBar(_ExamQuestion question) {
    const options = {
      _ExamStatus.correct: '有把握',
      _ExamStatus.vague: '模糊',
      _ExamStatus.incorrect: '不会',
    };
    return _GlassGooSurface(
      child: Row(
        children: [
          for (final entry in options.entries) ...[
            if (entry.key != options.keys.first) const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                selected: question.selfAssessment == entry.key,
                child: _ExamGlassButton(
                  label: entry.value,
                  selected: question.selfAssessment == entry.key,
                  horizontalPadding: 6,
                  onPressed: () {
                    AppHaptics.selection(context);
                    setState(() {
                      question.selfAssessment =
                          question.selfAssessment == entry.key
                          ? null
                          : entry.key;
                    });
                  },
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _bottomBar(CardReadingLayout layout) {
    final last = _index == _questions.length - 1;
    return Padding(
      padding: layout.actionPadding,
      child: _GlassGooSurface(
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: _ExamGlassButton(
                label: '上一题',
                horizontalPadding: 6,
                onPressed: _index == 0 ? null : () => _goTo(_index - 1),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 4,
              child: _ExamGlassButton(
                label: '答题卡 $_answered / ${_questions.length}',
                horizontalPadding: 6,
                onPressed: _showAnswerGrid,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 3,
              child: _ExamGlassButton(
                label: last ? '交卷' : '下一题',
                emphasized: true,
                horizontalPadding: 6,
                onPressed: last ? _requestSubmit : () => _goTo(_index + 1),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExamBadge extends StatelessWidget {
  const _ExamBadge(this.label, [this.icon]) : status = null;
  const _ExamBadge.status(this.label, this.status, {this.icon});

  final String label;
  final IconData? icon;
  final _ExamStatus? status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (fill, foreground) = switch (status) {
      _ExamStatus.correct => (
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      _ExamStatus.vague => (
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
      ),
      _ExamStatus.incorrect => (colors.errorContainer, colors.onErrorContainer),
      _ExamStatus.unanswered => (
        colors.surfaceContainerHighest,
        colors.onSurfaceVariant,
      ),
      null => (colors.secondaryContainer, colors.onSecondaryContainer),
    };
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: fill.withValues(alpha: .75),
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: foreground),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  color: foreground,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExamQuizReportPage extends StatefulWidget {
  const _ExamQuizReportPage({
    required this.store,
    required this.results,
    required this.elapsed,
    required this.timeLimit,
  });

  final AppStore store;
  final List<_ExamResult> results;
  final Duration elapsed;
  final Duration? timeLimit;

  @override
  State<_ExamQuizReportPage> createState() => _ExamQuizReportPageState();
}

class _ExamQuizReportPageState extends State<_ExamQuizReportPage> {
  bool _onlyWeak = false;
  bool _enrolling = false;
  late final _weak = widget.results
      .where((r) => r.status != _ExamStatus.correct)
      .toList();
  late final _wrong = _weak
      .where((r) => r.status == _ExamStatus.incorrect)
      .toList();
  late final _counts = {
    for (final status in _ExamStatus.values)
      status: widget.results.where((result) => result.status == status).length,
  };

  Future<void> _enroll() => _action(context, () async {
    setState(() => _enrolling = true);
    try {
      final cards = await Future.wait(
        _wrong.map((result) => widget.store.card(result.card.id)),
      );
      final ids = [
        for (final card in cards)
          if (card != null && card.plan != 'active') card.id,
      ];
      await widget.store.bulkUpdate(ids, {'plan': 'active'});
      if (mounted) {
        _toast(
          context,
          ids.isEmpty ? '没有可加入的错题' : '已将 ${ids.length} 张错题加入学习计划',
        );
      }
    } finally {
      if (mounted) setState(() => _enrolling = false);
    }
  });

  Future<void> _retake() => _push(
    context,
    _ExamQuizPage(
      store: widget.store,
      cards: _weak.map((result) => result.card).toList(),
      timeLimit: widget.timeLimit,
    ),
    replace: true,
  );

  @override
  Widget build(BuildContext context) {
    final results = widget.results;
    final score = (_counts[_ExamStatus.correct]! * 100 / results.length)
        .round();
    final average = widget.elapsed.inSeconds ~/ results.length;
    final theme = Theme.of(context);
    return _SettingsDetail(
      title: '模考成绩单',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AppearanceCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Text(
                    '得分率 $score%',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineLarge?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final status in _ExamStatus.values)
                        _ExamBadge.status(
                          '${status.label} ${_counts[status]}',
                          status,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _ExamBadge(
                        '总用时 ${_examClockText(widget.elapsed.inSeconds)}',
                        Icons.timer_outlined,
                      ),
                      _ExamBadge('平均每题 ${_examClockText(average)}'),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (_weak.isNotEmpty) ...[
            const SizedBox(height: 12),
            _GlassGooSurface(
              child: Row(
                children: [
                  Expanded(
                    child: _ExamGlassButton(
                      label: '错题重考',
                      emphasized: true,
                      onPressed: _enrolling ? null : _retake,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ExamGlassButton(
                      label: '加入学习计划',
                      onPressed: _enrolling || _wrong.isEmpty ? null : _enroll,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          _GlassSegments<bool>(
            options: const {false: '全部', true: '仅错题与待巩固'},
            value: _onlyWeak,
            onChanged: (value) => setState(() => _onlyWeak = value),
          ),
          const SizedBox(height: 12),
          if (_onlyWeak && _weak.isEmpty) const Text('本次没有待巩固题目'),
          for (final (index, result) in results.indexed)
            if (!_onlyWeak || result.status != _ExamStatus.correct)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _AppearanceCard(
                  child: _SettingsPageLink(
                    page: _ExamQuizReviewPage(
                      store: widget.store,
                      number: index + 1,
                      result: result,
                    ),
                    radius: BorderRadius.circular(24),
                    builder: (onTap) => _StatusEntryTile(
                      icon: result.marked
                          ? Icons.flag_rounded
                          : Icons.description_outlined,
                      title: '第 ${index + 1} 题',
                      badge:
                          result.status.label + (result.marked ? ' · 待复查' : ''),
                      badgeHighlight: result.status == _ExamStatus.correct,
                      subtitle: result.summary.isEmpty
                          ? null
                          : result.summary.characters.take(80).toString(),
                      onTap: onTap,
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class _ExamQuizReviewPage extends StatelessWidget {
  const _ExamQuizReviewPage({
    required this.store,
    required this.number,
    required this.result,
  });

  final AppStore store;
  final int number;
  final _ExamResult result;

  @override
  Widget build(BuildContext context) => _SettingsDetail(
    title: '第 $number 题 · 答案复盘',
    child: ReadingCardSurface(
      layout: CardReadingLayout.of(context, store.preferences),
      child: ContentView(
        source: result.card.source,
        store: store,
        revealed: true,
        interactive: false,
      ),
    ),
  );
}
