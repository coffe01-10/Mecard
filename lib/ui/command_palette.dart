part of 'app.dart';

bool _isCommandPaletteShortcut(KeyEvent event) {
  final keyboard = HardwareKeyboard.instance;
  return event.logicalKey == LogicalKeyboardKey.keyK &&
      (keyboard.isControlPressed || keyboard.isMetaPressed) &&
      !keyboard.isAltPressed;
}

extension _ShellCommands on _ShellState {
  Future<void> _showCommandPalette() async {
    if (_commandPaletteOpen) return;
    _commandPaletteOpen = true;
    Future<_PaletteEntry?>? closed;
    _PaletteEntry? selected;
    try {
      selected = await showGlassDialog<_PaletteEntry>(
        context: context,
        builder: (dialogContext) {
          closed = ModalRoute.of<_PaletteEntry>(dialogContext)?.completed;
          return _CommandPaletteDialog(
            store: widget.store,
            commands: _paletteCommands(),
            onDeck: (id) =>
                _openLibraryDestination((library) => library.openDeckById(id)),
            onCard: (id) =>
                _push(context, _CardPage(store: widget.store, cardId: id)),
          );
        },
      );
      await closed;
    } finally {
      _commandPaletteOpen = false;
    }
    final entry = selected;
    if (entry != null && mounted && ModalRoute.of(context)?.isCurrent == true) {
      await _action(context, () async => await entry.run());
    }
  }

  void _openLibraryDestination(ValueChanged<_LibraryPageState> open) {
    final library = _libraryKey.currentState;
    if (_index == 1 && library != null) {
      open(library);
      return;
    }
    _select(1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _index != 1 ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final library = _libraryKey.currentState;
      if (library != null) open(library);
    });
  }

  Future<void> _newCardFromShell() => _withCommandDeck(
    '选择新卡所属牌组',
    (deck) => _push(context, _EditorPage(store: widget.store, deck: deck)),
  );

  Future<void> _newCardFromTemplate() async {
    final template = await _showCardTemplateLibrary(context, widget.store);
    if (!mounted || template == null) return;
    await _withCommandDeck(
      '选择新卡所属牌组',
      (deck) => _push(
        context,
        _EditorPage(store: widget.store, deck: deck, initialTemplate: template),
      ),
    );
  }

  Future<void> _practiceFromShell() => _withCommandDeck(
    '选择要练习的牌组',
    (deck) =>
        _push(context, _PracticeSetupPage(store: widget.store, deck: deck)),
  );

  Future<void> _examQuizFromShell() => _withCommandDeck(
    '选择模考牌组',
    (deck) =>
        _push(context, _ExamQuizSetupPage(store: widget.store, deck: deck)),
  );

  Future<void> _withCommandDeck(
    String title,
    Future<void> Function(DeckData) open,
  ) async {
    final decks = await widget.store.decks();
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (decks.isEmpty) {
      _select(1);
      _toast(context, '请先新建牌组');
      return;
    }
    final deck = decks.length == 1
        ? decks.single
        : await showGlassDialog<DeckData>(
            context: context,
            builder: (dialogContext) => GlassAlertDialog(
              title: Text(title),
              content: SizedBox(
                width: 320,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final deck in decks)
                        ListTile(
                          shape: AppShape.all(14),
                          leading: Icon(
                            Icons.layers_outlined,
                            color: Theme.of(dialogContext).colorScheme.primary,
                          ),
                          title: Text(deck.name),
                          subtitle: deck.group.isEmpty
                              ? null
                              : Text(deck.group),
                          onTap: () => Navigator.pop(dialogContext, deck),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [_dialogCloseAction(dialogContext)],
            ),
          );
    if (deck != null && mounted && ModalRoute.of(context)?.isCurrent == true) {
      await open(deck);
    }
  }

  Future<void> _cycleTheme() async {
    final store = widget.store;
    store.updatePreferences((p) {
      p.theme = switch (p.theme) {
        'light' => 'dark',
        'dark' => 'system',
        _ => 'light',
      };
    });
    await store.savePreferences();
  }

  Future<void> _showShortcutHelp() async {
    if (_shortcutHelpOpen) return;
    _shortcutHelpOpen = true;
    try {
      await _showShortcutHelpDialog(context);
    } finally {
      _shortcutHelpOpen = false;
    }
  }

  List<_PaletteEntry> _paletteCommands() => [
    _PaletteEntry(
      icon: Icons.play_arrow_rounded,
      title: '开始今日学习',
      detail: '进入每日复习与新卡队列',
      aliases: 'study review today',
      run: () => _push(context, _StudyPage(store: widget.store)),
    ),
    _PaletteEntry(
      icon: Icons.edit_outlined,
      title: '写一张新卡',
      detail: '在牌组中写卡',
      shortcut: 'N',
      aliases: 'new add write',
      run: _newCardFromShell,
    ),
    _PaletteEntry(
      icon: Icons.dashboard_customize_outlined,
      title: '从模板新建卡片',
      detail: '带入模板正文和建议标签',
      run: _newCardFromTemplate,
    ),
    _PaletteEntry(
      icon: Icons.search_rounded,
      title: '搜索牌组或卡片',
      detail: '打开牌组页搜索框',
      shortcut: '/',
      aliases: 'search find',
      run: () => _openLibraryDestination((library) => library.openSearch()),
    ),
    _PaletteEntry(
      icon: Icons.track_changes_rounded,
      title: '专项练习',
      detail: '选择牌组与练习范围',
      aliases: 'practice exercise',
      run: _practiceFromShell,
    ),
    _PaletteEntry(
      icon: Icons.timer_outlined,
      title: '限时模考',
      detail: '选择牌组，开始自测交卷',
      aliases: '模考 考试 测验 exam quiz',
      run: _examQuizFromShell,
    ),
    _PaletteEntry(
      icon: Icons.filter_alt_outlined,
      title: '筛选牌组',
      detail: '查看和管理筛选牌组',
      aliases: 'filter filtered',
      run: () => _push(context, _FilteredDecksPage(store: widget.store)),
    ),
    _PaletteEntry(
      icon: Icons.file_download_outlined,
      title: '导入卡片',
      detail: '从文本或文件导入',
      aliases: 'import',
      run: () => _push(context, _ImportPage(store: widget.store)),
    ),
    for (final (index, aliases) in [
      'home',
      'decks library',
      'stats statistics',
      'settings preferences',
    ].indexed)
      _PaletteEntry(
        icon: _ShellState.icons[index],
        title: '切到${_ShellState.labels[index]}',
        detail: '主导航',
        shortcut: '${index + 1}',
        aliases: aliases,
        run: () => _select(index),
      ),
    _PaletteEntry(
      icon: Icons.brightness_6_outlined,
      title: '切换外观主题',
      detail: '跟随系统 → 浅色 → 深色',
      aliases: 'theme appearance dark light',
      run: _cycleTheme,
    ),
    _PaletteEntry(
      icon: Icons.keyboard_outlined,
      title: '查看键盘快捷键',
      detail: '打开快捷键速查表',
      shortcut: '?',
      aliases: 'help shortcuts keyboard',
      run: _showShortcutHelp,
    ),
  ];
}

class _PaletteEntry {
  const _PaletteEntry({
    required this.icon,
    required this.title,
    required this.detail,
    required this.run,
    this.aliases = '',
    this.shortcut,
  });

  final IconData icon;
  final String title, detail, aliases;
  final String? shortcut;
  final FutureOr<void> Function() run;

  bool matches(List<String> tokens) {
    final fields = [
      title.toLowerCase(),
      (shortcut == null ? detail : '$detail · $shortcut').toLowerCase(),
      ...aliases.split(' '),
    ];
    return tokens.every(
      (token) => fields.any((field) {
        if (field.contains(token)) return true;
        var offset = 0;
        for (final letter in token.runes) {
          offset = field.indexOf(String.fromCharCode(letter), offset);
          if (offset < 0) return false;
          offset++;
        }
        return true;
      }),
    );
  }
}

class _CommandPaletteDialog extends StatefulWidget {
  const _CommandPaletteDialog({
    required this.store,
    required this.commands,
    required this.onDeck,
    required this.onCard,
  });

  final AppStore store;
  final List<_PaletteEntry> commands;
  final ValueChanged<String> onDeck;
  final Future<void> Function(String) onCard;

  @override
  State<_CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<_CommandPaletteDialog> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  List<_PaletteEntry> _decks = [], _cards = [];
  String _query = '';
  Timer? _searchTimer;
  int _searchRequest = 0, _selected = 0;
  bool _searching = false;
  String? _loadError;
  String? _searchError;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDecks());
  }

  Future<void> _loadDecks() async {
    final onDeck = widget.onDeck;
    try {
      final decks = await widget.store.decks();
      if (!mounted) return;
      setState(
        () => _decks = [
          for (final deck in decks)
            _PaletteEntry(
              icon: Icons.layers_outlined,
              title: deck.name,
              detail: deck.group.isEmpty ? '牌组' : '牌组 · ${deck.group}',
              run: () => onDeck(deck.id),
            ),
        ],
      );
    } catch (error, stack) {
      DiagnosticLog.instance.error('命令面板读取牌组失败', error, stack);
      if (mounted) setState(() => _loadError = '无法加载牌组');
    }
  }

  void _onQueryChanged(String input) {
    final query = input.trim();
    if (query == _query) return;
    _searchTimer?.cancel();
    final request = ++_searchRequest;
    setState(() {
      _query = query;
      _selected = 0;
      _cards = [];
      _searchError = null;
      _searching = query.replaceAll(_whitespacePattern, '').runes.length >= 2;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (_searching) {
      _searchTimer = Timer(const Duration(milliseconds: 160), () {
        unawaited(_loadCards(query, request));
      });
    }
  }

  Future<void> _loadCards(String query, int request) async {
    final onCard = widget.onCard;
    try {
      final hits = await widget.store.searchCards(query, limit: 6);
      if (!mounted || request != _searchRequest) return;
      setState(() {
        _searching = false;
        _cards = [
          for (final hit in hits)
            _PaletteEntry(
              icon: Icons.style_outlined,
              title: _cardTitle(hit.card),
              detail: '卡片 · ${hit.deckNames.join('、')}',
              run: () => onCard(hit.card.id),
            ),
        ];
      });
    } catch (error, stack) {
      if (!mounted || request != _searchRequest) return;
      DiagnosticLog.instance.error('命令面板搜索卡片失败', error, stack);
      setState(() {
        _searching = false;
        _searchError = '无法搜索卡片';
      });
    }
  }

  String _cardTitle(StudyCard card) {
    final preview = _short(card.source);
    return preview.isEmpty ? '卡片详情' : preview;
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  List<_PaletteEntry> get _entries {
    if (_query.isEmpty) return [...widget.commands, ..._decks];
    final tokens = _query.toLowerCase().split(_whitespacePattern);
    return [
      ...widget.commands.where((entry) => entry.matches(tokens)),
      ..._decks.where((entry) => entry.matches(tokens)),
      ..._cards,
    ];
  }

  void _close([_PaletteEntry? entry]) {
    if (ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, entry);
    }
  }

  void _moveSelection(int step, int count, double rowHeight) {
    if (count == 0) return;
    final selected = (_selected + step) % count;
    setState(() => _selected = selected);
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final start = selected * rowHeight;
    final end = start + rowHeight;
    if (start < position.pixels) {
      _scroll.jumpTo(start);
    } else if (end > position.pixels + position.viewportDimension) {
      _scroll.jumpTo(
        math.min(end - position.viewportDimension, position.maxScrollExtent),
      );
    }
  }

  KeyEventResult _handleKey(KeyEvent event, double rowHeight) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape || _isCommandPaletteShortcut(event)) {
      if (event is KeyDownEvent) _close();
      return KeyEventResult.handled;
    }
    final composing = _text.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    switch (key) {
      case LogicalKeyboardKey.arrowDown:
        _moveSelection(1, _entries.length, rowHeight);
      case LogicalKeyboardKey.arrowUp:
        _moveSelection(-1, _entries.length, rowHeight);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (event is KeyDownEvent) {
          final entries = _entries;
          if (entries.isNotEmpty) _close(entries[_selected]);
        }
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    final colors = Theme.of(context).colorScheme;
    final glass = LiquidGlassScope.of(context);
    final searchBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(18),
      borderSide: BorderSide.none,
    );
    final scaler = MediaQuery.textScalerOf(context);
    final rowHeight = scaler.scale(14) * 2.5 + scaler.scale(12) * 1.25 + 12;
    final status =
        _searchError ??
        _loadError ??
        (entries.isNotEmpty
            ? null
            : _searching
            ? '正在搜索卡片…'
            : '没有匹配的命令、牌组或卡片');
    return FocusScope(
      autofocus: true,
      onKeyEvent: (_, event) => _handleKey(event, rowHeight),
      child: GlassAlertDialog(
        title: Row(
          children: [
            const Expanded(child: Text('命令面板')),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: '关闭命令面板',
              style: IconButton.styleFrom(
                shape: const CircleBorder(),
                minimumSize: const Size.square(44),
                backgroundColor: glass
                    ? glassFillOf(colors)
                    : colors.surfaceContainerHighest,
                foregroundColor: colors.onSurface,
              ).merge(glass ? ElasticPress.buttonStyle : null),
              onPressed: _close,
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
        content: SizedBox(
          width: 480,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppFormField(
                  inlineLabel: true,
                  height: 48,
                  TextField(
                    key: const ValueKey('command-palette-search'),
                    controller: _text,
                    autofocus: true,
                    contextMenuBuilder: glassTextContextMenuBuilder,
                    decoration: InputDecoration(
                      hintText: '搜索命令、牌组或卡片',
                      filled: true,
                      fillColor: glass
                          ? glassFillOf(colors)
                          : colors.surfaceContainerHighest.withValues(
                              alpha: .55,
                            ),
                      border: searchBorder,
                      enabledBorder: searchBorder,
                      focusedBorder: searchBorder.copyWith(
                        borderSide: BorderSide(color: colors.primary),
                      ),
                    ),
                    onChanged: _onQueryChanged,
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView.builder(
                    controller: _scroll,
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    itemExtent: rowHeight,
                    itemCount: entries.length + (status == null ? 0 : 1),
                    itemBuilder: (context, index) {
                      if (index == entries.length) {
                        return Center(
                          child: Text(
                            status!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }
                      final entry = entries[index];
                      final selected = index == _selected;
                      final shape = AppShape.all(14);
                      final foreground = selected
                          ? colors.onPrimaryContainer
                          : colors.onSurface;
                      return Semantics(
                        selected: selected,
                        child: Material(
                          color: selected
                              ? colors.primaryContainer.withValues(alpha: .55)
                              : Colors.transparent,
                          shape: shape,
                          child: InkWell(
                            customBorder: shape,
                            onTap: () => _close(entry),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 5,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    entry.icon,
                                    size: 18,
                                    color: colors.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          entry.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: foreground,
                                            fontSize: 14,
                                            height: 1.25,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        Text(
                                          entry.detail,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            height: 1.25,
                                            color: selected
                                                ? foreground
                                                : colors.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (entry.shortcut case final shortcut?) ...[
                                    const SizedBox(width: 8),
                                    _ShortcutBadge(shortcut),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: const [],
      ),
    );
  }
}

class _ShortcutBadge extends StatelessWidget {
  const _ShortcutBadge(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colors.secondaryContainer.withValues(alpha: .65),
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            height: 1.25,
            fontWeight: FontWeight.w600,
            color: colors.onSecondaryContainer,
          ),
        ),
      ),
    );
  }
}

Future<void> _showShortcutHelpDialog(BuildContext context) =>
    showGlassDialog<void>(
      context: context,
      builder: (dialogContext) {
        const groups = {
          '全局导航': {
            'Ctrl / ⌘ + K': '打开或关闭命令面板',
            '1 / 2 / 3 / 4': '今日 / 牌组 / 统计 / 设置',
            '/': '搜索牌组或卡片',
            'N': '写一张新卡',
            '?': '打开快捷键速查表',
            '↑ / ↓、回车、Esc': '在命令面板选择、执行或关闭',
          },
          '学习与筛选练习': {
            '空格 / 回车': '揭晓答案。揭晓后，空格可评分',
            'H': '渐进记忆提示',
            '1 / 2 / 3': '认识 / 模糊 / 忘记',
            '4': '今日学习中标为已掌握',
            'D / R': '开关草稿板 / 重播语音',
            'Z / E': '今日学习中撤销 / 编辑',
            'B / S': '今日学习中搁置 / 暂停',
            '← / →': '在多张卡片详情中切换',
          },
          '写卡编辑器': {
            'Ctrl / ⌘ + S': '保存',
            'Ctrl / ⌘ + 回车': '保存，写新卡时继续写下一张',
            'Ctrl / ⌘ + Z': '撤销正文编辑',
            'Ctrl / ⌘ + Shift + Z、Ctrl + Y': '重做正文编辑',
          },
          '全屏图片预览': {
            '← / →': '上一张 / 下一张',
            'R / F / B': '旋转 / 切换适应模式 / 切换背景',
            '0': '复原视图',
            'Esc': '关闭预览',
          },
        };
        final colors = Theme.of(dialogContext).colorScheme;
        void close() {
          if (ModalRoute.of(dialogContext)?.isCurrent == true) {
            Navigator.pop(dialogContext);
          }
        }

        return CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
          child: Focus(
            autofocus: true,
            child: GlassAlertDialog(
              title: const Text('键盘快捷键速查表'),
              content: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final group in groups.entries) ...[
                        if (group.key != groups.keys.first)
                          const Divider(height: 24),
                        Text(
                          group.key,
                          style: TextStyle(
                            color: colors.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        for (final binding in group.value.entries)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _ShortcutBadge(binding.key),
                                Text(binding.value),
                              ],
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                _dialogCloseAction(
                  dialogContext,
                  label: '关闭',
                  onPressed: close,
                ),
              ],
            ),
          ),
        );
      },
    );
