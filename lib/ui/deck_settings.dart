part of 'app.dart';

class _DeckSettingsPage extends StatefulWidget {
  const _DeckSettingsPage({required this.store, this.deck});
  final AppStore store;
  final DeckData? deck;

  @override
  State<_DeckSettingsPage> createState() => _DeckSettingsPageState();
}

class _DeckSettingsPageState extends State<_DeckSettingsPage> {
  late final _name = TextEditingController(text: widget.deck?.name ?? '');
  late final _description = TextEditingController(
    text: widget.deck?.description ?? '',
  );
  late final _group = TextEditingController(text: widget.deck?.group ?? '');
  late final _limit = TextEditingController(
    text: '${widget.deck?.newLimit ?? widget.store.preferences.defaultLimit}',
  );
  late final _reviewLimit = TextEditingController(
    text:
        '${(widget.deck == null ? widget.store.preferences.defaultReviewLimit : widget.deck!.reviewLimit) ?? ''}',
  );
  late final _params = TextEditingController(
    text: widget.deck?.params.join(', ') ?? '',
  );
  late final _maxInterval = TextEditingController(
    text: '${widget.deck?.maxInterval ?? ''}',
  );
  late final _targetRetention = ValueNotifier<double>(
    widget.deck?.effectiveTargetRetention ?? Fsrs6.targetRetention,
  );
  late String? _parentDeckId = widget.deck?.parentDeckId;
  late String? _presetId = widget.deck?.presetId;
  List<DeckData> _allDecks = const [];
  List<DeckPreset> _presets = const [];
  String? _error;
  // 校验结果按字段显示在对应输入框下方。
  String? _nameError,
      _limitError,
      _reviewError,
      _paramsError,
      _maxIntervalError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadRelations();
  }

  Future<void> _loadRelations() async {
    final results = await Future.wait([
      widget.store.decks(),
      widget.store.deckPresets(),
    ]);
    if (!mounted) return;
    final all = results[0] as List<DeckData>;
    final selfId = widget.deck?.id;
    final forbidden = selfId == null
        ? const <String>{}
        : await widget.store.descendantDeckIds(selfId);
    if (!mounted) return;
    setState(() {
      _allDecks = [
        for (final d in all)
          if (!forbidden.contains(d.id)) d,
      ];
      _presets = results[1] as List<DeckPreset>;
    });
  }

  void _applyPresetSelection(String? presetId) {
    setState(() {
      _presetId = presetId;
      if (presetId == null) return;
      final preset = _presets.where((p) => p.id == presetId).firstOrNull;
      if (preset == null) return;
      _limit.text = '${preset.newLimit}';
      _reviewLimit.text = '${preset.reviewLimit ?? ''}';
      _maxInterval.text = '${preset.maxInterval ?? ''}';
      _params.text = preset.params.join(', ');
      _targetRetention.value = preset.effectiveTargetRetention;
    });
  }

  @override
  void dispose() {
    _targetRetention.dispose();
    for (final controller in [
      _name,
      _description,
      _group,
      _limit,
      _reviewLimit,
      _params,
      _maxInterval,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  static String? _validateMaxInterval(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final value = int.tryParse(trimmed);
    if (value == null ||
        value < Fsrs6.minMaxInterval ||
        value > Fsrs6.defaultMaxInterval) {
      return '请输入 ${Fsrs6.minMaxInterval}–${Fsrs6.defaultMaxInterval} 之间的整数，留空表示不限';
    }
    return null;
  }

  Future<void> _save() async {
    final n = int.tryParse(_limit.text);
    final reviewText = _reviewLimit.text.trim();
    final reviews = int.tryParse(reviewText);
    final maxIntervalText = _maxInterval.text.trim();
    final maxIntervalVal = int.tryParse(maxIntervalText);
    final parsed = _params.text.trim().isEmpty
        ? <double>[]
        : _params.text
              .trim()
              .split(RegExp(r'[\s,，]+'))
              .where((s) => s.isNotEmpty)
              .map((s) => double.tryParse(s) ?? double.nan)
              .toList();
    const expected = Fsrs6.paramCount;
    final invalid = [
      for (var i = 0; i < parsed.length; i++)
        if (!parsed[i].isFinite) i + 1,
    ];
    setState(() {
      _error = null;
      _nameError = _name.text.trim().isEmpty ? '请输入牌组名称' : null;
      _limitError = n == null || n < 0 ? '请输入 0 或正整数' : null;
      _reviewError = reviewText.isNotEmpty && (reviews == null || reviews < 0)
          ? '请输入 0 或正整数，留空表示不限'
          : null;
      _maxIntervalError = _validateMaxInterval(maxIntervalText);
      _paramsError = parsed.isEmpty
          ? null
          : parsed.length != expected
          ? '需要 $expected 个参数，当前填写了 ${parsed.length} 个'
          : invalid.isNotEmpty
          ? '第 ${invalid.join('、')} 个参数不是有效数字'
          : !Fsrs6.acceptsParams(parsed)
          ? '参数超出 FSRS-6 允许范围'
          : null;
    });
    if (_nameError != null ||
        _limitError != null ||
        _reviewError != null ||
        _maxIntervalError != null ||
        _paramsError != null) {
      return;
    }
    setState(() => _saving = true);
    try {
      final deck = widget.deck;
      final retentionValue = double.parse(
        _targetRetention.value.toStringAsFixed(2),
      );
      final validParentDeckId =
          _parentDeckId != null && _allDecks.any((d) => d.id == _parentDeckId)
          ? _parentDeckId
          : null;
      await widget.store.putDeck(
        DeckData(
          id: deck?.id ?? newId(),
          name: _name.text.trim(),
          description: _description.text.trim(),
          group: _group.text.trim(),
          parentDeckId: validParentDeckId,
          presetId: _presetId,
          newLimit: n!,
          reviewLimit: reviews,
          params: parsed,
          targetRetention:
              (retentionValue - Fsrs6.targetRetention).abs() < 0.005
              ? null
              : retentionValue,
          maxInterval:
              maxIntervalVal != null &&
                  maxIntervalVal < Fsrs6.defaultMaxInterval
              ? maxIntervalVal
              : null,
          noteFolder: deck?.noteFolder ?? '',
          chapters: deck?.chapters ?? [],
          sortOrder: deck?.sortOrder ?? 0,
        ),
      );
      if (mounted) Navigator.pop(context);
    } catch (e, stack) {
      DiagnosticLog.instance.error('保存牌组', e, stack);
      if (mounted) {
        setState(() {
          _error = '$e';
          _saving = false;
        });
      }
    }
  }

  static String? _validateFsrsParams(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parts = trimmed
        .split(RegExp(r'[\s,，]+'))
        .where((s) => s.isNotEmpty)
        .toList();
    final parsed = [for (final s in parts) double.tryParse(s) ?? double.nan];
    const expected = 21;
    final invalid = [
      for (var i = 0; i < parsed.length; i++)
        if (!parsed[i].isFinite) i + 1,
    ];
    if (parsed.length != expected) {
      return '需要 $expected 个参数，当前填写了 ${parsed.length} 个';
    }
    if (invalid.isNotEmpty) {
      return '第 ${invalid.join('、')} 个参数不是有效数字';
    }
    if (!Fsrs6.acceptsParams(parsed)) {
      return '参数超出 FSRS-6 允许范围';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => _SettingsScaffold(
    title: widget.deck == null ? '新建牌组' : '牌组设置',
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: SingleChildScrollView(
          padding: _settingsContentPadding(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _AppearanceHeader('牌组信息', Icons.layers_outlined, top: 4),
              _AppearanceCard(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          AppFormField(
                            TextField(
                              controller: _name,
                              contextMenuBuilder: glassTextContextMenuBuilder,
                              decoration: InputDecoration(
                                labelText: '牌组名称',
                                errorText: _nameError,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          AppFormField(
                            TextField(
                              controller: _description,
                              contextMenuBuilder: glassTextContextMenuBuilder,
                              decoration: const InputDecoration(
                                labelText: '简介（可选）',
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          AppFormField(
                            TextField(
                              controller: _group,
                              contextMenuBuilder: glassTextContextMenuBuilder,
                              decoration: const InputDecoration(
                                labelText: '分组（可选）',
                                hintText: '例如：考研、语言、生活',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_allDecks.isNotEmpty) ...[
                      _settingsDivider,
                      _AppearanceMenu<String>(
                        title: '父牌组',
                        value:
                            _parentDeckId != null &&
                                _allDecks.any((d) => d.id == _parentDeckId)
                            ? _parentDeckId!
                            : '',
                        options: {
                          '': '无（顶层）',
                          for (final d in _allDecks) d.id: d.name,
                        },
                        onChanged: (v) => setState(
                          () => _parentDeckId = v.isEmpty ? null : v,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              _AppearanceHeader('学习安排', Icons.calendar_today_outlined),
              _AppearanceCard(
                child: Column(
                  children: [
                    if (_presets.isNotEmpty) ...[
                      _AppearanceMenu<String>(
                        title: '选项预设',
                        value:
                            _presetId != null &&
                                _presets.any((p) => p.id == _presetId)
                            ? _presetId!
                            : '',
                        options: {
                          '': '自定义',
                          for (final p in _presets) p.id: p.name,
                        },
                        onChanged: (v) =>
                            _applyPresetSelection(v.isEmpty ? null : v),
                      ),
                      _settingsDivider,
                    ],
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          AppFormField(
                            TextField(
                              controller: _limit,
                              keyboardType: TextInputType.number,
                              contextMenuBuilder: glassTextContextMenuBuilder,
                              decoration: InputDecoration(
                                labelText: '每日新学上限',
                                errorText: _limitError,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          AppFormField(
                            TextField(
                              controller: _reviewLimit,
                              keyboardType: TextInputType.number,
                              contextMenuBuilder: glassTextContextMenuBuilder,
                              decoration: InputDecoration(
                                labelText: '每日复习上限',
                                hintText: '留空不限，0 为不安排',
                                errorText: _reviewError,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _AppearanceCard(
                child: _SettingsPageLink(
                  page: _DeckAlgorithmPage(
                    store: widget.store,
                    deckId: widget.deck?.id,
                    params: _params,
                    targetRetention: _targetRetention,
                    maxInterval: _maxInterval,
                  ),
                  radius: BorderRadius.circular(24),
                  builder: (open) => ListenableBuilder(
                    listenable: Listenable.merge([
                      _params,
                      _targetRetention,
                      _maxInterval,
                    ]),
                    builder: (context, _) {
                      final raw = _params.text.trim();
                      final parsedError = raw.isEmpty
                          ? null
                          : _validateFsrsParams(raw);
                      final maxError = _validateMaxInterval(_maxInterval.text);
                      final maxDays = maxError == null
                          ? int.tryParse(_maxInterval.text.trim())
                          : null;
                      final hasMax =
                          maxDays != null && maxDays < Fsrs6.defaultMaxInterval;
                      final hasCustom = raw.isNotEmpty && parsedError == null;
                      final retentionPct = (_targetRetention.value * 100)
                          .round();
                      final colors = Theme.of(context).colorScheme;
                      final anyError = parsedError ?? maxError;
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                        ),
                        leading: const Icon(Icons.psychology_outlined),
                        title: const Text('算法高级设置'),
                        subtitle: Text(
                          anyError != null
                              ? (parsedError != null
                                    ? '自定义参数：$parsedError'
                                    : '最大间隔：$maxError')
                              : 'FSRS-6 · 目标 $retentionPct%${hasMax ? ' · 上限 $maxDays 天' : ''}${hasCustom ? ' · 自定义参数' : ''}',
                          style: anyError == null
                              ? null
                              : TextStyle(color: colors.error),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                        ),
                        onTap: open,
                      );
                    },
                  ),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? '正在保存…' : '保存牌组'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _DeckAlgorithmPage extends StatefulWidget {
  const _DeckAlgorithmPage({
    required this.store,
    required this.params,
    required this.targetRetention,
    required this.maxInterval,
    this.deckId,
  });
  final AppStore store;
  final String? deckId;
  final TextEditingController params;
  final ValueNotifier<double> targetRetention;
  final TextEditingController maxInterval;

  @override
  State<_DeckAlgorithmPage> createState() => _DeckAlgorithmPageState();
}

class _DeckAlgorithmPageState extends State<_DeckAlgorithmPage> {
  bool _busy = false;
  ({FsrsEvaluation current, FsrsEvaluation baseline})? _evaluation;
  FsrsOptimizationResult? _optimization;
  String? _statusMessage;
  int? _sampleCount;

  @override
  void initState() {
    super.initState();
    _loadSampleCount();
  }

  List<double>? _parsedParams() {
    final raw = widget.params.text.trim();
    if (raw.isEmpty) return null;
    final parts = raw
        .split(RegExp(r'[\s,，]+'))
        .where((s) => s.isNotEmpty)
        .toList();
    final parsed = [for (final s in parts) double.tryParse(s) ?? double.nan];
    return Fsrs6.acceptsParams(parsed) ? parsed : null;
  }

  Future<void> _loadSampleCount() async {
    final deckId = widget.deckId;
    if (deckId == null) return;
    try {
      final sequences = await widget.store.deckReviewSequences(deckId);
      var count = 0;
      for (final seq in sequences) {
        for (var i = 1; i < seq.length; i++) {
          if (seq[i].deltaDays > 0) count++;
        }
      }
      if (mounted) setState(() => _sampleCount = count);
    } catch (_) {}
  }

  Future<void> _evaluate() async {
    final deckId = widget.deckId;
    if (deckId == null || _busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final result = await widget.store.evaluateDeckFsrs(
        deckId,
        params: _parsedParams(),
      );
      if (!mounted) return;
      setState(() {
        _evaluation = result;
        _sampleCount = result.current.sampleCount;
        _statusMessage = result.current.sampleCount == 0
            ? '暂无跨学习日的正式复习记录，完成几次隔日复习后再来评估。'
            : null;
      });
    } catch (e, stack) {
      DiagnosticLog.instance.error('FSRS 预测评估', e, stack);
      if (mounted) setState(() => _statusMessage = '评估失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _optimize() async {
    final deckId = widget.deckId;
    if (deckId == null || _busy) return;
    setState(() {
      _busy = true;
      _statusMessage = '正在后台离线拟合个人参数…';
    });
    try {
      final result = await widget.store.optimizeDeckFsrs(
        deckId,
        initialParams: _parsedParams(),
      );
      if (!mounted) return;
      setState(() {
        _optimization = result;
        _evaluation = (
          current: result.baseline,
          baseline: result.defaultEvaluation,
        );
        _sampleCount = result.baseline.sampleCount;
        _statusMessage = result.improved
            ? '已找到更贴合你复习记录的参数，点击下方按钮填入并保存牌组即可生效。'
            : '当前参数已较贴合你的记忆规律，无需更换。';
      });
    } catch (e, stack) {
      DiagnosticLog.instance.error('FSRS 离线拟合', e, stack);
      if (mounted) setState(() => _statusMessage = '拟合失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _metricRow(String label, String value, ColorScheme colors) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
        ),
        Text(
          value,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _SettingsDetail(
      title: '算法高级设置',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AppearanceCard(
            child: ListenableBuilder(
              listenable: Listenable.merge([
                widget.targetRetention,
                widget.params,
                widget.maxInterval,
              ]),
              builder: (context, _) {
                final retention = widget.targetRetention.value;
                final pct = (retention * 100).round();
                final activeParams = _parsedParams() ?? kFsrs6DefaultParams;
                final maxError = _DeckSettingsPageState._validateMaxInterval(
                  widget.maxInterval.text,
                );
                final maxDaysVal = maxError == null
                    ? int.tryParse(widget.maxInterval.text.trim())
                    : null;
                final effectiveMax = (maxDaysVal ?? Fsrs6.defaultMaxInterval)
                    .clamp(Fsrs6.minMaxInterval, Fsrs6.defaultMaxInterval);
                final model = Fsrs6(activeParams, retention, effectiveMax);
                final scale = model.intervalScaleFor(retention);
                const sampleStability = 30.0;
                final sampleDays = model.nextInterval(sampleStability);
                final baseDays = Fsrs6(
                  activeParams,
                  Fsrs6.targetRetention,
                ).nextInterval(sampleStability);
                const presets = [
                  (0.80, '80% 轻松'),
                  (0.85, '85% 默认'),
                  (0.90, '90% 强化'),
                  (0.92, '92% 考前'),
                ];
                const maxPresets = [
                  ('', '不限制'),
                  ('90', '90 天'),
                  ('180', '180 天'),
                  ('365', '365 天'),
                ];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                      ),
                      title: const Text('当前算法'),
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: ShapeDecoration(
                          color: colors.primaryContainer,
                          shape: RoundedSuperellipseBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          'FSRS-6',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: colors.onPrimaryContainer,
                          ),
                        ),
                      ),
                    ),
                    _settingsDivider,
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  '目标记忆保留率',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: ShapeDecoration(
                                  color: colors.secondaryContainer,
                                  shape: RoundedSuperellipseBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                child: Text(
                                  '$pct% · 间隔 ×${scale.toStringAsFixed(2)}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: colors.onSecondaryContainer,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          AppSlider(
                            value: retention.clamp(
                              Fsrs6.minTargetRetention,
                              Fsrs6.maxTargetRetention,
                            ),
                            min: Fsrs6.minTargetRetention,
                            max: Fsrs6.maxTargetRetention,
                            divisions: 27,
                            label: '$pct%',
                            onChanged: (v) {
                              widget.targetRetention.value = double.parse(
                                v.toStringAsFixed(2),
                              );
                            },
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final (value, label) in presets)
                                _GlassChoice(
                                  compact: true,
                                  label: label,
                                  selected: (retention - value).abs() < 0.005,
                                  onPressed: () {
                                    widget.targetRetention.value = value;
                                  },
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '同等记忆稳定性（示例 S = 30 天）下，下次复习间隔约 $sampleDays 天'
                            '（默认 85% 约 $baseDays 天，倍数 ×${scale.toStringAsFixed(2)}）。'
                            '提高保留率会加密复习频率，适合考前冲刺；降低则拉长间隔，适合长期泛读。',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.6,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _settingsDivider,
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            '最大复习间隔上限',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final (value, label) in maxPresets)
                                _GlassChoice(
                                  compact: true,
                                  label: label,
                                  selected:
                                      widget.maxInterval.text.trim() == value,
                                  onPressed: () {
                                    widget.maxInterval.text = value;
                                  },
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          AppFormField(
                            TextField(
                              controller: widget.maxInterval,
                              keyboardType: TextInputType.number,
                              contextMenuBuilder: glassTextContextMenuBuilder,
                              decoration: InputDecoration(
                                labelText: '自定义最大间隔（天）',
                                hintText: '留空不限（默认 36500 天）',
                                errorText: maxError,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '限制单张卡片最长复习间隔，适合备考周期内防止重点卡片排到考试之后。',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.5,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _settingsDivider,
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AppFormField(
                            TextField(
                              controller: widget.params,
                              minLines: 2,
                              maxLines: 4,
                              contextMenuBuilder: glassTextContextMenuBuilder,
                              decoration: const InputDecoration(
                                labelText: '自定义参数（21 个）',
                                hintText: '留空使用默认参数，英文逗号分隔',
                              ),
                            ),
                          ),
                          if (widget.params.text.trim().isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: _busy
                                    ? null
                                    : () => widget.params.clear(),
                                icon: const Icon(
                                  Icons.restore_rounded,
                                  size: 18,
                                ),
                                label: const Text('恢复默认参数'),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          if (widget.deckId != null) ...[
            const _AppearanceHeader('离线预测校准与参数拟合', Icons.auto_graph_rounded),
            _AppearanceCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _sampleCount == null
                          ? '正在统计本牌组有效跨日复习记录…'
                          : '有效跨日复习样本：$_sampleCount / $kFsrsOptimizerMinSamples 条'
                                '${_sampleCount! >= kFsrsOptimizerMinSamples ? '（已满足离线拟合条件）' : '（达 $kFsrsOptimizerMinSamples 条后解锁一键拟合）'}',
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        color: colors.onSurface,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '纯离线在本地后台线程计算：使用正式复习与 Anki 导入历史评估预测误差（LogLoss 与分箱校准 RMSE），并可拟合专属 21 参数。',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.6,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _GlassChoice(
                          label: '评估预测准确度',
                          icon: Icons.analytics_outlined,
                          onPressed: _busy ? null : _evaluate,
                        ),
                        _GlassChoice(
                          label: '离线拟合个人参数',
                          icon: Icons.tune_rounded,
                          onPressed:
                              _busy ||
                                  (_sampleCount ?? 0) < kFsrsOptimizerMinSamples
                              ? null
                              : _optimize,
                        ),
                      ],
                    ),
                    if (_busy) ...[
                      const SizedBox(height: 12),
                      const AppProgress(LinearProgressIndicator()),
                    ],
                    if (_statusMessage != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _statusMessage!,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (_evaluation != null &&
                        _evaluation!.current.sampleCount > 0) ...[
                      const SizedBox(height: 12),
                      const Divider(height: 1),
                      const SizedBox(height: 10),
                      _metricRow(
                        '当前参数 LogLoss（越低越准）',
                        _evaluation!.current.logLoss.toStringAsFixed(4),
                        colors,
                      ),
                      _metricRow(
                        '当前参数校准 RMSE',
                        '${(_evaluation!.current.rmseBins * 100).toStringAsFixed(2)}%',
                        colors,
                      ),
                      _metricRow(
                        '平均预测保留率 / 实际回忆率',
                        '${(_evaluation!.current.avgPredicted * 100).toStringAsFixed(1)}% / ${(_evaluation!.current.avgActual * 100).toStringAsFixed(1)}%',
                        colors,
                      ),
                      _metricRow(
                        '默认参数 LogLoss / RMSE',
                        '${_evaluation!.baseline.logLoss.toStringAsFixed(4)} / ${(_evaluation!.baseline.rmseBins * 100).toStringAsFixed(2)}%',
                        colors,
                      ),
                    ],
                    if (_optimization != null &&
                        _optimization!.optimized.sampleCount > 0) ...[
                      const SizedBox(height: 10),
                      const Divider(height: 1),
                      const SizedBox(height: 10),
                      _metricRow(
                        '拟合后 LogLoss / RMSE',
                        '${_optimization!.optimized.logLoss.toStringAsFixed(4)} / ${(_optimization!.optimized.rmseBins * 100).toStringAsFixed(2)}%',
                        colors,
                      ),
                      if (_optimization!.improved) ...[
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _busy
                              ? null
                              : () {
                                  widget.params.text = _optimization!.params
                                      .join(', ');
                                  _toast(context, '已填入拟合参数，返回并保存牌组后将自动重算记忆状态');
                                },
                          icon: const Icon(Icons.check_rounded),
                          label: const Text('填入拟合参数'),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
