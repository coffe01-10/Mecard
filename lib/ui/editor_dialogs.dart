part of 'app.dart';

extension _EditorDialogs on _EditorPageState {
  Widget _buildSyntaxHelpPage() => _SyntaxHelpPage(
    store: widget.store,
    onInsert: _insertExample,
    onResource: (kind) => switch (kind) {
      'image' => _image('file'),
      'mask' => _newImageMask('file'),
      'audio' => _audio(),
      _ => _insertReference(),
    },
  );

  Rect? _measureMoreTools([NavigatorState? nav]) {
    final anchorContext = _moreToolsKey.currentContext;
    final navigator = nav ?? Navigator.maybeOf(context);
    final overlayContext = navigator?.context;
    if (anchorContext == null ||
        !anchorContext.mounted ||
        overlayContext == null ||
        !overlayContext.mounted) {
      return null;
    }
    final box = anchorContext.findRenderObject();
    final overlay = overlayContext.findRenderObject();
    if (box is! RenderBox ||
        overlay is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        !overlay.attached) {
      return null;
    }
    return MatrixUtils.transformRect(
      box.getTransformTo(overlay),
      Offset.zero & box.size,
    );
  }

  /// 等玻璃菜单收回后，从底部“更多工具”按钮原地展开进入语法帮助，返回时平滑收回原按钮。
  Future<void> _openSyntaxHelpFromMoreTools() async {
    final page = _buildSyntaxHelpPage();
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final navigator = Navigator.of(context);
    final source = _measureMoreTools(navigator);
    if (source == null || source.width <= 0 || source.height <= 0) {
      await _push(context, page);
      return;
    }
    final reduced = MediaQuery.disableAnimationsOf(context);
    final closed = InheritedTheme.captureAll(
      context,
      _GlassToolbar(
        children: [
          IconButton(
            tooltip: '更多工具',
            onPressed: () {},
            icon: const Icon(Icons.more_horiz_rounded),
          ),
        ],
      ),
    );
    await navigator.push<void>(
      _RowExpandRoute(
        source: source,
        sourceOf: () => _measureMoreTools(navigator),
        closedRadius: BorderRadius.circular(source.shortestSide / 2),
        closed: closed,
        page: page,
        transition: _duration(context, 300, reducedMs: 160),
        reduceMotion: reduced,
      ),
    );
  }

  /// 光标上方的玻璃悬浮窗，不拦截输入手势；上方被标题栏挡住时才放到下方。
  Widget _inlineBubble(BoxConstraints box) {
    final token = _token, caret = _caret;
    final show = token != null && caret != null;
    final r = caret ?? Rect.zero;
    // 使用布局结束后记录的位置，避免分栏切换时访问离树或尚未布局的节点。
    final roomAbove =
        _fieldTop + r.top - MediaQuery.paddingOf(context).top - kToolbarHeight;
    final below =
        roomAbove < (token?.tag == 'Pic' || token?.tag == 'Mask' ? 210 : 120) &&
        r.bottom + 210 < box.maxHeight;
    final x = box.maxWidth <= 0 ? 0.0 : (r.left / box.maxWidth) * 2 - 1;
    return Positioned(
      left: 0,
      right: 0,
      top: below ? r.bottom + 6 : null,
      bottom: below ? null : box.maxHeight - r.top + 6,
      child: IgnorePointer(
        ignoring: !show,
        child: Align(
          alignment: Alignment(x.clamp(-1.0, 1.0), below ? -1 : 1),
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(end: show ? 1 : 0),
            duration: _duration(context, 160),
            builder: (_, opacity, child) => LiquidGlassFade(
              opacity: AlwaysStoppedAnimation(opacity),
              child: child,
            ),
            child: AnimatedScale(
              scale: show || MediaQuery.disableAnimationsOf(context) ? 1 : .94,
              alignment: below ? Alignment.topCenter : Alignment.bottomCenter,
              duration: _duration(context, 200),
              curve: Curves.easeOutCubic,
              child: !show
                  ? const SizedBox.shrink()
                  : ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 120,
                        maxWidth: 360,
                        maxHeight: 190,
                      ),
                      child: _GlassSurface(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                token.tag == 'E'
                                    ? '公式预览'
                                    : token.tag == 'Mask'
                                    ? '图片遮挡预览'
                                    : '图片预览',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Flexible(
                                child: InlinePreview(
                                  token: token,
                                  store: widget.store,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  int _nextClozeGroupFromSource() =>
      CardDocument.parse(_source.text).nextClozeGroup();

  void _insert(String prefix, String suffix, [String placeholder = '内容']) {
    if (_visualMode) {
      _visualKey.currentState?.wrapInlineFormat(
        prefix,
        suffix,
        placeholder: placeholder,
      );
      return;
    }
    final s = _source.selection;
    final start = s.isValid ? s.start : _source.text.length;
    final end = s.isValid ? s.end : start;
    final selected = start == end
        ? placeholder
        : _source.text.substring(start, end);
    _writeSource(
      TextEditingValue(
        text: _source.text.replaceRange(start, end, '$prefix$selected$suffix'),
        selection: TextSelection(
          baseOffset: start + prefix.length,
          extentOffset: start + prefix.length + selected.length,
        ),
      ),
    );
    // 工具栏按钮和文件选择会让输入框失焦，插入后回到输入框以显示悬浮预览。
    // Web 端重新聚焦时浏览器会把光标重置到开头，下一帧再恢复插入后的选区。
    final value = _source.value;
    _sourceFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _source.text == value.text) _source.value = value;
    });
  }

  Future<String?> _insertReference({bool? targetBack}) async {
    final card = await showGlassSheet<StudyCard>(
      context: context,
      builder: (_) => _ReferencePicker(store: widget.store),
    );
    if (card != null && mounted) {
      final label = _short(card.source, 36);
      final markup = formatCardRefMarkup(card.id, label: label);
      if (_visualMode) {
        _visualKey.currentState?.insertBlock(
          CardBlock.reference(cardId: card.id, label: label),
          targetBack: targetBack,
        );
      } else {
        _insertExample(markup);
      }
      return markup;
    }
    return null;
  }

  void _insertExample(String markup) {
    final selection = _source.selection;
    final start = selection.isValid ? selection.start : _source.text.length;
    final end = selection.isValid ? selection.end : start;
    final text = '\n$markup\n';
    _writeSource(
      TextEditingValue(
        text: _source.text.replaceRange(start, end, text),
        selection: TextSelection.collapsed(offset: start + text.length),
      ),
      syncVisual: _visualMode,
    );
  }

  Future<String?> _image(String source, {bool? targetBack}) async {
    final selection = _source.selection;
    return _withPickedImages(source, (images) async {
      final ids = <String>[];
      for (final (:name, :bytes) in images) {
        ids.add(await widget.store.addMedia(name, bytes));
        if (!mounted) return null;
      }
      final markup = ids.map((id) => formatImageMarkup(id)).join('\n');
      if (_visualMode) {
        _visualKey.currentState?.insertImages(ids, targetBack: targetBack);
      } else {
        _source.selection = _clampSelection(selection);
        _insertExample(markup);
      }
      _draftTimer?.cancel();
      _writeDraft();
      await _draftWrite;
      return markup;
    }, allowMultiple: source == 'file');
  }

  InlineToken? _activeImageOrMaskToken() {
    final s = _source.selection;
    if (!s.isValid) return null;
    final text = _source.text;
    final InlineToken? token;
    if (identical(_tokenSource, text) && _tokenOffset == s.baseOffset) {
      token = _token;
    } else {
      token = inlineTokenAt(text, s.baseOffset);
    }
    if (token != null &&
        token.closed &&
        (token.tag == 'Pic' || token.tag == 'Mask')) {
      return token;
    }
    return null;
  }

  /// 光标位于已有 `![](media:...)` 或 `![](mask:...)` 上时二次编辑遮罩，并支持清空后还原为普通图片。
  Future<String?> _editCurrentImageMask() async {
    final token = _activeImageOrMaskToken();
    if (token == null) return null;
    final source = _source.text;
    final mediaId = token.params
        .firstWhere((p) => p.startsWith('id/'), orElse: () => '')
        .replaceFirst('id/', '');
    if (mediaId.isEmpty) {
      throw const FormatException('当前图片或遮挡语法缺少媒体编号');
    }
    final bytes = await widget.store.media(mediaId);
    if (bytes == null) {
      throw const FormatException('尚未找到这张图片，请先关联或重新插入图片');
    }
    if (!mounted) return null;
    final initialRects = token.tag == 'Mask'
        ? parseImageMaskRects(token.body).rects
        : const <ImageMaskRect>[];
    _sourceFocus.unfocus();
    final edited = await showImageMaskEditorWithImage(
      context,
      imageBytes: bytes,
      initialRects: initialRects,
      initialCropHabit: _photoCropHabit,
      onCropHabitChanged: _rememberPhotoCropHabit,
    );
    if (edited == null) return null;
    late final String markup;
    late final TextEditingValue value;
    final applied = await _replaceEditedImage(
      edited.editedImageBytes,
      mediaId,
      isCurrent: () => !_visualMode && _source.text == source,
      apply: (id) {
        markup = ImageMaskData(mediaId: id, rects: edited.rects).toMarkup();
        value = TextEditingValue(
          text: source.replaceRange(token.start, token.end, markup),
          selection: TextSelection.collapsed(
            offset: token.start + markup.length,
          ),
        );
        _writeSource(value);
      },
    );
    if (!applied || !mounted) return null;
    _sourceFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _source.text == value.text) _source.value = value;
    });
    return markup;
  }

  /// 从更多工具触发图片遮挡：光标在已有图片或遮挡上直接二次编辑，否则弹窗选择图片来源。
  Future<String?> _openImageMaskTool() async {
    if (!_visualMode && _activeImageOrMaskToken() != null) {
      return _editCurrentImageMask();
    }
    final canCamera =
        kIsWeb ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final source = await showGlassDialog<String>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        final glass = LiquidGlassScope.of(dialogContext);
        const itemShape = RoundedSuperellipseBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        );
        return GlassAlertDialog(
          title: const Text('图片遮挡'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('选图制作遮挡'),
                shape: itemShape,
                onTap: () => Navigator.pop(dialogContext, 'file'),
              ),
              if (canCamera)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  leading: const Icon(Icons.photo_camera_outlined),
                  title: const Text('拍照制作遮挡'),
                  shape: itemShape,
                  onTap: () => Navigator.pop(dialogContext, 'camera'),
                ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                leading: const Icon(Icons.content_paste_rounded),
                title: const Text('粘贴剪贴板图片制作'),
                shape: itemShape,
                onTap: () => Navigator.pop(dialogContext, 'clipboard'),
              ),
            ],
          ),
          actions: [
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonal(
                style: FilledButton.styleFrom(
                  shape: const StadiumBorder(),
                  minimumSize: const Size(0, 48),
                  backgroundColor: glass ? glassFillOf(colors) : null,
                  foregroundColor: colors.onSurface,
                ).merge(glass ? ElasticPress.buttonStyle : null),
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('取消'),
              ),
            ),
          ],
        );
      },
    );
    if (source == null || !mounted) return null;
    return _newImageMask(source);
  }

  /// 新选图片（文件/拍照/剪贴板）并直接进入可视化遮挡编辑。
  Future<String?> _newImageMask(String source, {bool? targetBack}) async {
    final selection = _source.selection;
    return _withPickedImages(source, (images) async {
      final (:name, :bytes) = images.single;
      final edited = await showImageMaskEditorWithImage(
        context,
        imageBytes: bytes,
        initialCropHabit: _photoCropHabit,
        onCropHabitChanged: _rememberPhotoCropHabit,
      );
      if (edited == null || !mounted) return null;
      final changedBytes = edited.editedImageBytes;
      final id = changedBytes == null
          ? await widget.store.addMedia(name, bytes)
          : await widget.store.addMedia('cropped.png', changedBytes);
      if (!mounted) return null;
      final data = ImageMaskData(mediaId: id, rects: edited.rects);
      final markup = data.toMarkup();
      if (_visualMode) {
        _visualKey.currentState?.insertBlock(
          data.rects.isEmpty ? CardBlock.image(id) : CardBlock.mask(data),
          targetBack: targetBack,
        );
      } else {
        _source.selection = _clampSelection(selection);
        _insertExample(markup);
      }
      _draftTimer?.cancel();
      _writeDraft();
      await _draftWrite;
      return markup;
    });
  }

  Future<bool> _replaceEditedImage(
    Uint8List? bytes,
    String originalId, {
    required bool Function() isCurrent,
    required ValueChanged<String> apply,
  }) async {
    if (!mounted || !isCurrent()) return false;
    final store = widget.store;
    final nextId = bytes == null
        ? originalId
        : await store.addMedia('cropped.png', bytes);
    if (!mounted || !isCurrent()) {
      if (nextId != originalId) await store.pruneOrphanMedia(mediaId: nextId);
      return false;
    }
    apply(nextId);
    _draftTimer?.cancel();
    _writeDraft();
    await _draftWrite;
    return true;
  }

  Future<String?> _audio() async {
    String? mode = 'file';
    if (AudioRecorderSession.isSupported) {
      mode = await showGlassDialog<String>(
        context: context,
        builder: (dialogContext) {
          final colors = Theme.of(dialogContext).colorScheme;
          final glass = LiquidGlassScope.of(dialogContext);
          const itemShape = RoundedSuperellipseBorder(
            borderRadius: BorderRadius.all(Radius.circular(16)),
          );
          return GlassAlertDialog(
            title: const Text('插入音频'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  leading: const Icon(Icons.mic_none_rounded),
                  title: const Text('直接录制语音'),
                  subtitle: Text(
                    '使用麦克风即时录音并插入卡片',
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  shape: itemShape,
                  onTap: () => Navigator.pop(dialogContext, 'record'),
                ),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  leading: const Icon(Icons.audio_file_outlined),
                  title: const Text('从文件选择音频'),
                  subtitle: Text(
                    '导入本地 MP3 / M4A / WAV 等音频文件',
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  shape: itemShape,
                  onTap: () => Navigator.pop(dialogContext, 'file'),
                ),
              ],
            ),
            actions: [
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    shape: const StadiumBorder(),
                    minimumSize: const Size(0, 48),
                    backgroundColor: glass ? glassFillOf(colors) : null,
                    foregroundColor: colors.onSurface,
                  ).merge(glass ? ElasticPress.buttonStyle : null),
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('取消'),
                ),
              ),
            ],
          );
        },
      );
    }
    if (mode == null || !mounted) return null;
    if (mode == 'record') {
      _sourceFocus.unfocus();
      final recorded = await showGlassDialog<RecordedAudio>(
        context: context,
        builder: (_) => const _AudioRecorderDialog(),
      );
      if (recorded == null || !mounted) return null;
      final id = await widget.store.addMedia(recorded.fileName, recorded.bytes);
      if (!mounted) return null;
      final now = DateTime.now();
      final label =
          '录音 ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      final markup = formatAudioMarkup(id, label: label);
      if (_visualMode) {
        _visualKey.currentState?.insertBlock(
          CardBlock.audio(mediaId: id, label: label),
        );
      } else {
        _insertExample(markup);
      }
      return markup;
    }
    final result = await FilePicker.platform.pickFiles(
      type: FileType.audio,
      withData: true,
    );
    final file = result?.files.firstOrNull;
    if (file?.bytes == null) return null;
    final id = await widget.store.addMedia(file!.name, file.bytes!);
    if (!mounted) return null;
    final markup = formatAudioMarkup(id, label: file.name);
    if (_visualMode) {
      _visualKey.currentState?.insertBlock(
        CardBlock.audio(mediaId: id, label: file.name),
      );
    } else {
      _insertExample(markup);
    }
    return markup;
  }

  Future<void> _insertChoice({bool? targetBack}) async {
    final selection = _source.selection;
    final start = selection.isValid ? selection.start : _source.text.length;
    final end = selection.isValid ? selection.end : start;
    final selectedQuestion = _visualMode
        ? (_visualKey.currentState?.selectedTextInActiveBlock ?? '')
        : _source.text.substring(start, end);
    final habits = _editorHabits;
    final outcome = await showGlassSheet<_ComposerOutcome<String>>(
      context: context,
      builder: (_) => _ChoiceComposer(
        question: selectedQuestion,
        initialOptionCount: habits.choiceOptionCount,
        initialMulti: habits.choiceMulti,
        initialRandom: habits.choiceRandom,
        onHabitChanged: (count, multi, random) => _updateEditorHabits(
          (h) => h.copyWith(
            choiceOptionCount: count,
            choiceMulti: multi,
            choiceRandom: random,
          ),
        ),
      ),
    );
    if (outcome is! _ComposerSaved<String> || !mounted) return;
    final result = outcome.value;
    if (_visualMode) {
      final parsed = CardDocument.parse(result).front;
      for (final b in parsed) {
        _visualKey.currentState?.insertBlock(b, targetBack: targetBack);
      }
      return;
    }
    final inserted = '\n$result\n';
    final value = TextEditingValue(
      text: _source.text.replaceRange(start, end, inserted),
      selection: TextSelection.collapsed(offset: start + inserted.length),
    );
    _writeSource(value);
    _sourceFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _source.text == value.text) _source.value = value;
    });
  }

  Future<void> _insertMatch({bool? targetBack}) async {
    final selection = _source.selection;
    final start = selection.isValid ? selection.start : _source.text.length;
    final end = selection.isValid ? selection.end : start;
    final selectedQuestion = _visualMode
        ? (_visualKey.currentState?.selectedTextInActiveBlock ?? '')
        : _source.text.substring(start, end);
    final habits = _editorHabits;
    final outcome = await showGlassSheet<_ComposerOutcome<String>>(
      context: context,
      builder: (_) => _MatchComposer(
        question: selectedQuestion,
        initialPairCount: habits.matchPairCount,
        initialRandom: habits.matchRandom,
        onHabitChanged: (count, random) => _updateEditorHabits(
          (h) => h.copyWith(matchPairCount: count, matchRandom: random),
        ),
      ),
    );
    if (outcome is! _ComposerSaved<String> || !mounted) return;
    final result = outcome.value;
    if (_visualMode) {
      final parsed = CardDocument.parse(result).front;
      for (final b in parsed) {
        _visualKey.currentState?.insertBlock(b, targetBack: targetBack);
      }
      return;
    }
    final inserted = '\n$result\n';
    final value = TextEditingValue(
      text: _source.text.replaceRange(start, end, inserted),
      selection: TextSelection.collapsed(offset: start + inserted.length),
    );
    _writeSource(value);
    _sourceFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _source.text == value.text) _source.value = value;
    });
  }

  Future<void> _insertType({bool? targetBack}) async {
    final selection = _source.selection;
    final start = selection.isValid ? selection.start : _source.text.length;
    final end = selection.isValid ? selection.end : start;
    final initial = _visualMode
        ? (_visualKey.currentState?.selectedTextInActiveBlock ?? '')
        : _source.text.substring(start, end);
    final outcome = await showGlassSheet<_ComposerOutcome<CardBlock>>(
      context: context,
      builder: (_) => _TypeComposer(
        initialAnswer: initial,
        initialCaseSensitive: _editorHabits.typeCaseSensitive,
      ),
    );
    if (outcome is! _ComposerSaved<CardBlock> || !mounted) return;
    final block = outcome.value;
    _updateEditorHabits(
      (h) => h.copyWith(typeCaseSensitive: block.typeCaseSensitive),
    );
    if (_visualMode) {
      _visualKey.currentState?.insertBlock(block, targetBack: targetBack);
      return;
    }
    _insertExample(block.toSource());
  }

  Future<void> _insertTable({bool? targetBack}) async {
    final habits = _editorHabits;
    final outcome = await showGlassSheet<_ComposerOutcome<CardBlock>>(
      context: context,
      builder: (_) => _TableComposer(
        initialColumns: habits.tableColumns,
        initialRows: habits.tableRows,
      ),
    );
    if (outcome is! _ComposerSaved<CardBlock> || !mounted) return;
    final block = outcome.value;
    _updateEditorHabits(
      (h) => h.copyWith(
        tableColumns: block.tableHeaders.length,
        tableRows: block.tableRows.length,
      ),
    );
    if (_visualMode) {
      _visualKey.currentState?.insertBlock(block, targetBack: targetBack);
      return;
    }
    _insertExample(block.toSource());
  }

  Future<void> _insertFormula({
    bool? targetBack,
    bool preferInline = false,
  }) async {
    final selection = _source.selection;
    final start = selection.isValid ? selection.start : _source.text.length;
    final end = selection.isValid ? selection.end : start;
    final initial = _visualMode
        ? (_visualKey.currentState?.selectedTextInActiveBlock ?? '')
        : _source.text.substring(start, end);
    final habits = _editorHabits;
    final outcome =
        await showGlassSheet<_ComposerOutcome<({String tex, bool inline})>>(
          context: context,
          builder: (_) => _FormulaComposer(
            store: widget.store,
            initialTex: initial,
            initialInline: preferInline ? true : habits.formulaInline,
            initialSymbolTab: habits.formulaSymbolTab,
            onTabChanged: (tab) =>
                _updateEditorHabits((h) => h.copyWith(formulaSymbolTab: tab)),
          ),
        );
    if (outcome is! _ComposerSaved<({String tex, bool inline})> || !mounted) {
      return;
    }
    final result = outcome.value;
    if (!preferInline) {
      _updateEditorHabits((h) => h.copyWith(formulaInline: result.inline));
    }
    if (_visualMode) {
      if (result.inline) {
        _visualKey.currentState?.insertInlineSnippet(
          '\$${result.tex}\$',
          targetBack: targetBack,
        );
      } else {
        _visualKey.currentState?.insertBlock(
          CardBlock.formula(result.tex),
          targetBack: targetBack,
        );
      }
      return;
    }
    if (result.inline) {
      final snippet = '\$${result.tex}\$';
      final value = TextEditingValue(
        text: _source.text.replaceRange(start, end, snippet),
        selection: TextSelection.collapsed(offset: start + snippet.length),
      );
      _writeSource(value);
      _sourceFocus.requestFocus();
    } else {
      final blockTex = result.tex.contains('\n')
          ? '\$\$\n${result.tex}\n\$\$'
          : '\$\$${result.tex}\$\$';
      _insertExample(blockTex);
    }
  }

  Future<void> _insertCode({bool? targetBack}) async {
    final selection = _source.selection;
    final start = selection.isValid ? selection.start : _source.text.length;
    final end = selection.isValid ? selection.end : start;
    final initial = _visualMode
        ? (_visualKey.currentState?.selectedTextInActiveBlock ?? '')
        : _source.text.substring(start, end);
    final outcome = await showGlassSheet<_ComposerOutcome<CardBlock>>(
      context: context,
      builder: (_) => _CodeComposer(
        initialCode: initial,
        initialLanguage: _editorHabits.codeLanguage,
      ),
    );
    if (outcome is! _ComposerSaved<CardBlock> || !mounted) return;
    final block = outcome.value;
    _updateEditorHabits((h) => h.copyWith(codeLanguage: block.codeLanguage));
    if (_visualMode) {
      _visualKey.currentState?.insertBlock(block, targetBack: targetBack);
      return;
    }
    _insertExample(block.toSource());
  }

  Future<void> _insertSpeak({bool? targetBack}) async {
    final selection = _source.selection;
    final start = selection.isValid ? selection.start : _source.text.length;
    final end = selection.isValid ? selection.end : start;
    final initial = _visualMode
        ? (_visualKey.currentState?.selectedTextInActiveBlock ?? '')
        : _source.text.substring(start, end);
    final habits = _editorHabits;
    final outcome = await showGlassSheet<_ComposerOutcome<CardBlock>>(
      context: context,
      builder: (_) => _SpeakComposer(
        initialText: initial,
        initialLang: habits.speakLang,
        initialRate: habits.speakRate,
      ),
    );
    if (outcome is! _ComposerSaved<CardBlock> || !mounted) return;
    final block = outcome.value;
    _updateEditorHabits(
      (h) => h.copyWith(speakLang: block.speakLang, speakRate: block.speakRate),
    );
    if (_visualMode) {
      _visualKey.currentState?.insertBlock(block, targetBack: targetBack);
      return;
    }
    _insertExample(block.toSource());
  }

  Future<void> _insertClozeAction({bool? targetBack}) async {
    if (_visualMode) {
      final visual = _visualKey.currentState;
      if (visual != null &&
          visual.hasActiveTextSelection &&
          targetBack == null) {
        visual.wrapInlineFormat('{{c${visual.nextClozeGroup}::', '}}');
        return;
      }
      final markup = await showGlassSheet<String>(
        context: context,
        builder: (_) => _ClozeComposer(
          initialGroup: visual?.nextClozeGroup ?? _nextClozeGroupFromSource(),
        ),
      );
      if (markup != null && mounted) {
        _visualKey.currentState?.insertInlineSnippet(
          markup,
          targetBack: targetBack,
        );
      }
      return;
    }
    final s = _source.selection;
    final hasSelection = s.isValid && !s.isCollapsed;
    final group = _nextClozeGroupFromSource();
    if (hasSelection) {
      _insert('{{c$group::', '}}');
      return;
    }
    final markup = await showGlassSheet<String>(
      context: context,
      builder: (_) => _ClozeComposer(initialGroup: group),
    );
    if (markup == null || !mounted) return;
    final start = s.isValid ? s.start : _source.text.length;
    final end = s.isValid ? s.end : start;
    final value = TextEditingValue(
      text: _source.text.replaceRange(start, end, markup),
      selection: TextSelection.collapsed(offset: start + markup.length),
    );
    _writeSource(value);
    _sourceFocus.requestFocus();
  }

  /// 实时写卡纸面点击已插入的模块时，调起对应图形编辑器无损二次编辑或删除。
  Future<void> _editVisualBlock(CardBlock block, bool isBack, int index) async {
    switch (block.kind) {
      case CardBlockKind.type:
        final outcome = await showGlassSheet<_ComposerOutcome<CardBlock>>(
          context: context,
          builder: (_) => _TypeComposer(initialBlock: block),
        );
        if (!mounted) return;
        switch (outcome) {
          case _ComposerSaved(:final value):
            _visualKey.currentState?.updateBlockAt(isBack, index, value);
          case _ComposerDeleted():
            _visualKey.currentState?.removeBlockAt(isBack, index);
          case null:
            break;
        }
      case CardBlockKind.table:
        final outcome = await showGlassSheet<_ComposerOutcome<CardBlock>>(
          context: context,
          builder: (_) => _TableComposer(initialBlock: block),
        );
        if (!mounted) return;
        switch (outcome) {
          case _ComposerSaved(:final value):
            _visualKey.currentState?.updateBlockAt(isBack, index, value);
          case _ComposerDeleted():
            _visualKey.currentState?.removeBlockAt(isBack, index);
          case null:
            break;
        }
      case CardBlockKind.formula:
        final outcome =
            await showGlassSheet<_ComposerOutcome<({String tex, bool inline})>>(
              context: context,
              builder: (_) => _FormulaComposer(
                store: widget.store,
                initialTex: block.formulaTex,
                initialInline: false,
                allowModeSwitch: false,
                editing: true,
              ),
            );
        if (!mounted) return;
        switch (outcome) {
          case _ComposerSaved(:final value):
            _visualKey.currentState?.updateBlockAt(
              isBack,
              index,
              CardBlock.formula(value.tex, id: block.id),
            );
          case _ComposerDeleted():
            _visualKey.currentState?.removeBlockAt(isBack, index);
          case null:
            break;
        }
      case CardBlockKind.choice:
        final outcome = await showGlassSheet<_ComposerOutcome<String>>(
          context: context,
          builder: (_) => _ChoiceComposer(question: '', initialBlock: block),
        );
        if (!mounted) return;
        switch (outcome) {
          case _ComposerSaved(:final value):
            final parsed = CardDocument.parse(value).front.firstOrNull;
            if (parsed != null) {
              _visualKey.currentState?.updateBlockAt(isBack, index, parsed);
            }
          case _ComposerDeleted():
            _visualKey.currentState?.removeBlockAt(isBack, index);
          case null:
            break;
        }
      case CardBlockKind.match:
        final outcome = await showGlassSheet<_ComposerOutcome<String>>(
          context: context,
          builder: (_) => _MatchComposer(question: '', initialBlock: block),
        );
        if (!mounted) return;
        switch (outcome) {
          case _ComposerSaved(:final value):
            final parsed = CardDocument.parse(value).front.firstOrNull;
            if (parsed != null) {
              _visualKey.currentState?.updateBlockAt(isBack, index, parsed);
            }
          case _ComposerDeleted():
            _visualKey.currentState?.removeBlockAt(isBack, index);
          case null:
            break;
        }
      case CardBlockKind.code:
        final outcome = await showGlassSheet<_ComposerOutcome<CardBlock>>(
          context: context,
          builder: (_) => _CodeComposer(initialBlock: block),
        );
        if (!mounted) return;
        switch (outcome) {
          case _ComposerSaved(:final value):
            _visualKey.currentState?.updateBlockAt(isBack, index, value);
          case _ComposerDeleted():
            _visualKey.currentState?.removeBlockAt(isBack, index);
          case null:
            break;
        }
      case CardBlockKind.speak:
        final outcome = await showGlassSheet<_ComposerOutcome<CardBlock>>(
          context: context,
          builder: (_) => _SpeakComposer(initialBlock: block),
        );
        if (!mounted) return;
        switch (outcome) {
          case _ComposerSaved(:final value):
            _visualKey.currentState?.updateBlockAt(isBack, index, value);
          case _ComposerDeleted():
            _visualKey.currentState?.removeBlockAt(isBack, index);
          case null:
            break;
        }
      case CardBlockKind.mask:
        await _editVisualImageMask(block, isBack, index);
      default:
        break;
    }
  }

  /// 在实时写卡纸面中对已插入图片进行裁切、透视矫正或文档增强并原地替换。
  Future<void> _cropVisualImage(CardBlock block, bool isBack, int index) async {
    await _action(context, () async {
      final mediaId = block.mediaId;
      if (mediaId.isEmpty) {
        throw const FormatException('当前图片缺少媒体编号');
      }
      final rawBytes = await widget.store.media(mediaId);
      if (rawBytes == null) {
        throw const FormatException('尚未找到这张图片，请重新插入图片');
      }
      if (!mounted) return;
      final edited = await showPhotoCropEditor(
        context,
        imageBytes: rawBytes,
        title: '裁切与矫正',
        initialHabit: _photoCropHabit,
        onHabitChanged: _rememberPhotoCropHabit,
      );
      if (edited == null || identical(edited, rawBytes) || !mounted) return;
      await _replaceVisualImage(block, edited, const []);
    });
  }

  /// 在实时写卡纸面中为已有图片添加或二次编辑图片遮挡。
  Future<void> _editVisualImageMask(
    CardBlock block,
    bool isBack,
    int index,
  ) async {
    await _action(context, () async {
      final mediaId = block.mediaId;
      if (mediaId.isEmpty) {
        throw const FormatException('当前图片缺少媒体编号');
      }
      final bytes = await widget.store.media(mediaId);
      if (bytes == null) {
        throw const FormatException('尚未找到这张图片，请重新插入图片');
      }
      if (!mounted) return;
      final edited = await showImageMaskEditorWithImage(
        context,
        imageBytes: bytes,
        initialRects: block.maskData?.rects ?? const [],
        initialCropHabit: _photoCropHabit,
        onCropHabitChanged: _rememberPhotoCropHabit,
      );
      if (edited == null) return;
      await _replaceVisualImage(block, edited.editedImageBytes, edited.rects);
    });
  }

  Future<void> _replaceVisualImage(
    CardBlock block,
    Uint8List? bytes,
    List<ImageMaskRect> rects,
  ) async {
    final editor = _visualKey.currentState;
    await _replaceEditedImage(
      bytes,
      block.mediaId,
      isCurrent: () =>
          _visualMode &&
          identical(_visualKey.currentState, editor) &&
          identical(editor?._locateBlock(block.id)?.block, block),
      apply: (id) {
        final location = editor!._locateBlock(block.id)!;
        final updated = rects.isEmpty
            ? CardBlock.image(id, id: block.id)
            : CardBlock.mask(
                ImageMaskData(mediaId: id, rects: rects),
                id: block.id,
              );
        editor.updateBlockAt(location.isBack, location.index, updated);
      },
    );
  }
}

class _ChoiceComposer extends StatefulWidget {
  const _ChoiceComposer({
    required this.question,
    this.initialBlock,
    this.initialOptionCount = 3,
    this.initialMulti = false,
    this.initialRandom = true,
    this.onHabitChanged,
  });
  final String question;
  final CardBlock? initialBlock;
  final int initialOptionCount;
  final bool initialMulti;
  final bool initialRandom;
  final void Function(int optionCount, bool multi, bool random)? onHabitChanged;
  @override
  State<_ChoiceComposer> createState() => _ChoiceComposerState();
}

class _ChoiceComposerState extends State<_ChoiceComposer> {
  late final _question = TextEditingController(text: widget.question);
  late final List<TextEditingController> _options;
  late final Set<TextEditingController> _correct;
  late bool _multi;
  late bool _random;
  String? _error;

  bool get _editing => widget.initialBlock != null;

  @override
  void initState() {
    super.initState();
    final block = widget.initialBlock;
    if (block != null && block.choiceOptions.length >= 2) {
      _options = [
        for (final o in block.choiceOptions)
          TextEditingController(text: o.text),
      ];
      _correct = {
        for (var i = 0; i < block.choiceOptions.length; i++)
          if (block.choiceOptions[i].correct) _options[i],
      };
      if (_correct.isEmpty) _correct.add(_options.first);
      _multi = block.choiceMulti;
      _random = !block.choiceFixed;
    } else {
      _options = List.generate(
        widget.initialOptionCount.clamp(2, 8),
        (_) => TextEditingController(),
      );
      _correct = {_options.first};
      _multi = widget.initialMulti;
      _random = widget.initialRandom;
    }
  }

  @override
  void dispose() {
    _question.dispose();
    for (final option in _options) {
      option.dispose();
    }
    super.dispose();
  }

  String? _buildSource() {
    if (_options.any((o) => o.text.trim().isEmpty) || _correct.isEmpty) {
      return null;
    }
    final flags = [if (_multi) 'multi', if (!_random) 'fixed'].join(' ');
    final question = _editing ? '' : _question.text.trim();
    final source = StringBuffer();
    if (question.isNotEmpty) source.writeln(escapeCardSyntax(question));
    source.writeln(flags.isEmpty ? ':::choice' : ':::choice $flags');
    for (final option in _options) {
      final raw = option.text.trim();
      final text = _editing ? raw : escapeCardSyntax(raw);
      source.writeln('${_correct.contains(option) ? '*' : '-'} $text');
    }
    source.write(':::');
    return source.toString();
  }

  void _insert() {
    final built = _buildSource();
    if (built == null) {
      setState(() => _error = '请填写所有选项，并勾选正确答案。');
      return;
    }
    if (!_editing) {
      widget.onHabitChanged?.call(_options.length, _multi, _random);
    }
    Navigator.pop(context, _ComposerSaved<String>(built));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _ComposerSheetFrame(
      title: _editing ? '编辑选择题' : '制作选择题',
      actionLabel: _editing ? '保存修改' : '插入选择题',
      onDelete: _editing
          ? () => Navigator.pop(context, const _ComposerDeleted<String>())
          : null,
      onSubmit: _insert,
      error: _error,
      children: [
        if (!_editing) ...[
          AppFormField(
            inlineLabel: true,
            TextField(
              controller: _question,
              minLines: 1,
              maxLines: 3,
              contextMenuBuilder: glassTextContextMenuBuilder,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: const InputDecoration(labelText: '题目（可选）'),
            ),
          ),
          const SizedBox(height: 12),
        ],
        _AppearanceCard(
          radius: 18,
          child: Column(
            children: [
              _ComposerSwitchRow(
                title: '多选题',
                value: _multi,
                onChanged: (value) => setState(() {
                  _multi = value;
                  _error = null;
                  if (!value && _correct.length > 1) {
                    final first = _options.firstWhere(_correct.contains);
                    _correct
                      ..clear()
                      ..add(first);
                  }
                }),
              ),
              _settingsDivider,
              _ComposerSwitchRow(
                title: '选项乱序',
                value: _random,
                onChanged: (value) => setState(() => _random = value),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          _multi ? '勾选所有正确答案' : '点选唯一正确答案',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        for (final (index, option) in _options.indexed)
          Padding(
            key: ObjectKey(option),
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Semantics(
                  checked: _correct.contains(option),
                  button: true,
                  label: '选项 ${index + 1} 为正确答案',
                  child: IconButton(
                    tooltip: '选项 ${index + 1} 为正确答案',
                    onPressed: () => setState(() {
                      _error = null;
                      if (_correct.contains(option)) {
                        _correct.remove(option);
                      } else {
                        if (!_multi) _correct.clear();
                        _correct.add(option);
                      }
                    }),
                    icon: Icon(
                      _multi
                          ? (_correct.contains(option)
                                ? Icons.check_box_rounded
                                : Icons.check_box_outline_blank_rounded)
                          : (_correct.contains(option)
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_unchecked_rounded),
                      color: _correct.contains(option)
                          ? colors.primary
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(
                  child: AppFormField(
                    inlineLabel: true,
                    TextField(
                      controller: option,
                      contextMenuBuilder: glassTextContextMenuBuilder,
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      inputFormatters: [
                        FilteringTextInputFormatter.singleLineFormatter,
                      ],
                      decoration: InputDecoration(labelText: '选项 ${index + 1}'),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '删除选项 ${index + 1}',
                  onPressed: _options.length <= 2
                      ? null
                      : () {
                          setState(() {
                            _options.remove(option);
                            _correct.remove(option);
                          });
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            option.dispose();
                          });
                        },
                  icon: const Icon(Icons.remove_circle_outline_rounded),
                ),
              ],
            ),
          ),
        OutlinedButton.icon(
          onPressed: () =>
              setState(() => _options.add(TextEditingController())),
          icon: const Icon(Icons.add_rounded),
          label: const Text('添加选项'),
        ),
      ],
    );
  }
}

class _MatchComposer extends StatefulWidget {
  const _MatchComposer({
    required this.question,
    this.initialBlock,
    this.initialPairCount = 3,
    this.initialRandom = true,
    this.onHabitChanged,
  });
  final String question;
  final CardBlock? initialBlock;
  final int initialPairCount;
  final bool initialRandom;
  final void Function(int pairCount, bool random)? onHabitChanged;

  @override
  State<_MatchComposer> createState() => _MatchComposerState();
}

class _MatchComposerState extends State<_MatchComposer> {
  late final _question = TextEditingController(text: widget.question);
  late final List<({TextEditingController left, TextEditingController right})>
  _pairs;
  late bool _random;
  String? _error;

  bool get _editing => widget.initialBlock != null;

  @override
  void initState() {
    super.initState();
    final block = widget.initialBlock;
    if (block != null && block.matchPairs.length >= 2) {
      _pairs = [
        for (final p in block.matchPairs)
          (
            left: TextEditingController(text: p.left),
            right: TextEditingController(text: p.right),
          ),
      ];
      _random = !block.matchFixed;
    } else {
      _pairs = List.generate(
        widget.initialPairCount.clamp(2, 8),
        (_) => (left: TextEditingController(), right: TextEditingController()),
      );
      _random = widget.initialRandom;
    }
  }

  @override
  void dispose() {
    _question.dispose();
    for (final pair in _pairs) {
      pair.left.dispose();
      pair.right.dispose();
    }
    super.dispose();
  }

  String? _buildSource() {
    if (_pairs.length < 2 ||
        _pairs.any(
          (p) => p.left.text.trim().isEmpty || p.right.text.trim().isEmpty,
        )) {
      return null;
    }
    final header = _random ? ':::match' : ':::match fixed';
    final question = _editing ? '' : _question.text.trim();
    final source = StringBuffer();
    if (question.isNotEmpty) source.writeln(escapeCardSyntax(question));
    source.writeln(header);
    for (final pair in _pairs) {
      final left = _editing
          ? pair.left.text.trim()
          : escapeCardSyntax(pair.left.text.trim());
      final right = _editing
          ? pair.right.text.trim()
          : escapeCardSyntax(pair.right.text.trim());
      source.writeln('$left => $right');
    }
    source.write(':::');
    return source.toString();
  }

  void _insert() {
    final built = _buildSource();
    if (built == null) {
      setState(() => _error = '请完整填写每组的左侧题目项和右侧对应答案（至少 2 组）。');
      return;
    }
    if (!_editing) {
      widget.onHabitChanged?.call(_pairs.length, _random);
    }
    Navigator.pop(context, _ComposerSaved<String>(built));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _ComposerSheetFrame(
      title: _editing ? '编辑匹配题' : '制作匹配题',
      actionLabel: _editing ? '保存修改' : '插入匹配题',
      onDelete: _editing
          ? () => Navigator.pop(context, const _ComposerDeleted<String>())
          : null,
      onSubmit: _insert,
      error: _error,
      children: [
        if (!_editing) ...[
          AppFormField(
            inlineLabel: true,
            TextField(
              controller: _question,
              minLines: 1,
              maxLines: 3,
              contextMenuBuilder: glassTextContextMenuBuilder,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: const InputDecoration(labelText: '题干说明（可选）'),
            ),
          ),
          const SizedBox(height: 12),
        ],
        _AppearanceCard(
          radius: 18,
          child: _ComposerSwitchRow(
            title: '打乱右侧答案顺序',
            subtitle: '关闭后按填写顺序固定排列',
            value: _random,
            onChanged: (value) => setState(() => _random = value),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          '填写一一对应的配对项',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        for (final (index, pair) in _pairs.indexed)
          Padding(
            key: ObjectKey(pair),
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: AppFormField(
                    inlineLabel: true,
                    showClearButton: false,
                    TextField(
                      controller: pair.left,
                      contextMenuBuilder: glassTextContextMenuBuilder,
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      inputFormatters: [
                        FilteringTextInputFormatter.singleLineFormatter,
                      ],
                      decoration: InputDecoration(labelText: '题目 ${index + 1}'),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Icon(
                    Icons.arrow_forward_rounded,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                Expanded(
                  child: AppFormField(
                    inlineLabel: true,
                    showClearButton: false,
                    TextField(
                      controller: pair.right,
                      contextMenuBuilder: glassTextContextMenuBuilder,
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      inputFormatters: [
                        FilteringTextInputFormatter.singleLineFormatter,
                      ],
                      decoration: InputDecoration(labelText: '答案 ${index + 1}'),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '删除配对 ${index + 1}',
                  onPressed: _pairs.length <= 2
                      ? null
                      : () {
                          setState(() => _pairs.remove(pair));
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            pair.left.dispose();
                            pair.right.dispose();
                          });
                        },
                  icon: const Icon(Icons.remove_circle_outline_rounded),
                ),
              ],
            ),
          ),
        OutlinedButton.icon(
          onPressed: () => setState(
            () => _pairs.add((
              left: TextEditingController(),
              right: TextEditingController(),
            )),
          ),
          icon: const Icon(Icons.add_rounded),
          label: const Text('添加一组配对'),
        ),
      ],
    );
  }
}

class _ReferencePicker extends StatefulWidget {
  const _ReferencePicker({required this.store});
  final AppStore store;

  @override
  State<_ReferencePicker> createState() => _ReferencePickerState();
}

class _ReferencePickerState extends State<_ReferencePicker> {
  String _search = '';
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    final trimmed = value.trim();
    _debounce?.cancel();
    if (trimmed == _search) return;
    if (trimmed.isEmpty) {
      setState(() => _search = '');
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 180), () {
      if (mounted && _search != trimmed) {
        setState(() => _search = trimmed);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: math.min(540.0, MediaQuery.sizeOf(context).height * .68),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '引用卡片',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurface,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭选卡',
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(
                    Icons.close_rounded,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: _GlassSearchField(
              hint: '搜索要引用的卡片',
              onChanged: _onSearchChanged,
            ),
          ),
          Expanded(
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  sliver: _LibraryCardResults(
                    store: widget.store,
                    search: _search,
                    group: null,
                    revision: widget.store.revision,
                    onSelected: (card) => Navigator.pop(context, card),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AudioRecorderDialog extends StatefulWidget {
  const _AudioRecorderDialog();
  @override
  State<_AudioRecorderDialog> createState() => _AudioRecorderDialogState();
}

class _AudioRecorderDialogState extends State<_AudioRecorderDialog> {
  final _session = AudioRecorderSession.create();
  bool _recording = false;
  bool _stopping = false;
  int _seconds = 0;
  String? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(LiveActivityService.clear('recording', dismissImmediately: true));
    if (_recording) {
      unawaited(_session.cancel());
    }
    super.dispose();
  }

  Future<void> _start() async {
    try {
      await _session.start();
      if (!mounted) {
        await _session.cancel();
        return;
      }
      final startMs = DateTime.now().millisecondsSinceEpoch;
      unawaited(
        LiveActivityService.update(
          'recording',
          LiveActivityPayload(
            mode: LiveActivityMode.recording,
            title: '卡片语音录制',
            subtitle: '正在录制卡片语音…',
            badge: '录音中',
            timerStartEpochMs: startMs,
            countsDown: false,
            deepLink: 'mecard://editor',
          ),
          enabled: LiveActivityService.isEnabled,
        ),
      );
      setState(() {
        _recording = true;
        _seconds = 0;
        _error = null;
      });
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _seconds++);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _recording = false;
        _error = '$e';
      });
    }
  }

  Future<void> _finish() async {
    if (_stopping || !_recording) return;
    _timer?.cancel();
    setState(() => _stopping = true);
    try {
      final result = await _session.stop();
      _recording = false;
      unawaited(
        LiveActivityService.clear('recording', dismissImmediately: true),
      );
      if (!mounted) return;
      if (result == null) {
        setState(() {
          _stopping = false;
          _error = '未采集到有效音频，请重试';
        });
        return;
      }
      Navigator.pop(context, result);
    } catch (e) {
      _recording = false;
      if (!mounted) return;
      setState(() {
        _stopping = false;
        _error = '$e';
      });
    }
  }

  Future<void> _cancel() async {
    _timer?.cancel();
    _recording = false;
    unawaited(LiveActivityService.clear('recording', dismissImmediately: true));
    await _session.cancel();
    if (mounted) Navigator.pop(context);
  }

  String _format(int total) {
    final m = total ~/ 60;
    final s = total % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return GlassAlertDialog(
      title: const Text('录制语音'),
      content: SizedBox(
        width: 280,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: (_error != null ? colors.errorContainer : colors.error)
                    .withValues(alpha: _recording ? .16 : .1),
              ),
              child: Icon(
                _recording ? Icons.mic_rounded : Icons.mic_off_rounded,
                size: 32,
                color: colors.error,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              _format(_seconds),
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _stopping
                  ? '正在保存录音…'
                  : _recording
                  ? '正在录音，说完点击下方完成并插入卡片'
                  : _error ?? '准备麦克风中…',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: _error != null ? colors.error : colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      actions: [
        _dialogActions(
          context,
          confirmLabel: _stopping ? '保存中…' : '完成并插入',
          onCancel: _stopping ? null : _cancel,
          onConfirm: _recording && !_stopping ? _finish : null,
        ),
      ],
    );
  }
}
