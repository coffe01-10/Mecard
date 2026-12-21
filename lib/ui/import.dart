part of 'app.dart';

const _newDeckValue = '\u0000new';

/// 导入来源选项，单行全宽紧凑图标+标签液态玻璃切换栏。
const _importSources = <({String kind, String label, IconData icon})>[
  (kind: 'text', label: '文本', icon: Icons.notes_rounded),
  (kind: 'markdown', label: 'Markdown', icon: Icons.article_outlined),
  (kind: 'table', label: '表格', icon: Icons.table_chart_outlined),
  (kind: 'anki', label: 'Anki', icon: Icons.style_outlined),
  (kind: 'package', label: '分享包', icon: Icons.inventory_2_outlined),
];

class _ImportPage extends StatefulWidget {
  const _ImportPage({
    required this.store,
    this.deckId,
    this.initialKind = 'text',
    this.initialMarkdownResult,
    this.initialMarkdownFolder = '',
    this.initialExternal,
  });
  final AppStore store;
  final String? deckId;
  final String initialKind;
  final MarkdownImportResult? initialMarkdownResult;
  final String initialMarkdownFolder;
  final ExternalImport? initialExternal;
  @override
  State<_ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<_ImportPage> {
  final _input = TextEditingController(),
      _markdownInput = TextEditingController(),
      _delimiter = TextEditingController(),
      _answer = TextEditingController(),
      _chapter = TextEditingController(),
      _deckName = TextEditingController(),
      _deckGroup = TextEditingController();
  late String? _deckId = widget.deckId;
  late final _decks = widget.store.decks();
  List<DeckData>? _deckList;
  bool _plain = false, _keep = false, _busy = false;
  bool _restoreAnkiProgress = true;
  bool _mdAutoSync = true;
  MarkdownImportOptions _mdOptions = const MarkdownImportOptions();
  String _mdFileName = '', _mdFilePath = '';
  late String _mdFolderPath = widget.initialMarkdownFolder;
  MarkdownImportResult? _mdResult;
  MarkdownSyncPreview? _mdSyncPreview;
  int _mdPreviewToken = 0;
  int _step = 0;
  late String _kind = widget.initialMarkdownResult != null
      ? 'markdown'
      : widget.initialKind;
  ImportTable? _table;
  String _fileName = '';
  bool _header = true;
  var _question = <int>[0], _answerColumns = <int>[1];
  int? _tagColumn, _chapterColumn;
  ExternalImport? _external;
  List<ImportEntry> _cards = [];
  List<List<ContentIssue>> _cardIssues = const [];
  List<ImportMedia> _media = [];
  Map<String, Uint8List> _pending = {};
  final _excluded = <int>{};

  @override
  void initState() {
    super.initState();
    _chapter.addListener(_onChapterChanged);
    _decks.then((targets) {
      if (mounted) setState(() => _deckList = targets);
    });
    if (widget.initialMarkdownResult != null) {
      _enterMarkdownPreview(widget.initialMarkdownResult!);
    } else if (widget.initialExternal != null) {
      final ext = widget.initialExternal!;
      _external = ext;
      _deckName.text = ext.title;
      _deckGroup.text = _kind == 'package' ? ext.group : '';
    }
  }

  Future<void> _enterMarkdownPreview(MarkdownImportResult result) async {
    setState(() => _busy = true);
    try {
      final targets = await _decks;
      if (!mounted) return;
      final deckId = _deckId ?? targets.firstOrNull?.id ?? _newDeckValue;
      final effectiveDeckId =
          widget.deckId == null &&
              (result.fileName.isNotEmpty || _mdFolderPath.isNotEmpty) &&
              _deckId == null
          ? _newDeckValue
          : deckId;
      final entries = [for (final e in result.entries) e.toImportEntry()];
      final parser = CardSyntaxParser();
      final issues = [for (final c in entries) parser.parse(c.source).issues];
      final preview = effectiveDeckId == _newDeckValue
          ? planMarkdownSync(
              const [],
              result.entries,
              defaultChapter: _chapter.text.trim(),
              autoUpdateExisting: _mdAutoSync,
              keepDuplicates: _keep,
            )
          : await widget.store.previewMarkdownSync(
              effectiveDeckId,
              result.entries,
              chapter: _chapter.text.trim(),
              autoUpdateExisting: _mdAutoSync,
              keepDuplicates: _keep,
            );
      if (!mounted) return;
      setState(() {
        _deckList = targets;
        _deckId = effectiveDeckId;
        if (_deckName.text.trim().isEmpty) {
          _deckName.text = result.title;
        }
        _mdFileName = result.fileName;
        _mdFilePath = result.filePath;
        _mdResult = result;
        _mdSyncPreview = preview;
        _cards = entries;
        _cardIssues = issues;
        _media = result.media;
        _pending = result.mediaById;
        _excluded.clear();
        _step = 1;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickMarkdownFolder() async {
    final folder = await FilePicker.platform.getDirectoryPath(
      dialogTitle: '选择 Markdown / Obsidian 笔记文件夹',
    );
    if (folder == null || folder.trim().isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final files = await scanLocalMarkdownFolder(folder);
      if (files.isEmpty) {
        if (mounted) _toast(context, '该文件夹内没有找到 .md 笔记文件');
        return;
      }
      final folderName =
          folder
              .replaceAll('\\', '/')
              .split('/')
              .where((s) => s.isNotEmpty)
              .lastOrNull ??
          'Markdown 笔记';
      final result = await parseLocalMarkdownFiles(
        files,
        title: folderName,
        options: _mdOptions,
      );
      if (!mounted) return;
      if (result.entries.isEmpty) {
        _toast(context, '扫描了 ${files.length} 个文件，未识别到可导入的卡片');
        return;
      }
      _mdFolderPath = folder.trim();
      await _enterMarkdownPreview(result);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Timer? _chapterDebounce;
  String? _mdCachedDeckId;
  int _mdCachedRevision = -1;
  List<StudyCard>? _mdCachedExisting;

  @override
  void dispose() {
    _chapterDebounce?.cancel();
    _chapter.removeListener(_onChapterChanged);
    for (final c in [
      _input,
      _markdownInput,
      _delimiter,
      _answer,
      _chapter,
      _deckName,
      _deckGroup,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _onChapterChanged() {
    if (_kind == 'markdown' && _step == 1 && _mdResult != null) {
      _chapterDebounce?.cancel();
      _chapterDebounce = Timer(const Duration(milliseconds: 200), () {
        if (mounted) _refreshMarkdownSyncPreview();
      });
    }
  }

  String _safePlatformPath(PlatformFile file) =>
      kIsWeb ? '' : (file.path ?? '').trim();

  Future<void> _refreshMarkdownSyncPreview() async {
    final result = _mdResult;
    if (result == null) return;
    final token = ++_mdPreviewToken;
    final targetDeckId = _deckId;
    final defaultChapter = _chapter.text.trim();
    final List<StudyCard> existing;
    if (targetDeckId == null || targetDeckId == _newDeckValue) {
      existing = const [];
    } else if (_mdCachedExisting != null &&
        _mdCachedDeckId == targetDeckId &&
        _mdCachedRevision == widget.store.revision) {
      existing = _mdCachedExisting!;
    } else {
      final loaded = await widget.store.cardsForUpdate(targetDeckId);
      if (!mounted || token != _mdPreviewToken) return;
      _mdCachedDeckId = targetDeckId;
      _mdCachedRevision = widget.store.revision;
      _mdCachedExisting = loaded;
      existing = loaded;
    }
    final preview = planMarkdownSync(
      existing,
      result.entries,
      defaultChapter: defaultChapter,
      autoUpdateExisting: _mdAutoSync,
      keepDuplicates: _keep,
      excludedIndices: _excluded,
    );
    if (!mounted || token != _mdPreviewToken) return;
    setState(() => _mdSyncPreview = preview);
  }

  Future<PlatformFile?> _pick(
    List<String> extensions, {
    bool preferPath = false,
  }) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: extensions,
      withData: kIsWeb || !preferPath,
    );
    final file = result?.files.firstOrNull;
    if (file == null) return null;
    if (!kIsWeb && preferPath && (file.path?.trim().isNotEmpty ?? false)) {
      return file;
    }
    return file.bytes == null ? null : file;
  }

  void _useTable(ImportTable table, String name) {
    if (table.rows.isEmpty) throw const FormatException('表格中没有内容');
    final mapping = defaultImportTableMapping(table);
    setState(() {
      _table = table;
      _fileName = name;
      _deckName.text = name.replaceFirst(RegExp(r'\.[^.]*$'), '');
      _deckGroup.clear();
      _header = mapping.firstRowHeader;
      _tagColumn = mapping.tags;
      _chapterColumn = mapping.chapter;
      _question = mapping.question;
      _answerColumns = mapping.answer;
    });
  }

  Future<void> _load(Future<ExternalImport> Function() read) async {
    setState(() => _busy = true);
    try {
      final result = await read();
      if (result.entries.isEmpty) {
        throw const FormatException('没有找到可导入的卡片');
      }
      if (mounted) {
        setState(() {
          _external = result;
          _deckName.text = result.title;
          _deckGroup.text = _kind == 'package' ? result.group : '';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _hint(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        height: 1.6,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  Widget _diffTag(String label) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  Widget _glassPanel({
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(16),
  }) => _GlassSurface(
    child: Padding(padding: padding, child: child),
  );

  Widget _field({
    required TextEditingController controller,
    required String label,
    String? hint,
    int minLines = 1,
    int? maxLines = 1,
  }) => _glassPanel(
    padding: EdgeInsets.zero,
    child: TextField(
      controller: controller,
      minLines: minLines,
      maxLines: maxLines,
      contextMenuBuilder: glassTextContextMenuBuilder,
      style: const TextStyle(fontSize: 14, height: 1.5),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontSize: 13),
        hintText: hint,
        alignLabelWithHint: minLines > 1,
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
    ),
  );

  Widget _pickerActionButton({
    required IconData icon,
    required String label,
    required Future<void> Function() onTap,
    String busyLabel = '正在读取…',
  }) => _GlassGroup(
    pill: true,
    child: OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        side: BorderSide.none,
        backgroundColor: Colors.transparent,
        foregroundColor: Theme.of(context).colorScheme.primary,
        minimumSize: const Size(48, 48),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ).merge(LiquidGlassScope.of(context) ? ElasticPress.buttonStyle : null),
      onPressed: _busy ? null : () => _action(context, onTap),
      icon: Icon(icon),
      label: Text(_busy ? busyLabel : label),
    ),
  );

  Widget _filePicker({
    required IconData icon,
    required String label,
    required List<String> extensions,
    required Future<void> Function(PlatformFile file) onPicked,
    bool preferPath = false,
  }) => _pickerActionButton(
    icon: icon,
    label: label,
    onTap: () async {
      final file = await _pick(extensions, preferPath: preferPath);
      if (file != null) await onPicked(file);
    },
  );

  List<Widget> _sourceFields(BuildContext context) => switch (_kind) {
    'markdown' => [
      _filePicker(
        icon: Icons.description_outlined,
        label: '选择 Markdown 文件（.md）',
        extensions: ['md', 'markdown'],
        onPicked: (file) async {
          final text = decodeImportBytes(file.bytes!);
          final path = _safePlatformPath(file);
          setState(() {
            _markdownInput.text = text;
            _mdFileName = file.name;
            _mdFilePath = path;
            _mdFolderPath = '';
            _mdResult = null;
            _mdSyncPreview = null;
            if (_deckName.text.trim().isEmpty) {
              _deckName.text = file.name.replaceFirst(RegExp(r'\.[^.]*$'), '');
            }
          });
        },
      ),
      if (canDirectSyncLocalNotes) ...[
        const SizedBox(height: 10),
        _pickerActionButton(
          icon: Icons.folder_open_rounded,
          label: '选择笔记文件夹批量同步',
          busyLabel: '正在扫描…',
          onTap: _pickMarkdownFolder,
        ),
      ],
      if (_mdFileName.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '已关联笔记：$_mdFileName${_mdFilePath.isNotEmpty ? '（支持自动打包本地相对路径图片）' : '（当前环境暂无法自动读取本地图片）'}',
                  style: const TextStyle(fontSize: 12, height: 1.5),
                ),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _mdFileName = '';
                        _mdFilePath = '';
                      }),
                child: const Text('清除关联'),
              ),
            ],
          ),
        ),
      const SizedBox(height: 16),
      _field(
        controller: _markdownInput,
        label: '或粘贴 Markdown / Obsidian 笔记',
        hint: '支持 YAML 标签、# 标题章节、问题 :: 答案、? / --- 问答、==挖空==、{{c1::挖空}}、公式与图片',
        minLines: 7,
        maxLines: 12,
      ),
      _hint(
        '全程无侵入只读解析，绝不修改你的原 .md 文件；可选在卡片上方或行尾添加 <!-- mecard-id: xxx --> 以在大幅改写题面时也能稳定匹配。',
      ),
      const SizedBox(height: 14),
      _glassPanel(
        padding: EdgeInsets.zero,
        child: AppDisclosureTile(
          key: const PageStorageKey('import-md-rules'),
          tilePadding: const EdgeInsets.symmetric(horizontal: 16),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          expandedAlignment: Alignment.centerLeft,
          title: const Text(
            '解析规则',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            '已启用 ${[_mdOptions.enableInlineColon, _mdOptions.enableQuestionMark, _mdOptions.enableHorizontalRule, _mdOptions.enableCardDelimiter, _mdOptions.enableHighlightCloze, _mdOptions.enableAnkiCloze, _mdOptions.useHeadingsAsChapter, _mdOptions.includeInlineTags].where((e) => e).length} / 8 项 · 点击展开自定义',
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _GlassChoice(
                  label: '单行 :: 问答',
                  selected: _mdOptions.enableInlineColon,
                  onPressed: _busy
                      ? null
                      : () => setState(
                          () => _mdOptions = _mdOptions.copyWith(
                            enableInlineColon: !_mdOptions.enableInlineColon,
                          ),
                        ),
                ),
                _GlassChoice(
                  label: '多行 ? 问答',
                  selected: _mdOptions.enableQuestionMark,
                  onPressed: _busy
                      ? null
                      : () => setState(
                          () => _mdOptions = _mdOptions.copyWith(
                            enableQuestionMark: !_mdOptions.enableQuestionMark,
                          ),
                        ),
                ),
                _GlassChoice(
                  label: '多行 --- 问答',
                  selected: _mdOptions.enableHorizontalRule,
                  onPressed: _busy
                      ? null
                      : () => setState(
                          () => _mdOptions = _mdOptions.copyWith(
                            enableHorizontalRule:
                                !_mdOptions.enableHorizontalRule,
                          ),
                        ),
                ),
                _GlassChoice(
                  label: '===CARD=== 分隔',
                  selected: _mdOptions.enableCardDelimiter,
                  onPressed: _busy
                      ? null
                      : () => setState(
                          () => _mdOptions = _mdOptions.copyWith(
                            enableCardDelimiter:
                                !_mdOptions.enableCardDelimiter,
                          ),
                        ),
                ),
                _GlassChoice(
                  label: '==高亮== 挖空',
                  selected: _mdOptions.enableHighlightCloze,
                  onPressed: _busy
                      ? null
                      : () => setState(
                          () => _mdOptions = _mdOptions.copyWith(
                            enableHighlightCloze:
                                !_mdOptions.enableHighlightCloze,
                          ),
                        ),
                ),
                _GlassChoice(
                  label: '{{c1::}} 挖空',
                  selected: _mdOptions.enableAnkiCloze,
                  onPressed: _busy
                      ? null
                      : () => setState(
                          () => _mdOptions = _mdOptions.copyWith(
                            enableAnkiCloze: !_mdOptions.enableAnkiCloze,
                          ),
                        ),
                ),
                _GlassChoice(
                  label: '标题映射章节',
                  selected: _mdOptions.useHeadingsAsChapter,
                  onPressed: _busy
                      ? null
                      : () => setState(
                          () => _mdOptions = _mdOptions.copyWith(
                            useHeadingsAsChapter:
                                !_mdOptions.useHeadingsAsChapter,
                          ),
                        ),
                ),
                _GlassChoice(
                  label: '提取行内 #标签',
                  selected: _mdOptions.includeInlineTags,
                  onPressed: _busy
                      ? null
                      : () => setState(
                          () => _mdOptions = _mdOptions.copyWith(
                            includeInlineTags: !_mdOptions.includeInlineTags,
                          ),
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    ],
    'table' => [
      _filePicker(
        icon: Icons.table_chart_outlined,
        label: '选择 CSV / Excel 文件',
        extensions: ['csv', 'tsv', 'txt', 'xlsx', 'xls'],
        onPicked: (file) async =>
            _useTable(readTableFile(file.name, file.bytes!), file.name),
      ),
      _hint('支持 xlsx（读取第一张工作表）、CSV 与 TSV。CSV 请使用 UTF-8 编码；单元格按纯文本导入。'),
      if (_table != null) ..._mappingFields(_table!),
    ],
    'anki' => [
      Align(
        alignment: Alignment.centerLeft,
        child: _SettingsPageLink(
          surface: false,
          radius: const BorderRadius.all(Radius.circular(12)),
          page: _ankiMigrationPage,
          builder: (onTap) => TextButton.icon(
            onPressed: _busy ? null : onTap,
            icon: const Icon(Icons.menu_book_outlined, size: 18),
            label: const Text('从 Anki 搬家 · 阅读指南'),
          ),
        ),
      ),
      const SizedBox(height: 8),
      _filePicker(
        icon: Icons.style_outlined,
        label: '选择 Anki 牌组包（.apkg）',
        extensions: ['apkg', 'colpkg'],
        preferPath: true,
        onPicked: (file) async {
          _fileName = file.name;
          final path = _safePlatformPath(file);
          await _load(
            () => !kIsWeb && path.isNotEmpty
                ? readApkgFile(path, control: ImportControl())
                : readApkg(file.bytes!),
          );
        },
      ),
      _hint('保留题答、章节、标签及支持的图片、音频和公式；进入预览后可按需选择是否接续学习记录。'),
      if (_external != null) _summary(context, _external!),
    ],
    'package' => [
      _filePicker(
        icon: Icons.inventory_2_outlined,
        label: '选择牌组分享包（.mdeck）',
        extensions: [deckPackageExtension, 'zip'],
        onPicked: (file) async {
          _fileName = file.name;
          final bytes = file.bytes!;
          await _load(
            () async => kIsWeb
                ? decodeDeckPackage(bytes)
                : await compute(decodeDeckPackage, bytes),
          );
        },
      ),
      _hint('分享包在牌组的更多操作中导出，包含卡片、章节、标签和图片，不含学习记录。'),
      if (_external != null) _summary(context, _external!),
    ],
    _ => [
      _filePicker(
        icon: Icons.upload_file_outlined,
        label: '选择 TXT 文件',
        extensions: ['txt'],
        onPicked: (file) async =>
            setState(() => _input.text = decodeImportBytes(file.bytes!)),
      ),
      const SizedBox(height: 16),
      _field(
        controller: _input,
        label: '或粘贴文本',
        hint: '完整保留原始语法与换行',
        minLines: 7,
        maxLines: 12,
      ),
      const SizedBox(height: 16),
      _GlassSegments<bool>(
        options: const {false: '卡片语法', true: '纯文本'},
        value: _plain,
        stretch: true,
        onChanged: (value) => setState(() => _plain = value),
      ),
      const SizedBox(height: 16),
      _field(
        controller: _delimiter,
        label: '卡片之间的独立分隔行',
        hint: '留空作为一张卡，例如 ===CARD===',
      ),
      _hint('不按空行切卡；--- 专用于分隔问题与答案。分隔行必须与原文完全一致。'),
      _Reveal(
        visible: _plain,
        child: Padding(
          padding: const EdgeInsets.only(top: 16),
          child: _field(
            controller: _answer,
            label: '题答分隔文字',
            hint: '可选，例如 答案：',
          ),
        ),
      ),
    ],
  };

  Widget _ankiMigration(List<ImportEntry> entries) {
    final report = _external?.anki;
    if (_kind != 'anki' || report == null) return const SizedBox.shrink();
    final available = entries.where((e) => e.reviews.isNotEmpty).length;
    final continuing = _restoreAnkiProgress ? available : 0;
    final restarting = entries
        .where(
          (e) =>
              e.previouslyStudied &&
              (!_restoreAnkiProgress || e.reviews.isEmpty),
        )
        .length;
    final merged = entries.fold<int>(0, (n, e) => n + e.sourceCards - 1);
    final skipped = report.sourceCards - report.convertedCards;
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 16),
      child: _glassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Anki 迁移说明',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            _hint(
              '原包 ${report.sourceCards} 张卡片、${report.reviewLogs} 条复习日志。'
              '${merged > 0 ? '挖空合并减少 $merged 张。' : ''}'
              '${skipped > 0 ? '$skipped 张因缺少可转换的模板或内容而跳过。' : ''}',
            ),
            GlassSwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('根据复习记录接续学习', style: TextStyle(fontSize: 14)),
              subtitle: Text(
                '当前选择中 $available 张有可用记录',
                style: const TextStyle(fontSize: 12),
              ),
              value: _restoreAnkiProgress,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _restoreAnkiProgress = value),
            ),
            Text(
              '当前选择 ${entries.length} 张：$continuing 张接续记忆，'
              '${entries.length - continuing} 张从新卡开始。',
              style: const TextStyle(fontSize: 13, height: 1.6),
            ),
            if (restarting > 0)
              _hint(
                '其中 $restarting 张曾有学习进度，将从新卡重新学习。'
                '合并挖空、已重置或缺少有效记录的卡片无法接续。',
              ),
            _hint(
              '全部 ${entries.length} 张由目标牌组算法重新排期，不保留 Anki 到期日、'
              '间隔、算法参数、暂停或搁置状态及原统计。有效评分按时间换算为初始记忆状态，'
              '这是近似迁移，不等同于还原 Anki 排期。',
            ),
            _hint('仅进入资料库，不自动加入计划。按当前勾选统计；重复卡默认跳过，已有卡片及进度不修改。'),
          ],
        ),
      ),
    );
  }

  Widget _summary(BuildContext context, ExternalImport data) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: _glassPanel(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            data.title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            '${data.entries.length} 张卡片 · ${data.media.length} 个媒体文件 · $_fileName',
            style: const TextStyle(fontSize: 13),
          ),
          for (final warning in data.warnings)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                warning,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
        ],
      ),
    ),
  );

  List<Widget> _mappingFields(ImportTable table) {
    final headers = table.headers(_header);
    final rows = table.rows.length - (_header ? 1 : 0);
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
    );
    Widget columns(List<int> value, ValueChanged<List<int>> onChanged) =>
        _GlassGooSurface(
          enabled: headers.length <= 6,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < headers.length; i++)
                _GlassChoice(
                  label: headers[i],
                  selected: value.contains(i),
                  onPressed: () => setState(
                    () => onChanged(
                      value.contains(i)
                          ? value.where((column) => column != i).toList()
                          : ([...value, i]..sort()),
                    ),
                  ),
                ),
            ],
          ),
        );
    Widget column(int? value, ValueChanged<int?> onChanged) => _GlassGooSurface(
      enabled: headers.length + 1 <= 6,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _GlassChoice(
            label: '不使用',
            selected: value == null,
            onPressed: () => setState(() => onChanged(null)),
          ),
          for (var i = 0; i < headers.length; i++)
            _GlassChoice(
              label: headers[i],
              selected: value == i,
              onPressed: () => setState(() => onChanged(i)),
            ),
        ],
      ),
    );
    return [
      const SizedBox(height: 16),
      Text('$_fileName · ${table.columnCount} 列 · $rows 行'),
      const SizedBox(height: 12),
      _glassPanel(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: GlassSwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('首行是表头', style: TextStyle(fontSize: 14)),
          value: _header,
          onChanged: (value) => setState(() => _header = value),
        ),
      ),
      label('问题'),
      columns(_question, (v) => _question = v),
      label('答案'),
      columns(_answerColumns, (v) => _answerColumns = v),
      _hint('选中多列时按顺序换行合并。'),
      label('标签'),
      column(_tagColumn, (v) => _tagColumn = v),
      _hint('一个单元格可写多个标签，用空格、逗号或分号分隔。'),
      label('章节'),
      column(_chapterColumn, (v) => _chapterColumn = v),
    ];
  }

  List<ImportEntry> _collect() => switch (_kind) {
    'table' =>
      _table == null
          ? []
          : tableEntries(
              _table!,
              TableMapping(
                firstRowHeader: _header,
                question: _question,
                answer: _answerColumns,
                tags: _tagColumn,
                chapter: _chapterColumn,
              ),
            ),
    'anki' || 'package' => _external?.entries ?? [],
    _ => splitImport(
      _input.text,
      delimiter: _delimiter.text,
      answerDelimiter: _answer.text,
      plain: _plain,
    ).map(ImportEntry.new).toList(),
  };

  Future<void> _next(BuildContext context) async {
    if (_step == 0) {
      if (_kind == 'markdown') {
        if (_markdownInput.text.trim().isEmpty) {
          _toast(context, '请先选择 Markdown 文件或粘贴笔记内容');
          return;
        }
        setState(() => _busy = true);
        try {
          final result = await parseMarkdownNotes(
            _markdownInput.text,
            fileName: _mdFileName,
            filePath: _mdFilePath,
            options: _mdOptions,
            localMediaReader: createLocalMarkdownMediaReader(
              _mdFilePath.isEmpty ? null : _mdFilePath,
            ),
          );
          if (!context.mounted) return;
          if (result.entries.isEmpty) {
            _toast(context, '未识别到可导入的卡片，请检查写卡语法或解析规则开关');
            return;
          }
          final targets = await _decks;
          if (!mounted) return;
          final deckId = _deckId ?? targets.firstOrNull?.id ?? _newDeckValue;
          final effectiveDeckId =
              widget.deckId == null && _mdFileName.isNotEmpty && _deckId == null
              ? _newDeckValue
              : deckId;
          final entries = [for (final e in result.entries) e.toImportEntry()];
          final parser = CardSyntaxParser();
          final issues = [
            for (final c in entries) parser.parse(c.source).issues,
          ];
          final preview = effectiveDeckId == _newDeckValue
              ? planMarkdownSync(
                  const [],
                  result.entries,
                  defaultChapter: _chapter.text.trim(),
                  autoUpdateExisting: _mdAutoSync,
                  keepDuplicates: _keep,
                )
              : await widget.store.previewMarkdownSync(
                  effectiveDeckId,
                  result.entries,
                  chapter: _chapter.text.trim(),
                  autoUpdateExisting: _mdAutoSync,
                  keepDuplicates: _keep,
                );
          if (!mounted) return;
          setState(() {
            _deckList = targets;
            _deckId = effectiveDeckId;
            if (_deckName.text.trim().isEmpty) {
              _deckName.text = result.title;
            }
            _mdResult = result;
            _mdSyncPreview = preview;
            _cards = entries;
            _cardIssues = issues;
            _media = result.media;
            _pending = result.mediaById;
            _excluded.clear();
            _step = 1;
          });
        } finally {
          if (mounted) setState(() => _busy = false);
        }
        return;
      }
      if (_kind == 'table' && _table != null && _question.isEmpty) {
        _toast(context, '请至少选择一列作为问题');
        return;
      }
      final cards = _collect();
      if (cards.isEmpty) {
        _toast(context, _kind == 'text' ? '请先粘贴或选择文本' : '请先选择包含卡片的文件');
        return;
      }
      setState(() => _busy = true);
      try {
        final targets = await _decks;
        if (!mounted) return;
        final external = _kind == 'anki' || _kind == 'package';
        final parser = CardSyntaxParser();
        final issues = [for (final c in cards) parser.parse(c.source).issues];
        setState(() {
          _deckList = targets;
          _deckId ??= targets.firstOrNull?.id ?? _newDeckValue;
          _cards = cards;
          _cardIssues = issues;
          _media = external ? _external!.media : [];
          _pending = external ? _external!.mediaById : {};
          _excluded.clear();
          // 文件来源默认导入同名新牌组，避免混进当前牌组。
          if (_kind != 'text' && widget.deckId == null) {
            _deckId = _newDeckValue;
          }
          _step = 1;
        });
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    if (_kind == 'markdown' && _mdResult != null) {
      final preview = _mdSyncPreview;
      var actionable = 0;
      for (var i = 0; i < _mdResult!.entries.length; i++) {
        if (_excluded.contains(i)) continue;
        final item = preview != null && i < preview.items.length
            ? preview.items[i]
            : null;
        if (item?.kind == MarkdownSyncKind.unchanged) continue;
        actionable++;
      }
      if (actionable == 0) {
        _toast(context, '当前没有需要新增或修订的卡片');
        return;
      }
      if (_deckId == _newDeckValue && _deckName.text.trim().isEmpty) {
        _toast(context, '请填写新牌组名称');
        return;
      }
      setState(() => _busy = true);
      try {
        var deckId = _deckId!;
        if (deckId == _newDeckValue) {
          deckId = (await widget.store.createDeck(
            _deckName.text.trim(),
            group: _deckGroup.text.trim(),
          )).id;
        }
        final result = await widget.store.syncMarkdownEntries(
          deckId,
          _mdResult!.entries,
          chapter: _chapter.text.trim(),
          autoUpdateExisting: _mdAutoSync,
          keepDuplicates: _keep,
          excludedIndices: Set<int>.of(_excluded),
          media: _media,
        );
        if (_mdFolderPath.isNotEmpty) {
          await widget.store.setDeckNoteFolder(deckId, _mdFolderPath);
        }
        if (context.mounted) {
          Navigator.pop(context);
          final message = result.updated > 0
              ? '同步完成：新增 ${result.added} 张，修订 ${result.updated} 张（已保留学习进度，可在批量修订中撤销），无变化 ${result.unchanged} 张。'
              : '已导入 ${result.added} 张，跳过无变化 ${result.unchanged} 张。到牌组中选卡加入计划。';
          _toast(context, message);
        }
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    final selected = [
      for (var i = 0; i < _cards.length; i++)
        if (!_excluded.contains(i)) _cards[i],
    ];
    if (selected.isEmpty) {
      _toast(context, '至少选择一张卡片');
      return;
    }
    if (_deckId == _newDeckValue && _deckName.text.trim().isEmpty) {
      _toast(context, '请填写新牌组名称');
      return;
    }
    setState(() => _busy = true);
    try {
      var deckId = _deckId!;
      if (deckId == _newDeckValue) {
        final shared = _kind == 'package';
        deckId = (await widget.store.createDeck(
          _deckName.text.trim(),
          description: shared ? _external!.description : '',
          group: _deckGroup.text.trim(),
        )).id;
      }
      final result = await widget.store.importEntries(
        deckId,
        selected,
        chapter: _chapter.text.trim(),
        keepDuplicates: _keep,
        media: _media,
        restoreAnkiProgress: _kind == 'anki' && _restoreAnkiProgress,
      );
      if (context.mounted) {
        Navigator.pop(context);
        _toast(
          context,
          '已导入 ${result.added} 张，跳过重复 ${result.skipped} 张。到牌组中选卡加入计划。',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _matchLabel(MarkdownMatchBy by) => switch (by) {
    MarkdownMatchBy.anchorId => '锚点匹配',
    MarkdownMatchBy.noteLocation => '笔记位置匹配',
    MarkdownMatchBy.exactSource => '源码匹配',
    MarkdownMatchBy.none => '',
  };

  Widget _markdownSummary(BuildContext context) {
    final result = _mdResult;
    final preview = _mdSyncPreview;
    if (_kind != 'markdown' || result == null || preview == null) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    final selectedAdded = preview.addedItems
        .where((item) => !_excluded.contains(item.index))
        .length;
    final selectedUpdated = preview.updatedItems
        .where((item) => !_excluded.contains(item.index))
        .length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: _glassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              result.fileName.isNotEmpty
                  ? 'Markdown 同步预览 · ${result.fileName}'
                  : 'Markdown 同步预览',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _Pill('新增 ${preview.addedCount} 张'),
                _Pill('修订 ${preview.updatedCount} 张'),
                _Pill('无变化 ${preview.unchangedCount} 张'),
                if (result.media.isNotEmpty)
                  _Pill('图片 ${result.media.length} 个'),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '已勾选：新增 $selectedAdded 张 · 修订 $selectedUpdated 张（无变化卡片自动跳过）',
              style: TextStyle(
                fontSize: 12,
                color: colors.onSurfaceVariant,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 6),
            GlassSwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                '匹配已有笔记卡片时自动增量修订',
                style: TextStyle(fontSize: 14),
              ),
              subtitle: const Text(
                '修订卡保留原有 FSRS 记忆状态与复习历史，并支持撤销',
                style: TextStyle(fontSize: 11),
              ),
              value: _mdAutoSync,
              onChanged: _busy
                  ? null
                  : (value) {
                      setState(() => _mdAutoSync = value);
                      _refreshMarkdownSyncPreview();
                    },
            ),
            for (final warning in result.warnings)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  warning,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.error,
                    height: 1.4,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _markdownDiffSection(BuildContext context, MarkdownSyncItem item) {
    final before = item.before!;
    final after = item.after!;
    final colors = Theme.of(context).colorScheme;
    final metaChanges = <String>[
      if (before.chapter != after.chapter)
        '章节：${before.chapter.isEmpty ? '无' : before.chapter} → ${after.chapter.isEmpty ? '无' : after.chapter}',
      if (!listEquals(before.tags, after.tags))
        '标签：${before.tags.isEmpty ? '无' : before.tags.join('、')} → ${after.tags.isEmpty ? '无' : after.tags.join('、')}',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (metaChanges.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              metaChanges.join('\n'),
              style: TextStyle(
                fontSize: 12,
                color: colors.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
        _diffTag('修改前'),
        ContentView(
          key: ValueKey('md-diff-before-${item.index}'),
          source: before.source,
          store: widget.store,
          fontSize: 14,
          pendingMedia: _pending,
        ),
        const SizedBox(height: 12),
        _diffTag('修改后'),
        ContentView(
          key: ValueKey('md-diff-after-${item.index}'),
          source: after.source,
          store: widget.store,
          fontSize: 14,
          pendingMedia: _pending,
        ),
      ],
    );
  }

  Widget _preview(BuildContext context, int i) {
    final card = _cards[i];
    final issues = i < _cardIssues.length
        ? _cardIssues[i]
        : const <ContentIssue>[];
    final mdItem =
        _kind == 'markdown' &&
            _mdSyncPreview != null &&
            i < _mdSyncPreview!.items.length
        ? _mdSyncPreview!.items[i]
        : null;
    final colors = Theme.of(context).colorScheme;
    final meta = [
      if (card.chapter.isNotEmpty) '章节 ${card.chapter}',
      if (card.tags.isNotEmpty) '标签 ${card.tags.join('、')}',
      if (mdItem != null && mdItem.entry.noteSource.anchorId.isNotEmpty)
        '锚点 ${mdItem.entry.noteSource.anchorId}',
      if (_kind == 'anki')
        _restoreAnkiProgress && card.reviews.isNotEmpty
            ? '接续 ${card.reviews.length} 次评分'
            : card.previouslyStudied
            ? '学习进度重置为新卡'
            : '从新卡开始',
    ];
    final isUnchanged = mdItem?.kind == MarkdownSyncKind.unchanged;
    final isUpdated = mdItem?.kind == MarkdownSyncKind.updated;
    final statusBadge = mdItem == null
        ? null
        : switch (mdItem.kind) {
            MarkdownSyncKind.added => (
              label: '新增',
              bg: colors.primaryContainer,
              fg: colors.onPrimaryContainer,
            ),
            MarkdownSyncKind.updated => (
              label:
                  '修订${_matchLabel(mdItem.matchedBy).isEmpty ? '' : ' · ${_matchLabel(mdItem.matchedBy)}'}',
              bg: colors.tertiaryContainer,
              fg: colors.onTertiaryContainer,
            ),
            MarkdownSyncKind.unchanged => (
              label: '无变化',
              bg: colors.surfaceContainerHighest,
              fg: colors.onSurfaceVariant,
            ),
          };
    return Padding(
      key: ValueKey('import-preview-card-$i'),
      padding: const EdgeInsets.only(bottom: 12),
      child: _glassPanel(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppCheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '卡片 ${i + 1}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (statusBadge != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: statusBadge.bg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        statusBadge.label,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: statusBadge.fg,
                        ),
                      ),
                    ),
                ],
              ),
              subtitle: meta.isEmpty
                  ? null
                  : Text(
                      meta.join(' · '),
                      style: const TextStyle(fontSize: 12),
                    ),
              value: !isUnchanged && !_excluded.contains(i),
              onChanged: isUnchanged
                  ? null
                  : (v) {
                      setState(() {
                        v! ? _excluded.remove(i) : _excluded.add(i);
                      });
                      if (mdItem != null) _refreshMarkdownSyncPreview();
                    },
            ),
            if (isUpdated && mdItem != null)
              _markdownDiffSection(context, mdItem)
            else
              ContentView(
                key: ValueKey('import-preview-content-$i'),
                source: card.source,
                store: widget.store,
                fontSize: 14,
                pendingMedia: _pending,
              ),
            if (mdItem != null)
              ...mdItem.entry.warnings.map(
                (w) => Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    w,
                    style: TextStyle(fontSize: 12, color: colors.error),
                  ),
                ),
              ),
            ...issues.map(
              (e) => Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  e.message,
                  style: TextStyle(fontSize: 12, color: colors.error),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _targetFields() {
    final decks = _deckList ?? const <DeckData>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_kind == 'anki')
          _ankiMigration([
            for (var i = 0; i < _cards.length; i++)
              if (!_excluded.contains(i)) _cards[i],
          ]),
        if (_kind == 'markdown') _markdownSummary(context),
        // 进入预览前已加载完牌组列表，直接同步渲染，避免回滚到顶部时加载占位跳高。
        _glassPanel(
          padding: EdgeInsets.zero,
          child: _AppearanceMenu<String>(
            title: '目标牌组',
            value: _deckId!,
            options: {
              for (final deck in decks) deck.id: deck.name,
              _newDeckValue: '新建牌组',
            },
            onChanged: (value) {
              setState(() => _deckId = value);
              if (_kind == 'markdown') _refreshMarkdownSyncPreview();
            },
          ),
        ),
        if (_deckId == _newDeckValue) ...[
          const SizedBox(height: 12),
          _field(controller: _deckName, label: '新牌组名称'),
          const SizedBox(height: 12),
          _field(controller: _deckGroup, label: '存放分类（可选）', hint: '例如：专业课、英语'),
          _hint('新牌组会显示在“牌组”页；未填写分类时，可在“全部”中找到。'),
        ],
        const SizedBox(height: 12),
        _field(controller: _chapter, label: '目标章节（可选）'),
        if (_cards.any((card) => card.chapter.isNotEmpty))
          _hint('已带章节的卡片保留原章节'),
        const SizedBox(height: 12),
        _glassPanel(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: GlassSwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('保留重复卡片', style: TextStyle(fontSize: 14)),
            subtitle: const Text(
              '默认跳过该牌组中源码相同的内容',
              style: TextStyle(fontSize: 11),
            ),
            value: _keep,
            onChanged: (value) {
              setState(() => _keep = value);
              if (_kind == 'markdown') _refreshMarkdownSyncPreview();
            },
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _steps() {
    final colors = Theme.of(context).colorScheme;
    final current = _busy && _step == 1 ? 2 : _step;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: _glassPanel(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        child: Row(
          children: [
            for (var i = 0; i < 3; i++)
              Expanded(
                child: Text(
                  '${i < current ? '✓' : i + 1} ${['选择来源', '检查预览', '导入资料库'][i]}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: i == current
                        ? colors.primary
                        : colors.onSurfaceVariant,
                    fontWeight: i == current
                        ? FontWeight.w600
                        : FontWeight.normal,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _sourceSelector(BuildContext context) {
    final selected = _importSources.indexWhere((s) => s.kind == _kind);
    final height = FloatingNavigationBar.compactHeightOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final minRequired = _importSources.length * 58.0;
        final needsScroll =
            constraints.maxWidth.isFinite && minRequired > constraints.maxWidth;
        final bar = SizedBox(
          width: needsScroll ? minRequired : constraints.maxWidth,
          height: height,
          child: FloatingNavigationBar(
            compact: true,
            destinations: [
              for (final source in _importSources)
                NavigationDockDestination(
                  glyph: source.icon,
                  label: source.label,
                ),
            ],
            selectedIndex: selected < 0 ? 0 : selected,
            onSelected: (index) {
              if (_busy || index == selected) return;
              setState(() {
                _kind = _importSources[index].kind;
                _external = null;
                _table = null;
                _mdResult = null;
                _mdSyncPreview = null;
                _fileName = '';
              });
            },
          ),
        );
        if (!needsScroll) return bar;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: bar,
        );
      },
    );
  }

  Widget _body() => Builder(
    builder: (context) {
      final topPadding = MediaQuery.paddingOf(context).top + 12;
      final bottomPadding = MediaQuery.paddingOf(context).bottom + 96;
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: _ContentTransition(
            child: _step == 0
                ? ListView(
                    key: const PageStorageKey('import-source'),
                    padding: EdgeInsets.fromLTRB(
                      16,
                      topPadding,
                      16,
                      bottomPadding,
                    ),
                    children: [
                      _steps(),
                      _sourceSelector(context),
                      const SizedBox(height: 16),
                      _ContentTransition(
                        child: Column(
                          key: ValueKey(_kind),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: _sourceFields(context),
                        ),
                      ),
                    ],
                  )
                : CustomScrollView(
                    key: const PageStorageKey('import-preview'),
                    // 将顶部配置表单与变高预览卡片拆分到独立 Sliver，避免回收重排触发回弹抽搐。
                    scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(16, topPadding, 16, 0),
                        sliver: SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [_steps(), _targetFields()],
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPadding),
                        sliver: SliverList.builder(
                          itemCount: _cards.length,
                          itemBuilder: _preview,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      );
    },
  );

  String _primaryButtonLabel() {
    if (_busy) return _step == 0 ? '正在读取…' : '正在导入…';
    if (_step == 0) return '预览卡片';
    if (_kind == 'markdown' && _mdSyncPreview != null) {
      final added = _mdSyncPreview!.addedItems
          .where((item) => !_excluded.contains(item.index))
          .length;
      final updated = _mdSyncPreview!.updatedItems
          .where((item) => !_excluded.contains(item.index))
          .length;
      if (added > 0 && updated > 0) return '同步 $added 张新增 · $updated 张修订';
      if (updated > 0) return '修订 $updated 张卡片';
      if (added > 0) return '导入 $added 张卡片';
      return '无可同步的卡片';
    }
    return '导入 ${_cards.length - _excluded.length} 张卡片';
  }

  Widget _footer() => FloatingHeader(
    backgroundColor: _settingsCanvas(Theme.of(context).colorScheme),
    reverse: true,
    overhang: 24,
    child: Align(
      alignment: Alignment.bottomCenter,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: _GlassGooSurface(
              child: Row(
                children: [
                  if (_step > 0) ...[
                    _GlassGroup(
                      pill: true,
                      child: SizedBox(
                        height: 48,
                        child: TextButton(
                          style:
                              TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                ),
                                visualDensity: VisualDensity.standard,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ).merge(
                                LiquidGlassScope.of(context)
                                    ? ElasticPress.buttonStyle
                                    : null,
                              ),
                          onPressed: _busy
                              ? null
                              : () => setState(() => _step = 0),
                          child: const Text(
                            '返回修改',
                            style: TextStyle(fontSize: 14),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: _GlassGroup(
                      pill: true,
                      tintColor: Theme.of(context).colorScheme.primaryContainer,
                      child: SizedBox(
                        height: 48,
                        child: TextButton(
                          style:
                              TextButton.styleFrom(
                                foregroundColor: Theme.of(context)
                                    .colorScheme
                                    .onPrimaryContainer,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                visualDensity: VisualDensity.standard,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ).merge(
                                LiquidGlassScope.of(context)
                                    ? ElasticPress.buttonStyle
                                    : null,
                              ),
                          onPressed: _busy
                              ? null
                              : () => _action(context, () => _next(context)),
                          child: Text(
                            _primaryButtonLabel(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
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
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _step == 0 && !_busy,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && !_busy && _step > 0) {
        setState(() => _step = 0);
      }
    },
    child: _SettingsScaffold(
      title: '导入卡片',
      actions: _step == 1 && _cards.length > 1
          ? [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 12),
                child: _GlassChoice(
                  compact: true,
                  label: _excluded.isEmpty ? '取消全选' : '全选',
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          if (_excluded.isEmpty) {
                            _excluded.addAll(
                              List.generate(_cards.length, (i) => i),
                            );
                          } else {
                            _excluded.clear();
                          }
                        }),
                ),
              ),
            ]
          : null,
      body: _body(),
      bottomNavigationBar: _footer(),
    ),
  );
}
