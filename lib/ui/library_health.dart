part of 'app.dart';

class _LibraryHealthPage extends StatefulWidget {
  const _LibraryHealthPage({
    required this.store,
    required this.summary,
    required this.onRepaired,
  });

  final AppStore store;
  final _LibraryHealthSummary summary;
  final VoidCallback onRepaired;

  @override
  State<_LibraryHealthPage> createState() => _LibraryHealthPageState();
}

class _LibraryHealthPageState extends State<_LibraryHealthPage> {
  LibraryHealthReport? _report;
  bool _working = false;
  bool _repairing = false;
  String? _message;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_scan());
  }

  Future<void> _scan({Future<String> Function()? repair}) async {
    if (_working) return;
    final store = widget.store;
    final summary = widget.summary;
    final scan = summary.startScan();
    setState(() {
      _working = true;
      _repairing = repair != null;
      _message = null;
      _error = null;
    });
    String? message;
    try {
      if (repair != null) {
        message = await repair();
        if (!mounted) return;
        widget.onRepaired();
      }
      final revision = store.revision;
      final report = await scanLibraryHealth(store);
      if (!mounted ||
          !summary.isLatest(scan) ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (store.revision != revision) {
        setState(() {
          _report = null;
          _message = message;
          _error = '扫描期间资料库已变更，请重新扫描。';
        });
        return;
      }
      summary.value = report.totalIssues;
      setState(() {
        _report = report;
        _message = message;
      });
    } catch (error, stack) {
      DiagnosticLog.instance.error('资料库健康体检', error, stack);
      if (!mounted) return;
      setState(() {
        if (message != null) _report = null;
        _message = message;
        _error = message != null || repair == null
            ? '扫描失败，请重新扫描。'
            : '处理失败，请重试。';
      });
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _repairing = false;
        });
      }
    }
  }

  Future<void> _openCard(String cardId) async {
    if (_working) return;
    setState(() => _working = true);
    var refresh = true;
    try {
      final card = await widget.store.card(cardId);
      final deck = card == null ? null : await widget.store.deck(card.deckId);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (card != null && deck != null) {
        await _push(
          context,
          _EditorPage(store: widget.store, deck: deck, card: card),
        );
      } else {
        _toast(context, '卡片或所属牌组已不存在');
      }
    } catch (error, stack) {
      refresh = false;
      DiagnosticLog.instance.error('打开体检问题卡片', error, stack);
      if (mounted) setState(() => _error = '读取卡片失败，请重试。');
    } finally {
      if (mounted) setState(() => _working = false);
    }
    if (mounted && refresh && ModalRoute.of(context)?.isCurrent == true) {
      await _scan();
    }
  }

  Future<void> _deleteEmpty(LibraryHealthReport report) async {
    final ids = [for (final card in report.emptyCards) card.cardId];
    final confirmed = await _confirm(
      context,
      '清理全部空卡？',
      '将删除 ${ids.length} 张空白卡片及其学习记录。此操作无法撤销。',
      confirmLabel: '确认删除',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _scan(
      repair: () async {
        final removed = await deleteEmptyCards(widget.store, ids);
        return '已删除 $removed 张空白卡片';
      },
    );
  }

  Widget _button(
    String label,
    VoidCallback onPressed, {
    bool destructive = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    return FilledButton.tonal(
      onPressed: _working ? null : onPressed,
      style: FilledButton.styleFrom(
        shape: const StadiumBorder(),
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        backgroundColor: destructive
            ? colors.errorContainer
            : colors.primaryContainer,
        foregroundColor: destructive
            ? colors.onErrorContainer
            : colors.onPrimaryContainer,
      ),
      child: Text(label, textAlign: TextAlign.center),
    );
  }

  Widget _overview(BuildContext context, LibraryHealthReport? report) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final healthy = report?.isHealthy == true;
    final status = report == null
        ? (_working ? '正在扫描资料库' : '尚无体检结果')
        : healthy
        ? '全部健康'
        : '发现 ${report.totalIssues} 项隐患';
    final (icon, fill, ink) = switch (report?.isHealthy) {
      true => (
        Icons.check_rounded,
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      false => (
        Icons.priority_high_rounded,
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      null => (
        Icons.health_and_safety_outlined,
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
      ),
    };
    return _AppearanceCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: fill,
                    shape: BoxShape.circle,
                  ),
                  child: SizedBox.square(
                    dimension: 40,
                    child: Icon(icon, size: 22, color: ink),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(status, style: theme.textTheme.titleMedium),
                      if (report != null)
                        Text(
                          '已扫描 ${report.scannedCardCount} 张卡片',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (_message != null) ...[
              const SizedBox(height: 10),
              Semantics(liveRegion: true, child: Text(_message!)),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(_error!, style: TextStyle(color: scheme.error)),
              ),
            ],
            const SizedBox(height: 12),
            if (_working && !reduceMotion) ...[
              const AppProgress(LinearProgressIndicator()),
              const SizedBox(height: 8),
            ],
            if (_working && reduceMotion && (report != null || _repairing)) ...[
              Semantics(
                liveRegion: true,
                child: Text(_repairing ? '正在修复资料库…' : '正在读取资料库…'),
              ),
              const SizedBox(height: 8),
            ],
            _button('重新扫描', _scan),
          ],
        ),
      ),
    );
  }

  Widget _section<T extends LibraryHealthCard>(
    String label,
    IconData icon,
    List<T> cards, {
    String Function(T)? detail,
    Widget? action,
  }) {
    if (cards.isEmpty) return const SliverToBoxAdapter();
    const corner = Radius.circular(24);
    final rowOffset = action == null ? 0 : 1;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: _AppearanceHeader('$label（${cards.length}）', icon),
        ),
        // 用与设置卡片一致的底色包住整个懒加载分组。
        DecoratedSliver(
          decoration: ShapeDecoration(
            color: _settingsCard(Theme.of(context).colorScheme),
            shape: const RoundedSuperellipseBorder(
              borderRadius: BorderRadius.all(corner),
            ),
          ),
          sliver: SliverList.builder(
            itemCount: cards.length + rowOffset,
            itemBuilder: (context, index) {
              if (action != null && index == 0) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: action,
                );
              }
              final cardIndex = index - rowOffset;
              final card = cards[cardIndex];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (index > 0) _settingsDivider,
                  Material(
                    color: Colors.transparent,
                    surfaceTintColor: Colors.transparent,
                    shape: RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.vertical(
                        top: index == 0 ? corner : Radius.zero,
                        bottom: cardIndex == cards.length - 1
                            ? corner
                            : Radius.zero,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                      ),
                      title: Text(
                        detail == null ? card.deckName : card.preview,
                      ),
                      subtitle: Text(
                        detail == null
                            ? card.preview
                            : '${card.deckName}\n${detail(card)}',
                      ),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                      ),
                      onTap: _working ? null : () => _openCard(card.cardId),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  List<Widget> _issues(LibraryHealthReport report) => [
    _section(
      '语法错误卡',
      Icons.code_rounded,
      report.syntaxIssues,
      detail: (card) => card.issues.join('\n'),
    ),
    _section(
      '缺失媒体断链卡',
      Icons.image_not_supported_outlined,
      report.missingMediaCards,
      detail: (card) =>
          '缺失 ${card.mediaIds.length} 个媒体 ID\n${card.mediaIds.join('、')}',
    ),
    _section(
      '悬空引用卡',
      Icons.link_off_rounded,
      report.brokenReferenceCards,
      detail: (card) =>
          '悬空 ID：${card.targetIds.map((id) => id.isEmpty ? '未填写 ID' : id).join('、')}',
      action: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('将失效引用替换为原来的显示文本。会影响卡片语法的断链需手动修复。'),
          const SizedBox(height: 8),
          _button('一键清理悬空引用（保留文本）', () {
            _scan(
              repair: () async {
                final fixed = await fixBrokenReferences(widget.store, report);
                return '已修复 $fixed 张卡片的悬空引用';
              },
            );
          }),
        ],
      ),
    ),
    _section(
      '空白无效卡',
      Icons.note_alt_outlined,
      report.emptyCards,
      action: _button('清理全部空卡', () => _deleteEmpty(report), destructive: true),
    ),
    if (report.orphanMediaCount > 0)
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _AppearanceHeader('孤立媒体空间', Icons.storage_outlined),
            _AppearanceCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '${report.orphanMediaCount} 个孤立媒体文件，占用 ${_formatBytes(report.orphanMediaBytes)}',
                    ),
                    const SizedBox(height: 8),
                    _button('一键回收空间', () {
                      _scan(
                        repair: () async {
                          final removed = await cleanOrphanMedia(widget.store);
                          return '已回收 $removed 个孤立媒体文件';
                        },
                      );
                    }),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return PopScope(
      canPop: !_repairing,
      child: _SettingsScaffold(
        title: '资料库健康体检',
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: _settingsContentPadding(context),
                  sliver: SliverMainAxisGroup(
                    slivers: [
                      SliverToBoxAdapter(child: _overview(context, report)),
                      if (report?.isHealthy == true)
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.only(top: 12),
                            child: _AppearanceCard(
                              child: ListTile(
                                leading: Icon(
                                  Icons.check_circle_outline_rounded,
                                ),
                                title: Text('资料库很健康'),
                              ),
                            ),
                          ),
                        ),
                      if (report != null && !report.isHealthy)
                        ..._issues(report),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
