import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;

import 'data/app_store.dart';
import 'data/database.dart';
import 'data/diagnostics.dart';
import 'data/profile_manager.dart';
import 'data/study_reminders.dart';
import 'ui/app.dart';
import 'ui/glass/text_context_menu.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  DiagnosticLog.instance.installErrorHandlers();
  LicenseRegistry.addLicense(() async* {
    final pyFsrsNotice = await rootBundle.loadString(
      'third_party/py-fsrs/NOTICE.md',
    );
    final pyFsrsLicense = await rootBundle.loadString(
      'third_party/py-fsrs/LICENSE',
    );
    yield LicenseEntryWithLineBreaks(const [
      'py-fsrs',
    ], '$pyFsrsNotice\n\n$pyFsrsLicense');
    final glassLicense = await rootBundle.loadString(
      'third_party/liquid_glass_widgets/LICENSE',
    );
    final glassNotices = await rootBundle.loadString(
      'third_party/liquid_glass_widgets/THIRD_PARTY_NOTICES',
    );
    yield LicenseEntryWithLineBreaks(const [
      'liquid_glass_widgets',
    ], '$glassLicense\n\n$glassNotices');
    final gplNotice = await rootBundle.loadString(
      'third_party/GPL-3.0/NOTICE.md',
    );
    final gplLicense = await rootBundle.loadString(
      'third_party/GPL-3.0/LICENSE',
    );
    yield LicenseEntryWithLineBreaks(
      const ['GPL-3.0'],
      'GNU General Public License v3.0（GPL-3.0）\n\n'
      '$gplNotice\n\n'
      '$gplLicense',
    );
  });
  // 边到边系统栏配置无需阻塞首帧调度。
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  // 异步预热新版液态玻璃着色器（Android 上 auto 模式会自动跳过），避免首次切入新版玻璃时冷加载闪烁。
  unawaited(
    modern.LiquidGlassWidgets.initialize(enablePerformanceMonitor: false),
  );
  // Web 端禁用浏览器原生右键/长按菜单，避免遮挡应用内液态玻璃文本选择功能单。
  if (kIsWeb) {
    unawaited(BrowserContextMenu.disableContextMenu());
  }
  runApp(const Bootstrap());
}

class Bootstrap extends StatefulWidget {
  const Bootstrap({super.key});
  @override
  State<Bootstrap> createState() => _BootstrapState();
}

class _BootstrapState extends State<Bootstrap> {
  late Future<AppStore> _opening;
  AppStore? _activeStore;
  String? _requestedProfileId;
  Timer? _widgetRefreshTimer;

  @override
  void initState() {
    super.initState();
    _opening = _loadInitialProfile();
  }

  @override
  void dispose() {
    final manager = ProfileManager.instance;
    manager.removeListener(_onProfileChanged);
    if (manager.waitForDatabaseSwitch == _waitForDatabaseSwitch) {
      manager.waitForDatabaseSwitch = null;
    }
    _widgetRefreshTimer?.cancel();
    final current = _activeStore;
    _activeStore = null;
    if (current != null) {
      unawaited(current.db.close());
      current.dispose();
    }
    super.dispose();
  }

  void _onProfileChanged() {
    final nextId = ProfileManager.instance.activeId;
    if (nextId == _requestedProfileId) return;
    final previousOpening = _opening;
    setState(() {
      _requestedProfileId = nextId;
      _opening = _switchAfter(previousOpening, nextId);
    });
  }

  Future<AppStore> _loadInitialProfile() async {
    final manager = ProfileManager.instance;
    await manager.load();
    if (mounted) {
      manager.addListener(_onProfileChanged);
      manager.waitForDatabaseSwitch = _waitForDatabaseSwitch;
    }
    final profileId = manager.activeId;
    _requestedProfileId = profileId;
    return _open(profileId);
  }

  Future<void> _waitForDatabaseSwitch() async {
    await _opening;
  }

  Future<AppStore> _switchAfter(
    Future<AppStore> opening,
    String profileId,
  ) async {
    // 即使上一个档案打开失败，也允许继续切换。
    await opening.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return _open(profileId);
  }

  Future<AppStore> _open(String profileId) async {
    if (!mounted) throw StateError('资料库页面已退出');
    final previous = _activeStore;
    _activeStore = null;
    if (previous != null) {
      _widgetRefreshTimer?.cancel();
      // 先标记并释放旧 AppStore，阻止在途异步任务继续通知或写入，再关闭底层数据库。
      previous.dispose();
      await previous.db.close();
    }
    if (!mounted) throw StateError('资料库页面已退出');
    final store = AppStore(AppDatabase(null, profileId));
    try {
      await store.initialize();
      if (!mounted) throw StateError('资料库页面已退出');
      _activeStore = store;
      // 今日页复用以下首屏查询。让后台 SQLite Isolate 在构建首帧主题与布局的同时并行取数，
      // 消除首帧渲染后再依次弹出考试计划/学习预算引发的二次跳动；预取失败仍由页面正常处理。
      store.overview().ignore();
      store.decks().ignore();
      store.countsByDeck().ignore();
      store.practiceSession().ignore();
      store.learningPlan().ignore();
      store.examPlans().ignore();
      if (StudyReminders.supported) {
        // 学习提醒的原生通道初始化延后至首帧绘制完成之后，避免与冷启动首帧抢占主线程。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || store.isDisposed || !identical(_activeStore, store)) {
            return;
          }
          unawaited(
            StudyReminders.configure(profileId)
                .catchError((Object error, StackTrace stack) {
                  DiagnosticLog.instance.error('恢复学习提醒', error, stack);
                }),
          );
        });
        store.dataRevision.addListener(() {
          if (!mounted || store.isDisposed) return;
          _widgetRefreshTimer?.cancel();
          _widgetRefreshTimer = Timer(const Duration(milliseconds: 1200), () {
            if (!mounted || store.isDisposed) return;
            unawaited(StudyReminders.refreshWidgets());
          });
        });
      }
      return store;
    } catch (_) {
      store.dispose();
      await store.db.close();
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<AppStore>(
    future: _opening,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.done &&
          snapshot.hasData) {
        return MecardApp(
          key: ValueKey(snapshot.data!.db.profileId),
          store: snapshot.data!,
        );
      }
      // 首帧不再单独初始化一套 MaterialApp、路由和主题。
      if (!snapshot.hasError) {
        final dark =
            MediaQuery.platformBrightnessOf(context) == Brightness.dark;
        return ColoredBox(
          color: dark ? const Color(0xff121318) : const Color(0xfff3f4fa),
          child: const Center(child: StartupIndicator()),
        );
      }
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorSchemeSeed: const Color(0xff5479bc),
        ),
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.folder_off_outlined, size: 48),
                  const SizedBox(height: 16),
                  const Text('资料库暂时无法打开'),
                  const SizedBox(height: 12),
                  SelectableText(
                    '${snapshot.error}',
                    contextMenuBuilder: glassTextContextMenuBuilder,
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () => setState(() {
                      _opening = _open(ProfileManager.instance.activeId);
                    }),
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
