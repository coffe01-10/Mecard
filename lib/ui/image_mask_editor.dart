import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../content/image_mask.dart';
import 'adaptive_image.dart';
import 'glass/button_hover.dart';
import 'glass/compat.dart' show GlassContext, SurfaceLevel;
import 'glass/floating_header.dart';
import 'glass/liquid_glass.dart';
import 'glass/navigation_dock.dart' show ElasticButton, ElasticPress;
import 'image_mask_view.dart';
import 'photo_crop_editor.dart';

class ImageMaskEditResult {
  const ImageMaskEditResult({required this.rects, this.editedImageBytes});

  final List<ImageMaskRect> rects;
  final Uint8List? editedImageBytes;
}

/// 打开可视化图片遮挡编辑器；用户点击“完成”返回编辑后的遮罩列表（允许为空，表示还原为普通图片），取消则返回 null。
Future<List<ImageMaskRect>?> showImageMaskEditor(
  BuildContext context, {
  required Uint8List imageBytes,
  List<ImageMaskRect> initialRects = const [],
}) => _pushImageMaskEditor<List<ImageMaskRect>>(
  context,
  ImageMaskEditorPage(imageBytes: imageBytes, initialRects: initialRects),
);

Future<ImageMaskEditResult?> showImageMaskEditorWithImage(
  BuildContext context, {
  required Uint8List imageBytes,
  List<ImageMaskRect> initialRects = const [],
  PhotoCropHabit? initialCropHabit,
  ValueChanged<PhotoCropHabit>? onCropHabitChanged,
}) => _pushImageMaskEditor<ImageMaskEditResult>(
  context,
  ImageMaskEditorPage(
    imageBytes: imageBytes,
    initialRects: initialRects,
    allowCropEnhance: true,
    initialCropHabit: initialCropHabit,
    onCropHabitChanged: onCropHabitChanged,
  ),
);

class _MaskEditorRoute<T> extends PageRoute<T> {
  _MaskEditorRoute({
    required this.page,
    required this.transition,
    required this.reverseTransition,
    required this.reduceMotion,
  }) : super(settings: const RouteSettings(name: '图片遮挡编辑'));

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

Future<T?> _pushImageMaskEditor<T>(
  BuildContext context,
  ImageMaskEditorPage page,
) => Navigator.of(context).push<T>(
  _MaskEditorRoute<T>(
    page: page,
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

enum _DragMode { none, draw, move, resizeTL, resizeTR, resizeBL, resizeBR }

/// 可视化图片遮挡编辑器：
/// 支持拖拽拉框、拖动移动、拖拽四角缩放、切换分组（1/2/3…）、删除选中框、清空全部、撤销一步与完成写回。
class ImageMaskEditorPage extends StatefulWidget {
  const ImageMaskEditorPage({
    super.key,
    required this.imageBytes,
    this.initialRects = const [],
    this.allowCropEnhance = false,
    this.initialCropHabit,
    this.onCropHabitChanged,
  });

  final Uint8List imageBytes;
  final List<ImageMaskRect> initialRects;
  final bool allowCropEnhance;
  final PhotoCropHabit? initialCropHabit;
  final ValueChanged<PhotoCropHabit>? onCropHabitChanged;

  @override
  State<ImageMaskEditorPage> createState() => _ImageMaskEditorPageState();
}

class _ImageMaskEditorPageState extends State<ImageMaskEditorPage> {
  static const _minRectSize = 0.025;
  static const _handleHitRadius = 22.0;
  static const _maxHistory = 50;

  late List<ImageMaskRect> _rects = List<ImageMaskRect>.from(
    widget.initialRects,
  );
  final _history = <({List<ImageMaskRect> rects, Uint8List imageBytes})>[];
  int? _selectedIndex;
  String _activeGroup = '1';
  late int _maxGroup = _initialMaxGroup(widget.initialRects);

  late Uint8List _currentImageBytes = widget.imageBytes;
  Size? _resolvedSize;
  ImageStream? _imageStream;
  ImageStreamListener? _streamListener;

  _DragMode _dragMode = _DragMode.none;
  Offset? _dragStartNorm;
  ImageMaskRect? _dragOriginRect;
  ImageMaskRect? _draftRect;
  bool _pushedDragSnapshot = false;
  // 拖拽拉框/移动/缩放期间仅刷新遮罩叠加层，避免整页与顶部/底部玻璃重建。
  final _overlayTick = ValueNotifier<int>(0);

  static int _initialMaxGroup(List<ImageMaskRect> rects) {
    var maxGroup = 4;
    for (final rect in rects) {
      final n = int.tryParse(rect.group) ?? 1;
      if (n > maxGroup) maxGroup = n;
    }
    return maxGroup;
  }

  @override
  void initState() {
    super.initState();
    _resolveImageSize();
  }

  void _resolveImageSize() {
    _clearStream();
    _resolvedSize = probeImageSize(_currentImageBytes);
    if (_resolvedSize == null) {
      final stream = MemoryImage(_currentImageBytes)
          .resolve(ImageConfiguration.empty);
      final listener = ImageStreamListener((info, synchronous) {
        final size = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        info.dispose();
        if (mounted && size.width > 0 && size.height > 0) {
          if (synchronous) {
            _resolvedSize = size;
          } else {
            setState(() => _resolvedSize = size);
          }
        }
        _clearStream();
      }, onError: (_, _) => _clearStream());
      _imageStream = stream;
      _streamListener = listener;
      stream.addListener(listener);
    }
  }

  @override
  void dispose() {
    _clearStream();
    _overlayTick.dispose();
    super.dispose();
  }

  void _clearStream() {
    if (_imageStream != null && _streamListener != null) {
      _imageStream!.removeListener(_streamListener!);
    }
    _imageStream = null;
    _streamListener = null;
  }

  void _pushHistory() {
    _history.add((rects: [..._rects], imageBytes: _currentImageBytes));
    if (_history.length > _maxHistory) {
      _history.removeAt(0);
    }
  }

  void _undo() {
    if (_history.isEmpty) return;
    setState(() {
      final snapshot = _history.removeLast();
      _rects = snapshot.rects;
      if (!identical(_currentImageBytes, snapshot.imageBytes)) {
        _currentImageBytes = snapshot.imageBytes;
        _resolveImageSize();
      }
      if (_selectedIndex != null && _selectedIndex! >= _rects.length) {
        _selectedIndex = _rects.isEmpty ? null : _rects.length - 1;
      }
      _resetDragState();
    });
  }

  late PhotoCropHabit? _cropHabit = widget.initialCropHabit;

  Future<void> _cropEnhance() async {
    final result = await showPhotoCropEditorResult(
      context,
      imageBytes: _currentImageBytes,
      title: '裁切与矫正',
      initialHabit: _cropHabit,
      onHabitChanged: (habit) {
        _cropHabit = habit;
        widget.onCropHabitChanged?.call(habit);
      },
    );
    if (!mounted ||
        result == null ||
        identical(result.bytes, _currentImageBytes)) {
      return;
    }
    setState(() {
      _pushHistory();
      _currentImageBytes = result.bytes;
      _resolveImageSize();
      if (result.geometryChanged && _rects.isNotEmpty) {
        _rects.clear();
        _selectedIndex = null;
      }
      _resetDragState();
    });
  }

  void _finish() {
    final rects = List<ImageMaskRect>.of(_rects);
    if (widget.allowCropEnhance) {
      Navigator.pop(
        context,
        ImageMaskEditResult(
          rects: rects,
          editedImageBytes: identical(_currentImageBytes, widget.imageBytes)
              ? null
              : _currentImageBytes,
        ),
      );
    } else {
      Navigator.pop(context, rects);
    }
  }

  void _selectGroup(String group) {
    setState(() {
      _activeGroup = group;
      final selected = _selectedIndex;
      if (selected != null &&
          selected >= 0 &&
          selected < _rects.length &&
          _rects[selected].group != group) {
        _pushHistory();
        _rects[selected] = _rects[selected].copyWith(group: group);
      }
    });
  }

  void _deleteSelected() {
    final selected = _selectedIndex;
    if (selected == null || selected < 0 || selected >= _rects.length) return;
    setState(() {
      _pushHistory();
      _rects.removeAt(selected);
      _selectedIndex = null;
    });
  }

  void _clearAll() {
    if (_rects.isEmpty) return;
    setState(() {
      _pushHistory();
      _rects.clear();
      _selectedIndex = null;
    });
  }

  _DragMode? _hitCorner(Offset local, Size canvasSize, ImageMaskRect rect) {
    final px = rect.toRect(canvasSize);
    final corners = [
      (_DragMode.resizeTL, px.topLeft),
      (_DragMode.resizeTR, px.topRight),
      (_DragMode.resizeBL, px.bottomLeft),
      (_DragMode.resizeBR, px.bottomRight),
    ];
    _DragMode? best;
    var bestDistance = _handleHitRadius;
    for (final (mode, corner) in corners) {
      final d = (local - corner).distance;
      if (d <= bestDistance) {
        bestDistance = d;
        best = mode;
      }
    }
    return best;
  }

  int? _hitRectIndex(Offset local, Size canvasSize) {
    for (var i = _rects.length - 1; i >= 0; i--) {
      if (_rects[i].toRect(canvasSize).contains(local)) return i;
    }
    return null;
  }

  Offset _toNormalized(Offset local, Size canvasSize) => Offset(
    (local.dx / canvasSize.width).clamp(0.0, 1.0),
    (local.dy / canvasSize.height).clamp(0.0, 1.0),
  );

  void _onTapUp(TapUpDetails details, Size canvasSize) {
    final hit = _hitRectIndex(details.localPosition, canvasSize);
    setState(() {
      _selectedIndex = hit;
      if (hit != null) {
        _activeGroup = _rects[hit].group;
      }
    });
  }

  void _onPanStart(DragStartDetails details, Size canvasSize) {
    final local = details.localPosition;
    final norm = _toNormalized(local, canvasSize);
    _pushedDragSnapshot = false;

    final selected = _selectedIndex;
    if (selected != null && selected >= 0 && selected < _rects.length) {
      final corner = _hitCorner(local, canvasSize, _rects[selected]);
      if (corner != null) {
        setState(() {
          _dragMode = corner;
          _dragStartNorm = norm;
          _dragOriginRect = _rects[selected];
        });
        return;
      }
    }

    final hit = _hitRectIndex(local, canvasSize);
    if (hit != null) {
      setState(() {
        _selectedIndex = hit;
        _activeGroup = _rects[hit].group;
        _dragMode = _DragMode.move;
        _dragStartNorm = norm;
        _dragOriginRect = _rects[hit];
      });
      return;
    }

    setState(() {
      _selectedIndex = null;
      _dragMode = _DragMode.draw;
      _dragStartNorm = norm;
      _dragOriginRect = null;
      _draftRect = ImageMaskRect(
        group: _activeGroup,
        x: norm.dx,
        y: norm.dy,
        width: 0.001,
        height: 0.001,
      );
    });
  }

  void _onPanUpdate(DragUpdateDetails details, Size canvasSize) {
    if (_dragMode == _DragMode.none || _dragStartNorm == null) return;
    final current = _toNormalized(details.localPosition, canvasSize);
    final start = _dragStartNorm!;

    if (_dragMode == _DragMode.draw) {
      final left = math.min(start.dx, current.dx);
      final top = math.min(start.dy, current.dy);
      final right = math.max(start.dx, current.dx);
      final bottom = math.max(start.dy, current.dy);
      _draftRect = ImageMaskRect(
        group: _activeGroup,
        x: left,
        y: top,
        width: math.max(0.001, right - left),
        height: math.max(0.001, bottom - top),
      );
      _overlayTick.value++;
      return;
    }

    final selected = _selectedIndex;
    final origin = _dragOriginRect;
    if (selected == null ||
        selected < 0 ||
        selected >= _rects.length ||
        origin == null) {
      return;
    }
    var undoEnabledChanged = false;
    if (!_pushedDragSnapshot) {
      undoEnabledChanged = _history.isEmpty;
      _pushHistory();
      _pushedDragSnapshot = true;
    }

    if (_dragMode == _DragMode.move) {
      final dx = current.dx - start.dx;
      final dy = current.dy - start.dy;
      final nextX = (origin.x + dx)
          .clamp(0.0, math.max(0.0, 1.0 - origin.width))
          .toDouble();
      final nextY = (origin.y + dy)
          .clamp(0.0, math.max(0.0, 1.0 - origin.height))
          .toDouble();
      _rects[selected] = origin.copyWith(x: nextX, y: nextY);
      if (undoEnabledChanged) {
        setState(() {});
      } else {
        _overlayTick.value++;
      }
      return;
    }

    // 拖拽四角缩放（对靠近边缘且小于最小尺寸的导入遮罩做安全上下界保护）
    var left = origin.x;
    var top = origin.y;
    var right = origin.x + origin.width;
    var bottom = origin.y + origin.height;
    final maxLeft = math.max(0.0, right - _minRectSize);
    final maxTop = math.max(0.0, bottom - _minRectSize);
    final minRight = math.min(1.0, left + _minRectSize);
    final minBottom = math.min(1.0, top + _minRectSize);
    switch (_dragMode) {
      case _DragMode.resizeTL:
        left = current.dx.clamp(0.0, maxLeft).toDouble();
        top = current.dy.clamp(0.0, maxTop).toDouble();
      case _DragMode.resizeTR:
        right = current.dx.clamp(minRight, 1.0).toDouble();
        top = current.dy.clamp(0.0, maxTop).toDouble();
      case _DragMode.resizeBL:
        left = current.dx.clamp(0.0, maxLeft).toDouble();
        bottom = current.dy.clamp(minBottom, 1.0).toDouble();
      case _DragMode.resizeBR:
        right = current.dx.clamp(minRight, 1.0).toDouble();
        bottom = current.dy.clamp(minBottom, 1.0).toDouble();
      case _DragMode.none || _DragMode.draw || _DragMode.move:
        break;
    }
    _rects[selected] = ImageMaskRect(
      group: origin.group,
      x: left,
      y: top,
      width: right - left,
      height: bottom - top,
    );
    if (undoEnabledChanged) {
      setState(() {});
    } else {
      _overlayTick.value++;
    }
  }

  void _resetDragState() {
    _draftRect = null;
    _dragMode = _DragMode.none;
    _dragStartNorm = null;
    _dragOriginRect = null;
    _pushedDragSnapshot = false;
  }

  void _onPanEnd(DragEndDetails _) {
    if (_dragMode == _DragMode.draw && _draftRect != null) {
      final draft = _draftRect!;
      if (draft.width >= _minRectSize && draft.height >= _minRectSize) {
        setState(() {
          _pushHistory();
          _rects.add(
            ImageMaskRect.clamped(
              group: draft.group,
              x: draft.x,
              y: draft.y,
              width: draft.width,
              height: draft.height,
              minSize: _minRectSize,
            ),
          );
          _selectedIndex = _rects.length - 1;
          _resetDragState();
        });
        return;
      }
    }
    setState(_resetDragState);
  }

  void _onPanCancel() {
    if (_dragMode == _DragMode.none && _draftRect == null) return;
    setState(_resetDragState);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final narrow = MediaQuery.sizeOf(context).width < 380;
    final compactTools = narrow && widget.allowCropEnhance;
    final edge = narrow ? 12.0 : 16.0;
    final textScaler = MediaQuery.textScalerOf(context);
    final imageSize = _resolvedSize ?? const Size(16, 10);
    final selected = _selectedIndex;
    final hasSelection =
        selected != null && selected >= 0 && selected < _rects.length;
    final previous = _history.lastOrNull;
    final clearedByCrop =
        previous != null &&
        previous.rects.isNotEmpty &&
        _rects.isEmpty &&
        !identical(previous.imageBytes, _currentImageBytes);
    const title = Text('图片遮挡', maxLines: 1, overflow: TextOverflow.ellipsis);
    final subtitle = Text(
      clearedByCrop
          ? '图片已更新，原遮罩已清空，可撤销恢复。'
          : _rects.isEmpty
          ? '拖动画布添加遮罩（清空完成将还原为原图）'
          : '已添加 ${_rects.length} 个遮罩 · 当前第 $_activeGroup 组',
      maxLines: narrow ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12,
        height: 1.25,
        fontWeight: FontWeight.normal,
        color: scheme.onSurfaceVariant,
      ),
    );

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        clipBehavior: Clip.none,
        titleSpacing: compactTools ? 6 : (narrow ? 8 : null),
        titleTextStyle: narrow
            ? Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 18)
            : null,
        toolbarHeight: narrow
            ? null
            : math.max(
                kToolbarHeight,
                textScaler.scale(28) + textScaler.scale(12) * 1.25 + 8,
              ),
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
            child: _EditorGlassPill(
              children: [
                IconButton(
                  tooltip: '取消编辑',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
        ),
        title: narrow
            ? (compactTools
                  ? const FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: title,
                    )
                  : title)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [title, subtitle],
              ),
        bottom: narrow
            ? PreferredSize(
                preferredSize: Size.fromHeight(textScaler.scale(12) * 2.5 + 4),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: edge),
                    child: subtitle,
                  ),
                ),
              )
            : null,
        actions: [
          _EditorGlassPill(
            children: [
              if (widget.allowCropEnhance)
                IconButton(
                  tooltip: '裁切与增强',
                  onPressed: _cropEnhance,
                  icon: const Icon(Icons.crop_rotate_rounded),
                ),
              IconButton(
                tooltip: '撤销一步',
                onPressed: _history.isEmpty ? null : _undo,
                icon: const Icon(Icons.undo_rounded),
              ),
              TextButton(
                style:
                    TextButton.styleFrom(
                      minimumSize: const Size(52, 44),
                      padding: EdgeInsets.symmetric(
                        horizontal: compactTools ? 8 : 14,
                      ),
                      foregroundColor: scheme.onSurface,
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ).merge(
                      LiquidGlassScope.of(context)
                          ? ElasticPress.buttonStyle
                          : null,
                    ),
                onPressed: _finish,
                child: const Text('完成'),
              ),
            ],
          ),
          SizedBox(width: edge),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: EdgeInsets.fromLTRB(edge, 8, edge, 8),
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: SurfaceLevel.block.colorOf(scheme),
                    shape: RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.circular(22),
                      side: BorderSide(
                        color: scheme.outlineVariant.withValues(alpha: 0.4),
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final fitted = applyBoxFit(
                          BoxFit.contain,
                          imageSize,
                          Size(constraints.maxWidth, constraints.maxHeight),
                        ).destination;
                        final cacheBounds = computeImageCacheBounds(
                          imageSize: imageSize,
                          renderedWidth: fitted.width,
                          renderedHeight: fitted.height,
                          dpr: MediaQuery.devicePixelRatioOf(context),
                        );
                        return Center(
                          child: SizedBox(
                            width: fitted.width,
                            height: fitted.height,
                            child: GestureDetector(
                              key: const ValueKey('image-mask-editor-canvas'),
                              behavior: HitTestBehavior.opaque,
                              dragStartBehavior: DragStartBehavior.down,
                              onTapUp: (d) => _onTapUp(d, fitted),
                              onPanStart: (d) => _onPanStart(d, fitted),
                              onPanUpdate: (d) => _onPanUpdate(d, fitted),
                              onPanEnd: _onPanEnd,
                              onPanCancel: _onPanCancel,
                              child: Stack(
                                fit: StackFit.expand,
                                clipBehavior: Clip.none,
                                children: [
                                  RepaintBoundary(
                                    child: AdaptiveImageFrame(
                                      borderRadius: 12,
                                      child: Image.memory(
                                        _currentImageBytes,
                                        fit: BoxFit.fill,
                                        filterQuality: FilterQuality.medium,
                                        gaplessPlayback: true,
                                        cacheWidth: cacheBounds.cacheWidth,
                                        cacheHeight: cacheBounds.cacheHeight,
                                        errorBuilder: (_, _, _) =>
                                            const AdaptiveImageErrorCard(
                                              borderRadius: 12,
                                            ),
                                      ),
                                    ),
                                  ),
                                  Positioned.fill(
                                    child: ValueListenableBuilder<int>(
                                      valueListenable: _overlayTick,
                                      builder: (context, _, _) => Stack(
                                        fit: StackFit.expand,
                                        clipBehavior: Clip.none,
                                        children: [
                                          for (
                                            var i = 0;
                                            i < _rects.length;
                                            i++
                                          )
                                            _buildEditorBox(
                                              context: context,
                                              rect: _rects[i],
                                              canvasSize: fitted,
                                              selected: i == _selectedIndex,
                                              scheme: scheme,
                                            ),
                                          if (_draftRect != null)
                                            _buildEditorBox(
                                              context: context,
                                              rect: _draftRect!,
                                              canvasSize: fitted,
                                              selected: false,
                                              isDraft: true,
                                              scheme: scheme,
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(edge, 4, edge, 12),
              child: _EditorGlassPanel(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: narrow ? 10 : 12,
                    vertical: narrow ? 6 : 10,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            Text(
                              '遮罩分组',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 10),
                            for (var g = 1; g <= _maxGroup; g++) ...[
                              _GroupChip(
                                group: '$g',
                                selected: _activeGroup == '$g',
                                onTap: () => _selectGroup('$g'),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Tooltip(
                              message: '增加新分组',
                              child: Semantics(
                                button: true,
                                label: '增加新分组',
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: () {
                                    final next = _maxGroup + 1;
                                    setState(() => _maxGroup = next);
                                    _selectGroup('$next');
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                    decoration: ShapeDecoration(
                                      color: scheme.surfaceContainerHighest
                                          .withValues(alpha: 0.7),
                                      shape: StadiumBorder(
                                        side: BorderSide(
                                          color: scheme.outlineVariant
                                              .withValues(alpha: 0.5),
                                        ),
                                      ),
                                    ),
                                    child: Text(
                                      '+',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: narrow ? 4 : 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              hasSelection
                                  ? '拖动遮罩移动位置，拖拽四角缩放大小'
                                  : '在图片空白处拖拽拉框创建遮罩',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: '删除选中遮罩',
                            onPressed: hasSelection ? _deleteSelected : null,
                            icon: const Icon(Icons.delete_outline_rounded),
                            visualDensity: VisualDensity.compact,
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: '清空全部遮罩',
                            onPressed: _rects.isEmpty ? null : _clearAll,
                            icon: const Icon(Icons.layers_clear_outlined),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditorBox({
    required BuildContext context,
    required ImageMaskRect rect,
    required Size canvasSize,
    required bool selected,
    required ColorScheme scheme,
    bool isDraft = false,
  }) {
    final px = rect.toRect(canvasSize);
    final palette = imageMaskGroupPalette(rect.group, scheme);
    final corner = math
        .min(10.0, math.min(px.width, px.height) * 0.28)
        .clamp(3.0, 10.0);
    final compact = px.width < 34 || px.height < 24;

    return Positioned.fromRect(
      key: isDraft ? const ValueKey('image-mask-draft') : null,
      rect: px,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: palette.coverFill.withValues(
                  alpha: isDraft
                      ? 0.48
                      : selected
                      ? 0.80
                      : 0.70,
                ),
                borderRadius: BorderRadius.circular(corner),
                border: Border.all(
                  color: selected ? palette.accent : palette.coverBorder,
                  width: selected ? 2.0 : 1.35,
                ),
                // 选中态追加柔和外环与主题光晕，在白底教材与暗底图片上都边界清晰且不生硬。
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: Colors.white.withValues(alpha: 0.72),
                          spreadRadius: 1.0,
                          blurRadius: 0,
                        ),
                        BoxShadow(
                          color: palette.accent.withValues(alpha: 0.34),
                          spreadRadius: 2.2,
                          blurRadius: 6,
                        ),
                      ]
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.12),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
              ),
              child: Center(
                child: compact
                    ? Text(
                        rect.group,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: palette.onCover,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      )
                    : Container(
                        constraints: const BoxConstraints(
                          minWidth: 22,
                          minHeight: 20,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: ShapeDecoration(
                          color: palette.badgeFill,
                          shape: const StadiumBorder(),
                        ),
                        child: Text(
                          rect.group,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                            color: palette.onCover,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
              ),
            ),
          ),
          if (selected) ...[
            _cornerHandle(left: -7, top: -7, accent: palette.accent),
            _cornerHandle(right: -7, top: -7, accent: palette.accent),
            _cornerHandle(left: -7, bottom: -7, accent: palette.accent),
            _cornerHandle(right: -7, bottom: -7, accent: palette.accent),
          ],
        ],
      ),
    );
  }

  Widget _cornerHandle({
    double? left,
    double? right,
    double? top,
    double? bottom,
    required Color accent,
  }) => Positioned(
    left: left,
    right: right,
    top: top,
    bottom: bottom,
    child: Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: accent, width: 2.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            spreadRadius: 0.4,
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
    ),
  );
}

class _GroupChip extends StatelessWidget {
  const _GroupChip({
    required this.group,
    required this.selected,
    required this.onTap,
  });

  final String group;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = imageMaskGroupPalette(group, scheme);
    final duration = context.motionDuration(const Duration(milliseconds: 160));
    return Semantics(
      button: true,
      selected: selected,
      label: '第 $group 组',
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: AnimatedContainer(
          duration: duration,
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: ShapeDecoration(
            color: selected
                ? palette.coverFill
                : scheme.surfaceContainerHighest.withValues(alpha: 0.65),
            shape: StadiumBorder(
              side: BorderSide(
                color: selected
                    ? palette.accent
                    : scheme.outlineVariant.withValues(alpha: 0.5),
                width: selected ? 1.4 : 1.0,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: palette.accent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '第 $group 组',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: selected ? palette.onCover : scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditorGlassPill extends StatelessWidget {
  const _EditorGlassPill({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = LiquidGlassScope.of(context);
    final row = Row(mainAxisSize: MainAxisSize.min, children: children);
    final inner = IconButtonTheme(
      data: IconButtonThemeData(
        style: IconButton.styleFrom(
          fixedSize: const Size.square(44),
          minimumSize: const Size.square(44),
          padding: EdgeInsets.zero,
          iconSize: 24,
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
    return glass
        ? ElasticButton(
            child: LiquidGlass(
              style: LiquidGlassScope.controlStyleOf(context),
              child: material,
            ),
          )
        : material;
  }
}

class _EditorGlassPanel extends StatelessWidget {
  const _EditorGlassPanel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = LiquidGlassScope.of(context);
    const shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.all(Radius.circular(24)),
    );
    final material = Material(
      color: glass
          ? Colors.transparent
          : SurfaceLevel.floatingOf(scheme).colorOf(scheme),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: child,
    );
    if (!glass) return material;
    return LiquidGlass(
      style: LiquidGlassScope.controlStyleOf(context),
      borderRadius: BorderRadius.circular(24),
      child: material,
    );
  }
}
