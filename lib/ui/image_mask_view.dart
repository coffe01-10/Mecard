import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'glass/adaptive_controls.dart';
import '../content/image_mask.dart';
import '../data/app_store.dart';
import 'adaptive_image.dart';
import 'glass/button_hover.dart';
import 'glass/compat.dart' show GlassContext, SurfaceLevel;
import 'glass/haptics.dart';
import 'glass/liquid_glass.dart';
import 'glass/navigation_dock.dart'
    show ElasticButton, ElasticPress, dockShadows;

/// 统一的沉浸式全屏媒体查看器：支持按需切换暗底 / 纸底 / 透明棋盘底，避免双重 SafeArea 与浅色弹窗割裂。
Future<void> showFullscreenMediaViewer({
  required BuildContext context,
  required String title,
  String? subtitle,
  required WidgetBuilder bodyBuilder,
  bool allowBackdropToggle = false,
}) => Navigator.of(context, rootNavigator: true).push<void>(
  PageRouteBuilder<void>(
    opaque: false,
    barrierDismissible: false,
    transitionDuration: context.motionDuration(
      const Duration(milliseconds: 220),
      reduced: const Duration(milliseconds: 140),
    ),
    reverseTransitionDuration: context.motionDuration(
      const Duration(milliseconds: 180),
      reduced: const Duration(milliseconds: 110),
    ),
    pageBuilder: (viewerContext, _, _) {
      var backdrop = FullscreenBackdropMode.dark;
      return StatefulBuilder(
        builder: (context, setViewerState) {
          final darkSurface = backdrop == FullscreenBackdropMode.dark;
          final baseTheme = Theme.of(viewerContext);
          final viewerBrightness = darkSurface
              ? Brightness.dark
              : Brightness.light;
          final viewerScheme = ColorScheme.fromSeed(
            seedColor: baseTheme.colorScheme.primary,
            brightness: viewerBrightness,
          );
          final fg = viewerScheme.onSurface;
          final subFg = fg.withValues(alpha: 0.72);
          final backdropIcon = switch (backdrop) {
            FullscreenBackdropMode.dark => Icons.dark_mode_outlined,
            FullscreenBackdropMode.paper => Icons.light_mode_outlined,
            FullscreenBackdropMode.checkerboard => Icons.grid_4x4_rounded,
          };
          final backdropTip = switch (backdrop) {
            FullscreenBackdropMode.dark => '切换背景（当前：暗底）',
            FullscreenBackdropMode.paper => '切换背景（当前：纸底）',
            FullscreenBackdropMode.checkerboard => '切换背景（当前：透明底）',
          };
          return Theme(
            data: baseTheme.copyWith(
              brightness: viewerBrightness,
              colorScheme: viewerScheme,
            ),
            child: Builder(
              builder: (themedContext) {
                final glass = LiquidGlassScope.of(themedContext);
                final fallbackSurface = darkSurface
                    ? const Color(0xCC22252C)
                    : SurfaceLevel.floatingOf(viewerScheme)
                          .colorOf(viewerScheme);
                final pillRow = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (allowBackdropToggle)
                      IconButton(
                        tooltip: backdropTip,
                        onPressed: () => setViewerState(() {
                          backdrop =
                              FullscreenBackdropMode.values[(backdrop.index +
                                      1) %
                                  FullscreenBackdropMode.values.length];
                        }),
                        icon: Icon(backdropIcon, size: 20),
                      ),
                    Tooltip(
                      message: '关闭预览',
                      child: CloseButton(
                        color: fg,
                        onPressed: () => Navigator.pop(viewerContext),
                      ),
                    ),
                  ],
                );
                final pillInner = IconButtonTheme(
                  data: IconButtonThemeData(
                    style: IconButton.styleFrom(
                      fixedSize: const Size.square(44),
                      minimumSize: const Size.square(44),
                      padding: EdgeInsets.zero,
                      foregroundColor: fg,
                      backgroundColor: Colors.transparent,
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ).merge(glass ? ElasticPress.buttonStyle : null),
                  ),
                  child: glass
                      ? GlassHoverGroup(
                          grouped: allowBackdropToggle,
                          child: pillRow,
                        )
                      : pillRow,
                );
                final pillMaterial = Material(
                  color: glass ? Colors.transparent : fallbackSurface,
                  shape: const StadiumBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: pillInner,
                );
                final framedPill = DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: const StadiumBorder(),
                    shadows: dockShadows(viewerScheme),
                  ),
                  child: glass
                      ? LiquidGlass(
                          style: LiquidGlassScope.controlStyleOf(themedContext),
                          child: pillMaterial,
                        )
                      : pillMaterial,
                );
                final topPill = glass
                    ? ElasticButton(child: framedPill)
                    : framedPill;
                return Material(
                  color: Colors.transparent,
                  child: buildFullscreenBackdrop(
                    mode: backdrop,
                    child: SafeArea(
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 10, 14, 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                          color: fg,
                                        ),
                                      ),
                                      if (subtitle != null &&
                                          subtitle.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: subFg,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                topPill,
                              ],
                            ),
                          ),
                          Expanded(child: Builder(builder: bodyBuilder)),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      );
    },
    transitionsBuilder: (context, animation, _, child) => FadeTransition(
      opacity: animation.drive(CurveTween(curve: Curves.easeOutCubic)),
      child: child,
    ),
  ),
);

/// 图片遮挡单组的主题同源柔和色板：
/// 保持 100% 不透明遮盖力的同时以低饱和纸感色系融入当前深浅主题，长时间背诵不刺眼、不喧宾夺主。
@immutable
class ImageMaskGroupPalette {
  const ImageMaskGroupPalette({
    required this.accent,
    required this.onAccent,
    required this.coverFill,
    required this.coverBorder,
    required this.onCover,
    required this.badgeFill,
    required this.revealedFill,
    required this.revealedBorder,
    required this.stripeColor,
  });

  final Color accent;
  final Color onAccent;
  final Color coverFill;
  final Color coverBorder;
  final Color onCover;
  final Color badgeFill;
  final Color revealedFill;
  final Color revealedBorder;
  final Color stripeColor;
}

double _hueDistance(Color a, Color b) {
  final ha = HSLColor.fromColor(a).hue;
  final hb = HSLColor.fromColor(b).hue;
  final diff = (ha - hb).abs();
  return math.min(diff, 360 - diff);
}

/// 根据遮挡分组编号返回与当前主题和谐统一的分组强调色。
Color imageMaskGroupColor(String group, ColorScheme scheme) {
  final index = ((int.tryParse(group) ?? 1) - 1).clamp(0, 999);
  final dark = scheme.brightness == Brightness.dark;
  final sage = dark ? const Color(0xFF7CB6A8) : const Color(0xFF3E7A6E);
  final second = _hueDistance(scheme.tertiary, scheme.primary) >= 28
      ? scheme.tertiary
      : sage;
  final palette = dark
      ? <Color>[
          scheme.primary,
          second,
          const Color(0xFFD2A476),
          const Color(0xFFB1A0D1),
          const Color(0xFFD196A7),
          const Color(0xFF8AB1C8),
        ]
      : <Color>[
          scheme.primary,
          second,
          const Color(0xFFA66F40),
          const Color(0xFF76639A),
          const Color(0xFFA35F73),
          const Color(0xFF4D748D),
        ];
  final base = palette[index % palette.length];
  if (index % palette.length == 0) return base;
  // 非主组色向主题主色微混 8% 色温，使整图多组遮挡保持同一套色感协调。
  return Color.lerp(base, scheme.primary, 0.08)!;
}

/// 生成单组遮挡在背诵态、揭开态与编辑态共用的柔和纸感色板。
ImageMaskGroupPalette imageMaskGroupPalette(String group, ColorScheme scheme) {
  final dark = scheme.brightness == Brightness.dark;
  final accent = imageMaskGroupColor(group, scheme);
  final onAccent = imageMaskGroupOnColor(accent);
  final paperBase = dark
      ? Color.alphaBlend(
          Colors.white.withValues(alpha: 0.05),
          scheme.surfaceContainerHigh,
        )
      : Color.alphaBlend(
          scheme.primary.withValues(alpha: 0.03),
          scheme.surfaceContainerLowest,
        );
  // 严格保证 alpha == 1.0，完全遮死底层高对比文字，同时保持柔和舒缓的纸签质感。
  final coverFill = Color.alphaBlend(
    accent.withValues(alpha: dark ? 0.28 : 0.23),
    paperBase,
  ).withValues(alpha: 1);
  final coverBorder = Color.alphaBlend(
    accent.withValues(alpha: dark ? 0.56 : 0.52),
    scheme.outlineVariant,
  );
  final onCover = Color.alphaBlend(
    accent.withValues(alpha: dark ? 0.42 : 0.62),
    scheme.onSurface,
  );
  return ImageMaskGroupPalette(
    accent: accent,
    onAccent: onAccent,
    coverFill: coverFill,
    coverBorder: coverBorder,
    onCover: onCover,
    badgeFill: accent.withValues(alpha: dark ? 0.22 : 0.14),
    revealedFill: accent.withValues(alpha: dark ? 0.09 : 0.065),
    revealedBorder: accent.withValues(alpha: dark ? 0.68 : 0.60),
    stripeColor: (dark ? Colors.white : accent).withValues(
      alpha: dark ? 0.045 : 0.055,
    ),
  );
}

/// 根据遮挡块背景色选择高对比度前景文字颜色。
Color imageMaskGroupOnColor(Color background) =>
    ThemeData.estimateBrightnessForColor(background) == Brightness.dark
    ? Colors.white
    : const Color(0xFF1A1F29);

/// 卡片正文中的图片遮挡组件：
/// - 保证遮罩与图片真实显示区域在紧凑/宽松布局下精确对齐；
/// - 未揭晓时按组点击切换显示/隐藏；揭晓后全部转为半透明边框露出原图；
/// - 支持点击放大进入全屏 InteractiveViewer，遮罩随缩放平移同步并可交互。
class ImageMaskView extends StatefulWidget {
  const ImageMaskView({
    super.key,
    required this.data,
    required this.store,
    required this.revealed,
    required this.interactive,
    required this.openedGroups,
    required this.onToggleGroup,
    this.replace = false,
    this.pending,
    this.maxHeight,
    this.compact = false,
  });

  final ImageMaskData data;
  final AppStore store;
  final bool revealed;
  final bool interactive;
  final Set<String> openedGroups;
  final ValueChanged<String> onToggleGroup;
  final bool replace;
  final Uint8List? pending;
  final double? maxHeight;
  final bool compact;

  @override
  State<ImageMaskView> createState() => _ImageMaskViewState();
}

class _ImageMaskViewState extends State<ImageMaskView> {
  Future<Uint8List?>? _future;
  Uint8List? _bytes;
  bool _loaded = false;
  late int _mediaRevision = widget.store.mediaRevision.value;
  Size? _resolvedSize;
  Uint8List? _sizeSource;
  ImageStream? _imageStream;
  ImageStreamListener? _streamListener;

  @override
  void initState() {
    super.initState();
    widget.store.mediaRevision.addListener(_onMediaChanged);
    _startLoad();
  }

  void _onMediaChanged() {
    if (widget.pending != null) return;
    final nextRevision = widget.store.mediaRevision.value;
    if (_mediaRevision == nextRevision) return;
    _mediaRevision = nextRevision;
    _startLoad(keepPrevious: true);
    if (mounted) setState(() {});
  }

  void _startLoad({bool keepPrevious = false}) {
    if (widget.pending != null) {
      _future = null;
      _bytes = widget.pending;
      _loaded = true;
      return;
    }
    if (!keepPrevious) {
      _bytes = null;
      _loaded = false;
      _clearStream();
      _resolvedSize = null;
      _sizeSource = null;
    }
    final request = widget.store.media(widget.data.mediaId);
    _future = request;
    request.then((bytes) {
      if (!mounted || !identical(_future, request)) return;
      setState(() {
        _bytes = bytes;
        _loaded = true;
      });
    });
  }

  @override
  void didUpdateWidget(ImageMaskView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.mediaRevision.removeListener(_onMediaChanged);
      widget.store.mediaRevision.addListener(_onMediaChanged);
    }
    final mediaChanged =
        oldWidget.store != widget.store ||
        oldWidget.data.mediaId != widget.data.mediaId ||
        oldWidget.pending != widget.pending;
    final revisionChanged =
        widget.pending == null &&
        _mediaRevision != widget.store.mediaRevision.value;
    if (mediaChanged || revisionChanged) {
      _mediaRevision = widget.store.mediaRevision.value;
      _startLoad(keepPrevious: !mediaChanged);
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

  Size _imageSizeOf(Uint8List bytes) {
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
    return _resolvedSize ?? const Size(16, 10);
  }

  void _openFullscreen(BuildContext context, Uint8List bytes, Size imageSize) {
    final localOpened = Set<String>.from(widget.openedGroups);
    showFullscreenMediaViewer(
      context: context,
      title: '图片遮挡预览',
      allowBackdropToggle: true,
      subtitle: widget.revealed || !widget.interactive
          ? '双指缩放查看原图与遮挡分组'
          : '双指缩放 · 点击遮挡块切换该组显示/隐藏',
      bodyBuilder: (_) => StatefulBuilder(
        builder: (context, setModalState) => InteractiveViewer(
          minScale: 0.5,
          maxScale: 5.0,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: LayoutBuilder(
              builder: (context, constraints) => Center(
                child: _AlignedMaskedImage(
                  bytes: bytes,
                  imageSize: imageSize,
                  maxWidth: constraints.maxWidth,
                  maxHeight: constraints.maxHeight,
                  rects: widget.data.rects,
                  revealed: widget.revealed,
                  interactive: widget.interactive,
                  openedGroups: localOpened,
                  allowDownsample: false,
                  onToggleGroup: (group) {
                    widget.onToggleGroup(group);
                    setModalState(() {
                      if (!localOpened.remove(group)) {
                        localOpened.add(group);
                      }
                    });
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _maskView(BuildContext context, Uint8List bytes) {
    final imageSize = _imageSizeOf(bytes);
    final scheme = Theme.of(context).colorScheme;
    final groups = widget.data.groups;
    final openedCount = widget.revealed
        ? groups.length
        : groups.where(widget.openedGroups.contains).length;
    // 若右上角区域存在遮挡块，将放大按钮移到图片下方状态行，避免遮住答案区域。
    final topRightBlocked = widget.data.rects.any(
      (r) => r.x + r.width > 0.72 && r.y < 0.28,
    );
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final fallbackMaxH =
            widget.maxHeight ?? (widget.compact ? 220.0 : 340.0);
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : fallbackMaxH * (imageSize.width / imageSize.height);
        final adaptive = computeAdaptiveImageLayout(
          imageSize: imageSize,
          maxWidth: maxWidth,
          viewportHeight: viewportHeight,
          dpr: dpr,
          compact: widget.compact,
          allowLongCrop: false,
          maxHeightOverride: widget.maxHeight,
        );
        // 遮挡图需保证遮罩编号与点击区域可辨识：对极小素材在不超过容器上限的前提下保留最低可读跨度。
        var targetW = adaptive.displaySize.width;
        var targetH = adaptive.displaySize.height;
        if (widget.data.rects.isNotEmpty &&
            math.max(targetW, targetH) < 140.0) {
          final boostMaxH =
              widget.maxHeight ?? (widget.compact ? 220.0 : 320.0);
          final boosted = applyBoxFit(
            BoxFit.contain,
            imageSize,
            Size(math.min(maxWidth, 240.0), math.min(boostMaxH, 200.0)),
          ).destination;
          targetW = boosted.width;
          targetH = boosted.height;
        }
        // 右上角存在遮挡块、或画面较矮/较窄时，将放大按钮移到下方状态行，避免遮住图片或答案区。
        final moveExpandBelow = topRightBlocked || targetH < 68 || targetW < 96;
        // 保持底部状态行在完整答案 / 自测 / 揭晓之间始终存在且不折行，避免切换时卡片高度抖动。
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _AlignedMaskedImage(
              bytes: bytes,
              imageSize: imageSize,
              maxWidth: targetW,
              maxHeight: targetH,
              rects: widget.data.rects,
              revealed: widget.revealed,
              interactive: widget.interactive,
              openedGroups: widget.openedGroups,
              onToggleGroup: widget.onToggleGroup,
              onOpenFullscreen: () =>
                  _openFullscreen(context, bytes, imageSize),
              showExpandButton: !moveExpandBelow,
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    widget.revealed
                        ? '图片遮挡 · 共 ${groups.length} 组（${widget.data.rects.length} 处）'
                        : widget.interactive
                        ? '点击遮挡按组切换（已揭开 $openedCount/${groups.length} 组）'
                        : '图片遮挡 · 共 ${groups.length} 组',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (moveExpandBelow) ...[
                  const SizedBox(width: 8),
                  _MaskGlassIconButton(
                    tooltip: '放大查看图片遮挡',
                    icon: Icons.open_in_full_rounded,
                    onPressed: () => _openFullscreen(context, bytes, imageSize),
                  ),
                ],
              ],
            ),
          ],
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
          ? _maskView(context, bytes)
          : !_loaded
          ? AdaptiveImagePlaceholder(
              compact: widget.compact,
              height: widget.maxHeight == null
                  ? null
                  : math.min(widget.maxHeight!, 168),
            )
          : Container(
              padding: const EdgeInsets.all(24),
              decoration: ShapeDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
              child: Column(
                children: [
                  const Icon(Icons.hide_image_outlined, size: 32),
                  const SizedBox(height: 8),
                  const Text('尚未找到这张遮挡图片'),
                  Text(
                    '媒体 ID：${widget.data.mediaId}',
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
                            id: widget.data.mediaId,
                          );
                          if (mounted) {
                            _mediaRevision = widget.store.mediaRevision.value;
                            _startLoad(keepPrevious: true);
                            setState(() {});
                          }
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

int? boundedMaskCacheHeight(Size imageSize, double displayHeight, double dpr) {
  if (!displayHeight.isFinite ||
      displayHeight <= 0 ||
      !dpr.isFinite ||
      dpr <= 0 ||
      imageSize.height <= 0) {
    return null;
  }
  final raw = (displayHeight * dpr * 1.15).ceil();
  final target = math.max(64, ((raw + 63) ~/ 64) * 64).clamp(64, 4096);
  // 严格只对原图高度高于目标物理高度时下采样，绝不对矮宽图反向放大。
  return imageSize.height > target ? target : null;
}

/// 精确按图片真实宽高比约束画布尺寸，并在其上逐一叠放遮罩层。
class _AlignedMaskedImage extends StatelessWidget {
  const _AlignedMaskedImage({
    required this.bytes,
    required this.imageSize,
    required this.maxWidth,
    required this.maxHeight,
    required this.rects,
    required this.revealed,
    required this.interactive,
    required this.openedGroups,
    required this.onToggleGroup,
    this.onOpenFullscreen,
    this.showExpandButton = false,
    this.borderRadius = 16,
    this.allowDownsample = true,
  });

  final Uint8List bytes;
  final Size imageSize;
  final double maxWidth;
  final double maxHeight;
  final List<ImageMaskRect> rects;
  final bool revealed;
  final bool interactive;
  final Set<String> openedGroups;
  final ValueChanged<String> onToggleGroup;
  final VoidCallback? onOpenFullscreen;
  final bool showExpandButton;
  final double borderRadius;
  final bool allowDownsample;

  @override
  Widget build(BuildContext context) {
    final safeW = maxWidth.isFinite && maxWidth > 0 ? maxWidth : 300.0;
    final safeH = maxHeight.isFinite && maxHeight > 0 ? maxHeight : 220.0;
    final fitted = applyBoxFit(
      BoxFit.contain,
      imageSize,
      Size(safeW, safeH),
    ).destination;
    final duration = context.motionDuration(const Duration(milliseconds: 180));
    final scheme = Theme.of(context).colorScheme;
    final cacheBounds = allowDownsample
        ? computeImageCacheBounds(
            imageSize: imageSize,
            renderedWidth: fitted.width,
            renderedHeight: fitted.height,
            dpr: MediaQuery.devicePixelRatioOf(context),
          )
        : const ImageCacheBounds();

    return Center(
      child: AdaptiveImageFrame(
        borderRadius: borderRadius,
        child: SizedBox(
          width: fitted.width,
          height: fitted.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onOpenFullscreen,
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.medium,
                    gaplessPlayback: true,
                    cacheWidth: cacheBounds.cacheWidth,
                    cacheHeight: cacheBounds.cacheHeight,
                    errorBuilder: (_, _, _) =>
                        AdaptiveImageErrorCard(borderRadius: borderRadius),
                  ),
                ),
              ),
              for (var i = 0; i < rects.length; i++)
                _buildMaskRect(
                  context: context,
                  index: i,
                  rect: rects[i],
                  canvasSize: fitted,
                  duration: duration,
                  scheme: scheme,
                ),
              if (showExpandButton && onOpenFullscreen != null)
                Positioned(
                  right: 8,
                  top: 8,
                  child: _MaskGlassIconButton(
                    tooltip: '放大查看图片遮挡',
                    icon: Icons.open_in_full_rounded,
                    onPressed: onOpenFullscreen!,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMaskRect({
    required BuildContext context,
    required int index,
    required ImageMaskRect rect,
    required Size canvasSize,
    required Duration duration,
    required ColorScheme scheme,
  }) {
    final px = rect.toRect(canvasSize);
    final opened = revealed || openedGroups.contains(rect.group);
    final palette = imageMaskGroupPalette(rect.group, scheme);
    final dark = scheme.brightness == Brightness.dark;
    final corner = math
        .min(10.0, math.min(px.width, px.height) * 0.28)
        .clamp(3.0, 10.0);
    final canToggle = !revealed && interactive;
    final tinyBox = px.width < 22 || px.height < 18;
    final compactBox = px.width < 38 || px.height < 26;
    final showOpenedCornerBadge = px.width >= 38 && px.height >= 24;
    final showTexture = !opened && px.width >= 14 && px.height >= 14;

    Widget labelContent;
    if (opened) {
      labelContent = showOpenedCornerBadge
          ? Align(
              alignment: Alignment.topLeft,
              child: Container(
                margin: const EdgeInsets.all(2.5),
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: palette.coverFill.withValues(alpha: 0.86),
                  borderRadius: BorderRadius.circular(math.max(3, corner - 3)),
                  border: Border.all(
                    color: palette.revealedBorder.withValues(alpha: 0.55),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  rect.group,
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.15,
                    fontWeight: FontWeight.w600,
                    color: palette.onCover,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            )
          : const SizedBox.shrink();
    } else if (compactBox) {
      labelContent = Center(
        child: Text(
          rect.group,
          maxLines: 1,
          style: TextStyle(
            fontSize: tinyBox ? 9 : 11,
            height: 1.0,
            fontWeight: FontWeight.w600,
            color: palette.onCover,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      );
    } else {
      labelContent = Center(
        child: Container(
          constraints: const BoxConstraints(minWidth: 22, minHeight: 20),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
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
      );
    }

    Widget box = AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        // 未揭开时保持完全不透明，避免高对比度原图文字透过遮罩泄露答案。
        color: opened ? palette.revealedFill : palette.coverFill,
        borderRadius: BorderRadius.circular(corner),
        border: Border.all(
          color: opened ? palette.revealedBorder : palette.coverBorder,
          width: opened ? (revealed ? 1.3 : 1.5) : 1.15,
        ),
        boxShadow: opened
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.24 : 0.08),
                  blurRadius: 6,
                  offset: const Offset(0, 1.5),
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.14 : 0.04),
                  blurRadius: 1.5,
                  offset: const Offset(0, 0.5),
                ),
              ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showTexture)
            IgnorePointer(
              child: CustomPaint(
                painter: _MaskCoverTexturePainter(
                  stripeColor: palette.stripeColor,
                  topHighlight: Colors.white.withValues(
                    alpha: dark ? 0.06 : 0.34,
                  ),
                ),
              ),
            ),
          AnimatedSwitcher(
            duration: duration,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: KeyedSubtree(key: ValueKey(opened), child: labelContent),
          ),
        ],
      ),
    );

    if (canToggle) {
      box = Semantics(
        button: true,
        label: opened ? '隐藏第 ${rect.group} 组图片遮挡' : '揭开第 ${rect.group} 组图片遮挡',
        child: _InteractiveMaskTile(
          key: ValueKey('image-mask-$index-${rect.group}'),
          onTap: () => onToggleGroup(rect.group),
          child: box,
        ),
      );
    } else {
      box = IgnorePointer(
        child: KeyedSubtree(
          key: ValueKey('image-mask-$index-${rect.group}'),
          child: box,
        ),
      );
    }

    return Positioned.fromRect(rect: px, child: box);
  }
}

/// 极淡和纸纹理与顶缘柔光：让遮挡贴片在白底教材与彩色图谱上都能自然区分于原图内容。
class _MaskCoverTexturePainter extends CustomPainter {
  const _MaskCoverTexturePainter({
    required this.stripeColor,
    required this.topHighlight,
  });

  final Color stripeColor;
  final Color topHighlight;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final sheen = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [topHighlight, topHighlight.withValues(alpha: 0)],
        stops: const [0, 0.45],
      ).createShader(rect);
    canvas.drawRect(rect, sheen);

    const step = 11.0;
    final line = Paint()
      ..color = stripeColor
      ..strokeWidth = 0.9
      ..isAntiAlias = true;
    final maxSpan = size.width + size.height;
    for (var offset = -size.height; offset < maxSpan; offset += step) {
      canvas.drawLine(
        Offset(offset, size.height),
        Offset(offset + size.height, 0),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_MaskCoverTexturePainter oldDelegate) =>
      oldDelegate.stripeColor != stripeColor ||
      oldDelegate.topHighlight != topHighlight;
}

/// 轻柔纸片按压反馈（克制微缩，不使用液态玻璃膨胀效果）。
class _InteractiveMaskTile extends StatefulWidget {
  const _InteractiveMaskTile({
    super.key,
    required this.onTap,
    required this.child,
  });

  final VoidCallback onTap;
  final Widget child;

  @override
  State<_InteractiveMaskTile> createState() => _InteractiveMaskTileState();
}

class _InteractiveMaskTileState extends State<_InteractiveMaskTile> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: () {
          AppHaptics.selection(context);
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _pressed && !reduced ? 0.975 : 1.0,
          duration: reduced ? Duration.zero : const Duration(milliseconds: 90),
          curve: Curves.easeOutCubic,
          child: widget.child,
        ),
      ),
    );
  }
}

class _MaskGlassIconButton extends StatelessWidget {
  const _MaskGlassIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = LiquidGlassScope.of(context);
    final button = Material(
      color: glass
          ? Colors.transparent
          : SurfaceLevel.floatingOf(scheme)
                .colorOf(scheme)
                .withValues(alpha: 0.9),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 19),
        constraints: const BoxConstraints.tightFor(width: 40, height: 40),
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.standard,
      ),
    );
    if (!glass) return button;
    return ElasticPress(
      child: LiquidGlass(
        style: LiquidGlassScope.controlStyleOf(context),
        child: button,
      ),
    );
  }
}

/// 写卡页悬浮预览气泡使用的图片遮挡紧凑预览。
class ImageMaskInlinePreview extends StatefulWidget {
  const ImageMaskInlinePreview({
    super.key,
    required this.mediaId,
    required this.body,
    required this.store,
  });

  final String mediaId;
  final String body;
  final AppStore store;

  @override
  State<ImageMaskInlinePreview> createState() => _ImageMaskInlinePreviewState();
}

class _ImageMaskInlinePreviewState extends State<ImageMaskInlinePreview> {
  Uint8List? _bytes;
  bool _loaded = false;
  int _mediaRevision = -1;
  Size? _resolvedSize;
  late String _parsedBody = widget.body;
  late ({List<ImageMaskRect> rects, String? error}) _parsed =
      parseImageMaskRects(widget.body);

  @override
  void initState() {
    super.initState();
    widget.store.mediaRevision.addListener(_onMediaChanged);
    _reload();
  }

  void _onMediaChanged() => _reload();

  @override
  void didUpdateWidget(ImageMaskInlinePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.mediaRevision.removeListener(_onMediaChanged);
      widget.store.mediaRevision.addListener(_onMediaChanged);
    }
    if (oldWidget.body != widget.body) {
      _parsedBody = widget.body;
      _parsed = parseImageMaskRects(widget.body);
    }
    if (oldWidget.mediaId != widget.mediaId ||
        oldWidget.store != widget.store) {
      _mediaRevision = -1;
      _bytes = null;
      _resolvedSize = null;
      _loaded = false;
    }
    _reload();
  }

  @override
  void dispose() {
    widget.store.mediaRevision.removeListener(_onMediaChanged);
    super.dispose();
  }

  void _reload() {
    final currentRev = widget.store.mediaRevision.value;
    if (_mediaRevision == currentRev) return;
    _mediaRevision = currentRev;
    final revision = _mediaRevision;
    final mediaId = widget.mediaId;
    widget.store.media(mediaId).then((bytes) {
      if (!mounted || revision != _mediaRevision || mediaId != widget.mediaId) {
        return;
      }
      setState(() {
        _bytes = bytes;
        _resolvedSize = bytes == null ? null : probeImageSize(bytes);
        _loaded = true;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hint = TextStyle(fontSize: 13, color: scheme.onSurfaceVariant);
    if (_parsedBody != widget.body) {
      _parsedBody = widget.body;
      _parsed = parseImageMaskRects(widget.body);
    }
    final parsed = _parsed;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52, maxHeight: 132),
      child: _bytes != null
          ? parsed.error != null
                ? Center(child: Text(parsed.error!, style: hint))
                : LayoutBuilder(
                    builder: (context, constraints) => _AlignedMaskedImage(
                      bytes: _bytes!,
                      imageSize: _resolvedSize ?? const Size(16, 10),
                      maxWidth: constraints.maxWidth,
                      maxHeight: 132,
                      rects: parsed.rects,
                      revealed: true,
                      interactive: false,
                      openedGroups: const {},
                      onToggleGroup: (_) {},
                      borderRadius: 12,
                    ),
                  )
          : Center(
              child: _loaded
                  ? Text('尚未找到这张图片', style: hint)
                  : const SizedBox.square(
                      dimension: 20,
                      child: AppProgress(
                        CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
            ),
    );
  }
}
