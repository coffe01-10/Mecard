import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:mime/mime.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart'
    show
        PipelineOwner,
        RenderEditable,
        RenderProxyBox,
        RenderSliver,
        RenderSliverFloatingPersistentHeader,
        FloatingHeaderSnapConfiguration,
        ScrollCacheExtent,
        ScrollDirection;
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;
import 'package:flutter/foundation.dart'
    show ValueListenable, compute, defaultTargetPlatform, kIsWeb, listEquals;

import 'glass/adaptive_controls.dart';
import '../algorithms/fsrs6.dart';
import '../algorithms/fsrs6_optimizer.dart';
import '../algorithms/fsrs6_simulator.dart';
import '../content/card_blocks.dart';
import '../content/card_search.dart';
import '../content/card_variants.dart';
import '../content/external_import.dart';
import '../content/card_syntax.dart';
import '../content/card_templates.dart';
import '../content/image_mask.dart';
import '../content/speech.dart';
import '../content/table_import.dart';
import '../content/card_updates.dart';
import '../content/markdown_import.dart';
import '../content/markdown_media.dart';
import '../content/markdown_sync.dart';
import '../data/anki_import.dart';
import '../data/app_store.dart';
import '../data/app_updater.dart';
import '../data/audio_recorder.dart';
import '../data/deck_export.dart';
import '../data/deck_package.dart';
import '../data/diagnostics.dart';
import '../data/e2ee.dart';
import '../data/import_control.dart';
import '../data/incoming_share.dart';
import '../data/library_health.dart';
import '../data/profile_manager.dart';
import '../data/secure_credentials.dart';
import '../data/statistics_compute.dart';
import '../data/study_reminders.dart';
import '../data/webdav.dart';
import '../data/webdav_sync.dart';
import '../data/file_export.dart' as file_export;
import '../domain/entities.dart';
import '../domain/recall_grade.dart';
import '../domain/statistics.dart';
import '../domain/planning.dart';
import '../storage_names.dart';
import 'adaptive_image.dart';
import 'content_view.dart';
import 'image_mask_editor.dart';
import 'photo_crop_editor.dart';
import 'card_layout.dart';
import 'card_playback.dart';
import 'audio.dart';
import 'scratchpad.dart';
import 'speech_controller.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as modern;

import 'glass/haptics.dart';
import 'glass/liquid_glass.dart';
import 'glass/goo.dart';
import 'glass/dialog.dart';
import 'glass/floating_header.dart';
import 'glass/navigation_dock.dart';
import 'glass/popup.dart';
import 'glass/button_hover.dart';
import 'glass/compat.dart'
    show AppShape, GlassColorScheme, GlassContext, SurfaceLevel;
import 'glass/search_motion.dart';
import 'glass/switch.dart';
import 'glass/text_context_menu.dart';
part 'design.dart';
part 'search_toolbar.dart';
part 'home.dart';
part 'library.dart';
part 'library_search.dart';
part 'deck_settings.dart';
part 'deck_detail.dart';
part 'command_palette.dart';
part 'editor.dart';
part 'editor_history.dart';
part 'editor_dialogs.dart';
part 'editor_templates.dart';
part 'editor_composers.dart';
part 'editor_visual.dart';
part 'import.dart';
part 'study.dart';
part 'settings.dart';
part 'data_maintenance.dart';
part 'library_health.dart';
part 'study_reminders.dart';
part 'webdav.dart';
part 'appearance.dart';
part 'support.dart';
part 'ai_card_help.dart';
part 'practice.dart';
part 'exam_quiz.dart';
part 'learning_settings.dart';
part 'learning_plans.dart';
part 'batch_edit.dart';
part 'card_organization.dart';
part 'syntax_help.dart';
part 'statistics.dart';
part 'statistics_advanced.dart';
part 'onboarding.dart';
part 'knowledge_tools.dart';

SystemUiOverlayStyle _systemBarStyle(Brightness brightness) {
  final icons = brightness == Brightness.dark
      ? Brightness.light
      : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarBrightness: brightness,
    statusBarIconBrightness: icons,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: icons,
    systemNavigationBarContrastEnforced: false,
  );
}

/// 禁用 Android 越界拉伸着色器（StretchEffect 会插入 ImageFilterLayer，
/// 截断滚动容器内所有液态玻璃的背景采集并导致拖动时边框消失）。
class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

/// 资料库打开和今日页首屏共用，避免两次加载时进度圈变形、变色。
class StartupIndicator extends StatelessWidget {
  const StartupIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    return CupertinoActivityIndicator(
      color: dark ? const Color(0xffb0c6f7) : const Color(0xff435e92),
      animating: !MediaQuery.disableAnimationsOf(context),
    );
  }
}

class MecardApp extends StatefulWidget {
  const MecardApp({super.key, required this.store});
  final AppStore store;

  @override
  State<MecardApp> createState() => _MecardAppState();
}

typedef _ThemeCacheKey = ({
  bool dynamicColor,
  int color,
  String colorStyle,
  bool pureBlack,
  String fontFamily,
  ColorScheme? lightDynamic,
  ColorScheme? darkDynamic,
});

class _MecardAppState extends State<MecardApp> {
  late final List<NavigatorObserver> _navigatorObservers = [
    DiagnosticNavigationObserver(),
    CardAudioNavigationObserver(),
  ];
  late Widget _shell = _Shell(store: widget.store);
  _ThemeCacheKey? _lightThemeKey;
  _ThemeCacheKey? _darkThemeKey;
  ThemeData? _lightTheme;
  ThemeData? _darkTheme;

  @override
  void didUpdateWidget(MecardApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      _shell = _Shell(store: widget.store);
      _lightThemeKey = null;
      _darkThemeKey = null;
      _lightTheme = null;
      _darkTheme = null;
    }
  }

  ThemeData _buildTheme(
    Preferences p,
    Brightness brightness,
    ColorScheme? dynamicScheme,
  ) {
    final generated =
        (p.dynamicColor ? dynamicScheme : null) ??
        ColorScheme.fromSeed(
          seedColor: Color(p.color),
          brightness: brightness,
          dynamicSchemeVariant: switch (p.colorStyle) {
            'vibrant' => DynamicSchemeVariant.vibrant,
            'neutral' => DynamicSchemeVariant.neutral,
            _ => DynamicSchemeVariant.tonalSpot,
          },
        );
    final scheme = generated.withGlassSurfaces(pureBlack: p.pureBlack);
    final pageSurface = brightness == Brightness.light
        ? scheme.surfaceContainerLow
        : scheme.surface;
    final cardSurface = brightness == Brightness.light
        ? scheme.surfaceContainerLowest
        : scheme.surfaceContainer;
    return ThemeData(
      useMaterial3: true,
      fontFamily: p.fontFamily == 'system' ? null : p.fontFamily,
      colorScheme: scheme,
      scaffoldBackgroundColor: pageSurface,
      textTheme: Typography.material2021().black.apply(
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
        fontFamily: p.fontFamily == 'system' ? null : p.fontFamily,
      ),
      appBarTheme: AppBarTheme(
        systemOverlayStyle: _systemBarStyle(brightness),
        backgroundColor: pageSurface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: cardSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: cardSurface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 16,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        showDragHandle: true,
        backgroundColor: pageSurface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: .5),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 4,
        backgroundColor: brightness == Brightness.dark
            ? scheme.surfaceContainerHighest
            : scheme.inverseSurface,
        contentTextStyle: TextStyle(
          fontSize: 14,
          height: 1.4,
          color: brightness == Brightness.dark
              ? scheme.onSurface
              : scheme.onInverseSurface,
        ),
        actionTextColor: brightness == Brightness.dark
            ? scheme.primary
            : scheme.inversePrimary,
        shape: const RoundedSuperellipseBorder(
          borderRadius: BorderRadius.all(Radius.circular(18)),
        ),
      ),
    );
  }

  Widget _buildCardReferencePage(String id) =>
      _CardPage(store: widget.store, cardId: id);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: widget.store.appearanceRevision,
    builder: (context, _, _) => DynamicColorBuilder(
      builder: (light, dark) {
        final p = widget.store.preferences;
        final key = (
          dynamicColor: p.dynamicColor,
          color: p.color,
          colorStyle: p.colorStyle,
          pureBlack: p.pureBlack,
          fontFamily: p.fontFamily,
          lightDynamic: p.dynamicColor ? light : null,
          darkDynamic: p.dynamicColor ? dark : null,
        );
        // 固定亮色或暗色主题下仅懒构建当前所需的 HCT 色盘，省去冷启动首帧一半的 ThemeData 生成耗时。
        final themeMode = switch (p.theme) {
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          _ => ThemeMode.system,
        };
        if (themeMode != ThemeMode.dark && _lightThemeKey != key) {
          _lightThemeKey = key;
          _lightTheme = _buildTheme(p, Brightness.light, light);
        }
        if (themeMode != ThemeMode.light && _darkThemeKey != key) {
          _darkThemeKey = key;
          _darkTheme = _buildTheme(p, Brightness.dark, dark);
        }

        return MaterialApp(
          title: 'Mecard',
          scrollBehavior: const _AppScrollBehavior(),
          themeAnimationDuration:
              (p.reduceMotion ||
                  (MediaQuery.maybeOf(context)?.disableAnimations ??
                      WidgetsBinding
                          .instance
                          .platformDispatcher
                          .accessibilityFeatures
                          .disableAnimations))
              ? const Duration(milliseconds: 140)
              : const Duration(milliseconds: 240),
          navigatorObservers: _navigatorObservers,
          debugShowCheckedModeBanner: false,
          theme: _lightTheme ?? _darkTheme,
          darkTheme: _darkTheme,
          themeMode: themeMode,
          home: _shell,
          builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
            value: _systemBarStyle(Theme.of(context).brightness),
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations:
                    p.reduceMotion || MediaQuery.disableAnimationsOf(context),
                textScaler: TextScaler.linear(
                  MediaQuery.textScalerOf(context).scale(1) * p.textScale,
                ),
              ),
              child: AppHapticsScope(
                enabled: p.studyHaptics,
                child: LiquidGlassScope(
                  useModernGlass: p.useModernGlass,
                  dockOpacity: p.dockOpacity,
                  dockBlur: p.dockBlur,
                  enabled: p.liquidGlass != 'none',
                  quality: p.liquidGlass == 'standard'
                      ? LiquidGlassQuality.standard
                      : LiquidGlassQuality.ultra,
                  child: _SmoothLiquidGlassHost(
                    enabled: p.liquidGlass != 'none' && !p.useModernGlass,
                    child: modern.LiquidGlassWidgets.wrap(
                      brightnessResolver: Theme.maybeBrightnessOf,
                      child: CardReferenceScope(
                        pageBuilder: _buildCardReferencePage,
                        child: CardLayoutScope(
                          layout: CardReadingLayout(
                            compact: p.cardLayout != 'spacious',
                          ),
                          child: child!,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _SmoothLiquidGlassHost extends StatefulWidget {
  const _SmoothLiquidGlassHost({required this.enabled, required this.child});
  final bool enabled;
  final Widget child;

  @override
  State<_SmoothLiquidGlassHost> createState() => _SmoothLiquidGlassHostState();
}

/// 切出经典玻璃组件时短暂延迟释放离屏捕获，确保正在淡出的经典玻璃在过渡全程保持真实折射不闪白。
class _SmoothLiquidGlassHostState extends State<_SmoothLiquidGlassHost>
    with SingleTickerProviderStateMixin {
  static const _lingerDuration = Duration(milliseconds: 320);
  late final AnimationController _keepAlive = AnimationController(
    vsync: this,
    duration: _lingerDuration,
    value: widget.enabled ? 1 : 0,
  )..addStatusListener(_handleStatus);

  bool _hostEnabled = false;

  @override
  void initState() {
    super.initState();
    _hostEnabled = widget.enabled;
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        !widget.enabled &&
        _hostEnabled) {
      setState(() => _hostEnabled = false);
    }
  }

  @override
  void didUpdateWidget(_SmoothLiquidGlassHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled == oldWidget.enabled) return;
    if (widget.enabled) {
      _keepAlive.value = 1;
      if (!_hostEnabled) _hostEnabled = true;
    } else if (MediaQuery.disableAnimationsOf(context)) {
      _keepAlive.value = 0;
      _hostEnabled = false;
    } else {
      _keepAlive.reverse(from: 1);
    }
  }

  @override
  void dispose() {
    _keepAlive.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      LiquidGlassHost(enabled: _hostEnabled, child: widget.child);
}

class _Shell extends StatefulWidget {
  const _Shell({required this.store});
  final AppStore store;
  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  final _libraryKey = GlobalKey<_LibraryPageState>();
  int _index = 0;
  int _direction = 1;
  final _visited = <int>{0};
  late String _tabAnimation;
  late bool _floatingNavigation;
  bool _commandPaletteOpen = false;
  bool _shortcutHelpOpen = false;
  StreamSubscription<IncomingSharePayload>? _shareSub;
  void _openLibrary() => _select(1);

  @override
  void initState() {
    super.initState();
    _tabAnimation = widget.store.preferences.tabAnimation;
    _floatingNavigation = widget.store.preferences.floatingNavigation;
    widget.store.appearanceRevision.addListener(_onAppearanceChanged);
    _shareSub = IncomingShareService.instance.stream.listen((payload) {
      if (mounted) unawaited(_handleIncomingShare(payload));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (widget.store.needsDeckOnboarding) {
        await _onboard();
      }
      final initial = await IncomingShareService.instance.takeInitial();
      if (initial != null && mounted) {
        await _handleIncomingShare(initial);
      }
      if (mounted) {
        unawaited(
          WebDavSyncService.tryAutoSync(widget.store, trigger: 'launch'),
        );
      }
    });
  }

  /// 处理来自系统分享菜单、选字菜单或文件打开的外部载荷。
  Future<void> _handleIncomingShare(IncomingSharePayload payload) async {
    if (!mounted) return;
    if (payload.kind == IncomingShareKind.deckFile && payload.bytes != null) {
      await _action(context, () async {
        final name = payload.fileName ?? 'shared.mdeck';
        final isApkg = name.toLowerCase().endsWith('.apkg');
        final external = isApkg
            ? await readApkg(payload.bytes!)
            : decodeDeckPackage(payload.bytes!);
        if (!mounted) return;
        await _push(
          context,
          _ImportPage(
            store: widget.store,
            initialKind: isApkg ? 'anki' : 'package',
            initialExternal: external,
          ),
        );
      });
      return;
    }

    final decks = await widget.store.decks();
    if (!mounted) return;
    DeckData? target;
    if (decks.isEmpty) {
      final created = DeckData(id: newId(), name: '快速收集');
      await widget.store.putDeck(created);
      target = created;
    } else if (decks.length == 1) {
      target = decks.first;
    } else {
      target = await showGlassDialog<DeckData>(
        context: context,
        builder: (dialogContext) => GlassAlertDialog(
          title: const Text('选择收集到哪个牌组'),
          content: SizedBox(
            width: 300,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final d in decks)
                    ListTile(
                      leading: const Icon(Icons.layers_outlined, size: 20),
                      title: Text(d.name),
                      onTap: () => Navigator.pop(dialogContext, d),
                    ),
                ],
              ),
            ),
          ),
          actions: [_dialogCloseAction(dialogContext)],
        ),
      );
    }
    if (target == null || !mounted) return;
    String initialSource;
    if (payload.kind == IncomingShareKind.image && payload.bytes != null) {
      final id = await widget.store.addMedia(
        payload.fileName ?? 'shared_image.png',
        payload.bytes!,
      );
      initialSource = '[Pic#ID/$id#]\n---\n';
    } else {
      initialSource = '${payload.text ?? ''}\n---\n';
    }
    if (!mounted) return;
    await _push(
      context,
      _EditorPage(
        store: widget.store,
        deck: target,
        initialSource: initialSource,
      ),
    );
  }

  @override
  void didUpdateWidget(_Shell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.appearanceRevision.removeListener(_onAppearanceChanged);
      widget.store.appearanceRevision.addListener(_onAppearanceChanged);
      _tabAnimation = widget.store.preferences.tabAnimation;
      _floatingNavigation = widget.store.preferences.floatingNavigation;
    }
  }

  @override
  void dispose() {
    _shareSub?.cancel();
    widget.store.appearanceRevision.removeListener(_onAppearanceChanged);
    super.dispose();
  }

  void _onAppearanceChanged() {
    final nextTabAnim = widget.store.preferences.tabAnimation;
    final nextFloating = widget.store.preferences.floatingNavigation;
    if (nextTabAnim != _tabAnimation || nextFloating != _floatingNavigation) {
      setState(() {
        _tabAnimation = nextTabAnim;
        _floatingNavigation = nextFloating;
      });
    }
  }

  /// 新资料库首次打开时显示欢迎引导；跳过或完成后不再自动弹出。
  Future<void> _onboard() async {
    if (!mounted) return;
    await _push(context, _OnboardingPage(store: widget.store));
    await widget.store.finishDeckOnboarding();
  }

  void _select(int index) {
    if (_index == index) return;
    DiagnosticLog.instance.event('导航', labels[index]);
    setState(() {
      _direction = index > _index ? 1 : -1;
      _index = index;
      _visited.add(index);
    });
  }

  KeyEventResult _handleShellKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || ModalRoute.of(context)?.isCurrent != true) {
      return KeyEventResult.ignored;
    }
    if (_isCommandPaletteShortcut(event)) {
      unawaited(_showCommandPalette());
      return KeyEventResult.handled;
    }

    final keyboard = HardwareKeyboard.instance;
    final focus = FocusManager.instance.primaryFocus?.context;
    if (keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed ||
        focus?.widget is EditableText ||
        focus?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (event.character == '?' ||
        (keyboard.isShiftPressed && key == LogicalKeyboardKey.slash)) {
      unawaited(_showShortcutHelp());
      return KeyEventResult.handled;
    }
    if (keyboard.isShiftPressed) return KeyEventResult.ignored;

    switch (key) {
      case LogicalKeyboardKey.digit1 || LogicalKeyboardKey.numpad1:
        _select(0);
      case LogicalKeyboardKey.digit2 || LogicalKeyboardKey.numpad2:
        _select(1);
      case LogicalKeyboardKey.digit3 || LogicalKeyboardKey.numpad3:
        _select(2);
      case LogicalKeyboardKey.digit4 || LogicalKeyboardKey.numpad4:
        _select(3);
      case LogicalKeyboardKey.slash:
        _openLibraryDestination((library) => library.openSearch());
      case LogicalKeyboardKey.keyN:
        unawaited(_action(context, _newCardFromShell));
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  static const labels = ['今日', '牌组', '统计', '设置'];
  static const icons = [
    Icons.wb_sunny_outlined,
    Icons.layers_outlined,
    Icons.bar_chart_rounded,
    Icons.tune_rounded,
  ];
  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= _tabletWidth;
    final pages = [
      _TodayPage(
        store: widget.store,
        onLibrary: _openLibrary,
        active: _index == 0,
      ),
      _LibraryPage(key: _libraryKey, store: widget.store, active: _index == 1),
      _StatsPage(store: widget.store, active: _index == 2),
      _SettingsPage(store: widget.store),
    ];
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _index != 0) {
          if (_index == 1 &&
              _libraryKey.currentState?.closeSelectedDeck() == true) {
            return;
          }
          _select(0);
        }
      },
      child: FocusScope(
        autofocus: true,
        onKeyEvent: _handleShellKey,
        child: _buildNavigationScaffold(pages, wide),
      ),
    );
  }

  Widget _buildNavigationScaffold(List<Widget> pages, bool wide) =>
      TweenAnimationBuilder<Color?>(
        tween: ColorTween(
          end: _index == 3
              ? _settingsCanvas(Theme.of(context).colorScheme)
              : Theme.of(context).scaffoldBackgroundColor,
        ),
        duration: _duration(context, 300),
        curve: Curves.fastOutSlowIn,
        builder: (context, background, child) =>
            Scaffold(backgroundColor: background, body: child),
        child: Row(
          children: [
            Expanded(
              child: Stack(
                children: [
                  SafeArea(
                    top: false,
                    bottom: false,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        for (final i in _visited)
                          _NavigationPage(
                            key: ValueKey(i),
                            active: _index == i,
                            direction: _direction,
                            axis: wide ? Axis.vertical : Axis.horizontal,
                            animateInitially: i != 0,
                            duration: _duration(context, 300, reducedMs: 160),
                            fade:
                                MediaQuery.disableAnimationsOf(context) ||
                                widget.store.preferences.tabAnimation == 'fade',
                            // 页面随内容一起移动，离场时不透出目标页的底色。
                            child: ColoredBox(
                              color: i == 3
                                  ? _settingsCanvas(
                                      Theme.of(context).colorScheme,
                                    )
                                  : Theme.of(context).scaffoldBackgroundColor,
                              child: pages[i],
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (!wide)
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: widget.store.preferences.floatingNavigation
                          ? NavigationDock(
                              destinations: _navigationDestinations,
                              selectedIndex: _index,
                              onSelected: _select,
                            )
                          : NavigationBar(
                              selectedIndex: _index,
                              onDestinationSelected: _select,
                              destinations: [
                                for (var i = 0; i < labels.length; i++)
                                  NavigationDestination(
                                    icon: Icon(icons[i]),
                                    label: labels[i],
                                  ),
                              ],
                            ),
                    ),
                ],
              ),
            ),
            if (wide)
              SizedBox(
                width: NavigationDock.sideInsetOf(context),
                child: widget.store.preferences.floatingNavigation
                    ? NavigationDock(
                        axis: Axis.vertical,
                        destinations: _navigationDestinations,
                        selectedIndex: _index,
                        onSelected: _select,
                      )
                    : NavigationRail(
                        backgroundColor: Colors.transparent,
                        selectedIndex: _index,
                        onDestinationSelected: _select,
                        labelType: NavigationRailLabelType.all,
                        destinations: [
                          for (var i = 0; i < labels.length; i++)
                            NavigationRailDestination(
                              icon: Icon(icons[i]),
                              label: Text(labels[i]),
                            ),
                        ],
                      ),
              ),
          ],
        ),
      );
}

/// Keep opened tabs mounted so returning never restores a deep scroll position
/// against a shorter, temporary loading layout.
class _NavigationPage extends StatefulWidget {
  const _NavigationPage({
    super.key,
    required this.active,
    required this.direction,
    required this.axis,
    required this.animateInitially,
    required this.duration,
    required this.fade,
    required this.child,
  });
  final bool active, animateInitially, fade;
  final int direction;
  final Axis axis;
  final Duration duration;
  final Widget child;
  @override
  State<_NavigationPage> createState() => _NavigationPageState();
}

class _NavigationPageState extends State<_NavigationPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion;
  late final CurvedAnimation _curve;
  late Tween<Offset> _slide;
  late Tween<double> _opacity;
  late Animation<Offset> _slideAnim;
  late Animation<double> _opacityAnim;
  bool _visible = true;

  Offset _offset(double value) =>
      widget.axis == Axis.vertical ? Offset(0, value) : Offset(value, 0);

  void _bindAnimations() {
    _slideAnim = _slide.animate(_curve);
    _opacityAnim = _opacity.animate(_curve);
  }

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: widget.animateInitially ? 0 : 1,
    )..addStatusListener(_settled);
    _curve = CurvedAnimation(parent: _motion, curve: Curves.fastOutSlowIn);
    _slide = Tween(
      begin: widget.animateInitially
          ? _offset(widget.direction.toDouble())
          : Offset.zero,
      end: Offset.zero,
    );
    _visible = widget.active;
    _opacity = Tween(
      begin: widget.active && !widget.animateInitially ? 1 : 0,
      end: widget.active ? 1 : 0,
    );
    _bindAnimations();
    if (widget.animateInitially) _motion.forward();
  }

  void _settled(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      if (!widget.active) {
        setState(() => _visible = false);
      } else if (!widget.fade) {
        // 滑动切页静止后解除裁切，避免页内贴边玻璃按压放大的投影被硬切。
        setState(() {});
      }
    }
  }

  @override
  void didUpdateWidget(_NavigationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _motion.duration = widget.duration;
    if (oldWidget.axis != widget.axis) {
      // Rotation changes the navigation axis; finish the old movement in place.
      _slide = Tween(begin: Offset.zero, end: Offset.zero);
      _opacity = Tween(
        begin: widget.active ? 1 : 0,
        end: widget.active ? 1 : 0,
      );
      _bindAnimations();
      _motion.value = 1;
      _visible = widget.active;
    } else if (oldWidget.active != widget.active) {
      // Reversing an unfinished switch starts at the currently painted frame.
      final from = _visible
          ? _slide.evaluate(_curve)
          : _offset(widget.direction.toDouble());
      final opacity = _visible ? _opacity.evaluate(_curve) : 0.0;
      _visible = true;
      _slide = Tween(
        begin: from,
        end: widget.active
            ? Offset.zero
            : _offset(-widget.direction.toDouble()),
      );
      _opacity = Tween(begin: opacity, end: widget.active ? 1 : 0);
      _bindAnimations();
      _motion.forward(from: 0);
    } else if (widget.duration == Duration.zero && _motion.isAnimating) {
      _motion.value = 1;
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final transitioned = LiquidGlassFade(
      opacity: widget.fade ? _opacityAnim : const AlwaysStoppedAnimation(1),
      child: SlideTransition(
        position: widget.fade
            ? const AlwaysStoppedAnimation(Offset.zero)
            : _slideAnim,
        child: widget.child,
      ),
    );
    return Offstage(
      offstage: !_visible,
      child: TickerMode(
        enabled: _visible,
        child: ExcludeSemantics(
          excluding: !widget.active,
          child: ExcludeFocus(
            excluding: !widget.active,
            child: IgnorePointer(
              ignoring: !widget.active,
              child: widget.fade
                  ? transitioned
                  : ClipRect(
                      clipBehavior: _motion.isAnimating
                          ? Clip.hardEdge
                          : Clip.none,
                      child: transitioned,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

String _pageName(Widget page) => switch (page) {
  _LearningPlanPage() => '时间与积压恢复',
  _ExamPlanPage() => '考试计划',
  _BatchEditPage() => '用表格修订卡片',
  _ChapterManagerPage() => '管理章节',
  _CardSortPage() => '卡片列表排序',
  _SyntaxHelpPage() => '交互式语法帮助',
  _DeckPage() => '牌组选卡',
  _DeckSettingsPage() => page.deck == null ? '新建牌组' : '牌组设置',
  _DeckAlgorithmPage() => '算法高级设置',
  _ImportPage() => '导入卡片',
  _OnboardingPage() => '首次使用引导',
  _StudyPage() => '每日学习',
  _PracticeSetupPage() => '专项练习设置',
  _PracticePage() => '专项练习',
  _ExamQuizSetupPage() => '限时模考设置',
  _ExamQuizPage() => '限时模考',
  _ExamQuizReviewPage() => '答案复盘',
  _EditorPage() => '卡片编辑',
  _AppearancePage() => '外观与阅读',
  _StudyPrefsPage() => '学习偏好',
  _BackupPage() => '资料与备份',
  _WebDavPage() => 'WebDAV 备份',
  _AboutPage() => '关于',
  _HelpPage() => '帮助与反馈',
  _AiCardHelpPage() => 'AI 制卡说明',
  _InformationPage() => page.title,
  _DiagnosticsPage() => '捕捉日志',
  _StudyReminderPage() => '学习提醒',
  _ReminderTimePage() => '提醒时间',
  _FeedbackPage() => '反馈报告',
  _ => page.runtimeType.toString(),
};

/// 带对称平滑退场曲线的轻位移淡入淡出路由：
/// 避免直接倒放 `easeOutCubic` 导致退场前段停滞、末尾突然闪断。
class _SlideFadeRoute<T> extends PageRoute<T> {
  _SlideFadeRoute({
    required this.page,
    required this.transition,
    required this.reverseTransition,
    required this.reduceMotion,
    super.settings,
  });

  final Widget page;
  final Duration transition;
  final Duration reverseTransition;
  final bool reduceMotion;

  late final CurvedAnimation _curved = CurvedAnimation(
    parent: animation!,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeOutCubic,
  );

  @override
  Duration get transitionDuration => transition;

  @override
  Duration get reverseTransitionDuration => reverseTransition;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => page;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduceMotion || MediaQuery.disableAnimationsOf(context)) {
      return FadeTransition(opacity: _curved, child: child);
    }
    return FadeTransition(
      opacity: _curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(.05, 0),
          end: Offset.zero,
        ).animate(_curved),
        child: child,
      ),
    );
  }
}

Future<void> _push(BuildContext context, Widget page, {bool replace = false}) {
  final navigator = Navigator.of(context);
  final route = _SlideFadeRoute<void>(
    settings: RouteSettings(name: _pageName(page)),
    transition: _duration(context, 280, reducedMs: 160),
    reverseTransition: _duration(context, 260, reducedMs: 150),
    reduceMotion: MediaQuery.disableAnimationsOf(context),
    page: page,
  );
  return replace ? navigator.pushReplacement(route) : navigator.push(route);
}

void _toast(BuildContext context, String text, {SnackBarAction? action}) {
  if (LiquidGlassScope.modernOf(context)) {
    showGlassNotice(context, text, action: action);
    return;
  }
  final compact = MediaQuery.sizeOf(context).width < _tabletWidth;
  // 手机端统一避让底部导航栏与二级页悬浮底栏，避免弹出提示跨页返回后遮挡底部入口。
  final bottom = compact
      ? NavigationDock.insetOf(context) + 12
      : 20 + MediaQuery.paddingOf(context).bottom;
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(text),
      action: action,
      behavior: SnackBarBehavior.floating,
      margin: EdgeInsets.fromLTRB(20, 0, 20, bottom),
    ),
  );
}

Future<void> _action(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (e, stack) {
    DiagnosticLog.instance.error('操作失败', e, stack);
    if (context.mounted) _toast(context, '$e');
  }
}

/// 与牌组、设置项保持一致的容器原地展开转场，供卡片行与延迟构建页面复用。
Future<void> _openExpandPage(
  BuildContext sourceContext, {
  required Widget page,
  required Widget closed,
  BorderRadius closedRadius = const BorderRadius.all(Radius.circular(16)),
}) {
  final navigator = Navigator.maybeOf(sourceContext);
  final box = sourceContext.findRenderObject();
  final navBox = navigator?.context.findRenderObject();
  if (navigator == null ||
      box is! RenderBox ||
      navBox is! RenderBox ||
      !box.attached ||
      !box.hasSize ||
      !navBox.attached) {
    return _push(sourceContext, page);
  }
  final origin = box.localToGlobal(Offset.zero, ancestor: navBox);
  final source = origin & box.size;
  if (source.width <= 0 || source.height <= 0) {
    return _push(sourceContext, page);
  }
  final reduced = MediaQuery.disableAnimationsOf(sourceContext);
  final captured = InheritedTheme.captureAll(sourceContext, closed);
  return navigator.push<void>(
    _RowExpandRoute(
      source: source,
      closedRadius: closedRadius,
      closed: captured,
      page: page,
      transition: _duration(sourceContext, 300, reducedMs: 160),
      reduceMotion: reduced,
    ),
  );
}

/// 统一的玻璃弹窗底部全宽单关闭/取消按钮，适用于点击列表项即完成选择的弹窗。
Widget _dialogCloseAction(
  BuildContext context, {
  String label = '取消',
  VoidCallback? onPressed,
}) {
  final colors = Theme.of(context).colorScheme;
  final glass = LiquidGlassScope.of(context);
  return SizedBox(
    width: double.infinity,
    child: FilledButton.tonal(
      onPressed: onPressed ?? () => Navigator.pop(context),
      style: FilledButton.styleFrom(
        shape: const StadiumBorder(),
        minimumSize: const Size(0, 48),
        backgroundColor: glass ? glassFillOf(colors) : null,
        foregroundColor: colors.onSurface,
      ).merge(glass ? ElasticPress.buttonStyle : null),
      child: Text(label, textAlign: TextAlign.center),
    ),
  );
}

/// 统一的玻璃弹窗底部等宽胶囊双按钮，与关于页更新弹窗、数据清理弹窗视觉一致。
Widget _dialogActions(
  BuildContext context, {
  String cancelLabel = '取消',
  required String confirmLabel,
  required VoidCallback? onCancel,
  required VoidCallback? onConfirm,
  bool destructive = false,
}) {
  final colors = Theme.of(context).colorScheme;
  final glass = LiquidGlassScope.of(context);
  return Row(
    children: [
      Expanded(
        child: FilledButton.tonal(
          onPressed: onCancel,
          style: FilledButton.styleFrom(
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 48),
            backgroundColor: glass ? glassFillOf(colors) : null,
            foregroundColor: colors.onSurface,
          ).merge(glass ? ElasticPress.buttonStyle : null),
          child: Text(cancelLabel, textAlign: TextAlign.center),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: FilledButton(
          onPressed: onConfirm,
          style: FilledButton.styleFrom(
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 48),
            backgroundColor: destructive ? colors.error : null,
            foregroundColor: destructive ? colors.onError : null,
          ).merge(glass ? ElasticPress.buttonStyle : null),
          child: Text(confirmLabel, textAlign: TextAlign.center),
        ),
      ),
    ],
  );
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String detail, {
  String confirmLabel = '确认',
  bool destructive = false,
}) async =>
    await showGlassDialog<bool>(
      context: context,
      builder: (c) => GlassAlertDialog(
        title: Text(title),
        content: Text(detail),
        actions: [
          _dialogActions(
            c,
            confirmLabel: confirmLabel,
            destructive: destructive,
            onCancel: () => Navigator.pop(c, false),
            onConfirm: () => Navigator.pop(c, true),
          ),
        ],
      ),
    ) ??
    false;
Future<String?> _textPrompt(
  BuildContext context,
  String title, {
  String initial = '',
  String hint = '',
}) => showGlassDialog<String>(
  context: context,
  builder: (_) => _TextPromptDialog(title: title, initial: initial, hint: hint),
);

/// 由弹窗自身持有输入控制器，确保退场动画完全结束后再释放。
class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({
    required this.title,
    required this.initial,
    required this.hint,
  });

  final String title;
  final String initial;
  final String hint;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GlassAlertDialog(
      title: Text(widget.title),
      content: AppFormField(
        TextField(
          controller: _ctrl,
          autofocus: true,
          contextMenuBuilder: glassTextContextMenuBuilder,
          decoration: InputDecoration(hintText: widget.hint),
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
      ),
      actions: [
        _dialogActions(
          context,
          confirmLabel: '保存',
          onCancel: () => Navigator.pop(context),
          onConfirm: () => Navigator.pop(context, _ctrl.text.trim()),
        ),
      ],
    );
  }
}

Duration _duration(BuildContext context, int ms, {int? reducedMs}) =>
    context.motionDuration(
      Duration(milliseconds: ms),
      reduced: reducedMs == null ? null : Duration(milliseconds: reducedMs),
    );
final _whitespacePattern = RegExp(r'\s+');

String _short(String source, [int max = 80]) {
  final text = CardSyntaxParser()
      .parse(source)
      .plainText
      .replaceAll(_whitespacePattern, ' ')
      .trim();
  final chars = text.characters;
  return chars.length > max ? '${chars.take(max)}…' : text;
}

String _dateLabel(DateTime? date) =>
    date == null ? '尚未学习' : '${date.month}月${date.day}日';
