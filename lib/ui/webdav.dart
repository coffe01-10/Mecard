part of 'app.dart';

class _WebDavPage extends StatelessWidget {
  const _WebDavPage({required this.store});
  final AppStore store;
  @override
  Widget build(BuildContext context) => _SettingsDetail(
    title: 'WebDAV 备份',
    child: _WebDavPanel(store: store),
  );
}

class _WebDavPanel extends StatefulWidget {
  const _WebDavPanel({required this.store});
  final AppStore store;
  @override
  State<_WebDavPanel> createState() => _WebDavPanelState();
}

class _WebDavPanelState extends State<_WebDavPanel> {
  final _address = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _folder = TextEditingController(text: 'mecard');
  final _e2eePassphrase = TextEditingController();
  int _keepCount = 0;
  bool _autoSyncOnLaunch = false;
  bool _autoSyncAfterStudy = false;
  bool _e2eeEnabled = false;
  DateTime? _lastSyncAt;
  WebDavConfig? _connected;
  List<WebDavBackup> _files = [];
  List<WebDavSyncHistoryEntry> _history = const [];
  late final ValueListenable<int> _historyRevision;
  int _syncRefreshRequest = 0;
  bool _showAllHistory = false;
  bool _working = false;
  bool _previewing = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _historyRevision = WebDavSyncService.historyRevisionFor(widget.store);
    _historyRevision.addListener(_refreshSyncStatus);
    _refreshSyncStatus();
    _load();
  }

  Future<void> _refreshSyncStatus() async {
    final request = ++_syncRefreshRequest;
    final revision = _historyRevision.value;
    final entries = await WebDavSyncService.loadSyncHistory(widget.store);
    final lastSyncRaw = await widget.store.setting(
      AppStore.webDavLastSyncSetting,
    );
    if (!mounted ||
        revision != _historyRevision.value ||
        request != _syncRefreshRequest) {
      return;
    }
    setState(() {
      _history = entries;
      _lastSyncAt = lastSyncRaw == null ? null : DateTime.tryParse(lastSyncRaw);
      if (entries.length <= 3) _showAllHistory = false;
    });
  }

  Future<void> _load() async {
    final raw = await widget.store.setting(AppStore.webDavSetting);
    final savedPassword = await widget.store.readWebDavPassword();
    final savedE2ee = await widget.store.readWebDavE2eePassphrase();
    if (!mounted || raw == null) return;
    final parsed = decodeObject(raw);
    final config = WebDavConfig.fromJson(parsed);
    var effectivePassword = savedPassword ?? '';
    final effectiveE2ee = savedE2ee ?? config.e2eePassphrase;
    // 自动将旧版写入 SQLite 的明文密码迁移到系统密钥库，并清除数据库内的明文副本。
    if (config.password.isNotEmpty) {
      effectivePassword = config.password;
      await widget.store.writeWebDavPassword(config.password);
      await widget.store.setSetting(
        AppStore.webDavSetting,
        jsonEncode(config.toPublicJson()),
      );
    }
    if (!mounted) return;
    setState(() {
      _address.text = config.address;
      _username.text = config.username;
      _password.text = effectivePassword;
      _folder.text = config.folder;
      _e2eePassphrase.text = effectiveE2ee;
      _keepCount = config.keepCount;
      _autoSyncOnLaunch = config.autoSyncOnLaunch;
      _autoSyncAfterStudy = config.autoSyncAfterStudy;
      _e2eeEnabled = config.e2eeEnabled;
      _message =
          effectivePassword.isEmpty && !SecureCredentials.usesPersistentKeychain
          ? '已恢复连接地址；浏览器端不持久化保存密码，请输入密码后点击“连接并刷新”。'
          : '已保存连接，点击“连接并刷新”查看远端备份或进行增量同步。';
    });
  }

  Timer? _e2eeSaveTimer;

  @override
  void dispose() {
    _historyRevision.removeListener(_refreshSyncStatus);
    _e2eeSaveTimer?.cancel();
    for (final controller in [
      _address,
      _username,
      _password,
      _folder,
      _e2eePassphrase,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _edited(String _) {
    setState(() {
      if (_connected == null) return;
      _connected = null;
      _files = [];
      _message = '连接信息已修改，请重新连接。';
    });
  }

  Future<void> _persistConfig(WebDavConfig config) async {
    await widget.store.writeWebDavPassword(config.password);
    await widget.store.writeWebDavE2eePassphrase(config.e2eePassphrase);
    await widget.store.setSetting(
      AppStore.webDavSetting,
      jsonEncode(config.toPublicJson()),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _working = true;
      _message = null;
    });
    try {
      await action();
    } on Object catch (error, stack) {
      final summary = WebDavSyncService.safeErrorSummary(error);
      DiagnosticLog.instance.error(
        'WebDAV 操作',
        WebDavException(summary),
        stack,
      );
      if (mounted) setState(() => _message = '操作失败：$summary');
    } finally {
      if (mounted) {
        setState(() => _working = false);
      }
    }
  }

  Future<void> _connect() => _run(() async {
    if (_e2eeEnabled && _e2eePassphrase.text.isEmpty) {
      throw const WebDavException('已开启端到端加密，请先填写加密口令');
    }
    final config = WebDavConfig(
      address: _address.text.trim(),
      username: _username.text,
      password: _password.text,
      folder: _folder.text.trim(),
      keepCount: _keepCount,
      autoSyncOnLaunch: _autoSyncOnLaunch,
      autoSyncAfterStudy: _autoSyncAfterStudy,
      e2eeEnabled: _e2eeEnabled,
      e2eePassphrase: _e2eePassphrase.text,
    );
    final client = WebDavClient(config);
    try {
      await client.connect();
      final files = await client.listBackups();
      await _persistConfig(config);
      if (mounted) {
        setState(() {
          _connected = config;
          _files = files;
          _message = '连接成功 · ${files.length} 份远端全量快照';
        });
      }
    } finally {
      client.close();
    }
  });

  Future<void> _incrementalSync() =>
      _run(() => _sync(_connected!, trigger: 'manual'));

  Future<void> _sync(WebDavConfig config, {required String trigger}) async {
    final client = WebDavClient(config);
    try {
      final report = await WebDavSyncService.sync(
        widget.store,
        client,
        trigger: trigger,
      );
      await StudyReminders.sync();
      if (!mounted) return;
      await _refreshSyncStatus();
      if (mounted) setState(() => _message = report.summary());
    } finally {
      client.close();
    }
  }

  Future<void> _previewSync() async {
    final config = _connected;
    if (config == null || _working) return;
    WebDavSyncPreview? preview;
    await _run(() async {
      final client = WebDavClient(config);
      setState(() => _previewing = true);
      try {
        preview = await WebDavSyncService.previewSync(widget.store, client);
      } finally {
        client.close();
        if (mounted) setState(() => _previewing = false);
      }
    });
    final resolved = preview;
    if (!mounted || resolved == null) return;
    final confirmed = await showGlassDialog<bool>(
      context: context,
      builder: (context) => GlassAlertDialog(
        scrollable: true,
        title: const Text('同步变更预览'),
        content: _WebDavPreviewContent(preview: resolved),
        actions: [
          if (resolved.remoteReachable)
            _dialogActions(
              context,
              confirmLabel: '确认并立即同步',
              onCancel: () => Navigator.pop(context, false),
              onConfirm: () => Navigator.pop(context, true),
            )
          else
            _dialogCloseAction(
              context,
              label: '关闭',
              onPressed: () => Navigator.pop(context, false),
            ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await _run(() => _sync(config, trigger: 'preview_confirmed'));
    }
  }

  Future<void> _clearHistory() async {
    final confirmed = await _confirm(
      context,
      '清空同步历史？',
      '将删除此设备的所有同步记录。',
      confirmLabel: '清空记录',
      destructive: true,
    );
    if (!mounted || !confirmed) return;
    await _run(() => WebDavSyncService.clearSyncHistory(widget.store));
  }

  Widget _historyButton(
    String label,
    VoidCallback? onPressed, {
    bool destructive = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    return FilledButton.tonal(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        shape: const StadiumBorder(),
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        backgroundColor: destructive ? colors.errorContainer : null,
        foregroundColor: destructive ? colors.onErrorContainer : null,
      ),
      child: Text(label, textAlign: TextAlign.center),
    );
  }

  Widget _buildHistory(BuildContext context) {
    final count = _showAllHistory
        ? _history.length
        : math.min(_history.length, 3);
    return _AppearanceCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (count == 0)
              Text(
                '暂无同步记录',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              )
            else ...[
              for (var index = 0; index < count; index++)
                _WebDavHistoryItem(
                  entry: _history[index],
                  hasPrevious: index > 0,
                  hasNext: index < count - 1,
                ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (_history.length > 3)
                    _historyButton(
                      _showAllHistory ? '收起' : '展开全部（${_history.length} 条）',
                      () => setState(() => _showAllHistory = !_showAllHistory),
                    ),
                  _historyButton(
                    '清空记录',
                    _working ? null : _clearHistory,
                    destructive: true,
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _upload() => _run(() async {
    final client = WebDavClient(_connected!);
    try {
      final now = DateTime.now();
      final stamp = '${dayKey(now)}-${now.microsecondsSinceEpoch}';
      await client.upload(
        'mecard-$stamp.zip',
        await WebDavSyncService.backupForWebDav(widget.store),
      );
      var pruned = 0;
      if (_keepCount > 0) {
        pruned = await client.pruneBackups(_keepCount);
      }
      final files = await client.listBackups();
      if (mounted) {
        setState(() {
          _files = files;
          _message = pruned > 0
              ? '全量备份已上传，并按保留策略清理了 $pruned 份旧备份'
              : '全量备份已上传（Backup v2）';
        });
      }
    } finally {
      client.close();
    }
  });

  int get _managedBackupCount =>
      _files.where((file) => file.isManagedSnapshot).length;

  Future<void> _pruneOldBackups() async {
    if (_keepCount <= 0 || _connected == null) return;
    final managed = _managedBackupCount;
    final obsolete = math.max(0, managed - _keepCount);
    if (obsolete == 0) {
      setState(
        () => _message =
            '当前 Mecard 快照数（$managed）未超过保留上限（$_keepCount），其他 ZIP 文件不受影响',
      );
      return;
    }
    if (!await _confirm(
      context,
      '清理 $obsolete 份旧备份？',
      '将保留最新的 $_keepCount 份 Mecard 自动命名的快照，其余较早的 $obsolete 份将被永久删除；同目录下的其他 ZIP 文件不会被删除。',
      destructive: true,
    )) {
      return;
    }
    if (!mounted) return;
    await _run(() async {
      final client = WebDavClient(_connected!);
      try {
        final removed = await client.pruneBackups(_keepCount);
        final files = await client.listBackups();
        if (mounted) {
          setState(() {
            _files = files;
            _message = '已清理 $removed 份远端旧备份';
          });
        }
      } finally {
        client.close();
      }
    });
  }

  Future<void> _deleteBackup(WebDavBackup file) async {
    if (!await _confirm(
      context,
      '删除远端备份？',
      '将从 WebDAV 服务器永久删除 ${file.name}，不影响本机资料。',
      destructive: true,
    )) {
      return;
    }
    if (!mounted) return;
    await _run(() async {
      final client = WebDavClient(_connected!);
      try {
        await client.delete(file);
        final files = await client.listBackups();
        if (mounted) {
          setState(() {
            _files = files;
            _message = '已删除远端备份 ${file.name}';
          });
        }
      } finally {
        client.close();
      }
    });
  }

  Future<void> _restore(WebDavBackup file) async {
    await _run(() async {
      final client = WebDavClient(_connected!);
      try {
        final bytes = await client.download(file);
        if (!mounted) return;
        final confirmed = await _confirmRestoreWithSummary(
          context,
          widget.store,
          bytes,
          title: '确认恢复远端备份？',
          sourceName: file.name,
        );
        if (!mounted) return;
        if (!confirmed) {
          setState(() => _message = '已取消恢复');
          return;
        }
        await widget.store.restore(bytes);
        await _refreshSyncStatus();
        await StudyReminders.sync();
        if (mounted) setState(() => _message = '已恢复资料、图片和学习进度');
      } finally {
        client.close();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AppearanceCard(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppFormField(
                  TextField(
                    controller: _address,
                    enabled: !_working,
                    onChanged: _edited,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    contextMenuBuilder: glassTextContextMenuBuilder,
                    decoration: const InputDecoration(
                      labelText: 'WebDAV 地址',
                      hintText: 'https://dav.example.com/dav/',
                    ),
                  ),
                ),
                _Reveal(
                  visible: Uri.tryParse(_address.text.trim())?.scheme == 'http',
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'HTTP 不加密连接，用户名、密码和备份内容可能被同一网络中的其他人读取。请优先使用 HTTPS；仅在你信任的局域网中使用 HTTP。',
                      style: TextStyle(
                        color: c.error,
                        fontSize: 12,
                        height: 1.6,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                AppFormField(
                  TextField(
                    controller: _username,
                    enabled: !_working,
                    onChanged: _edited,
                    autocorrect: false,
                    contextMenuBuilder: glassTextContextMenuBuilder,
                    decoration: const InputDecoration(labelText: '用户名'),
                  ),
                ),
                const SizedBox(height: 12),
                AppFormField(
                  TextField(
                    controller: _password,
                    enabled: !_working,
                    onChanged: _edited,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    contextMenuBuilder: glassTextContextMenuBuilder,
                    decoration: const InputDecoration(labelText: '密码或应用专用密码'),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      Icons.verified_user_outlined,
                      size: 15,
                      color: c.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '凭据保护：${SecureCredentials.storageLabel}',
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.4,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                AppFormField(
                  TextField(
                    controller: _folder,
                    enabled: !_working,
                    onChanged: _edited,
                    autocorrect: false,
                    contextMenuBuilder: glassTextContextMenuBuilder,
                    decoration: const InputDecoration(labelText: '备份目录'),
                  ),
                ),
                const SizedBox(height: 8),
                GlassSwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('端到端加密（E2EE）'),
                  subtitle: const Text('仅加密启用后写入的文件，历史媒体和备份可能仍是明文'),
                  value: _e2eeEnabled,
                  onChanged: _working
                      ? null
                      : (v) async {
                          setState(() => _e2eeEnabled = v);
                          if (!v) {
                            _e2eeSaveTimer?.cancel();
                            E2eeCipher.clearKeyCache();
                          }
                          if (_connected != null) {
                            final next = _connected!.copyWith(
                              e2eeEnabled: v,
                              e2eePassphrase: v ? _e2eePassphrase.text : '',
                            );
                            _connected = next;
                            await _persistConfig(next);
                          }
                        },
                ),
                _Reveal(
                  visible: _e2eeEnabled,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppFormField(
                          TextField(
                            controller: _e2eePassphrase,
                            enabled: !_working,
                            contextMenuBuilder: glassTextContextMenuBuilder,
                            onChanged: (v) {
                              if (_connected != null) {
                                final next = _connected!.copyWith(
                                  e2eePassphrase: v,
                                );
                                _connected = next;
                                _e2eeSaveTimer?.cancel();
                                _e2eeSaveTimer = Timer(
                                  const Duration(milliseconds: 400),
                                  () {
                                    if (!mounted || _connected == null) return;
                                    unawaited(
                                      widget.store.writeWebDavE2eePassphrase(
                                        _connected!.e2eePassphrase,
                                      ),
                                    );
                                  },
                                );
                              }
                            },
                            onEditingComplete: () {
                              _e2eeSaveTimer?.cancel();
                              if (_connected != null) {
                                unawaited(
                                  widget.store.writeWebDavE2eePassphrase(
                                    _e2eePassphrase.text,
                                  ),
                                );
                              }
                            },
                            obscureText: true,
                            autocorrect: false,
                            enableSuggestions: false,
                            decoration: const InputDecoration(
                              labelText: '端到端加密口令',
                              hintText: '各设备须使用完全相同的口令，请妥善保管',
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '口令仅保存在本机。遗忘口令后无法读取已加密的远端文件。加密适用于启用后写入的文件，此前上传的媒体和备份可能仍是明文。',
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.5,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                _GlassGooSurface(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _GlassChoice(
                        label: '连接并刷新',
                        icon: Icons.sync_rounded,
                        onPressed: _working ? null : _connect,
                      ),
                      if (_address.text.isNotEmpty)
                        TextButton(
                          onPressed: _working
                              ? null
                              : () async {
                                  await widget.store.clearSetting(
                                    AppStore.webDavSetting,
                                  );
                                  await widget.store.clearWebDavPassword();
                                  await widget.store
                                      .clearWebDavE2eePassphrase();
                                  if (!mounted) return;
                                  setState(() {
                                    _connected = null;
                                    _files = [];
                                    _address.clear();
                                    _username.clear();
                                    _password.clear();
                                    _e2eePassphrase.clear();
                                    _folder.text = 'mecard';
                                    _keepCount = 0;
                                    _autoSyncOnLaunch = false;
                                    _autoSyncAfterStudy = false;
                                    _e2eeEnabled = false;
                                    _message = '本机连接信息与已存凭据已清除';
                                  });
                                },
                          child: const Text('清除连接'),
                        ),
                    ],
                  ),
                ),
                _Reveal(
                  visible: _working,
                  child: const Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: AppProgress(LinearProgressIndicator()),
                  ),
                ),
                _ContentTransition(
                  resize: true,
                  child: _message == null
                      ? const SizedBox.shrink()
                      : Padding(
                          key: ValueKey(_message),
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            _message!,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.6,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
        if (_connected != null) ...[
          const _AppearanceHeader('多设备轻量增量同步（推荐）', Icons.devices_other_rounded),
          _AppearanceCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '按复习日志追加去重、卡片更新时间（LWW）与删除墓碑无中心双向合并，并按需仅同步新增媒体，避免双端互相覆盖进度。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.6,
                      color: c.onSurfaceVariant,
                    ),
                  ),
                  if (_lastSyncAt != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      '上次增量同步：${_formatDateTime(_lastSyncAt)}',
                      style: TextStyle(fontSize: 12, color: c.primary),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: _working ? null : _incrementalSync,
                        icon: const Icon(Icons.sync_alt_rounded),
                        label: const Text('立即同步'),
                      ),
                      _GlassChoice(
                        label: _previewing ? '预览中…' : '预览变更',
                        icon: Icons.preview_outlined,
                        onPressed: _working ? null : _previewSync,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  GlassSwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('启动应用时静默自动同步'),
                    subtitle: const Text('打开应用后后台检查并合并其他设备的新进度'),
                    value: _autoSyncOnLaunch,
                    onChanged: _working
                        ? null
                        : (v) async {
                            setState(() => _autoSyncOnLaunch = v);
                            if (_connected != null) {
                              final next = _connected!.copyWith(
                                autoSyncOnLaunch: v,
                              );
                              _connected = next;
                              await _persistConfig(next);
                            }
                          },
                  ),
                  const Divider(height: 1),
                  GlassSwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('完成学习后静默自动同步'),
                    subtitle: const Text('今日或单个牌组学完后自动上传最新进度'),
                    value: _autoSyncAfterStudy,
                    onChanged: _working
                        ? null
                        : (v) async {
                            setState(() => _autoSyncAfterStudy = v);
                            if (_connected != null) {
                              final next = _connected!.copyWith(
                                autoSyncAfterStudy: v,
                              );
                              _connected = next;
                              await _persistConfig(next);
                            }
                          },
                  ),
                ],
              ),
            ),
          ),
        ],
        const _AppearanceHeader('同步历史', Icons.history_rounded),
        _buildHistory(context),
        if (_connected != null) ...[
          const _AppearanceHeader('全量 ZIP 快照备份', Icons.inventory_2_outlined),
          _AppearanceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                  child: _GlassGooSurface(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _GlassChoice(
                          label: '备份到 WebDAV',
                          icon: Icons.cloud_upload_outlined,
                          onPressed: _working ? null : _upload,
                        ),
                        if (_keepCount > 0 && _managedBackupCount > _keepCount)
                          _GlassChoice(
                            label:
                                '清理 ${_managedBackupCount - _keepCount} 份旧备份',
                            icon: Icons.auto_delete_outlined,
                            onPressed: _working ? null : _pruneOldBackups,
                          ),
                      ],
                    ),
                  ),
                ),
                _AppearanceMenu<int>(
                  title: '自动保留最近份数',
                  value: _keepCount,
                  options: const {
                    0: '不限制',
                    3: '保留最近 3 份',
                    5: '保留最近 5 份',
                    10: '保留最近 10 份',
                  },
                  onChanged: (value) async {
                    setState(() => _keepCount = value);
                    if (_connected != null) {
                      final updated = _connected!.copyWith(keepCount: value);
                      _connected = updated;
                      await _persistConfig(updated);
                    }
                  },
                ),
                _settingsDivider,
                if (_files.isEmpty && !_working)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      '远端还没有 ZIP 全量快照。',
                      style: TextStyle(color: c.onSurfaceVariant),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      children: [
                        for (var i = 0; i < _files.length; i++) ...[
                          if (i > 0) const Divider(height: 1),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              _files[i].name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13),
                            ),
                            subtitle: Text(
                              '${(_files[i].bytes / 1024).ceil()} KB${_files[i].modified.isEmpty ? '' : ' · ${_files[i].modified}'}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: '删除远端备份',
                                  onPressed: _working
                                      ? null
                                      : () => _deleteBackup(_files[i]),
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    color: c.onSurfaceVariant,
                                    size: 20,
                                  ),
                                ),
                                _GlassChoice(
                                  compact: true,
                                  label: '恢复',
                                  onPressed: _working
                                      ? null
                                      : () => _restore(_files[i]),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _WebDavPreviewContent extends StatelessWidget {
  const _WebDavPreviewContent({required this.preview});

  final WebDavSyncPreview preview;

  @override
  Widget build(BuildContext context) {
    if (!preview.remoteReachable) {
      return Text(preview.errorMessage ?? '暂时无法连接 WebDAV，请检查网络后重试。');
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final heading = theme.textTheme.titleSmall;
    const panelWidth = 224.0;
    const panelGap = 8.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (preview.isFirstRemoteInit)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('远端还没有同步数据，首次同步会上传本机的全量同步快照。'),
          )
        else if (!preview.hasChanges)
          const Text('本地与云端数据已一致'),
        if (preview.hasChanges) ...[
          Text('检测到 ${preview.remoteDeviceCount} 个其他设备快照'),
          const SizedBox(height: 12),
          SizedBox(
            width: panelWidth * 2 + panelGap,
            child: Wrap(
              spacing: panelGap,
              runSpacing: panelGap,
              children: [
                for (final (title, changes, pulling) in [
                  ('将从云端拉取', preview.pulled, true),
                  ('将上传至云端', preview.pushed, false),
                ])
                  SizedBox(
                    width: panelWidth,
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        color: colors.surfaceContainerHighest.withValues(
                          alpha: .42,
                        ),
                        shape: RoundedSuperellipseBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 4,
                          children: [
                            Text(title, style: heading),
                            if (!changes.hasChanges) const Text('无变更'),
                            for (final change in WebDavSyncChange.values)
                              if (changes.count(change) > 0)
                                Text(
                                  pulling && change == WebDavSyncChange.media
                                      ? '预计待拉取并校验 ${changes.count(change)} 个媒体文件'
                                      : change.describe(changes.count(change)),
                                ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (preview.sampleChanges.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('变动示例', style: heading),
          for (final sample in preview.sampleChanges)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.only(
                      top: MediaQuery.textScalerOf(context).scale(8),
                    ),
                    child: Icon(Icons.circle, size: 6, color: colors.outline),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(sample)),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

class _WebDavHistoryItem extends StatelessWidget {
  const _WebDavHistoryItem({
    required this.entry,
    required this.hasPrevious,
    required this.hasNext,
  });

  final WebDavSyncHistoryEntry entry;
  final bool hasPrevious;
  final bool hasNext;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Stack(
      children: [
        if (hasPrevious || hasNext)
          PositionedDirectional(
            start: 15.5,
            width: 1,
            top: hasPrevious ? 0 : 16,
            bottom: hasNext ? 0 : null,
            height: hasNext ? null : 16,
            child: ColoredBox(color: colors.outlineVariant),
          ),
        Padding(
          padding: EdgeInsets.only(bottom: hasNext ? 16 : 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: entry.success
                      ? colors.primaryContainer
                      : colors.errorContainer,
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(
                  dimension: 32,
                  child: Icon(
                    entry.success
                        ? Icons.check_rounded
                        : Icons.priority_high_rounded,
                    size: 18,
                    color: entry.success
                        ? colors.onPrimaryContainer
                        : colors.onErrorContainer,
                    semanticLabel: entry.success ? '成功' : '失败',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Pill(entry.triggerLabel),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(_formatDateTime(entry.timestamp), style: muted),
                        Text('耗时 ${entry.durationMs} 毫秒', style: muted),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(entry.errorMessage ?? entry.summary),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
