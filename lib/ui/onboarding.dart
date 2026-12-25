part of 'app.dart';

const _budgetChoices = {
  10: '10 分钟',
  15: '15 分钟',
  20: '20 分钟',
  30: '30 分钟',
  0: '不设预算',
};

/// 首次使用的纯离线两步引导：起始方式（可选添加示例卡片）→ 每天学多久。
class _OnboardingPage extends StatefulWidget {
  const _OnboardingPage({required this.store});
  final AppStore store;
  @override
  State<_OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<_OnboardingPage> {
  int _step = 0, _direction = 1;
  bool _addExamples = true;
  int _minutes = 20;
  bool _finishing = false;

  void _go(int step) => setState(() {
    _direction = step > _step ? 1 : -1;
    _step = step;
  });

  Future<void> _finish() async {
    setState(() => _finishing = true);
    try {
      final plan = await widget.store.learningPlanSettings();
      await widget.store.saveLearningPlan(
        plan.copyWith(dailyMinutes: _minutes),
      );
      if (_addExamples) {
        final existing = await widget.store.decks();
        final hasExamples = existing.any(
          (d) => d.name == '记忆的起点' && d.group == '示例',
        );
        if (!hasExamples) {
          await widget.store.addExamples();
        }
      }
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _finishing = false);
    }
  }

  Widget _intro(BuildContext context, String title, String detail) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (var i = 0; i < 2; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: AnimatedContainer(
                    duration: _duration(context, 220),
                    curve: Curves.easeOutCubic,
                    height: 4,
                    decoration: BoxDecoration(
                      color: i <= _step
                          ? colors.primary
                          : colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          Text(
            '第 ${_step + 1} 步，共 2 步',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: colors.primary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            title,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            detail,
            style: TextStyle(
              fontSize: 14,
              height: 1.6,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _startStep(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final options = [
      (
        value: true,
        icon: Icons.auto_stories_outlined,
        title: '添加示例卡片',
        subtitle: '创建“记忆的起点”示例牌组，包含基础问答、公式和挖空卡片，之后也可随时删除。',
      ),
      (
        value: false,
        icon: Icons.edit_note_rounded,
        title: '暂不添加，直接新建或导入',
        subtitle: '完成后可在“牌组”页新建牌组，或导入文本、Markdown、表格、Anki（.apkg）与分享包（.mdeck）。',
      ),
    ];
    return [
      _intro(
        context,
        '从哪里开始？',
        'Mecard 将卡片、媒体和学习记录保存在本机，无需账号即可离线使用。你可以先加入示例卡片体验流程，也可以直接创建或导入自己的资料。',
      ),
      _AppearanceCard(
        child: Column(
          children: [
            for (var i = 0; i < options.length; i++) ...[
              if (i > 0) _settingsDivider,
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                shape: RoundedSuperellipseBorder(
                  borderRadius: _settingsRowRadius(i, options.length),
                ),
                leading: Icon(options[i].icon),
                title: Text(options[i].title),
                subtitle: Text(options[i].subtitle),
                trailing: Icon(
                  _addExamples == options[i].value
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: _addExamples == options[i].value
                      ? colors.primary
                      : colors.onSurfaceVariant,
                ),
                onTap: () => setState(() => _addExamples = options[i].value),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 24),
      FilledButton(onPressed: () => _go(1), child: const Text('下一步')),
    ];
  }

  List<Widget> _budgetStep(BuildContext context) => [
    _intro(
      context,
      '每天学多久？',
      '到时间后会提醒你休息，没学完的卡片留到之后，复习日期不会因此推迟。漏学几天积压了，也可以分几天补回。',
    ),
    _GlassGooSurface(
      enabled: _budgetChoices.length <= 6,
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final entry in _budgetChoices.entries)
            _GlassChoice(
              label: entry.value,
              selected: _minutes == entry.key,
              onPressed: () => setState(() => _minutes = entry.key),
            ),
        ],
      ),
    ),
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: Text(
        _minutes == 0
            ? '不限制每天的学习时间，按每副牌组的新学和复习上限安排。'
            : '按每张约 20 秒估算，每天约 ${_minutes * 3} 张。之后可以在“设置 → 学习偏好 → 时间与积压恢复”调整。',
        style: TextStyle(
          height: 1.6,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ),
    FilledButton(
      onPressed: _finishing ? null : () => _action(context, _finish),
      child: Text(
        _finishing
            ? '正在准备…'
            : _addExamples
            ? '添加示例并开始'
            : '开始使用',
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _step == 0,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _go(_step - 1);
    },
    child: _SettingsScaffold(
      title: '欢迎使用',
      showBack: _step > 0,
      actions: [
        TextButton(
          onPressed: _finishing ? null : () => Navigator.of(context).pop(),
          child: const Text('跳过'),
        ),
        const SizedBox(width: 8),
      ],
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: AnimatedSwitcher(
            duration: _duration(context, 280),
            transitionBuilder: (child, animation) {
              if (MediaQuery.disableAnimationsOf(context)) {
                return FadeTransition(opacity: animation, child: child);
              }
              final incoming = child.key == ValueKey(_step);
              final dx = (incoming ? .06 : -.06) * _direction;
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: animation.drive(
                    Tween(
                      begin: Offset(dx, 0),
                      end: Offset.zero,
                    ).chain(CurveTween(curve: Curves.easeOutCubic)),
                  ),
                  child: child,
                ),
              );
            },
            child: ListView(
              key: ValueKey(_step),
              padding: _settingsContentPadding(context),
              children: _step == 0 ? _startStep(context) : _budgetStep(context),
            ),
          ),
        ),
      ),
    ),
  );
}
