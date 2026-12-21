part of 'app.dart';

final _libraryHealthSummaries = Expando<_LibraryHealthSummary>();

class _LibraryHealthSummary extends ValueNotifier<int?> {
  _LibraryHealthSummary(AppStore store) : super(null) {
    store.dataRevision.addListener(_invalidate);
  }

  int _latestScan = 0;

  int startScan() => ++_latestScan;
  bool isLatest(int scan) => scan == _latestScan;

  void _invalidate() => value = null;
}

class _LibraryHealthEntry extends StatelessWidget {
  const _LibraryHealthEntry({
    required this.store,
    required this.enabled,
    required this.onRepaired,
  });

  final AppStore store;
  final bool enabled;
  final VoidCallback onRepaired;

  @override
  Widget build(BuildContext context) {
    final summary = _libraryHealthSummaries[store] ??= _LibraryHealthSummary(
      store,
    );
    return _SettingsPageLink(
      page: _LibraryHealthPage(
        store: store,
        summary: summary,
        onRepaired: onRepaired,
      ),
      radius: BorderRadius.zero,
      surface: false,
      // 原入口和转场中的入口副本共用摘要，返回时同步显示最新结果。
      builder: (onTap) => ValueListenableBuilder<int?>(
        valueListenable: summary,
        builder: (_, issues, _) => ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          enabled: enabled,
          leading: const Icon(Icons.health_and_safety_outlined),
          title: const Text('资料库健康体检'),
          subtitle: Text(switch (issues) {
            null => '检查语法、断链与空卡',
            0 => '资料库状态健康',
            _ => '已发现 $issues 项待处理',
          }),
          trailing: const Icon(Icons.chevron_right_rounded, size: 20),
          onTap: enabled ? onTap : null,
        ),
      ),
    );
  }
}

class _DataMaintenanceDialog extends StatefulWidget {
  const _DataMaintenanceDialog({required this.store, required this.reset});
  final AppStore store;
  final bool reset;

  @override
  State<_DataMaintenanceDialog> createState() => _DataMaintenanceDialogState();
}

class _DataMaintenanceDialogState extends State<_DataMaintenanceDialog> {
  bool _working = false;
  String? _error;

  void _clearMemory() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    rootBundle.clear();
    widget.store.clearCachedQueries();
  }

  Future<void> _backup() async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await _saveBytes(
        'mecard-${dayKey(DateTime.now())}.zip',
        await widget.store.backup(),
      );
    } catch (e, stack) {
      DiagnosticLog.instance.error('重置前导出备份', e, stack);
      if (mounted) setState(() => _error = '备份未能导出：$e');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _confirm() async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      if (widget.reset) {
        CardAudioController.stopCurrent();
        await widget.store.resetData();
        // 数据已重置时，不把系统提醒同步失败误报为重置失败。
        try {
          await StudyReminders.sync();
        } catch (e, stack) {
          DiagnosticLog.instance.error('重置后同步学习提醒', e, stack);
        }
      } else {
        await widget.store.clearRecoveryBackup();
        await widget.store.pruneOrphanMedia();
      }
      _clearMemory();
      if (mounted) Navigator.pop(context, true);
    } catch (e, stack) {
      DiagnosticLog.instance.error(widget.reset ? '重置数据' : '清除缓存', e, stack);
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_working,
      child: GlassAlertDialog(
        title: Text(widget.reset ? '重置所有数据？' : '清除缓存？'),
        content: SizedBox(
          width: 288,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.reset) ...[
                  Text(
                    '此操作不可撤销',
                    style: TextStyle(
                      color: colors.error,
                      fontWeight: FontWeight.w700,
                      height: 1.6,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    '将永久删除本机全部牌组、卡片、图片与音频、学习记录和进度、草稿及恢复前资料，并将设置恢复默认，移除 WebDAV 连接信息。',
                    style: TextStyle(height: 1.6),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    '请先导出完整备份，并确认文件已保存。没有备份将无法找回资料。已导出的文件与 WebDAV 远端备份不会删除。',
                    style: TextStyle(height: 1.6),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.tonalIcon(
                    onPressed: _working ? null : _backup,
                    icon: const Icon(Icons.save_alt_rounded, size: 20),
                    label: const Text('先导出完整备份'),
                    style: FilledButton.styleFrom(
                      shape: const StadiumBorder(),
                      minimumSize: const Size(0, 48),
                    ),
                  ),
                ] else
                  const Text(
                    '清除图片内存缓存、统计缓存、恢复前临时备份，并回收未被卡片或草稿引用的孤立媒体。现有卡片、媒体原文件、草稿、设置与学习记录都会保留。',
                    style: TextStyle(height: 1.6),
                  ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _error!,
                    style: TextStyle(color: colors.error, height: 1.6),
                  ),
                ],
                if (_working) ...[
                  const SizedBox(height: 20),
                  const AppProgress(LinearProgressIndicator()),
                ],
              ],
            ),
          ),
        ),
        actions: [
          _dialogActions(
            context,
            confirmLabel: widget.reset ? '确认重置' : '清除缓存',
            destructive: widget.reset,
            onCancel: _working ? null : () => Navigator.pop(context),
            onConfirm: _working ? null : _confirm,
          ),
        ],
      ),
    );
  }
}
