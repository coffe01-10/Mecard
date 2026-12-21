part of 'app.dart';

class _EditorPage extends StatefulWidget {
  const _EditorPage({
    required this.store,
    required this.deck,
    this.card,
    this.chapter = '',
    this.initialSource,
    this.initialTemplate,
  });
  final AppStore store;
  final DeckData deck;
  final StudyCard? card;
  final String chapter;
  final String? initialSource;
  final CardTemplate? initialTemplate;
  @override
  State<_EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<_EditorPage> {
  late final _source = TextEditingController(
    text: widget.card?.source ?? widget.initialSource ?? '',
  );
  late final _tags = TextEditingController(
    text: widget.card?.tags.join(', ') ?? '',
  );
  late TextEditingValue _committedTags;
  late String _chapter = widget.card?.chapter ?? widget.chapter;
  bool _preview = false, _saving = false, _ready = false, _saved = false;
  bool _showSavingSpinner = false;
  bool _selfTest = false;
  bool _selfTestRevealed = false;
  final _previewContentKey = GlobalKey<ContentViewState>();
  late bool _visualMode = widget.store.preferences.visualCardEditor;
  bool _restoredDraft = false;
  bool _addingImage = false;
  late bool _alsoCreateReverse =
      widget.card == null &&
      widget.store.preferences.editorHabits.createReverse;
  PhotoEnhancePreset _sessionEnhancePreset = PhotoEnhancePreset.original;
  late String _initialSource = widget.card?.source ?? '';
  late String _initialTags = widget.card?.tags.join(', ') ?? '';
  late String _initialChapter = widget.card?.chapter ?? widget.chapter;
  final _editorFocus = FocusScopeNode();
  final _sourceFocus = FocusNode();
  final _tagsFocus = FocusNode();
  late final _history = _CardEditHistory(_source.value);
  final _historyAvailability = ValueNotifier((undo: false, redo: false));
  bool _applyingHistory = false;
  final _fieldStack = GlobalKey();
  final _moreToolsKey = GlobalKey();
  final _visualKey = GlobalKey<_VisualCardEditorState>();
  InlineToken? _token;
  String? _tokenSource;
  int _tokenOffset = -1;
  String? _issuesSource;
  List<ContentIssue> _issues = const [];
  bool _canReverse = false;
  bool _lastWideOrPreview = false;
  bool _lastHasDraftChanges = false;
  bool _lastCanReverse = false;
  String _previewSource = '';
  Rect? _caret;
  double _fieldTop = 0;
  Timer? _draftTimer;
  Timer? _issuesTimer;
  Timer? _saveSpinnerTimer;
  Future<void> _draftWrite = Future.value();
  String get _key => 'draft:${widget.card?.id ?? widget.deck.id}';
  Map<String, dynamic> get _draftData {
    final value = _history.composingBefore ?? _source.value;
    return {
      'source': value.text,
      'tags': _committedTags.text,
      'chapter': _chapter,
      'cursor': value.selection.baseOffset,
    };
  }

  @override
  void initState() {
    super.initState();
    _committedTags = _tags.value;
    _restoreDraft();
    _source.addListener(_onSourceValueChanged);
    _tags.addListener(_onTagsValueChanged);
    _source.addListener(_track);
    _sourceFocus.addListener(_track);
    _sourceFocus.addListener(_history.endTyping);
  }

  @override
  void didUpdateWidget(_EditorPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.card?.id != widget.card?.id) _resetPreview();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _track();
  }

  /// 光标在公式或图片语法上时，记录语法与光标位置，供悬浮预览定位。
  void _track() {
    if (_visualMode && _token == null) return;
    final s = _source.selection;
    final text = _source.text;
    final canTrack = _sourceFocus.hasFocus && s.isValid && s.isCollapsed;
    final token = canTrack ? inlineTokenAt(text, s.baseOffset) : null;
    if (canTrack) {
      _tokenSource = text;
      _tokenOffset = s.baseOffset;
    } else {
      _tokenSource = null;
      _tokenOffset = -1;
    }
    if (token == null) {
      if (_token != null && mounted) {
        setState(() {
          _token = null;
          _caret = null;
        });
      }
      return;
    }
    _token = token;
    // 新文本布局完成后才能取得光标坐标。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _token == null) return;
      final previousTop = _fieldTop;
      final caret = _caretRect();
      if (caret != _caret || previousTop != _fieldTop) {
        setState(() => _caret = caret);
      }
    });
    if (mounted) setState(() {});
  }

  Rect? _caretRect() {
    final stack = _fieldStack.currentContext?.findRenderObject() as RenderBox?;
    if (stack == null || !stack.attached) return null;
    RenderEditable? editable;
    void visit(RenderObject o) {
      if (editable != null) return;
      if (o is RenderEditable) {
        editable = o;
      } else {
        o.visitChildren(visit);
      }
    }

    stack.visitChildren(visit);
    final e = editable;
    if (e == null || !e.hasSize) return null;
    final offset = _source.selection.baseOffset.clamp(0, _source.text.length);
    final local = e.getLocalRectForCaret(TextPosition(offset: offset));
    final origin = stack.globalToLocal(e.localToGlobal(local.topLeft));
    final rect = origin & local.size;
    _fieldTop = stack.localToGlobal(Offset.zero).dy;
    final visible = Offset.zero & stack.size;
    return visible.contains(rect.center) ? rect : null;
  }

  TextSelection _clampSelection(TextSelection selection) =>
      _clampEditorSelection(selection, _source.text.length);

  Future<void> _restoreDraft() async {
    final draft = await widget.store.setting(_key);
    if (!mounted) return;
    if (draft != null) {
      try {
        final data = decodeObject(draft);
        final sourceText = data['source'];
        final tagsText = data['tags'];
        final chapterText = data['chapter'];
        if (sourceText is String && tagsText is String) {
          _restoredDraft = true;
          _source.text = sourceText;
          _tags.text = tagsText;
          _chapter = chapterText is String ? chapterText : _chapter;
          _source.selection = TextSelection.collapsed(
            offset: ((data['cursor'] as num?)?.toInt() ?? 0).clamp(
              0,
              _source.text.length,
            ),
          );
        } else {
          unawaited(widget.store.clearSetting(_key));
        }
      } catch (_) {
        // 损坏草稿自动清理，防止编辑器永久停留在加载态。
        unawaited(widget.store.clearSetting(_key));
      }
    }
    _history.reset(_source.value);
    setState(() => _ready = true);
    final template = widget.initialTemplate;
    if (template != null) {
      if (_source.text.trim().isEmpty) {
        _applyCardTemplate(template, append: false);
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_useCardTemplate(template));
        });
      }
    }
  }

  bool _computeCanReverse(String currentText) {
    final visual = _visualKey.currentState;
    if (_visualMode &&
        visual != null &&
        identical(visual.syncedSource, currentText)) {
      return visual.hasReversibleSides;
    }
    return _hasReversibleSidesFast(currentText);
  }

  void _refreshParsedHints(String currentText) {
    if (identical(_issuesSource, currentText) || _issuesSource == currentText) {
      return;
    }
    _issuesSource = currentText;
    _canReverse = _computeCanReverse(currentText);
    _issues = _mayHaveSyntaxIssues(currentText)
        ? CardSyntaxParser().parse(currentText).issues
        : const [];
  }

  void _scheduleIssuesCheck() {
    _issuesTimer?.cancel();
    _issuesTimer = Timer(const Duration(milliseconds: 180), () {
      if (!mounted) return;
      final currentText = _source.text;
      if (identical(_issuesSource, currentText) ||
          _issuesSource == currentText) {
        return;
      }
      final prevEmpty = _issues.isEmpty;
      final prevOffset = prevEmpty ? -1 : _issues.first.offset;
      final prevMsg = prevEmpty ? '' : _issues.first.message;
      _refreshParsedHints(currentText);
      final nextEmpty = _issues.isEmpty;
      final changed =
          prevEmpty != nextEmpty ||
          (!nextEmpty &&
              (prevOffset != _issues.first.offset ||
                  prevMsg != _issues.first.message));
      if (changed) setState(() {});
    });
  }

  void _edited() {
    if (!_ready || _saving || _applyingHistory) return;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 500), _writeDraft);
    if (!mounted) return;
    // 窄屏实时写卡单块连续打字时，若外层草稿状态与可反转状态均未变化，
    // 跳过整页 setState 与每键全卡语法解析，仅尾防抖校验语法问题。
    if (_visualMode && !_lastWideOrPreview) {
      final currentText = _source.text;
      final nextDraft = _hasDraftChanges;
      final nextRev = _computeCanReverse(currentText);
      _canReverse = nextRev;
      if (nextDraft == _lastHasDraftChanges && nextRev == _lastCanReverse) {
        _scheduleIssuesCheck();
        return;
      }
    }
    setState(() {});
  }

  void _writeDraft() {
    final fields = _draftData;
    final unchanged =
        fields['source'] == _initialSource &&
        fields['tags'] == _initialTags &&
        fields['chapter'] == _initialChapter;
    final data = jsonEncode(fields);
    _draftWrite = _draftWrite
        .then(
          (_) => unchanged
              ? widget.store.clearSetting(_key)
              : widget.store.setSetting(_key, data),
        )
        .catchError((Object error) {
          if (mounted) _toast(context, '草稿未保存：$error');
        });
  }

  bool get _hasDraftChanges =>
      _restoredDraft ||
      _source.text != _initialSource ||
      _tags.text != _initialTags ||
      _chapter != _initialChapter;

  _CardDraftFields get _draftFields =>
      (tags: _tags.text, chapter: _chapter, restored: _restoredDraft);

  Future<void> _openCardTemplates() async {
    final template = await _showCardTemplateLibrary(
      context,
      widget.store,
      onReadCard: () => (
        source: (_history.composingBefore ?? _source.value).text,
        tags: _cardTagsFromText(_committedTags.text),
      ),
    );
    if (mounted && template != null) await _useCardTemplate(template);
  }

  Future<void> _useCardTemplate(CardTemplate template) async {
    if (!_ready || _saving || _addingImage) return;
    final current = (_history.composingBefore ?? _source.value).text;
    final append = current.trim().isEmpty
        ? false
        : await _chooseCardTemplateInsertion(context);
    if (mounted && !_saving && !_addingImage && append != null) {
      _applyCardTemplate(template, append: append);
    }
  }

  void _applyCardTemplate(CardTemplate template, {required bool append}) {
    _cancelComposition();
    final before = _draftFields;
    final content = applyCardTemplateContent(
      existing: _source.text,
      template: template.content,
      append: append,
    );
    final tags = _cardTagsFromText(before.tags);
    final mergedTags = mergeCardTemplateTags(tags, template.suggestedTags);
    final addedTags = mergedTags.skip(tags.length).toList();
    final after = (
      tags: addedTags.isEmpty ? before.tags : mergedTags.join(', '),
      chapter: before.chapter,
      restored: before.restored,
    );
    if (content == _source.text && before == after) return;
    if (_editorFocus.focusedChild == _tagsFocus) {
      _editorFocus.requestScopeFocus();
    }
    final value = TextEditingValue(
      text: content,
      selection: TextSelection.collapsed(offset: content.length),
    );
    _history.record(
      value,
      draft: addedTags.isEmpty
          ? null
          : (before: before, after: after, addedTags: addedTags),
    );
    _applyEditorSnapshot(value, draft: after, keepVisualEditing: _visualMode);
    _notifyHistoryAvailability();
  }

  bool get _canUseHistory =>
      _ready &&
      !_saving &&
      !_addingImage &&
      (!_preview || MediaQuery.sizeOf(context).width >= _splitWidth);

  void _notifyHistoryAvailability() {
    _historyAvailability.value = (
      undo: _history.canUndo,
      redo: _history.canRedo,
    );
  }

  void _onSourceValueChanged() {
    if (!_ready || _applyingHistory) return;
    final value = _source.value;
    _history.record(
      value,
      typingTarget: _source,
      composing: !value.composing.isCollapsed,
    );
    _notifyHistoryAvailability();
    _edited();
  }

  void _onTagsValueChanged() {
    if (!_tags.value.composing.isCollapsed) return;
    _committedTags = _tags.value;
    _edited();
  }

  void _cancelComposition() {
    final before = _history.composingBefore;
    if (before != null) _source.value = before;
    _visualKey.currentState?.cancelComposition();
    if (!_tags.value.composing.isCollapsed) _tags.value = _committedTags;
  }

  void _writeSource(
    TextEditingValue value, {
    _VisualTextEdit? visual,
    bool syncVisual = false,
  }) {
    if (_ready) {
      _history.record(value, typingTarget: visual?.blockId, visual: visual);
      _notifyHistoryAvailability();
    }
    _applyEditorSnapshot(value, syncVisual: syncVisual);
  }

  void _applyEditorSnapshot(
    TextEditingValue value, {
    bool syncVisual = true,
    bool keepVisualEditing = false,
    _VisualTextEdit? visual,
    bool redo = false,
    _CardDraftFields? draft,
  }) {
    _applyingHistory = true;
    try {
      _source.value = _editorSnapshot(value);
      if (draft != null) {
        if (_tags.text != draft.tags) _tags.text = draft.tags;
        _chapter = draft.chapter;
        _restoredDraft = draft.restored;
      }
      if (syncVisual) {
        _visualKey.currentState?.syncFromExternalSource(
          _source.text,
          keepEditing: keepVisualEditing,
          edit: visual,
          redo: redo,
        );
      }
    } finally {
      _applyingHistory = false;
    }
    _edited();
  }

  void _undo() => _moveHistory(redo: false);

  void _redo() => _moveHistory(redo: true);

  Widget _historyButton({required bool redo, required ButtonStyle style}) {
    return ValueListenableBuilder(
      valueListenable: _historyAvailability,
      builder: (context, availability, _) => TextFieldTapRegion(
        child: IconButton(
          tooltip: redo ? '重做' : '撤销',
          style: style,
          onPressed:
              _canUseHistory && (redo ? availability.redo : availability.undo)
              ? (redo ? _redo : _undo)
              : null,
          icon: redo
              ? const Icon(Icons.redo_rounded)
              : const Icon(Icons.undo_rounded),
        ),
      ),
    );
  }

  void _moveHistory({required bool redo}) {
    if (!_canUseHistory) return;
    _cancelComposition();
    final step = redo ? _history.redo() : _history.undo();
    if (step == null) return;
    AppHaptics.selection(context);
    final change = step.draft;
    _CardDraftFields? draft;
    if (change != null) {
      final expected = redo ? change.before : change.after;
      final target = redo ? change.after : change.before;
      draft = (
        tags: _historyTags(expected.tags, target.tags, change.addedTags, redo),
        chapter: _chapter == expected.chapter ? target.chapter : _chapter,
        restored: target.restored,
      );
    }
    _applyEditorSnapshot(
      redo ? step.after : step.before,
      keepVisualEditing: _visualMode && step.draft == null,
      visual: step.visual,
      redo: redo,
      draft: draft,
    );
    _notifyHistoryAvailability();
    if (step.draft != null) setState(() {});
  }

  String _historyTags(
    String expected,
    String target,
    List<String> addedTags,
    bool redo,
  ) {
    final current = _tags.text;
    if (current == expected) return target;
    if (addedTags.isEmpty) return current;

    final tags = _cardTagsFromText(current);
    final updated = redo
        ? mergeCardTemplateTags(tags, addedTags)
        : tags.where((tag) => !addedTags.contains(tag)).toList();
    return listEquals(tags, updated) ? current : updated.join(', ');
  }

  KeyEventResult _handleEditorKey(FocusNode _, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (!(keyboard.isControlPressed || keyboard.isMetaPressed) ||
        keyboard.isAltPressed ||
        event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final shift = keyboard.isShiftPressed;
    if (key == LogicalKeyboardKey.keyZ ||
        (key == LogicalKeyboardKey.keyY &&
            keyboard.isControlPressed &&
            !shift)) {
      if (_tagsFocus.hasFocus) return KeyEventResult.ignored;
      // 正文快捷键在页内消费，避免继续传给文本框各自的默认撤销动作。
      if (event is KeyDownEvent) {
        if (shift || key == LogicalKeyboardKey.keyY) {
          _redo();
        } else {
          _undo();
        }
      }
      return KeyEventResult.handled;
    }
    final enter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    if (shift || (!enter && key != LogicalKeyboardKey.keyS)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      unawaited(_save(continueWriting: enter && widget.card == null));
    }
    return KeyEventResult.handled;
  }

  Future<void> _discardDraft() async {
    if (_saving || _addingImage || !_ready) return;
    _cancelComposition();
    final previousDraft = _draftFields;
    setState(() => _saving = true);
    _draftTimer?.cancel();
    try {
      // 先等排队中的自动保存完成，避免删除后又写回草稿。
      await _draftWrite;
      await widget.store.clearSetting(_key);
      if (!mounted) return;
      final resetDraft = (
        tags: _initialTags,
        chapter: _initialChapter,
        restored: false,
      );
      final value = TextEditingValue(text: _initialSource);
      final discarded = _history.record(
        value,
        draft: (before: previousDraft, after: resetDraft, addedTags: const []),
      );
      _applyEditorSnapshot(value, draft: resetDraft);
      setState(() => _preview = false);
      _notifyHistoryAvailability();
      _toast(
        context,
        '已放弃草稿',
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            if (mounted && identical(_history.lastUndo, discarded)) _undo();
          },
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    _issuesTimer?.cancel();
    _saveSpinnerTimer?.cancel();
    _source.removeListener(_onSourceValueChanged);
    _source.removeListener(_track);
    _tags.removeListener(_onTagsValueChanged);
    _editorFocus.dispose();
    _sourceFocus.dispose();
    _tagsFocus.dispose();
    _historyAvailability.dispose();
    _source.dispose();
    _tags.dispose();
    super.dispose();
  }

  EditorHabits get _editorHabits => widget.store.preferences.editorHabits;

  PhotoCropHabit get _photoCropHabit => PhotoCropHabit.fromCodes(
    mode: _editorHabits.photoCropMode,
    aspect: _editorHabits.photoCropAspect,
    preset: _sessionEnhancePreset,
  );

  void _updateEditorHabits(EditorHabits Function(EditorHabits) update) {
    final current = _editorHabits;
    final next = update(current);
    if (next == current) return;
    widget.store.updatePreferences((p) => p.editorHabits = next);
    unawaited(widget.store.savePreferences());
  }

  void _rememberPhotoCropHabit(PhotoCropHabit habit) {
    _sessionEnhancePreset = habit.preset;
    _updateEditorHabits(
      (h) => h.copyWith(
        photoCropMode: habit.modeCode,
        photoCropAspect: habit.aspectCode,
      ),
    );
  }

  void _setVisualMode(bool next) {
    if (_saving || _addingImage || _visualMode == next) return;
    _cancelComposition();
    _history.endTyping();
    _editorFocus.requestScopeFocus();
    setState(() => _visualMode = next);
    widget.store.updatePreferences((p) => p.visualCardEditor = next);
    unawaited(widget.store.savePreferences());
    if (next) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _visualKey.currentState?.syncFromExternalSource(_source.text);
        }
      });
    }
  }

  void _onVisualSourceChanged(String nextSource, {_VisualTextEdit? edit}) {
    if (_source.text == nextSource) {
      if (edit == null) _history.endTyping();
      return;
    }
    _writeSource(TextEditingValue(text: nextSource), visual: edit);
  }

  Future<String?> _withPickedImages(
    String source,
    Future<String?> Function(List<({String name, Uint8List bytes})>)
    useImages, {
    bool allowMultiple = false,
  }) async {
    if (_addingImage || _saving || !_ready) return null;
    setState(() => _addingImage = true);
    _sourceFocus.unfocus();
    var pending = false;
    try {
      String name;
      Uint8List? bytes;
      if (source == 'camera') {
        _draftTimer?.cancel();
        await _draftWrite;
        // Force a draft even when the editor is empty: a returned camera shot
        // still needs its deck/chapter context after Android restarts the app.
        await widget.store.setSetting(_key, jsonEncode(_draftData));
        await widget.store.setSetting('cameraDraft', _key);
        pending = true;
        final file = await ImagePicker().pickImage(
          source: ImageSource.camera,
          requestFullMetadata: false,
        );
        if (file == null) {
          _writeDraft();
          await _draftWrite;
          return null;
        }
        name = file.name;
        final rawBytes = await file.readAsBytes();
        if (!mounted) return null;
        // 拍完照片后先进入液态玻璃裁切与透视矫正编辑器；取消则不写入媒体库。
        final editedBytes = await showPhotoCropEditor(
          context,
          imageBytes: rawBytes,
          title: '优化拍照',
          initialHabit: _photoCropHabit,
          onHabitChanged: _rememberPhotoCropHabit,
        );
        if (editedBytes == null || !mounted) {
          _writeDraft();
          await _draftWrite;
          return null;
        }
        bytes = editedBytes;
        if (!identical(editedBytes, rawBytes)) {
          final dot = name.lastIndexOf('.');
          name = dot > 0 ? '${name.substring(0, dot)}.png' : '$name.png';
        }
      } else if (source == 'clipboard') {
        try {
          bytes = await Pasteboard.image;
        } catch (error, stack) {
          DiagnosticLog.instance.error('读取剪贴板图片', error, stack);
          throw const FormatException('无法读取剪贴板图片，请允许访问剪贴板，或改用文件插入。');
        }
        if (bytes == null) {
          throw const FormatException('剪贴板中没有可粘贴的图片');
        }
        final mime = lookupMimeType('', headerBytes: bytes);
        name = 'clipboard.${mime == null ? 'png' : extensionFromMime(mime)}';
      } else {
        final streamFiles = allowMultiple && !kIsWeb;
        final result = await FilePicker.platform.pickFiles(
          type: FileType.image,
          withData: !streamFiles,
          withReadStream: streamFiles,
          allowMultiple: allowMultiple,
          readSequential: allowMultiple,
        );
        if (result == null || !mounted) return null;
        final images = <({String name, Uint8List bytes})>[];
        for (final file in result.files) {
          try {
            var data = file.bytes;
            final stream = file.readStream;
            if (data == null && stream != null) {
              final buffer = BytesBuilder(copy: false);
              await for (final chunk in stream) {
                buffer.add(chunk);
              }
              data = buffer.takeBytes();
            }
            if (!mounted) return null;
            if (data != null && probeImageSize(data) != null) {
              images.add((name: file.name, bytes: data));
            }
          } catch (_) {
            if (!mounted) return null;
          }
        }
        final skipped = result.files.length - images.length;
        if (images.isEmpty) {
          _toast(context, '没有可插入的图片，所选文件无法读取或识别');
          return null;
        }
        if (skipped > 0) _toast(context, '已跳过 $skipped 张无法读取或识别的图片');
        return await useImages(images);
      }
      if (!mounted) return null;
      return await useImages([(name: name, bytes: bytes)]);
    } on PlatformException catch (error) {
      throw FormatException(
        '无法读取图片，请检查相机或剪贴板权限：${error.message ?? error.code}',
      );
    } finally {
      if (pending) await widget.store.clearSetting('cameraDraft');
      if (mounted) setState(() => _addingImage = false);
    }
  }

  void _swapSides() {
    final swapped = reverseCardSource(_source.text);
    if (swapped == null) return;
    _writeSource(TextEditingValue(text: swapped), syncVisual: true);
  }

  void _resetPreview({bool selfTest = false}) {
    _selfTest = selfTest;
    _selfTestRevealed = false;
    _previewContentKey.currentState?.resetInteractiveState();
  }

  void _revealPreview() {
    if (!_selfTest || _selfTestRevealed) return;
    final content = _previewContentKey.currentState;
    content?.submitChoices(allowIncomplete: true);
    content?.submitMatches(allowIncomplete: true);
    content?.evaluateQuestionTypes();
    setState(() => _selfTestRevealed = true);
  }

  Widget _previewPerspective() => _PreviewPerspectiveBar(
    selfTest: _selfTest,
    revealed: _selfTestRevealed,
    onModeChanged: (selfTest) {
      if (_selfTest != selfTest) {
        setState(() => _resetPreview(selfTest: selfTest));
      }
    },
    onReveal: _revealPreview,
    onReset: () => setState(() => _resetPreview(selfTest: true)),
  );

  Future<void> _save({bool continueWriting = false}) async {
    if (_saving || _saved || _addingImage || !_ready) return;
    // 快捷键可能早于输入法提交。恢复组合前的值，避免落库的正文或标签带上候选文本。
    _cancelComposition();
    final source = _source.text;
    if (source.trim().isEmpty) {
      _toast(context, '先写下一点内容');
      return;
    }
    setState(() {
      _saving = true;
      _showSavingSpinner = false;
    });
    _draftTimer?.cancel();
    _saveSpinnerTimer?.cancel();
    // 本地写库大多在几毫秒内完成：仅耗时超过 160ms 时再显露进度环，避免按钮文字瞬间跳闪。
    _saveSpinnerTimer = Timer(const Duration(milliseconds: 160), () {
      if (mounted && _saving && !_saved) {
        setState(() => _showSavingSpinner = true);
      }
    });
    final values = {
      'source': source,
      'tags': _cardTagsFromText(_tags.text),
      'chapter': _chapter,
    };
    try {
      await _draftWrite;
      final card = widget.card == null
          ? StudyCard.fromJson({
              ...StudyCard(
                id: newId(),
                deckId: widget.deck.id,
                source: source,
              ).toJson(),
              ...values,
            })
          : widget.card!.withValues(values);
      await widget.store.putCard(card, touchUpdatedAt: true, pruneMedia: true);
      var createdReverse = 0;
      if (widget.card == null && _alsoCreateReverse) {
        createdReverse = await widget.store.createReverseCards([card.id]);
      }
      await widget.store.clearSetting(_key);
      _saveSpinnerTimer?.cancel();
      if (mounted) {
        if (continueWriting) {
          AppHaptics.light(context);
          const empty = TextEditingValue.empty;
          _applyEditorSnapshot(empty);
          _history.reset(empty);
          _notifyHistoryAvailability();
          setState(() {
            _initialSource = '';
            _initialTags = _tags.text;
            _initialChapter = _chapter;
            _restoredDraft = false;
            _preview = false;
            _resetPreview();
            _saving = false;
            _showSavingSpinner = false;
          });
          if (_visualMode) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _visualKey.currentState?.focusFirstFrontBlock();
            });
          } else {
            _sourceFocus.requestFocus();
          }
          _toast(
            context,
            createdReverse > 0 ? '已保存并生成反向卡，可以继续写下一张' : '已保存，可以继续写下一张',
          );
          return;
        }
        final reduced = MediaQuery.disableAnimationsOf(context);
        AppHaptics.light(context);
        // 保持“已保存”对勾态直至退场动画结束，不再先切回“保存”造成闪烁，
        // 同时给短暂写库留出流畅的确认过渡节拍，避免点击后页面突兀消失。
        setState(() {
          _saved = true;
          _saving = false;
          _showSavingSpinner = false;
        });
        FocusManager.instance.primaryFocus?.unfocus();
        if (createdReverse > 0) {
          _toast(context, '已保存卡片并同时生成反向卡');
        }
        await Future<void>.delayed(Duration(milliseconds: reduced ? 120 : 240));
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
          Navigator.pop(context);
        }
      }
    } catch (e, stack) {
      _saveSpinnerTimer?.cancel();
      DiagnosticLog.instance.error('保存卡片', e, stack);
      if (mounted) {
        setState(() {
          _saving = false;
          _showSavingSpinner = false;
        });
        _toast(context, '$e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= _splitWidth;
    final layout = CardReadingLayout.of(context, widget.store.preferences);
    final currentText = _source.text;
    _refreshParsedHints(currentText);
    final issues = _issues;
    final canReverse = _canReverse;
    _lastWideOrPreview = wide || _preview;
    _lastHasDraftChanges = _hasDraftChanges;
    _lastCanReverse = canReverse;
    // 窄屏编辑态冻结离屏预览源码，切到预览或进入宽屏分栏时立即同步最新正文。
    if (wide || _preview) {
      _previewSource = currentText;
    }
    final previewSource = _previewSource;
    final preview = SingleChildScrollView(
      padding: layout.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: _previewPerspective(),
          ),
          const SizedBox(height: 10),
          ReadingCardSurface(
            layout: layout,
            child: previewSource.isEmpty
                ? const Text('写下内容后，预览会出现在这里。')
                : ContentView(
                    key: _previewContentKey,
                    source: previewSource,
                    store: widget.store,
                    revealed: !_selfTest || _selfTestRevealed,
                    onTypeSubmitted: _selfTest && !_selfTestRevealed
                        ? _revealPreview
                        : null,
                    replaceImages: true,
                    compact: layout.compact,
                  ),
          ),
        ],
      ),
    );
    final sourceEditor = Column(
      key: const ValueKey('source-editor'),
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: LayoutBuilder(
              builder: (context, box) => Stack(
                key: _fieldStack,
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: TextField(
                      controller: _source,
                      readOnly: _saving || _addingImage,
                      contentInsertionConfiguration: ContentInsertionConfiguration(
                        allowedMimeTypes: const ['image/*'],
                        onContentInserted: (content) => _action(context, () async {
                          if (_saving || _addingImage || !_ready) return;
                          if (!content.hasData) {
                            throw const FormatException(
                              '输入法未提供图片数据，请使用更多工具中的“粘贴剪贴板图片”',
                            );
                          }
                          setState(() => _addingImage = true);
                          try {
                            final selection = _source.selection;
                            final id = await widget.store.addMedia(
                              'keyboard.${extensionFromMime(content.mimeType)}',
                              content.data!,
                            );
                            if (!mounted) return;
                            _source.selection = _clampSelection(selection);
                            _insertExample('[Pic#ID/$id#]');
                          } finally {
                            if (mounted) setState(() => _addingImage = false);
                          }
                        }),
                      ),
                      contextMenuBuilder: (context, editable) =>
                          GlassTextContextMenu.editableText(
                            editableTextState: editable,
                            extraItems: [
                              GlassTextContextMenuItem(
                                label: '粘贴图片',
                                icon: Icons.image_outlined,
                                onPressed: () {
                                  editable.hideToolbar();
                                  _action(context, () async {
                                    await _image('clipboard');
                                  });
                                },
                              ),
                            ],
                          ),
                      focusNode: _sourceFocus,
                      expands: true,
                      minLines: null,
                      maxLines: null,
                      textAlignVertical: TextAlignVertical.top,
                      keyboardType: TextInputType.multiline,
                      style: const TextStyle(fontSize: 16, height: 1.8),
                      decoration: const InputDecoration(
                        hoverColor: Colors.transparent,
                        focusColor: Colors.transparent,
                        hintText: '[P#H1#知识点标题]\n你想记住的问题是什么？\n---\n在这里写下答案。',
                      ),
                    ),
                  ),
                  _inlineBubble(box),
                ],
              ),
            ),
          ),
        ),
        if (issues.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              '第 ${'\n'.allMatches(_source.text.substring(0, math.min(issues.first.offset, _source.text.length))).length + 1} 行：${issues.first.message}',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
      ],
    );

    final visualEditor = KeyedSubtree(
      key: const ValueKey('visual-editor'),
      child: _VisualCardEditor(
        key: _visualKey,
        store: widget.store,
        source: _source.text,
        readOnly: _saving || _addingImage,
        onSourceChanged: _onVisualSourceChanged,
        onTypingBoundary: _history.endTyping,
        onEditBlock: _editVisualBlock,
        onCropImage: _cropVisualImage,
        onAddMaskToImage: _editVisualImageMask,
        onToolbarStateChanged: () {
          if (mounted) setState(() {});
        },
      ),
    );

    final screenWidth = MediaQuery.sizeOf(context).width;
    final narrow = screenWidth < 380;
    final title = Text(
      widget.card == null ? '写一张新卡' : '编辑卡片',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final editor = Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: AppFormField(
                  inlineLabel: true,
                  height: 44,
                  TextField(
                    controller: _tags,
                    focusNode: _tagsFocus,
                    readOnly: _saving || _addingImage,
                    contextMenuBuilder: glassTextContextMenuBuilder,
                    decoration: const InputDecoration(
                      labelText: '标签',
                      hintText: '用逗号分隔',
                      isDense: true,
                      hoverColor: Colors.transparent,
                      focusColor: Colors.transparent,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: math.min(152, screenWidth * .38),
                child: _ActionMenu<String>(
                  tooltip: '选择章节',
                  compact: narrow,
                  selected: _chapter,
                  options: {
                    for (final chapter in {
                      '',
                      ...widget.deck.chapters,
                      _chapter,
                    })
                      chapter: chapter.isEmpty ? '未分类' : chapter,
                  },
                  onSelected: (chapter) {
                    setState(() => _chapter = chapter);
                    _edited();
                  },
                  child: Row(
                    children: [
                      Expanded(
                        child: PopupValueText(
                          _chapter.isEmpty ? '未分类' : _chapter,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(Icons.unfold_more_rounded, size: 18),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _ContentTransition(
            child: _visualMode ? visualEditor : sourceEditor,
          ),
        ),
      ],
    );
    final textScaler = MediaQuery.textScalerOf(context);
    final minHeight = (narrow ? 256.0 : 320.0) + textScaler.scale(16) * 5;
    final canDiscard = _ready && !_saving && _hasDraftChanges;
    final modePill = _EditorModePill(
      visualMode: _visualMode,
      onChanged: _setVisualMode,
    );
    final syntaxLink = _SettingsPageLink(
      page: _buildSyntaxHelpPage(),
      radius: BorderRadius.circular(10),
      surface: false,
      builder: (open) => InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: open,
        child: const _Pill('卡片语法', icon: Icons.code_rounded),
      ),
    );
    final templateDisabled = _saving || _addingImage || !_ready;
    final templateLink = Tooltip(
      message: '卡片模板库',
      child: Opacity(
        opacity: templateDisabled ? .45 : 1,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: templateDisabled ? null : _openCardTemplates,
          child: const _Pill('模板', icon: Icons.dashboard_customize_outlined),
        ),
      ),
    );
    final draftStatus = Expanded(
      child: Text(
        _restoredDraft ? '已恢复草稿' : '自动保存',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11.5,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
    final discardBtn = _DiscardDraftPill(
      enabled: canDiscard,
      onTap: canDiscard ? () => _action(context, _discardDraft) : null,
    );
    // 常规字号保持紧凑单行；含模板胶囊后在较窄屏或大字号下自动折成两行，避免挤截状态文字。
    final singleLineMinWidth = textScaler.scale(246) + 116;
    final narrowHeader = (screenWidth - 40) < singleLineMinWidth;

    // 提前在 LayoutBuilder 外构造稳定主体子树，避免软键盘弹起期间视口高度逐帧变化时
    // 重建顶栏、语法帮助页、图形写卡画布与底部按钮。
    final editorShell = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
          child: narrowHeader
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [modePill, syntaxLink, templateLink],
                    ),
                    const SizedBox(height: 6),
                    Row(children: [draftStatus, discardBtn]),
                  ],
                )
              : Row(
                  children: [
                    modePill,
                    const SizedBox(width: 6),
                    syntaxLink,
                    const SizedBox(width: 6),
                    templateLink,
                    const SizedBox(width: 8),
                    draftStatus,
                    const SizedBox(width: 6),
                    discardBtn,
                  ],
                ),
        ),
        Expanded(
          child: !_ready
              ? const Center(child: AppProgress(CircularProgressIndicator()))
              : wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: editor),
                    const VerticalDivider(width: 1),
                    Expanded(child: preview),
                  ],
                )
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    for (final showingPreview in [false, true])
                      _NavigationPage(
                        key: ValueKey(showingPreview),
                        active: _preview == showingPreview,
                        direction: _preview ? 1 : -1,
                        axis: Axis.horizontal,
                        animateInitially: false,
                        duration: _duration(context, 240),
                        fade: true,
                        child: showingPreview ? preview : editor,
                      ),
                  ],
                ),
        ),
        if (widget.card == null) ...[
          _Reveal(
            visible: canReverse,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 20, 6),
              child: Row(
                children: [
                  Icon(
                    Icons.swap_horiz_rounded,
                    size: 16,
                    color: _alsoCreateReverse
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '同步生成反向卡',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: _alsoCreateReverse
                            ? Theme.of(context).colorScheme.onSurface
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Transform.scale(
                    scale: LiquidGlassScope.modernOf(context) ? 1 : .78,
                    alignment: Alignment.centerRight,
                    child: CommonSwitch(
                      value: _alsoCreateReverse,
                      semanticLabel: '同步生成反向卡',
                      onChanged: (v) {
                        setState(() => _alsoCreateReverse = v);
                        _updateEditorHabits(
                          (h) => h.copyWith(createReverse: v),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _saving || _addingImage || !_ready
                    ? null
                    : () => _save(continueWriting: true),
                icon: const Icon(Icons.post_add_rounded),
                label: const Text('保存并继续下一张'),
              ),
            ),
          ),
        ],
      ],
    );

    final page = PopScope(
      canPop: !_saving && !_addingImage,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _ready && !_saved && !_saving) {
          _draftTimer?.cancel();
          _writeDraft();
        }
      },
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          clipBehavior: Clip.none,
          titleSpacing: screenWidth < 430 ? 4 : null,
          forceMaterialTransparency: true,
          elevation: 0,
          scrolledUnderElevation: 0,
          flexibleSpace: FloatingHeader(
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            overhang: 16,
            child: const SizedBox.expand(),
          ),
          leading: _appearanceBack(context),
          title: screenWidth < 430
              ? FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: title,
                )
              : title,
          actions: [
            Builder(
              builder: (context) {
                final phoneBar = screenWidth < 430;
                final iconW = narrow ? 34.0 : (phoneBar ? 36.0 : 40.0);
                final topIconStyle = IconButton.styleFrom(
                  fixedSize: Size(iconW, 44),
                  minimumSize: Size(iconW, 44),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                );
                return _GlassToolbar(
                  children: [
                    _historyButton(redo: false, style: topIconStyle),
                    _historyButton(redo: true, style: topIconStyle),
                    if (!wide)
                      IconButton(
                        tooltip: _preview ? '返回编辑' : '预览卡片',
                        style: topIconStyle,
                        onPressed: () {
                          _editorFocus.requestScopeFocus();
                          setState(() => _preview = !_preview);
                        },
                        icon: Icon(
                          _preview
                              ? Icons.edit_outlined
                              : Icons.visibility_outlined,
                        ),
                      ),
                    TextButton(
                      style:
                          TextButton.styleFrom(
                            minimumSize: Size(phoneBar ? 46 : 52, 44),
                            maximumSize: const Size(double.infinity, 44),
                            padding: EdgeInsets.symmetric(
                              horizontal: phoneBar ? 10 : 14,
                            ),
                            foregroundColor: _saved
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(context).colorScheme.onSurface,
                            disabledForegroundColor: _saved
                                ? Theme.of(context).colorScheme.primary
                                : null,
                            visualDensity: VisualDensity.standard,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ).merge(
                            LiquidGlassScope.of(context)
                                ? ElasticPress.buttonStyle
                                : null,
                          ),
                      onPressed: _saving || _saved || _addingImage || !_ready
                          ? null
                          : _save,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 28),
                        child: Center(
                          widthFactor: 1,
                          child: AnimatedSwitcher(
                            duration: _duration(context, 180),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, animation) =>
                                FadeTransition(
                                  opacity: animation,
                                  child: MediaQuery.disableAnimationsOf(context)
                                      ? child
                                      : ScaleTransition(
                                          scale: Tween<double>(
                                            begin: .92,
                                            end: 1,
                                          ).animate(animation),
                                          child: child,
                                        ),
                                ),
                            child: _saved
                                ? const Row(
                                    key: ValueKey('save-done'),
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.check_rounded, size: 17),
                                      SizedBox(width: 2),
                                      Text('已保存'),
                                    ],
                                  )
                                : _showSavingSpinner
                                ? SizedBox.square(
                                    key: const ValueKey('save-busy'),
                                    dimension: 16,
                                    child: AppProgress(
                                      CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                    ),
                                  )
                                : const Text('保存', key: ValueKey('save-idle')),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
            SizedBox(width: screenWidth < 430 ? 12 : 16),
          ],
        ),
        body: AbsorbPointer(
          absorbing: _saving || _saved || _addingImage,
          child: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      // 键盘弹起等矮视口下允许外层滚动，确保正文输入区始终保有可用高度。
                      final compact = box.maxHeight < minHeight;
                      return SingleChildScrollView(
                        physics: compact
                            ? const ClampingScrollPhysics()
                            : const NeverScrollableScrollPhysics(),
                        child: SizedBox(
                          height: compact ? minHeight : box.maxHeight,
                          child: editorShell,
                        ),
                      );
                    },
                  ),
                ),
                RepaintBoundary(
                  child: FocusScope(
                    canRequestFocus: false,
                    descendantsAreFocusable: false,
                    child: IgnorePointer(
                      ignoring: !wide && _preview,
                      child: AnimatedOpacity(
                        opacity: !wide && _preview ? .35 : 1,
                        duration: _duration(context, 180),
                        child: _HorizontalGlassScroll(
                          backgroundColor: Theme.of(context)
                              .scaffoldBackgroundColor,
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                          child: Builder(
                            builder: (context) {
                              final c = Theme.of(context).colorScheme;
                              final visualState = _visualKey.currentState;
                              final boldActive =
                                  _visualMode &&
                                  (visualState?.isActiveBold ?? false);
                              final headingActive =
                                  _visualMode &&
                                  (visualState?.isActiveHeading ?? false);
                              // 撤销/重做移至顶栏后，底部固定 7 格核心格式按钮，390/360/320 手机均无需横滑。
                              final toolWidth = ((screenWidth - 32) / 7).clamp(
                                40.0,
                                44.0,
                              );
                              final toolSize = Size(toolWidth, 44);
                              final toolStyle = IconButton.styleFrom(
                                fixedSize: toolSize,
                                minimumSize: toolSize,
                              );
                              final activeStyle = IconButton.styleFrom(
                                foregroundColor: c.primary,
                                backgroundColor: c.primaryContainer.withValues(
                                  alpha: .65,
                                ),
                              ).merge(toolStyle);
                              return _GlassToolbar(
                                children: [
                                  IconButton(
                                    tooltip: boldActive ? '取消加粗' : '加粗',
                                    style: boldActive ? activeStyle : toolStyle,
                                    onPressed: () {
                                      if (_visualMode) {
                                        _visualKey.currentState
                                            ?.toggleBoldFormat();
                                      } else {
                                        _insert('[T#B#', ']');
                                      }
                                    },
                                    icon: const Icon(Icons.format_bold),
                                  ),
                                  IconButton(
                                    tooltip: '挖空',
                                    style: toolStyle,
                                    onPressed: () =>
                                        _action(context, _insertClozeAction),
                                    icon: const Icon(Icons.space_bar_rounded),
                                  ),
                                  IconButton(
                                    tooltip: '制作选择题',
                                    style: toolStyle,
                                    onPressed: _insertChoice,
                                    icon: const Icon(Icons.checklist_rounded),
                                  ),
                                  IconButton(
                                    tooltip: '公式',
                                    style: toolStyle,
                                    onPressed: () =>
                                        _action(context, _insertFormula),
                                    icon: const Icon(Icons.functions_rounded),
                                  ),
                                  IconButton(
                                    tooltip: headingActive ? '取消标题' : '标题',
                                    style: headingActive
                                        ? activeStyle
                                        : toolStyle,
                                    onPressed: () {
                                      if (_visualMode) {
                                        _visualKey.currentState
                                            ?.toggleHeadingOnActiveBlock();
                                      } else {
                                        _insert('\n[P#H1#', ']\n', '标题');
                                      }
                                    },
                                    icon: const Icon(Icons.title),
                                  ),
                                  IconButton(
                                    tooltip: '答案线',
                                    style: toolStyle,
                                    onPressed: () {
                                      if (_visualMode) {
                                        _visualKey.currentState
                                            ?.enableOrFocusBackSide();
                                      } else {
                                        _insert('\n---\n', '', '');
                                      }
                                    },
                                    icon: const Icon(Icons.horizontal_rule),
                                  ),
                                  KeyedSubtree(
                                    key: _moreToolsKey,
                                    child: CommonPopupBox(
                                      targetBuilder: (open) => IconButton(
                                        tooltip: '更多工具',
                                        style: toolStyle,
                                        onPressed: open,
                                        icon: const Icon(
                                          Icons.more_horiz_rounded,
                                        ),
                                      ),
                                      popupBuilder: (_) => CommonPopupMenu(
                                        items: [
                                          CommonPopupMenuItem(
                                            label: '制作匹配题',
                                            glyph: Icons.compare_arrows_rounded,
                                            onPressed: () =>
                                                _action(context, _insertMatch),
                                          ),
                                          CommonPopupMenuItem(
                                            label: '插入拼写题',
                                            glyph: Icons.keyboard_alt_outlined,
                                            onPressed: () =>
                                                _action(context, _insertType),
                                          ),
                                          CommonPopupMenuItem(
                                            section:
                                                const CommonPopupMenuSection(),
                                            label:
                                                !_visualMode &&
                                                    _activeImageOrMaskToken() !=
                                                        null
                                                ? '编辑图片遮挡'
                                                : '图片遮挡',
                                            glyph: Icons.grid_on_rounded,
                                            onPressed: () => _action(
                                              context,
                                              _openImageMaskTool,
                                            ),
                                          ),
                                          CommonPopupMenuItem(
                                            label: '插入图片',
                                            glyph: Icons.photo_library_outlined,
                                            onPressed: () => _action(
                                              context,
                                              () => _image('file'),
                                            ),
                                          ),
                                          CommonPopupMenuItem(
                                            label: '引用卡片',
                                            glyph: Icons.link_rounded,
                                            onPressed: () => _action(
                                              context,
                                              _insertReference,
                                            ),
                                          ),
                                          CommonPopupMenuItem(
                                            label: '插入音频',
                                            glyph: Icons.audiotrack_rounded,
                                            onPressed: () =>
                                                _action(context, _audio),
                                          ),
                                          CommonPopupMenuItem(
                                            label: '其他插入',
                                            glyph: Icons.add_box_outlined,
                                            subItems: [
                                              CommonPopupMenuItem(
                                                label: '插入代码块',
                                                glyph: Icons.code_rounded,
                                                onPressed: () => _action(
                                                  context,
                                                  _insertCode,
                                                ),
                                              ),
                                              CommonPopupMenuItem(
                                                label: '插入表格',
                                                glyph:
                                                    Icons.table_chart_outlined,
                                                onPressed: () => _action(
                                                  context,
                                                  _insertTable,
                                                ),
                                              ),
                                              if (kIsWeb ||
                                                  defaultTargetPlatform ==
                                                      TargetPlatform.android ||
                                                  defaultTargetPlatform ==
                                                      TargetPlatform.iOS)
                                                CommonPopupMenuItem(
                                                  label: '拍照插入',
                                                  glyph: Icons
                                                      .photo_camera_outlined,
                                                  onPressed: () => _action(
                                                    context,
                                                    () => _image('camera'),
                                                  ),
                                                ),
                                              CommonPopupMenuItem(
                                                label: '粘贴剪贴板图片',
                                                glyph:
                                                    Icons.content_paste_rounded,
                                                onPressed: () => _action(
                                                  context,
                                                  () => _image('clipboard'),
                                                ),
                                              ),
                                              CommonPopupMenuItem(
                                                label: '插入朗读',
                                                glyph: Icons
                                                    .record_voice_over_outlined,
                                                onPressed: () => _action(
                                                  context,
                                                  _insertSpeak,
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (canReverse)
                                            CommonPopupMenuItem(
                                              section:
                                                  const CommonPopupMenuSection(),
                                              label: '互换正反面',
                                              glyph: Icons.swap_vert_rounded,
                                              onPressed: _swapSides,
                                            ),
                                          CommonPopupMenuItem(
                                            section: canReverse
                                                ? null
                                                : const CommonPopupMenuSection(),
                                            label: '语法帮助',
                                            glyph: Icons.help_outline_rounded,
                                            onPressed:
                                                _openSyntaxHelpFromMoreTools,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return FocusScope(
      node: _editorFocus,
      autofocus: true,
      onKeyEvent: _handleEditorKey,
      child: page,
    );
  }
}

/// 写卡预览顶栏：左侧平滑滑动双态分段（完整答案 / 自测答题），右侧恒定高度自测动作区。
/// 全程锁定行高与水平对齐，避免切换状态时触发折行或下方卡片跳动变形。
class _PreviewPerspectiveBar extends StatelessWidget {
  const _PreviewPerspectiveBar({
    required this.selfTest,
    required this.revealed,
    required this.onModeChanged,
    required this.onReveal,
    required this.onReset,
  });

  final bool selfTest;
  final bool revealed;
  final ValueChanged<bool> onModeChanged;
  final VoidCallback onReveal;
  final VoidCallback onReset;

  static double _measureTextWidth(
    String text,
    TextStyle style,
    TextDirection dir,
    TextScaler scaler,
  ) {
    final p = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: dir,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final width = p.width;
    p.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final dark = c.brightness == Brightness.dark;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final dir = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final dur = _duration(context, 220);
    final actionDur = _duration(context, 180);

    final fontFamily = DefaultTextStyle.of(context).style.fontFamily;
    final segStyle = TextStyle(
      fontFamily: fontFamily,
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
    );
    final btnStyle = TextStyle(
      fontFamily: fontFamily,
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
    );

    final segLabelW = math.max(
      _measureTextWidth('完整答案', segStyle, dir, scaler),
      _measureTextWidth('自测答题', segStyle, dir, scaler),
    );
    final segCellW = math.max(68.0, segLabelW + 22);
    final segTotalW = segCellW * 2 + 6;
    final barHeight = math.max(38.0, scaler.scale(12.5) * 1.35 + 18);
    final innerHeight = barHeight - 6;

    final revealBtnW = _measureTextWidth('揭晓答案', btnStyle, dir, scaler) + 28;
    final resetBtnW =
        _measureTextWidth('重置自测', btnStyle, dir, scaler) + 15 + 8 + 28;
    final rightReserveW = math.max(revealBtnW + 6 + innerHeight + 4, resetBtnW);

    Widget segmentItem(String label, bool target) {
      final selected = selfTest == target;
      return Semantics(
        button: true,
        selected: selected,
        label: label,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onModeChanged(target),
            child: SizedBox(
              width: segCellW,
              height: innerHeight,
              child: Center(
                child: AnimatedDefaultTextStyle(
                  duration: dur,
                  curve: Curves.easeOutCubic,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? c.onSurface : c.onSurfaceVariant,
                  ),
                  child: Text(label, maxLines: 1),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final segmentControl = GestureDetector(
      onHorizontalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v < -80) onModeChanged(false);
        if (v > 80) onModeChanged(true);
      },
      child: Container(
        width: segTotalW,
        height: barHeight,
        padding: const EdgeInsets.all(3),
        decoration: ShapeDecoration(
          color: c.surfaceContainerHighest.withValues(alpha: dark ? .72 : .64),
          shape: const StadiumBorder(),
        ),
        child: Stack(
          children: [
            AnimatedAlign(
              duration: dur,
              curve: Curves.easeOutCubic,
              alignment: selfTest
                  ? AlignmentDirectional.centerEnd
                  : AlignmentDirectional.centerStart,
              child: Container(
                width: segCellW,
                height: innerHeight,
                decoration: ShapeDecoration(
                  color: dark
                      ? c.surfaceContainerHigh
                      : c.surfaceContainerLowest,
                  shape: StadiumBorder(
                    side: dark
                        ? BorderSide(
                            color: c.outlineVariant.withValues(alpha: .35),
                            width: 0.8,
                          )
                        : BorderSide.none,
                  ),
                  shadows: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? .22 : .07),
                      blurRadius: 6,
                      offset: const Offset(0, 1.5),
                    ),
                  ],
                ),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [segmentItem('完整答案', false), segmentItem('自测答题', true)],
            ),
          ],
        ),
      ),
    );

    final actionButtonHeight = innerHeight + 2;
    Widget buildActions() {
      if (!selfTest) {
        return SizedBox(
          key: const ValueKey('preview-actions-empty'),
          height: barHeight,
        );
      }
      if (revealed) {
        return SizedBox(
          key: const ValueKey('preview-actions-revealed'),
          height: barHeight,
          child: Center(
            widthFactor: 1,
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                minimumSize: Size(0, actionButtonHeight),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: const StadiumBorder(),
                backgroundColor: c.secondaryContainer,
                foregroundColor: c.onSecondaryContainer,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                textStyle: btnStyle,
              ),
              onPressed: onReset,
              icon: const Icon(Icons.restart_alt_rounded, size: 15),
              label: const Text('重置自测', maxLines: 1),
            ),
          ),
        );
      }
      return SizedBox(
        key: const ValueKey('preview-actions-testing'),
        height: barHeight,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: Size(0, actionButtonHeight),
                padding: const EdgeInsets.symmetric(horizontal: 13),
                shape: const StadiumBorder(),
                backgroundColor: c.primary,
                foregroundColor: c.onPrimary,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                textStyle: btnStyle,
              ),
              onPressed: onReveal,
              child: const Text('揭晓答案', maxLines: 1),
            ),
            const SizedBox(width: 6),
            IconButton.filledTonal(
              tooltip: '重置自测',
              iconSize: 18,
              style: IconButton.styleFrom(
                fixedSize: Size.square(actionButtonHeight),
                minimumSize: Size.square(actionButtonHeight),
                padding: EdgeInsets.zero,
                shape: const CircleBorder(),
                backgroundColor: c.surfaceContainerHighest.withValues(
                  alpha: dark ? .78 : .72,
                ),
                foregroundColor: c.onSurfaceVariant,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onReset,
              icon: const Icon(Icons.restart_alt_rounded),
            ),
          ],
        ),
      );
    }

    Widget buildActionsSwitcher(AlignmentGeometry alignment) => IgnorePointer(
      ignoring: !selfTest,
      child: AnimatedSwitcher(
        duration: actionDur,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: alignment,
          children: [...previousChildren, ?currentChild],
        ),
        transitionBuilder: (child, animation) => reduced
            ? FadeTransition(opacity: animation, child: child)
            : FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: Tween<double>(begin: .94, end: 1).animate(animation),
                  alignment: alignment.resolve(dir),
                  child: child,
                ),
              ),
        child: buildActions(),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final singleRow = constraints.maxWidth >= segTotalW + 8 + rightReserveW;
        final safeSegment = segTotalW <= constraints.maxWidth
            ? segmentControl
            : FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: segmentControl,
              );
        if (singleRow) {
          return SizedBox(
            height: barHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                safeSegment,
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: buildActionsSwitcher(AlignmentDirectional.centerEnd),
                  ),
                ),
              ],
            ),
          );
        }
        // 极端窄屏叠加超大无障碍字号时采用固定双行高度槽位，切换状态仍不引发下方卡片跳动。
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: safeSegment,
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: barHeight,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: buildActionsSwitcher(AlignmentDirectional.centerStart),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 零分配快速检测源码是否包含顶层独立 `---` 且正反面均非空（与 `reverseCardSource != null` 严格等价）。
bool _hasReversibleSidesFast(String source) {
  if (!source.contains('---')) return false;
  final len = source.length;
  var pos = 0;
  var inFence = false;
  var fenceChar = 0;
  var fenceLen = 0;
  var hasFrontContent = false;
  while (pos <= len) {
    final nl = source.indexOf('\n', pos);
    final end = nl < 0 ? len : nl;
    var s = pos;
    var e = end;
    while (s < e) {
      final cu = source.codeUnitAt(s);
      if (cu != 0x20 && cu != 0x09 && cu != 0x0D) break;
      s++;
    }
    while (e > s) {
      final cu = source.codeUnitAt(e - 1);
      if (cu != 0x20 && cu != 0x09 && cu != 0x0D) break;
      e--;
    }
    final tLen = e - s;
    final first = tLen > 0 ? source.codeUnitAt(s) : 0;
    if (tLen >= 3 && (first == 0x60 || first == 0x7E)) {
      var run = 0;
      while (s + run < e && source.codeUnitAt(s + run) == first) {
        run++;
      }
      if (run >= 3) {
        if (!inFence) {
          inFence = true;
          fenceChar = first;
          fenceLen = run;
        } else if (first == fenceChar && run >= fenceLen) {
          inFence = false;
        }
        hasFrontContent = true;
        if (nl < 0) break;
        pos = nl + 1;
        continue;
      }
    }
    if (!inFence &&
        tLen == 3 &&
        source.codeUnitAt(s) == 0x2D &&
        source.codeUnitAt(s + 1) == 0x2D &&
        source.codeUnitAt(s + 2) == 0x2D) {
      if (!hasFrontContent) return false;
      for (var k = nl < 0 ? len : nl + 1; k < len; k++) {
        final cu = source.codeUnitAt(k);
        if (cu != 0x20 && cu != 0x09 && cu != 0x0A && cu != 0x0D) {
          return true;
        }
      }
      return false;
    }
    if (tLen > 0) hasFrontContent = true;
    if (nl < 0) break;
    pos = nl + 1;
  }
  return false;
}

/// 快速预检源码是否可能产生语法解析提示；纯文本直接跳过完整解析器。
bool _mayHaveSyntaxIssues(String s) {
  final len = s.length;
  for (var i = 0; i < len; i++) {
    switch (s.codeUnitAt(i)) {
      case 0x5B: // [
      case 0x7B: // {
      case 0x24: // $
      case 0x5C: // \
        return true;
    }
  }
  return false;
}

Future<void> _saveBytes(String name, Uint8List bytes) async {
  await file_export.saveBytes(name, bytes);
}
