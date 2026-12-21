import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../content/image_mask.dart' show probeImageSize;
import '../content/photo_enhance.dart';
export '../content/photo_enhance.dart' show PhotoCropMode, PhotoEnhancePreset;
import 'adaptive_image.dart';
import 'glass/adaptive_controls.dart';
import 'glass/button_hover.dart';
import 'glass/compat.dart' show GlassContext, SurfaceLevel;
import 'glass/floating_header.dart';
import 'glass/liquid_glass.dart';
import 'glass/navigation_dock.dart'
    show
        ElasticButton,
        ElasticPress,
        FloatingNavigationBar,
        NavigationDockDestination,
        dockShadows;

/// 裁切与矫正器记住的用户习惯（模式、矩形比例与可选画质预设）。
@immutable
class PhotoCropHabit {
  const PhotoCropHabit({
    this.mode = PhotoCropMode.perspective,
    this.aspectRatio,
    this.preset = PhotoEnhancePreset.original,
  });

  final PhotoCropMode mode;
  final double? aspectRatio;
  final PhotoEnhancePreset preset;

  String get modeCode =>
      mode == PhotoCropMode.rectangle ? 'rectangle' : 'perspective';

  String get aspectCode {
    if (mode != PhotoCropMode.rectangle || aspectRatio == null) return 'free';
    if ((aspectRatio! - 4 / 3).abs() < 0.01) return '4:3';
    if ((aspectRatio! - 16 / 9).abs() < 0.01) return '16:9';
    if ((aspectRatio! - 1.0).abs() < 0.01) return '1:1';
    return 'free';
  }

  static PhotoCropHabit fromCodes({
    required String mode,
    required String aspect,
    PhotoEnhancePreset preset = PhotoEnhancePreset.original,
  }) {
    final cropMode = mode == 'rectangle'
        ? PhotoCropMode.rectangle
        : PhotoCropMode.perspective;
    final ratio = switch (cropMode == PhotoCropMode.rectangle
        ? aspect
        : 'free') {
      '4:3' => 4 / 3,
      '16:9' => 16 / 9,
      '1:1' => 1.0,
      _ => null,
    };
    return PhotoCropHabit(mode: cropMode, aspectRatio: ratio, preset: preset);
  }
}

/// 打开拍照裁切与透视矫正编辑器；用户点击“完成”返回优化后的图片字节，取消返回 null。
Future<Uint8List?> showPhotoCropEditor(
  BuildContext context, {
  required Uint8List imageBytes,
  String title = '优化拍照',
  PhotoCropHabit? initialHabit,
  ValueChanged<PhotoCropHabit>? onHabitChanged,
}) async => (await showPhotoCropEditorResult(
  context,
  imageBytes: imageBytes,
  title: title,
  initialHabit: initialHabit,
  onHabitChanged: onHabitChanged,
))?.bytes;

class PhotoCropEditResult {
  const PhotoCropEditResult({
    required this.bytes,
    required this.geometryChanged,
  });

  final Uint8List bytes;
  final bool geometryChanged;
}

class _PhotoCropRoute<T> extends PageRoute<T> {
  _PhotoCropRoute({
    required this.page,
    required this.transition,
    required this.reverseTransition,
    required this.reduceMotion,
  }) : super(settings: const RouteSettings(name: '优化拍照'));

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

Future<PhotoCropEditResult?> showPhotoCropEditorResult(
  BuildContext context, {
  required Uint8List imageBytes,
  String title = '优化拍照',
  PhotoCropHabit? initialHabit,
  ValueChanged<PhotoCropHabit>? onHabitChanged,
}) => Navigator.of(context).push<PhotoCropEditResult>(
  _PhotoCropRoute<PhotoCropEditResult>(
    page: PhotoCropEditorPage._withResult(
      imageBytes: imageBytes,
      title: title,
      initialHabit: initialHabit,
      onHabitChanged: onHabitChanged,
    ),
    transition: context.motionDuration(
      const Duration(milliseconds: 280),
      reduced: const Duration(milliseconds: 160),
    ),
    reverseTransition: context.motionDuration(
      const Duration(milliseconds: 260),
      reduced: const Duration(milliseconds: 150),
    ),
    reduceMotion: MediaQuery.disableAnimationsOf(context),
  ),
);

enum _EditorTab { crop, enhance }

enum _HandleTarget {
  none,
  cornerTL,
  cornerTR,
  cornerBR,
  cornerBL,
  edgeTop,
  edgeRight,
  edgeBottom,
  edgeLeft,
  moveBody,
}

/// 拍照裁切、四点透视矫正、旋转微调与文档清晰增强编辑器。
/// 视觉沿用 Mecard 的液态玻璃胶囊、超椭圆画布容器、浅/深色自适应与减少动态效果偏好。
class PhotoCropEditorPage extends StatefulWidget {
  const PhotoCropEditorPage({
    super.key,
    required this.imageBytes,
    this.title = '优化拍照',
    this.initialHabit,
    this.onHabitChanged,
  }) : _returnEditResult = false;

  const PhotoCropEditorPage._withResult({
    required this.imageBytes,
    required this.title,
    this.initialHabit,
    this.onHabitChanged,
  }) : _returnEditResult = true;

  /// 无持久化回调时，仍在本会话内记住用户上一次使用的裁切模式与比例。
  static PhotoCropHabit lastHabit = const PhotoCropHabit();

  final Uint8List imageBytes;
  final String title;
  final PhotoCropHabit? initialHabit;
  final ValueChanged<PhotoCropHabit>? onHabitChanged;
  final bool _returnEditResult;

  @override
  State<PhotoCropEditorPage> createState() => _PhotoCropEditorPageState();
}

class _PhotoCropEditorPageState extends State<PhotoCropEditorPage> {
  // 铺满舞台的宽松触控命中半径（含图片外缘留白区，确保四角与四边 100% 轻松抓住）。
  static const _stageInset = 22.0;
  static const _cornerHitRadius = 36.0;
  static const _edgeHitRadius = 28.0;
  static const _minRectSpan = 0.08;

  late PhotoEditSpec _spec;
  bool _pendingInitialAspectFit = false;
  _EditorTab _tab = _EditorTab.crop;
  Size? _sourceSize;
  ui.Image? _decodedImage;
  Size _lastFittedCanvas = const Size(300, 300);

  // 拖拽角点/边线期间仅通过 CustomPainter(repaint) 与放大镜局部刷新，不重建舞台与玻璃工具栏。
  final _overlayTick = ValueNotifier<int>(0);
  final _cursorNotifier = ValueNotifier<MouseCursor>(SystemMouseCursors.basic);
  _HandleTarget _dragTarget = _HandleTarget.none;
  _HandleTarget _hoverTarget = _HandleTarget.none;
  Offset? _dragStartImgPx;
  List<Offset>? _dragStartQuad;

  // 复用已解码 RGBA 与同几何下的多画质预览缓存，消除重复解码与来回切滤镜的重算卡顿。
  Uint8List? _cachedSrcRgba;
  int? _cachedSrcW;
  int? _cachedSrcH;
  Future<({Uint8List rgba, int width, int height})?>? _srcRgbaFuture;
  final Map<PhotoEnhancePreset, Uint8List> _previewCache = {};

  bool _renderingPreview = false;
  bool _comparingOriginal = false;
  bool _exporting = false;
  Uint8List? _previewBytes;
  int _previewSeq = 0;

  @override
  void initState() {
    super.initState();
    _sourceSize = probeImageSize(widget.imageBytes);
    final habit = widget.initialHabit ?? PhotoCropEditorPage.lastHabit;
    final initialQuad =
        habit.mode == PhotoCropMode.rectangle &&
            habit.aspectRatio != null &&
            _sourceSize != null
        ? fitRectangleQuad(
            PhotoEditSpec.defaultQuad,
            canvasSize: _sourceSize!,
            aspectRatio: habit.aspectRatio,
          )
        : PhotoEditSpec.defaultQuad;
    _pendingInitialAspectFit =
        habit.mode == PhotoCropMode.rectangle &&
        habit.aspectRatio != null &&
        _sourceSize == null;
    _spec = PhotoEditSpec(
      mode: habit.mode,
      aspectRatio: habit.mode == PhotoCropMode.rectangle
          ? habit.aspectRatio
          : null,
      quad: initialQuad,
      preset: habit.preset,
    );
    unawaited(_decodeSourceImage());
  }

  @override
  void dispose() {
    _decodedImage?.dispose();
    _decodedImage = null;
    _cachedSrcRgba = null;
    _srcRgbaFuture = null;
    _previewCache.clear();
    _overlayTick.dispose();
    _cursorNotifier.dispose();
    super.dispose();
  }

  void _invalidatePreviewCache() {
    _previewBytes = null;
    _previewCache.clear();
    _overlayTick.value++;
  }

  Future<({Uint8List rgba, int width, int height})?> _ensureSrcRgba() {
    if (_cachedSrcRgba != null && _cachedSrcW != null && _cachedSrcH != null) {
      return Future.value((
        rgba: _cachedSrcRgba!,
        width: _cachedSrcW!,
        height: _cachedSrcH!,
      ));
    }
    final pending = _srcRgbaFuture;
    if (pending != null) return pending;
    final img = _decodedImage;
    if (img == null) return Future.value(null);
    final task = () async {
      try {
        final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data == null || !mounted) return null;
        final bytes =
            data.offsetInBytes == 0 &&
                data.lengthInBytes == data.buffer.lengthInBytes
            ? data.buffer.asUint8List()
            : Uint8List.fromList(
                data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
              );
        _cachedSrcRgba = bytes;
        _cachedSrcW = img.width;
        _cachedSrcH = img.height;
        return (rgba: bytes, width: img.width, height: img.height);
      } catch (_) {
        return null;
      } finally {
        _srcRgbaFuture = null;
      }
    }();
    _srcRgbaFuture = task;
    return task;
  }

  Future<void> _decodeSourceImage() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.imageBytes);
      try {
        final frame = await codec.getNextFrame();
        if (!mounted) {
          frame.image.dispose();
          return;
        }
        final img = frame.image;
        setState(() {
          _decodedImage?.dispose();
          _decodedImage = img;
          _sourceSize = Size(img.width.toDouble(), img.height.toDouble());
          if (_pendingInitialAspectFit &&
              _spec.mode == PhotoCropMode.rectangle &&
              _spec.aspectRatio != null) {
            _pendingInitialAspectFit = false;
            _spec = _spec.copyWith(
              quad: fitRectangleQuad(
                _spec.quad,
                canvasSize: _sourceSize!,
                aspectRatio: _spec.aspectRatio,
              ),
            );
          }
        });
      } finally {
        codec.dispose();
      }
    } catch (_) {
      // 解码失败时仍可回退展示原图字节。
    }
  }

  Size get _rotatedImageSize {
    final raw = _sourceSize ?? const Size(4, 3);
    return _spec.normalizedTurns.isOdd ? Size(raw.height, raw.width) : raw;
  }

  bool get _isEnhanceTab => _tab == _EditorTab.enhance;

  void _selectTab(_EditorTab next) {
    if (_tab == next || _exporting) return;
    setState(() {
      _tab = next;
      _comparingOriginal = false;
      if (_dragTarget != _HandleTarget.none) {
        _dragTarget = _HandleTarget.none;
        _overlayTick.value++;
      }
      _hoverTarget = _HandleTarget.none;
    });
    if (next == _EditorTab.enhance) {
      unawaited(_refreshPreview());
    }
  }

  void _selectGeometryOption({
    required PhotoCropMode mode,
    double? aspectRatio,
  }) {
    if (_exporting) return;
    setState(() {
      if (mode == PhotoCropMode.perspective) {
        _spec = _spec.copyWith(
          mode: PhotoCropMode.perspective,
          straightenDegrees: 0,
          clearAspectRatio: true,
        );
      } else {
        final fittedQuad = fitRectangleQuad(
          _spec.quad,
          canvasSize: _lastFittedCanvas,
          aspectRatio: aspectRatio,
        );
        _spec = _spec.copyWith(
          mode: PhotoCropMode.rectangle,
          quad: fittedQuad,
          aspectRatio: aspectRatio,
          clearAspectRatio: aspectRatio == null,
        );
      }
      _invalidatePreviewCache();
    });
  }

  static const _geometryOptions =
      <({String label, PhotoCropMode mode, double? ratio})>[
        (label: '透视', mode: PhotoCropMode.perspective, ratio: null),
        (label: '自由', mode: PhotoCropMode.rectangle, ratio: null),
        (label: '4:3', mode: PhotoCropMode.rectangle, ratio: 4 / 3),
        (label: '16:9', mode: PhotoCropMode.rectangle, ratio: 16 / 9),
        (label: '1:1', mode: PhotoCropMode.rectangle, ratio: 1.0),
      ];

  int get _selectedGeometryIndex {
    for (var i = 0; i < _geometryOptions.length; i++) {
      final opt = _geometryOptions[i];
      if (_isGeometrySelected(opt.mode, opt.ratio)) return i;
    }
    return 0;
  }

  bool _isGeometrySelected(PhotoCropMode mode, double? ratio) {
    if (_spec.mode != mode) return false;
    if (mode == PhotoCropMode.perspective) return true;
    if (ratio == null) return _spec.aspectRatio == null;
    return _spec.aspectRatio != null &&
        (_spec.aspectRatio! - ratio).abs() < 0.01;
  }

  void _rotate(int delta) {
    if (_exporting) return;
    setState(() {
      _spec = _spec.rotatedBy(delta);
      if (_spec.mode == PhotoCropMode.rectangle && _spec.aspectRatio != null) {
        final nextQuad = fitRectangleQuad(
          _spec.quad,
          canvasSize: _rotatedImageSize,
          aspectRatio: _spec.aspectRatio,
        );
        _spec = _spec.copyWith(quad: nextQuad);
      }
      _invalidatePreviewCache();
    });
    if (_isEnhanceTab) {
      unawaited(_refreshPreview());
    }
  }

  void _setPreset(PhotoEnhancePreset preset) {
    if (_spec.preset == preset || _exporting) return;
    setState(() {
      _spec = _spec.copyWith(preset: preset);
      _comparingOriginal = false;
    });
    if (_isEnhanceTab) {
      unawaited(_refreshPreview());
    }
  }

  void _setStraighten(double degrees) {
    if (_exporting) return;
    final snapped = degrees.abs() < 0.35 ? 0.0 : degrees.clamp(-15.0, 15.0);
    setState(() {
      _spec = _spec.copyWith(straightenDegrees: snapped);
      _invalidatePreviewCache();
    });
  }

  void _resetAll() {
    if (_spec.isIdentity || _exporting) return;
    setState(() {
      _spec = PhotoEditSpec(
        mode: _spec.mode,
        aspectRatio: _spec.mode == PhotoCropMode.rectangle
            ? _spec.aspectRatio
            : null,
      );
      _comparingOriginal = false;
      _invalidatePreviewCache();
      _dragTarget = _HandleTarget.none;
    });
    if (_isEnhanceTab) {
      unawaited(_refreshPreview());
    }
  }

  Future<void> _refreshPreview() async {
    final seq = ++_previewSeq;
    if (_spec.isIdentity) {
      if (mounted) {
        setState(() {
          _previewBytes = widget.imageBytes;
          _renderingPreview = false;
        });
      }
      return;
    }
    final cached = _previewCache[_spec.preset];
    if (cached != null) {
      if (mounted) {
        setState(() {
          _previewBytes = cached;
          _renderingPreview = false;
        });
      }
      return;
    }
    setState(() => _renderingPreview = true);
    try {
      final preset = _spec.preset;
      final pre = await _ensureSrcRgba();
      if (!mounted || seq != _previewSeq) return;
      final bytes = await renderEditedPhotoBytes(
        widget.imageBytes,
        _spec,
        maxOutputSide: 960,
        predecodedRgba: pre?.rgba,
        predecodedWidth: pre?.width,
        predecodedHeight: pre?.height,
      );
      if (!mounted || seq != _previewSeq) return;
      _previewCache[preset] = bytes;
      setState(() {
        _previewBytes = bytes;
        _renderingPreview = false;
      });
    } catch (_) {
      if (!mounted || seq != _previewSeq) return;
      setState(() {
        _previewBytes = widget.imageBytes;
        _renderingPreview = false;
      });
    }
  }

  void _rememberHabit() {
    final habit = PhotoCropHabit(
      mode: _spec.mode,
      aspectRatio: _spec.mode == PhotoCropMode.rectangle
          ? _spec.aspectRatio
          : null,
      preset: _spec.preset,
    );
    PhotoCropEditorPage.lastHabit = PhotoCropHabit(
      mode: habit.mode,
      aspectRatio: habit.aspectRatio,
    );
    widget.onHabitChanged?.call(habit);
  }

  Future<void> _finish() async {
    if (_exporting) return;
    _rememberHabit();
    final spec = _spec;
    if (spec.isIdentity) {
      _complete(widget.imageBytes, geometryChanged: false);
      return;
    }
    setState(() => _exporting = true);
    try {
      final pre = await _ensureSrcRgba();
      if (!mounted) return;
      final output = await renderEditedPhotoBytes(
        widget.imageBytes,
        spec,
        maxOutputSide: 1920,
        predecodedRgba: pre?.rgba,
        predecodedWidth: pre?.width,
        predecodedHeight: pre?.height,
      );
      if (!mounted) return;
      _complete(output, geometryChanged: spec.hasGeometryChanges);
    } catch (_) {
      if (!mounted) return;
      setState(() => _exporting = false);
      if (LiquidGlassScope.modernOf(context)) {
        showGlassNotice(
          context,
          '图片矫正处理失败，请重试或直接取消',
          tone: GlassNoticeTone.error,
        );
      } else {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('图片矫正处理失败，请重试或直接取消')));
      }
    }
  }

  void _complete(Uint8List bytes, {required bool geometryChanged}) {
    if (widget._returnEditResult) {
      Navigator.pop(
        context,
        PhotoCropEditResult(bytes: bytes, geometryChanged: geometryChanged),
      );
    } else {
      Navigator.pop(context, bytes);
    }
  }

  Offset _toCanvasPx(Offset norm, Size canvas) =>
      Offset(norm.dx * canvas.width, norm.dy * canvas.height);

  bool _pointInQuad(Offset p, List<Offset> q) {
    for (var i = 0; i < 4; i++) {
      final a = q[i];
      final b = q[(i + 1) % 4];
      final cross =
          (b.dx - a.dx) * (p.dy - a.dy) - (b.dy - a.dy) * (p.dx - a.dx);
      if (cross < 0) return false;
    }
    return true;
  }

  double _distToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (len2 < 1e-6) return (p - a).distance;
    final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2).clamp(
      0.0,
      1.0,
    );
    final proj = Offset(a.dx + ab.dx * t, a.dy + ab.dy * t);
    return (p - proj).distance;
  }

  /// 在相对于图片左上角的坐标 [imgLocal] 中命中四角、四边中点或选区内部。
  /// 因手势容器已扩展到整个画布舞台，[imgLocal] 可位于图片外缘留白区（负值或超过宽高），
  /// 从而保证四个角点与上下左右四条边中点 100% 稳定命中。
  _HandleTarget _hitTest(Offset imgLocal, Size fitted) {
    final pts = [for (final q in _spec.quad) _toCanvasPx(q, fitted)];
    const cornerTargets = [
      _HandleTarget.cornerTL,
      _HandleTarget.cornerTR,
      _HandleTarget.cornerBR,
      _HandleTarget.cornerBL,
    ];
    _HandleTarget bestCorner = _HandleTarget.none;
    var bestDist = _cornerHitRadius;
    for (var i = 0; i < 4; i++) {
      final d = (imgLocal - pts[i]).distance;
      if (d <= bestDist) {
        bestDist = d;
        bestCorner = cornerTargets[i];
      }
    }
    if (bestCorner != _HandleTarget.none) return bestCorner;

    const edgeTargets = [
      _HandleTarget.edgeTop,
      _HandleTarget.edgeRight,
      _HandleTarget.edgeBottom,
      _HandleTarget.edgeLeft,
    ];
    _HandleTarget bestEdge = _HandleTarget.none;
    var bestEdgeDist = _edgeHitRadius;
    for (var i = 0; i < 4; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % 4];
      if ((b - a).distance < 44.0) continue;
      final d = _distToSegment(imgLocal, a, b);
      if (d <= bestEdgeDist) {
        bestEdgeDist = d;
        bestEdge = edgeTargets[i];
      }
    }
    if (bestEdge != _HandleTarget.none) return bestEdge;

    if (_pointInQuad(imgLocal, pts)) return _HandleTarget.moveBody;
    return _HandleTarget.none;
  }

  int? get _activeCornerIndex => switch (_dragTarget) {
    _HandleTarget.cornerTL => 0,
    _HandleTarget.cornerTR => 1,
    _HandleTarget.cornerBR => 2,
    _HandleTarget.cornerBL => 3,
    _ => null,
  };

  MouseCursor _cursorForTarget(_HandleTarget target) => switch (target) {
    _HandleTarget.cornerTL ||
    _HandleTarget.cornerBR => SystemMouseCursors.resizeUpLeftDownRight,
    _HandleTarget.cornerTR ||
    _HandleTarget.cornerBL => SystemMouseCursors.resizeUpRightDownLeft,
    _HandleTarget.edgeTop ||
    _HandleTarget.edgeBottom => SystemMouseCursors.resizeUpDown,
    _HandleTarget.edgeLeft ||
    _HandleTarget.edgeRight => SystemMouseCursors.resizeLeftRight,
    _HandleTarget.moveBody =>
      _dragTarget == _HandleTarget.moveBody
          ? SystemMouseCursors.grabbing
          : SystemMouseCursors.grab,
    _HandleTarget.none => SystemMouseCursors.basic,
  };

  void _syncCursor() {
    final target = _dragTarget != _HandleTarget.none
        ? _dragTarget
        : _hoverTarget;
    final next = _cursorForTarget(target);
    if (_cursorNotifier.value != next) {
      _cursorNotifier.value = next;
    }
  }

  void _onHover(Offset stageLocal, Offset imageOrigin, Size fitted) {
    if (_dragTarget != _HandleTarget.none) return;
    final next = _hitTest(stageLocal - imageOrigin, fitted);
    if (next != _hoverTarget) {
      _hoverTarget = next;
      _syncCursor();
    }
  }

  void _onPanStart(DragStartDetails details, Offset imageOrigin, Size fitted) {
    if (_exporting) return;
    final imgLocal = details.localPosition - imageOrigin;
    final target = _hitTest(imgLocal, fitted);
    if (target == _HandleTarget.none) return;
    _dragTarget = target;
    _dragStartImgPx = imgLocal;
    _dragStartQuad = List<Offset>.from(_spec.quad);
    _syncCursor();
    _overlayTick.value++;
  }

  void _onPanUpdate(
    DragUpdateDetails details,
    Offset imageOrigin,
    Size fitted,
  ) {
    if (_dragTarget == _HandleTarget.none ||
        _dragStartImgPx == null ||
        _dragStartQuad == null ||
        fitted.width <= 0 ||
        fitted.height <= 0) {
      return;
    }
    final imgLocal = details.localPosition - imageOrigin;
    final deltaNorm = Offset(
      (imgLocal.dx - _dragStartImgPx!.dx) / fitted.width,
      (imgLocal.dy - _dragStartImgPx!.dy) / fitted.height,
    );
    final origin = _dragStartQuad!;
    final next = _spec.mode == PhotoCropMode.rectangle
        ? _updateRectangleQuad(origin, deltaNorm, fitted)
        : _updatePerspectiveQuad(origin, deltaNorm);
    if (next != null) {
      _spec = _spec.copyWith(quad: next);
      _invalidatePreviewCache();
      _overlayTick.value++;
    }
  }

  void _onPanEnd(DragEndDetails _) => _finishDrag();
  void _onPanCancel() => _finishDrag();

  void _finishDrag() {
    if (_dragTarget == _HandleTarget.none) return;
    _dragTarget = _HandleTarget.none;
    _dragStartImgPx = null;
    _dragStartQuad = null;
    _syncCursor();
    _overlayTick.value++;
    if (mounted) setState(() {});
  }

  /// 透视模式：采用相对位移增量，并在逼近非凸退化边界时二分逼近最大合法位置，避免卡顿死锁。
  List<Offset>? _updatePerspectiveQuad(List<Offset> origin, Offset delta) {
    List<Offset>? buildWithScale(double t) {
      final d = delta * t;
      final candidate = List<Offset>.from(origin);
      switch (_dragTarget) {
        case _HandleTarget.cornerTL:
          candidate[0] = _clampOffset(origin[0] + d);
        case _HandleTarget.cornerTR:
          candidate[1] = _clampOffset(origin[1] + d);
        case _HandleTarget.cornerBR:
          candidate[2] = _clampOffset(origin[2] + d);
        case _HandleTarget.cornerBL:
          candidate[3] = _clampOffset(origin[3] + d);
        case _HandleTarget.edgeTop:
          candidate[0] = _clampOffset(origin[0] + d);
          candidate[1] = _clampOffset(origin[1] + d);
        case _HandleTarget.edgeRight:
          candidate[1] = _clampOffset(origin[1] + d);
          candidate[2] = _clampOffset(origin[2] + d);
        case _HandleTarget.edgeBottom:
          candidate[2] = _clampOffset(origin[2] + d);
          candidate[3] = _clampOffset(origin[3] + d);
        case _HandleTarget.edgeLeft:
          candidate[3] = _clampOffset(origin[3] + d);
          candidate[0] = _clampOffset(origin[0] + d);
        case _HandleTarget.moveBody:
          var minX = 1.0, minY = 1.0, maxX = 0.0, maxY = 0.0;
          for (final p in origin) {
            if (p.dx < minX) minX = p.dx;
            if (p.dy < minY) minY = p.dy;
            if (p.dx > maxX) maxX = p.dx;
            if (p.dy > maxY) maxY = p.dy;
          }
          final dx = d.dx.clamp(-minX, 1.0 - maxX);
          final dy = d.dy.clamp(-minY, 1.0 - maxY);
          for (var i = 0; i < 4; i++) {
            candidate[i] = Offset(origin[i].dx + dx, origin[i].dy + dy);
          }
        case _HandleTarget.none:
          return null;
      }
      return isValidConvexQuad(candidate) ? candidate : null;
    }

    final full = buildWithScale(1.0);
    if (full != null) return full;

    // 快速拖动越过凸边界时，二分回退至最接近手指的合法凸四边形。
    var lo = 0.0;
    var hi = 1.0;
    List<Offset>? best;
    for (var i = 0; i < 6; i++) {
      final mid = (lo + hi) * 0.5;
      final candidate = buildWithScale(mid);
      if (candidate != null) {
        best = candidate;
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return best;
  }

  /// 正交矩形模式：统一使用相对位移 `origin + delta`，四个角与上下左右四边均丝滑跟手不跳位。
  List<Offset>? _updateRectangleQuad(
    List<Offset> origin,
    Offset delta,
    Size canvas,
  ) {
    var left = origin[0].dx;
    var top = origin[0].dy;
    var right = origin[2].dx;
    var bottom = origin[2].dy;

    if (_dragTarget == _HandleTarget.moveBody) {
      final dx = delta.dx.clamp(-left, 1.0 - right);
      final dy = delta.dy.clamp(-top, 1.0 - bottom);
      left += dx;
      right += dx;
      top += dy;
      bottom += dy;
      return [
        Offset(left, top),
        Offset(right, top),
        Offset(right, bottom),
        Offset(left, bottom),
      ];
    }

    final ratio = _spec.aspectRatio;
    if (ratio == null || canvas.width <= 0 || canvas.height <= 0) {
      switch (_dragTarget) {
        case _HandleTarget.cornerTL:
          left = (left + delta.dx).clamp(0.0, right - _minRectSpan);
          top = (top + delta.dy).clamp(0.0, bottom - _minRectSpan);
        case _HandleTarget.cornerTR:
          right = (right + delta.dx).clamp(left + _minRectSpan, 1.0);
          top = (top + delta.dy).clamp(0.0, bottom - _minRectSpan);
        case _HandleTarget.cornerBR:
          right = (right + delta.dx).clamp(left + _minRectSpan, 1.0);
          bottom = (bottom + delta.dy).clamp(top + _minRectSpan, 1.0);
        case _HandleTarget.cornerBL:
          left = (left + delta.dx).clamp(0.0, right - _minRectSpan);
          bottom = (bottom + delta.dy).clamp(top + _minRectSpan, 1.0);
        case _HandleTarget.edgeTop:
          top = (top + delta.dy).clamp(0.0, bottom - _minRectSpan);
        case _HandleTarget.edgeBottom:
          bottom = (bottom + delta.dy).clamp(top + _minRectSpan, 1.0);
        case _HandleTarget.edgeLeft:
          left = (left + delta.dx).clamp(0.0, right - _minRectSpan);
        case _HandleTarget.edgeRight:
          right = (right + delta.dx).clamp(left + _minRectSpan, 1.0);
        case _HandleTarget.moveBody:
        case _HandleTarget.none:
          return null;
      }
    } else {
      final normRatio = ratio * (canvas.height / canvas.width);
      switch (_dragTarget) {
        case _HandleTarget.cornerTL:
          final nextLeft = (left + delta.dx).clamp(0.0, right - _minRectSpan);
          var w = (right - nextLeft).clamp(_minRectSpan, right);
          var h = w / normRatio;
          if (h > bottom) {
            h = bottom;
            w = h * normRatio;
          }
          if (w < _minRectSpan || h < _minRectSpan) return null;
          left = right - w;
          top = bottom - h;
        case _HandleTarget.cornerTR:
          final nextRight = (right + delta.dx).clamp(left + _minRectSpan, 1.0);
          var w = (nextRight - left).clamp(_minRectSpan, 1.0 - left);
          var h = w / normRatio;
          if (h > bottom) {
            h = bottom;
            w = h * normRatio;
          }
          if (w < _minRectSpan || h < _minRectSpan) return null;
          right = left + w;
          top = bottom - h;
        case _HandleTarget.cornerBR:
          final nextRight = (right + delta.dx).clamp(left + _minRectSpan, 1.0);
          var w = (nextRight - left).clamp(_minRectSpan, 1.0 - left);
          var h = w / normRatio;
          if (h > 1.0 - top) {
            h = 1.0 - top;
            w = h * normRatio;
          }
          if (w < _minRectSpan || h < _minRectSpan) return null;
          right = left + w;
          bottom = top + h;
        case _HandleTarget.cornerBL:
          final nextLeft = (left + delta.dx).clamp(0.0, right - _minRectSpan);
          var w = (right - nextLeft).clamp(_minRectSpan, right);
          var h = w / normRatio;
          if (h > 1.0 - top) {
            h = 1.0 - top;
            w = h * normRatio;
          }
          if (w < _minRectSpan || h < _minRectSpan) return null;
          left = right - w;
          bottom = top + h;
        case _HandleTarget.edgeTop:
        case _HandleTarget.edgeBottom:
          final cx = (left + right) * 0.5;
          var h = _dragTarget == _HandleTarget.edgeTop
              ? (bottom - (top + delta.dy)).clamp(_minRectSpan, bottom)
              : ((bottom + delta.dy) - top).clamp(_minRectSpan, 1.0 - top);
          var w = h * normRatio;
          final maxW = math.min(cx, 1.0 - cx) * 2.0;
          if (w > maxW) {
            w = maxW;
            h = w / normRatio;
          }
          if (w < _minRectSpan || h < _minRectSpan) return null;
          left = cx - w * 0.5;
          right = cx + w * 0.5;
          if (_dragTarget == _HandleTarget.edgeTop) {
            top = bottom - h;
          } else {
            bottom = top + h;
          }
        case _HandleTarget.edgeLeft:
        case _HandleTarget.edgeRight:
          final cy = (top + bottom) * 0.5;
          var w = _dragTarget == _HandleTarget.edgeLeft
              ? (right - (left + delta.dx)).clamp(_minRectSpan, right)
              : ((right + delta.dx) - left).clamp(_minRectSpan, 1.0 - left);
          var h = w / normRatio;
          final maxH = math.min(cy, 1.0 - cy) * 2.0;
          if (h > maxH) {
            h = maxH;
            w = h * normRatio;
          }
          if (w < _minRectSpan || h < _minRectSpan) return null;
          top = cy - h * 0.5;
          bottom = cy + h * 0.5;
          if (_dragTarget == _HandleTarget.edgeLeft) {
            left = right - w;
          } else {
            right = left + w;
          }
        case _HandleTarget.moveBody:
        case _HandleTarget.none:
          return null;
      }
    }

    return [
      Offset(left, top),
      Offset(right, top),
      Offset(right, bottom),
      Offset(left, bottom),
    ];
  }

  Offset _clampOffset(Offset p) =>
      Offset(p.dx.clamp(0.0, 1.0), p.dy.clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rotSize = _rotatedImageSize;
    final narrow = MediaQuery.sizeOf(context).width < 380;
    final edge = narrow ? 12.0 : 16.0;
    final motionDur = context.motionDuration(
      const Duration(milliseconds: 220),
      reduced: const Duration(milliseconds: 120),
    );

    return PopScope(
      canPop: !_exporting,
      child: Scaffold(
        extendBodyBehindAppBar: false,
        appBar: AppBar(
          clipBehavior: Clip.none,
          titleSpacing: narrow ? 8 : null,
          titleTextStyle: narrow
              ? Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 18)
              : null,
          forceMaterialTransparency: true,
          elevation: 0,
          scrolledUnderElevation: 0,
          flexibleSpace: FloatingHeader(
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            overhang: 16,
            child: const SizedBox.expand(),
          ),
          leading: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Center(
              child: _PhotoGlassPill(
                children: [
                  IconButton(
                    tooltip: '取消优化',
                    onPressed: _exporting ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
          ),
          title: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            _PhotoGlassPill(
              children: [
                IconButton(
                  tooltip: '重置调整',
                  onPressed: (_spec.isIdentity || _exporting)
                      ? null
                      : _resetAll,
                  icon: const Icon(Icons.refresh_rounded),
                ),
                TextButton(
                  style:
                      TextButton.styleFrom(
                        minimumSize: const Size(52, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        foregroundColor: scheme.onSurface,
                        visualDensity: VisualDensity.standard,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ).merge(
                        LiquidGlassScope.of(context)
                            ? ElasticPress.buttonStyle
                            : null,
                      ),
                  onPressed: _exporting ? null : _finish,
                  child: _exporting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: AppProgress(
                            CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : const Text('完成'),
                ),
              ],
            ),
            SizedBox(width: edge),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              // 主画布舞台（通透大空间 + 四周 22px 触控安全留白）
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(edge, 4, edge, 8),
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: SurfaceLevel.block.colorOf(scheme),
                      shape: RoundedSuperellipseBorder(
                        borderRadius: BorderRadius.circular(24),
                        side: BorderSide(
                          color: scheme.outlineVariant.withValues(alpha: 0.36),
                        ),
                      ),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedSwitcher(
                          duration: motionDur,
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          child: _isEnhanceTab
                              ? _buildEnhancePreviewStage(scheme)
                              : _buildEditStage(rotSize, scheme),
                        ),
                        if (!_isEnhanceTab &&
                            _spec.preset != PhotoEnhancePreset.original)
                          Positioned(
                            top: 10,
                            right: 10,
                            child: Material(
                              color: scheme.secondaryContainer.withValues(
                                alpha: 0.92,
                              ),
                              shape: const StadiumBorder(),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () =>
                                    _setPreset(PhotoEnhancePreset.original),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.auto_fix_high_rounded,
                                        size: 13,
                                        color: scheme.onSecondaryContainer,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        '已选${_presetLabel(_spec.preset)}',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: scheme.onSecondaryContainer,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.close_rounded,
                                        size: 13,
                                        color: scheme.onSecondaryContainer,
                                      ),
                                    ],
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
              // 通透浮空式液态玻璃底控台（无死板白底盒，全部控件复用原生液态玻璃透镜与物理弹性动效）
              Padding(
                padding: EdgeInsets.fromLTRB(edge, 4, edge, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AnimatedSize(
                      duration: motionDur,
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.bottomCenter,
                      child: AnimatedSwitcher(
                        duration: motionDur,
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) {
                          if (MediaQuery.disableAnimationsOf(context)) {
                            return FadeTransition(
                              opacity: animation,
                              child: child,
                            );
                          }
                          return FadeTransition(
                            opacity: animation,
                            child: ScaleTransition(
                              scale: Tween<double>(
                                begin: 0.965,
                                end: 1.0,
                              ).animate(animation),
                              child: child,
                            ),
                          );
                        },
                        child: _isEnhanceTab
                            ? _buildEnhanceControls(scheme)
                            : _buildCropControls(scheme),
                      ),
                    ),
                    const SizedBox(height: 10),
                    // 底部浮空双胶囊：左为原生液态玻璃滑块（裁切矫正 | 画质增强），右为弹性玻璃旋转胶囊
                    _buildBottomDockRow(context, narrow: narrow),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 底部主功能液态玻璃浮岛行：左侧物理弹簧透镜分段，右侧等高液态玻璃双旋按钮。
  Widget _buildBottomDockRow(BuildContext context, {required bool narrow}) {
    final dockH = FloatingNavigationBar.compactHeightOf(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final minSegmentW = math.max(148.0, 8 + (textScaler.scale(44) + 4) * 2);
    final rotateButtonWidth = narrow ? 38.0 : 44.0;
    final rotatePadding = narrow ? 2.0 : 4.0;
    final rotateW = 2 * (rotateButtonWidth + rotatePadding);
    final gap = narrow ? 8.0 : 10.0;

    final rotatePill = _PhotoGlassPill(
      height: dockH,
      buttonWidth: rotateButtonWidth,
      horizontalPadding: rotatePadding,
      pillStyle: true,
      children: [
        IconButton(
          tooltip: '向左旋转 90°',
          onPressed: _exporting ? null : () => _rotate(-1),
          icon: const Icon(Icons.rotate_left_rounded, size: 22),
        ),
        IconButton(
          tooltip: '向右旋转 90°',
          onPressed: _exporting ? null : () => _rotate(1),
          icon: const Icon(Icons.rotate_right_rounded, size: 22),
        ),
      ],
    );

    final mainTabs = SizedBox(
      height: dockH,
      child: FloatingNavigationBar(
        key: const ValueKey('photo-editor-main-tabs'),
        compact: true,
        destinations: const [
          NavigationDockDestination(
            glyph: Icons.crop_rotate_rounded,
            label: '裁切矫正',
          ),
          NavigationDockDestination(
            glyph: Icons.auto_fix_high_rounded,
            label: '画质增强',
          ),
        ],
        selectedIndex: _tab.index,
        onSelected: (index) => _selectTab(_EditorTab.values[index]),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final fits = constraints.maxWidth >= minSegmentW + gap + rotateW;
        if (fits) {
          return Row(
            children: [
              Expanded(child: mainTabs),
              SizedBox(width: gap),
              rotatePill,
            ],
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(
            children: [
              SizedBox(width: minSegmentW, child: mainTabs),
              SizedBox(width: gap),
              rotatePill,
            ],
          ),
        );
      },
    );
  }

  String _presetLabel(PhotoEnhancePreset preset) => switch (preset) {
    PhotoEnhancePreset.original => '原图',
    PhotoEnhancePreset.crisp => '清晰增强',
    PhotoEnhancePreset.document => '文档白底',
  };

  /// 上层控制区 1：原生液态玻璃透镜分段（透视 / 自由 / 4:3 / 16:9 / 1:1）+ 悬浮水平倾角玻璃条。
  Widget _buildCropControls(ColorScheme scheme) {
    final textScaler = MediaQuery.textScalerOf(context);
    final segHeight = math.max(48.0, textScaler.scale(14) * 1.4 + 16);
    final detailHeight = math.max(40.0, textScaler.scale(12) * 2.5 + 4);
    final motionDur = context.motionDuration(
      const Duration(milliseconds: 200),
      reduced: const Duration(milliseconds: 100),
    );

    return Column(
      key: const ValueKey('crop-controls'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 原生液态玻璃滑动分段条：支持轻点与按住拖滑，带果冻拉伸与物理弹簧回弹。
        LayoutBuilder(
          builder: (context, constraints) {
            final minTotalW = math.max(
              240.0,
              8 + (textScaler.scale(32) + 4) * _geometryOptions.length,
            );
            final barW = math.max(constraints.maxWidth, minTotalW);
            final bar = SizedBox(
              width: barW,
              height: segHeight,
              child: FloatingNavigationBar(
                key: const ValueKey('photo-editor-geometry-bar'),
                labelsOnly: true,
                destinations: [
                  for (final opt in _geometryOptions)
                    NavigationDockDestination(
                      glyph: Icons.circle,
                      label: opt.label,
                    ),
                ],
                selectedIndex: _selectedGeometryIndex,
                onSelected: (index) {
                  final opt = _geometryOptions[index];
                  _selectGeometryOption(mode: opt.mode, aspectRatio: opt.ratio);
                },
              ),
            );
            if (barW <= constraints.maxWidth + 0.5) return bar;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              child: bar,
            );
          },
        ),
        const SizedBox(height: 8),
        // 预留两行大字提示的高度，让透视和矩形之间切换时画布保持稳定。
        SizedBox(
          height: detailHeight,
          child: AnimatedSwitcher(
            duration: motionDur,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) =>
                MediaQuery.disableAnimationsOf(context)
                ? FadeTransition(opacity: animation, child: child)
                : FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(
                      scale: Tween<double>(
                        begin: 0.96,
                        end: 1.0,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
            child: _spec.mode == PhotoCropMode.rectangle
                ? _GlassStraightenBar(
                    key: const ValueKey('straighten-bar'),
                    degrees: _spec.straightenDegrees,
                    onChanged: _setStraighten,
                  )
                : Center(
                    key: const ValueKey('perspective-hint'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.touch_app_outlined,
                            size: 14,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              '拖动四角或边线对齐纸页，切至“画质增强”预览成片',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.25,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  /// 上层控制区 2：原生液态玻璃滤镜切换栏（原图 / 清晰增强 / 文档白底），切换带物理透镜飞滑。
  Widget _buildEnhanceControls(ColorScheme scheme) {
    final dockH = FloatingNavigationBar.compactHeightOf(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final minTotalW = math.max(240.0, 8 + (textScaler.scale(44) + 4) * 3);

    return LayoutBuilder(
      key: const ValueKey('enhance-controls'),
      builder: (context, constraints) {
        final barW = math.max(constraints.maxWidth, minTotalW);
        final bar = SizedBox(
          width: barW,
          height: dockH,
          child: FloatingNavigationBar(
            key: const ValueKey('photo-editor-enhance-bar'),
            compact: true,
            destinations: const [
              NavigationDockDestination(
                glyph: Icons.photo_outlined,
                label: '原图',
              ),
              NavigationDockDestination(
                glyph: Icons.tune_rounded,
                label: '清晰增强',
              ),
              NavigationDockDestination(
                glyph: Icons.description_outlined,
                label: '文档白底',
              ),
            ],
            selectedIndex: _spec.preset.index,
            onSelected: (index) => _setPreset(PhotoEnhancePreset.values[index]),
          ),
        );
        if (barW <= constraints.maxWidth + 0.5) return bar;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: bar,
        );
      },
    );
  }

  /// 画质增强实时预览舞台：展示矫正+滤镜真实成片，支持一键对比原图。
  Widget _buildEnhancePreviewStage(ColorScheme scheme) {
    final bytes = _comparingOriginal
        ? widget.imageBytes
        : (_previewBytes ?? widget.imageBytes);
    final canCompare = !_spec.isIdentity;
    final showCompare = canCompare && !_renderingPreview;
    final motionDur = context.motionDuration(
      const Duration(milliseconds: 200),
      reduced: const Duration(milliseconds: 110),
    );
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return Padding(
      key: const ValueKey('photo-crop-preview-stage'),
      padding: const EdgeInsets.all(14),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Center(
            child: AdaptiveImageFrame(
              borderRadius: 14,
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) =>
                    const AdaptiveImageErrorCard(borderRadius: 14),
              ),
            ),
          ),
          Positioned(
            right: 8,
            bottom: 8,
            child: AnimatedSwitcher(
              duration: motionDur,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => reducedMotion
                  ? FadeTransition(opacity: animation, child: child)
                  : FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(
                        scale: Tween<double>(
                          begin: 0.88,
                          end: 1.0,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
              child: showCompare
                  ? _CompareToggleBadge(
                      key: const ValueKey('compare-badge'),
                      showingOriginal: _comparingOriginal,
                      onTap: () => setState(
                        () => _comparingOriginal = !_comparingOriginal,
                      ),
                    )
                  : const SizedBox.shrink(key: ValueKey('compare-empty')),
            ),
          ),
          if (_renderingPreview)
            DecoratedBox(
              decoration: ShapeDecoration(
                color: scheme.surface.withValues(alpha: 0.84),
                shape: const StadiumBorder(),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: AppProgress(
                        CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '正在生成矫正预览…',
                      style: TextStyle(fontSize: 12, color: scheme.onSurface),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 裁切与透视调整舞台：手势容器铺满整个舞台含四周 22px 留白，四角与四边 100% 精准命中。
  Widget _buildEditStage(Size rotSize, ColorScheme scheme) {
    return LayoutBuilder(
      key: const ValueKey('photo-crop-edit-stage'),
      builder: (context, constraints) {
        final stageW = constraints.maxWidth;
        final stageH = constraints.maxHeight;
        final innerW = math.max(1.0, stageW - _stageInset * 2);
        final innerH = math.max(1.0, stageH - _stageInset * 2);
        final fitted = applyBoxFit(
          BoxFit.contain,
          rotSize,
          Size(innerW, innerH),
        ).destination;
        _lastFittedCanvas = fitted;
        final imageOrigin = Offset(
          (stageW - fitted.width) * 0.5,
          (stageH - fitted.height) * 0.5,
        );
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final angleRad = _spec.straightenDegrees * math.pi / 180.0;
        final srcSize = _sourceSize ?? rotSize;
        final cacheBounds = computeImageCacheBounds(
          imageSize: srcSize,
          renderedWidth: _spec.normalizedTurns.isOdd
              ? fitted.height
              : fitted.width,
          renderedHeight: _spec.normalizedTurns.isOdd
              ? fitted.width
              : fitted.height,
          dpr: dpr,
        );

        final imageLayer = RepaintBoundary(
          child: AdaptiveImageFrame(
            borderRadius: 10,
            child: Transform.rotate(
              angle: angleRad,
              child: RotatedBox(
                quarterTurns: _spec.normalizedTurns,
                child: Image.memory(
                  widget.imageBytes,
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.medium,
                  gaplessPlayback: true,
                  cacheWidth: cacheBounds.cacheWidth,
                  cacheHeight: cacheBounds.cacheHeight,
                  errorBuilder: (_, _, _) =>
                      const AdaptiveImageErrorCard(borderRadius: 10),
                ),
              ),
            ),
          ),
        );

        final stageContent = GestureDetector(
          key: const ValueKey('photo-crop-canvas'),
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onPanStart: (d) => _onPanStart(d, imageOrigin, fitted),
          onPanUpdate: (d) => _onPanUpdate(d, imageOrigin, fitted),
          onPanEnd: _onPanEnd,
          onPanCancel: _onPanCancel,
          child: SizedBox(
            width: stageW,
            height: stageH,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: imageOrigin.dx,
                  top: imageOrigin.dy,
                  width: fitted.width,
                  height: fitted.height,
                  child: imageLayer,
                ),
                // 拖拽 60-120fps 期间通过 repaint Listenable 直接驱动 GPU 重绘，零 Widget 重建！
                Positioned(
                  left: imageOrigin.dx,
                  top: imageOrigin.dy,
                  width: fitted.width,
                  height: fitted.height,
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _PhotoCropOverlayPainter(
                          repaint: _overlayTick,
                          quadProvider: () => _spec.quad,
                          activeTargetProvider: () => _dragTarget,
                          accent: scheme.primary,
                          perspective: _spec.mode == PhotoCropMode.perspective,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: ValueListenableBuilder<int>(
                      valueListenable: _overlayTick,
                      builder: (context, _, _) {
                        final activeCorner = _activeCornerIndex;
                        if (activeCorner == null || _decodedImage == null) {
                          return const SizedBox.shrink();
                        }
                        final cornerNorm = _spec.quad[activeCorner];
                        final showLeft = cornerNorm.dx >= 0.5;
                        return Align(
                          alignment: showLeft
                              ? Alignment.topLeft
                              : Alignment.topRight,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: _CornerLoupe(
                              image: _decodedImage!,
                              quarterTurns: _spec.normalizedTurns,
                              straightenRadians: angleRad,
                              focusNorm: cornerNorm,
                              accent: scheme.primary,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

        return ValueListenableBuilder<MouseCursor>(
          valueListenable: _cursorNotifier,
          child: stageContent,
          builder: (context, cursor, child) => MouseRegion(
            cursor: cursor,
            onHover: (e) => _onHover(e.localPosition, imageOrigin, fitted),
            onExit: (_) {
              if (_hoverTarget != _HandleTarget.none) {
                _hoverTarget = _HandleTarget.none;
                _syncCursor();
              }
            },
            child: child,
          ),
        );
      },
    );
  }
}

/// 选区外部暗色蒙版、3×3 透视九宫格辅助线与精致四角/四边拖动手柄绘制器。
class _PhotoCropOverlayPainter extends CustomPainter {
  _PhotoCropOverlayPainter({
    super.repaint,
    required this.quadProvider,
    required this.activeTargetProvider,
    required this.accent,
    required this.perspective,
  });

  final List<Offset> Function() quadProvider;
  final _HandleTarget Function() activeTargetProvider;
  final Color accent;
  final bool perspective;

  @override
  void paint(Canvas canvas, Size size) {
    final quad = quadProvider();
    final activeTarget = activeTargetProvider();
    if (quad.length != 4 || size.isEmpty) return;
    final pts = [
      for (final p in quad) Offset(p.dx * size.width, p.dy * size.height),
    ];

    // 1. 选区外暗色蒙版（evenOdd 镂空选区内部）。
    final quadPath = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();
    final maskPath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)),
      )
      ..addPath(quadPath, Offset.zero);
    canvas.drawPath(
      maskPath,
      Paint()..color = Colors.black.withValues(alpha: 0.44),
    );

    // 2. 选区内 3×3 柔和三分线。
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.42)
      ..strokeWidth = 0.85;
    for (final t in const [1 / 3, 2 / 3]) {
      final top = Offset.lerp(pts[0], pts[1], t)!;
      final bottom = Offset.lerp(pts[3], pts[2], t)!;
      canvas.drawLine(top, bottom, gridPaint);
      final left = Offset.lerp(pts[0], pts[3], t)!;
      final right = Offset.lerp(pts[1], pts[2], t)!;
      canvas.drawLine(left, right, gridPaint);
    }

    // 3. 双层高对比选区边框（深色投影底 + 白色主线 + 细主题色线）。
    canvas.drawPath(
      quadPath,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.30)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      quadPath,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.94)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round,
    );
    if (perspective) {
      canvas.drawPath(
        quadPath,
        Paint()
          ..color = accent.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 4. 四条边中点抓手（矩形/透视均直观可拖）。
    const edgeTargets = [
      _HandleTarget.edgeTop,
      _HandleTarget.edgeRight,
      _HandleTarget.edgeBottom,
      _HandleTarget.edgeLeft,
    ];
    for (var i = 0; i < 4; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % 4];
      if ((b - a).distance < 44.0) continue;
      final mid = Offset.lerp(a, b, 0.5)!;
      final angle = math.atan2(b.dy - a.dy, b.dx - a.dx);
      final active = activeTarget == edgeTargets[i];
      canvas.save();
      canvas.translate(mid.dx, mid.dy);
      canvas.rotate(angle);
      final pill = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset.zero,
          width: active ? 26 : 22,
          height: active ? 6.5 : 5.0,
        ),
        const Radius.circular(99),
      );
      canvas.drawRRect(
        pill,
        Paint()..color = Colors.black.withValues(alpha: 0.35),
      );
      canvas.drawRRect(
        pill.deflate(0.75),
        Paint()..color = active ? accent : Colors.white,
      );
      canvas.restore();
    }

    // 5. 四角点手柄：透视模式使用发光定位圆环，矩形模式使用专业 L 形拐角支架。
    const cornerTargets = [
      _HandleTarget.cornerTL,
      _HandleTarget.cornerTR,
      _HandleTarget.cornerBR,
      _HandleTarget.cornerBL,
    ];
    if (perspective) {
      for (var i = 0; i < 4; i++) {
        final p = pts[i];
        final active = activeTarget == cornerTargets[i];
        final radius = active ? 11.0 : 9.2;
        canvas.drawCircle(
          p,
          radius + 2.2,
          Paint()..color = Colors.black.withValues(alpha: 0.32),
        );
        canvas.drawCircle(p, radius, Paint()..color = Colors.white);
        canvas.drawCircle(
          p,
          radius - 1.4,
          Paint()
            ..color = accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = active ? 3.2 : 2.5,
        );
        if (active) {
          canvas.drawCircle(p, 3.2, Paint()..color = accent);
        }
      }
    } else {
      for (var i = 0; i < 4; i++) {
        final p = pts[i];
        final prev = pts[(i + 3) % 4];
        final next = pts[(i + 1) % 4];
        final v1 = prev - p;
        final v2 = next - p;
        final arm = math
            .min(18.0, math.min(v1.distance, v2.distance) * 0.35)
            .clamp(8.0, 18.0);
        final u1 = v1.distance > 1e-4 ? v1 / v1.distance : Offset.zero;
        final u2 = v2.distance > 1e-4 ? v2 / v2.distance : Offset.zero;
        final active = activeTarget == cornerTargets[i];
        final path = Path()
          ..moveTo(p.dx + u1.dx * arm, p.dy + u1.dy * arm)
          ..lineTo(p.dx, p.dy)
          ..lineTo(p.dx + u2.dx * arm, p.dy + u2.dy * arm);
        canvas.drawPath(
          path,
          Paint()
            ..color = Colors.black.withValues(alpha: 0.36)
            ..style = PaintingStyle.stroke
            ..strokeWidth = active ? 6.4 : 5.4
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        canvas.drawPath(
          path,
          Paint()
            ..color = active ? accent : Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = active ? 4.2 : 3.4
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PhotoCropOverlayPainter oldDelegate) =>
      oldDelegate.accent != accent || oldDelegate.perspective != perspective;
}

/// 拖动角点时自动浮现的 2.2× 局部放大镜（带精细十字准星，协助像素级对齐纸张边角）。
class _CornerLoupe extends StatelessWidget {
  const _CornerLoupe({
    required this.image,
    required this.quarterTurns,
    required this.straightenRadians,
    required this.focusNorm,
    required this.accent,
  });

  final ui.Image image;
  final int quarterTurns;
  final double straightenRadians;
  final Offset focusNorm;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 92,
      height: 92,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipOval(
        child: CustomPaint(
          painter: _CornerLoupePainter(
            image: image,
            quarterTurns: quarterTurns,
            straightenRadians: straightenRadians,
            focusNorm: focusNorm,
            accent: accent,
          ),
        ),
      ),
    );
  }
}

class _CornerLoupePainter extends CustomPainter {
  const _CornerLoupePainter({
    required this.image,
    required this.quarterTurns,
    required this.straightenRadians,
    required this.focusNorm,
    required this.accent,
  });

  final ui.Image image;
  final int quarterTurns;
  final double straightenRadians;
  final Offset focusNorm;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black87);
    final srcW = image.width.toDouble();
    final srcH = image.height.toDouble();
    final turns = ((quarterTurns % 4) + 4) % 4;
    final rotW = turns.isOdd ? srcH : srcW;
    final rotH = turns.isOdd ? srcW : srcH;

    final fx = focusNorm.dx * rotW;
    final fy = focusNorm.dy * rotH;
    final sampleSpan = math.max(24.0, math.min(rotW, rotH) * 0.16);
    final scale = size.width / sampleSpan;

    canvas.save();
    canvas.translate(size.width * 0.5, size.height * 0.5);
    canvas.scale(scale);
    canvas.translate(-fx, -fy);
    canvas.translate(rotW * 0.5, rotH * 0.5);
    canvas.rotate(straightenRadians);
    canvas.rotate(turns * math.pi * 0.5);
    canvas.translate(-srcW * 0.5, -srcH * 0.5);
    canvas.drawImage(
      image,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();

    final center = Offset(size.width * 0.5, size.height * 0.5);
    final crossShadow = Paint()
      ..color = Colors.black.withValues(alpha: 0.45)
      ..strokeWidth = 2.4;
    final crossPaint = Paint()
      ..color = accent
      ..strokeWidth = 1.4;
    for (final p in [crossShadow, crossPaint]) {
      canvas.drawLine(
        Offset(center.dx - 11, center.dy),
        Offset(center.dx + 11, center.dy),
        p,
      );
      canvas.drawLine(
        Offset(center.dx, center.dy - 11),
        Offset(center.dx, center.dy + 11),
        p,
      );
    }
    canvas.drawCircle(center, 2.2, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _CornerLoupePainter oldDelegate) =>
      oldDelegate.focusNorm != focusNorm ||
      oldDelegate.quarterTurns != quarterTurns ||
      oldDelegate.straightenRadians != straightenRadians ||
      oldDelegate.image != image;
}

/// 液态玻璃水平倾角微调胶囊条：轻点右侧角度值即可弹性归零。
class _GlassStraightenBar extends StatelessWidget {
  const _GlassStraightenBar({
    super.key,
    required this.degrees,
    required this.onChanged,
  });

  final double degrees;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = LiquidGlassScope.of(context);
    final active = degrees.abs() > 0.05;
    final content = Material(
      color: glass
          ? Colors.transparent
          : SurfaceLevel.floatingOf(scheme).colorOf(scheme),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 2, 6, 2),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 36),
          child: Row(
            children: [
              Icon(
                Icons.straighten_rounded,
                size: 16,
                color: active ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: scheme.primary,
                    inactiveTrackColor: scheme.outlineVariant.withValues(
                      alpha: 0.45,
                    ),
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 7,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 14,
                    ),
                  ),
                  child: AppSlider(
                    value: degrees,
                    min: -15,
                    max: 15,
                    compact: true,
                    onChanged: onChanged,
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(52, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  foregroundColor: active
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: active ? () => onChanged(0) : null,
                child: Text(
                  '${degrees >= 0 ? '+' : ''}${degrees.toStringAsFixed(1)}°',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        shadows: dockShadows(scheme),
      ),
      child: glass
          ? LiquidGlass(
              style: LiquidGlassScope.controlStyleOf(context),
              child: content,
            )
          : content,
    );
  }
}

class _CompareToggleBadge extends StatelessWidget {
  const _CompareToggleBadge({
    super.key,
    required this.showingOriginal,
    required this.onTap,
  });

  final bool showingOriginal;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = LiquidGlassScope.of(context);
    final material = Material(
      color: glass
          ? Colors.transparent
          : SurfaceLevel.floatingOf(scheme).colorOf(scheme),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          foregroundColor: scheme.onSurface,
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ).merge(glass ? ElasticPress.buttonStyle : null),
        onPressed: onTap,
        icon: Icon(
          showingOriginal ? Icons.auto_fix_high_rounded : Icons.compare_rounded,
          size: 15,
        ),
        label: Text(
          showingOriginal ? '看优化后' : '对比原图',
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
      ),
    );
    final framed = DecoratedBox(
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        shadows: dockShadows(scheme),
      ),
      child: glass
          ? LiquidGlass(
              style: LiquidGlassScope.dockStyleOf(context),
              child: material,
            )
          : material,
    );
    return glass ? ElasticButton(child: framed) : framed;
  }
}

class _PhotoGlassPill extends StatelessWidget {
  const _PhotoGlassPill({
    required this.children,
    this.height = 44,
    this.buttonWidth = 44,
    this.horizontalPadding = 0,
    this.pillStyle = false,
  });

  final List<Widget> children;
  final double height;
  final double buttonWidth;
  final double horizontalPadding;
  final bool pillStyle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = LiquidGlassScope.of(context);
    final row = Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
    final inner = IconButtonTheme(
      data: IconButtonThemeData(
        style: IconButton.styleFrom(
          fixedSize: Size(buttonWidth, height),
          minimumSize: Size(buttonWidth, height),
          padding: EdgeInsets.zero,
          iconSize: 22,
          foregroundColor: scheme.onSurface,
          backgroundColor: Colors.transparent,
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ).merge(glass ? ElasticPress.buttonStyle : null),
      ),
      child: glass
          ? GlassHoverGroup(grouped: children.length > 1, child: row)
          : row,
    );
    final material = Material(
      color: glass
          ? Colors.transparent
          : SurfaceLevel.floatingOf(scheme).colorOf(scheme),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: inner,
    );
    final framed = DecoratedBox(
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        shadows: dockShadows(scheme),
      ),
      child: glass
          ? LiquidGlass(
              style: pillStyle
                  ? LiquidGlassScope.dockStyleOf(context)
                  : LiquidGlassScope.controlStyleOf(context),
              child: material,
            )
          : material,
    );
    return glass ? ElasticButton(child: framed) : framed;
  }
}
