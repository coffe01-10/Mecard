part of 'app.dart';

// 外观页面布局沿用 GPL-3.0 上游设计，见 third_party/GPL-3.0。
const _navigationDestinations = [
  NavigationDockDestination(glyph: Icons.wb_sunny_outlined, label: '今日'),
  NavigationDockDestination(glyph: Icons.layers_outlined, label: '牌组'),
  NavigationDockDestination(glyph: Icons.bar_chart_rounded, label: '统计'),
  NavigationDockDestination(glyph: Icons.tune_rounded, label: '设置'),
];

Widget _appearanceBack(BuildContext context, {VoidCallback? onPressed}) {
  final c = Theme.of(context).colorScheme;
  final glass = LiquidGlassScope.of(context);
  final baseStyle = IconButton.styleFrom(
    fixedSize: const Size.square(44),
    minimumSize: const Size.square(44),
    padding: EdgeInsets.zero,
    iconSize: 24,
    foregroundColor: c.onSurface,
    backgroundColor: glass
        ? Colors.transparent
        : SurfaceLevel.floatingOf(c).colorOf(c),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
  final style = glass
      ? LiquidGlass.buttonStyle((_) => LiquidGlassScope.controlStyleOf(context))
            .merge(baseStyle)
            .merge(ElasticPress.buttonStyle)
      : baseStyle;
  final button = IconButton(
    tooltip: MaterialLocalizations.of(context).backButtonTooltip,
    style: style,
    onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
    icon: const Icon(Icons.arrow_back_rounded),
  );
  return Center(child: glass ? ElasticButton(child: button) : button);
}

class _AppearancePage extends StatefulWidget {
  const _AppearancePage({required this.store});
  final AppStore store;
  @override
  State<_AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<_AppearancePage> {
  @override
  void initState() {
    super.initState();
    widget.store.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.store.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    setState(() {});
  }

  void _save(void Function(Preferences) update) => _action(context, () async {
    widget.store.updatePreferences(update);
    await widget.store.savePreferences();
  });

  void _saveReadingLayout(double _) =>
      _action(context, widget.store.savePreferences);

  @override
  Widget build(BuildContext context) {
    final p = widget.store.preferences;
    final c = Theme.of(context).colorScheme;
    return _SettingsScaffold(
      title: '外观与阅读',
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: _settingsContentPadding(context),
            children: [
              _AppearanceLivePreview(preferences: p),
              _ReadingPresetChoices(
                preferences: p,
                onChanged: (id) => _save((p) => applyReadingPreset(p, id)),
              ),
              _AppearanceChoices(
                title: '主题模式',
                icon: Icons.brightness_6_outlined,
                value: p.theme,
                choices: [
                  (
                    value: 'system',
                    label: '跟随系统',
                    preview: const _MiniAppearance(split: true),
                  ),
                  (
                    value: 'light',
                    label: '浅色',
                    preview: const _MiniAppearance(dark: false),
                  ),
                  (
                    value: 'dark',
                    label: '深色',
                    preview: const _MiniAppearance(dark: true),
                  ),
                ],
                onChanged: (value) => _save((p) => p.theme = value),
              ),
              _AppearanceHeader('纯黑背景', Icons.contrast),
              _AppearanceCard(
                child: GlassSwitchListTile(
                  title: const Text('深色模式使用纯黑'),
                  value: p.pureBlack,
                  onChanged: (value) => _save((p) => p.pureBlack = value),
                ),
              ),
              _AppearanceHeader('主题色', Icons.palette_outlined),
              _AppearanceCard(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (final value in [
                            null,
                            0xff5479bc,
                            0xff49776a,
                            0xff8f6594,
                            0xff9b6a45,
                            0xff526b7a,
                          ])
                            _ThemeSwatch(
                              color: value == null ? c.primary : Color(value),
                              system: value == null,
                              selected: value == null
                                  ? p.dynamicColor
                                  : !p.dynamicColor && p.color == value,
                              onTap: () => _save((p) {
                                p.dynamicColor = value == null;
                                if (value != null) p.color = value;
                              }),
                            ),
                        ],
                      ),
                    ),
                    GlassSwitchListTile(
                      title: const Text('跟随系统动态取色'),
                      value: p.dynamicColor,
                      onChanged: (value) =>
                          _save((p) => p.dynamicColor = value),
                    ),
                    _settingsDivider,
                    _AppearanceMenu(
                      title: '色彩风格',
                      value: p.colorStyle,
                      options: const {
                        'tonalSpot': '柔和',
                        'vibrant': '鲜明',
                        'neutral': '中性',
                      },
                      onChanged: (value) => _save((p) => p.colorStyle = value),
                    ),
                  ],
                ),
              ),
              _AppearanceChoices(
                title: '导航栏样式',
                icon: Icons.layers_outlined,
                value: p.floatingNavigation ? 'floating' : 'docked',
                choices: const [
                  (value: 'floating', label: '悬浮', preview: _MiniAppearance()),
                  (
                    value: 'docked',
                    label: '固定',
                    preview: _MiniAppearance(floating: false),
                  ),
                ],
                onChanged: (value) =>
                    _save((p) => p.floatingNavigation = value == 'floating'),
              ),
              _AppearanceChoices(
                title: '页面切换动画',
                icon: Icons.swipe_outlined,
                value: p.tabAnimation,
                choices: const [
                  (
                    value: 'slide',
                    label: '滑动',
                    preview: _MiniAppearance(motion: 'slide'),
                  ),
                  (
                    value: 'fade',
                    label: '淡入淡出',
                    preview: _MiniAppearance(motion: 'fade'),
                  ),
                ],
                onChanged: (value) => _save((p) => p.tabAnimation = value),
              ),
              _AppearanceChoices(
                title: '液态玻璃',
                icon: Icons.blur_on_rounded,
                value: p.liquidGlass,
                choices: const [
                  (
                    value: 'none',
                    label: '关闭',
                    preview: _MiniAppearance(glass: false),
                  ),
                  (
                    value: 'standard',
                    label: '标准',
                    preview: _MiniAppearance(glass: true),
                  ),
                  (
                    value: 'ultra',
                    label: '超高',
                    preview: _MiniAppearance(glass: true, ultra: true),
                  ),
                ],
                onChanged: (value) => _save((p) => p.liquidGlass = value),
              ),
              _AppearanceHeader('全局玻璃质感', Icons.opacity_rounded),
              _AppearanceCard(
                child: Column(
                  children: [
                    GlassSwitchListTile(
                      title: const Text('使用新版玻璃组件'),
                      subtitle: AnimatedSwitcher(
                        duration: _duration(context, 220, reducedMs: 110),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        layoutBuilder: (current, previous) => Stack(
                          alignment: AlignmentDirectional.centerStart,
                          children: [...previous, ?current],
                        ),
                        child: Text(
                          p.useModernGlass ? 'Liquid Glass Widgets' : '经典组件',
                          key: ValueKey(p.useModernGlass),
                        ),
                      ),
                      value: p.useModernGlass,
                      onChanged: (value) =>
                          _save((p) => p.useModernGlass = value),
                    ),
                    _GlassMaterialPreview(preferences: p),
                    _PreferenceSlider(
                      title: '透明度',
                      value: 1 - p.dockOpacity,
                      max: 1,
                      divisions: 20,
                      label: '${((1 - p.dockOpacity) * 100).round()}%',
                      enabled: p.liquidGlass != 'none',
                      onChanged: (v) => widget.store.updatePreferences(
                        (p) => p.dockOpacity = 1 - v,
                      ),
                      onChangeEnd: (_) =>
                          _action(context, widget.store.savePreferences),
                    ),
                    _PreferenceSlider(
                      title: '背景模糊',
                      value: p.dockBlur,
                      max: 30,
                      divisions: 30,
                      label: '${p.dockBlur.round()}',
                      enabled: p.liquidGlass != 'none',
                      onChanged: (v) =>
                          widget.store.updatePreferences((p) => p.dockBlur = v),
                      onChangeEnd: (_) =>
                          _action(context, widget.store.savePreferences),
                    ),
                    TextButton(
                      onPressed: () => _save((p) {
                        p.dockOpacity = .58;
                        p.dockBlur = 16;
                      }),
                      child: const Text('恢复默认质感'),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
              _AppearanceHeader('文字与排版', Icons.text_fields_rounded),
              _AppearanceCard(
                child: Column(
                  children: [
                    _AppearanceMenu(
                      title: '卡片布局',
                      value: p.cardLayout,
                      options: const {'spacious': '宽松布局', 'compact': '紧凑布局'},
                      onChanged: (value) => _save((p) => p.cardLayout = value),
                    ),
                    _settingsDivider,
                    _AppearanceMenu(
                      title: '字体',
                      value: p.fontFamily,
                      options: const {
                        'system': '系统默认',
                        'sans-serif': '无衬线',
                        'serif': '衬线',
                        'monospace': '等宽',
                      },
                      onChanged: (value) => _save((p) => p.fontFamily = value),
                    ),
                    _settingsDivider,
                    _PreferenceSlider(
                      title: '界面字号',
                      value: p.textScale,
                      min: .85,
                      max: 1.4,
                      divisions: 11,
                      label: '${(p.textScale * 100).round()}%',
                      onChanged: (value) => widget.store.updatePreferences(
                        (p) => p.textScale = value,
                      ),
                      onChangeEnd: (_) =>
                          _action(context, widget.store.savePreferences),
                    ),
                    _PreferenceSlider(
                      title: '卡片阅读字号',
                      value: p.fontSize,
                      min: 14,
                      max: 30,
                      divisions: 8,
                      label: '${p.fontSize.round()}',
                      onChanged: (value) => setState(() => p.fontSize = value),
                      onChangeEnd: (_) =>
                          _action(context, widget.store.savePreferences),
                    ),
                    _PreferenceSlider(
                      title: '正文行高',
                      value: p.cardLineHeight,
                      min: Preferences.minCardLineHeight,
                      max: Preferences.maxCardLineHeight,
                      divisions: 15,
                      label: '${p.cardLineHeight.toStringAsFixed(2)}×',
                      onChanged: (value) => widget.store.updatePreferences(
                        (p) => p.cardLineHeight = (value * 100).round() / 100,
                      ),
                      onChangeEnd: _saveReadingLayout,
                    ),
                    _PreferenceSlider(
                      title: '段落间距',
                      value: p.cardParagraphSpacing,
                      min: Preferences.minCardParagraphSpacing,
                      max: Preferences.maxCardParagraphSpacing,
                      divisions: 14,
                      label: '${p.cardParagraphSpacing.toStringAsFixed(0)} px',
                      onChanged: (value) => widget.store.updatePreferences(
                        (p) => p.cardParagraphSpacing = value.roundToDouble(),
                      ),
                      onChangeEnd: _saveReadingLayout,
                    ),
                    _ReadingLayoutPreview(store: widget.store),
                    TextButton(
                      onPressed: () => _save((p) {
                        p.cardLineHeight = Preferences.defaultCardLineHeight;
                        p.cardParagraphSpacing =
                            Preferences.defaultCardParagraphSpacing;
                      }),
                      child: const Text('恢复默认排版'),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
              _AppearanceHeader('动态效果', Icons.motion_photos_off_outlined),
              _AppearanceCard(
                child: GlassSwitchListTile(
                  title: const Text('减少动态效果'),
                  value: p.reduceMotion,
                  onChanged: (value) => _save((p) => p.reduceMotion = value),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AppearanceHeader extends StatelessWidget {
  const _AppearanceHeader(this.title, this.icon, {this.top = 28});
  final String title;
  final IconData icon;
  final double top;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(16, top, 16, 12),
    child: Row(
      children: [
        Icon(
          icon,
          size: 18,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    ),
  );
}

class _AppearanceCard extends StatelessWidget {
  const _AppearanceCard({required this.child, this.radius = 24});
  final Widget child;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    // 卡片内部输入框相对纸白卡片需要柔和凹槽层级，避免浅色模式下白框融入白底。
    final nestedFill = c.brightness == Brightness.light
        ? c.surfaceContainerLow
        : c.surfaceContainerHighest;
    // 新旧玻璃模式统一复用稳定的 Material 卡片外壳，避免切换玻璃组件时销毁卡片内子树并打断过渡动画；
    // 同时注入 InheritedGlassSurfaceStyle.solid，让卡片内新版输入框自动呈现柔和凹槽实心样式。
    return Material(
      color: _settingsCard(c),
      surfaceTintColor: Colors.transparent,
      textStyle: theme.textTheme.bodyMedium?.copyWith(
        color: c.onSurface,
        decoration: TextDecoration.none,
      ),
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(radius),
      ),
      clipBehavior: Clip.antiAlias,
      child: modern.InheritedGlassSurfaceStyle(
        surfaceStyle: modern.GlassSurfaceStyle.solid,
        child: Theme(
          data: theme.copyWith(
            inputDecorationTheme: theme.inputDecorationTheme.copyWith(
              fillColor: nestedFill,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _ReadingPresetChoices extends StatelessWidget {
  const _ReadingPresetChoices({
    required this.preferences,
    required this.onChanged,
  });

  final Preferences preferences;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final current = kReadingPresets
        .where((preset) => preset.id == preferences.readingPreset)
        .firstOrNull;
    final modified =
        preferences.readingPreset == 'custom' ||
        (current != null && !current.matches(preferences));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 28, 16, 12),
          child: Row(
            children: [
              Icon(
                Icons.auto_stories_outlined,
                size: 18,
                color: c.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '阅读场景预设',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: c.onSurfaceVariant,
                  ),
                ),
              ),
              if (modified)
                Text(
                  '已微调',
                  style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
                ),
            ],
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 10.0;
            final columns = constraints.maxWidth >= 520 ? 4 : 2;
            final itemWidth =
                (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: 14,
              children: [
                for (final preset in kReadingPresets)
                  SizedBox(
                    width: itemWidth,
                    child: _ReadingPresetChoiceItem(
                      preset: preset,
                      selected: preset.id == preferences.readingPreset,
                      onTap: () => onChanged(preset.id),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _ReadingPresetChoiceItem extends StatelessWidget {
  const _ReadingPresetChoiceItem({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final ReadingPresetSpec preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: '阅读场景预设：${preset.label}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () {
          AppHaptics.selection(context);
          onTap();
        },
        child: Column(
          children: [
            AnimatedContainer(
              duration: _duration(context, 200),
              padding: EdgeInsets.all(selected ? 4 : 5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: selected
                      ? c.primary
                      : c.outlineVariant.withValues(alpha: .45),
                  width: selected ? 2 : 1,
                ),
              ),
              child: _MiniReadingPresetPreview(preset: preset),
            ),
            const SizedBox(height: 8),
            Text(
              preset.label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 6),
            Icon(
              selected ? Icons.check_circle : Icons.radio_button_unchecked,
              color: selected ? c.primary : c.outlineVariant,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniReadingPresetPreview extends StatelessWidget {
  const _MiniReadingPresetPreview({required this.preset});

  final ReadingPresetSpec preset;

  @override
  Widget build(BuildContext context) {
    final systemDark = Theme.of(context).brightness == Brightness.dark;
    final dark = switch (preset.id) {
      'warm_paper' => false,
      'deep_night' => true,
      _ => systemDark,
    };
    final pageBg = switch (preset.id) {
      'warm_paper' => const Color(0xfff4ecdc),
      'deep_night' => Colors.black,
      'high_contrast' =>
        dark ? const Color(0xff101318) : const Color(0xfff5f6fa),
      _ => dark ? const Color(0xff202127) : const Color(0xfff0f1f7),
    };
    final cardBg = switch (preset.id) {
      'warm_paper' => const Color(0xfffaf4e8),
      'deep_night' => const Color(0xff111217),
      'high_contrast' => dark ? const Color(0xff161a22) : Colors.white,
      _ => dark ? const Color(0xff2c2d35) : Colors.white,
    };
    final seed = Color(preset.color);
    final accent = dark ? Color.lerp(seed, Colors.white, .45)! : seed;
    final lineColor = dark
        ? Colors.white.withValues(alpha: .32)
        : Colors.black.withValues(alpha: .16);
    final cardBorder = switch (preset.id) {
      'warm_paper' => const Color(0xffe1cdb1),
      'deep_night' => const Color(0xff303039),
      'high_contrast' =>
        dark
            ? Colors.white.withValues(alpha: .72)
            : Colors.black.withValues(alpha: .65),
      _ => Colors.transparent,
    };
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: 76,
        width: double.infinity,
        child: ColoredBox(
          color: pageBg,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(10),
                border: cardBorder == Colors.transparent
                    ? null
                    : Border.all(
                        color: cardBorder,
                        width: preset.id == 'high_contrast' ? 1.5 : 1,
                      ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 28,
                      height: 6,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: .88),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(height: 7),
                    Container(
                      width: double.infinity,
                      height: 4,
                      decoration: BoxDecoration(
                        color: lineColor,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 5),
                    FractionallySizedBox(
                      widthFactor: .7,
                      child: Container(
                        height: 4,
                        decoration: BoxDecoration(
                          color: lineColor,
                          borderRadius: BorderRadius.circular(2),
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
    );
  }
}

class _ReadingLayoutPreview extends StatelessWidget {
  const _ReadingLayoutPreview({required this.store});

  final AppStore store;
  static const _sample = r'''顶点和开口决定抛物线的形状。
[P##抛物线的开口方向由 [F#1#二次项系数] 决定。]
[E##y = ax^2 + bx + c]
[P#L#系数为正时，开口向上。]''';

  @override
  Widget build(BuildContext context) {
    final layout = CardReadingLayout.of(context, store.preferences);
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              '卡面预览',
              style: theme.textTheme.labelMedium!.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: ShapeDecoration(
              color: c.surfaceContainerHighest.withValues(alpha: .42),
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(layout.radius + 4),
                side: BorderSide(color: c.outlineVariant.withValues(alpha: .4)),
              ),
            ),
            child: ReadingCardSurface(
              layout: layout,
              child: ContentView(
                source: _sample,
                store: store,
                interactive: false,
                compact: layout.compact,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AppearanceChoices extends StatelessWidget {
  const _AppearanceChoices({
    required this.title,
    required this.icon,
    required this.value,
    required this.choices,
    required this.onChanged,
  });
  final String title, value;
  final IconData icon;
  final List<({String value, String label, Widget preview})> choices;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AppearanceHeader(title, icon),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < choices.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(
                child: Semantics(
                  button: true,
                  selected: choices[i].value == value,
                  label: '$title：${choices[i].label}',
                  excludeSemantics: true,
                  onTap: () => onChanged(choices[i].value),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () {
                      if (choices[i].value != value) {
                        AppHaptics.selection(context);
                      }
                      onChanged(choices[i].value);
                    },
                    child: Column(
                      children: [
                        AnimatedContainer(
                          duration: _duration(context, 200),
                          // 边框加粗 1px 时同步缩减 1px 内边距，保持外框与内部预览尺寸严格恒定。
                          padding: EdgeInsets.all(
                            choices[i].value == value ? 4 : 5,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: choices[i].value == value
                                  ? c.primary
                                  : c.outlineVariant.withValues(alpha: .45),
                              width: choices[i].value == value ? 2 : 1,
                            ),
                          ),
                          child: choices[i].preview,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          choices[i].label,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 12),
                        ),
                        const SizedBox(height: 6),
                        Icon(
                          choices[i].value == value
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          color: choices[i].value == value
                              ? c.primary
                              : c.outlineVariant,
                          size: 20,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _MiniAppearance extends StatelessWidget {
  const _MiniAppearance({
    this.dark,
    this.split = false,
    this.floating = true,
    this.glass = false,
    this.ultra = false,
    this.motion,
  });

  /// 为 null 时自动跟随当前深浅色主题，避免深色/纯黑模式下缩略图刺眼发白。
  final bool? dark;
  final bool split, floating, glass, ultra;
  final String? motion;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final primary = scheme.primary;
    final isDark = dark ?? (scheme.brightness == Brightness.dark);
    final glassFill = isDark
        ? const Color(0xff2c2d35).withValues(alpha: ultra ? .56 : .78)
        : Colors.white.withValues(alpha: ultra ? .4 : .65);
    final glassBorder = isDark
        ? Colors.white.withValues(alpha: .22)
        : Colors.white.withValues(alpha: .9);
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: 105,
        width: double.infinity,
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xff202127)
                      : const Color(0xfff0f1f7),
                  gradient: split
                      ? const LinearGradient(
                          colors: [Color(0xfff0f1f7), Color(0xff202127)],
                          stops: [.5, .5],
                        )
                      : null,
                ),
              ),
            ),
            Positioned(
              left: 10,
              right: 10,
              top: 12,
              child: Column(
                children: [
                  for (var i = 0; i < 3; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Container(
                        height: 14,
                        decoration: BoxDecoration(
                          color: i == 0
                              ? primary.withValues(alpha: isDark ? .7 : .25)
                              : isDark
                              ? Colors.white.withValues(alpha: .1)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (motion != null)
              Positioned(
                left: 14,
                right: 14,
                top: 25,
                child: Icon(
                  motion == 'slide'
                      ? Icons.swipe_rounded
                      : Icons.gradient_rounded,
                  color: primary,
                  size: 28,
                ),
              ),
            Positioned(
              left: floating ? 7 : 0,
              right: floating ? 7 : 0,
              bottom: floating ? 9 : 0,
              child: Container(
                height: 23,
                decoration: BoxDecoration(
                  color: glass
                      ? glassFill
                      : isDark
                      ? const Color(0xff45464d)
                      : Colors.white,
                  borderRadius: BorderRadius.circular(floating ? 16 : 0),
                  border: glass ? Border.all(color: glassBorder) : null,
                  boxShadow: glass
                      ? [
                          BoxShadow(
                            color: primary.withValues(alpha: .15),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: primary.withValues(alpha: i == 1 ? .8 : .25),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppearanceLivePreview extends StatefulWidget {
  const _AppearanceLivePreview({required this.preferences});
  final Preferences preferences;
  @override
  State<_AppearanceLivePreview> createState() => _AppearanceLivePreviewState();
}

class _AppearanceLivePreviewState extends State<_AppearanceLivePreview> {
  int _selected = 0;
  @override
  Widget build(BuildContext context) {
    final p = widget.preferences;
    final c = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    c.primaryContainer,
                    c.tertiaryContainer,
                    c.surfaceContainer,
                  ],
                ),
              ),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRect(
                child: AnimatedSwitcher(
                  duration: _duration(context, 280, reducedMs: 160),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) =>
                      p.tabAnimation == 'fade' ||
                          MediaQuery.disableAnimationsOf(context)
                      ? FadeTransition(opacity: animation, child: child)
                      : FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween(
                              begin: const Offset(.18, 0),
                              end: Offset.zero,
                            ).animate(animation),
                            child: child,
                          ),
                        ),
                  child: Padding(
                    key: ValueKey(_selected),
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _ShellState.labels[_selected],
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            Text(
                              '实时预览',
                              style: TextStyle(
                                fontSize: 11,
                                color: c.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        for (final text in ['每天一点，让记忆慢慢生长', '知识属于你，记忆也是。'])
                          Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(15),
                            decoration: BoxDecoration(
                              color: c.surface.withValues(alpha: .7),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Text(
                              text,
                              style: TextStyle(
                                fontSize: 13,
                                color: c.onSurface,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: p.floatingNavigation
                    ? NavigationDock(
                        destinations: _navigationDestinations,
                        selectedIndex: _selected,
                        onSelected: (value) =>
                            setState(() => _selected = value),
                      )
                    : NavigationBar(
                        height: 64,
                        selectedIndex: _selected,
                        onDestinationSelected: (value) =>
                            setState(() => _selected = value),
                        destinations: [
                          for (final entry in _navigationDestinations)
                            NavigationDestination(
                              icon: Icon(entry.glyph, size: 22),
                              label: entry.label,
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({
    required this.color,
    required this.system,
    required this.selected,
    required this.onTap,
  });
  final Color color;
  final bool system, selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: system ? '系统主题色' : '主题色 ${color.toARGB32().toRadixString(16)}',
    child: InkWell(
      onTap: () {
        if (!selected) AppHaptics.selection(context);
        onTap();
      },
      borderRadius: BorderRadius.circular(24),
      child: AnimatedContainer(
        duration: _duration(context, 200),
        width: 44,
        height: 44,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? color : Colors.transparent,
            width: 2,
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: MediaQuery.disableAnimationsOf(context)
              ? AnimatedOpacity(
                  opacity: selected || system ? 1 : 0,
                  duration: _duration(context, 200),
                  curve: Curves.easeOutCubic,
                  child: Icon(
                    system ? Icons.colorize : Icons.check,
                    size: 18,
                    color:
                        ThemeData.estimateBrightnessForColor(color) ==
                            Brightness.dark
                        ? Colors.white
                        : Colors.black,
                  ),
                )
              : AnimatedScale(
                  scale: selected || system ? 1 : 0,
                  duration: _duration(context, 200),
                  curve: Curves.easeOutBack,
                  child: Icon(
                    system ? Icons.colorize : Icons.check,
                    size: 18,
                    color:
                        ThemeData.estimateBrightnessForColor(color) ==
                            Brightness.dark
                        ? Colors.white
                        : Colors.black,
                  ),
                ),
        ),
      ),
    ),
  );
}

class _AppearanceMenu<T> extends StatelessWidget {
  const _AppearanceMenu({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    this.contentPadding = const EdgeInsets.symmetric(horizontal: 16),
  });
  final String title;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  final EdgeInsetsGeometry contentPadding;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => ListTile(
      contentPadding: contentPadding,
      title: Text(title),
      trailing: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: constraints.maxWidth * .6),
        child: CommonPopupBox(
          popupBuilder: (_) => CommonPopupMenu(
            items: [
              for (final entry in options.entries)
                CommonPopupMenuItem(
                  label: entry.value,
                  checked: value == entry.key,
                  onPressed: () => onChanged(entry.key),
                ),
            ],
          ),
          targetBuilder: (open) => TextButton(
            onPressed: open,
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
              padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 0, 8),
              minimumSize: const Size(44, 40),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: PopupValueText(options[value]!)),
                const SizedBox(width: 4),
                const Icon(Icons.unfold_more_rounded, size: 18),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _GlassMaterialPreview extends StatefulWidget {
  const _GlassMaterialPreview({required this.preferences});
  final Preferences preferences;
  @override
  State<_GlassMaterialPreview> createState() => _GlassMaterialPreviewState();
}

class _GlassMaterialPreviewState extends State<_GlassMaterialPreview> {
  int _selected = 0;

  @override
  Widget build(BuildContext context) {
    final p = widget.preferences;
    final c = Theme.of(context).colorScheme;
    // 保持单一稳定的 LiquidGlassScope 树，避免外层再套 AnimatedSwitcher/缩放导致内部控件被强制销毁重建，
    // 让 _GlassSegments、_GlassToolbar 与 NavigationDock 各自原地交叉淡化并完整保留投影与膨胀镜片。
    return LiquidGlassScope(
      useModernGlass: p.useModernGlass,
      enabled: p.liquidGlass != 'none',
      quality: p.liquidGlass == 'standard'
          ? LiquidGlassQuality.standard
          : LiquidGlassQuality.ultra,
      dockOpacity: p.dockOpacity,
      dockBlur: p.dockBlur,
      child: Container(
        padding: const EdgeInsets.only(top: 16),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              c.primaryContainer,
              c.tertiaryContainer,
              c.secondaryContainer,
            ],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: LiquidGlassGroup(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _GlassSegments<int>(
                  options: {
                    for (var i = 0; i < _navigationDestinations.length; i++)
                      i: _navigationDestinations[i].label,
                  },
                  value: _selected,
                  stretch: true,
                  onChanged: (value) => setState(() => _selected = value),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Spacer(),
                    _GlassToolbar(
                      children: [
                        IconButton(
                          tooltip: '预览上一项',
                          onPressed: () =>
                              setState(() => _selected = (_selected + 3) % 4),
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        IconButton(
                          tooltip: '预览下一项',
                          onPressed: () =>
                              setState(() => _selected = (_selected + 1) % 4),
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ),
                  ],
                ),
                NavigationDock(
                  destinations: _navigationDestinations,
                  selectedIndex: _selected,
                  onSelected: (value) => setState(() => _selected = value),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PreferenceSlider extends StatelessWidget {
  const _PreferenceSlider({
    required this.title,
    required this.value,
    this.min = 0,
    required this.max,
    required this.divisions,
    required this.label,
    required this.onChanged,
    this.onChangeEnd,
    this.enabled = true,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 0),
  });
  final String title, label;
  final double value, min, max;
  final int divisions;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: padding,
        child: Row(
          children: [
            Expanded(child: Text(title)),
            Text(label),
          ],
        ),
      ),
      // 外观卡片无全局左右内边距：仅在新版 GlassSlider 下做水平对齐且不改变垂直高度，
      // 保持与经典 Slider 轨道对齐且切换时整页零上下跳动。
      AnimatedPadding(
        duration: _duration(context, 260, reducedMs: 120),
        curve: Curves.easeOutCubic,
        padding: LiquidGlassScope.modernOf(context)
            ? const EdgeInsets.symmetric(horizontal: 16)
            : EdgeInsets.zero,
        child: AppSlider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          label: LiquidGlassScope.modernOf(context) ? '$title $label' : label,
          semanticFormatterCallback: (_) => '$title $label',
          onChanged: enabled ? onChanged : null,
          onChangeEnd: enabled ? onChangeEnd : null,
        ),
      ),
    ],
  );
}
