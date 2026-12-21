part of 'app.dart';

Widget _planValue(String title, String value, String unit) =>
    _LearningValue(title: title, value: value, unit: unit);

class _PlanMenu<T> extends StatelessWidget {
  const _PlanMenu({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final String title;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  @override
  Widget build(BuildContext context) => _AppearanceMenu<T>(
    title: title,
    value: value,
    options: options,
    onChanged: onChanged,
  );
}

/// 统一的状态入口行：圆角图标底块 + 标题与轻量状态胶囊 + 精简副文，避免多段信息堆砌折行。
class _StatusEntryTile extends StatelessWidget {
  const _StatusEntryTile({
    required this.icon,
    required this.title,
    this.badge,
    this.badgeHighlight = false,
    this.subtitle,
    this.secondarySubtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? badge;
  final bool badgeHighlight;
  final String? subtitle;
  final String? secondarySubtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final hasSubtitle = subtitle != null && subtitle!.isNotEmpty;
    final hasSecondary =
        secondarySubtitle != null && secondarySubtitle!.isNotEmpty;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: badgeHighlight
                    ? c.primaryContainer
                    : c.surfaceContainerHighest.withValues(alpha: .72),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                icon,
                size: 20,
                color: badgeHighlight ? c.onPrimaryContainer : c.primary,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                        ),
                      ),
                      if (badge != null && badge!.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: badgeHighlight
                                ? c.primaryContainer
                                : c.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            badge!,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.3,
                              fontWeight: FontWeight.w600,
                              color: badgeHighlight
                                  ? c.onPrimaryContainer
                                  : c.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (hasSubtitle) ...[
                    const SizedBox(height: 4),
                    Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (hasSecondary) ...[
                    const SizedBox(height: 2),
                    Text(
                      secondarySubtitle!,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: c.onSurfaceVariant.withValues(alpha: .85),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: c.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

String _budgetBrief(LearningPlanSummary plan) => plan.settings.dailyMinutes > 0
    ? '剩余预算 ${(plan.budgetRemainingMs / 60000).ceil()} 分钟 ≈ ${plan.budgetCards} 张'
    : '不设时间预算';

String _planBadge(LearningPlanSummary plan) {
  if (plan.recovering) return '分批中';
  if (plan.overdue > 0) return '积压 ${plan.overdue} 张';
  if (plan.settings.dailyMinutes > 0) {
    return '剩 ${(plan.budgetRemainingMs / 60000).ceil()} 分钟';
  }
  return '不设预算';
}

String _planPrimarySubtitle(
  LearningPlanSummary plan, {
  required bool whenRelevant,
}) {
  if (plan.recovering) {
    return plan.heldBack > 0
        ? '今日分批剩 ${plan.todayBatchLeft} 张 · 其余 ${plan.heldBack} 张顺延'
        : '今日分批剩 ${plan.todayBatchLeft} 张';
  }
  if (whenRelevant && plan.overdue > 0) {
    return plan.settings.dailyMinutes > 0
        ? '${_budgetBrief(plan)} · 可分批补回'
        : '可按天数分批补回';
  }
  if (plan.settings.dailyMinutes > 0) {
    return whenRelevant ? '约可学习 ${plan.budgetCards} 张' : _budgetBrief(plan);
  }
  return '按每日上限安排';
}

String? _planSecondarySubtitle(LearningPlanSummary plan) {
  if (!plan.recovering || plan.settings.dailyMinutes <= 0) return null;
  return _budgetBrief(plan);
}

/// 今日入口始终可见；存在积压时优先展示恢复安排。
class _LearningPlanLink extends StatelessWidget {
  const _LearningPlanLink({
    required this.store,
    this.whenRelevant = false,
    this.embedded = false,
    this.radius,
    this.initialPlan,
  });
  final AppStore store;
  final bool whenRelevant;
  final bool embedded;
  final BorderRadius? radius;
  final LearningPlanSummary? initialPlan;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: store.dataRevision,
    // 今日页传入预取好的首帧规划数据，消除首帧绘制后再插入卡片引发的布局跳动。
    builder: (_, _, _) => FutureBuilder<LearningPlanSummary>(
      future: store.learningPlan(),
      initialData: initialPlan,
      builder: (context, snapshot) => snapshot.data == null
          ? const SizedBox.shrink()
          : _planLink(context, snapshot.data!),
    ),
  );

  Widget _planLink(BuildContext context, LearningPlanSummary plan) {
    final link = _SettingsPageLink(
      // 传入当前已加载的规划作为首帧数据，避免展开动画快照先拍到加载转圈再闪现正文。
      page: _LearningPlanPage(store: store, initialPlan: plan),
      radius: radius ?? BorderRadius.circular(24),
      // 收回动画中的入口同样监听最新的规划值（共享 AppStore 按版本缓存的 Future）。
      builder: (onTap) => ValueListenableBuilder<int>(
        valueListenable: store.dataRevision,
        builder: (_, _, _) => FutureBuilder(
          future: store.learningPlan(),
          initialData: plan,
          builder: (_, snapshot) {
            final current = snapshot.data!;
            final hasBacklog = current.overdue > 0 || current.recovering;
            return _StatusEntryTile(
              icon: whenRelevant && hasBacklog
                  ? Icons.restore_rounded
                  : Icons.timelapse_rounded,
              title: whenRelevant ? (hasBacklog ? '积压恢复' : '时间预算') : '时间与积压恢复',
              badge: _planBadge(current),
              badgeHighlight: hasBacklog,
              subtitle: _planPrimarySubtitle(
                current,
                whenRelevant: whenRelevant,
              ),
              secondarySubtitle: _planSecondarySubtitle(current),
              onTap: onTap,
            );
          },
        ),
      ),
    );
    if (embedded) return link;
    return Padding(
      padding: EdgeInsets.only(bottom: whenRelevant ? 16 : 0),
      child: _AppearanceCard(child: link),
    );
  }
}

/// 今日页的考试提醒：每个考试计划一行，最近的考试在前。
class _ExamPlanLinks extends StatelessWidget {
  const _ExamPlanLinks({required this.store, this.initialPlans});
  final AppStore store;
  final List<({DeckData deck, ExamProgress progress})>? initialPlans;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: store.dataRevision,
    builder: (_, _, _) => FutureBuilder(
      future: store.examPlans(),
      initialData: initialPlans,
      builder: (context, snapshot) => snapshot.data?.isNotEmpty != true
          ? const SizedBox.shrink()
          : _links(snapshot.data!),
    ),
  );

  Widget _links(List<({DeckData deck, ExamProgress progress})> plans) =>
      plans.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: _AppearanceCard(
            child: Column(
              children: [
                for (final (i, e) in plans.indexed) ...[
                  if (i > 0)
                    const Divider(height: 1, indent: 68, endIndent: 16),
                  _SettingsPageLink(
                    page: _ExamPlanPage(
                      store: store,
                      deck: e.deck,
                      initialProgress: e.progress,
                    ),
                    radius: _settingsRowRadius(i, plans.length),
                    builder: (onTap) => ValueListenableBuilder<int>(
                      valueListenable: store.dataRevision,
                      builder: (_, _, _) => FutureBuilder(
                        future: store.examProgress(e.deck.id),
                        initialData: e.progress,
                        builder: (_, snapshot) {
                          final p = snapshot.data ?? e.progress;
                          return _StatusEntryTile(
                            icon: Icons.event_note_rounded,
                            title: e.deck.name,
                            badge: _examBadge(p),
                            badgeHighlight: !p.overdue,
                            subtitle: _examSubtitle(p),
                            onTap: onTap,
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
}

String _examBadge(ExamProgress p) {
  if (p.overdue) return '已过期';
  final days = p.daysLeft - 1;
  return days <= 0 ? '今天考试' : '剩 $days 天';
}

String _examSubtitle(ExamProgress p) => p.overdue
    ? '已练过 ${p.covered} / ${p.total} 张'
    : p.remaining > 0
    ? (p.todayRemaining > 0 ? '今日还需覆盖 ${p.todayRemaining} 张' : '今日覆盖已完成')
    : '已全部练过${p.weak > 0 ? ' · ${p.weak} 张待巩固' : ''}';

class _LearningPlanPage extends StatelessWidget {
  const _LearningPlanPage({required this.store, this.initialPlan});
  final AppStore store;
  final LearningPlanSummary? initialPlan;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (_, _) => _SettingsDetail(
      title: '时间与积压恢复',
      child: _Load(
        future: store.learningPlan(),
        initialData: initialPlan,
        builder: (plan) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _AppearanceHeader('今天的节奏', Icons.timelapse_rounded),
            _AppearanceCard(
              child: Column(
                children: [
                  _planValue('剩余任务', '${plan.remaining}', '张'),
                  _settingsDivider,
                  _planValue('预计用时', '${plan.estimatedMinutes}', '分钟'),
                  _settingsDivider,
                  _planValue(
                    '今日已学习',
                    (plan.elapsedMs / 60000).floor().toString(),
                    '分钟',
                  ),
                  _settingsDivider,
                  _PlanMenu<int>(
                    title: '每日时间预算',
                    value: plan.settings.dailyMinutes,
                    options: const {
                      0: '不设预算',
                      5: '5 分钟',
                      10: '10 分钟',
                      15: '15 分钟',
                      20: '20 分钟',
                      30: '30 分钟',
                      60: '60 分钟',
                    },
                    onChanged: (v) => _action(
                      context,
                      () => store.saveLearningPlan(
                        plan.settings.copyWith(dailyMinutes: v),
                      ),
                    ),
                  ),
                  if (plan.budgetOverridden) ...[
                    _settingsDivider,
                    _planValue('今日预算提醒', '已暂时忽略', ''),
                  ],
                ],
              ),
            ),
            _settingsFootnote(
              context,
              plan.samples == 0
                  ? '预计用时暂按每张 20 秒估算，完成几张后会自动贴合你的节奏。'
                  : '预计用时按近期作答速度自动估算。',
            ),
            const _AppearanceHeader('把积压分成小批', Icons.restore_rounded),
            _AppearanceCard(
              child: Column(
                children: [
                  _planValue('尚未完成的过期复习', '${plan.overdue}', '张'),
                  _settingsDivider,
                  _PlanMenu<int>(
                    title: '恢复目标',
                    value: plan.recovering ? plan.recoveryDays : 0,
                    options: {
                      0: '暂不分期',
                      if (plan.recovering &&
                          ![2, 3, 7, 14].contains(plan.recoveryDays))
                        plan.recoveryDays: '${plan.recoveryDays} 天内',
                      2: '2 天内',
                      3: '3 天内',
                      7: '7 天内',
                      14: '14 天内',
                    },
                    onChanged: (v) => _action(
                      context,
                      () => store.saveLearningPlan(
                        plan.settings.copyWith(
                          recoveryUntil: () => v == 0
                              ? null
                              : studyDate(
                                  DateTime.now(),
                                  store.preferences.dayStartHour,
                                ).add(Duration(days: v - 1)),
                        ),
                      ),
                    ),
                  ),
                  if (plan.recovering) ...[
                    _settingsDivider,
                    _planValue(
                      '目标日期',
                      dayKey(plan.settings.recoveryUntil!),
                      '',
                    ),
                    _settingsDivider,
                    _planValue('今日积压批次', '${plan.todayBatch}', '张'),
                    _settingsDivider,
                    _planValue('今日分批剩余', '${plan.todayBatchLeft}', '张'),
                    _settingsDivider,
                    _planValue('之后分期安排', '${plan.heldBack}', '张'),
                    _settingsDivider,
                    GlassSwitchListTile(
                      title: const Text('补回期间暂停新卡'),
                      value: plan.settings.pauseNew,
                      onChanged: (v) => _action(
                        context,
                        () => store.saveLearningPlan(
                          plan.settings.copyWith(pauseNew: v),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: plan.remaining == 0
                  ? null
                  : () => _push(context, _StudyPage(store: store)),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(plan.remaining == 0 ? '今日任务已完成' : '开始今日学习'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ExamPlanPage extends StatefulWidget {
  const _ExamPlanPage({
    required this.store,
    required this.deck,
    this.initialProgress,
  });
  final AppStore store;
  final DeckData deck;
  final ExamProgress? initialProgress;
  @override
  State<_ExamPlanPage> createState() => _ExamPlanPageState();
}

class _ExamPlanPageState extends State<_ExamPlanPage> {
  bool _busy = false;

  Future<void> _sprint() async {
    final cards = await widget.store.examSprintCards(widget.deck.id);
    if (!mounted) return;
    if (cards.isEmpty) {
      _toast(context, '没有需要提前复习的卡片');
      return;
    }
    if (!await _confirm(
      context,
      '提前复习 ${cards.length} 张卡片？',
      '将备考范围内考试日之后到期、今天尚未正式作答的已学卡提前到今日到期，仍按每日复习上限安排。这会修改到期日；记忆状态和历史保留，下次评分会正常更新排期。共享这些卡片的其他牌组也会同步。',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      final count = await widget.store.startExamSprint(widget.deck.id);
      if (mounted) _toast(context, '已将 $count 张卡提前到今日到期');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _date(ExamPlan? plan) async {
    final now = DateTime.now();
    final baseTheme = Theme.of(context);
    final first = dayStart(now);
    final last = DateTime(now.year + 10, 12, 31);
    final initial = plan != null && !plan.targetDate.isBefore(first)
        ? plan.targetDate
        : now.add(const Duration(days: 7));
    final date = LiquidGlassScope.modernOf(context)
        ? await _pickGlassDate(
            context,
            initial: initial,
            first: first,
            last: last,
            title: '选择考试日期',
          )
        : await showGlassDialog<DateTime>(
            context: context,
            glassSurface: false,
            builder: (_) => Theme(
              data: baseTheme.copyWith(
                datePickerTheme: DatePickerThemeData(
                  backgroundColor: SurfaceLevel.floatingOf(
                    baseTheme.colorScheme,
                  ).colorOf(baseTheme.colorScheme),
                  surfaceTintColor: Colors.transparent,
                  shape: const RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.all(Radius.circular(28)),
                  ),
                ),
              ),
              child: Localizations.override(
                context: context,
                locale: const Locale('zh', 'CN'),
                delegates: GlobalMaterialLocalizations.delegates,
                child: DatePickerDialog(
                  initialDate: initial,
                  firstDate: first,
                  lastDate: last,
                  helpText: '选择考试日期',
                  cancelText: '取消',
                  confirmText: '保存',
                ),
              ),
            ),
          );
    if (date == null) return;
    await widget.store.saveExamPlan(
      widget.deck.id,
      plan?.copyWith(targetDate: date) ??
          ExamPlan(targetDate: date, startedAt: now),
    );
  }

  Future<void> _start(int count, {bool weak = false}) async {
    final previous = await widget.store.practiceSession();
    if (!mounted) return;
    if (previous != null &&
        previous.queue.isNotEmpty &&
        !await _confirm(
          context,
          '替换未完成的专项练习？',
          weak
              ? '已作答的记录与覆盖进度保留，新的练习只挑选最近答成“模糊”或“忘记”的卡片。'
              : '已作答的记录与覆盖进度保留，新的练习会从尚未覆盖的卡片中选取。',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await widget.store.startExamPractice(
        widget.deck.id,
        limit: count,
        weak: weak,
      );
      if (mounted) await _push(context, _PracticePage(store: widget.store));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (_, _) => _SettingsDetail(
      title: '考试计划',
      child: _Load(
        future: widget.store.examProgress(widget.deck.id),
        initialData: widget.initialProgress,
        builder: (progress) {
          final plan = progress?.plan;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _AppearanceHeader(widget.deck.name, Icons.event_note_rounded),
              _AppearanceCard(
                child: Column(
                  children: [
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                      ),
                      title: const Text('考试日期'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            plan == null ? '未设置' : dayKey(plan.targetDate),
                            style: TextStyle(
                              fontSize: 14,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.calendar_month_outlined,
                            size: 20,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ],
                      ),
                      onTap: () => _action(context, () => _date(plan)),
                    ),
                    if (plan != null) ...[
                      _settingsDivider,
                      _Load(
                        future: widget.store.planningChapters(widget.deck.id),
                        initialData: widget.deck.chapters,
                        builder: (chapters) => _PlanMenu<String>(
                          title: '备考范围',
                          value: plan.chapter ?? '',
                          options: {
                            '': '整副牌组',
                            if (plan.chapter != null)
                              plan.chapter!: plan.chapter!,
                            for (final c in chapters)
                              if (c.isNotEmpty) c: c,
                          },
                          onChanged: (v) => _action(
                            context,
                            () => widget.store.saveExamPlan(
                              widget.deck.id,
                              plan.copyWith(
                                chapter: () => v.isEmpty ? null : v,
                              ),
                            ),
                          ),
                        ),
                      ),
                      _settingsDivider,
                      GlassSwitchListTile(
                        title: const Text('计入建计划前的记录'),
                        value: plan.countHistory,
                        onChanged: (v) => _action(
                          context,
                          () => widget.store.saveExamPlan(
                            widget.deck.id,
                            plan.copyWith(countHistory: v),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (progress != null) ...[
                _AppearanceCard(
                  child: Column(
                    children: [
                      _planValue(
                        '已练过',
                        '${progress.covered} / ${progress.total}',
                        '张',
                      ),
                      _settingsDivider,
                      _planValue(
                        progress.overdue ? '目标日期已过' : '含今天还剩',
                        progress.overdue
                            ? dayKey(progress.plan.targetDate)
                            : '${progress.daysLeft}',
                        progress.overdue ? '' : '天',
                      ),
                      if (!progress.plan.countHistory) ...[
                        _settingsDivider,
                        _planValue(
                          '覆盖统计起点',
                          dayKey(progress.plan.startedAt),
                          '',
                        ),
                      ],
                      _settingsDivider,
                      _planValue('今日新覆盖', '${progress.todayCovered}', '张'),
                      _settingsDivider,
                      _planValue('今日还建议覆盖', '${progress.todayRemaining}', '张'),
                      _settingsDivider,
                      _planValue('最近答错待巩固', '${progress.weak}', '张'),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                ExcludeSemantics(
                  child: _SmoothProgress(
                    value: progress.total == 0
                        ? 0
                        : progress.covered / progress.total,
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHigh,
                  ),
                ),
                _settingsFootnote(
                  context,
                  progress.remaining == 0
                      ? progress.weak > 0
                            ? '当前范围已经全部练过。还有 ${progress.weak} 张最近答成“模糊”或“忘记”，可以开始第二轮巩固。'
                            : '当前范围已经全部练过，最近也没有答错的卡片。'
                      : progress.todayRemaining == 0
                      ? '今日覆盖建议已完成，仍可多练一批。'
                      : '建议今天覆盖 ${progress.dailyTarget} 张；明天会按剩余范围与时间重新估算。',
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _busy || progress.remaining == 0
                      ? null
                      : () => _action(
                          context,
                          () => _start(
                            progress.todayRemaining > 0
                                ? progress.todayRemaining
                                : math.min(
                                    progress.remaining,
                                    widget.store.preferences.practiceLimit,
                                  ),
                          ),
                        ),
                  icon: const Icon(Icons.school_outlined),
                  label: Text(_busy ? '正在准备…' : '练习尚未覆盖的卡片'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _busy || progress.weak == 0
                      ? null
                      : () => _action(
                          context,
                          () => _start(
                            math.min(
                              progress.weak,
                              widget.store.preferences.practiceLimit,
                            ),
                            weak: true,
                          ),
                        ),
                  icon: const Icon(Icons.replay_rounded),
                  label: const Text('巩固最近答错的卡片'),
                ),
                _settingsFootnote(
                  context,
                  '今日统计与学习任务统一在每天 ${widget.store.preferences.dayStartHour} 点切换。',
                ),
                const SizedBox(height: 16),
                _AppearanceCard(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    title: const Text('考前冲刺'),
                    subtitle: Text(
                      progress.overdue || progress.daysLeft > 8
                          ? '考前一周至考试当天可用，按学习日计算。'
                          : '把考试日之后到期的已学卡提前到今日正式复习。启用前会显示张数。',
                    ),
                    trailing: const Icon(Icons.fast_forward_rounded, size: 20),
                    onTap: _busy || progress.overdue || progress.daysLeft > 8
                        ? null
                        : () => _action(context, _sprint),
                  ),
                ),
                const SizedBox(height: 12),
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: () => _action(context, () async {
                    if (await _confirm(
                      context,
                      '移除考试计划？',
                      '仅移除目标日期，原有卡片与学习记录保留；已执行的冲刺排期不撤回。重新创建后从新的起点计算覆盖度。',
                      confirmLabel: '移除计划',
                      destructive: true,
                    )) {
                      await widget.store.saveExamPlan(widget.deck.id, null);
                    }
                  }),
                  child: const Text('移除考试计划'),
                ),
              ] else
                _settingsFootnote(
                  context,
                  '设置日期后，按剩余天数安排覆盖量，直接复用专项练习。原有正式复习计划照常进行。',
                ),
            ],
          );
        },
      ),
    ),
  );
}
