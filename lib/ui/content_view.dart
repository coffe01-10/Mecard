import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_math_fork/tex.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import 'glass/adaptive_controls.dart';
import '../content/card_syntax.dart';
import '../content/image_mask.dart';
import '../content/math_tex.dart';
import '../content/speech.dart';
import '../data/app_store.dart';
import '../domain/entities.dart' show Preferences;
import 'adaptive_image.dart';
import 'audio.dart';
import 'code_highlight.dart';
import 'glass/compat.dart' show GlassContext;
import 'glass/dialog.dart';
import 'glass/haptics.dart';
import 'glass/liquid_glass.dart' show LiquidGlassScope, glassFillOf;
import 'glass/text_context_menu.dart';
import 'image_mask_view.dart';
import 'speech.dart';
import 'speech_controller.dart';

final _answerSepRe = RegExp(r'^---[ \t]*\r?$', multiLine: true);
final _bgHexParamRe = RegExp(r'^!!([0-9a-fA-F]{6}|[0-9a-fA-F]{3})$');
final _fgHexParamRe = RegExp(r'^!([0-9a-fA-F]{6}|[0-9a-fA-F]{3})$');
final _sharedContentParser = CardSyntaxParser();

/// 有界跨组件卡片语法树 LRU 缓存，消除学习页预检题型与 ContentView 挂载时的双重重复解析。
final _parsedContentCache = <String, ParsedContent>{};
const _maxParsedContentCache = 64;

/// 归一化并解析卡片语法（带受限 LRU 缓存）。
ParsedContent parseCardContentCached(
  String source, {
  bool stripDuplicateFront = false,
}) {
  var effective = source;
  if (stripDuplicateFront) {
    final separator = _answerSepRe.firstMatch(effective);
    if (separator != null) {
      final question = effective.substring(0, separator.start).trim();
      final answer = effective.substring(separator.end).trimLeft();
      if (question.isNotEmpty && answer.startsWith(question)) {
        final rest = answer.substring(question.length);
        if ((rest.startsWith('\n') || rest.startsWith('\r\n')) &&
            rest.trim().isNotEmpty) {
          effective =
              '${effective.substring(0, separator.end)}\n${rest.trimLeft()}';
        }
      }
    }
  }
  final cached = _parsedContentCache.remove(effective);
  if (cached != null) {
    _parsedContentCache[effective] = cached;
    return cached;
  }
  final parsed = _sharedContentParser.parse(effective);
  if (effective.length <= 16384) {
    _parsedContentCache[effective] = parsed;
    if (_parsedContentCache.length > _maxParsedContentCache) {
      _parsedContentCache.remove(_parsedContentCache.keys.first);
    }
  }
  return parsed;
}

String _hiddenClozeLabel(ContentNode node) {
  final group = node.params.firstOrNull ?? '1';
  final hint = node.param('hint/');
  return hint == null || hint.isEmpty ? '··· $group' : '··· $group · $hint';
}

/// 用于考场的语义标签和成绩摘要，按原题结构取出仍可显示的文字。
String maskedContentText(Iterable<ContentNode> nodes) {
  String text(ContentNode node) {
    if (node.kind == 'F') return _hiddenClozeLabel(node);
    if (node.kind == 'E' && formulaClozeGroups(node.text).isNotEmpty) {
      return '[公式挖空]';
    }
    if (node.table case final table?) {
      final rows = [table.headers, ...table.rows];
      final cells = rows.map((row) => row.map(maskedContentText).join(' '));
      return '${cells.join('\n')}\n';
    }
    if (node.kind == 'P' || node.kind == 'Quote') {
      return '${maskedContentText(node.children)}\n';
    }
    if (node.children.isNotEmpty) return maskedContentText(node.children);
    return ParsedContent([node], const []).plainText;
  }

  return nodes.map(text).join();
}

/// 有界跨实例 TeX 语法树借还池（Lease Pool）：
/// 同一棵 `SyntaxTree`（内部携带 `GlobalKey`）同一时刻最多只借给一个已挂载的 `_CachedMathView`，
/// 卸载或切换公式时自动归还池中，兼得「零 Duplicate GlobalKey 冲突」与「跨组件/切卡/滚动免重复解析」。
class _TexAstPool {
  static const _maxTotalEntries = 256;
  static const _maxPerFormula = 8;
  static const _maxTexLength = 2048;
  static final _pool = <String, List<SyntaxTree>>{};
  static final _errorCache = <String, ParseException>{};
  static var _totalEntries = 0;

  static SyntaxTree? checkout(String tex) {
    final bucket = _pool.remove(tex);
    if (bucket == null || bucket.isEmpty) return null;
    final tree = bucket.removeLast();
    _totalEntries--;
    if (bucket.isNotEmpty) {
      _pool[tex] = bucket;
    }
    return tree;
  }

  static void release(String tex, SyntaxTree tree) {
    if (tex.length > _maxTexLength) return;
    final bucket = _pool.remove(tex) ?? <SyntaxTree>[];
    if (bucket.length < _maxPerFormula) {
      bucket.add(tree);
      _totalEntries++;
    }
    _pool[tex] = bucket;
    while (_totalEntries > _maxTotalEntries && _pool.isNotEmpty) {
      final oldestKey = _pool.keys.first;
      final oldest = _pool.remove(oldestKey)!;
      _totalEntries -= oldest.length;
    }
  }

  static ParseException? cachedError(String tex) {
    final err = _errorCache.remove(tex);
    if (err != null) _errorCache[tex] = err;
    return err;
  }

  static void cacheError(String tex, ParseException err) {
    if (tex.length > _maxTexLength) return;
    _errorCache.remove(tex);
    _errorCache[tex] = err;
    if (_errorCache.length > 64) {
      _errorCache.remove(_errorCache.keys.first);
    }
  }
}

final _tableWeightsCache = Expando<List<double>>('_tableWeights');

/// 结合有界借还池缓存公式语法树：
/// 同一组件重建及跨组件/切卡复用均免重复解析 TeX，同时保证同屏多个相同公式各自拥有独立 GlobalKey。
class _CachedMathView extends StatefulWidget {
  const _CachedMathView({
    required this.tex,
    required this.mathStyle,
    required this.textStyle,
    required this.onErrorFallback,
  });

  final String tex;
  final MathStyle mathStyle;
  final TextStyle textStyle;
  final Widget Function(FlutterMathException) onErrorFallback;

  @override
  State<_CachedMathView> createState() => _CachedMathViewState();
}

class _CachedMathViewState extends State<_CachedMathView> {
  SyntaxTree? _ast;
  String? _leasedTex;
  ParseException? _error;

  @override
  void initState() {
    super.initState();
    _acquire(widget.tex);
  }

  @override
  void didUpdateWidget(_CachedMathView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tex != widget.tex) {
      _acquire(widget.tex);
    }
  }

  @override
  void dispose() {
    _releaseCurrent();
    super.dispose();
  }

  void _releaseCurrent() {
    final tree = _ast;
    final tex = _leasedTex;
    _ast = null;
    _leasedTex = null;
    if (tree != null && tex != null) {
      _TexAstPool.release(tex, tree);
    }
  }

  void _acquire(String tex) {
    _releaseCurrent();
    _error = null;
    final knownErr = _TexAstPool.cachedError(tex);
    if (knownErr != null) {
      _error = knownErr;
      return;
    }
    final pooled = _TexAstPool.checkout(tex);
    if (pooled != null) {
      _ast = pooled;
      _leasedTex = tex;
      return;
    }
    try {
      _ast = SyntaxTree(
        greenRoot: TexParser(tex, const TexParserSettings()).parse(),
      );
      _leasedTex = tex;
    } on ParseException catch (e) {
      _error = e;
      _TexAstPool.cacheError(tex, e);
    } on Object catch (e) {
      final err = ParseException(
        'Unsanitized parse exception detected: $e. '
        'Please report this error with corresponding input.',
      );
      _error = err;
      _TexAstPool.cacheError(tex, err);
    }
  }

  @override
  Widget build(BuildContext context) => Math(
    ast: _ast,
    parseError: _error,
    mathStyle: widget.mathStyle,
    textStyle: widget.textStyle,
    onErrorFallback: widget.onErrorFallback,
  );
}

class CardReferenceScope extends InheritedWidget {
  const CardReferenceScope({
    super.key,
    required this.pageBuilder,
    required super.child,
  });
  final Widget Function(String id) pageBuilder;

  static CardReferenceScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CardReferenceScope>();

  @override
  bool updateShouldNotify(CardReferenceScope oldWidget) =>
      pageBuilder != oldWidget.pageBuilder;
}

class ContentView extends StatefulWidget {
  const ContentView({
    super.key,
    required this.source,
    required this.store,
    this.revealed = true,
    this.interactive = true,
    this.replaceImages = false,
    this.pendingMedia = const {},
    this.fontSize,
    this.autoPlay = false,
    this.compact = false,
    this.onTypeSubmitted,
    this.showProgressiveHintButton = false,
    this.lockClozeAndMaskReveal = false,
    this.onObjectiveProgressChanged,
  });
  final String source;
  final AppStore store;
  final bool revealed, interactive, replaceImages;

  /// 学习与详情可自动播放；编辑器、导入和批量修订预览始终使用默认关闭。
  final bool autoPlay;

  /// 背诵时收紧段落与媒体间距，让正文优先占用屏幕。
  final bool compact;

  /// 导入预览等紧凑视图可独立设置，学习视图仍使用阅读偏好。
  final double? fontSize;

  /// 尚未写入媒体库的文件，例如导入预览中的图片和音频。
  final Map<String, Uint8List> pendingMedia;

  /// 拼写输入框按回车提交时的回调，供学习/专项练习页直接触发揭晓。
  final VoidCallback? onTypeSubmitted;

  final bool showProgressiveHintButton;

  /// 保留原题与作答交互，锁住揭晓前可独立打开的答案或引用。
  final bool lockClozeAndMaskReveal;

  /// 用户更新选择、配对或拼写输入后即时通知宿主。
  final VoidCallback? onObjectiveProgressChanged;

  @override
  State<ContentView> createState() => ContentViewState();
}

class _ChoiceAttempt {
  _ChoiceAttempt(this.question)
    : order = List.generate(question.options.length, (i) => i) {
    if (!question.fixed) order.shuffle();
  }
  final ChoiceQuestion question;
  final List<int> order;
  final selected = <int>{};
  bool submitted = false;
}

class _MatchAttempt {
  _MatchAttempt(this.question)
    : rightOrder = List.generate(question.pairs.length, (i) => i) {
    if (!question.fixed && rightOrder.length >= 2) {
      for (var attempt = 0; attempt < 4; attempt++) {
        rightOrder.shuffle();
        var same = true;
        for (var i = 0; i < rightOrder.length; i++) {
          if (rightOrder[i] != i) {
            same = false;
            break;
          }
        }
        if (!same) break;
      }
    }
  }

  final MatchQuestion question;
  final List<int> rightOrder;
  // leftIndex -> rightIndex
  final pairs = <int, int>{};
  // leftIndex -> 1-based 显示徽章编号
  final badges = <int, int>{};
  int? activeLeft;
  int? activeRight;
  bool submitted = false;

  int get matchedCount => pairs.length;
  bool get isComplete => pairs.length == question.pairs.length;

  int? leftForRight(int rightIdx) {
    for (final entry in pairs.entries) {
      if (entry.value == rightIdx) return entry.key;
    }
    return null;
  }

  int _allocateBadge() {
    final used = badges.values.toSet();
    var num = 1;
    while (used.contains(num)) {
      num++;
    }
    return num;
  }

  void _unbindLeft(int leftIdx) {
    pairs.remove(leftIdx);
    badges.remove(leftIdx);
  }

  void _bind(int leftIdx, int rightIdx) {
    final existingLeft = leftForRight(rightIdx);
    if (existingLeft != null && existingLeft != leftIdx) {
      _unbindLeft(existingLeft);
    }
    final badge = badges[leftIdx] ?? _allocateBadge();
    pairs[leftIdx] = rightIdx;
    badges[leftIdx] = badge;
    activeLeft = null;
    activeRight = null;
  }

  void tapLeft(int leftIdx) {
    if (activeRight != null) {
      _bind(leftIdx, activeRight!);
      return;
    }
    if (pairs.containsKey(leftIdx)) {
      // 点击已配对左项：直接解绑并置为待重配，再点一次取消选中。
      _unbindLeft(leftIdx);
      activeLeft = leftIdx;
      return;
    }
    activeLeft = activeLeft == leftIdx ? null : leftIdx;
  }

  void tapRight(int rightIdx) {
    if (activeLeft != null) {
      _bind(activeLeft!, rightIdx);
      return;
    }
    final boundLeft = leftForRight(rightIdx);
    if (boundLeft != null) {
      _unbindLeft(boundLeft);
      activeRight = rightIdx;
      return;
    }
    activeRight = activeRight == rightIdx ? null : rightIdx;
  }

  void clear() {
    pairs.clear();
    badges.clear();
    activeLeft = null;
    activeRight = null;
  }
}

class ContentViewState extends State<ContentView> with WidgetsBindingObserver {
  static final _plainParagraphBreak = RegExp(r'\n(?:[ \t]*\n)+');
  final _audio = CardAudioController();
  final _speechOwner = Object();
  int _playbackGeneration = 0;
  double get _fontSize => widget.fontSize ?? widget.store.preferences.fontSize;
  double get _lineHeight => widget.store.preferences.cardLineHeight;
  double get _paragraphSpacing => widget.store.preferences.cardParagraphSpacing;

  // 默认值保留各块原有的疏密，调节时按同一增量更新。
  double _blockSpacing(double original) =>
      original + (_paragraphSpacing - Preferences.defaultCardParagraphSpacing);
  double _lineHeightFor(double original) =>
      original + (_lineHeight - Preferences.defaultCardLineHeight);

  bool get _revealsLocked => widget.lockClozeAndMaskReveal && !widget.revealed;

  /// 兼容已导入的旧 Anki 卡片：仅省略答案开头完整重复的题面。
  /// 原始内容仍保留在资料库与编辑器中。
  ParsedContent _parse(String source) =>
      parseCardContentCached(source, stripDuplicateFront: true);

  void stopAudio() {
    _playbackGeneration++;
    _audio.stop();
    CardSpeechController.instance.stop(owner: _speechOwner);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleAutoplay(answer: false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) stopAudio();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 平板分栏和主导航会保留离屏子树，隐藏后也要取消播放。
    if (!TickerMode.valuesOf(context).enabled) stopAudio();
  }

  @override
  void dispose() {
    _playbackGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    _audio.dispose();
    CardSpeechController.instance.stop(owner: _speechOwner);
    _disposeTypeControllers();
    super.dispose();
  }

  final _groups = <String>{};
  final _openedMaskGroups = <String>{};
  final _clozePrefixes = <String>{};
  final _formulaPrefixes = <String, Map<String, String>>{};
  final _typePrefixes = <int, int>{};
  late ParsedContent _parsed = _parse(widget.source);
  late bool _hasAnyMedia = _computeMediaFlags().hasAny;
  late bool _hasSpeech = _computeMediaFlags().hasSpeech;
  late Map<int, _ChoiceAttempt> _choices = _choiceAttempts();
  late Map<int, _MatchAttempt> _matches = _matchAttempts();
  late Map<int, TextEditingController> _typeControllers =
      _buildTypeControllers();
  final _typeEvalCache = <int, ({String input, TypeEvaluation result})>{};
  bool _missingChoice = false;
  bool _missingMatch = false;

  Iterable<ContentNode> get _questionNodes =>
      _parsed.nodes.takeWhile((node) => node.kind != 'answer');

  bool get hasProgressiveHint => _nextProgressiveHint != null;

  bool revealNextHint() {
    final reveal = _nextProgressiveHint;
    if (reveal == null) return false;
    setState(reveal);
    return true;
  }

  VoidCallback? get _nextProgressiveHint {
    if (widget.revealed || !widget.interactive || _revealsLocked) return null;

    final clozes = <String, bool>{};
    void collectClozes(Iterable<ContentNode> nodes) {
      for (final node in nodes) {
        if (node.kind == 'F') {
          final group = node.params.firstOrNull ?? '1';
          if (!_groups.contains(group)) {
            clozes[group] = clozes[group] == true || _clozePrefix(node) != null;
            continue;
          }
        } else if (node.kind == 'E') {
          for (final group in formulaClozeGroups(node.text)) {
            if (!_groups.contains(group)) {
              clozes[group] =
                  clozes[group] == true ||
                  _formulaHintPrefixes(node.text).containsKey(group);
            }
          }
        }
        final table = node.table;
        if (table != null) {
          for (final cell in table.headers) {
            collectClozes(cell);
          }
          for (final row in table.rows) {
            for (final cell in row) {
              collectClozes(cell);
            }
          }
        }
        if (node.choice case final choice?) {
          for (final option in choice.options) {
            collectClozes(option.nodes);
          }
        }
        if (node.matchQuestion case final match?) {
          for (final pair in match.pairs) {
            collectClozes(pair.leftNodes);
            collectClozes(pair.rightNodes);
          }
        }
        collectClozes(node.children);
      }
    }

    collectClozes(_questionNodes);
    final clozeGroup = _firstHintGroup(clozes.keys);
    if (clozeGroup != null) {
      return () {
        if (clozes[clozeGroup]! && _clozePrefixes.add(clozeGroup)) return;
        _openClozeGroup(clozeGroup);
      };
    }

    for (final node in _parsed.questionTypes) {
      final answer = node.typeQuestion!.primaryAnswer.trim().characters;
      final limit = answer.length > 1 ? answer.length - 1 : answer.length;
      final shown = _typePrefixes[node.offset] ?? 0;
      if (shown < limit) return () => _typePrefixes[node.offset] = shown + 1;
    }

    final maskGroup = _firstHintGroup({
      for (final node in _questionNodes)
        if (node.mask case final mask?)
          for (final group in mask.groups)
            if (!_openedMaskGroups.contains(group)) group,
    });
    return maskGroup == null ? null : () => _openedMaskGroups.add(maskGroup);
  }

  String? _firstHintGroup(Iterable<String> groups) {
    final ordered = groups.toList()
      ..sort((left, right) {
        final leftNumber = int.tryParse(left);
        final rightNumber = int.tryParse(right);
        if (leftNumber != null && rightNumber != null) {
          final order = leftNumber.compareTo(rightNumber);
          if (order != 0) return order;
        } else if (leftNumber != null || rightNumber != null) {
          return leftNumber != null ? -1 : 1;
        }
        return left.compareTo(right);
      });
    return ordered.firstOrNull;
  }

  String? _clozePrefix(ContentNode node) {
    String answerText(ContentNode node) => node.children.isEmpty
        ? node.text
        : node.children.map(answerText).join();
    final chars = answerText(node).trim().characters;
    return chars.length > 1 ? '${chars.first}…' : null;
  }

  Map<String, String> _formulaHintPrefixes(String tex) =>
      _formulaPrefixes.putIfAbsent(tex, () {
        return {
          for (final node in CardSyntaxParser().parse(tex).nodes)
            if (node.kind == 'F')
              (node.params.firstOrNull ?? '1'): ?_clozePrefix(node),
        };
      });

  void _openClozeGroup(String group) {
    _clozePrefixes.remove(group);
    _groups.add(group);
  }

  ({bool hasAny, bool hasSpeech}) _computeMediaFlags() {
    final all = [..._media(answer: false), ..._media(answer: true)];
    return (
      hasAny: all.isNotEmpty,
      hasSpeech: all.any((n) => n.kind == 'Speak'),
    );
  }

  void _refreshMediaFlags() {
    final flags = _computeMediaFlags();
    _hasAnyMedia = flags.hasAny;
    _hasSpeech = flags.hasSpeech;
  }

  /// 只在本次由未揭晓切到揭晓时播放解答入场，初次展示已揭晓的卡片不动。
  bool _animateAnswer = false;

  Map<int, _ChoiceAttempt> _choiceAttempts() => {
    for (final node in _parsed.nodes)
      if (node.choice != null) node.offset: _ChoiceAttempt(node.choice!),
  };

  Map<int, _MatchAttempt> _matchAttempts() => {
    for (final node in _parsed.nodes)
      if (node.matchQuestion != null)
        node.offset: _MatchAttempt(node.matchQuestion!),
  };

  Map<int, TextEditingController> _buildTypeControllers() => {
    for (final node in _parsed.nodes)
      if (node.typeQuestion != null) node.offset: TextEditingController(),
  };

  void _disposeTypeControllers() {
    for (final controller in _typeControllers.values) {
      controller.dispose();
    }
  }

  /// 原地重置挖空、图片遮挡、选择、匹配与拼写交互状态，保留已挂载的媒体视图，避免切模式或重置时画面闪烁变形。
  void resetInteractiveState() {
    setState(() {
      _groups.clear();
      _openedMaskGroups.clear();
      _clozePrefixes.clear();
      _typePrefixes.clear();
      _choices = _choiceAttempts();
      _matches = _matchAttempts();
      for (final controller in _typeControllers.values) {
        controller.clear();
      }
      _typeEvalCache.clear();
      _missingChoice = false;
      _missingMatch = false;
      _animateAnswer = false;
    });
  }

  /// 从当前作答读取进度，适用于本次交互后尚未渲染下一帧的场景。
  ({bool started, bool complete}) get objectiveAnswerProgress {
    var started = false;
    var complete = true;
    for (final node in _parsed.questionChoices) {
      final selected = _choices[node.offset]!.selected.isNotEmpty;
      started |= selected;
      complete &= selected;
    }
    for (final node in _parsed.questionMatches) {
      final attempt = _matches[node.offset]!;
      started |= attempt.pairs.isNotEmpty;
      complete &= attempt.isComplete;
    }
    for (final node in _parsed.questionTypes) {
      final typed = _typeControllers[node.offset]!.text.trim().isNotEmpty;
      started |= typed;
      complete &= typed;
    }
    return (started: started, complete: started && complete);
  }

  void _changeObjectiveAnswer(VoidCallback change) {
    setState(change);
    widget.onObjectiveProgressChanged?.call();
  }

  /// 评估题面所有拼写题的当前输入；无任何输入时返回空列表。
  List<TypeEvaluation> evaluateQuestionTypes() {
    final results = <TypeEvaluation>[];
    for (final node in _parsed.questionTypes) {
      final input = _typeControllers[node.offset]!.text.trim();
      if (input.isNotEmpty) results.add(_evaluateType(node, input));
    }
    return results;
  }

  TypeEvaluation _evaluateType(ContentNode node, String input) {
    final cached = _typeEvalCache[node.offset];
    if (cached != null && cached.input == input) return cached.result;
    final result = node.typeQuestion!.evaluate(input);
    _typeEvalCache[node.offset] = (input: input, result: result);
    return result;
  }

  /// 提交题面上的选择题；整卡按最需要巩固的一题给出评分建议。
  ChoiceOutcome? submitChoices({bool allowIncomplete = false}) {
    final questions = _parsed.questionChoices
        .map((n) => _choices[n.offset]!)
        .toList();
    if (allowIncomplete) {
      questions.removeWhere((q) => q.selected.isEmpty);
    } else if (questions.any((q) => q.selected.isEmpty)) {
      setState(() => _missingChoice = true);
      return null;
    }
    if (questions.isEmpty) return null;
    setState(() {
      _missingChoice = false;
      for (final question in questions) {
        question.submitted = true;
      }
    });
    return questions
        .map((q) => q.question.evaluate(q.selected))
        .reduce((a, b) => a.index > b.index ? a : b);
  }

  /// 提交题面上的选项匹配题；未全部配对时返回 null 并提示，全部配完后按最需巩固一题返回结果。
  MatchOutcome? submitMatches({bool allowIncomplete = false}) {
    final questions = _parsed.questionMatches
        .map((n) => _matches[n.offset]!)
        .toList();
    if (allowIncomplete) {
      questions.removeWhere((q) => q.pairs.isEmpty);
    } else if (questions.any((q) => !q.isComplete)) {
      setState(() => _missingMatch = true);
      return null;
    }
    if (questions.isEmpty) return null;
    setState(() {
      _missingMatch = false;
      for (final question in questions) {
        question.activeLeft = null;
        question.activeRight = null;
        question.submitted = true;
      }
    });
    return questions
        .map((q) => q.question.evaluate(q.pairs).outcome)
        .reduce((a, b) => a.index > b.index ? a : b);
  }

  /// 手动重播当前卡片当前面的音频或朗读；答案面无媒体时回退播放题面媒体。
  void replayAudio() {
    if (!mounted || !_hasAnyMedia) return;
    final target = widget.revealed
        ? (_media(answer: true).isNotEmpty
              ? _media(answer: true)
              : _media(answer: false))
        : _media(answer: false);
    if (target.isEmpty) return;
    stopAudio();
    final generation = ++_playbackGeneration;
    unawaited(_playMedia(target, generation, forceManual: true));
  }

  @override
  void didUpdateWidget(ContentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.revealed != widget.revealed ||
        oldWidget.lockClozeAndMaskReveal != widget.lockClozeAndMaskReveal) {
      _groups.clear();
      _openedMaskGroups.clear();
      _clozePrefixes.clear();
      _typePrefixes.clear();
    }
    if (oldWidget.source != widget.source) {
      stopAudio();
      _formulaPrefixes.clear();
      _parsed = _parse(widget.source);
      _refreshMediaFlags();
      _choices = _choiceAttempts();
      _matches = _matchAttempts();
      final staleControllers = _typeControllers;
      _typeControllers = _buildTypeControllers();
      if (staleControllers.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          for (final controller in staleControllers.values) {
            controller.dispose();
          }
        });
      }
      _typeEvalCache.clear();
      _missingChoice = false;
      _missingMatch = false;
      _animateAnswer = false;
    }
    if (oldWidget.revealed && !widget.revealed) {
      stopAudio();
      _choices = _choiceAttempts();
      _matches = _matchAttempts();
      for (final controller in _typeControllers.values) {
        controller.clear();
      }
      _typeEvalCache.clear();
      _missingChoice = false;
      _missingMatch = false;
      _animateAnswer = false;
    }
    if (oldWidget.source != widget.source ||
        (!oldWidget.autoPlay && widget.autoPlay)) {
      _scheduleAutoplay(answer: false);
    } else if (!oldWidget.revealed && widget.revealed) {
      _animateAnswer = true;
      // 揭晓时先停止题面，答案侧没有媒体也不继续播放旧题面。
      stopAudio();
      _scheduleAutoplay(answer: true);
    }
  }

  List<ContentNode> _media({required bool answer}) => cardMediaNodes(
    _parsed,
    answer: answer,
    choiceOrder: {
      for (final entry in _choices.entries) entry.key: entry.value.order,
    },
  );

  SpeechUtterance _utterance(ContentNode node) {
    final imported = SpeechUtterance.fromNode(node);
    final p = widget.store.preferences;
    return SpeechUtterance(
      imported.text,
      language: p.speechLanguage == 'auto'
          ? imported.language
          : p.speechLanguage,
      rate: imported.rate * p.speechRate,
      voices: p.speechLanguage == 'auto' ? imported.voices : const [],
    );
  }

  void _scheduleAutoplay({required bool answer}) {
    if (!widget.autoPlay || !widget.interactive) return;
    final mode = widget.store.preferences.audioAutoplay;
    if (mode != 'both' && mode != (answer ? 'answer' : 'question')) return;
    final generation = ++_playbackGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_canAutoplay(generation)) {
        unawaited(_playMedia(_media(answer: answer), generation));
      }
    });
  }

  bool _canAutoplay(int generation) =>
      mounted &&
      generation == _playbackGeneration &&
      widget.autoPlay &&
      widget.interactive &&
      TickerMode.valuesOf(context).enabled &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

  Future<void> _playMedia(
    List<ContentNode> nodes,
    int generation, {
    bool forceManual = false,
  }) async {
    for (final node in nodes) {
      if (forceManual) {
        if (!mounted || generation != _playbackGeneration) return;
      } else if (!_canAutoplay(generation)) {
        return;
      }
      final played = node.kind == 'Speak'
          ? await CardSpeechController.instance.playClip(
              _speechOwner,
              'speech-${node.offset}',
              _utterance(node),
            )
          : await _audio.playClip(
              mediaId: node.param('ID/')!,
              label: node.text,
              store: widget.store,
              pending: widget.pendingMedia[node.param('ID/')],
            );
      if (!played) return;
    }
  }

  Future<void> _reference(ContentNode node) async {
    final id = node.param('ID/');
    final scope = CardReferenceScope.of(context);
    final target = id == null || id.isEmpty
        ? Future.value(null)
        : widget.store.card(id);
    final open = await showGlassDialog<bool>(
      context: context,
      builder: (dialog) {
        final colors = Theme.of(dialog).colorScheme;
        final glass = LiquidGlassScope.of(dialog);
        final maxHeight = MediaQuery.sizeOf(dialog).height * .62;
        return GlassAlertDialog(
          title: const Row(
            children: [
              Icon(Icons.link_rounded, size: 20),
              SizedBox(width: 8),
              Expanded(child: Text('卡片预览')),
            ],
          ),
          content: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight, minWidth: 260),
            child: FutureBuilder(
              future: target,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const SizedBox(
                    height: 120,
                    child: Center(
                      child: AppProgress(CircularProgressIndicator()),
                    ),
                  );
                }
                final card = snapshot.data;
                if (snapshot.hasError || card == null) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      snapshot.hasError
                          ? '无法读取引用的卡片，请关闭后重试。'
                          : '引用的卡片不存在或已被删除。',
                    ),
                  );
                }
                return SingleChildScrollView(
                  child: ContentView(source: card.source, store: widget.store),
                );
              },
            ),
          ),
          actions: [
            FutureBuilder(
              future: target,
              builder: (context, snapshot) {
                final canOpen =
                    scope != null &&
                    snapshot.connectionState == ConnectionState.done &&
                    !snapshot.hasError &&
                    snapshot.data != null;
                return Row(
                  children: [
                    Expanded(
                      child: Tooltip(
                        message: '关闭预览',
                        child: FilledButton.tonal(
                          onPressed: () => Navigator.pop(dialog, false),
                          style: FilledButton.styleFrom(
                            shape: const StadiumBorder(),
                            minimumSize: const Size(0, 48),
                            backgroundColor: glass ? glassFillOf(colors) : null,
                            foregroundColor: colors.onSurface,
                          ),
                          child: const Text('关闭预览'),
                        ),
                      ),
                    ),
                    if (canOpen) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => Navigator.pop(dialog, true),
                          style: FilledButton.styleFrom(
                            shape: const StadiumBorder(),
                            minimumSize: const Size(0, 48),
                          ),
                          icon: const Icon(Icons.open_in_new_rounded, size: 18),
                          label: const Text('打开卡片'),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        );
      },
    );
    if (open == true && mounted) {
      await Navigator.of(context).push(
        PageRouteBuilder<void>(
          settings: const RouteSettings(name: '卡片详情'),
          transitionDuration: context.motionDuration(
            const Duration(milliseconds: 280),
            reduced: const Duration(milliseconds: 160),
          ),
          reverseTransitionDuration: context.motionDuration(
            const Duration(milliseconds: 220),
            reduced: const Duration(milliseconds: 140),
          ),
          pageBuilder: (_, _, _) => scope!.pageBuilder(id!),
          transitionsBuilder: (context, animation, _, child) {
            final eased = animation.drive(
              CurveTween(curve: Curves.easeOutCubic),
            );
            if (MediaQuery.disableAnimationsOf(context)) {
              return FadeTransition(opacity: eased, child: child);
            }
            return FadeTransition(
              opacity: eased,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(.035, 0),
                  end: Offset.zero,
                ).animate(eased),
                child: child,
              ),
            );
          },
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store.appearanceRevision,
    builder: (context, _) => _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final widgets = <Widget>[];
    if (widget.interactive && _hasAnyMedia) {
      widgets.add(
        CardMediaBar(
          store: widget.store,
          hasSpeech: _hasSpeech,
          onSettingsChanged: stopAudio,
        ),
      );
    }
    int? answerStart;
    final paragraphs = <Widget>[];
    final paragraph = <ContentNode>[];
    void flushParagraph() {
      if (paragraph.isEmpty) return;
      final last = paragraph.last;
      if (last.kind == 'text' && last.text.endsWith('\n')) {
        paragraph.removeLast();
        final text = last.text.substring(0, last.text.length - 1);
        if (text.isNotEmpty) {
          paragraph.add(ContentNode('text', text, last.offset));
        }
      }
      if (paragraph.isEmpty) return;
      paragraphs.add(
        Text.rich(
          TextSpan(children: paragraph.map(_span).toList()),
          style: TextStyle(fontSize: _fontSize, height: _lineHeight),
        ),
      );
      paragraph.clear();
    }

    void flush() {
      flushParagraph();
      if (paragraphs.isEmpty) return;
      widgets.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: paragraphs.length == 1
              ? paragraphs.single
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: _paragraphSpacing,
                  children: paragraphs.toList(),
                ),
        ),
      );
      paragraphs.clear();
    }

    final nodes = _parsed.nodes;
    for (var idx = 0; idx < nodes.length; idx++) {
      final n = nodes[idx];
      if (n.kind == 'answer') {
        flush();
        if (!widget.revealed) break;
        answerStart ??= widgets.length;
        widgets.add(
          Padding(
            padding: EdgeInsets.symmetric(
              vertical: _blockSpacing(widget.compact ? 10 : 18),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Divider(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    '解 答',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(
                  child: Divider(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
              ],
            ),
          ),
        );
      } else if (n.choice != null) {
        flush();
        widgets.add(_choice(n));
      } else if (n.matchQuestion != null) {
        flush();
        widgets.add(_matchBlock(n));
      } else if (n.kind == 'Code') {
        flush();
        widgets.add(
          _CodeBlockView(
            code: n.text,
            language: n.params.firstOrNull ?? '',
            fontSize: _fontSize,
            interactive: widget.interactive,
            lineHeight: _lineHeight,
            verticalPadding: _blockSpacing(widget.compact ? 6 : 12),
          ),
        );
      } else if (n.table != null) {
        flush();
        widgets.add(_tableBlock(n.table!));
      } else if (n.typeQuestion != null) {
        flush();
        widgets.add(_typeBlock(n));
      } else if (n.kind == 'E' && !n.params.contains('inline')) {
        flush();
        widgets.add(
          Padding(
            padding: EdgeInsets.symmetric(vertical: _blockSpacing(14)),
            child: Center(child: _formula(n.text, inline: false)),
          ),
        );
      } else if (n.kind == 'Audio') {
        flush();
        widgets.add(_audioClip(n));
      } else if (n.kind == 'Speak') {
        flush();
        widgets.add(_speechClip(n));
      } else if (n.kind == 'Pic') {
        flush();
        // 自动聚合相邻（中间仅隔空白/换行）的连续普通图片，实现多图智能并排与相册翻页。
        final picIds = <String>[n.param('ID/') ?? ''];
        var cursor = idx;
        while (true) {
          var probe = cursor + 1;
          while (probe < nodes.length &&
              nodes[probe].kind == 'text' &&
              nodes[probe].text.trim().isEmpty) {
            probe++;
          }
          if (probe < nodes.length && nodes[probe].kind == 'Pic') {
            picIds.add(nodes[probe].param('ID/') ?? '');
            cursor = probe;
          } else {
            break;
          }
        }
        idx = cursor;
        if (picIds.length == 1) {
          widgets.add(
            _MediaImage(
              key: ValueKey(picIds.first),
              id: picIds.first,
              store: widget.store,
              replace: widget.replaceImages,
              pending: widget.pendingMedia[picIds.first],
              compact: widget.compact,
            ),
          );
        } else {
          widgets.add(
            AdaptiveMediaGallery(
              key: ValueKey('pic-gallery-${n.offset}-${picIds.join(',')}'),
              mediaIds: picIds,
              store: widget.store,
              pendingMedia: widget.pendingMedia,
              replace: widget.replaceImages,
              compact: widget.compact,
            ),
          );
        }
      } else if (n.kind == 'Mask' && n.mask != null) {
        flush();
        final mask = n.mask!;
        widgets.add(
          ImageMaskView(
            key: ValueKey('mask-${n.offset}-${mask.mediaId}'),
            data: mask,
            store: widget.store,
            revealed: widget.revealed,
            interactive: widget.interactive && !_revealsLocked,
            openedGroups: _openedMaskGroups,
            onToggleGroup: (group) => setState(() {
              if (!_openedMaskGroups.remove(group)) {
                _openedMaskGroups.add(group);
              }
            }),
            replace: widget.replaceImages,
            pending: widget.pendingMedia[mask.mediaId],
            compact: widget.compact,
          ),
        );
      } else if (n.kind == 'Quote') {
        flush();
        final colors = Theme.of(context).colorScheme;
        widgets.add(
          Padding(
            padding: EdgeInsets.symmetric(
              vertical: _blockSpacing(widget.compact ? 5 : 8),
            ),
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: .42),
                borderRadius: const BorderRadius.horizontal(
                  right: Radius.circular(12),
                  left: Radius.circular(4),
                ),
                border: Border(
                  left: BorderSide(
                    color: colors.primary.withValues(alpha: .7),
                    width: 3.5,
                  ),
                ),
              ),
              child: Text.rich(
                TextSpan(children: n.children.map(_span).toList()),
                style: TextStyle(
                  fontSize: _fontSize * .96,
                  height: _lineHeight,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
        );
      } else if (n.kind == 'P') {
        flush();
        final headingBoost = n.params.contains('H1')
            ? 6.0
            : n.params.contains('H2')
            ? 4.0
            : n.params.contains('H3')
            ? 2.0
            : n.params.contains('H4')
            ? 1.0
            : 0.0;
        var indentLevel = 0;
        for (final p in n.params) {
          if (p.startsWith('I')) {
            indentLevel = int.tryParse(p.substring(1)) ?? 1;
            break;
          }
        }
        final orderedNumber = n.param('OL/');
        widgets.add(
          Padding(
            padding: EdgeInsets.only(
              left: indentLevel.clamp(0, 4) * 20.0,
              top: _paragraphSpacing + (headingBoost > 0 ? 4 : 0),
              bottom: _paragraphSpacing,
            ),
            child: Text.rich(
              TextSpan(
                children: [
                  if (n.params.contains('L')) const TextSpan(text: '•  '),
                  if (orderedNumber != null) TextSpan(text: '$orderedNumber. '),
                  ...n.children.map(_span),
                ],
              ),
              textAlign: n.params.contains('center')
                  ? TextAlign.center
                  : n.params.contains('right')
                  ? TextAlign.right
                  : TextAlign.left,
              style: TextStyle(
                fontSize: _fontSize + headingBoost,
                height: _lineHeight,
                fontWeight: headingBoost > 0
                    ? FontWeight.w700
                    : FontWeight.normal,
              ),
            ),
          ),
        );
      } else if (n.kind == 'text' && n.text.contains('\n')) {
        final parts = n.text.split(_plainParagraphBreak);
        for (var i = 0; i < parts.length; i++) {
          if (i > 0) flushParagraph();
          final part = parts[i];
          final text = paragraph.isEmpty && part.startsWith('\n')
              ? part.substring(1)
              : part;
          if (text.isNotEmpty) {
            paragraph.add(ContentNode('text', text, n.offset));
          }
        }
      } else {
        paragraph.add(n);
      }
    }
    flush();
    if (answerStart != null && _animateAnswer) {
      final answer = widgets.sublist(answerStart);
      widgets
        ..removeRange(answerStart, widgets.length)
        ..add(
          _RevealIn(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: answer,
            ),
          ),
        );
    }
    if (widget.showProgressiveHintButton && hasProgressiveHint) {
      final colors = Theme.of(context).colorScheme;
      widgets.add(
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: AppChip(
            label: '提示',
            icon: const Icon(Icons.lightbulb_outline_rounded, size: 16),
            tinted: true,
            onPressed: revealNextHint,
            fallback: ActionChip(
              avatar: const Icon(Icons.lightbulb_outline_rounded, size: 16),
              label: const Text('提示'),
              shape: const StadiumBorder(),
              side: BorderSide.none,
              backgroundColor: colors.secondaryContainer.withValues(
                alpha: colors.brightness == Brightness.dark ? .55 : .7,
              ),
              iconTheme: IconThemeData(color: colors.onSecondaryContainer),
              labelStyle: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: colors.onSecondaryContainer,
              ),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onPressed: revealNextHint,
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: widgets,
    );
  }

  String _choiceLabel(int position) =>
      position < 26 ? String.fromCharCode(65 + position) : '${position + 1}';

  Widget _choiceTag(
    String label, {
    required Color background,
    required Color foreground,
  }) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 11,
        height: 1.2,
        fontWeight: FontWeight.w600,
        color: foreground,
      ),
    ),
  );

  Widget _choice(ContentNode node) {
    final attempt = _choices[node.offset]!;
    final question = attempt.question;
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final answered = attempt.submitted || widget.revealed;
    final outcome = attempt.submitted
        ? question.evaluate(attempt.selected)
        : null;
    final showComparison = outcome != null && outcome != ChoiceOutcome.correct;

    // 漏选使用独立暖琥珀色系，在浅深色及中性主题下都能与主色（已选）和错误红（错选）清晰区分。
    final missedBackground = dark
        ? const Color(0xFF3A2A12)
        : const Color(0xFFFFF4DC);
    final missedForeground = dark
        ? const Color(0xFFFFD58A)
        : const Color(0xFF8A5000);
    final missedAccent = dark
        ? const Color(0xFFF5B749)
        : const Color(0xFFB26A00);
    final missedBorder =
        (dark ? const Color(0xFFE8A438) : const Color(0xFFD98600)).withValues(
          alpha: .72,
        );

    final pickedLabels = <String>[];
    final correctLabels = <String>[];
    final missedLabels = <String>[];
    final wrongLabels = <String>[];
    if (outcome != null) {
      for (final (position, index) in attempt.order.indexed) {
        final label = _choiceLabel(position);
        final option = question.options[index];
        final isSelected = attempt.selected.contains(index);
        if (isSelected) pickedLabels.add(label);
        if (option.correct) correctLabels.add(label);
        if (option.correct && !isSelected) missedLabels.add(label);
        if (!option.correct && isSelected) wrongLabels.add(label);
      }
    }

    return Padding(
      padding: EdgeInsets.symmetric(vertical: _blockSpacing(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            question.multi ? '多选题' : '单选题',
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          for (final (position, index) in attempt.order.indexed) ...[
            if (position > 0) const SizedBox(height: 8),
            Builder(
              builder: (context) {
                final option = question.options[index];
                final selected = attempt.selected.contains(index);
                final correct = answered && option.correct;
                final wrong = answered && selected && !option.correct;
                final missed =
                    attempt.submitted && question.multi && correct && !selected;
                final pickedCorrect = attempt.submitted && correct && selected;
                final background = wrong
                    ? colors.errorContainer
                    : missed
                    ? missedBackground
                    : correct || selected
                    ? colors.primaryContainer
                    : colors.surfaceContainerHighest.withValues(
                        alpha: showComparison ? .45 : .6,
                      );
                final foreground = wrong
                    ? colors.onErrorContainer
                    : missed
                    ? missedForeground
                    : correct || selected
                    ? colors.onPrimaryContainer
                    : showComparison
                    ? colors.onSurfaceVariant
                    : colors.onSurface;
                final borderColor = wrong
                    ? colors.error.withValues(alpha: .55)
                    : missed
                    ? missedBorder
                    : correct || selected
                    ? foreground.withValues(alpha: .5)
                    : colors.outlineVariant.withValues(alpha: .4);
                final shape = RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(color: borderColor, width: 1.25),
                );
                final String? statusTag = !showComparison
                    ? null
                    : wrong
                    ? '错选'
                    : missed
                    ? '漏选'
                    : pickedCorrect && question.multi
                    ? '已选'
                    : correct && !question.multi
                    ? '正确'
                    : null;
                final Color tagBackground = wrong
                    ? colors.error.withValues(alpha: dark ? .28 : .14)
                    : missed
                    ? missedAccent.withValues(alpha: dark ? .24 : .16)
                    : colors.primary.withValues(alpha: dark ? .26 : .14);
                final iconColor =
                    !answered || wrong || missed || correct || selected
                    ? foreground
                    : colors.onSurfaceVariant.withValues(alpha: .55);
                return Semantics(
                  selected: selected,
                  button: !answered && widget.interactive,
                  label: wrong
                      ? '你的答案，错误'
                      : missed
                      ? '漏选的正确答案'
                      : pickedCorrect
                      ? '已选，正确答案'
                      : correct
                      ? '正确答案'
                      : null,
                  child: Material(
                    color: background,
                    shape: shape,
                    clipBehavior: Clip.antiAlias,
                    animationDuration: _motion(context, 160),
                    child: InkWell(
                      customBorder: shape,
                      onTap: answered || !widget.interactive
                          ? null
                          : () {
                              AppHaptics.selection(context);
                              _changeObjectiveAnswer(() {
                                if (question.multi) {
                                  selected
                                      ? attempt.selected.remove(index)
                                      : attempt.selected.add(index);
                                } else {
                                  attempt.selected
                                    ..clear()
                                    ..add(index);
                                }
                              });
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 13,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${_choiceLabel(position)}.',
                              style: TextStyle(
                                color: foreground,
                                fontWeight: FontWeight.w600,
                                fontSize: _fontSize,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text.rich(
                                TextSpan(
                                  children: option.nodes.map(_span).toList(),
                                ),
                                style: TextStyle(
                                  color: foreground,
                                  fontSize: _fontSize,
                                  height: _lineHeightFor(1.5),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (statusTag != null) ...[
                                  _choiceTag(
                                    statusTag,
                                    background: tagBackground,
                                    foreground: foreground,
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                Icon(
                                  wrong
                                      ? Icons.cancel_rounded
                                      : missed
                                      ? Icons.check_circle_outline_rounded
                                      : correct
                                      ? Icons.check_circle_rounded
                                      : question.multi
                                      ? (selected
                                            ? Icons.check_box_rounded
                                            : Icons
                                                  .check_box_outline_blank_rounded)
                                      : selected
                                      ? Icons.radio_button_checked
                                      : Icons.radio_button_unchecked,
                                  color: iconColor,
                                  size: 22,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
          if (_missingChoice && attempt.selected.isEmpty && !answered) ...[
            const SizedBox(height: 8),
            _RevealIn(
              child: Text(
                '请选择答案后再提交',
                style: TextStyle(color: colors.error, fontSize: 13),
              ),
            ),
          ],
          if (outcome != null) ...[
            const SizedBox(height: 12),
            _RevealIn(
              child: outcome == ChoiceOutcome.correct
                  ? Row(
                      children: [
                        Icon(
                          Icons.check_circle_rounded,
                          size: 18,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '答对了',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: colors.primary,
                            ),
                          ),
                        ),
                      ],
                    )
                  : Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: ShapeDecoration(
                        color: outcome == ChoiceOutcome.partial
                            ? missedBackground.withValues(
                                alpha: dark ? .8 : .75,
                              )
                            : colors.errorContainer.withValues(
                                alpha: dark ? .55 : .45,
                              ),
                        shape: RoundedSuperellipseBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(
                            color: outcome == ChoiceOutcome.partial
                                ? missedBorder
                                : colors.error.withValues(alpha: .35),
                          ),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Icon(
                                outcome == ChoiceOutcome.partial
                                    ? Icons.info_outline_rounded
                                    : Icons.cancel_outlined,
                                size: 17,
                                color: outcome == ChoiceOutcome.partial
                                    ? missedAccent
                                    : colors.error,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  outcome == ChoiceOutcome.partial
                                      ? '漏选了正确选项 · 漏选 ${missedLabels.join('、')}'
                                      : question.multi &&
                                            (wrongLabels.isNotEmpty ||
                                                missedLabels.isNotEmpty)
                                      ? '答错了 · ${[if (wrongLabels.isNotEmpty) '错选 ${wrongLabels.join('、')}', if (missedLabels.isNotEmpty) '漏选 ${missedLabels.join('、')}'].join('，')}'
                                      : '答错了，已标出正确答案',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: outcome == ChoiceOutcome.partial
                                        ? missedForeground
                                        : colors.error,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 12,
                            runSpacing: 4,
                            children: [
                              Text(
                                '你的选择：${pickedLabels.isEmpty ? '未作答' : pickedLabels.join('、')}',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: outcome == ChoiceOutcome.partial
                                      ? missedForeground
                                      : colors.onErrorContainer,
                                ),
                              ),
                              Text(
                                '正确答案：${correctLabels.join('、')}',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: outcome == ChoiceOutcome.partial
                                      ? missedForeground
                                      : colors.onErrorContainer,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }

  /// 8 组色觉友好的编号徽章调色板（浅/深主题自动适配），确保不同配对一目了然。
  static const _matchLightPalette = <Color>[
    Color(0xFF2B6CB0), // 钴蓝
    Color(0xFF1F9E74), // 翠绿
    Color(0xFFD97706), // 琥珀
    Color(0xFFC53060), // 梅红
    Color(0xFF6B46C1), // 靛紫
    Color(0xFF0E7490), // 青碧
    Color(0xFFB45309), // 焦糖
    Color(0xFF475569), // 石板灰蓝
  ];
  static const _matchDarkPalette = <Color>[
    Color(0xFF63B3ED),
    Color(0xFF4FD1A5),
    Color(0xFFF6AD55),
    Color(0xFFF687B3),
    Color(0xFFB794F4),
    Color(0xFF4FD1C5),
    Color(0xFFED8936),
    Color(0xFFA0AEC0),
  ];

  Color _matchAccent(int badge, bool dark) {
    final palette = dark ? _matchDarkPalette : _matchLightPalette;
    return palette[(badge - 1) % palette.length];
  }

  Widget _matchBadgeCircle(
    int number, {
    required Color accent,
    required bool dark,
    IconData? icon,
    double size = 24,
  }) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
    child: icon != null
        ? Icon(
            icon,
            size: size * .62,
            color: dark ? const Color(0xFF0F1419) : Colors.white,
          )
        : Text(
            '$number',
            style: TextStyle(
              fontSize: size <= 22 ? 11.5 : 12,
              fontWeight: FontWeight.w700,
              color: dark ? const Color(0xFF0F1419) : Colors.white,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
  );

  Widget _matchBlock(ContentNode node) {
    final attempt = _matches[node.offset]!;
    final question = attempt.question;
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final okAccent = dark ? const Color(0xFF199E70) : const Color(0xFF1F9E74);
    final partialBg = dark ? const Color(0xFF3A2A12) : const Color(0xFFFFF4DC);
    final partialFg = dark ? const Color(0xFFFFD58A) : const Color(0xFF8A5000);
    final partialBorder =
        (dark ? const Color(0xFFE8A438) : const Color(0xFFD98600)).withValues(
          alpha: .72,
        );

    // 详情页、预览页或直接揭晓未作答时，以清晰的对照列表直接展示全部正确配对。
    if (!widget.interactive || (!attempt.submitted && widget.revealed)) {
      return Padding(
        padding: EdgeInsets.symmetric(
          vertical: _blockSpacing(widget.compact ? 8 : 12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '选项匹配（${question.pairs.length} 组）',
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < question.pairs.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: ShapeDecoration(
                  color: colors.surfaceContainerHighest.withValues(alpha: .55),
                  shape: RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: colors.outlineVariant.withValues(alpha: .45),
                    ),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _matchBadgeCircle(
                      i + 1,
                      accent: _matchAccent(i + 1, dark),
                      dark: dark,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: question.pairs[i].leftNodes
                              .map(_span)
                              .toList(),
                        ),
                        style: TextStyle(
                          fontSize: _fontSize,
                          height: _lineHeightFor(1.45),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      child: Icon(
                        Icons.swap_horiz_rounded,
                        size: 18,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: question.pairs[i].rightNodes
                              .map(_span)
                              .toList(),
                        ),
                        style: TextStyle(
                          fontSize: _fontSize,
                          height: _lineHeightFor(1.45),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    }

    final answered = attempt.submitted;
    final evaluation = answered ? question.evaluate(attempt.pairs) : null;
    final remaining = question.pairs.length - attempt.matchedCount;

    Widget itemCard({
      required List<ContentNode> nodes,
      required bool active,
      required int? badge,
      required bool? correctState,
      required String? correctionText,
      required VoidCallback? onTap,
      required String semanticLabel,
    }) {
      Color bg;
      Color border;
      Color? badgeAccent;
      IconData? badgeIcon;

      if (answered && correctState != null) {
        if (correctState) {
          bg = okAccent.withValues(alpha: dark ? .20 : .12);
          border = okAccent.withValues(alpha: .65);
          badgeAccent = okAccent;
          badgeIcon = Icons.check_rounded;
        } else {
          bg = colors.errorContainer.withValues(alpha: dark ? .75 : .65);
          border = colors.error.withValues(alpha: .65);
          badgeAccent = colors.error;
          badgeIcon = Icons.close_rounded;
        }
      } else if (active) {
        bg = colors.primaryContainer.withValues(alpha: dark ? .85 : .9);
        border = colors.primary;
      } else if (badge != null) {
        final accent = _matchAccent(badge, dark);
        bg = accent.withValues(alpha: dark ? .18 : .10);
        border = accent.withValues(alpha: dark ? .72 : .58);
        badgeAccent = accent;
      } else {
        bg = colors.surfaceContainerHighest.withValues(alpha: .6);
        border = colors.outlineVariant.withValues(alpha: .42);
      }

      // 保持描边宽度与左侧指示槽位恒定，点击/配对时文本与卡片尺寸零位移、不变形。
      final shape = RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: border, width: 1.5),
      );
      final motion = _motion(context, 160);
      final Widget indicator;
      if (badge != null && badgeAccent != null) {
        indicator = KeyedSubtree(
          key: ValueKey('badge-$badge-${badgeIcon?.codePoint ?? 0}'),
          child: _matchBadgeCircle(
            badge,
            accent: badgeAccent,
            dark: dark,
            icon: badgeIcon,
            size: 22,
          ),
        );
      } else if (active) {
        indicator = Container(
          key: const ValueKey('active'),
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.primary.withValues(alpha: .16),
            shape: BoxShape.circle,
            border: Border.all(color: colors.primary, width: 1.5),
          ),
          child: Icon(
            Icons.radio_button_checked_rounded,
            size: 13,
            color: colors.primary,
          ),
        );
      } else {
        indicator = Container(
          key: const ValueKey('idle'),
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: .62),
              width: 1.4,
            ),
          ),
        );
      }

      return Semantics(
        button: onTap != null,
        selected: active || badge != null,
        label: semanticLabel,
        child: Material(
          color: bg,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          animationDuration: motion,
          child: InkWell(
            customBorder: shape,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 22,
                        height: 22,
                        child: AnimatedSwitcher(
                          duration: motion,
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          child: indicator,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text.rich(
                          TextSpan(children: nodes.map(_span).toList()),
                          style: TextStyle(
                            fontSize: (_fontSize - 0.5).clamp(13.0, 24.0),
                            height: _lineHeightFor(1.45),
                            color: active
                                ? colors.onPrimaryContainer
                                : colors.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (correctionText != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      '正确：$correctionText',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: _lineHeightFor(1.35),
                        fontWeight: FontWeight.w600,
                        color: colors.onErrorContainer,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    final showReset = !answered && attempt.matchedCount > 0;
    return Padding(
      padding: EdgeInsets.symmetric(
        vertical: _blockSpacing(widget.compact ? 8 : 12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 锁定标题行最小高度并保持重置按钮占位，避免首次配对或重置时整块卡片上下跳动。
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 30),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    answered
                        ? '选项匹配 · 正确 ${evaluation!.correctCount} / ${evaluation.totalCount}'
                        : '选项匹配 · 已配对 ${attempt.matchedCount} / ${question.pairs.length}',
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                IgnorePointer(
                  ignoring: !showReset,
                  child: ExcludeSemantics(
                    excluding: !showReset,
                    child: ExcludeFocus(
                      excluding: !showReset,
                      child: AnimatedOpacity(
                        opacity: showReset ? 1 : 0,
                        duration: _motion(context, 160),
                        curve: Curves.easeOutCubic,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 30),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 2,
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: showReset
                              ? () => _changeObjectiveAnswer(() {
                                  attempt.clear();
                                  _missingMatch = false;
                                })
                              : null,
                          child: const Text(
                            '重置配对',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  '题目项',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '对应答案',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (
                      var leftIdx = 0;
                      leftIdx < question.pairs.length;
                      leftIdx++
                    ) ...[
                      if (leftIdx > 0) const SizedBox(height: 8),
                      Builder(
                        builder: (context) {
                          final boundRight = attempt.pairs[leftIdx];
                          final badge = attempt.badges[leftIdx];
                          final isOk = answered && boundRight != null
                              ? question.isPairCorrect(leftIdx, boundRight)
                              : null;
                          final pair = question.pairs[leftIdx];
                          final label = _revealsLocked
                              ? maskedContentText(pair.leftNodes)
                              : pair.leftText;
                          return itemCard(
                            nodes: pair.leftNodes,
                            active: !answered && attempt.activeLeft == leftIdx,
                            badge: badge,
                            correctState: isOk,
                            correctionText: answered && isOk != true
                                ? pair.rightText
                                : null,
                            onTap: answered
                                ? null
                                : () => _changeObjectiveAnswer(() {
                                    final wasComplete = attempt.isComplete;
                                    attempt.tapLeft(leftIdx);
                                    if (!wasComplete && attempt.isComplete) {
                                      AppHaptics.light(context);
                                    } else {
                                      AppHaptics.selection(context);
                                    }
                                    if (attempt.isComplete) {
                                      _missingMatch = false;
                                    }
                                  }),
                            semanticLabel:
                                '左项 ${leftIdx + 1}：$label'
                                '${badge != null ? '，已配对编号 $badge' : ''}',
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (pos, rightIdx)
                        in attempt.rightOrder.indexed) ...[
                      if (pos > 0) const SizedBox(height: 8),
                      Builder(
                        builder: (context) {
                          final boundLeft = attempt.leftForRight(rightIdx);
                          final badge = boundLeft == null
                              ? null
                              : attempt.badges[boundLeft];
                          final isOk = answered && boundLeft != null
                              ? question.isPairCorrect(boundLeft, rightIdx)
                              : null;
                          final pair = question.pairs[rightIdx];
                          final label = _revealsLocked
                              ? maskedContentText(pair.rightNodes)
                              : pair.rightText;
                          return itemCard(
                            nodes: pair.rightNodes,
                            active:
                                !answered && attempt.activeRight == rightIdx,
                            badge: badge,
                            correctState: isOk,
                            correctionText: null,
                            onTap: answered
                                ? null
                                : () => _changeObjectiveAnswer(() {
                                    final wasComplete = attempt.isComplete;
                                    attempt.tapRight(rightIdx);
                                    if (!wasComplete && attempt.isComplete) {
                                      AppHaptics.light(context);
                                    } else {
                                      AppHaptics.selection(context);
                                    }
                                    if (attempt.isComplete) {
                                      _missingMatch = false;
                                    }
                                  }),
                            semanticLabel:
                                '右项 ${pos + 1}：$label'
                                '${badge != null ? '，已配对编号 $badge' : ''}',
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (_missingMatch && !attempt.isComplete && !answered) ...[
            const SizedBox(height: 8),
            _RevealIn(
              child: Text(
                '请先完成全部配对后再提交（还剩 $remaining 组）',
                style: TextStyle(color: colors.error, fontSize: 13),
              ),
            ),
          ],
          if (evaluation != null) ...[
            const SizedBox(height: 12),
            _RevealIn(
              child: evaluation.outcome == MatchOutcome.correct
                  ? Row(
                      children: [
                        Icon(
                          Icons.check_circle_rounded,
                          size: 18,
                          color: okAccent,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '全部匹配正确（${evaluation.correctCount} / ${evaluation.totalCount}）',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: okAccent,
                            ),
                          ),
                        ),
                      ],
                    )
                  : Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: ShapeDecoration(
                        color: evaluation.outcome == MatchOutcome.partial
                            ? partialBg.withValues(alpha: dark ? .8 : .75)
                            : colors.errorContainer.withValues(
                                alpha: dark ? .55 : .45,
                              ),
                        shape: RoundedSuperellipseBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(
                            color: evaluation.outcome == MatchOutcome.partial
                                ? partialBorder
                                : colors.error.withValues(alpha: .35),
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            evaluation.outcome == MatchOutcome.partial
                                ? Icons.info_outline_rounded
                                : Icons.cancel_outlined,
                            size: 18,
                            color: evaluation.outcome == MatchOutcome.partial
                                ? partialFg
                                : colors.onErrorContainer,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '匹配正确 ${evaluation.correctCount} / ${evaluation.totalCount} 组，错误项下方已标出正确对应。',
                              style: TextStyle(
                                fontSize: 12.5,
                                height: _lineHeightFor(1.45),
                                fontWeight: FontWeight.w600,
                                color:
                                    evaluation.outcome == MatchOutcome.partial
                                    ? partialFg
                                    : colors.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _audioClip(ContentNode node) => CardAudioClip(
    controller: _audio,
    id: node.param('ID/') ?? '',
    label: node.text,
    store: widget.store,
    interactive: widget.interactive,
    pending: widget.pendingMedia[node.param('ID/')],
    onInteraction: () => _playbackGeneration++,
  );

  Widget _speechClip(ContentNode node) => CardSpeechClip(
    owner: _speechOwner,
    target: 'speech-${node.offset}',
    utterance: _utterance(node),
    interactive: widget.interactive,
    onPlay: () {
      _playbackGeneration++;
      CardSpeechController.instance.toggle(
        _speechOwner,
        'speech-${node.offset}',
        _utterance(node),
      );
    },
  );

  Widget _formula(String rawTex, {required bool inline, Color? color}) {
    final colors = Theme.of(context).colorScheme;
    final (:groups, :resolved) = resolveFormulaClozeWithGroups(
      rawTex,
      revealed: widget.revealed,
      openedGroups: _groups,
    );
    final hasHiddenCloze =
        !widget.revealed && groups.any((g) => !_groups.contains(g));
    final tex = normalizeAnkiTex(resolved);
    final fallback = _revealsLocked && hasHiddenCloze ? resolved : rawTex;
    final mathWidget = _CachedMathView(
      tex: tex,
      mathStyle: inline ? MathStyle.text : MathStyle.display,
      textStyle: TextStyle(
        fontSize: inline ? _fontSize : _fontSize + 2,
        color: color ?? colors.onSurface,
      ),
      onErrorFallback: (_) => Text(
        inline ? fallback : '公式无法显示：$fallback',
        style: TextStyle(
          fontSize: _fontSize,
          color: inline ? (color ?? colors.onSurface) : colors.error,
        ),
      ),
    );
    final math = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: inline ? mathWidget : RepaintBoundary(child: mathWidget),
    );
    if (!hasHiddenCloze || !widget.interactive || _revealsLocked) return math;
    final prefixes = [
      for (final group in groups)
        if (_clozePrefixes.contains(group)) _formulaHintPrefixes(rawTex)[group],
    ].nonNulls;
    return Semantics(
      button: true,
      label: '揭晓公式中的挖空',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () {
          AppHaptics.selection(context);
          setState(() => groups.forEach(_openClozeGroup));
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
          child: prefixes.isEmpty
              ? math
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    math,
                    Text(
                      prefixes.join('  '),
                      style: TextStyle(color: colors.primary),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Color? _parseHexColor(String hex) {
    final normalized = hex.length == 3
        ? '${hex[0]}${hex[0]}${hex[1]}${hex[1]}${hex[2]}${hex[2]}'
        : hex;
    final value = int.tryParse('ff$normalized', radix: 16);
    return value == null ? null : Color(value);
  }

  InlineSpan _span(ContentNode n, {Color? inheritedColor}) {
    if (n.kind == 'Speak') {
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: _speechClip(n),
        ),
      );
    }
    if (n.kind == 'Audio') {
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 240),
          child: _audioClip(n),
        ),
      );
    }
    final colors = Theme.of(context).colorScheme;
    if (n.kind == 'E') {
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: _formula(n.text, inline: true, color: inheritedColor),
      );
    }
    if (n.kind == 'Ref' || n.kind == 'Card') {
      if (_revealsLocked) return TextSpan(text: n.text);
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Tooltip(
          message: '预览引用卡片',
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: widget.interactive ? () => _reference(n) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                '↗ ${n.text.isEmpty ? '引用卡片' : n.text}',
                style: TextStyle(
                  fontSize: _fontSize,
                  color: colors.primary,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (n.kind == 'F') {
      final group = n.params.firstOrNull ?? '1';
      final visible = widget.revealed || _groups.contains(group);
      final prefix = _clozePrefixes.contains(group) ? _clozePrefix(n) : null;
      final clozeStyle = TextStyle(
        fontSize: _fontSize,
        color: colors.onPrimaryContainer,
        fontWeight: FontWeight.w600,
      );
      final hasRichChildren = n.children.any((child) => child.kind != 'text');
      final hiddenLabel = '  ${_hiddenClozeLabel(n)}  ';
      final Widget content = visible && hasRichChildren
          ? Text.rich(
              key: ValueKey(visible),
              TextSpan(
                children: [
                  for (final child in n.children)
                    child.kind == 'E'
                        ? WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: _formula(
                              child.text,
                              inline: true,
                              color: colors.onPrimaryContainer,
                            ),
                          )
                        : _span(
                            child,
                            inheritedColor: colors.onPrimaryContainer,
                          ),
                ],
              ),
              style: clozeStyle,
            )
          : Text(
              visible ? n.text : prefix ?? hiddenLabel,
              key: ValueKey((visible, prefix)),
              style: clozeStyle,
            );
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Semantics(
          button: !_revealsLocked,
          label: _revealsLocked
              ? null
              : visible
              ? n.text
              : '揭晓第 $group 组挖空',
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: widget.interactive && !_revealsLocked
                ? () {
                    AppHaptics.selection(context);
                    setState(() => _openClozeGroup(group));
                  }
                : null,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: visible
                    ? colors.primaryContainer.withValues(alpha: .42)
                    : colors.primaryContainer,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: visible
                      ? colors.primary.withValues(alpha: .22)
                      : colors.primary.withValues(alpha: .45),
                  width: 0.8,
                ),
              ),
              child: MediaQuery.disableAnimationsOf(context)
                  ? AnimatedSwitcher(
                      duration: _motion(context, 160),
                      child: content,
                    )
                  : AnimatedSize(
                      duration: _motion(context, 220),
                      curve: Curves.easeOutCubic,
                      child: AnimatedSwitcher(
                        duration: _motion(context, 200),
                        child: content,
                      ),
                    ),
            ),
          ),
        ),
      );
    }
    if (n.kind == 'unsupported') {
      return TextSpan(
        text: '〔暂不支持的内容〕\n${n.text}',
        style: TextStyle(color: colors.onSurfaceVariant, fontSize: 14),
      );
    }
    if (n.kind != 'T') return TextSpan(text: n.text);
    Color? color, background;
    for (final p in n.params) {
      if (_bgHexParamRe.hasMatch(p)) {
        background = _parseHexColor(p.substring(2));
      } else if (_fgHexParamRe.hasMatch(p)) {
        color = _parseHexColor(p.substring(1));
      }
    }
    // 深色模式下对极暗自定义字色提亮，对带自定义背景色但缺字色的文字自动匹配对比度。
    if (color != null &&
        background == null &&
        colors.brightness == Brightness.dark &&
        color.computeLuminance() < 0.14) {
      color = Color.lerp(color, colors.onSurface, .72);
    } else if (background != null && color == null) {
      color = background.computeLuminance() > 0.5
          ? const Color(0xFF1A1B20)
          : const Color(0xFFF5F6FA);
    }
    final decorations = <TextDecoration>[
      if (n.params.contains('U')) TextDecoration.underline,
      if (n.params.contains('S') ||
          n.params.contains('del') ||
          n.params.contains('strike'))
        TextDecoration.lineThrough,
    ];
    final isCode = n.params.contains('C') || n.params.contains('code');
    final isMark = n.params.contains('mark');
    final markBg = colors.brightness == Brightness.dark
        ? const Color(0xFF5A4A10)
        : const Color(0xFFFFF0A6);
    final style = TextStyle(
      fontWeight: n.params.contains('B') ? FontWeight.w700 : null,
      fontStyle: n.params.contains('I') ? FontStyle.italic : null,
      decoration: decorations.isEmpty
          ? null
          : TextDecoration.combine(decorations),
      color:
          color ??
          (isMark
              ? (colors.brightness == Brightness.dark
                    ? const Color(0xFFFFF3C4)
                    : const Color(0xFF2D2200))
              : null),
      backgroundColor:
          background ??
          (isMark
              ? markBg
              : isCode
              ? colors.surfaceContainerHighest.withValues(alpha: .7)
              : null),
      fontFamily: isCode ? 'monospace' : null,
      fontSize: isCode ? _fontSize * .92 : null,
    );
    final link = n.param('link/');
    if (link != null) {
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: InkWell(
          onTap: () async {
            final uri = Uri.tryParse(link.replaceAll('"', ''));
            if (uri != null && {'http', 'https'}.contains(uri.scheme)) {
              await launchUrl(uri);
            }
          },
          child: Text(
            n.text,
            style: style.copyWith(
              fontSize: _fontSize,
              color: colors.primary,
              decoration: TextDecoration.underline,
            ),
          ),
        ),
      );
    }
    if (n.params.contains('up') || n.params.contains('down')) {
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Transform.translate(
          offset: Offset(0, n.params.contains('up') ? -6 : 6),
          child: Text(n.text, style: style.copyWith(fontSize: _fontSize * .72)),
        ),
      );
    }
    if (n.children.any((child) => child.kind != 'text')) {
      final effectiveColor = color ?? inheritedColor;
      return TextSpan(
        style: style,
        children: [
          for (final child in n.children)
            _span(child, inheritedColor: effectiveColor),
        ],
      );
    }
    return TextSpan(text: n.text, style: style);
  }

  TextAlign _tableAlign(TableAlignment align) => switch (align) {
    TableAlignment.center => TextAlign.center,
    TableAlignment.right => TextAlign.right,
    TableAlignment.left => TextAlign.left,
  };

  double _visualCharsOf(List<ContentNode> nodes) {
    var total = 0.0;
    void walk(ContentNode n) {
      if (n.kind == 'E') {
        total += math.max(4.0, n.text.length * .65);
        return;
      }
      if (n.children.isNotEmpty) {
        for (final c in n.children) {
          walk(c);
        }
        return;
      }
      final s = n.text;
      final len = s.length;
      for (var i = 0; i < len; i++) {
        final cu = s.codeUnitAt(i);
        if (cu >= 0xDC00 && cu <= 0xDFFF) continue; // 跳过代理对低位
        total += cu > 0x7f ? 1.6 : 0.9;
      }
    }

    for (final n in nodes) {
      walk(n);
    }
    return total;
  }

  double _estimateTableColumnWeight(TableData table, int col) {
    var longest = col < table.headers.length
        ? _visualCharsOf(table.headers[col])
        : 0.0;
    for (final row in table.rows) {
      if (col < row.length) {
        final len = _visualCharsOf(row[col]);
        if (len > longest) longest = len;
      }
    }
    return longest.clamp(3.0, 18.0);
  }

  List<double> _cachedTableWeights(TableData table) {
    final existing = _tableWeightsCache[table];
    if (existing != null) return existing;
    final colCount = table.headers.length;
    final weights = List<double>.generate(
      colCount,
      (c) => _estimateTableColumnWeight(table, c),
      growable: false,
    );
    _tableWeightsCache[table] = weights;
    return weights;
  }

  Widget _tableBlock(TableData table) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final borderColor = colors.outlineVariant.withValues(
      alpha: dark ? .55 : .7,
    );
    final headerBg = colors.surfaceContainerHighest.withValues(
      alpha: dark ? .75 : .65,
    );
    final zebraBg = colors.surfaceContainerHighest.withValues(
      alpha: dark ? .28 : .25,
    );
    final cellStyle = TextStyle(
      fontSize: _fontSize * .92,
      height: _lineHeightFor(1.45),
    );
    final headerStyle = cellStyle.copyWith(fontWeight: FontWeight.w700);
    final colCount = table.headers.length;
    final weights = _cachedTableWeights(table);

    final rows = <TableRow>[
      TableRow(
        decoration: BoxDecoration(color: headerBg),
        children: [
          for (var c = 0; c < colCount; c++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Text.rich(
                TextSpan(children: table.headers[c].map(_span).toList()),
                textAlign: _tableAlign(table.alignments[c]),
                style: headerStyle,
              ),
            ),
        ],
      ),
      for (var r = 0; r < table.rows.length; r++)
        TableRow(
          decoration: r.isOdd ? BoxDecoration(color: zebraBg) : null,
          children: [
            for (var c = 0; c < colCount; c++)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: c < table.rows[r].length
                    ? Text.rich(
                        TextSpan(
                          children: table.rows[r][c].map(_span).toList(),
                        ),
                        textAlign: _tableAlign(table.alignments[c]),
                        style: cellStyle,
                      )
                    : const SizedBox.shrink(),
              ),
          ],
        ),
    ];

    return Padding(
      padding: EdgeInsets.symmetric(
        vertical: _blockSpacing(widget.compact ? 6 : 12),
      ),
      child: Container(
        decoration: ShapeDecoration(
          color: colors.surfaceContainerLowest.withValues(
            alpha: dark ? .35 : .6,
          ),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: borderColor),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxW = constraints.maxWidth;
            if (!maxW.isFinite || colCount == 0) {
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Table(
                  defaultColumnWidth: const IntrinsicColumnWidth(),
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  border: TableBorder.symmetric(
                    inside: BorderSide(color: borderColor, width: 0.7),
                  ),
                  children: rows,
                ),
              );
            }
            const minFitColWidth = 84.0;
            final needsScroll = colCount * minFitColWidth > maxW;
            if (!needsScroll) {
              // 列数适配当前宽度时按内容权重撑满整张外框，消除右侧大片留白。
              return Table(
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                columnWidths: {
                  for (var c = 0; c < colCount; c++)
                    c: FlexColumnWidth(weights[c]),
                },
                border: TableBorder.symmetric(
                  inside: BorderSide(color: borderColor, width: 0.7),
                ),
                children: rows,
              );
            }
            // 多列超宽时保留舒适列宽并支持横向平滑滚动。
            final rawWidths = [
              for (final w in weights) (w * 11.5 + 32.0).clamp(96.0, 220.0),
            ];
            final sum = rawWidths.fold<double>(0, (a, b) => a + b);
            final scale = sum < maxW ? maxW / sum : 1.0;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Table(
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                columnWidths: {
                  for (var c = 0; c < colCount; c++)
                    c: FixedColumnWidth(rawWidths[c] * scale),
                },
                border: TableBorder.symmetric(
                  inside: BorderSide(color: borderColor, width: 0.7),
                ),
                children: rows,
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _typeBlock(ContentNode node) {
    final question = node.typeQuestion!;
    final controller = _typeControllers[node.offset]!;
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final verticalPad = _blockSpacing(widget.compact ? 6 : 12);

    if (!widget.revealed && widget.interactive) {
      final shown = _typePrefixes[node.offset] ?? 0;
      final answer = question.primaryAnswer.trim().characters;
      final remaining = answer.length - shown;
      return Padding(
        padding: EdgeInsets.symmetric(vertical: verticalPad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppFormField(
              inlineLabel: true,
              TextField(
                key: ValueKey('type-input-${node.offset}'),
                controller: controller,
                autocorrect: false,
                enableSuggestions: false,
                contextMenuBuilder: glassTextContextMenuBuilder,
                textInputAction: TextInputAction.done,
                onChanged: (_) => widget.onObjectiveProgressChanged?.call(),
                onSubmitted: (_) => widget.onTypeSubmitted?.call(),
                style: TextStyle(
                  fontSize: _fontSize,
                  height: _lineHeightFor(1.4),
                ),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.keyboard_alt_outlined, size: 20),
                  labelText: question.hint ?? '输入拼写答案',
                  hintText: question.caseSensitive
                      ? '区分大小写，回车核对'
                      : '输入后回车或点下方揭晓核对',
                ),
              ),
            ),
            if (shown > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                child: Text(
                  '${answer.take(shown)}${remaining > 0 ? '…${'·' * (remaining - 1)}' : ''}',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
          ],
        ),
      );
    }

    final typed = controller.text.trim();
    final evaluation = _evaluateType(node, typed);
    final okBg = dark ? const Color(0xFF1A3424) : const Color(0xFFE7F6EC);
    final okFg = dark ? const Color(0xFFA7F3C0) : const Color(0xFF156032);
    final okBorder = (dark ? const Color(0xFF4ADE80) : const Color(0xFF22A055))
        .withValues(alpha: .5);

    if (!widget.interactive || typed.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: verticalPad),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: ShapeDecoration(
            color: colors.primaryContainer.withValues(alpha: .42),
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: colors.primary.withValues(alpha: .3)),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.interactive ? '拼写答案（未输入）' : '拼写题 · 标准答案',
                style: TextStyle(
                  fontSize: 12,
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                question.answers.join(' / '),
                style: TextStyle(
                  fontSize: _fontSize,
                  fontWeight: FontWeight.w700,
                  color: colors.onPrimaryContainer,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (evaluation.exactMatch) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: verticalPad),
        child: _RevealIn(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: ShapeDecoration(
              color: okBg,
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: okBorder),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.check_circle_rounded, color: okFg, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '拼写完全正确：${evaluation.expected}',
                    style: TextStyle(
                      fontSize: _fontSize,
                      fontWeight: FontWeight.w600,
                      color: okFg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.symmetric(vertical: verticalPad),
      child: _RevealIn(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: ShapeDecoration(
            color: colors.errorContainer.withValues(alpha: dark ? .45 : .35),
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: colors.error.withValues(alpha: .4)),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.spellcheck_rounded, size: 18, color: colors.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '拼写有差异 · 匹配度 ${(evaluation.similarity * 100).round()}%',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.error,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text.rich(
                TextSpan(
                  children: [
                    for (final seg in evaluation.segments)
                      switch (seg.kind) {
                        TypeDiffKind.equal => TextSpan(
                          text: seg.text,
                          style: TextStyle(
                            color: okFg,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        TypeDiffKind.delete => TextSpan(
                          text: seg.text,
                          style: TextStyle(
                            color: colors.onErrorContainer,
                            backgroundColor: colors.error.withValues(
                              alpha: dark ? .45 : .22,
                            ),
                            decoration: TextDecoration.lineThrough,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        TypeDiffKind.insert => TextSpan(
                          text: seg.text,
                          style: TextStyle(
                            color: okFg,
                            backgroundColor: okBg,
                            decoration: TextDecoration.underline,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      },
                  ],
                ),
                style: TextStyle(
                  fontSize: _fontSize,
                  height: _lineHeight,
                  letterSpacing: .3,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '你的拼写：$typed\n标准答案：${question.answers.join(' / ')}',
                style: TextStyle(
                  fontSize: 12,
                  height: _lineHeightFor(1.5),
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CodeBlockView extends StatefulWidget {
  const _CodeBlockView({
    required this.code,
    required this.language,
    required this.fontSize,
    required this.interactive,
    required this.lineHeight,
    required this.verticalPadding,
  });

  final String code;
  final String language;
  final double fontSize, lineHeight, verticalPadding;
  final bool interactive;

  @override
  State<_CodeBlockView> createState() => _CodeBlockViewState();
}

class _CodeBlockViewState extends State<_CodeBlockView> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final bg = dark
        ? colors.surfaceContainerHighest.withValues(alpha: .6)
        : colors.surfaceContainerHighest.withValues(alpha: .55);
    final headerBg = dark
        ? colors.surfaceContainerHigh.withValues(alpha: .85)
        : colors.surfaceContainerHighest.withValues(alpha: .85);
    final borderColor = colors.outlineVariant.withValues(alpha: .55);
    final codeSize = (widget.fontSize * .86).clamp(12.0, 22.0);

    return Padding(
      padding: EdgeInsets.symmetric(vertical: widget.verticalPadding),
      child: Container(
        decoration: ShapeDecoration(
          color: bg,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: borderColor),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              color: headerBg,
              child: Row(
                children: [
                  Icon(
                    Icons.code_rounded,
                    size: 14,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      widget.language.isEmpty ? '代码' : widget.language,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (widget.interactive)
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        AppHaptics.selection(context);
                        _copy();
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _copied
                                  ? Icons.check_rounded
                                  : Icons.copy_rounded,
                              size: 13,
                              color: _copied
                                  ? colors.primary
                                  : colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _copied ? '已复制' : '复制',
                              style: TextStyle(
                                fontSize: 11,
                                color: _copied
                                    ? colors.primary
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Builder(
              builder: (context) {
                final lineCount = '\n'.allMatches(widget.code).length + 1;
                final showLines = lineCount >= 3;
                final baseStyle = TextStyle(
                  fontFamily: 'monospace',
                  fontSize: codeSize,
                  height: widget.lineHeight,
                  color: colors.onSurface,
                );
                final highlighted = highlightCodeSpans(
                  widget.code,
                  language: widget.language,
                  brightness: colors.brightness,
                  baseColor: colors.onSurface,
                );
                final codeWidget = Text.rich(
                  TextSpan(children: highlighted),
                  style: baseStyle,
                );
                if (!showLines) {
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.all(14),
                    child: codeWidget,
                  );
                }
                final lineNumbers = [for (var i = 1; i <= lineCount; i++) '$i']
                    .join('\n');
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(10, 14, 8, 14),
                      decoration: BoxDecoration(
                        border: Border(
                          right: BorderSide(
                            color: borderColor.withValues(alpha: .45),
                          ),
                        ),
                      ),
                      child: Text(
                        lineNumbers,
                        textAlign: TextAlign.right,
                        style: baseStyle.copyWith(
                          color: colors.onSurfaceVariant.withValues(alpha: .65),
                        ),
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(12, 14, 14, 14),
                        child: codeWidget,
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _MediaImage extends StatefulWidget {
  const _MediaImage({
    super.key,
    required this.id,
    required this.store,
    required this.replace,
    this.pending,
    this.compact = false,
  });
  final String id;
  final AppStore store;
  final bool replace;
  final Uint8List? pending;
  final bool compact;
  @override
  State<_MediaImage> createState() => _MediaImageState();
}

class _MediaImageState extends State<_MediaImage> {
  Uint8List? _bytes;
  bool _loaded = false;
  int _mediaRevision = -1;
  int _ticket = 0;

  Size? _resolvedSize;
  Uint8List? _sizeSource;
  ImageStream? _imageStream;
  ImageStreamListener? _streamListener;

  @override
  void initState() {
    super.initState();
    widget.store.mediaRevision.addListener(_onMediaChanged);
    _reload();
  }

  @override
  void didUpdateWidget(_MediaImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.mediaRevision.removeListener(_onMediaChanged);
      widget.store.mediaRevision.addListener(_onMediaChanged);
      _mediaRevision = -1;
    }
    if (oldWidget.id != widget.id ||
        oldWidget.pending != widget.pending ||
        _mediaRevision != widget.store.mediaRevision.value) {
      if (oldWidget.id != widget.id) {
        _bytes = null;
        _loaded = false;
        _clearStream();
        _resolvedSize = null;
        _sizeSource = null;
      }
      _reload();
    }
  }

  @override
  void dispose() {
    widget.store.mediaRevision.removeListener(_onMediaChanged);
    _clearStream();
    super.dispose();
  }

  void _clearStream() {
    if (_imageStream != null && _streamListener != null) {
      _imageStream!.removeListener(_streamListener!);
    }
    _imageStream = null;
    _streamListener = null;
  }

  Size? _imageSizeOf(Uint8List bytes) {
    if (!identical(_sizeSource, bytes)) {
      _clearStream();
      _sizeSource = bytes;
      _resolvedSize = probeImageSize(bytes);
      if (_resolvedSize == null) {
        final stream = MemoryImage(bytes).resolve(ImageConfiguration.empty);
        final listener = ImageStreamListener((info, _) {
          final size = Size(
            info.image.width.toDouble(),
            info.image.height.toDouble(),
          );
          if (mounted && size.width > 0 && size.height > 0) {
            setState(() => _resolvedSize = size);
          }
          _clearStream();
        }, onError: (_, _) => _clearStream());
        _imageStream = stream;
        _streamListener = listener;
        stream.addListener(listener);
      }
    }
    return _resolvedSize;
  }

  void _onMediaChanged() {
    if (widget.pending != null) return;
    if (_mediaRevision != widget.store.mediaRevision.value) {
      _reload();
    }
  }

  void _reload() {
    _mediaRevision = widget.store.mediaRevision.value;
    if (widget.pending != null) {
      _bytes = widget.pending;
      _loaded = true;
      return;
    }
    final ticket = ++_ticket;
    widget.store.media(widget.id).then((bytes) {
      if (!mounted || ticket != _ticket) return;
      if (!identical(_bytes, bytes) || !_loaded) {
        setState(() {
          _bytes = bytes;
          _loaded = true;
        });
      }
    });
  }

  Widget _imageView(BuildContext context, Uint8List bytes) {
    final imageSize = _imageSizeOf(bytes);
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;

    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = computeAdaptiveImageLayout(
          imageSize: imageSize,
          maxWidth: constraints.maxWidth,
          viewportHeight: viewportHeight,
          dpr: dpr,
          compact: widget.compact,
          allowLongCrop: true,
        );

        final image = Image.memory(
          bytes,
          width: imageSize == null ? null : layout.displaySize.width,
          height: imageSize == null ? null : layout.displaySize.height,
          fit: layout.fit,
          alignment: layout.alignment,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          cacheWidth: layout.cacheBounds.cacheWidth,
          cacheHeight: layout.cacheBounds.cacheHeight,
          errorBuilder: (_, _, _) =>
              AdaptiveImageErrorCard(compact: widget.compact, borderRadius: 16),
        );

        final Widget content = imageSize == null
            ? ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: 48,
                  maxHeight: layout.displaySize.height,
                ),
                child: image,
              )
            : SizedBox(
                width: layout.displaySize.width,
                height: layout.displaySize.height,
                child: layout.isLongPortrait
                    ? Stack(
                        fit: StackFit.expand,
                        children: [
                          image,
                          // 超长竖图底部轻柔渐隐 + 液态玻璃风格提示角标，引导点击查看完整长图。
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: 64,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Colors.black.withValues(
                                        alpha: dark ? 0.62 : 0.52,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 10,
                            bottom: 10,
                            child: IgnorePointer(
                              child: ExcludeSemantics(
                                child: DecoratedBox(
                                  decoration: ShapeDecoration(
                                    color: Colors.black.withValues(alpha: 0.62),
                                    shape: StadiumBorder(
                                      side: BorderSide(
                                        color: Colors.white.withValues(
                                          alpha: 0.22,
                                        ),
                                      ),
                                    ),
                                  ),
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.unfold_more_rounded,
                                          size: 13,
                                          color: Colors.white,
                                        ),
                                        SizedBox(width: 4),
                                        Text(
                                          '长图 · 查看全图',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : image,
              );

        return Center(
          child: Semantics(
            button: true,
            label: layout.isLongPortrait ? '放大查看完整长图' : '放大图片',
            child: AdaptiveImageFrame(
              borderRadius: 16,
              minHeight: layout.minFrameHeight,
              fillWidth: layout.isUltraWide,
              onTap: () => showAdaptiveFullscreenImage(
                context: context,
                bytes: bytes,
                knownSize: imageSize,
              ),
              child: content,
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.pending ?? _bytes;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: widget.compact ? 6 : 12),
      child: bytes != null
          // 内存图片与已缓存图片首帧同步渲染，避免滚动或无关更新时闪回占位框。
          ? _imageView(context, bytes)
          : !_loaded
          ? AdaptiveImagePlaceholder(compact: widget.compact)
          : Container(
              padding: const EdgeInsets.all(24),
              decoration: ShapeDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              child: Column(
                children: [
                  const Icon(Icons.image_outlined, size: 32),
                  const SizedBox(height: 8),
                  const Text('尚未找到这张图片'),
                  Text(
                    '媒体 ID：${widget.id}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (widget.replace)
                    TextButton.icon(
                      onPressed: () async {
                        final result = await FilePicker.platform.pickFiles(
                          type: FileType.image,
                          withData: true,
                        );
                        final file = result?.files.firstOrNull;
                        if (file?.bytes != null) {
                          await widget.store.addMedia(
                            file!.name,
                            file.bytes!,
                            id: widget.id,
                          );
                          if (mounted) _reload();
                        }
                      },
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: const Text('关联本地图片'),
                    ),
                ],
              ),
            ),
    );
  }
}

/// 写卡悬浮窗中的单个公式或图片预览，随源码实时重绘。
class InlinePreview extends StatelessWidget {
  const InlinePreview({super.key, required this.token, required this.store});
  final InlineToken token;
  final AppStore store;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    if (token.tag == 'Pic') {
      final id = token.params
          .firstWhere((p) => p.startsWith('ID/'), orElse: () => 'ID/')
          .substring(3);
      return _InlineImage(key: ValueKey(id), id: id, store: store);
    }
    if (token.tag == 'Mask') {
      final id = token.params
          .firstWhere((p) => p.startsWith('ID/'), orElse: () => 'ID/')
          .substring(3);
      return ImageMaskInlinePreview(
        key: ValueKey('mask-inline-$id'),
        mediaId: id,
        body: token.body,
        store: store,
      );
    }
    final hint = TextStyle(fontSize: 13, color: c.onSurfaceVariant);
    if (token.body.trim().isEmpty) return Text('输入公式后在这里预览', style: hint);
    final inline = token.params.contains('inline');
    final tex = normalizeAnkiTex(
      resolveFormulaCloze(token.body, revealed: true, openedGroups: const {}),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: _CachedMathView(
        tex: tex,
        mathStyle: inline ? MathStyle.text : MathStyle.display,
        textStyle: TextStyle(
          fontSize: store.preferences.fontSize + (inline ? 0 : 2),
          color: c.onSurface,
        ),
        onErrorFallback: (_) => Text('公式尚未完整', style: hint),
      ),
    );
  }
}

/// 悬浮窗用的紧凑图片：按真实宽高比自适应尺寸、不放大糊化小图，加载与重新读取时保留上一张避免闪烁。
class _InlineImage extends StatefulWidget {
  const _InlineImage({super.key, required this.id, required this.store});
  final String id;
  final AppStore store;
  @override
  State<_InlineImage> createState() => _InlineImageState();
}

class _InlineImageState extends State<_InlineImage> {
  Uint8List? _bytes;
  bool _loaded = false;
  int _mediaRevision = -1;
  Size? _resolvedSize;

  @override
  void initState() {
    super.initState();
    widget.store.mediaRevision.addListener(_reload);
    _reload();
  }

  @override
  void didUpdateWidget(_InlineImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.mediaRevision.removeListener(_reload);
      widget.store.mediaRevision.addListener(_reload);
      _mediaRevision = -1;
    }
    if (oldWidget.id != widget.id) {
      _mediaRevision = -1;
      _bytes = null;
      _resolvedSize = null;
      _loaded = false;
    }
    _reload();
  }

  @override
  void dispose() {
    widget.store.mediaRevision.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (_mediaRevision == widget.store.mediaRevision.value) return;
    _mediaRevision = widget.store.mediaRevision.value;
    final revision = _mediaRevision;
    widget.store.media(widget.id).then((bytes) {
      if (!mounted || revision != _mediaRevision) return;
      if (!identical(_bytes, bytes) || !_loaded) {
        setState(() {
          _bytes = bytes;
          _resolvedSize = bytes == null ? null : probeImageSize(bytes);
          _loaded = true;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final hint = TextStyle(fontSize: 13, color: c.onSurfaceVariant);
    if (_bytes == null) {
      return SizedBox(
        height: 96,
        child: Center(
          child: _loaded
              ? Text('尚未找到这张图片', style: hint)
              : const SizedBox.square(
                  dimension: 20,
                  child: AppProgress(CircularProgressIndicator(strokeWidth: 2)),
                ),
        ),
      );
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 260.0;
        final layout = computeAdaptiveImageLayout(
          imageSize: _resolvedSize,
          maxWidth: maxW,
          viewportHeight: MediaQuery.sizeOf(context).height,
          dpr: dpr,
          compact: true,
          allowLongCrop: false,
          maxHeightOverride: 132,
        );
        return Center(
          child: AdaptiveImageFrame(
            borderRadius: 12,
            minHeight: layout.minFrameHeight,
            fillWidth: layout.isUltraWide,
            child: SizedBox(
              width: _resolvedSize == null ? null : layout.displaySize.width,
              height: _resolvedSize == null ? 120 : layout.displaySize.height,
              child: Image.memory(
                _bytes!,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
                cacheWidth: layout.cacheBounds.cacheWidth,
                cacheHeight: layout.cacheBounds.cacheHeight,
                errorBuilder: (_, _, _) =>
                    Center(child: Text('图片无法解码', style: hint)),
              ),
            ),
          ),
        );
      },
    );
  }
}

Duration _motion(BuildContext context, int ms) =>
    context.motionDuration(Duration(milliseconds: ms));

/// 新出现的内容淡入并轻微上浮；减少动态效果时去掉上浮位移，保留柔和淡入。
class _RevealIn extends StatelessWidget {
  const _RevealIn({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: _motion(context, 320),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: reduced
            ? child
            : Transform.translate(
                offset: Offset(0, 12 * (1 - t)),
                child: child,
              ),
      ),
    );
  }
}
