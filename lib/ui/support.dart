part of 'app.dart';

const _ankiMigrationPage = _InformationPage(
  title: '从 Anki 搬家',
  sections: [
    (
      '带上卡片，重新排期',
      '题答、标签、图片和音频可以通过牌组包带进 Mecard。有可用复习记录的卡片，能用这些记录近似重建记忆状态。迁移后先放进资料库，再决定哪些卡片加入每日学习。所有导入卡片的到期日都由目标牌组算法重新计算，原 Anki 排期不会原样沿用。',
    ),
    (
      '在 Anki 中导出',
      '先选一个熟悉的小牌组，并保留 Anki 里的原资料。在桌面端选择“文件 → 导出”，格式选择 Anki 牌组包（.apkg），并包含学习进度和媒体。学习进度里的复习历史用于接续记忆；没有有效记录的已学卡会从新卡开始。没有打进包里的媒体，不能凭文件名还原。也支持 .colpkg；第一次迁移用单个 .apkg 更容易核对结果。',
    ),
    (
      '哪些内容会跟过来',
      '题答支持加粗、斜体、下划线、换行和 MathJax 公式。标签保留，子牌组转为章节，图片和音频导入包内实际包含的文件。Again / Hard / Good / Easy 对应忘记 / 模糊 / 认识 / 熟知。原到期日、间隔、算法参数、暂停和原统计不沿用。同一笔记的多张挖空会合并，合并后从新卡开始。模板脚本、插件和自定义样式不会原样运行。',
    ),
    (
      '导入前先看数字',
      '在“牌组”页新建目标牌组。如果要用特定算法，先在牌组设置里选好。打开该牌组，进入导入，选择 Anki 牌组包。读取后查看卡片数、复习日志、挖空合并、跳过数量，以及多少张接续记忆、多少张从新卡开始。默认开启“根据复习记录接续学习”；关闭后只导入内容，全部从新卡开始。预览尚未扣除重复卡，最终数量以导入结果为准。',
    ),
    (
      '导入后再加入计划',
      '预览题答、公式、图片、音频和挖空，排除不需要的卡片。默认跳过目标牌组里源码相同的卡片。导入后卡片状态为“未加入”，选中后再点“加入计划”。已经到期的卡片可以分散到之后几天。可以先把每日新学上限设低，并用“先复习”消化已有进度，再按实际用时调整。专项练习不改长期排期。Mecard 与 Anki 不同步，原资料可以留着对照。完整进度用 ZIP 备份；.mdeck 只分享内容和媒体。',
    ),
  ],
);

class _AboutPage extends StatelessWidget {
  const _AboutPage({required this.store});
  final AppStore store;

  void _licenses(BuildContext context) => _push(
    context,
    const LicensePage(
      applicationName: 'Mecard',
      applicationVersion: appDisplayVersion,
    ),
  );

  String _updateSourceSummary(String configured) {
    final custom = configured.trim();
    if (custom.isNotEmpty) {
      final uri = Uri.tryParse(custom);
      if (uri != null && uri.host.isNotEmpty) {
        return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
      }
      return custom;
    }
    if (defaultUpdateManifestUrl.trim().isNotEmpty) return '默认更新源';
    return '未配置（离线模式）';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => _SettingsDetail(
        title: '关于',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: Column(
                children: [
                  const _BrandMark(size: 96),
                  const SizedBox(height: 20),
                  const Text(
                    'Mecard',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.5,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _AboutPill(
                        label: 'v$appDisplayVersion',
                        background: colors.primary,
                        foreground: colors.onPrimary,
                      ),
                      _AboutPill(
                        label: 'MIT',
                        background: colors.brightness == Brightness.dark
                            ? colors.surfaceContainerHigh
                            : colors.surfaceContainerLowest,
                        foreground: colors.onSurfaceVariant,
                        onTap: () => _licenses(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '离线优先的开源记忆卡片。\n编写、回忆、复习，让知识慢慢积累。',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.5,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 20),
                  _GlassGroup(
                    pill: true,
                    child: TextButton.icon(
                      style:
                          TextButton.styleFrom(
                            foregroundColor: colors.onSurface,
                            minimumSize: const Size(156, 48),
                            visualDensity: VisualDensity.standard,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 12,
                            ),
                          ).merge(
                            LiquidGlassScope.of(context)
                                ? ElasticPress.buttonStyle
                                : null,
                          ),
                      onPressed: () => showGlassDialog<void>(
                        context: context,
                        builder: (_) => _UpdateDialog(store: store),
                      ),
                      icon: const Icon(Icons.sync_rounded, size: 20),
                      label: const Text(
                        '检查更新',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
              child: Text(
                '更多',
                style: TextStyle(fontSize: 14, color: colors.onSurfaceVariant),
              ),
            ),
            _AppearanceCard(
              child: Column(
                children: [
                  Material(
                    color: Colors.transparent,
                    surfaceTintColor: Colors.transparent,
                    shape: const RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(24),
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      leading: Container(
                        width: 40,
                        height: 40,
                        decoration: ShapeDecoration(
                          color: colors.brightness == Brightness.dark
                              ? colors.surfaceContainerHighest.withValues(
                                  alpha: .72,
                                )
                              : colors.surfaceContainerHigh,
                          shape: RoundedSuperellipseBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: Icon(
                          Icons.cloud_download_outlined,
                          size: 20,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      title: const Text('更新源'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 132),
                            child: Text(
                              _updateSourceSummary(
                                store.preferences.updateManifestUrl,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                fontSize: 13,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.chevron_right_rounded, size: 20),
                        ],
                      ),
                      onTap: () => _editUpdateSource(context, store),
                    ),
                  ),
                  const Divider(height: 1, indent: 72, endIndent: 16),
                  _AboutEntry(
                    icon: Icons.verified_user_outlined,
                    title: '协议与政策',
                    page: const _PoliciesPage(),
                  ),
                  const Divider(height: 1, indent: 72, endIndent: 16),
                  _AboutEntry(
                    icon: Icons.balance_rounded,
                    title: '开源许可',
                    radius: const BorderRadius.vertical(
                      bottom: Radius.circular(24),
                    ),
                    page: const LicensePage(
                      applicationName: 'Mecard',
                      applicationVersion: appDisplayVersion,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AboutPill extends StatelessWidget {
  const _AboutPill({
    required this.label,
    required this.background,
    required this.foreground,
    this.onTap,
  });
  final String label;
  final Color background, foreground;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: background,
    shape: const StadiumBorder(),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      customBorder: const StadiumBorder(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: foreground,
          ),
        ),
      ),
    ),
  );
}

class _AboutEntry extends StatelessWidget {
  const _AboutEntry({
    required this.icon,
    required this.title,
    required this.page,
    this.radius = BorderRadius.zero,
  });
  final IconData icon;
  final String title;
  final Widget page;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) {
    return _SettingsPageLink(
      page: page,
      radius: radius,
      builder: (onTap) => _tile(context, onTap),
    );
  }

  Widget _tile(BuildContext context, VoidCallback? onTap) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Container(
        width: 40,
        height: 40,
        decoration: ShapeDecoration(
          color: colors.brightness == Brightness.dark
              ? colors.surfaceContainerHighest.withValues(alpha: .72)
              : colors.surfaceContainerHigh,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        child: Icon(icon, size: 20, color: colors.onSurfaceVariant),
      ),
      title: Text(title),
      trailing: const Icon(Icons.chevron_right_rounded, size: 20),
      onTap: onTap,
    );
  }
}

Widget _supportPageTile(
  IconData icon,
  String title,
  Widget page, {
  String? subtitle,
  BorderRadius radius = BorderRadius.zero,
}) => _SettingsPageLink(
  page: page,
  radius: radius,
  builder: (onTap) => _supportTile(icon, title, onTap, subtitle: subtitle),
);

Widget _supportTile(
  IconData icon,
  String title,
  VoidCallback? onTap, {
  String? subtitle,
}) => ListTile(
  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
  leading: Icon(icon, size: 22),
  title: Text(title),
  subtitle: subtitle == null ? null : Text(subtitle),
  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
  onTap: onTap,
);

Future<bool> _editUpdateSource(BuildContext context, AppStore store) async {
  final saved = await showGlassDialog<bool>(
    context: context,
    builder: (_) => _UpdateSourceDialog(store: store),
  );
  return saved ?? false;
}

class _UpdateSourceDialog extends StatefulWidget {
  const _UpdateSourceDialog({required this.store});
  final AppStore store;

  @override
  State<_UpdateSourceDialog> createState() => _UpdateSourceDialogState();
}

class _UpdateSourceDialogState extends State<_UpdateSourceDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.store.preferences.updateManifestUrl,
  );
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final raw = _controller.text.trim();
    if (raw.isNotEmpty) {
      try {
        normalizeUpdateManifestUri(raw);
      } on FormatException catch (e) {
        setState(() => _error = e.message);
        return;
      }
    }
    setState(() => _saving = true);
    try {
      widget.store.updatePreferences((p) => p.updateManifestUrl = raw);
      await widget.store.savePreferences();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final glass = LiquidGlassScope.of(context);
    return GlassAlertDialog(
      title: const Text('更新源'),
      content: SizedBox(
        width: 288,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '填写自有服务器、VPS 或 NAS 的静态目录地址（自动读取 latest.json），留空则保持离线不联网。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              AppFormField(
                inlineLabel: true,
                TextField(
                  controller: _controller,
                  autofocus: true,
                  enabled: !_saving,
                  keyboardType: TextInputType.url,
                  contextMenuBuilder: glassTextContextMenuBuilder,
                  decoration: InputDecoration(
                    hintText: 'https://example.com/mecard',
                    errorText: _error,
                  ),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  onSubmitted: (_) => _save(),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        Row(
          children: [
            Expanded(
              child: FilledButton.tonal(
                onPressed: _saving ? null : () => Navigator.pop(context, false),
                style: FilledButton.styleFrom(
                  shape: const StadiumBorder(),
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  backgroundColor: glass ? glassFillOf(colors) : null,
                  foregroundColor: colors.onSurface,
                ).merge(glass ? ElasticPress.buttonStyle : null),
                child: const Text(
                  '取消',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                onPressed: _saving ? null : _save,
                style: FilledButton.styleFrom(
                  shape: const StadiumBorder(),
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ).merge(glass ? ElasticPress.buttonStyle : null),
                child: const Text(
                  '保存',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

enum _UpdatePhase {
  unconfigured,
  checking,
  upToDate,
  available,
  downloading,
  needsPermission,
  readyToInstall,
  error,
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.store});
  final AppStore store;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  _UpdatePhase _phase = _UpdatePhase.unconfigured;
  UpdateCheckResult? _result;
  String? _downloadedPath;
  String? _error;
  int _received = 0;
  int? _total;
  bool _cancelled = false;
  int _generation = 0;

  AppUpdateService get _service => AppUpdateService.instance;

  String get _effectiveUrl =>
      AppUpdateService.effectiveUrl(widget.store.preferences.updateManifestUrl);

  @override
  void initState() {
    super.initState();
    if (_effectiveUrl.isNotEmpty) {
      _check();
    }
  }

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  String _cleanError(Object error) {
    final text = error.toString().trim();
    for (final prefix in const [
      'Exception: ',
      'FormatException: ',
      'HttpException: ',
      'UnsupportedError: ',
    ]) {
      if (text.startsWith(prefix)) {
        return text.substring(prefix.length).trim();
      }
    }
    return text.isEmpty ? '发生未知错误' : text;
  }

  String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '$bytes B';
  }

  Future<void> _check() async {
    final url = _effectiveUrl;
    if (url.isEmpty) {
      setState(() {
        _phase = _UpdatePhase.unconfigured;
        _error = null;
      });
      return;
    }
    final gen = ++_generation;
    setState(() {
      _phase = _UpdatePhase.checking;
      _error = null;
      _downloadedPath = null;
    });
    try {
      final result = await _service.check(url);
      if (!mounted || gen != _generation) return;
      setState(() {
        _result = result;
        _phase = result.hasUpdate
            ? _UpdatePhase.available
            : _UpdatePhase.upToDate;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _error = _cleanError(e);
      });
    }
  }

  Future<void> _downloadAndInstall() async {
    final result = _result;
    final artifact = result?.artifact;
    if (result == null || artifact == null) return;
    if (!_service.inAppInstallSupported) {
      final uri = artifact.url;
      await launchUrl(uri, mode: LaunchMode.externalApplication);
      return;
    }
    final gen = ++_generation;
    _cancelled = false;
    setState(() {
      _phase = _UpdatePhase.downloading;
      _received = 0;
      _total = artifact.size;
      _error = null;
    });
    try {
      final path = await _service.download(
        manifest: result.manifest,
        artifact: artifact,
        isCancelled: () => _cancelled || !mounted || gen != _generation,
        onProgress: (received, total) {
          if (!mounted || gen != _generation || _cancelled) return;
          setState(() {
            _received = received;
            _total = total ?? artifact.size;
          });
        },
      );
      if (!mounted || gen != _generation || _cancelled) return;
      _downloadedPath = path;
      await _triggerInstall();
    } catch (e) {
      if (!mounted || gen != _generation) return;
      if (_cancelled) {
        setState(() => _phase = _UpdatePhase.available);
        return;
      }
      setState(() {
        _phase = _UpdatePhase.error;
        _error = _cleanError(e);
      });
    }
  }

  Future<void> _triggerInstall() async {
    final path = _downloadedPath;
    if (path == null) return;
    try {
      final allowed = await _service.canInstallPackages();
      if (!mounted) return;
      if (!allowed) {
        setState(() => _phase = _UpdatePhase.needsPermission);
        return;
      }
      setState(() => _phase = _UpdatePhase.readyToInstall);
      await _service.installApk(path);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _error = _cleanError(e);
      });
    }
  }

  Future<void> _configureSource() async {
    final saved = await _editUpdateSource(context, widget.store);
    if (!mounted || !saved) return;
    if (_effectiveUrl.isNotEmpty) {
      await _check();
    } else {
      setState(() => _phase = _UpdatePhase.unconfigured);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final glass = LiquidGlassScope.of(context);
    final tonalStyle = FilledButton.styleFrom(
      shape: const StadiumBorder(),
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      backgroundColor: glass ? glassFillOf(colors) : null,
      foregroundColor: colors.onSurface,
    ).merge(glass ? ElasticPress.buttonStyle : null);
    final primaryStyle = FilledButton.styleFrom(
      shape: const StadiumBorder(),
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 12),
    ).merge(glass ? ElasticPress.buttonStyle : null);
    Text buttonLabel(String label) => Text(
      label,
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final result = _result;
    final manifest = result?.manifest;
    final artifact = result?.artifact;

    final Widget content = switch (_phase) {
      _UpdatePhase.unconfigured => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('当前版本 v$appDisplayVersion', style: const TextStyle(height: 1.6)),
          const SizedBox(height: 8),
          Text(
            '尚未配置更新源，离线模式下不发起网络请求。填写自有服务器、VPS 或 NAS 的静态目录地址后即可应用内检查并下载更新。',
            style: TextStyle(
              fontSize: 12,
              height: 1.6,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
      _UpdatePhase.checking => Row(
        children: [
          const SizedBox(
            width: 20,
            height: 20,
            child: AppProgress(CircularProgressIndicator(strokeWidth: 2.2)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '正在检查更新…',
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
          ),
        ],
      ),
      _UpdatePhase.upToDate => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '当前已是最新版本 v$appDisplayVersion',
            style: const TextStyle(height: 1.6),
          ),
        ],
      ),
      _UpdatePhase.available => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '发现新版本 v${manifest!.displayVersion}'
            '${manifest.build > 0 ? ' (${manifest.version}+${manifest.build})' : ''}',
            style: const TextStyle(fontWeight: FontWeight.w600, height: 1.5),
          ),
          const SizedBox(height: 6),
          Text(
            artifact != null
                ? '安装包：${artifact.abi}'
                      '${artifact.size != null ? ' · ${_formatBytes(artifact.size!)}' : ''}'
                : '更新清单中未找到匹配当前设备的安装包。',
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: colors.onSurfaceVariant,
            ),
          ),
          if (manifest.notes.isNotEmpty) ...[
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: SingleChildScrollView(
                child: Text(
                  manifest.notes,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.6,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
      _UpdatePhase.downloading => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '正在下载 v${manifest?.displayVersion ?? ''}',
            style: const TextStyle(fontWeight: FontWeight.w600, height: 1.5),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: AppProgress(
              LinearProgressIndicator(
                minHeight: 6,
                backgroundColor: colors.surfaceContainerHighest,
                value: _total != null && _total! > 0
                    ? (_received / _total!).clamp(0.0, 1.0)
                    : null,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _total != null && _total! > 0
                ? '${_formatBytes(_received)} / ${_formatBytes(_total!)} · ${((_received / _total!).clamp(0.0, 1.0) * 100).round()}%'
                : '已下载 ${_formatBytes(_received)}',
            style: TextStyle(
              fontSize: 12,
              color: colors.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
      _UpdatePhase.needsPermission => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '安装包已下载并校验通过',
            style: TextStyle(fontWeight: FontWeight.w600, height: 1.5),
          ),
          const SizedBox(height: 8),
          Text(
            'Android 需要允许本应用“安装未知应用”，前往系统设置开启后返回即可继续安装。',
            style: TextStyle(
              fontSize: 12,
              height: 1.6,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
      _UpdatePhase.readyToInstall => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '安装包已准备就绪',
            style: TextStyle(fontWeight: FontWeight.w600, height: 1.5),
          ),
          const SizedBox(height: 8),
          Text(
            '若系统安装界面未自动弹出，可点击下方按钮重新拉起安装。',
            style: TextStyle(
              fontSize: 12,
              height: 1.6,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
      _UpdatePhase.error => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _error ?? '更新检查失败',
            style: TextStyle(height: 1.6, color: colors.error),
          ),
        ],
      ),
    };

    final List<Widget> buttons = switch (_phase) {
      _UpdatePhase.unconfigured => [
        Expanded(
          child: FilledButton.tonal(
            onPressed: _configureSource,
            style: tonalStyle,
            child: buttonLabel('配置更新源'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton(
            onPressed: () => Navigator.pop(context),
            style: primaryStyle,
            child: buttonLabel('确定'),
          ),
        ),
      ],
      _UpdatePhase.checking => [
        Expanded(
          child: FilledButton.tonal(
            onPressed: () => Navigator.pop(context),
            style: tonalStyle,
            child: buttonLabel('取消'),
          ),
        ),
      ],
      _UpdatePhase.upToDate => [
        Expanded(
          child: FilledButton.tonal(
            onPressed: _check,
            style: tonalStyle,
            child: buttonLabel('重新检查'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton(
            onPressed: () => Navigator.pop(context),
            style: primaryStyle,
            child: buttonLabel('确定'),
          ),
        ),
      ],
      _UpdatePhase.available => [
        Expanded(
          child: FilledButton.tonal(
            onPressed: () => Navigator.pop(context),
            style: tonalStyle,
            child: buttonLabel('稍后再说'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton(
            onPressed: artifact != null ? _downloadAndInstall : null,
            style: primaryStyle,
            child: buttonLabel(
              _service.inAppInstallSupported ? '下载并安装' : '打开下载',
            ),
          ),
        ),
      ],
      _UpdatePhase.downloading => [
        Expanded(
          child: FilledButton.tonal(
            onPressed: () {
              _cancelled = true;
              setState(() => _phase = _UpdatePhase.available);
            },
            style: tonalStyle,
            child: buttonLabel('取消下载'),
          ),
        ),
      ],
      _UpdatePhase.needsPermission => [
        Expanded(
          child: FilledButton.tonal(
            onPressed: _service.openInstallPermissionSettings,
            style: tonalStyle,
            child: buttonLabel('前往授权'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton(
            onPressed: _triggerInstall,
            style: primaryStyle,
            child: buttonLabel('立即安装'),
          ),
        ),
      ],
      _UpdatePhase.readyToInstall => [
        Expanded(
          child: FilledButton.tonal(
            onPressed: () => Navigator.pop(context),
            style: tonalStyle,
            child: buttonLabel('关闭'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton(
            onPressed: _triggerInstall,
            style: primaryStyle,
            child: buttonLabel('安装更新'),
          ),
        ),
      ],
      _UpdatePhase.error => [
        Expanded(
          child: FilledButton.tonal(
            onPressed: () => Navigator.pop(context),
            style: tonalStyle,
            child: buttonLabel('关闭'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton(
            onPressed: _check,
            style: primaryStyle,
            child: buttonLabel('重试'),
          ),
        ),
      ],
    };

    return PopScope(
      canPop: _phase != _UpdatePhase.downloading,
      child: GlassAlertDialog(
        title: const Text('检查更新'),
        content: SizedBox(
          width: 288,
          child: AnimatedSize(
            duration: _duration(context, 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(child: content),
          ),
        ),
        actions: [Row(children: buttons)],
      ),
    );
  }
}

class _PoliciesPage extends StatelessWidget {
  const _PoliciesPage();
  @override
  Widget build(BuildContext context) => _SettingsDetail(
    title: '协议与政策',
    child: Column(
      children: [
        _AppearanceCard(
          child: Column(
            children: [
              _supportPageTile(
                Icons.privacy_tip_outlined,
                '隐私与数据说明',
                const _InformationPage(
                  title: '隐私与数据说明',
                  sections: [
                    (
                      '本地保存',
                      '卡片、图片、音频、学习记录和偏好设置保存在当前设备或浏览器的本地存储中，无需注册账号。当前版本没有内置广告、统计上报或第三方追踪 SDK。',
                    ),
                    (
                      '你主动使用的联网功能',
                      '应用默认离线运行。仅在你主动触发以下功能时才会访问对应地址：\n• 卡片中你自己添加的外部链接或远程图片；\n• WebDAV：仅在你主动配置并触发连接、备份、恢复，或自行开启增量同步开关时访问你填写的服务器；支持可选端到端加密（E2EE），连接密码与加密口令经系统密钥库加密保存于本机，不随备份导出；\n• 自托管更新源：默认留空且不联网，仅在你自行填写更新源并主动点击“检查更新”或下载安装包时访问你填写的地址。',
                    ),
                    (
                      '系统权限与最小化原则',
                      '所有系统权限均在对应功能触发时按需申请，拒绝不影响其余功能使用：\n• 麦克风权限（录音）：仅在你主动使用编辑页“录音制卡”时申请，录音文件仅保存在本机媒体库，不上传云端；\n• 通知权限：仅在你主动开启本地学习提醒时申请，用于在本地按计划发送每日提醒；\n• 安装应用权限：仅在你主动下载自托管更新包准备安装时按系统引导授权；\n• 语音合成（TTS）：朗读卡片调用本机或浏览器提供的语音服务，是否离线取决于你所选的系统音色。',
                    ),
                    (
                      '备份与反馈',
                      '导出的备份包含卡片、媒体和学习记录，请自行保管。反馈报告包含版本、平台及你填写的问题。日志仅在你开启捕捉后记录操作摘要和异常，自动脱敏凭据信息且不会自动上传；复制或导出后由你决定如何分享。',
                    ),
                    (
                      '删除数据',
                      '可在“设置 → 资料与备份”清除缓存或重置数据。缓存清理保留资料；重置会永久删除本机卡片、媒体、学习记录、草稿、同步凭据及设置，无法撤销，请先导出完整备份。',
                    ),
                  ],
                ),
                radius: const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              _settingsDivider,
              _supportPageTile(
                Icons.description_outlined,
                '使用说明与条款',
                const _InformationPage(
                  title: '使用说明与条款',
                  sections: [
                    (
                      '应用用途',
                      'Mecard 提供个人制卡、学习计划、记忆调度和学习统计。学习效果取决于内容与使用方式，排期仅作为学习辅助。',
                    ),
                    (
                      '资料与版权合规',
                      '应用不内置第三方商业词库或云端付费内容。请确保你导入、编写或分享的卡片文本、图片与音频拥有合法使用权，不侵害他人著作权或商标权。应用使用本地存储，请定期备份；恢复备份会替换当前资料，并保留一份恢复前的数据供导出。',
                    ),
                    (
                      '开源许可与第三方归属',
                      'Mecard 整体按 MIT License 开源，并遵守所有第三方开源组件的版权与许可条款（包括 MIT 许可的 py-fsrs 与 liquid_glass_widgets 等）。完整协议原文与第三方声明均可在“关于 → 开源许可”中查看。',
                    ),
                  ],
                ),
                radius: const BorderRadius.vertical(
                  bottom: Radius.circular(24),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _InformationPage extends StatelessWidget {
  const _InformationPage({
    required this.title,
    required this.sections,
    this.copyText,
    this.copyLabel,
  });
  final String title;
  final List<(String, String)> sections;
  final String? copyText;
  final String? copyLabel;
  @override
  Widget build(BuildContext context) => _SettingsDetail(
    title: title,
    actions: copyText == null
        ? null
        : [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 12),
              child: _GlassToolbar(
                children: [
                  IconButton(
                    tooltip: '复制全文',
                    icon: const Icon(Icons.copy_rounded),
                    onPressed: () => _action(context, () async {
                      await Clipboard.setData(ClipboardData(text: copyText!));
                      if (context.mounted) {
                        _toast(context, copyLabel ?? '已复制到剪贴板');
                      }
                    }),
                  ),
                ],
              ),
            ),
          ],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final section in sections) ...[
          _AppearanceHeader(section.$1, Icons.notes_rounded),
          _AppearanceCard(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: SelectableText(
                section.$2,
                contextMenuBuilder: glassTextContextMenuBuilder,
                style: const TextStyle(height: 1.8),
              ),
            ),
          ),
        ],
      ],
    ),
  );
}

const _settingsHelpTopics = [
  (
    icon: Icons.auto_stories_outlined,
    title: '学习偏好说明',
    sections: [
      (
        '记忆算法与参数',
        '应用统一使用 FSRS-6，默认目标保留率为 85%。可以在牌组的“算法高级设置”中自定义 21 个模型参数、目标保留率（70%–97%）和最大复习间隔，也可直接使用统计页的“FSRS 复习负载模拟器”对比不同保留率的长期学习成本（CMRR）并一键应用。已有学习记录和复习日期会保留，预测曲线在下次正式复习后更新。',
      ),
      (
        '牌组选项预设模板',
        '在“学习偏好 → 牌组选项预设”中，可以把常用的每日新学上限、复习上限、目标保留率与最大间隔存成模板。在多副牌组的“牌组设置 → 选项预设”绑定同一模板后，修改预设会自动同步到所有绑定牌组。',
      ),
      (
        '学习计划与统计口径',
        '统计当前加入学习计划的卡片。平均每天新学和复习卡片数，分别按所选的近 7、30 或 90 个学习日（按所设日切点）计算，包含今天和未学习的日期。复习次数不含首次学习、巩固重学和专项练习。',
      ),
      (
        '新牌组每日上限',
        '学习偏好里的每日新学、复习上限只作为新建牌组的默认值。已有牌组请在各自设置中修改。复习上限留空表示不限，设为 0 则不安排到期复习；巩固重学不占复习额度。',
      ),
      (
        '学习顺序与巩固重学',
        '可在“新卡穿插方式”里选择先复习、穿插或先新学。首次评分决定长期排期。模糊或忘记会按所设间隔再次出现。巩固重学单独计入进度，不改写长期排期；未完成的巩固会跨学习日保留，直到认识为止。评分后可点“撤销”，或右滑、按 Z 支持连续回退多步。请按真实回忆情况选择“认识、模糊、忘记”；长按“认识”后，把手指移到浮出的“已掌握”上再松开，才会大幅推迟。',
      ),
      (
        '间隔错峰（Fuzz）、兄弟卡搁置与计时上限',
        '• 复习间隔错峰（Fuzz）：对 3 天以上的复习间隔施加确定性微调，避免同一天新学的大量卡片在未来集中到期扎堆。\n• 同源兄弟卡同日自动搁置：由同一原卡生成的反向卡、独立挖空子卡或独立图片遮挡子卡，评完其中一张后，其余同源卡自动顺延到明天，避免互相泄露答案。\n• 单卡计时上限：单张卡片作答超过设定时长后不再继续累计，防止亮屏分心或离开座位拉偏总学习时长和时间预算估算。',
      ),
      (
        '单卡计时器、自动翻面、番茄钟与听背模式',
        '• 显示单卡实时计时器：学习时在顶部显示当前卡片的实时思考用时。\n• 自动揭晓倒计时：经过设定秒数后自动揭晓答案（选择题和匹配题不受影响）。\n• 专注番茄钟与听觉免手背诵：在学习页右上角“…”菜单进入“专注与听背模式”，可开启 25/5 分钟番茄钟或自动朗读题面 → 停顿思考 → 翻面朗读答案的免手听背模式。顶部状态胶囊即使关闭“显示学习进度”也会保留，点击听背胶囊即可随时退出。',
      ),
      (
        '新的一天从几点开始',
        '每日额度、今日任务和学习时间在所选时刻重置。设置为凌晨 4 点时，4 点以前的深夜学习仍算前一天；可根据作息选择 0、2、4 或 6 点。',
      ),
      (
        '专项练习默认值与出题模式',
        '每轮数量（支持自定义 1–500 张）和随机顺序用于新一轮专项练习，可在开始前单独调整。专项练习支持 4 种出题模式：标准原卡、反面考正面、自动从同牌组生成干扰项的四选一，以及自动拼写默写。练习进度独立保存，不改变正式学习的长期排期。',
      ),
      (
        '时间预算与积压分期',
        '预计用时按近 30 天计时作答的均时估算；还没有记录时暂按每次 20 秒计算，不包含之后可能增加的重学。专项练习用时也计入今日预算。达到预算后会在当前卡片评分结束时提醒休息，选择今天继续后，当天不再提醒，下一学习日恢复。\n\n设置恢复目标后，今日任务只排入一批积压，其余按原到期顺序分配到后续几天；可在补回期间暂停新卡，补完或到达目标日期后自动结束。分期安排对所有学习入口生效，最早到期的卡片优先，原有复习日期不会因分批而改写。',
      ),
      (
        '考试覆盖与历史记录',
        '考试计划可选择整副牌组或一个章节。正式评分或专项练习中至少评分一次即算练过，忘记也计入覆盖，因此覆盖度不代表掌握度。“计入建计划前的记录”会把之前已有记录的卡片也算作练过；关闭时从计划创建后开始统计。今日覆盖、剩余天数和过期判断使用学习偏好的日切点。\n\n考前一周至考试当天可选“考前冲刺”，确认张数后，把考试日之后到期、今天尚未正式作答的范围内已学卡提前到今日到期，仍按每日复习上限安排。保留记忆状态和历史，下次正式评分正常更新排期。共享卡片同步变化，移除考试计划不会撤回这次排期。\n\n巩固练习选取最近一次答成“模糊”或“忘记”的卡片，不改变长期调度。旧版专项练习只有总用时，没有逐卡评分记录的部分无法追溯补算。',
      ),
    ],
  ),
  (
    icon: Icons.brush_outlined,
    title: '外观与交互说明',
    sections: [
      (
        '液态玻璃与质感',
        '玻璃设置统一应用于导航、切换栏、按钮、搜索框和菜单。启用玻璃后可调透明度与背景模糊：透明度越高越通透，模糊越高背景越柔和。预览中的导航可按住滑动，左右按钮也可切换；“恢复默认质感”会还原透明度和模糊值。',
      ),
      (
        '界面字号与阅读字号',
        '“界面字号”调整界面文字的整体比例，“卡片阅读字号”调整卡片正文。两项可以分别设置；导入预览使用较紧凑的正文排版。浅色、深色、纯黑与系统减少动态效果设置会应用于相应界面。',
      ),
      (
        '学习偏好中的卡片与交互',
        '触感反馈在学习翻卡评分、开关滑块、菜单选择与关键确认时提供适度轻触震动，关闭后全应用静默。学习进度开关控制顶部进度条与数量；回忆提示开关控制揭晓前的提示文字；单卡实时计时器与自动揭晓倒计时用于节奏辅助。这些开关不影响评分和学习排期。',
      ),
      (
        '选项匹配题、原生 Markdown 与应用内录音',
        '• 选项匹配题：在写卡页点击“更多工具 → 制作匹配题”即可可视化配对题目与答案，学习时点击左右配对并自动校验。\n• 原生 Markdown 与代码高亮：卡片直接支持 Markdown 标题、列表、引用、行内代码、轻量表格以及多语言围栏代码块语法高亮，同时兼容 LaTeX 公式与原卡片语法。\n• 应用内录音：在插入音频时可直接录制语音并随卡片离线保存，适合口语跟读和听写练习。',
      ),
      (
        '自定义牌组快捷筛选栏',
        '牌组详情的快捷筛选栏默认精简保留 4 个常用项（如收藏、难卡、章节、标签/旗标）。点击最右侧调参按钮，可快速切换其他筛选（如多色旗标、反复遗忘）并自定义固定在快捷栏里的项目。',
      ),
    ],
  ),
  (
    icon: Icons.cloud_outlined,
    title: '备份与提醒说明',
    sections: [
      (
        '完整备份与恢复',
        '完整备份包含卡片、媒体文件、学习记录和设置。恢复会替换当前资料，恢复前会保留旧资料，可通过“导出恢复前的资料”取回。请定期备份，并在确认恢复提示后再替换资料。',
      ),
      (
        'WebDAV 增量同步、静默同步与端到端加密',
        '连接自己的 WebDAV 服务器后，除全量 ZIP 快照外，还支持无中心双向增量合并同步：复习日志追加去重、卡片按最新更新时间合并、删除墓碑同步、媒体文件按需增量传输，避免多设备互相覆盖进度。\n\n可在 WebDAV 设置中开启“端到端加密（E2EE）”，所有同步和快照会在本机通过 ChaCha20 + HMAC-SHA256 加密后再上传；也可开启“启动时静默自动同步”与“学完后静默自动同步”。连接密码和加密口令仅保存在本机安全存储，不随备份导出。',
      ),
      (
        '无锁定多格式导出',
        '在牌组右上角“更多 → 导出更多格式”中，支持将牌组导出为多种通用格式：\n• Anki 牌组包（.apkg）：保留媒体、标签与挖空语法，兼容 Anki 桌面与移动端；\n• Markdown 笔记包（.zip）：按章节拆分为 .md 文件与 assets 媒体目录，适配 Obsidian 等笔记软件；\n• 可打印讲义（.html）与错题讲义（.html）：浏览器打开即可隐藏/显示答案并一键打印或另存为 PDF。',
      ),
      (
        '多资料档案（Profiles）',
        '在“设置 → 资料与备份 → 资料档案”中，可新建多个完全独立的资料库（牌组、卡片、学习进度与外观设置彼此隔离），适合区分个人考试、语言学习或家庭成员共用设备，点击即可无缝切换。',
      ),
      (
        '清除缓存与重置数据',
        '在“设置 → 资料与备份”操作。清除缓存会释放图片内存、统计缓存、孤立媒体和恢复前保留的临时备份，保留卡片与学习记录。重置数据会永久清空当前档案的本机资料、媒体、学习进度、草稿及恢复前资料，将设置恢复默认并移除 WebDAV 连接信息。请先导出完整备份，确认文件已保存后再重置；已导出的文件与 WebDAV 远端备份不会删除。',
      ),
      (
        '学习提醒与灵动岛',
        '在支持的 Android 与 iOS 设备上，学习提醒会每天在设定时间提示复习；系统通知权限也需开启。“系统通知未开启”可前往系统设置，开启后可发送测试提醒。提醒时间选择后立即保存，返回即可。在 iOS 16.2+ 设备上还支持灵动岛实时活动与桌面/锁屏小组件，自动展示学习进度、番茄钟、听觉免手背诵、限时模考与录音状态。',
      ),
    ],
  ),
];

class _HelpPage extends StatelessWidget {
  const _HelpPage();
  @override
  Widget build(BuildContext context) => _SettingsDetail(
    title: '帮助与反馈',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _AppearanceHeader(
          '从 Anki 搬家',
          Icons.move_to_inbox_outlined,
          top: 4,
        ),
        _AppearanceCard(
          child: _AboutEntry(
            icon: Icons.article_outlined,
            title: '从 Anki 搬家 · 阅读指南',
            page: _ankiMigrationPage,
            radius: const BorderRadius.all(Radius.circular(24)),
          ),
        ),
        _AppearanceHeader('设置说明', Icons.tune_rounded),
        _AppearanceCard(
          child: Column(
            children: [
              for (var i = 0; i < _settingsHelpTopics.length; i++) ...[
                if (i > 0) _settingsDivider,
                _supportPageTile(
                  _settingsHelpTopics[i].icon,
                  _settingsHelpTopics[i].title,
                  _InformationPage(
                    title: _settingsHelpTopics[i].title,
                    sections: _settingsHelpTopics[i].sections,
                  ),
                  radius: _settingsRowRadius(i, _settingsHelpTopics.length),
                ),
              ],
            ],
          ),
        ),
        _AppearanceHeader('AI 制卡', Icons.auto_awesome_outlined),
        _AppearanceCard(
          child: _supportPageTile(
            Icons.auto_awesome_outlined,
            'AI 制卡说明',
            const _AiCardHelpPage(),
            subtitle: '复制提示词生成卡片',
            radius: const BorderRadius.all(Radius.circular(24)),
          ),
        ),
        _AppearanceHeader('开始使用', Icons.lightbulb_outline_rounded),
        _AppearanceCard(
          child: Column(
            children: [
              for (final (index, item) in const [
                (
                  '如何加练重点和难卡？',
                  '点亮卡片的星标可以收藏重点，也可给卡片设置多色旗标。在牌组中选择收藏、难卡或旗标筛选，再点击右上角的专项练习。专项练习支持自定义每轮数量以及反面考正面、自动四选一、自动拼写等模式，独立保存进度，不改变正式排期。',
                ),
                (
                  '如何开始学习？',
                  '先新建牌组，写卡片或导入文本。在牌组内勾选卡片并加入计划，再到今日页开始学习。仅导入的资料不会自动进入每日任务。',
                ),
                (
                  '如何设置每日学习量？',
                  '学习偏好中的上限用于新建牌组。已有牌组可在牌组设置中分别调整每日新学和复习上限，或直接绑定“牌组选项预设”统一管理；复习留空不限，设为 0 不安排到期复习，巩固重学不占复习额度。',
                ),
                (
                  '忘记和模糊有什么区别？',
                  '请按真实回忆情况评分。首次评分决定长期排期；忘记或模糊的卡还会进入巩固重学。学习偏好可以调整重学间隔。',
                ),
                (
                  '如何导入卡片？',
                  '打开牌组中的导入，在顶部选择来源，预览后再导入：\n\n• 文本：粘贴或选择 TXT。问题和答案之间用单独一行 --- 分隔，卡片之间的分隔行可自定义。\n• 表格：xlsx、CSV、TSV，逐列指定问题、答案、标签和章节。\n• Anki：.apkg 或 .colpkg，保留图片、音频、图片遮挡和公式，可用复习记录接续学习。\n• Markdown / Obsidian：支持双向关联笔记目录，后续改动可无侵入增量同步并保留学习进度。\n• 分享包：其他人用“导出分享包”生成的 .mdeck，含卡片和图片，不含学习记录。\n\n导入的卡片先放进资料库，选卡加入计划后才会安排学习。',
                ),
                (
                  '如何使用嵌套子牌组与跨牌组筛选牌组？',
                  '在牌组设置中指定“父牌组”，即可建立嵌套层级；父牌组会自动聚合显示子牌组进度。在牌组页底部进入“筛选牌组”，可直接使用内置的快捷智能组合，或用 tag:标签、deck:牌组名、flag:red、is:due/leech、prop:d>7、added:7 等语法跨牌组抽卡学习，并可选择仅独立练习或回写正式排期。',
                ),
                (
                  '如何生成反向卡、拆分独立子卡与查重替换？',
                  '在牌组卡片列表中勾选多张卡片，点底部“批量操作”：\n• 在“标签与标记”中可批量增删标签、设置多色旗标或共享到其他牌组；\n• 在“卡片加工”中可一键生成反向卡、将多组挖空/图片遮挡拆分为独立排期子卡，或进行正则查找替换。\n在牌组右上角“更多 → 整理与查重工具”中，还可检测题面重复的卡片并一键合并标签与收藏。',
                ),
                (
                  '如何查看全年热力图、多维分析与模拟未来负荷？',
                  '切换到“统计”页，可查看全年 52 周学习热力图（点击任意格子查看当日学习次数与耗时）。点击下方“多维记忆分析”可查看成熟度构成、FSRS 难度/稳定性分布及 24 小时记忆时段效率；进入“FSRS 复习负载模拟器”可推演未来 90–365 天的每日学习量，并测算性价比最高的推荐目标保留率（CMRR）。',
                ),
                (
                  '如何在其他应用里快速分享制卡？',
                  '在 Android 上浏览网页、电子书或相册时，选中文字或图片并点击系统“分享”选择 Mecard，即可直接选定牌组生成卡片草稿；在 Android 与 iOS 上直接用 Mecard 打开 .apkg 或 .mdeck 文件也会自动进入导入预览（iOS 还可通过快捷指令调用 mecard://share?text=... 快速收录文字）。',
                ),
                (
                  '如何用表格修订卡片并保留进度？',
                  '在牌组菜单打开“用表格修订卡片”，导出 CSV，或复制表格后粘贴到 Excel，适合在电脑上操作。保留卡片ID列，修改内容、章节或标签，再选择 CSV、TSV、XLSX，或把表格粘贴回来预览。只更新当前牌组中匹配的卡片，学习记录与到期日保留；应用后可撤销上次更新。共享卡片的修改会同步显示在所属牌组。新资料仍从导入入口制卡并预览。',
                ),
                (
                  '如何迁移和恢复资料？',
                  '在资料与备份中导出 ZIP，再在另一设备恢复；也可通过 WebDAV 进行增量合并同步或端到端加密云备份。恢复会替换当前档案资料，请先备份；恢复前的旧资料仍可导出。',
                ),
              ].indexed) ...[
                if (index > 0) _settingsDivider,
                AppDisclosureTile(
                  tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                  title: Text(item.$1),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      item.$2,
                      style: TextStyle(
                        height: 1.7,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        _AppearanceHeader('记忆算法', Icons.psychology_outlined),
        _AppearanceCard(
          child: _supportPageTile(
            Icons.auto_graph_rounded,
            '记忆算法说明',
            const _InformationPage(
              title: '记忆算法说明',
              sections: [
                (
                  '算法如何安排复习？',
                  '应用使用公开的 FSRS-6 记忆模型。它根据正式评分和复习间隔更新难度与稳定性，按设定的目标保留率（默认 85%）和最大间隔计算下次复习日期。巩固重学和专项练习不改变长期排期。',
                ),
                (
                  'FSRS-6 · 21 参数',
                  '在“牌组设置 → 算法高级设置”可按 w0 至 w20 的顺序填写参数，也可直接基于本牌组复习日志自动优化专属权重。留空使用默认值，卡片、评分历史和原到期日会保留。',
                ),
                (
                  '负载模拟与最优保留率（CMRR）',
                  '在“统计 → FSRS 复习负载模拟器”中，可结合当前牌组记忆状态和历史单卡均耗时，模拟未来 90–365 天的每日学习量与峰值负荷，并测算每记住一张卡片所需时间最低的黄金目标保留率（CMRR），一键应用到对应牌组。',
                ),
              ],
            ),
            subtitle: 'FSRS-6、参数、模拟器与 CMRR',
            radius: BorderRadius.all(Radius.circular(24)),
          ),
        ),
        _AppearanceHeader('反馈', Icons.chat_bubble_outline_rounded),
        _AppearanceCard(
          child: Column(
            children: [
              _supportPageTile(
                Icons.edit_note_rounded,
                '问题反馈与功能建议',
                const _FeedbackPage(),
                subtitle: '填写并导出反馈报告',
                radius: const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              _settingsDivider,
              _supportPageTile(
                Icons.bug_report_outlined,
                '捕捉日志',
                const _DiagnosticsPage(),
                subtitle: '记录复现步骤与异常日志',
                radius: const BorderRadius.vertical(
                  bottom: Radius.circular(24),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _DiagnosticsPage extends StatelessWidget {
  const _DiagnosticsPage();

  @override
  Widget build(BuildContext context) {
    final log = DiagnosticLog.instance;
    return _SettingsDetail(
      title: '捕捉日志',
      child: ListenableBuilder(
        listenable: log,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _AppearanceCard(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      log.capturing
                          ? '正在捕捉 · ${log.count} 条记录'
                          : '已停止 · ${log.count} 条记录',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '先开始捕捉，再返回应用复现问题，最后回到这里停止并导出。日志包含页面切换、学习任务摘要、异常和堆栈，不会自动上传。\n\n记录仅保留在本次运行中，关闭应用前请导出；再次开始会替换旧记录。错误信息可能带有文件路径或服务器地址，可在下方预览。',
                      style: TextStyle(height: 1.7),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: log.capturing ? log.stop : log.start,
                      icon: Icon(
                        log.capturing
                            ? Icons.stop_rounded
                            : Icons.fiber_manual_record_rounded,
                      ),
                      label: Text(log.capturing ? '停止捕捉' : '开始捕捉'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: log.count == 0
                          ? null
                          : () => _action(context, () async {
                              await Clipboard.setData(
                                ClipboardData(text: log.report),
                              );
                              if (context.mounted) _toast(context, '已复制诊断日志');
                            }),
                      icon: const Icon(Icons.copy_rounded),
                      label: const Text('复制日志'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: log.count == 0
                          ? null
                          : () => _action(context, () async {
                              await _saveBytes(
                                'mecard-log-${DateTime.now().millisecondsSinceEpoch}.txt',
                                Uint8List.fromList(utf8.encode(log.report)),
                              );
                            }),
                      icon: const Icon(Icons.file_download_outlined),
                      label: const Text('导出日志'),
                    ),
                  ],
                ),
              ),
            ),
            if (log.count > 0) ...[
              _AppearanceHeader('日志预览', Icons.subject_rounded),
              _AppearanceCard(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 320),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        log.report,
                        contextMenuBuilder: glassTextContextMenuBuilder,
                        style: const TextStyle(fontSize: 12, height: 1.6),
                      ),
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: log.clear,
                  icon: const Icon(Icons.clear_all_rounded),
                  label: const Text('清空日志'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FeedbackPage extends StatefulWidget {
  const _FeedbackPage();
  @override
  State<_FeedbackPage> createState() => _FeedbackPageState();
}

class _FeedbackPageState extends State<_FeedbackPage> {
  final _description = TextEditingController();
  String _kind = 'bug';
  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  String get _report =>
      '# Mecard 反馈\n\n类型：${_kind == 'bug' ? '问题反馈' : '功能建议'}\n版本：$appDisplayVersion\n平台：${kIsWeb ? 'Web' : defaultTargetPlatform.name}\n\n${_description.text.trim()}\n';
  @override
  Widget build(BuildContext context) => _SettingsDetail(
    title: '问题反馈与功能建议',
    child: _AppearanceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AppearanceMenu(
            title: '反馈类型',
            value: _kind,
            options: const {'bug': '问题反馈', 'idea': '功能建议'},
            onChanged: (v) => setState(() => _kind = v),
          ),
          _settingsDivider,
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppFormField(
                  TextField(
                    controller: _description,
                    minLines: 6,
                    maxLines: 12,
                    contextMenuBuilder: glassTextContextMenuBuilder,
                    decoration: const InputDecoration(
                      labelText: '问题描述',
                      hintText: '发生了什么？\n如何重现？\n你期望的结果是什么？',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '当前尚未接入在线反馈服务。报告包含版本和平台，不包含卡片或学习记录。你可以复制或导出后交给应用提供者。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.6,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _description.text.trim().isEmpty
                      ? null
                      : () => _action(context, () async {
                          await Clipboard.setData(ClipboardData(text: _report));
                          if (context.mounted) _toast(context, '已复制反馈报告');
                        }),
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('复制反馈报告'),
                ),
                const SizedBox(height: 4),
                TextButton.icon(
                  onPressed: _description.text.trim().isEmpty
                      ? null
                      : () => _action(context, () async {
                          await _saveBytes(
                            'mecard-feedback.md',
                            Uint8List.fromList(utf8.encode(_report)),
                          );
                        }),
                  icon: const Icon(Icons.file_download_outlined),
                  label: const Text('导出反馈报告'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
