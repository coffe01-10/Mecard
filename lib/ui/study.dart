part of 'app.dart';

const _recallChoices = [
  RecallGrade.know,
  RecallGrade.vague,
  RecallGrade.forgot,
];

RecallGrade _choiceGrade(ChoiceOutcome outcome) => switch (outcome) {
  ChoiceOutcome.correct => RecallGrade.know,
  ChoiceOutcome.partial => RecallGrade.vague,
  ChoiceOutcome.incorrect => RecallGrade.forgot,
};

RecallGrade _matchGrade(MatchOutcome outcome) => switch (outcome) {
  MatchOutcome.correct => RecallGrade.know,
  MatchOutcome.partial => RecallGrade.vague,
  MatchOutcome.incorrect => RecallGrade.forgot,
};

/// 复用的“手动调整到期日”玻璃弹窗，供卡片详情页与牌组批量操作共用。
Future<DateTime?> _pickRescheduleDate(
  BuildContext context, {
  required int count,
}) async {
  final now = DateTime.now();
  DateTime atDays(int days) =>
      DateTime(now.year, now.month, now.day + days, now.hour, now.minute);
  final choice = await showGlassDialog<String>(
    context: context,
    builder: (dialogContext) {
      final colors = Theme.of(dialogContext).colorScheme;
      final glass = LiquidGlassScope.of(dialogContext);
      const itemShape = RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
      );
      Widget option(String id, IconData icon, String title, String subtitle) =>
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            leading: Icon(icon, size: 20),
            title: Text(title),
            subtitle: Text(
              subtitle,
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
            shape: itemShape,
            onTap: () => Navigator.pop(dialogContext, id),
          );
      return GlassAlertDialog(
        title: Text(count == 1 ? '调整下次复习日期' : '调整 $count 张卡片的到期日'),
        content: SizedBox(
          width: 300,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '仅调整到期时间并解除搁置，保留已有记忆稳定性与历史记录；未加入计划的卡片会同步加入计划。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                option('0', Icons.today_rounded, '今天', '立即纳入今日待复习'),
                option('1', Icons.wb_twilight_rounded, '明天', '1 天后到期'),
                option('3', Icons.event_rounded, '3 天后', '3 天后到期'),
                option('7', Icons.date_range_rounded, '7 天后', '1 周后到期'),
                option('30', Icons.calendar_month_rounded, '30 天后', '1 个月后到期'),
                option(
                  'custom',
                  Icons.edit_calendar_rounded,
                  '选择具体日期…',
                  '打开日历自选',
                ),
              ],
            ),
          ),
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonal(
              style: FilledButton.styleFrom(
                shape: const StadiumBorder(),
                minimumSize: const Size(0, 48),
                backgroundColor: glass ? glassFillOf(colors) : null,
                foregroundColor: colors.onSurface,
              ).merge(glass ? ElasticPress.buttonStyle : null),
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
          ),
        ],
      );
    },
  );
  if (choice == null || !context.mounted) return null;
  if (choice == 'custom') {
    final picked = LiquidGlassScope.of(context)
        ? await _pickGlassDate(
            context,
            initial: DateTime(now.year, now.month, now.day + 1),
            first: dayStart(now),
            last: DateTime(now.year + 10, now.month, now.day),
            title: '调整复习日期',
          )
        : await showDatePicker(
            context: context,
            initialDate: DateTime(now.year, now.month, now.day + 1),
            firstDate: DateTime(now.year, now.month, now.day),
            lastDate: DateTime(now.year + 10, now.month, now.day),
          );
    if (picked == null) return null;
    return DateTime(
      picked.year,
      picked.month,
      picked.day,
      now.hour,
      now.minute,
    );
  }
  return atDays(int.parse(choice));
}

RecallGrade? _typeGrade(List<TypeEvaluation> evaluations) {
  if (evaluations.isEmpty) return null;
  if (evaluations.every((e) => e.exactMatch)) return RecallGrade.know;
  final worst = evaluations
      .map((e) => e.similarity)
      .reduce((a, b) => a < b ? a : b);
  return worst >= 0.7 ? RecallGrade.vague : RecallGrade.forgot;
}

class _StudyPage extends StatefulWidget {
  const _StudyPage({required this.store, this.deckId});
  final AppStore store;

  /// Studies only this deck's share of today's queue.
  final String? deckId;
  @override
  State<_StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends State<_StudyPage> with WidgetsBindingObserver {
  StudySession? _session;
  StudyCard? _card;
  DeckData? _deck;
  bool _revealed = false, _busy = true;
  int _undoCount = 0;
  bool get _undoAvailable => _undoCount > 0;
  bool _backwards = false;
  bool _planPaused = false;
  bool _hasChoices = false;
  bool _hasMatches = false;
  bool _hasTypes = false;
  RecallGrade? _choiceSuggestion;
  var _contentKey = GlobalKey<ContentViewState>();
  int _turn = 0;
  final _watch = Stopwatch();
  final _keyboardFocus = FocusNode(debugLabel: 'study-keyboard');
  final _scratchpad = ScratchpadController();
  final _scratchpadOpen = ValueNotifier<bool>(false);
  // 单卡计时与自动倒计时揭晓（仅开启相关设置或番茄钟时才启动周期 Timer，保证零空转开销）
  Timer? _tickTimer;
  final _cardElapsedSec = ValueNotifier<int>(0);
  // 轻量化番茄钟状态：用局部 ValueNotifier 驱动倒计时文本，避免每秒触发整张学习卡重绘。
  bool _pomoEnabled = false;
  bool _pomoPaused = false;
  final _pomoState = ValueNotifier<({int remainingSec, bool isBreak})>((
    remainingSec: 25 * 60,
    isBreak: false,
  ));
  DateTime? _pomoPeriodStart;
  DateTime? _pomoPeriodEnd;
  DateTime? _handsFreeThinkEnd;
  int _prefetchRunId = 0;
  // 听觉免手背诵模式（Hands-free）
  bool _handsFree = false;
  bool _handsFreeAutoAdvance = true;
  int _handsFreeThinkSeconds = 5;
  int _handsFreeRunId = 0;
  String _handsFreeStage = '';
  final _handsFreeSpeechOwner = Object();
  bool _triggeredStudySync = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tickTimer?.cancel();
    _handsFreeRunId++;
    CardSpeechController.instance.stop(owner: _handsFreeSpeechOwner);
    unawaited(LiveActivityService.clear('study'));
    _watch.stop();
    _cardElapsedSec.dispose();
    _pomoState.dispose();
    _keyboardFocus.dispose();
    _scratchpad.dispose();
    _scratchpadOpen.dispose();
    super.dispose();
  }

  void _syncTickTimer() {
    final prefs = widget.store.preferences;
    final needTick =
        !_planPaused &&
        _card != null &&
        (prefs.showCardTimer ||
            (prefs.autoRevealSeconds > 0 && !_revealed) ||
            (_pomoEnabled && !_pomoPaused));
    if (!needTick) {
      _tickTimer?.cancel();
      _tickTimer = null;
      return;
    }
    _tickTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final sec = _watch.elapsed.inSeconds;
      if (_cardElapsedSec.value != sec) {
        _cardElapsedSec.value = sec;
      }
      final autoSec = widget.store.preferences.autoRevealSeconds;
      if (autoSec > 0 &&
          !_revealed &&
          !_busy &&
          !_scratchpadOpen.value &&
          !_hasChoices &&
          !_hasMatches &&
          sec >= autoSec) {
        _reveal();
      }
      if (_pomoEnabled && !_pomoPaused) {
        final current = _pomoState.value;
        if (current.remainingSec > 1) {
          _pomoState.value = (
            remainingSec: current.remainingSec - 1,
            isBreak: current.isBreak,
          );
        } else {
          final nextBreak = !current.isBreak;
          _pomoState.value = (
            remainingSec: nextBreak ? 5 * 60 : 25 * 60,
            isBreak: nextBreak,
          );
          _syncPomoWindow();
          _syncLiveActivity();
          _toast(
            context,
            nextBreak ? '专注 25 分钟达成！休息 5 分钟再继续' : '休息结束，开始新一轮 25 分钟专注',
          );
        }
      }
    });
  }

  String _formatClock(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  void _syncPomoWindow() {
    if (_pomoEnabled && !_pomoPaused) {
      final state = _pomoState.value;
      final totalSec = state.isBreak ? 5 * 60 : 25 * 60;
      final end = DateTime.now().add(Duration(seconds: state.remainingSec));
      _pomoPeriodEnd = end;
      _pomoPeriodStart = end.subtract(Duration(seconds: totalSec));
    } else {
      _pomoPeriodStart = null;
      _pomoPeriodEnd = null;
    }
  }

  void _syncLiveActivity() {
    if (!LiveActivityService.supported) return;
    final session = _session;
    if (!widget.store.preferences.liveActivity ||
        _planPaused ||
        _card == null ||
        session == null ||
        session.queue.isEmpty) {
      unawaited(LiveActivityService.clear('study'));
      return;
    }
    final completed = session.started;
    final total = session.firstPassTotal;
    final remaining = session.queue.length;
    final progress = total > 0 ? (completed / total).clamp(0.0, 1.0) : 0.0;
    final stageLabel = switch (session.queue.first.stage) {
      'new' => '新学',
      'relearn' => '巩固',
      _ => '复习',
    };
    final title = _deck?.name ?? '每日学习';
    final enabled = widget.store.preferences.liveActivity;

    if (_handsFree) {
      final thinkEnd = _handsFreeThinkEnd;
      final hasThinkTimer =
          thinkEnd != null && thinkEnd.isAfter(DateTime.now());
      final subtitle = hasThinkTimer
          ? '回忆思考中 · 剩余 $remaining 张'
          : (_handsFreeStage.isNotEmpty
                ? _handsFreeStage
                : '$stageLabel中 · 剩余 $remaining 张');
      unawaited(
        LiveActivityService.update(
          'study',
          LiveActivityPayload(
            mode: LiveActivityMode.handsFree,
            title: title,
            subtitle: subtitle,
            badge: '听觉背诵',
            completed: completed,
            total: total,
            remaining: remaining,
            progress: progress,
            timerStartEpochMs: hasThinkTimer
                ? thinkEnd
                      .subtract(Duration(seconds: _handsFreeThinkSeconds))
                      .millisecondsSinceEpoch
                : (_pomoEnabled && !_pomoPaused
                      ? _pomoPeriodStart?.millisecondsSinceEpoch
                      : null),
            timerEndEpochMs: hasThinkTimer
                ? thinkEnd.millisecondsSinceEpoch
                : (_pomoEnabled && !_pomoPaused
                      ? _pomoPeriodEnd?.millisecondsSinceEpoch
                      : null),
            countsDown: hasThinkTimer || (_pomoEnabled && !_pomoPaused),
            deepLink: 'mecard://study',
          ),
          enabled: enabled,
        ),
      );
      return;
    }

    if (_pomoEnabled) {
      final state = _pomoState.value;
      unawaited(
        LiveActivityService.update(
          'study',
          LiveActivityPayload(
            mode: state.isBreak
                ? LiveActivityMode.pomodoroBreak
                : LiveActivityMode.pomodoroFocus,
            title: title,
            subtitle: _pomoPaused
                ? '计时已暂停 · $stageLabel剩余 $remaining 张'
                : (state.isBreak
                      ? '放松片刻 · 今日已完成 ${session.completed} 张'
                      : '$stageLabel中 · 剩余 $remaining 张'),
            badge: state.isBreak ? '短暂休息' : '番茄专注',
            completed: completed,
            total: total,
            remaining: remaining,
            progress: progress,
            timerStartEpochMs: !_pomoPaused
                ? _pomoPeriodStart?.millisecondsSinceEpoch
                : null,
            timerEndEpochMs: !_pomoPaused
                ? _pomoPeriodEnd?.millisecondsSinceEpoch
                : null,
            countsDown: !_pomoPaused,
            paused: _pomoPaused,
            pausedClockText: _pomoPaused
                ? _formatClock(state.remainingSec)
                : null,
            deepLink: 'mecard://study',
          ),
          enabled: enabled,
        ),
      );
      return;
    }

    unawaited(
      LiveActivityService.update(
        'study',
        LiveActivityPayload(
          mode: LiveActivityMode.study,
          title: title,
          subtitle: '今日已完成 ${session.completed} 张 · 剩余 $remaining 张',
          badge: '$stageLabel中',
          completed: completed,
          total: total,
          remaining: remaining,
          progress: progress,
          deepLink: 'mecard://study',
        ),
        enabled: enabled,
      ),
    );
  }

  void _stopHandsFree({bool keepEnabled = false}) {
    _handsFreeRunId++;
    _handsFreeThinkEnd = null;
    CardSpeechController.instance.stop(owner: _handsFreeSpeechOwner);
    if (!keepEnabled && _handsFree && mounted) {
      setState(() {
        _handsFree = false;
        _handsFreeStage = '';
      });
    } else if (mounted && _handsFreeStage.isNotEmpty) {
      setState(() => _handsFreeStage = '');
    }
    _syncLiveActivity();
  }

  String _cleanSpeechText(String raw) => raw
      .replaceAll(RegExp(r'\[(图片|图片遮挡|音频[^\]]*|朗读)\]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  Future<void> _runHandsFreeCycle() async {
    if (!_handsFree || _card == null || _planPaused || !mounted) return;
    final runId = ++_handsFreeRunId;
    final card = _card!;
    final parsed = parseCardContentCached(card.source);
    final qText = _cleanSpeechText(parsed.questionText);
    final aText = _cleanSpeechText(parsed.answerText);
    final prefs = widget.store.preferences;

    if (qText.isEmpty) {
      setState(() => _handsFreeStage = '题面无可朗读文字，请手动学习');
      _syncLiveActivity();
      return;
    }
    setState(() => _handsFreeStage = '正在朗读题面…');
    _syncLiveActivity();
    final questionPlayed = await CardSpeechController.instance.playClip(
      _handsFreeSpeechOwner,
      'hf-q-${card.id}',
      SpeechUtterance(
        qText,
        language: prefs.speechLanguage,
        rate: prefs.speechRate,
      ),
    );
    if (!mounted || runId != _handsFreeRunId || !_handsFree) return;
    if (!questionPlayed) {
      setState(() => _handsFreeStage = '题面朗读未完成，请手动学习');
      _syncLiveActivity();
      return;
    }

    if (!_revealed) {
      _handsFreeThinkEnd = DateTime.now().add(
        Duration(seconds: _handsFreeThinkSeconds),
      );
      _syncLiveActivity();
      for (var remain = _handsFreeThinkSeconds; remain > 0; remain--) {
        if (!mounted || runId != _handsFreeRunId || !_handsFree || _revealed) {
          break;
        }
        setState(() => _handsFreeStage = '回忆思考 ${remain}s…');
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      _handsFreeThinkEnd = null;
      if (!mounted || runId != _handsFreeRunId || !_handsFree) return;
      if (!_revealed && !_hasChoices && !_hasMatches) {
        _reveal();
      }
    }

    if (!_revealed) {
      setState(() => _handsFreeStage = '请完成题目并手动评分');
      _syncLiveActivity();
      return;
    }
    if (aText.isEmpty) {
      setState(() => _handsFreeStage = '答案无可朗读文字，请手动评分');
      _syncLiveActivity();
      return;
    }
    setState(() => _handsFreeStage = '正在朗读答案…');
    _syncLiveActivity();
    final answerPlayed = await CardSpeechController.instance.playClip(
      _handsFreeSpeechOwner,
      'hf-a-${card.id}',
      SpeechUtterance(
        aText,
        language: prefs.speechLanguage,
        rate: prefs.speechRate,
      ),
    );
    if (!mounted || runId != _handsFreeRunId || !_handsFree) return;
    if (!answerPlayed) {
      setState(() => _handsFreeStage = '答案朗读未完成，请手动评分');
      _syncLiveActivity();
      return;
    }

    if (_handsFreeAutoAdvance && _revealed && !_busy) {
      if (mounted) setState(() => _handsFreeStage = '即将进入下一张…');
      _syncLiveActivity();
      await Future<void>.delayed(const Duration(milliseconds: 1800));
      if (!mounted || runId != _handsFreeRunId || !_handsFree || _busy) return;
      await _grade(RecallGrade.know);
    } else if (mounted && runId == _handsFreeRunId) {
      setState(() => _handsFreeStage = '已播完，请手动评分');
      _syncLiveActivity();
    }
  }

  Future<void> _openFocusToolsDialog() async {
    var handsFree = _handsFree;
    var thinkSec = _handsFreeThinkSeconds;
    var autoAdvance = _handsFreeAutoAdvance;
    var pomoEnabled = _pomoEnabled;
    var pomoBreak = _pomoState.value.isBreak;
    var pomoPaused = _pomoPaused;
    var pomoRemainingSec = _pomoState.value.remainingSec;
    await showGlassDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => GlassAlertDialog(
          title: const Text('专注与听背辅助'),
          content: SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GlassSwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('听觉免手背诵模式'),
                    subtitle: const Text('自动朗读题面 → 停顿思考 → 翻面朗读答案'),
                    value: handsFree,
                    onChanged: (v) => setDialogState(() => handsFree = v),
                  ),
                  if (handsFree) ...[
                    _AppearanceMenu<int>(
                      contentPadding: EdgeInsets.zero,
                      title: '思考停顿时间',
                      value: thinkSec,
                      options: const {3: '3 秒', 5: '5 秒', 8: '8 秒', 12: '12 秒'},
                      onChanged: (v) => setDialogState(() => thinkSec = v),
                    ),
                    GlassSwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('播完自动进入下一张'),
                      subtitle: const Text('默认按“认识”推进；关闭则等待手动评分'),
                      value: autoAdvance,
                      onChanged: (v) => setDialogState(() => autoAdvance = v),
                    ),
                  ],
                  _settingsDivider,
                  GlassSwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('专注番茄钟（25/5 分钟）'),
                    subtitle: Text(
                      pomoEnabled
                          ? '当前${pomoBreak ? '休息' : '专注'}剩余 ${_formatClock(pomoRemainingSec)}${pomoPaused ? '（已暂停）' : ''}'
                          : '顶部显示柔和倒计时胶囊，不打断复习流',
                    ),
                    value: pomoEnabled,
                    onChanged: (v) => setDialogState(() => pomoEnabled = v),
                  ),
                  if (pomoEnabled)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: _GlassGooSurface(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _GlassChoice(
                              compact: true,
                              icon: Icons.restart_alt_rounded,
                              label: '重置 25:00',
                              onPressed: () => setDialogState(() {
                                pomoBreak = false;
                                pomoPaused = false;
                                pomoRemainingSec = 25 * 60;
                              }),
                            ),
                            _GlassChoice(
                              compact: true,
                              selected: pomoPaused,
                              icon: pomoPaused
                                  ? Icons.play_arrow_rounded
                                  : Icons.pause_rounded,
                              label: pomoPaused ? '继续计时' : '暂停计时',
                              onPressed: () => setDialogState(
                                () => pomoPaused = !pomoPaused,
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
          actions: [
            _dialogActions(
              context,
              confirmLabel: '应用',
              onCancel: () => Navigator.pop(dialogContext),
              onConfirm: () {
                Navigator.pop(dialogContext);
                final wasHandsFree = _handsFree;
                setState(() {
                  _handsFree = handsFree;
                  _handsFreeThinkSeconds = thinkSec;
                  _handsFreeAutoAdvance = autoAdvance;
                  _pomoEnabled = pomoEnabled;
                  if (pomoEnabled) {
                    _pomoPaused = pomoPaused;
                    _pomoState.value = (
                      remainingSec: pomoRemainingSec,
                      isBreak: pomoBreak,
                    );
                  } else {
                    _pomoPaused = false;
                    _pomoState.value = (remainingSec: 25 * 60, isBreak: false);
                  }
                });
                _syncPomoWindow();
                _syncTickTimer();
                _syncLiveActivity();
                if (handsFree && !wasHandsFree) {
                  unawaited(_runHandsFreeCycle());
                } else if (!handsFree && wasHandsFree) {
                  _stopHandsFree();
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  void _setScratchpadOpen(bool open) {
    if (_scratchpadOpen.value == open) return;
    _scratchpadOpen.value = open;
  }

  void _toggleScratchpad() {
    if (_busy) return;
    _setScratchpadOpen(!_scratchpadOpen.value);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_pomoEnabled && !_pomoPaused && _pomoPeriodEnd != null) {
        final left = _pomoPeriodEnd!.difference(DateTime.now()).inSeconds;
        if (left > 0) {
          _pomoState.value = (
            remainingSec: left,
            isBreak: _pomoState.value.isBreak,
          );
        } else {
          final nextBreak = !_pomoState.value.isBreak;
          _pomoState.value = (
            remainingSec: nextBreak ? 5 * 60 : 25 * 60,
            isBreak: nextBreak,
          );
          _syncPomoWindow();
        }
      }
      if (!_planPaused && _card != null) _watch.start();
      _syncTickTimer();
      _syncLiveActivity();
      if (_session?.day != widget.store.studyDayKey(DateTime.now())) _load();
    } else {
      _watch.stop();
      _tickTimer?.cancel();
      _tickTimer = null;
      _stopHandsFree(keepEnabled: true);
    }
  }

  Future<void> _load({bool backwards = false}) async {
    _contentKey.currentState?.stopAudio();
    final prefetchId = ++_prefetchRunId;
    try {
      // 将彼此独立的会话、撤销计数与学习计划配置并行拉取，大幅压缩切卡等待延迟。
      final stage1 = await Future.wait([
        widget.store.activeSession(deckId: widget.deckId),
        widget.store.undoCount(),
        widget.store.learningPlanSettings(),
      ]);
      final session = stage1[0] as StudySession;
      final undoCount = stage1[1] as int;
      final plan = stage1[2] as LearningPlanSettings;

      final needBudgetCheck = session.queue.isNotEmpty && plan.dailyMinutes > 0;
      final stage2 = await Future.wait([
        session.queue.isEmpty
            ? Future<StudyCard?>.value(null)
            : widget.store.card(session.queue.first.cardId),
        if (needBudgetCheck) widget.store.budgetOverridden(),
        if (needBudgetCheck) widget.store.studySummary(),
      ]);
      final card = stage2[0] as StudyCard?;
      final deck = card == null
          ? null
          : widget.store.cachedDeck(card.deckId) ??
                await widget.store.deck(card.deckId);
      final paused =
          needBudgetCheck &&
          !(stage2[1] as bool) &&
          ((stage2[2] as Map<String, dynamic>)['elapsed'] as int) >=
              plan.dailyMinutes * 60000;
      if (mounted) {
        // 切换卡片、撤销回退或进入暂停/完成页时自动清空草稿笔迹。
        _scratchpad.clear();
        // 使用共享解析缓存，使稍后挂载的 ContentView 直接零解析复用同一语法树。
        final parsedCard = card == null
            ? null
            : parseCardContentCached(card.source, stripDuplicateFront: true);
        setState(() {
          _planPaused = paused;
          if (paused || card == null) _scratchpadOpen.value = false;
          _session = session;
          _card = card;
          _deck = deck;
          _revealed = false;
          _hasChoices =
              parsedCard != null && parsedCard.questionChoices.isNotEmpty;
          _hasMatches =
              parsedCard != null && parsedCard.questionMatches.isNotEmpty;
          _hasTypes = parsedCard != null && parsedCard.questionTypes.isNotEmpty;
          _choiceSuggestion = null;
          _contentKey = GlobalKey<ContentViewState>();
          _busy = false;
          _undoCount = undoCount;
          _backwards = backwards;
          _turn++;
        });
        _watch.stop();
        _watch.reset();
        _cardElapsedSec.value = 0;
        if (!paused && card != null) _watch.start();
        _syncTickTimer();
        _syncLiveActivity();
        if (_handsFree && !paused && card != null) {
          unawaited(_runHandsFreeCycle());
        } else {
          _stopHandsFree(keepEnabled: true);
        }
        // 低优先级预热队列中的下一张卡片及其媒体到内存缓存，连刷图文卡更流畅。
        if (!paused && session.queue.length >= 2) {
          unawaited(_prefetchNextCard(session.queue[1].cardId, prefetchId));
        }
        if (session.queue.isEmpty && !_triggeredStudySync) {
          _triggeredStudySync = true;
          unawaited(
            WebDavSyncService.tryAutoSync(widget.store, trigger: 'study'),
          );
        } else if (session.queue.isNotEmpty) {
          _triggeredStudySync = false;
        }
      }
    } catch (e, stack) {
      DiagnosticLog.instance.error('加载学习任务', e, stack);
      if (mounted) {
        setState(() => _busy = false);
        _toast(context, '$e');
      }
    }
  }

  Future<void> _prefetchNextCard(String nextCardId, int runId) async {
    try {
      final next = await widget.store.card(nextCardId);
      if (!mounted || runId != _prefetchRunId || next == null) return;
      if (mayContainMediaRef(next.source)) {
        for (final mediaId in mediaIdsIn(next.source).take(3)) {
          if (!mounted || runId != _prefetchRunId) return;
          await widget.store.media(mediaId);
        }
      }
    } catch (_) {
      // 预热失败静默忽略，切卡时由主流程正常兜底加载。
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
    _syncTickTimer();
  }

  Future<void> _grade(RecallGrade grade) async {
    final queue = _session?.queue;
    if (_busy || queue == null || queue.isEmpty) return;
    switch (grade) {
      case RecallGrade.familiar:
        AppHaptics.medium(context);
      case RecallGrade.forgot:
        AppHaptics.light(context);
      case RecallGrade.know || RecallGrade.vague:
        AppHaptics.selection(context);
    }
    _stopHandsFree(keepEnabled: true);
    _contentKey.currentState?.stopAudio();
    setState(() => _busy = true);
    _watch.stop();
    try {
      final graded = await widget.store.grade(
        grade,
        elapsedMs: _watch.elapsedMilliseconds,
        deckId: widget.deckId,
        displayed: queue.first,
      );
      await _load();
      if (!graded && mounted) _toast(context, '学习任务已更新，请回答当前卡片');
    } catch (e, stack) {
      DiagnosticLog.instance.error('学习评分', e, stack);
      if (mounted) {
        setState(() => _busy = false);
        _watch.start();
        _toast(context, '$e');
      }
    }
  }

  Future<void> _pause() => _action(context, () async {
    final queue = _session?.queue;
    if (_busy || queue == null || queue.isEmpty) return;
    AppHaptics.selection(context);
    _stopHandsFree(keepEnabled: true);
    _contentKey.currentState?.stopAudio();
    setState(() => _busy = true);
    _watch.stop();
    try {
      final paused = await widget.store.pauseQueued(
        deckId: widget.deckId,
        displayed: queue.first,
      );
      await _load();
      if (mounted) {
        _toast(
          context,
          paused ? '已暂停这张卡' : '学习任务已更新，请查看当前卡片',
          action: paused ? SnackBarAction(label: '撤销', onPressed: _undo) : null,
        );
      }
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  });

  Future<void> _bury() => _action(context, () async {
    if (_busy || _session == null || _session!.queue.isEmpty) return;
    _contentKey.currentState?.stopAudio();
    setState(() => _busy = true);
    _watch.stop();
    try {
      final buried = await widget.store.buryQueued(
        deckId: widget.deckId,
        displayed: _session!.queue.first,
      );
      await _load();
      if (mounted) {
        _toast(
          context,
          buried ? '已搁置到明天' : '学习任务已更新，请查看当前卡片',
          action: buried ? SnackBarAction(label: '撤销', onPressed: _undo) : null,
        );
      }
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  });

  Future<void> _undo() async {
    if (!mounted || _busy || !_undoAvailable) return;
    AppHaptics.light(context);
    _contentKey.currentState?.stopAudio();
    setState(() => _busy = true);
    _watch.stop();
    try {
      await widget.store.undo();
      await _load(backwards: true);
    } catch (e, stack) {
      DiagnosticLog.instance.error('撤销评分', e, stack);
      if (mounted) {
        setState(() => _busy = false);
        _watch.start();
        _toast(context, '$e');
      }
    }
  }

  Future<void> _edit() async {
    if (_busy || _card == null || _deck == null || _planPaused) return;
    _contentKey.currentState?.stopAudio();
    _watch.stop();
    await _push(
      context,
      _EditorPage(store: widget.store, deck: _deck!, card: _card),
    );
    if (mounted) await _load();
  }

  Future<void> _editMnemonic(StudyCard card) async {
    if (_busy || _planPaused || _card?.id != card.id) return;
    await _editCardMnemonic(context, widget.store, card, (updated) {
      if (_card?.id == updated.id) setState(() => _card = updated);
    });
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final handled =
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.keyZ ||
        key == LogicalKeyboardKey.keyE ||
        key == LogicalKeyboardKey.keyD ||
        key == LogicalKeyboardKey.keyB ||
        key == LogicalKeyboardKey.keyS ||
        key == LogicalKeyboardKey.keyR ||
        key == LogicalKeyboardKey.keyH ||
        key == LogicalKeyboardKey.digit1 ||
        key == LogicalKeyboardKey.digit2 ||
        key == LogicalKeyboardKey.digit3 ||
        key == LogicalKeyboardKey.digit4 ||
        key == LogicalKeyboardKey.numpad1 ||
        key == LogicalKeyboardKey.numpad2 ||
        key == LogicalKeyboardKey.numpad3 ||
        key == LogicalKeyboardKey.numpad4;
    final focus = FocusManager.instance.primaryFocus?.context;
    if (!handled ||
        ModalRoute.of(context)?.isCurrent != true ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        focus?.widget is EditableText ||
        focus?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    if (key != LogicalKeyboardKey.keyZ && (_card == null || _planPaused)) {
      return KeyEventResult.ignored;
    }
    // 按住快捷键只响应一次，避免下一张卡在新一轮按键前被连带评分。
    if (event is! KeyDownEvent || _busy) return KeyEventResult.handled;
    if (key == LogicalKeyboardKey.keyH) {
      return !HardwareKeyboard.instance.isShiftPressed &&
              !_revealed &&
              _contentKey.currentState?.revealNextHint() == true
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.keyZ) {
      _undo();
    } else if (!_planPaused && _card != null) {
      final stage = _session?.queue.firstOrNull?.stage;
      if (key == LogicalKeyboardKey.keyE) {
        _edit();
      } else if (key == LogicalKeyboardKey.keyD) {
        _toggleScratchpad();
      } else if (key == LogicalKeyboardKey.keyB) {
        _bury();
      } else if (key == LogicalKeyboardKey.keyS) {
        _pause();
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
        if (key == LogicalKeyboardKey.digit4 ||
            key == LogicalKeyboardKey.numpad4) {
          if (stage != 'relearn') _grade(RecallGrade.familiar);
        } else {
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
      }
    }
    return KeyEventResult.handled;
  }

  void _help() => showGlassDialog<void>(
    context: context,
    builder: (dialogContext) {
      final colors = Theme.of(dialogContext).colorScheme;
      Widget item(IconData icon, String title, String detail) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              margin: const EdgeInsets.only(top: 1),
              decoration: ShapeDecoration(
                color: colors.primaryContainer.withValues(alpha: .75),
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Icon(icon, size: 17, color: colors.onPrimaryContainer),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
      Widget keyChip(String keyCap, String action) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: ShapeDecoration(
          color: colors.surfaceContainerHighest.withValues(alpha: .65),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '$keyCap ',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: colors.primary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              TextSpan(
                text: action,
                style: TextStyle(
                  fontSize: 11.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
      return GlassAlertDialog(
        title: const Text('学习操作'),
        content: SizedBox(
          width: 310,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                item(
                  Icons.undo_rounded,
                  '连续撤销',
                  '向右拉动至返回图标高亮后松手，或点顶部撤销按钮，支持连续回退多步。',
                ),
                item(
                  Icons.verified_outlined,
                  '已掌握推迟',
                  '长按「认识」浮出「已掌握」，手指移到上方再松手才会大幅推迟复习。',
                ),
                item(
                  Icons.draw_outlined,
                  '透明草稿板',
                  '点顶部画笔演算描摹，收起后恢复卡片操作，切卡自动清屏。',
                ),
                const Divider(height: 12),
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 8),
                  child: Text(
                    '键盘快捷键',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurface,
                    ),
                  ),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    keyChip('空格 / 回车', '揭晓 · 认识'),
                    keyChip('1 / 2 / 3', '认识 / 模糊 / 忘记'),
                    keyChip('4', '已掌握'),
                    keyChip('Z', '撤销'),
                    keyChip('D', '开关草稿板'),
                    keyChip('E', '编辑'),
                    keyChip('B', '搁置'),
                    keyChip('S', '暂停'),
                    keyChip('R', '重播语音'),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style:
                  FilledButton.styleFrom(
                    shape: const StadiumBorder(),
                    minimumSize: const Size(0, 48),
                  ).merge(
                    LiquidGlassScope.of(dialogContext)
                        ? ElasticPress.buttonStyle
                        : null,
                  ),
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('知道了'),
            ),
          ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final layout = CardReadingLayout.of(context, widget.store.preferences);
    final card = _card;
    final session = _session;
    final finished = session != null && session.queue.isEmpty;
    final stage = session?.queue.firstOrNull?.stage;
    final title = switch (stage) {
      'new' => '认识新知识',
      'relearn' => '再回忆一次',
      _ => '唤醒旧记忆',
    };
    final headingText = finished
        ? widget.deckId == null
              ? '今日完成'
              : '牌组完成'
        : _planPaused
        ? '歇一会儿'
        : title;
    final textScaler = MediaQuery.textScalerOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < 380;
    final edge = narrow ? 12.0 : 16.0;
    final leading = _appearanceBack(context);
    final actions = [
      if (card != null && !_planPaused) ...[
        ValueListenableBuilder<bool>(
          valueListenable: _scratchpadOpen,
          builder: (context, open, _) => ScratchpadToggleButton(
            active: open,
            controller: _scratchpad,
            // 评分写库瞬间不切禁用灰态，由回调内拦截 _busy，避免每次点认识时草稿板闪暗。
            onPressed: _toggleScratchpad,
            shortcutHint: 'D',
          ),
        ),
        _FavoriteButton(store: widget.store, card: card, grouped: true),
      ],
      IconButton(
        key: const ValueKey('study-undo-action'),
        tooltip: _undoCount > 1
            ? '撤销上一步（可连续撤销 $_undoCount 步）· 右滑或按 Z'
            : '撤销最近一次操作 · 右滑或按 Z',
        onPressed: !_undoAvailable
            ? null
            : () {
                if (!_busy) _undo();
              },
        icon: const Icon(Icons.undo_rounded),
      ),
      if (card != null && _deck != null && !_planPaused)
        CommonPopupBox(
          enabled: !_busy,
          targetBuilder: (open) => IconButton(
            tooltip: '当前卡片操作',
            onPressed: () {
              if (!_busy) open();
            },
            icon: const Icon(Icons.more_horiz_rounded),
          ),
          popupBuilder: (_) => CommonPopupMenu(
            items: [
              CommonPopupMenuItem(
                label: '编辑当前卡片',
                glyph: Icons.edit_outlined,
                onPressed: _edit,
              ),
              _mnemonicMenuItem(card, () => _editMnemonic(card)),
              if (stage != 'relearn')
                CommonPopupMenuItem(
                  label: '已掌握，大幅推迟',
                  glyph: Icons.verified_outlined,
                  onPressed: () => _grade(RecallGrade.familiar),
                ),
              CommonPopupMenuItem(
                label: '专注与听背模式',
                glyph: Icons.headphones_rounded,
                onPressed: _openFocusToolsDialog,
              ),
              CommonPopupMenuItem(
                label: '标记旗标',
                glyph: Icons.flag_outlined,
                onPressed: () => _action(context, () async {
                  final flag = await _pickCardFlag(context, current: card.flag);
                  if (flag == null) return;
                  await widget.store.setCardFlag([card.id], flag);
                  if (mounted && _card?.id == card.id) {
                    setState(() {
                      _card = _card!.withValues({'flag': flag});
                    });
                  }
                }),
              ),
              CommonPopupMenuItem(
                label: '搁置到明天',
                glyph: Icons.snooze_rounded,
                onPressed: _bury,
              ),
              CommonPopupMenuItem(
                label: '暂停这张卡',
                glyph: Icons.pause_circle_outline,
                onPressed: _pause,
              ),
              CommonPopupMenuItem(
                label: '操作提示与快捷键',
                glyph: Icons.keyboard_outlined,
                onPressed: _help,
              ),
            ],
          ),
        ),
    ];
    final toolbar = _GlassToolbar(children: actions);
    final titleWidth =
        width -
        kToolbarHeight -
        edge -
        (narrow ? 16 : 32) -
        actions.length * 44;
    final stackedHeader =
        titleWidth < textScaler.scale(22) * headingText.length;
    final heading = Text(
      headingText,
      textScaler: stackedHeader ? textScaler : null,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return Focus(
      focusNode: _keyboardFocus,
      autofocus: true,
      onKeyEvent: _key,
      child: PopScope(
        canPop: !_busy,
        child: Scaffold(
          // 口诀弹窗独立避让键盘，底下的评分区保留原有高度。
          resizeToAvoidBottomInset:
              _hasTypes &&
              !_revealed &&
              ModalRoute.isCurrentOf(context) != false,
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
            automaticallyImplyLeading: !stackedHeader,
            leading: stackedHeader ? null : leading,
            titleSpacing: stackedHeader
                ? 0
                : narrow
                ? 8
                : null,
            toolbarHeight: stackedHeader
                ? kToolbarHeight + textScaler.scale(22) * 28 / 22 + 4
                : null,
            excludeHeaderSemantics: stackedHeader,
            title: stackedHeader
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: kToolbarHeight,
                        child: Row(
                          children: [
                            SizedBox(width: kToolbarHeight, child: leading),
                            const Spacer(),
                            toolbar,
                            SizedBox(width: edge),
                          ],
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(edge, 0, edge, 4),
                        child: Semantics(header: true, child: heading),
                      ),
                    ],
                  )
                : heading,
            actions: stackedHeader ? null : [toolbar, SizedBox(width: edge)],
          ),
          body: ValueListenableBuilder<bool>(
            valueListenable: _scratchpadOpen,
            builder: (context, open, child) => _StudySwipeUndo(
              // 草稿板开启时禁用右滑撤销，避免书写横向笔划误触发撤销。
              enabled: !_busy && _undoAvailable && !open,
              onUndo: _undo,
              child: child!,
            ),
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: layout.maxWidth),
                  child: _ContentTransition(
                    child: KeyedSubtree(
                      key: ValueKey(
                        _planPaused
                            ? 'paused'
                            : finished
                            ? 'complete'
                            : session == null || card == null
                            ? 'loading'
                            : 'study',
                      ),
                      child: _planPaused
                          ? _pauseView(context, session!)
                          : finished
                          ? _completion(context, session)
                          : session == null || card == null
                          ? Center(
                              child: _busy
                                  ? const AppProgress(
                                      CircularProgressIndicator(),
                                    )
                                  : OutlinedButton(
                                      onPressed: _load,
                                      child: const Text('重新加载任务'),
                                    ),
                            )
                          : IgnorePointer(
                              ignoring: _busy,
                              child: Column(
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
                                          // 顶部进度栏与专注/计时状态胶囊：关闭学习进度条时，专注计时、听背与自动翻面状态胶囊仍保持可见。
                                          if (widget
                                                  .store
                                                  .preferences
                                                  .showStudyProgress ||
                                              widget
                                                  .store
                                                  .preferences
                                                  .showCardTimer ||
                                              (widget
                                                          .store
                                                          .preferences
                                                          .autoRevealSeconds >
                                                      0 &&
                                                  !_revealed &&
                                                  !_hasChoices &&
                                                  !_hasMatches) ||
                                              _pomoEnabled ||
                                              _handsFree)
                                            ValueListenableBuilder<bool>(
                                              valueListenable: _scratchpadOpen,
                                              builder: (context, open, child) =>
                                                  AnimatedOpacity(
                                                    opacity: open ? 0 : 1,
                                                    duration: _duration(
                                                      context,
                                                      180,
                                                    ),
                                                    child: child,
                                                  ),
                                              child: Padding(
                                                padding: layout.progressPadding,
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment
                                                          .stretch,
                                                  children: [
                                                    if (widget
                                                        .store
                                                        .preferences
                                                        .showStudyProgress) ...[
                                                      Row(
                                                        children: [
                                                          Expanded(
                                                            child: Text(
                                                              '${_deck?.name ?? ''}${card.chapter.isEmpty ? '' : ' / ${card.chapter}'}',
                                                              maxLines: 1,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                              style: TextStyle(
                                                                fontSize: 12,
                                                                color: c
                                                                    .onSurfaceVariant,
                                                              ),
                                                            ),
                                                          ),
                                                          Flexible(
                                                            flex: 2,
                                                            child: Text(
                                                              '首轮 ${session.started}/${session.firstPassTotal} · 重学 ${session.queue.where((e) => e.stage == 'relearn').length}',
                                                              textAlign:
                                                                  TextAlign.end,
                                                              style: TextStyle(
                                                                fontSize: 11,
                                                                color: c
                                                                    .onSurfaceVariant,
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                      SizedBox(
                                                        height: layout.gap,
                                                      ),
                                                      _SmoothProgress(
                                                        value: session
                                                            .firstPassProgress,
                                                        backgroundColor: c
                                                            .surfaceContainerHigh,
                                                      ),
                                                    ],
                                                    if (widget
                                                            .store
                                                            .preferences
                                                            .showCardTimer ||
                                                        (widget
                                                                    .store
                                                                    .preferences
                                                                    .autoRevealSeconds >
                                                                0 &&
                                                            !_revealed &&
                                                            !_hasChoices &&
                                                            !_hasMatches) ||
                                                        _pomoEnabled ||
                                                        _handsFree) ...[
                                                      if (widget
                                                          .store
                                                          .preferences
                                                          .showStudyProgress)
                                                        const SizedBox(
                                                          height: 6,
                                                        ),
                                                      Wrap(
                                                        spacing: 8,
                                                        runSpacing: 6,
                                                        crossAxisAlignment:
                                                            WrapCrossAlignment
                                                                .center,
                                                        children: [
                                                          if (widget
                                                              .store
                                                              .preferences
                                                              .showCardTimer)
                                                            ValueListenableBuilder<
                                                              int
                                                            >(
                                                              valueListenable:
                                                                  _cardElapsedSec,
                                                              builder:
                                                                  (
                                                                    _,
                                                                    sec,
                                                                    _,
                                                                  ) => _Pill(
                                                                    _formatClock(
                                                                      sec,
                                                                    ),
                                                                    icon: Icons
                                                                        .timer_outlined,
                                                                  ),
                                                            ),
                                                          if (widget
                                                                      .store
                                                                      .preferences
                                                                      .autoRevealSeconds >
                                                                  0 &&
                                                              !_revealed &&
                                                              !_hasChoices &&
                                                              !_hasMatches)
                                                            ValueListenableBuilder<
                                                              int
                                                            >(
                                                              valueListenable:
                                                                  _cardElapsedSec,
                                                              builder: (_, sec, _) {
                                                                final remain =
                                                                    (widget.store.preferences.autoRevealSeconds -
                                                                            sec)
                                                                        .clamp(
                                                                          0,
                                                                          999,
                                                                        );
                                                                return _Pill(
                                                                  '自动翻面 ${remain}s',
                                                                  icon: Icons
                                                                      .hourglass_bottom_rounded,
                                                                );
                                                              },
                                                            ),
                                                          if (_pomoEnabled)
                                                            InkWell(
                                                              borderRadius:
                                                                  BorderRadius.circular(
                                                                    14,
                                                                  ),
                                                              onTap:
                                                                  _openFocusToolsDialog,
                                                              child:
                                                                  ValueListenableBuilder<
                                                                    ({
                                                                      int
                                                                      remainingSec,
                                                                      bool
                                                                      isBreak,
                                                                    })
                                                                  >(
                                                                    valueListenable:
                                                                        _pomoState,
                                                                    builder:
                                                                        (
                                                                          _,
                                                                          pomo,
                                                                          _,
                                                                        ) => _Pill(
                                                                          '${pomo.isBreak ? '休息' : '专注'} ${_formatClock(pomo.remainingSec)}${_pomoPaused ? ' (暂停)' : ''}',
                                                                          icon:
                                                                              Icons.local_fire_department_outlined,
                                                                        ),
                                                                  ),
                                                            ),
                                                          if (_handsFree)
                                                            InkWell(
                                                              borderRadius:
                                                                  BorderRadius.circular(
                                                                    14,
                                                                  ),
                                                              onTap: () =>
                                                                  _stopHandsFree(),
                                                              child: _Pill(
                                                                _handsFreeStage
                                                                        .isEmpty
                                                                    ? '听背模式 · 点此退出'
                                                                    : '听背 · $_handsFreeStage',
                                                                icon: Icons
                                                                    .headphones_rounded,
                                                              ),
                                                            ),
                                                        ],
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ),
                                            ),
                                          Expanded(
                                            child: AnimatedSwitcher(
                                              duration: _duration(context, 260),
                                              transitionBuilder:
                                                  (
                                                    child,
                                                    animation,
                                                  ) => FadeTransition(
                                                    opacity: animation,
                                                    child:
                                                        _backwards &&
                                                            !MediaQuery.disableAnimationsOf(
                                                              context,
                                                            )
                                                        ? SlideTransition(
                                                            position: Tween<Offset>(
                                                              begin: Offset(
                                                                child.key ==
                                                                        ValueKey(
                                                                          _turn,
                                                                        )
                                                                    ? -.08
                                                                    : .08,
                                                                0,
                                                              ),
                                                              end: Offset.zero,
                                                            ).animate(animation),
                                                            child: child,
                                                          )
                                                        : child,
                                                  ),
                                              switchInCurve:
                                                  Curves.easeOutCubic,
                                              switchOutCurve:
                                                  Curves.easeInCubic,
                                              layoutBuilder:
                                                  (current, previous) => Stack(
                                                    fit: StackFit.expand,
                                                    children: [
                                                      for (final child
                                                          in previous)
                                                        IgnorePointer(
                                                          child: child,
                                                        ),
                                                      ?current,
                                                    ],
                                                  ),
                                              child: ValueListenableBuilder<bool>(
                                                key: ValueKey(_turn),
                                                valueListenable:
                                                    _scratchpadOpen,
                                                builder:
                                                    (
                                                      context,
                                                      open,
                                                      child,
                                                    ) => SingleChildScrollView(
                                                      physics: open
                                                          ? const NeverScrollableScrollPhysics()
                                                          : null,
                                                      padding:
                                                          layout.pagePadding,
                                                      child: child,
                                                    ),
                                                child: ReadingCardSurface(
                                                  layout: layout,
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      if (!layout.compact) ...[
                                                        _Pill(
                                                          stage == 'new'
                                                              ? '新卡片'
                                                              : stage ==
                                                                    'relearn'
                                                              ? '巩固重学'
                                                              : '到期复习',
                                                          icon:
                                                              stage == 'relearn'
                                                              ? Icons.refresh
                                                              : Icons
                                                                    .style_outlined,
                                                        ),
                                                        const SizedBox(
                                                          height: 16,
                                                        ),
                                                      ],
                                                      if (card.tags.contains(
                                                        leechTag,
                                                      )) ...[
                                                        Text(
                                                          '反复遗忘卡 · 建议拆分或改写题面',
                                                          style: TextStyle(
                                                            fontSize: 12,
                                                            color: c
                                                                .onSurfaceVariant,
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                          height: 12,
                                                        ),
                                                      ],
                                                      ContentView(
                                                        key: _contentKey,
                                                        source: card.source,
                                                        store: widget.store,
                                                        revealed: _revealed,
                                                        interactive: true,
                                                        autoPlay: true,
                                                        compact: layout.compact,
                                                        showProgressiveHintButton:
                                                            true,
                                                        onTypeSubmitted:
                                                            _revealed
                                                            ? null
                                                            : _reveal,
                                                      ),
                                                      _CardMnemonic(
                                                        mnemonic: card.mnemonic,
                                                        revealed: _revealed,
                                                        onEdit: () =>
                                                            _editMnemonic(card),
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
                                                              : '先在心里回忆一下答案',
                                                          style: TextStyle(
                                                            fontSize: 12,
                                                            color: c
                                                                .onSurfaceVariant,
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
                                    child: _StudyActionSwitcher(
                                      revealed: _revealed,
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
                                      rating: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            _choiceSuggestion != null
                                                ? '建议评分：${_choiceSuggestion!.label} · 可按实际记忆调整'
                                                : stage == 'relearn'
                                                ? '这次练习不会改变长期排期'
                                                : '刚才，你记得怎么样？',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: c.onSurfaceVariant,
                                            ),
                                          ),
                                          SizedBox(
                                            height: layout.compact ? 6 : 12,
                                          ),
                                          LayoutBuilder(
                                            builder: (context, constraints) {
                                              final buttons = _recallChoices.map((
                                                g,
                                              ) {
                                                final colors = switch (g) {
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
                                                final button = FilledButton(
                                                  style: FilledButton.styleFrom(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 8,
                                                          vertical: 14,
                                                        ),
                                                    backgroundColor: colors.$1,
                                                    foregroundColor: colors.$2,
                                                    side: g == _choiceSuggestion
                                                        ? BorderSide(
                                                            color: colors.$2,
                                                            width: 2,
                                                          )
                                                        : BorderSide.none,
                                                  ),
                                                  onPressed: () => _grade(g),
                                                  child: Column(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Text(
                                                        g.label,
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                      if (!layout.compact) ...[
                                                        const SizedBox(
                                                          height: 4,
                                                        ),
                                                        Text(
                                                          g ==
                                                                      RecallGrade
                                                                          .forgot ||
                                                                  g ==
                                                                      RecallGrade
                                                                          .vague
                                                              ? '稍后再来'
                                                              : '完成这张',
                                                          style:
                                                              const TextStyle(
                                                                fontSize: 10,
                                                              ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                );
                                                if (g != RecallGrade.know ||
                                                    stage == 'relearn') {
                                                  return button;
                                                }
                                                return _FamiliarHold(
                                                  feedback: widget
                                                      .store
                                                      .preferences
                                                      .studyHaptics,
                                                  onFamiliar: () => _grade(
                                                    RecallGrade.familiar,
                                                  ),
                                                  child: button,
                                                );
                                              }).toList();
                                              return Row(
                                                children: [
                                                  for (
                                                    var i = 0;
                                                    i < buttons.length;
                                                    i++
                                                  ) ...[
                                                    if (i > 0)
                                                      const SizedBox(width: 8),
                                                    Expanded(child: buttons[i]),
                                                  ],
                                                ],
                                              );
                                            },
                                          ),
                                        ],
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
        ),
      ),
    );
  }

  Widget _pauseView(
    BuildContext context,
    StudySession session,
  ) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.spa_outlined, size: 52),
        const SizedBox(height: 20),
        const Text(
          '今日时间预算已达到',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 14),
        Text(
          '正式学习和专项练习的前台作答用时共同计入今日预算。还有 ${session.queue.length} 项任务（含巩固重学）保留在队列，复习日期不会因预算暂停而推迟。',
          textAlign: TextAlign.center,
          style: const TextStyle(height: 1.7),
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('先休息，稍后继续'),
        ),
        const SizedBox(height: 10),
        TextButton(
          onPressed: () async {
            await widget.store.overrideBudget();
            await _load();
          },
          child: const Text('今天继续学习，不再提醒'),
        ),
      ],
    ),
  );

  Widget _completion(BuildContext context, StudySession session) =>
      _StudyCompletion(
        store: widget.store,
        session: session,
        deckOnly: widget.deckId != null,
        deckId: widget.deckId,
      );
}

/// Paints gesture feedback over the page without reserving any layout space.
class _StudySwipeUndo extends StatefulWidget {
  const _StudySwipeUndo({
    required this.enabled,
    required this.onUndo,
    required this.child,
  });
  final bool enabled;
  final VoidCallback onUndo;
  final Widget child;
  @override
  State<_StudySwipeUndo> createState() => _StudySwipeUndoState();
}

class _StudySwipeUndoState extends State<_StudySwipeUndo>
    with SingleTickerProviderStateMixin {
  static const _threshold = 80.0;
  static const _reach = 120.0;
  late final _pull = AnimationController(vsync: this);
  double _distance = 0, _originY = 0;
  bool _thresholdHapticArmed = false;

  @override
  void didUpdateWidget(_StudySwipeUndo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) _settle();
  }

  @override
  void dispose() {
    _pull.dispose();
    super.dispose();
  }

  void _start(DragStartDetails details) {
    _distance = 0;
    _originY = details.localPosition.dy;
    _thresholdHapticArmed = false;
    _pull.value = 0;
  }

  void _update(DragUpdateDetails details) {
    _distance += details.delta.dx;
    final armed = _distance >= _threshold;
    if (armed && !_thresholdHapticArmed) {
      AppHaptics.light(context);
    }
    _thresholdHapticArmed = armed;
    _pull.value = (_distance / _reach).clamp(0.0, 1.0);
  }

  void _settle() {
    _distance = 0;
    _thresholdHapticArmed = false;
    _pull.animateTo(
      0,
      duration: _duration(context, 180),
      curve: Curves.easeOutCubic,
    );
  }

  void _end(DragEndDetails details) {
    final commit =
        _distance >= _threshold ||
        (_distance > 24 && (details.primaryVelocity ?? 0) > 700);
    _settle();
    if (commit) widget.onUndo();
  }

  @override
  Widget build(BuildContext context) => Listener(
    // A recognized Flutter drag also reports onEnd for PointerCancelEvent.
    // Clear its distance before the recognizer handles that cancellation.
    onPointerCancel: widget.enabled ? (_) => _settle() : null,
    child: GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: widget.enabled ? _start : null,
      onHorizontalDragUpdate: widget.enabled ? _update : null,
      onHorizontalDragEnd: widget.enabled ? _end : null,
      onHorizontalDragCancel: widget.enabled ? _settle : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final c = Theme.of(context).colorScheme;
          final reduced = MediaQuery.disableAnimationsOf(context);
          final leftInset = MediaQuery.paddingOf(context).left;
          return AnimatedBuilder(
            animation: _pull,
            child: widget.child,
            builder: (context, child) {
              final progress = (_pull.value * _reach / _threshold).clamp(
                0.0,
                1.0,
              );
              return Stack(
                fit: StackFit.expand,
                children: [
                  child!,
                  if (_pull.value > 0)
                    Positioned(
                      left:
                          leftInset +
                          (reduced
                              ? 12
                              : -44 +
                                    60 *
                                        Curves.easeOutCubic.transform(
                                          progress,
                                        )),
                      top: (_originY - 22).clamp(
                        0.0,
                        math.max(0.0, constraints.maxHeight - 44),
                      ),
                      child: IgnorePointer(
                        child: ExcludeSemantics(
                          child: LiquidGlassFade(
                            opacity: AlwaysStoppedAnimation(
                              (progress * 2).clamp(0.0, 1.0),
                            ),
                            child: Transform.scale(
                              scale: reduced ? 1 : .8 + .2 * progress,
                              child: SizedBox(
                                key: const ValueKey(
                                  'study-swipe-undo-indicator',
                                ),
                                width: 44,
                                height: 44,
                                child: _GlassSurface(
                                  pill: true,
                                  child: Icon(
                                    Icons.arrow_back_rounded,
                                    color: progress >= 1
                                        ? c.primary
                                        : c.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          );
        },
      ),
    ),
  );
}

class _StudyCompletion extends StatefulWidget {
  const _StudyCompletion({
    required this.store,
    required this.session,
    this.deckOnly = false,
    this.deckId,
  });
  final AppStore store;
  final StudySession session;
  final bool deckOnly;
  final String? deckId;
  @override
  State<_StudyCompletion> createState() => _StudyCompletionState();
}

class _StudyCompletionState extends State<_StudyCompletion> {
  late final _overview = widget.store.overview();
  late final _mistakes = widget.store.todayMistakeCardIds(
    deckId: widget.deckId,
  );
  bool _startingMistakes = false;

  Future<void> _practiceTodayMistakes(List<String> ids) async {
    if (_startingMistakes || ids.isEmpty) return;
    setState(() => _startingMistakes = true);
    try {
      await widget.store.startCardIdsPractice(
        ids,
        deckId: widget.deckId ?? '',
        shuffle: false,
      );
      if (mounted) {
        await _push(context, _PracticePage(store: widget.store));
      }
    } catch (e, stack) {
      DiagnosticLog.instance.error('今日错题加练', e, stack);
      if (mounted) _toast(context, '$e');
    } finally {
      if (mounted) setState(() => _startingMistakes = false);
    }
  }

  @override
  Widget build(BuildContext context) => _CompletionView(
    store: widget.store,
    label: widget.deckOnly ? '这副牌组今日完成' : '今日学习完成',
    children: [
      Text(
        widget.deckOnly ? '这副牌组，今天学完了' : '今天，也进步了一点',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 12),
      _Load(
        future: _overview,
        builder: (d) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.deckOnly && (d['remaining'] as int) > 0
                  ? '完成 ${widget.session.completed} 张卡片\n其他牌组还有 ${d['remaining']} 张，可回到今日继续。'
                  : '完成 ${widget.session.completed} 张卡片\n下一次相遇，已经为你安排好了。',
              textAlign: TextAlign.center,
              style: const TextStyle(height: 1.8),
            ),
            const SizedBox(height: 30),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _Metric(
                      label: '首次回忆',
                      value: '${d['formal']}',
                      icon: Icons.style_outlined,
                      fitValue: true,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _Metric(
                      label: '巩固重学',
                      value: '${d['practice']}',
                      icon: Icons.refresh,
                      fitValue: true,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _Metric(
                      label: '分钟',
                      value: '${((d['elapsed'] as int) / 60000).ceil()}',
                      icon: Icons.schedule,
                      fitValue: true,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 32),
      FutureBuilder<List<String>>(
        future: _mistakes,
        builder: (context, snapshot) {
          final mistakes = snapshot.data ?? const <String>[];
          return Column(
            children: [
              if (mistakes.isNotEmpty) ...[
                FilledButton.tonalIcon(
                  onPressed: _startingMistakes
                      ? null
                      : () => _practiceTodayMistakes(mistakes),
                  icon: const Icon(Icons.replay_rounded),
                  label: Text(
                    _startingMistakes
                        ? '正在准备错题…'
                        : '将今日答错卡片加练一轮（${mistakes.length} 张）',
                  ),
                ),
                const SizedBox(height: 12),
              ],
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('回到今日'),
              ),
            ],
          );
        },
      ),
    ],
  );
}

/// 完成页：描环、弹出徽章、画出对勾并散开光点，随后内容依次浮现。
class _CompletionView extends StatefulWidget {
  const _CompletionView({
    required this.store,
    required this.label,
    required this.children,
  });
  final AppStore store;
  final String label;
  final List<Widget> children;
  @override
  State<_CompletionView> createState() => _CompletionViewState();
}

class _CompletionViewState extends State<_CompletionView>
    with SingleTickerProviderStateMixin {
  static final _slideTween = Tween(
    begin: const Offset(0, .25),
    end: Offset.zero,
  );
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  late final _ring = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0, .36, curve: Curves.easeInOutCubic),
  );
  late final _badge = CurvedAnimation(
    parent: _controller,
    curve: const Interval(.18, .52, curve: Curves.easeOutBack),
  );
  late final _check = CurvedAnimation(
    parent: _controller,
    curve: const Interval(.42, .64, curve: Curves.easeOutCubic),
  );
  late final _burst = CurvedAnimation(
    parent: _controller,
    curve: const Interval(.5, 1, curve: Curves.easeOutCubic),
  );
  final List<CurvedAnimation> _itemAnimations = [];
  final List<Animation<Offset>> _itemSlides = [];
  var _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
    AppHaptics.medium(context);
  }

  @override
  void dispose() {
    _ring.dispose();
    _badge.dispose();
    _check.dispose();
    _burst.dispose();
    for (final anim in _itemAnimations) {
      anim.dispose();
    }
    _controller.dispose();
    super.dispose();
  }

  (CurvedAnimation, Animation<Offset>) _itemAnimation(int index) {
    while (_itemAnimations.length <= index) {
      final order = _itemAnimations.length;
      final begin = math.min(.52 + order * .06, .7);
      final t = CurvedAnimation(
        parent: _controller,
        curve: Interval(begin, begin + .3, curve: Curves.easeOutCubic),
      );
      _itemAnimations.add(t);
      _itemSlides.add(_slideTween.animate(t));
    }
    return (_itemAnimations[index], _itemSlides[index]);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    var order = 0;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Semantics(
              label: widget.label,
              child: RepaintBoundary(
                child: SizedBox.square(
                  dimension: 180,
                  child: CustomPaint(
                    painter: _CompletionPainter(
                      ring: _ring,
                      badge: _badge,
                      check: _check,
                      burst: _burst,
                      colors: c,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          for (final child in widget.children)
            if (child is SizedBox)
              child
            else
              () {
                // 内容紧跟对勾依次浮现，靠后的项最多再晚一点点。
                final (fade, slide) = _itemAnimation(order++);
                return FadeTransition(
                  opacity: fade,
                  child: SlideTransition(position: slide, child: child),
                );
              }(),
        ],
      ),
    );
  }
}

class _CompletionPainter extends CustomPainter {
  _CompletionPainter({
    required this.ring,
    required this.badge,
    required this.check,
    required this.burst,
    required this.colors,
  }) : super(repaint: Listenable.merge([ring, badge, check, burst]));
  final Animation<double> ring, badge, check, burst;
  final ColorScheme colors;

  static const _sparks = 14;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide * .3;
    // 光点在对勾画出时向外散开，并在末段淡出。
    final b = burst.value;
    if (b > 0 && b < 1) {
      final palette = [colors.primary, colors.tertiary, colors.secondary];
      for (var i = 0; i < _sparks; i++) {
        final angle = i * 2 * math.pi / _sparks + (i.isEven ? .12 : -.08);
        final reach =
            radius * (1.18 + (i % 3) * .14 + b * (.42 + (i % 4) * .06));
        final at = center + Offset(math.cos(angle), math.sin(angle)) * reach;
        canvas.drawCircle(
          at,
          (i % 3 == 0 ? 4.2 : 3) * (1 - b * .5),
          Paint()..color = palette[i % 3].withValues(alpha: (1 - b) * .9),
        );
      }
    }
    final r = ring.value;
    if (r > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius + 12),
        -math.pi / 2,
        2 * math.pi * r,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round
          ..color = colors.primary.withValues(alpha: .35 + .25 * (1 - b)),
      );
    }
    final s = badge.value;
    if (s > 0) {
      canvas.drawCircle(
        center,
        radius * s,
        Paint()..color = colors.primaryContainer,
      );
    }
    final k = check.value;
    if (k > 0) {
      final path = Path()
        ..moveTo(center.dx - radius * .42, center.dy + radius * .02)
        ..lineTo(center.dx - radius * .12, center.dy + radius * .32)
        ..lineTo(center.dx + radius * .46, center.dy - radius * .3);
      final metric = path.computeMetrics().first;
      canvas.drawPath(
        metric.extractPath(0, metric.length * k),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = radius * .16
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = colors.primary,
      );
    }
  }

  @override
  bool shouldRepaint(_CompletionPainter old) => old.colors != colors;
}

/// 长按“认识”后浮出“已掌握”。手指移到浮层上再松开才评分，只长按不会。
class _FamiliarHold extends StatefulWidget {
  const _FamiliarHold({
    required this.onFamiliar,
    required this.feedback,
    required this.child,
  });
  final VoidCallback onFamiliar;
  final bool feedback;
  final Widget child;

  @override
  State<_FamiliarHold> createState() => _FamiliarHoldState();
}

class _FamiliarHoldState extends State<_FamiliarHold> {
  final _link = LayerLink();
  final _chipKey = GlobalKey();
  OverlayEntry? _entry;
  bool _armed = false;

  @override
  void dispose() {
    _entry?.remove();
    _entry = null;
    super.dispose();
  }

  void _show(LongPressStartDetails _) {
    if (_entry != null) return;
    _armed = false;
    _entry = OverlayEntry(builder: _overlay);
    Overlay.of(context).insert(_entry!);
    AppHaptics.selectionIf(widget.feedback);
  }

  void _move(LongPressMoveUpdateDetails details) {
    final armed = _over(details.globalPosition);
    if (armed == _armed) return;
    _armed = armed;
    _entry?.markNeedsBuild();
    if (armed) AppHaptics.lightIf(widget.feedback);
  }

  void _end(LongPressEndDetails details) {
    final hit = _armed || _over(details.globalPosition);
    _hide();
    if (hit) widget.onFamiliar();
  }

  void _hide() {
    _entry?.remove();
    _entry = null;
    _armed = false;
  }

  bool _over(Offset global) {
    final box = _chipKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return false;
    final local = box.globalToLocal(global);
    return (Offset.zero & box.size).inflate(12).contains(local);
  }

  Widget _overlay(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final narrow = MediaQuery.sizeOf(context).width < 380;
    final direction = Directionality.of(context);
    final followerAnchor = narrow
        ? AlignmentDirectional.bottomStart.resolve(direction)
        : Alignment.bottomCenter;
    return CompositedTransformFollower(
      link: _link,
      showWhenUnlinked: false,
      targetAnchor: narrow
          ? AlignmentDirectional.topStart.resolve(direction)
          : Alignment.topCenter,
      followerAnchor: followerAnchor,
      offset: const Offset(0, -10),
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: _duration(context, 160),
          curve: Curves.easeOutCubic,
          builder: (context, t, child) => LiquidGlassFade(
            opacity: AlwaysStoppedAnimation(t),
            child: Transform.translate(
              offset: Offset(0, reduce ? 0 : (1 - t) * 8),
              child: child,
            ),
          ),
          // 浮层不能吃到整个界面的约束，否则会铺满屏幕，松手就会误评分。
          child: UnconstrainedBox(
            alignment: followerAnchor,
            child: _FamiliarTarget(key: _chipKey, armed: _armed),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onLongPressStart: _show,
    onLongPressMoveUpdate: _move,
    onLongPressEnd: _end,
    onLongPressCancel: _hide,
    child: CompositedTransformTarget(link: _link, child: widget.child),
  );
}

class _FamiliarTarget extends StatelessWidget {
  const _FamiliarTarget({super.key, required this.armed});
  final bool armed;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final glass = LiquidGlassScope.of(context);
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(18),
    );
    final foreground = armed ? c.onSecondaryContainer : c.onSurface;
    final hint = armed ? c.onSecondaryContainer : c.onSurfaceVariant;
    Widget body = Padding(
      key: const ValueKey('study-familiar-target'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.verified_outlined, size: 16, color: foreground),
              const SizedBox(width: 6),
              Text(
                '已掌握',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: foreground,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            armed ? '松开确认' : '移到这里',
            style: TextStyle(fontSize: 11, color: hint),
          ),
        ],
      ),
    );
    body = Material(
      color: glass
          ? Colors.transparent
          : armed
          ? c.secondaryContainer
          : SurfaceLevel.floatingOf(c).colorOf(c),
      surfaceTintColor: Colors.transparent,
      textStyle: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: foreground, decoration: TextDecoration.none),
      elevation: glass ? 0 : 6,
      shadowColor: Colors.black26,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: body,
    );
    if (!glass) return body;
    return LiquidGlass(
      style: armed
          ? LiquidGlassScope.tintedControlStyleOf(context, c.secondaryContainer)
          : LiquidGlassScope.controlStyleOf(context),
      borderRadius: BorderRadius.circular(18),
      shadows: menuShadows(c),
      pressed: armed,
      child: body,
    );
  }
}

/// 两种操作始终共用同一高度和底部基线，切换时不会先缩短再跳回。
class _StudyActionSwitcher extends StatelessWidget {
  const _StudyActionSwitcher({
    required this.revealed,
    required this.reveal,
    required this.rating,
  });
  final bool revealed;
  final Widget reveal, rating;
  @override
  Widget build(BuildContext context) => Stack(
    key: const ValueKey('study-actions'),
    alignment: Alignment.bottomCenter,
    children: [
      for (final (visible, child) in [(!revealed, reveal), (revealed, rating)])
        IgnorePointer(
          ignoring: !visible,
          child: ExcludeSemantics(
            excluding: !visible,
            child: ExcludeFocus(
              excluding: !visible,
              child: AnimatedOpacity(
                duration: _duration(context, 180),
                opacity: visible ? 1 : 0,
                child: child,
              ),
            ),
          ),
        ),
    ],
  );
}

CommonPopupMenuItem _mnemonicMenuItem(StudyCard card, VoidCallback onPressed) =>
    CommonPopupMenuItem(
      label: card.mnemonic.isEmpty ? '添加助记口诀' : '编辑助记口诀',
      glyph: Icons.lightbulb_outline_rounded,
      onPressed: onPressed,
    );

Future<void> _editCardMnemonic(
  BuildContext context,
  AppStore store,
  StudyCard card,
  ValueChanged<StudyCard> onSaved,
) => _action(context, () async {
  var draft = card.mnemonic;
  final value = await showGlassDialog<String>(
    context: context,
    builder: (dialogContext) => GlassAlertDialog(
      title: const Text('助记口诀'),
      scrollable: true,
      content: SizedBox(
        width: 320,
        child: TextFormField(
          initialValue: card.mnemonic,
          autofocus: true,
          minLines: 1,
          maxLines: 3,
          keyboardType: TextInputType.multiline,
          contextMenuBuilder: glassTextContextMenuBuilder,
          decoration: const InputDecoration(
            isDense: true,
            hintText: '写下一句顺口溜、联想画面或易混点提醒…',
          ),
          onChanged: (text) => draft = text,
        ),
      ),
      actions: [
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (card.mnemonic.isNotEmpty) ...[
              _dialogCloseAction(
                dialogContext,
                label: '清除',
                onPressed: () => Navigator.pop(dialogContext, ''),
              ),
              const SizedBox(height: 8),
            ],
            _dialogActions(
              dialogContext,
              confirmLabel: '保存',
              onCancel: () => Navigator.pop(dialogContext),
              onConfirm: () => Navigator.pop(dialogContext, draft),
            ),
          ],
        ),
      ],
    ),
  );
  if (value == null || value.trim() == card.mnemonic) return;
  final updated = await store.updateCardMnemonic(card.id, value);
  if (updated != null && context.mounted) onSaved(updated);
});

class _CardMnemonic extends StatefulWidget {
  const _CardMnemonic({
    required this.mnemonic,
    required this.revealed,
    required this.onEdit,
  });

  final String mnemonic;
  final bool revealed;
  final VoidCallback onEdit;

  @override
  State<_CardMnemonic> createState() => _CardMnemonicState();
}

class _CardMnemonicState extends State<_CardMnemonic> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final hasMnemonic = widget.mnemonic.isNotEmpty;
    if (!hasMnemonic && !widget.revealed) return const SizedBox.shrink();
    final showNote = hasMnemonic && (_expanded || widget.revealed);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: AnimatedSize(
        alignment: Alignment.topCenter,
        duration: _duration(context, 200),
        curve: Curves.easeOutCubic,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!widget.revealed || !hasMnemonic)
              AppChip(
                label: hasMnemonic
                    ? (_expanded ? '收起助记口诀' : '查看助记口诀')
                    : '添加助记口诀',
                icon: Icon(
                  hasMnemonic
                      ? (_expanded
                            ? Icons.expand_less
                            : Icons.lightbulb_outline)
                      : Icons.add_rounded,
                  size: 16,
                ),
                tinted: true,
                onPressed: hasMnemonic
                    ? () => setState(() => _expanded = !_expanded)
                    : widget.onEdit,
                fallback: ActionChip(
                  avatar: Icon(
                    hasMnemonic
                        ? (_expanded
                              ? Icons.expand_less
                              : Icons.lightbulb_outline)
                        : Icons.add_rounded,
                    size: 16,
                  ),
                  label: Text(
                    hasMnemonic ? (_expanded ? '收起助记口诀' : '查看助记口诀') : '添加助记口诀',
                  ),
                  shape: const StadiumBorder(),
                  side: BorderSide.none,
                  backgroundColor: colors.secondaryContainer.withValues(
                    alpha: colors.brightness == Brightness.dark ? .55 : .7,
                  ),
                  iconTheme: IconThemeData(color: colors.onSecondaryContainer),
                  labelStyle: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: colors.onSecondaryContainer,
                  ),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onPressed: hasMnemonic
                      ? () => setState(() => _expanded = !_expanded)
                      : widget.onEdit,
                ),
              ),
            if (showNote) ...[
              if (!widget.revealed) const SizedBox(height: 8),
              Material(
                color: colors.secondaryContainer.withValues(alpha: .35),
                shape: AppShape.all(16),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 8, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.lightbulb_outline_rounded,
                                  size: 16,
                                  color: colors.onSecondaryContainer,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    '助记口诀',
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      color: colors.onSecondaryContainer,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              widget.mnemonic,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (widget.revealed) ...[
                        const SizedBox(width: 8),
                        IconButton.filledTonal(
                          tooltip: '编辑助记口诀',
                          style: IconButton.styleFrom(
                            shape: const CircleBorder(),
                            backgroundColor: colors.secondaryContainer,
                            foregroundColor: colors.onSecondaryContainer,
                          ),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: widget.onEdit,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

typedef _CardDetailData = ({
  StudyCard card,
  DeckData deck,
  List<Map<String, dynamic>> history,
  List<StudyCard> backlinks,
});

class _CardPage extends StatefulWidget {
  const _CardPage({
    required this.store,
    required this.cardId,
    this.cardIds,
    this.totalCount,
    this.loadMoreIds,
  });
  final AppStore store;
  final String cardId;

  /// 按列表顺序排列的卡片编号；多于一张时可左右滑动切换。
  final List<String>? cardIds;

  /// 列表分页尚未加载完毕时的总数，用于展示准确页码。
  final int? totalCount;

  /// 滑动接近末尾时按当前偏移拉取后续卡片编号。
  final Future<List<String>> Function(int offset)? loadMoreIds;

  @override
  State<_CardPage> createState() => _CardPageState();
}

class _CardPageState extends State<_CardPage> {
  late final List<String> _ids;
  late int _index;
  late final PageController _pageController;
  final _cache = <String, _CardDetailData?>{};
  final _loaded = <String>{};
  final _loading = <String>{};
  bool _loadingMore = false;
  bool _hasMore = true;
  late int _revision = widget.store.revision;

  @override
  void initState() {
    super.initState();
    final source = widget.cardIds;
    if (source != null && source.isNotEmpty) {
      _ids = [...source];
      final at = _ids.indexOf(widget.cardId);
      if (at >= 0) {
        _index = at;
      } else {
        _ids.insert(0, widget.cardId);
        _index = 0;
      }
    } else {
      _ids = [widget.cardId];
      _index = 0;
    }
    _hasMore = widget.loadMoreIds != null;
    _pageController = PageController(initialPage: _index);
    widget.store.dataRevision.addListener(_onStoreChanged);
    _primeAround(_index);
  }

  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onStoreChanged);
    _pageController.dispose();
    super.dispose();
  }

  void _onStoreChanged() {
    if (_revision == widget.store.revision) return;
    _revision = widget.store.revision;
    // 保留旧缓存避免编辑或收藏返回时闪出加载转圈，后台静默刷新当前与邻近卡片。
    _primeAround(_index, force: true);
  }

  void _primeAround(int center, {bool force = false}) {
    for (final i in [center, center + 1, center - 1]) {
      if (i >= 0 && i < _ids.length) {
        _fetch(_ids[i], force: force);
      }
    }
    if (_cache.length > 48) {
      final keepStart = math.max(0, center - 20);
      final keepEnd = math.min(_ids.length - 1, center + 20);
      final keep = <String>{for (var i = keepStart; i <= keepEnd; i++) _ids[i]};
      _cache.removeWhere((id, _) => !keep.contains(id));
      _loaded.removeWhere((id) => !keep.contains(id));
    }
    if (center >= _ids.length - 5) {
      _maybeLoadMore();
    }
  }

  Future<void> _fetch(String id, {bool force = false}) async {
    if (!force && (_loaded.contains(id) || _loading.contains(id))) return;
    _loading.add(id);
    try {
      final c = await widget.store.card(id);
      _CardDetailData? data;
      if (c != null) {
        final deck = await widget.store.deck(c.deckId);
        if (deck != null) {
          final loaded = await Future.wait([
            widget.store.historyFor(c.id),
            widget.store.backlinksFor(c.id),
          ]);
          data = (
            card: c,
            deck: deck,
            history: loaded[0] as List<Map<String, dynamic>>,
            backlinks: loaded[1] as List<StudyCard>,
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _cache[id] = data;
        _loaded.add(id);
      });
    } finally {
      _loading.remove(id);
    }
  }

  Future<void> _maybeLoadMore() async {
    final loader = widget.loadMoreIds;
    if (loader == null || _loadingMore || !_hasMore) return;
    _loadingMore = true;
    try {
      final more = await loader(_ids.length);
      if (!mounted) return;
      if (more.isEmpty) {
        _hasMore = false;
        return;
      }
      final existing = _ids.toSet();
      final added = [
        for (final id in more)
          if (existing.add(id)) id,
      ];
      if (added.isEmpty) {
        _hasMore = false;
        return;
      }
      setState(() => _ids.addAll(added));
      _primeAround(_index);
    } finally {
      _loadingMore = false;
    }
  }

  void _goTo(int target) {
    if (target < 0 || target >= _ids.length || target == _index) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageController.jumpToPage(target);
    } else {
      _pageController.animateToPage(
        target,
        duration: _duration(context, 240),
        curve: Curves.easeOutCubic,
      );
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _ids.length <= 1) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _goTo(_index - 1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _goTo(_index + 1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _editMnemonic(StudyCard card) =>
      _editCardMnemonic(context, widget.store, card, (updated) {
        final data = _cache[updated.id];
        if (data == null) return;
        setState(() {
          _cache[updated.id] = (
            card: updated,
            deck: data.deck,
            history: data.history,
            backlinks: data.backlinks,
          );
        });
      });

  Widget _cardBody(BuildContext context, String id, bool isCurrent) {
    if (!_loaded.contains(id)) {
      return const Center(
        child: AppProgress(CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    final data = _cache[id];
    if (data == null) {
      return const Center(child: Text('卡片已删除'));
    }
    final card = data.card;
    final memory = MemoryState.read(card.state, forPrediction: true);
    final model = algorithmForDeck(data.deck);
    final c = Theme.of(context).colorScheme;
    final layout = CardReadingLayout.of(context, widget.store.preferences);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: layout.maxWidth),
        child: ListView(
          key: PageStorageKey('card-detail-$id'),
          padding: EdgeInsets.fromLTRB(
            layout.pagePadding.left,
            // extendBodyBehindAppBar 已将状态栏与顶栏高度计入 body 的 padding.top，避免重复叠加 kToolbarHeight。
            MediaQuery.paddingOf(context).top + (layout.compact ? 8 : 16),
            layout.pagePadding.right,
            MediaQuery.paddingOf(context).bottom + (layout.compact ? 16 : 24),
          ),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _Pill(data.deck.name),
                _Pill(card.chapter.isEmpty ? '未分类' : card.chapter),
                if (card.flag > 0)
                  _Pill(
                    cardFlagShortLabels[card.flag] ?? '旗标',
                    icon: Icons.flag_rounded,
                  ),
                if (card.cardVariant != null)
                  _Pill(
                    card.cardVariant == 'reverse'
                        ? '反向卡'
                        : '独立子卡 · ${card.cardVariant}',
                  ),
                ...card.tags.map((s) => _Pill(s)),
              ],
            ),
            SizedBox(height: layout.compact ? 12 : 18),
            ReadingCardSurface(
              layout: layout,
              child: ContentView(
                key: ValueKey('card-detail-content-$id'),
                source: card.source,
                store: widget.store,
                replaceImages: true,
                autoPlay: isCurrent,
                compact: layout.compact,
              ),
            ),
            _CardMnemonic(
              mnemonic: card.mnemonic,
              revealed: true,
              onEdit: () => _editMnemonic(card),
            ),
            if (card.noteSource != null && !card.noteSource!.isEmpty) ...[
              const _SectionLabel('来源笔记'),
              _NoteSourcePanel(noteSource: card.noteSource!),
            ],
            if (data.backlinks.isNotEmpty) ...[
              _SectionLabel('反向链接（被 ${data.backlinks.length} 张卡片引用）'),
              _AppearanceCard(
                child: Column(
                  children: [
                    for (var i = 0; i < data.backlinks.length; i++) ...[
                      if (i > 0) _settingsDivider,
                      _SettingsPageLink(
                        page: _CardPage(
                          store: widget.store,
                          cardId: data.backlinks[i].id,
                        ),
                        radius: BorderRadius.vertical(
                          top: i == 0 ? const Radius.circular(24) : Radius.zero,
                          bottom: i == data.backlinks.length - 1
                              ? const Radius.circular(24)
                              : Radius.zero,
                        ),
                        builder: (open) => ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 2,
                          ),
                          leading: const Icon(Icons.link_rounded, size: 18),
                          title: Text(
                            _short(data.backlinks[i].source, 60),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13.5),
                          ),
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                          ),
                          onTap: open,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const _SectionLabel('学习状态'),
            Builder(
              builder: (context) {
                final now = DateTime.now();
                final isBuried = card.isBuriedAt(now);
                final resetAt = card.resetAt;
                double? retrievability;
                if (memory != null && card.lastReview != null) {
                  final elapsedDays = math.max(
                    0.0,
                    now.difference(card.lastReview!).inMilliseconds /
                        Duration.millisecondsPerDay,
                  );
                  retrievability = model.forgettingCurve(
                    elapsedDays,
                    memory.stability,
                  );
                }
                var lapses = 0;
                var elapsedSum = 0;
                var elapsedCount = 0;
                for (final log in data.history) {
                  final grade = RecallGrade.fromAppCode(log['grade'] as int);
                  if (grade == RecallGrade.forgot) lapses++;
                  final ms = (log['elapsed_ms'] as num?)?.toInt() ?? 0;
                  if (ms > 0) {
                    elapsedSum += ms;
                    elapsedCount++;
                  }
                }
                Widget statRow(
                  String label,
                  String value, {
                  Color? valueColor,
                }) => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        value,
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          color: valueColor,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                );
                return _Panel(
                  child: Column(
                    children: [
                      statRow(
                        '下次复习',
                        isBuried
                            ? '已搁置至 ${_dateLabel(card.buriedUntil)}'
                            : _dateLabel(card.dueAt),
                        valueColor: isBuried ? c.tertiary : null,
                      ),
                      const SizedBox(height: 14),
                      statRow('长期复习', '${data.history.length} 次'),
                      if (data.history.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        statRow(
                          '遗忘次数 / 平均用时',
                          '$lapses 次 · ${elapsedCount == 0 ? '—' : '${(elapsedSum / elapsedCount / 1000).toStringAsFixed(1)} 秒'}',
                        ),
                      ],
                      const SizedBox(height: 14),
                      statRow(
                        '当前算法',
                        card.state != null && memory == null
                            ? '待按 FSRS-6 更新'
                            : 'FSRS-6',
                      ),
                      if (memory != null) ...[
                        const SizedBox(height: 14),
                        statRow(
                          '记忆稳定性 (S)',
                          '${memory.stability.toStringAsFixed(1)} 天',
                        ),
                        const SizedBox(height: 14),
                        statRow(
                          '卡片难度 (D)',
                          '${memory.difficulty.toStringAsFixed(2)} / 10',
                        ),
                        if (retrievability != null) ...[
                          const SizedBox(height: 14),
                          statRow(
                            '当前记忆概率 (R)',
                            '${(retrievability * 100).toStringAsFixed(1)}%',
                            valueColor: c.primary,
                          ),
                        ],
                      ],
                      if (resetAt != null) ...[
                        const SizedBox(height: 14),
                        statRow(
                          '上次重置进度',
                          _dateLabel(resetAt),
                          valueColor: c.onSurfaceVariant,
                        ),
                      ],
                      if (isBuried) ...[
                        const SizedBox(height: 14),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: () => _action(
                              context,
                              () => widget.store.unburyCards([card.id]),
                            ),
                            icon: const Icon(Icons.alarm_on_rounded, size: 18),
                            label: const Text('解除搁置'),
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
            const _SectionLabel('记忆保持率'),
            if (card.state == null)
              _Panel(
                child: Text(
                  '完成首次学习后，会在这里看到预测曲线。',
                  style: TextStyle(color: c.onSurfaceVariant),
                ),
              )
            else if (memory == null)
              _Panel(
                child: Text(
                  '下次正式复习后更新预测曲线。',
                  style: TextStyle(color: c.onSurfaceVariant),
                ),
              )
            else
              _Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '从上次复习起的预测 · 0—30 天',
                            style: TextStyle(
                              color: c.onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '目标 ${(data.deck.effectiveTargetRetention * 100).round()}%',
                          style: TextStyle(
                            color: c.primary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 164,
                      width: double.infinity,
                      child: CustomPaint(
                        painter: _CurvePainter(
                          values: List.generate(
                            61,
                            (i) =>
                                model.forgettingCurve(i / 2, memory.stability),
                          ),
                          targetRetention: data.deck.effectiveTargetRetention,
                          color: c.primary,
                          grid: c.outlineVariant,
                          labelColor: c.onSurfaceVariant,
                          scaler: MediaQuery.textScalerOf(context),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        SizedBox(
                          width: MediaQuery.textScalerOf(context).scale(32) + 8,
                        ),
                        Text(
                          '0 天',
                          style: TextStyle(
                            fontSize: 11,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '30 天',
                          style: TextStyle(
                            fontSize: 11,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            const _SectionLabel('复习记录'),
            if (data.history.isEmpty)
              _Panel(
                child: Text(
                  '还没有复习记录',
                  style: TextStyle(color: c.onSurfaceVariant),
                ),
              )
            else
              _Panel(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: Column(
                  children: [
                    for (final (i, log)
                        in data.history.reversed.take(30).indexed) ...[
                      if (i > 0) const Divider(height: 1),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          Icons.history_rounded,
                          color: c.onSurfaceVariant,
                        ),
                        title: Text(
                          '${RecallGrade.fromAppCode(log['grade'])?.label ?? ''} · ${_dateLabel(DateTime.parse(log['reviewed_at']))}',
                        ),
                        subtitle: Text(
                          '${card.resetAt != null && !DateTime.parse(log['reviewed_at']).isAfter(card.resetAt!) ? '重置前 · ' : ''}${log['source'] == 'anki' ? 'Anki 导入 · ' : ''}距上次 ${(log['interval_days'] as num).toStringAsFixed(2)} 天',
                          style: TextStyle(color: c.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            const SizedBox(height: 24),
            FilledButton.tonal(
              onPressed: () => _action(
                context,
                () => widget.store.bulkUpdate(
                  [card.id],
                  {'plan': card.plan == 'active' ? 'paused' : 'active'},
                ),
              ),
              child: Text(card.plan == 'active' ? '暂停这张卡的学习' : '加入学习计划'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentId = _ids[_index];
    final current = _cache[currentId];
    final multi = _ids.length > 1;
    final total = math.max(widget.totalCount ?? _ids.length, _ids.length);
    final c = Theme.of(context).colorScheme;
    return Focus(
      autofocus: multi,
      onKeyEvent: _handleKey,
      child: Scaffold(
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
          title: multi
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Flexible(
                      child: Text(
                        '卡片详情',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      key: const ValueKey('card-detail-counter'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: c.surfaceContainerHighest.withValues(alpha: .72),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${_index + 1} / $total',
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                )
              : const Text('卡片详情'),
          actions: [
            if (current != null) ...[
              _GlassToolbar(
                children: [
                  _FavoriteButton(
                    store: widget.store,
                    card: current.card,
                    grouped: true,
                  ),
                  IconButton(
                    tooltip: '编辑卡片',
                    onPressed: () => _push(
                      context,
                      _EditorPage(
                        store: widget.store,
                        deck: current.deck,
                        card: current.card,
                      ),
                    ),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                  CommonPopupBox(
                    targetBuilder: (open) => IconButton(
                      tooltip: '更多操作',
                      onPressed: open,
                      icon: const Icon(Icons.more_horiz_rounded),
                    ),
                    popupBuilder: (_) => CommonPopupMenu(
                      items: [
                        CommonPopupMenuItem(
                          label: '调整下次复习日期',
                          glyph: Icons.event_repeat_rounded,
                          onPressed: () => _action(context, () async {
                            final due = await _pickRescheduleDate(
                              context,
                              count: 1,
                            );
                            if (due == null) return;
                            await widget.store.rescheduleCards([
                              current.card.id,
                            ], due);
                            if (context.mounted) {
                              _toast(context, '已调整下次复习日期为 ${_dateLabel(due)}');
                            }
                          }),
                        ),
                        if (current.card.isBuriedAt(DateTime.now()))
                          CommonPopupMenuItem(
                            label: '解除搁置',
                            glyph: Icons.alarm_on_rounded,
                            onPressed: () => _action(context, () async {
                              await widget.store.unburyCards([current.card.id]);
                              if (context.mounted) _toast(context, '已解除搁置');
                            }),
                          ),
                        CommonPopupMenuItem(
                          label: '重置学习进度',
                          glyph: Icons.restart_alt_rounded,
                          onPressed: () => _action(context, () async {
                            final ok = await _confirm(
                              context,
                              '重置这张卡的学习进度？',
                              '卡片将恢复为未学习的新卡状态，后续按新卡重新排期；历史累计学习时间与次数仍会保留。',
                              confirmLabel: '重置进度',
                              destructive: true,
                            );
                            if (!ok) return;
                            await widget.store.resetCardsProgress([
                              current.card.id,
                            ]);
                            if (context.mounted) _toast(context, '已重置为新卡');
                          }),
                        ),
                        CommonPopupMenuItem(
                          label: '标记旗标',
                          glyph: Icons.flag_outlined,
                          onPressed: () => _action(context, () async {
                            final flag = await _pickCardFlag(
                              context,
                              current: current.card.flag,
                            );
                            if (flag == null) return;
                            await widget.store.setCardFlag([
                              current.card.id,
                            ], flag);
                            if (context.mounted) {
                              _toast(
                                context,
                                flag == 0
                                    ? '已清除旗标'
                                    : '已标记为${cardFlagShortLabels[flag]}',
                              );
                            }
                          }),
                        ),
                        if (reverseCardSource(current.card.source) != null)
                          CommonPopupMenuItem(
                            label: '生成反向卡',
                            glyph: Icons.swap_horiz_rounded,
                            onPressed: () => _action(context, () async {
                              final n = await widget.store.createReverseCards([
                                current.card.id,
                              ]);
                              if (context.mounted && n > 0) {
                                _toast(context, '已生成反向卡并关联为同源兄弟卡');
                              }
                            }),
                          ),
                        if (splitClozeSubcards(current.card.source).length >=
                                2 ||
                            splitMaskSubcards(current.card.source).length >= 2)
                          CommonPopupMenuItem(
                            label: '拆分为独立排期子卡',
                            glyph: Icons.call_split_rounded,
                            onPressed: () => _action(context, () async {
                              final res = await widget.store
                                  .splitCardsIntoSubcards([current.card.id]);
                              if (context.mounted && res.createdSubcards > 0) {
                                _toast(
                                  context,
                                  '已拆分为 ${res.createdSubcards} 张独立排期子卡',
                                );
                              }
                            }),
                          ),
                        CommonPopupMenuItem(
                          label: '复制一张新卡',
                          glyph: Icons.copy_rounded,
                          onPressed: () => _action(context, () async {
                            final copy = await widget.store.duplicateCard(
                              current.card.id,
                            );
                            if (copy != null && context.mounted) {
                              _toast(context, '已复制到当前牌组资料库');
                            }
                          }),
                        ),
                        CommonPopupMenuItem(
                          label: '删除这张卡',
                          glyph: Icons.delete_outline_rounded,
                          danger: true,
                          onPressed: () => _action(context, () async {
                            final ok = await _confirm(
                              context,
                              '删除这张卡片？',
                              '卡片与学习记录将被永久删除，无法恢复。',
                              confirmLabel: '删除',
                              destructive: true,
                            );
                            if (!ok) return;
                            await widget.store.deleteCards([current.card.id]);
                            if (context.mounted && _ids.length <= 1) {
                              Navigator.pop(context);
                            }
                          }),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 16),
            ],
          ],
        ),
        body: multi
            ? ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(
                  dragDevices: const {
                    PointerDeviceKind.touch,
                    PointerDeviceKind.mouse,
                    PointerDeviceKind.trackpad,
                    PointerDeviceKind.stylus,
                  },
                ),
                child: PageView.builder(
                  key: const ValueKey('card-detail-pager'),
                  controller: _pageController,
                  itemCount: _ids.length,
                  onPageChanged: (next) {
                    CardPlayback.stopCurrent();
                    setState(() => _index = next);
                    _primeAround(next);
                  },
                  itemBuilder: (context, i) =>
                      _cardBody(context, _ids[i], i == _index),
                ),
              )
            : Builder(
                builder: (context) => _cardBody(context, currentId, true),
              ),
      ),
    );
  }
}

class _CurvePainter extends CustomPainter {
  _CurvePainter({
    required this.values,
    this.targetRetention = Fsrs6.targetRetention,
    required this.color,
    required this.grid,
    required this.labelColor,
    required this.scaler,
  });
  final List<double> values;
  final double targetRetention;
  final Color color, grid, labelColor;
  final TextScaler scaler;
  @override
  void paint(Canvas canvas, Size size) {
    final left = scaler.scale(32) + 8;
    const top = 6.0;
    const bottomPad = 6.0;
    final plotWidth = math.max(1.0, size.width - left);
    final plotHeight = math.max(1.0, size.height - top - bottomPad);
    double yOf(double ratio) => top + plotHeight * (1 - ratio.clamp(0.0, 1.0));

    final line = Paint()
      ..color = grid.withValues(alpha: .55)
      ..strokeWidth = .8;
    final text = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    );
    for (final tick in const [1.0, 0.5, 0.0]) {
      final y = yOf(tick);
      canvas.drawLine(Offset(left, y), Offset(size.width, y), line);
      text.text = TextSpan(
        text: '${(tick * 100).round()}%',
        style: TextStyle(
          fontSize: 10,
          color: labelColor,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
      text.layout();
      text.paint(canvas, Offset(left - text.width - 6, y - text.height / 2));
    }

    // 牌组级 FSRS-6 目标记忆保持率参考虚线。
    final targetY = yOf(targetRetention);
    canvas.drawPath(
      _dashed(
        Path()
          ..moveTo(left, targetY)
          ..lineTo(size.width, targetY),
        dash: 4,
        gap: 4,
      ),
      Paint()
        ..color = color.withValues(alpha: .5)
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke,
    );
    text.text = TextSpan(
      text: '${(targetRetention * 100).round()}%',
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w600,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    text.layout();
    // 若大字号下目标刻度与 100% 间距过近则隐藏左侧文字避免重叠（右上角已有“目标 XX%”）。
    if ((targetY - yOf(1.0)).abs() >= text.height + 2) {
      text.paint(
        canvas,
        Offset(left - text.width - 6, targetY - text.height / 2),
      );
    }
    text.dispose();

    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = left + plotWidth * i / (values.length - 1), y = yOf(values[i]);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2.8
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_CurvePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.grid != grid ||
      oldDelegate.labelColor != labelColor ||
      oldDelegate.scaler != scaler ||
      oldDelegate.targetRetention != targetRetention ||
      !listEquals(oldDelegate.values, values);
}

/// 卡片详情页中的外部 Markdown / Obsidian 笔记来源卡片。
class _NoteSourcePanel extends StatelessWidget {
  const _NoteSourcePanel({required this.noteSource});

  final NoteSource noteSource;

  Future<void> _copyLocation(BuildContext context) async {
    final text = noteSource.displayLocation.isNotEmpty
        ? noteSource.displayLocation
        : noteSource.path;
    if (text.isEmpty) {
      _toast(context, '暂无可复制的笔记位置');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) _toast(context, '已复制来源位置');
  }

  Future<void> _openNote(BuildContext context) async {
    final candidates = <Uri>[];
    if (noteSource.path.isNotEmpty) {
      candidates.add(
        Uri(
          scheme: 'obsidian',
          host: 'open',
          queryParameters: {'path': noteSource.path},
        ),
      );
      if (!kIsWeb) {
        try {
          candidates.add(Uri.file(noteSource.path));
        } catch (_) {}
      }
    } else if (noteSource.file.isNotEmpty) {
      candidates.add(
        Uri(
          scheme: 'obsidian',
          host: 'open',
          queryParameters: {'file': noteSource.file},
        ),
      );
    }

    for (final uri in candidates) {
      try {
        final opened = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
        if (opened) return;
      } catch (_) {
        // 协议未注册或当前平台不支持时自动尝试下一个候选方式。
      }
    }
    if (context.mounted) {
      _toast(context, '未能直接打开外部笔记，可先复制位置在 Obsidian 中查找');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final location = noteSource.displayLocation.isNotEmpty
        ? noteSource.displayLocation
        : '未记录文件名';
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.description_outlined, size: 18, color: c.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '来源笔记：$location',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
          if (noteSource.anchorId.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '锚点：${noteSource.anchorId}',
              style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _GlassChoice(
                label: '复制位置',
                icon: Icons.copy_rounded,
                onPressed: () => _copyLocation(context),
              ),
              _GlassChoice(
                label: '打开笔记',
                icon: Icons.open_in_new_rounded,
                onPressed: () => _openNote(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
