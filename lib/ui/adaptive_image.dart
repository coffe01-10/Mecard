import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'glass/adaptive_controls.dart';
import '../content/image_mask.dart' show probeImageSize;
import '../data/app_store.dart';
import 'glass/button_hover.dart';
import 'glass/compat.dart' show GlassContext, SurfaceLevel;
import 'glass/goo.dart' show GooPane, GooSurface;
import 'glass/liquid_glass.dart';
import 'glass/navigation_dock.dart'
    show ElasticButton, ElasticPress, dockShadows;

/// 图片解码缓存边界（仅向下缩放、永不反向放大，避免超宽图爆内存或长图变糊）。
class ImageCacheBounds {
  const ImageCacheBounds({this.cacheWidth, this.cacheHeight});

  final int? cacheWidth;
  final int? cacheHeight;
}

/// 根据原图尺寸与实际逻辑渲染尺寸计算安全精准的解码缓存上限。
///
/// - 严格只传单一主控边（宽或高），另一边由引擎按原图严格宽高比自动换算；
/// - 若原图物理像素本身小于等于目标像素，则返回双 null（保留 100% 原生清晰度，不反向放大）；
/// - 对极端长图/宽图设置 4096px 物理单边封顶，防止低端机纹理爆显存。
ImageCacheBounds computeImageCacheBounds({
  required Size? imageSize,
  required double renderedWidth,
  required double renderedHeight,
  required double dpr,
  int maxTextureEdge = 4096,
}) {
  if (imageSize == null ||
      imageSize.width <= 0 ||
      imageSize.height <= 0 ||
      !renderedWidth.isFinite ||
      !renderedHeight.isFinite ||
      renderedWidth <= 0 ||
      renderedHeight <= 0 ||
      !dpr.isFinite ||
      dpr <= 0) {
    return const ImageCacheBounds();
  }
  // 留 15% 清晰度余量，并按 64px 档位向上对齐，减少窗口微调引起的重复解码。
  const oversample = 1.15;
  int quantize(double px) =>
      math.max(64, (((px.ceil()) + 63) ~/ 64) * 64).clamp(64, maxTextureEdge);

  final targetW = quantize(renderedWidth * dpr * oversample);
  final targetH = quantize(renderedHeight * dpr * oversample);
  final srcW = imageSize.width.round();
  final srcH = imageSize.height.round();

  final scaleW = targetW / srcW;
  final scaleH = targetH / srcH;
  final scale = math.min(scaleW, scaleH);
  // 原图已经足够小，或任一主边无需缩小，直接保持原图解码（除非超过硬件纹理封顶）。
  if (scale >= 1.0) {
    if (srcW > maxTextureEdge || srcH > maxTextureEdge) {
      return srcW >= srcH
          ? ImageCacheBounds(cacheWidth: maxTextureEdge)
          : ImageCacheBounds(cacheHeight: maxTextureEdge);
    }
    return const ImageCacheBounds();
  }

  // 选择比例约束更紧的一边，保证等比缩放后两边都不超过目标且不大于原图。
  if (scaleW <= scaleH) {
    final w = targetW.clamp(64, math.min(srcW, maxTextureEdge)).toInt();
    return w < srcW
        ? ImageCacheBounds(cacheWidth: w)
        : const ImageCacheBounds();
  } else {
    final h = targetH.clamp(64, math.min(srcH, maxTextureEdge)).toInt();
    return h < srcH
        ? ImageCacheBounds(cacheHeight: h)
        : const ImageCacheBounds();
  }
}

/// 卡片内图片的自适应布局结果。
class AdaptiveImageLayout {
  const AdaptiveImageLayout({
    required this.displaySize,
    required this.fit,
    required this.alignment,
    required this.isLongPortrait,
    required this.isUltraWide,
    required this.isSmallImage,
    required this.cacheBounds,
    this.minFrameHeight = 0,
  });

  /// 图片视觉容器（圆角框）的逻辑尺寸。
  final Size displaySize;

  /// 图片在容器中的填充模式（常规/横图/竖图/小图为 contain，超长竖图顶部预览为 cover）。
  final BoxFit fit;

  /// 图片对齐方式（超长竖图顶部预览时为 topCenter，其余为 center）。
  final Alignment alignment;

  /// 是否触发了超长竖图顶部预览裁切模式。
  final bool isLongPortrait;

  /// 是否属于超宽横幅/公式长条图。
  final bool isUltraWide;

  /// 是否属于小尺寸图（图标、贴纸、小截片等，已防止过度拉伸模糊）。
  final bool isSmallImage;

  /// 为当前展示形态量身计算的解码缓存边界。
  final ImageCacheBounds cacheBounds;

  /// 外层点击画框的最小高度（保证极扁横图也有稳定可点热区）。
  final double minFrameHeight;
}

/// 针对各种尺寸与宽高比图片计算卡片内的最佳展示布局：
/// - 竖拍试题/A4 笔记动态放宽高度上限，不再挤成细条；
/// - 超长竖图（如长截图/多题合拍）自动贴宽展示顶部清晰预览 + 底部羽化引导看全图；
/// - 超宽图（如单行公式条/宽表格截图）完整铺宽不裁切，并保持舒适可点热区；
/// - 极小图（如图标/贴图）按自然像素上限克制呈现，不强行拉糊成马赛克。
AdaptiveImageLayout computeAdaptiveImageLayout({
  required Size? imageSize,
  required double maxWidth,
  required double viewportHeight,
  required double dpr,
  bool compact = false,
  bool allowLongCrop = true,
  double? maxHeightOverride,
}) {
  final safeMaxW = maxWidth.isFinite && maxWidth > 0 ? maxWidth : 320.0;
  final safeViewportH = viewportHeight.isFinite && viewportHeight > 0
      ? viewportHeight
      : 780.0;
  final safeDpr = dpr.isFinite && dpr > 0 ? dpr : 1.0;

  // 尚未获知像素尺寸时（极端未知格式回退），先给中性约束并在流回调后立即无缝收敛。
  if (imageSize == null || imageSize.width <= 0 || imageSize.height <= 0) {
    final fallbackH =
        maxHeightOverride ??
        (compact
            ? (safeViewportH * 0.28).clamp(150.0, 230.0)
            : (safeViewportH * 0.40).clamp(220.0, 320.0));
    return AdaptiveImageLayout(
      displaySize: Size(safeMaxW, fallbackH),
      fit: BoxFit.contain,
      alignment: Alignment.center,
      isLongPortrait: false,
      isUltraWide: false,
      isSmallImage: false,
      cacheBounds: const ImageCacheBounds(),
    );
  }

  final aspect = imageSize.width / imageSize.height;
  final invAspect = imageSize.height / imageSize.width;
  final isPortrait = aspect < 0.92;
  final isUltraWide = aspect >= 2.6;

  // 动态高度天花板：常规竖拍/截图优先在卡片与实时画布中大方贴宽展示，避免左右大白边；
  // 超长竖图则由下方 isLongPortrait 规则切入顶部预览模式，防止把页面拉得过长。
  double ceilingH;
  if (compact) {
    ceilingH = isPortrait
        ? (safeViewportH * 0.50).clamp(260.0, 420.0)
        : (safeViewportH * 0.36).clamp(180.0, 300.0);
  } else {
    ceilingH = isPortrait
        ? (safeViewportH * 0.60).clamp(320.0, 520.0)
        : (safeViewportH * 0.48).clamp(250.0, 420.0);
  }
  if (maxHeightOverride != null &&
      maxHeightOverride.isFinite &&
      maxHeightOverride > 0) {
    ceilingH = math.min(ceilingH, maxHeightOverride);
  }

  // 小图自然逻辑上限：既避免 64×64 在高分屏上缩得看不见，又杜绝被强行拉爆成 300px 马赛克；
  // 对极微小（< 48px）图标或占位图给柔和最小可见跨度，防止在卡片中缩成一个点。
  final naturalDivisor = safeDpr.clamp(1.0, 1.6);
  final rawNaturalW = imageSize.width / naturalDivisor;
  final rawNaturalH = imageSize.height / naturalDivisor;
  final minVisibleScale = math.max(rawNaturalW, rawNaturalH) < 48.0
      ? 48.0 / math.max(rawNaturalW, rawNaturalH)
      : 1.0;
  final naturalMaxW = rawNaturalW * minVisibleScale;
  final naturalMaxH = rawNaturalH * minVisibleScale;
  final isSmallImage =
      naturalMaxW < safeMaxW * 0.85 && naturalMaxH < ceilingH * 0.72;

  final boundW = math.min(safeMaxW, naturalMaxW);

  // 超长竖图：按宽铺满后高度明显超过高度上限，且允许顶部预览裁切（遮挡图不裁切）。
  final fullWidthHeight = boundW * invAspect;
  final isLongPortrait =
      allowLongCrop && invAspect >= 2.05 && fullWidthHeight > ceilingH * 1.22;

  if (isLongPortrait) {
    final previewH = ceilingH.clamp(200.0, 440.0);
    // 顶部预览时图片横向占满 boundW，纵向总渲染高度为 fullWidthHeight，
    // 因此按宽计算解码上限，保证长截图文字锐利不糊！
    final cacheBounds = computeImageCacheBounds(
      imageSize: imageSize,
      renderedWidth: boundW,
      renderedHeight: fullWidthHeight,
      dpr: safeDpr,
    );
    return AdaptiveImageLayout(
      displaySize: Size(boundW, previewH),
      fit: BoxFit.cover,
      alignment: Alignment.topCenter,
      isLongPortrait: true,
      isUltraWide: false,
      isSmallImage: false,
      cacheBounds: cacheBounds,
    );
  }

  // 常规 / 竖图 / 超宽图 / 小图：完整按原始宽高比放入 [boundW × boundH]。
  final boundH = math.min(ceilingH, naturalMaxH);
  final fitted = applyBoxFit(
    BoxFit.contain,
    imageSize,
    Size(math.max(1.0, boundW), math.max(1.0, boundH)),
  ).destination;

  final cacheBounds = computeImageCacheBounds(
    imageSize: imageSize,
    renderedWidth: fitted.width,
    renderedHeight: fitted.height,
    dpr: safeDpr,
  );

  return AdaptiveImageLayout(
    displaySize: fitted,
    fit: BoxFit.contain,
    alignment: Alignment.center,
    isLongPortrait: false,
    isUltraWide: isUltraWide,
    isSmallImage: isSmallImage,
    cacheBounds: cacheBounds,
    minFrameHeight: (isUltraWide || fitted.height < 48) ? 52.0 : 0.0,
  );
}

/// 多图智能画廊中的单个格子排版结果。
class GalleryTileLayout {
  const GalleryTileLayout({
    required this.index,
    required this.size,
    required this.fit,
    required this.alignment,
    required this.isLongClipped,
    required this.cacheBounds,
    this.minFrameHeight = 0,
    this.fillWidth = false,
  });

  final int index;
  final Size size;
  final BoxFit fit;
  final Alignment alignment;
  final bool isLongClipped;
  final ImageCacheBounds cacheBounds;
  final double minFrameHeight;
  final bool fillWidth;
}

/// 多图智能画廊中的单行排版结果（1 张独占行或 2–3 张等高齐平并排行）。
class GalleryRowLayout {
  const GalleryRowLayout({required this.tiles, this.centered = false});

  final List<GalleryTileLayout> tiles;

  /// 当一整行都是小图标且总宽小于容器宽度时居中横排，不强行拉糊。
  final bool centered;
}

/// 智能多图并排排版引擎：
/// - 超宽横图（宽高比 >= 2.15）自动独占一整行，绝不硬塞半宽变蚂蚁字；
/// - 连续 2 张常规/竖图自动双列等高并排（按真实宽高比分配列宽，左右齐平贴满容器）；
/// - 连续 3 张在单列宽 >= 92px 时三列并排，4 张自动 2×2 对称田字格，5+ 张避免孤单尾行；
/// - 若整行都是极小图标，保留清晰自然尺寸居中并排不强行拉伸。
List<GalleryRowLayout> computeImageGalleryRows({
  required List<Size?> imageSizes,
  required double maxWidth,
  required double viewportHeight,
  required double dpr,
  bool compact = false,
  double gap = 8.0,
}) {
  final n = imageSizes.length;
  if (n == 0) return const [];
  final safeMaxW = maxWidth.isFinite && maxWidth > 0 ? maxWidth : 320.0;
  final safeViewportH = viewportHeight.isFinite && viewportHeight > 0
      ? viewportHeight
      : 780.0;
  final safeDpr = dpr.isFinite && dpr > 0 ? dpr : 1.0;

  GalleryRowLayout buildSingleRow(int idx) {
    final sz = imageSizes[idx];
    final single = computeAdaptiveImageLayout(
      imageSize: sz,
      maxWidth: safeMaxW,
      viewportHeight: safeViewportH,
      dpr: safeDpr,
      compact: compact,
      allowLongCrop: true,
    );
    return GalleryRowLayout(
      centered: true,
      tiles: [
        GalleryTileLayout(
          index: idx,
          size: single.displaySize,
          fit: single.fit,
          alignment: single.alignment,
          isLongClipped: single.isLongPortrait,
          cacheBounds: single.cacheBounds,
          minFrameHeight: single.minFrameHeight,
          fillWidth: single.isUltraWide,
        ),
      ],
    );
  }

  GalleryRowLayout buildMultiRow(List<int> indices) {
    final k = indices.length;
    if (k == 1) return buildSingleRow(indices.first);
    final availW = math.max(1.0, safeMaxW - gap * (k - 1));
    final naturalDivisor = safeDpr.clamp(1.0, 1.6);

    // 检查是否整行全为小尺寸图（例如并排两个 64×64 图标），避免强行拉爆糊掉。
    var allKnownSmall = true;
    var naturalSumW = 0.0;
    final naturalSizes = <Size>[];
    for (final idx in indices) {
      final sz = imageSizes[idx];
      if (sz == null || sz.width <= 0 || sz.height <= 0) {
        allKnownSmall = false;
        break;
      }
      final rawW = sz.width / naturalDivisor;
      final rawH = sz.height / naturalDivisor;
      final minScale = math.max(rawW, rawH) < 48.0
          ? 48.0 / math.max(rawW, rawH)
          : 1.0;
      final nw = rawW * minScale;
      final nh = rawH * minScale;
      naturalSizes.add(Size(nw, nh));
      naturalSumW += nw;
      if (nh > 140.0) allKnownSmall = false;
    }
    if (allKnownSmall && naturalSumW < availW * 0.82) {
      return GalleryRowLayout(
        centered: true,
        tiles: [
          for (var i = 0; i < k; i++)
            GalleryTileLayout(
              index: indices[i],
              size: naturalSizes[i],
              fit: BoxFit.contain,
              alignment: Alignment.center,
              isLongClipped: false,
              cacheBounds: computeImageCacheBounds(
                imageSize: imageSizes[indices[i]],
                renderedWidth: naturalSizes[i].width,
                renderedHeight: naturalSizes[i].height,
                dpr: safeDpr,
              ),
            ),
        ],
      );
    }

    // Justified 等高分宽：根据每张图的真实宽高比分配该行宽度，使整行严丝合缝贴满容器宽。
    final ratios = <double>[];
    var ratioSum = 0.0;
    for (final idx in indices) {
      final sz = imageSizes[idx];
      final r = (sz != null && sz.width > 0 && sz.height > 0)
          ? (sz.width / sz.height).clamp(0.45, 2.0)
          : 0.85;
      ratios.add(r);
      ratioSum += r;
    }

    final minShare = k == 2 ? 0.32 : 0.24;
    final shares = <double>[
      for (final r in ratios) math.max(minShare, r / ratioSum),
    ];
    final shareSum = shares.fold<double>(0.0, (a, b) => a + b);
    final widths = <double>[for (final s in shares) availW * (s / shareSum)];

    final minRowH = compact ? 116.0 : 132.0;
    final maxRowH = compact
        ? (safeViewportH * 0.36).clamp(190.0, 275.0)
        : (safeViewportH * 0.44).clamp(230.0, 350.0);
    final idealH = availW / ratioSum;
    final rowH = idealH.clamp(minRowH, maxRowH);

    final tiles = <GalleryTileLayout>[];
    for (var i = 0; i < k; i++) {
      final idx = indices[i];
      final sz = imageSizes[idx];
      final w = widths[i];
      final slotAspect = w / rowH;
      var fit = BoxFit.cover;
      var alignment = Alignment.center;
      var isLongClipped = false;
      var renderW = w;
      var renderH = rowH;

      if (sz != null && sz.width > 0 && sz.height > 0) {
        final imgAspect = sz.width / sz.height;
        if (imgAspect < slotAspect / 1.55) {
          // 很长的竖图塞入并排格：顶部铺宽预览 + 轻巧「长图」角标。
          fit = BoxFit.cover;
          alignment = Alignment.topCenter;
          isLongClipped = true;
          renderW = w;
          renderH = w / imgAspect;
        } else if (imgAspect > slotAspect * 1.55) {
          // 较宽图落入偏高格：完整 contain 防裁切左右文字。
          fit = BoxFit.contain;
          alignment = Alignment.center;
          renderW = w;
          renderH = w / imgAspect;
        } else {
          // 比例自然接近：BoxFit.cover 严丝合缝铺满圆角槽，整齐如相册。
          fit = BoxFit.cover;
          alignment = Alignment.center;
          final coverScale = math.max(w / sz.width, rowH / sz.height);
          renderW = sz.width * coverScale;
          renderH = sz.height * coverScale;
        }
      }

      tiles.add(
        GalleryTileLayout(
          index: idx,
          size: Size(w, rowH),
          fit: fit,
          alignment: alignment,
          isLongClipped: isLongClipped,
          cacheBounds: computeImageCacheBounds(
            imageSize: sz,
            renderedWidth: renderW,
            renderedHeight: renderH,
            dpr: safeDpr,
          ),
        ),
      );
    }
    return GalleryRowLayout(tiles: tiles);
  }

  final rows = <GalleryRowLayout>[];
  final batch = <int>[];

  void flushBatch() {
    if (batch.isEmpty) return;
    final total = batch.length;
    if (total == 1) {
      rows.add(buildSingleRow(batch[0]));
      batch.clear();
      return;
    }
    final canThreeCols = (safeMaxW - gap * 2) / 3 >= 92.0;
    if (total == 2) {
      rows.add(buildMultiRow([batch[0], batch[1]]));
    } else if (total == 3) {
      if (canThreeCols) {
        rows.add(buildMultiRow([batch[0], batch[1], batch[2]]));
      } else {
        rows.add(buildMultiRow([batch[0], batch[1]]));
        rows.add(buildSingleRow(batch[2]));
      }
    } else if (total == 4) {
      // 4 张图采用对称 2×2 田字格，视觉比 3+1 均衡得多。
      rows.add(buildMultiRow([batch[0], batch[1]]));
      rows.add(buildMultiRow([batch[2], batch[3]]));
    } else {
      final preferredCols = (safeMaxW >= 500 || (canThreeCols && total.isOdd))
          ? 3
          : 2;
      var cursor = 0;
      while (cursor < total) {
        final remaining = total - cursor;
        if (preferredCols == 3 && remaining == 4) {
          rows.add(buildMultiRow(batch.sublist(cursor, cursor + 2)));
          rows.add(buildMultiRow(batch.sublist(cursor + 2, cursor + 4)));
          break;
        }
        final take = math.min(preferredCols, remaining);
        rows.add(buildMultiRow(batch.sublist(cursor, cursor + take)));
        cursor += take;
      }
    }
    batch.clear();
  }

  for (var i = 0; i < n; i++) {
    final sz = imageSizes[i];
    final isWideStandalone =
        sz != null &&
        sz.width > 0 &&
        sz.height > 0 &&
        (sz.width / sz.height) >= 2.15;
    if (isWideStandalone) {
      flushBatch();
      rows.add(buildSingleRow(i));
    } else {
      batch.add(i);
    }
  }
  flushBatch();
  return rows;
}

/// 全屏图片查看器背景模式：适配深色图、透明底黑字公式 PNG 与浅色纸张图。
enum FullscreenBackdropMode { dark, paper, checkerboard }

/// 统一精致的图片外框：超椭圆圆角 + 柔和底衬 + 极细描边，让白底图与透明图在深浅色主题下都有清晰边界。
class AdaptiveImageFrame extends StatelessWidget {
  const AdaptiveImageFrame({
    super.key,
    required this.child,
    this.borderRadius = 16,
    this.minHeight = 0,
    this.padding = EdgeInsets.zero,
    this.fillWidth = false,
    this.onTap,
    this.onLongPress,
  });

  final Widget child;
  final double borderRadius;
  final double minHeight;
  final EdgeInsetsGeometry padding;
  final bool fillWidth;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(borderRadius),
      side: BorderSide(
        color: scheme.outlineVariant.withValues(alpha: dark ? 0.36 : 0.48),
        width: 0.75,
      ),
    );
    Widget inner = child;
    if (padding != EdgeInsets.zero) {
      inner = Padding(padding: padding, child: inner);
    }
    if (minHeight > 0 || fillWidth) {
      final content = inner;
      inner = LayoutBuilder(
        builder: (context, constraints) {
          final boundedW = fillWidth && constraints.hasBoundedWidth
              ? constraints.maxWidth
              : 0.0;
          return ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: minHeight,
              minWidth: boundedW,
            ),
            child: Center(
              widthFactor: boundedW > 0 ? null : 1,
              heightFactor: 1,
              child: content,
            ),
          );
        },
      );
    }
    final interactive = onTap != null || onLongPress != null;
    final clipShape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(borderRadius),
    );
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: ShapeDecoration(shape: shape),
      child: Material(
        color: dark
            ? scheme.surfaceContainerLow.withValues(alpha: 0.65)
            : scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        shape: clipShape,
        clipBehavior: Clip.antiAlias,
        child: interactive
            ? InkWell(
                customBorder: clipShape,
                onTap: onTap,
                onLongPress: onLongPress,
                child: inner,
              )
            : inner,
      ),
    );
  }
}

/// 轻盈的加载占位框，避免固定 260px 灰色大块在加载完成瞬间剧烈跳动。
class AdaptiveImagePlaceholder extends StatelessWidget {
  const AdaptiveImagePlaceholder({
    super.key,
    required this.compact,
    this.height,
    this.borderRadius = 16,
  });

  final bool compact;
  final double? height;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final h = height ?? (compact ? 128.0 : 168.0);
    return Container(
      height: h,
      width: double.infinity,
      decoration: ShapeDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.72),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(borderRadius),
        ),
      ),
      child: Center(
        child: SizedBox.square(
          dimension: 20,
          child: AppProgress(
            CircularProgressIndicator(
              strokeWidth: 2,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
            ),
          ),
        ),
      ),
    );
  }
}

/// 统一的解码失败提示卡片（与缺图提示风格一致，不再裸露一行无边距文本）。
class AdaptiveImageErrorCard extends StatelessWidget {
  const AdaptiveImageErrorCard({
    super.key,
    this.message = '图片无法解码，原文件仍已保留',
    this.borderRadius = 16,
    this.compact = false,
  });

  final String message;
  final double borderRadius;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: compact ? 14 : 20,
      ),
      decoration: ShapeDecoration(
        color: scheme.surfaceContainerHigh,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(borderRadius),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.broken_image_outlined,
            size: compact ? 24 : 30,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// 棋盘格透明底绘制器：在查看透明底 PNG（公式、图标、贴图）时提供清晰中性参考底。
/// 通过单 Path 合批与 RepaintBoundary 纹理缓存，避免每帧数千次 drawRect 重绘。
class CheckerboardBackdrop extends StatelessWidget {
  const CheckerboardBackdrop({super.key, this.cellSize = 14, this.child});

  final double cellSize;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(painter: _CheckerboardPainter(cellSize: cellSize)),
        ),
        ?child,
      ],
    );
  }
}

class _CheckerboardPainter extends CustomPainter {
  _CheckerboardPainter({required this.cellSize});

  final double cellSize;
  static Size? _cachedSize;
  static double? _cachedCellSize;
  static Path? _cachedPath;

  static final Paint _lightPaint = Paint()..color = const Color(0xFFF3F4F6);
  static final Paint _darkPaint = Paint()..color = const Color(0xFFD9DDE4);

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRect(bounds);
    canvas.drawRect(bounds, _lightPaint);
    if (_cachedSize != size ||
        _cachedCellSize != cellSize ||
        _cachedPath == null) {
      final path = Path();
      final cols = (size.width / cellSize).ceil();
      final rows = (size.height / cellSize).ceil();
      for (var r = 0; r < rows; r++) {
        final y = r * cellSize;
        for (var c = (r.isOdd ? 1 : 0); c < cols; c += 2) {
          path.addRect(Rect.fromLTWH(c * cellSize, y, cellSize, cellSize));
        }
      }
      _cachedSize = size;
      _cachedCellSize = cellSize;
      _cachedPath = path;
    }
    canvas.drawPath(_cachedPath!, _darkPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CheckerboardPainter oldDelegate) =>
      oldDelegate.cellSize != cellSize;
}

/// 根据背景模式渲染全屏查看器底板颜色/棋盘格。
Widget buildFullscreenBackdrop({
  required FullscreenBackdropMode mode,
  required Widget child,
}) => switch (mode) {
  FullscreenBackdropMode.dark => ColoredBox(
    color: const Color(0xF50B0C10),
    child: child,
  ),
  FullscreenBackdropMode.paper => ColoredBox(
    color: const Color(0xFFF8F9FB),
    child: child,
  ),
  FullscreenBackdropMode.checkerboard => CheckerboardBackdrop(child: child),
};

/// 全屏相册查看器中的单张图片数据项。
class FullscreenImageItem {
  const FullscreenImageItem({required this.bytes, this.knownSize});

  final Uint8List bytes;
  final Size? knownSize;
}

/// 全屏沉浸式自适应图片查看器：
/// - 支持双击任意位置平滑放大（2.5× ↔ 1×）与双指自由缩放；
/// - 长竖图自动默认“适应宽度”便于顶部往下顺畅阅读，随时一键切换“适应全屏 / 适应宽度”；
/// - 支持切换深色暗房 / 浅色纸面 / 透明棋盘底（拯救透明底公式与暗色图）；
/// - 支持 90° 临时旋转查看、一键复原，以及多图画廊上一张/下一张切换。
Future<void> showAdaptiveFullscreenImage({
  required BuildContext context,
  required Uint8List bytes,
  String title = '图片预览',
  Size? knownSize,
  List<FullscreenImageItem>? gallery,
  int initialIndex = 0,
}) {
  final items = (gallery != null && gallery.isNotEmpty)
      ? gallery
      : [FullscreenImageItem(bytes: bytes, knownSize: knownSize)];
  final safeIndex = initialIndex.clamp(0, items.length - 1);
  return Navigator.of(context, rootNavigator: true).push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: false,
      settings: RouteSettings(name: title),
      transitionDuration: context.motionDuration(
        const Duration(milliseconds: 220),
        reduced: const Duration(milliseconds: 140),
      ),
      reverseTransitionDuration: context.motionDuration(
        const Duration(milliseconds: 180),
        reduced: const Duration(milliseconds: 110),
      ),
      pageBuilder: (_, _, _) => _AdaptiveFullscreenImagePage(
        items: items,
        initialIndex: safeIndex,
        title: title,
      ),
      transitionsBuilder: (context, animation, _, child) => FadeTransition(
        opacity: animation.drive(CurveTween(curve: Curves.easeOutCubic)),
        child: child,
      ),
    ),
  );
}

class _AdaptiveFullscreenImagePage extends StatefulWidget {
  const _AdaptiveFullscreenImagePage({
    required this.items,
    required this.initialIndex,
    required this.title,
  });

  final List<FullscreenImageItem> items;
  final int initialIndex;
  final String title;

  @override
  State<_AdaptiveFullscreenImagePage> createState() =>
      _AdaptiveFullscreenImagePageState();
}

class _DismissDragRecognizer extends VerticalDragGestureRecognizer {
  _DismissDragRecognizer({required this.canStart, required this.canDismiss});

  final bool Function() canStart;
  final bool Function() canDismiss;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      canStart() && super.isPointerAllowed(event);

  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) =>
      canStart() && super.isPointerPanZoomAllowed(event);

  @override
  void handleEvent(PointerEvent event) {
    if (!canDismiss()) {
      rejectGesture(event.pointer);
      return;
    }
    super.handleEvent(event);
  }
}

class _AdaptiveFullscreenImagePageState
    extends State<_AdaptiveFullscreenImagePage>
    with TickerProviderStateMixin {
  final _focusNode = FocusNode();
  late final PageController? _pageController = widget.items.length > 1
      ? PageController(initialPage: widget.initialIndex)
      : null;
  final _transform = TransformationController();
  late final AnimationController _zoomAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final _dismissOffset = AnimationController.unbounded(vsync: this);
  Animation<Matrix4>? _matrixTween;

  late int _index = widget.initialIndex;
  late int _targetPage = widget.initialIndex;
  Future<void>? _pageAnimation;
  Size? _imageSize;
  ImageStream? _imageStream;
  ImageStreamListener? _streamListener;

  FullscreenBackdropMode _backdrop = FullscreenBackdropMode.dark;
  bool _fitWidth = false;
  int _quarterTurns = 0;
  // 缩放倍率走局部 ValueNotifier，避免双指缩放/双击动画每帧重建全页、LiquidGlass 与 ColorScheme。
  final _scaleNotifier = ValueNotifier<double>(1.0);
  bool _scaleModified = false;
  bool _panUnlocked = false;
  Offset? _doubleTapDownPosition;
  bool _chromeVisible = true;
  final _canvasPointers = <int>{};
  bool _dismissPointerCanceled = false;

  FullscreenImageItem get _currentItem => widget.items[_index];
  bool get _pinching => _canvasPointers.length > 1;
  bool get _canDismiss =>
      !_panUnlocked && !_scaleModified && !_fitWidth && !_pinching;
  double get _dismissProgress => (_dismissOffset.value / 250).clamp(0.0, 1.0);

  // 缓存按 seed + brightness 生成的 ColorScheme，避免每次重建都重复执行 HCT 调色板求解。
  Color? _cachedSeed;
  Brightness? _cachedBrightness;
  ColorScheme? _cachedViewerScheme;

  @override
  void initState() {
    super.initState();
    _loadCurrentImageMeta();
    _transform.addListener(_onTransformChanged);
    _zoomAnim.addListener(() {
      final value = _matrixTween?.value;
      if (value != null) _transform.value = value;
    });
  }

  void _loadCurrentImageMeta() {
    _clearStream();
    final item = _currentItem;
    _imageSize = item.knownSize ?? probeImageSize(item.bytes);
    if (_imageSize != null) {
      _fitWidth = _isLongImage(_imageSize!);
      return;
    }
    _fitWidth = false;
    final targetIndex = _index;
    final stream = MemoryImage(item.bytes).resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener((info, _) {
      final size = Size(
        info.image.width.toDouble(),
        info.image.height.toDouble(),
      );
      if (mounted &&
          _index == targetIndex &&
          size.width > 0 &&
          size.height > 0) {
        setState(() {
          _imageSize = size;
          _fitWidth = _isLongImage(size);
        });
      }
      _clearStream();
    }, onError: (_, _) => _clearStream());
    _imageStream = stream;
    _streamListener = listener;
    stream.addListener(listener);
  }

  bool _stepGallery(int delta) {
    final controller = _pageController;
    final next = (_targetPage + delta).clamp(0, widget.items.length - 1);
    if (controller == null || !controller.hasClients || next == _targetPage) {
      return false;
    }
    _syncGalleryTarget(next);
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageAnimation = null;
      controller.jumpToPage(next);
    } else {
      final animation = controller.animateToPage(
        next,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
      _pageAnimation = animation;
      animation.then((_) {
        // 连续翻页会取消旧动画，只有最近一次完成或被手势接管时才同步。
        if (!mounted || _pageAnimation != animation) return;
        _pageAnimation = null;
        _syncGalleryTarget(_index);
      });
    }
    return true;
  }

  void _syncGalleryTarget(int page) {
    if (page != _targetPage) setState(() => _targetPage = page);
  }

  void _onPageChanged(int next) {
    if (next == _index) return;
    _zoomAnim.stop();
    _dismissOffset.value = 0;
    _transform.value = Matrix4.identity();
    _scaleNotifier.value = 1.0;
    setState(() {
      _index = next;
      if (_pageAnimation == null) _targetPage = next;
      _quarterTurns = 0;
      _scaleModified = false;
      _panUnlocked = false;
      _doubleTapDownPosition = null;
      _loadCurrentImageMeta();
    });
  }

  @override
  void dispose() {
    _clearStream();
    _pageController?.dispose();
    _focusNode.dispose();
    _dismissOffset.dispose();
    _scaleNotifier.dispose();
    _transform.removeListener(_onTransformChanged);
    _transform.dispose();
    _zoomAnim.dispose();
    super.dispose();
  }

  void _clearStream() {
    if (_imageStream != null && _streamListener != null) {
      _imageStream!.removeListener(_streamListener!);
    }
    _imageStream = null;
    _streamListener = null;
  }

  bool _isLongImage(Size size) => size.height / size.width >= 2.2;

  Size? get _rotatedSize {
    final s = _imageSize;
    if (s == null) return null;
    return _quarterTurns.isOdd ? Size(s.height, s.width) : s;
  }

  void _onTransformChanged() {
    final next = _transform.value.getMaxScaleOnAxis();
    if (next == 1.0 || (next - _scaleNotifier.value).abs() > 0.01) {
      _scaleNotifier.value = next;
    }
    final nextModified = next > 1.04 || next < 0.96;
    final nextPanUnlocked = next > 1.02;
    if ((nextModified != _scaleModified || nextPanUnlocked != _panUnlocked) &&
        mounted) {
      if (nextModified || nextPanUnlocked) _restoreDismissOffset();
      setState(() {
        _scaleModified = nextModified;
        _panUnlocked = nextPanUnlocked;
      });
    }
  }

  void _closePreview() {
    if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.pop(context);
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.escape:
        _closePreview();
      case LogicalKeyboardKey.arrowLeft:
        if (!_stepGallery(-1)) return KeyEventResult.ignored;
      case LogicalKeyboardKey.arrowRight:
        if (!_stepGallery(1)) return KeyEventResult.ignored;
      case LogicalKeyboardKey.keyR:
        _rotateRight();
      case LogicalKeyboardKey.keyF:
        _toggleFitWidth();
      case LogicalKeyboardKey.keyB:
        _cycleBackdrop();
      case LogicalKeyboardKey.digit0 || LogicalKeyboardKey.numpad0:
        if (!_scaleModified && !_panUnlocked && _quarterTurns == 0) {
          return KeyEventResult.ignored;
        }
        _resetView();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _toggleChrome() {
    _focusNode.requestFocus();
    setState(() => _chromeVisible = !_chromeVisible);
  }

  void _trackCanvasPointer(int pointer, {required bool down}) {
    if (!mounted) return;
    final wasPinching = _pinching;
    if (down) {
      _canvasPointers.add(pointer);
    } else {
      _canvasPointers.remove(pointer);
    }
    if (wasPinching != _pinching) {
      if (_pinching) {
        _dismissPointerCanceled = true;
        _restoreDismissOffset();
      }
      setState(() {});
    }
  }

  void _restoreDismissOffset() {
    if (_dismissOffset.value == 0) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _dismissOffset.value = 0;
    } else {
      _dismissOffset.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _updateDismissDrag(DragUpdateDetails details) {
    if (_canDismiss && !_dismissPointerCanceled) {
      _dismissOffset.value = math.max(
        0.0,
        _dismissOffset.value + details.delta.dy,
      );
    }
  }

  void _endDismissDrag(DragEndDetails details) {
    if (!_dismissPointerCanceled &&
        _canDismiss &&
        _dismissOffset.value > 0 &&
        (_dismissOffset.value >= 110 ||
            details.velocity.pixelsPerSecond.dy >= 700)) {
      _closePreview();
    } else {
      _restoreDismissOffset();
    }
  }

  ColorScheme _resolveViewerScheme(Color seed, Brightness brightness) {
    if (_cachedViewerScheme != null &&
        _cachedSeed == seed &&
        _cachedBrightness == brightness) {
      return _cachedViewerScheme!;
    }
    final next = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
    _cachedSeed = seed;
    _cachedBrightness = brightness;
    _cachedViewerScheme = next;
    return next;
  }

  void _animateToMatrix(Matrix4 target) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced) {
      _zoomAnim.stop();
      _transform.value = target;
      return;
    }
    _zoomAnim.duration = const Duration(milliseconds: 220);
    _matrixTween = _zoomAnim
        .drive(CurveTween(curve: Curves.easeOutCubic))
        .drive(Matrix4Tween(begin: _transform.value.clone(), end: target));
    _zoomAnim.forward(from: 0);
  }

  void _handleDoubleTap() {
    if (_scaleNotifier.value > 1.15) {
      _animateToMatrix(Matrix4.identity());
      return;
    }
    final tap = _doubleTapDownPosition ?? Offset.zero;
    const targetScale = 2.5;
    final matrix = Matrix4.identity()
      ..translateByDouble(
        -tap.dx * (targetScale - 1),
        -tap.dy * (targetScale - 1),
        0,
        1,
      )
      ..scaleByDouble(targetScale, targetScale, 1, 1);
    _animateToMatrix(matrix);
  }

  void _cycleBackdrop() {
    setState(() {
      _backdrop = FullscreenBackdropMode
          .values[(_backdrop.index + 1) % FullscreenBackdropMode.values.length];
    });
  }

  void _toggleFitWidth() {
    _restoreDismissOffset();
    _animateToMatrix(Matrix4.identity());
    setState(() => _fitWidth = !_fitWidth);
  }

  void _rotateRight() {
    _animateToMatrix(Matrix4.identity());
    setState(() => _quarterTurns = (_quarterTurns + 1) % 4);
  }

  void _resetView() {
    _restoreDismissOffset();
    _animateToMatrix(Matrix4.identity());
    setState(() {
      _quarterTurns = 0;
      _fitWidth = _imageSize != null && _isLongImage(_imageSize!);
    });
  }

  String _backdropLabel() => switch (_backdrop) {
    FullscreenBackdropMode.dark => '暗底',
    FullscreenBackdropMode.paper => '纸底',
    FullscreenBackdropMode.checkerboard => '透明底',
  };

  IconData _backdropIcon() => switch (_backdrop) {
    FullscreenBackdropMode.dark => Icons.dark_mode_outlined,
    FullscreenBackdropMode.paper => Icons.light_mode_outlined,
    FullscreenBackdropMode.checkerboard => Icons.grid_4x4_rounded,
  };

  Widget _buildPicture(
    int index, {
    required double topInset,
    required double bottomInset,
    required Duration motionDuration,
  }) {
    final item = widget.items[index];
    final active = index == _index;
    final image = Image.memory(
      item.bytes,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: AdaptiveImageErrorCard(),
        ),
      ),
    );
    final picture = active
        ? AnimatedSwitcher(
            duration: motionDuration,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: RotatedBox(
              key: ValueKey(_quarterTurns),
              quarterTurns: _quarterTurns,
              child: image,
            ),
          )
        : image;

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = active
            ? _rotatedSize
            : item.knownSize ?? probeImageSize(item.bytes);
        final fitWidthSize =
            size != null &&
                size.width > 0 &&
                (active ? _fitWidth : _isLongImage(size))
            ? size
            : null;
        final Widget canvas;
        if (fitWidthSize != null) {
          final width = math.max(1.0, constraints.maxWidth - 16);
          final widePicture = SizedBox(
            width: width,
            height: width * fitWidthSize.height / fitWidthSize.width,
            child: picture,
          );
          canvas = active
              ? SingleChildScrollView(
                  physics: _panUnlocked || _pinching
                      ? const NeverScrollableScrollPhysics()
                      : null,
                  padding: EdgeInsets.fromLTRB(8, topInset, 8, bottomInset),
                  child: Center(child: widePicture),
                )
              : Padding(
                  padding: EdgeInsets.only(top: topInset),
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.topCenter,
                      minHeight: 0,
                      maxHeight: double.infinity,
                      child: widePicture,
                    ),
                  ),
                );
        } else {
          canvas = Padding(
            padding: EdgeInsets.fromLTRB(12, topInset, 12, bottomInset),
            child: Center(child: picture),
          );
        }
        if (!active) return canvas;

        final media = MediaQuery.of(context);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleChrome,
          onDoubleTapDown: (details) =>
              _doubleTapDownPosition = details.localPosition,
          onDoubleTap: _handleDoubleTap,
          child: MediaQuery(
            // 缩放识别器在禁用平移时仍会抢单指拖动。只屏蔽它的触点平移阈值，保留捏合距离判断。
            data: _panUnlocked
                ? media
                : media.copyWith(
                    gestureSettings: const DeviceGestureSettings(
                      touchSlop: double.infinity,
                    ),
                  ),
            child: InteractiveViewer(
              transformationController: _transform,
              panEnabled: _panUnlocked,
              minScale: fitWidthSize != null ? 0.8 : 0.5,
              maxScale: fitWidthSize != null ? 5.0 : 6.0,
              boundaryMargin: fitWidthSize != null
                  ? EdgeInsets.zero
                  : const EdgeInsets.all(64),
              child: MediaQuery(
                data: media,
                child: RawGestureDetector(
                  behavior: HitTestBehavior.opaque,
                  gestures: {
                    _DismissDragRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                          _DismissDragRecognizer
                        >(
                          () => _DismissDragRecognizer(
                            // 父 Listener 尚未收到本次按下事件。已有触点时，
                            // DragGestureRecognizer 会同时撤回尚未赢得的拖动。
                            canStart: () =>
                                _canvasPointers.isEmpty && _canDismiss,
                            canDismiss: () => _canDismiss,
                          ),
                          (recognizer) => recognizer
                            ..gestureSettings = media.gestureSettings
                            ..dragStartBehavior = DragStartBehavior.down
                            ..onStart = (_) {
                              _dismissPointerCanceled = false;
                              _dismissOffset.stop();
                              _focusNode.requestFocus();
                            }
                            ..onUpdate = _updateDismissDrag
                            ..onEnd = _endDismissDrag
                            ..onCancel = _restoreDismissOffset,
                        ),
                  },
                  child: canvas,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildGallery({
    required double topInset,
    required double bottomInset,
    required Duration motionDuration,
  }) {
    Widget buildPicture(int index) => _buildPicture(
      index,
      topInset: topInset,
      bottomInset: bottomInset,
      motionDuration: motionDuration,
    );
    final controller = _pageController;
    return Listener(
      onPointerDown: (event) => _trackCanvasPointer(event.pointer, down: true),
      onPointerUp: (event) => _trackCanvasPointer(event.pointer, down: false),
      onPointerCancel: (event) {
        // Flutter 对已经识别的拖动也会在指针取消时发出结束回调。
        _dismissPointerCanceled = true;
        _trackCanvasPointer(event.pointer, down: false);
      },
      child: controller == null
          ? buildPicture(_index)
          : NotificationListener<ScrollStartNotification>(
              onNotification: (notification) {
                if (notification.depth == 0 &&
                    notification.dragDetails != null) {
                  _pageAnimation = null;
                  _syncGalleryTarget(_index);
                }
                return false;
              },
              child: PageView.builder(
                controller: controller,
                allowImplicitScrolling: !_panUnlocked && !_pinching,
                physics: _panUnlocked || _pinching
                    ? const NeverScrollableScrollPhysics()
                    : null,
                itemCount: widget.items.length,
                onPageChanged: _onPageChanged,
                itemBuilder: (_, index) => buildPicture(index),
              ),
            ),
    );
  }

  Widget _buildChrome({
    required double hiddenOffset,
    required Duration duration,
    required bool reducedMotion,
    required Widget child,
  }) => AnimatedBuilder(
    animation: _dismissOffset,
    child: child,
    builder: (context, child) {
      final showChrome = _chromeVisible && _dismissOffset.value == 0;
      return IgnorePointer(
        ignoring: !showChrome,
        child: ExcludeFocus(
          excluding: !showChrome,
          child: ExcludeSemantics(
            excluding: !showChrome,
            child: AnimatedSlide(
              offset: showChrome || reducedMotion
                  ? Offset.zero
                  : Offset(0, hiddenOffset),
              duration: duration,
              curve: Curves.easeOutCubic,
              child: AnimatedOpacity(
                opacity: showChrome ? 1 : 0,
                duration: duration,
                curve: Curves.easeOutCubic,
                child: child,
              ),
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final isDarkSurface = _backdrop == FullscreenBackdropMode.dark;
    final modified = _scaleModified || _quarterTurns != 0;
    final motionDur = context.motionDuration(
      const Duration(milliseconds: 220),
      reduced: const Duration(milliseconds: 120),
    );
    final reducedMotion = MediaQuery.disableAnimationsOf(context);

    final baseTheme = Theme.of(context);
    final viewerBrightness = isDarkSurface ? Brightness.dark : Brightness.light;
    final viewerScheme = _resolveViewerScheme(
      baseTheme.colorScheme.primary,
      viewerBrightness,
    );
    final viewerTheme = baseTheme.copyWith(
      brightness: viewerBrightness,
      colorScheme: viewerScheme,
    );

    return Theme(
      data: viewerTheme,
      child: Builder(
        builder: (themedContext) {
          final safePadding = MediaQuery.paddingOf(themedContext);
          final topInset = safePadding.top + 68;
          final bottomInset = safePadding.bottom + 84;
          final fg = viewerScheme.onSurface;
          final subFg = fg.withValues(alpha: 0.72);
          final glass = LiquidGlassScope.of(themedContext);
          final dockStyle = LiquidGlassScope.dockStyleOf(themedContext);
          final controlStyle = LiquidGlassScope.controlStyleOf(themedContext);
          final fallbackSurface = isDarkSurface
              ? const Color(0xCC22252C)
              : SurfaceLevel.floatingOf(viewerScheme).colorOf(viewerScheme);

          final navPill = widget.items.length > 1
              ? _FullscreenGlassPill(
                  useGoo: true,
                  glass: glass,
                  style: dockStyle,
                  fallbackColor: fallbackSurface,
                  shadows: dockShadows(viewerScheme),
                  grouped: true,
                  children: [
                    _FullscreenIconNavButton(
                      tooltip: '上一张',
                      icon: Icons.chevron_left_rounded,
                      fg: fg,
                      onTap: _targetPage > 0 ? () => _stepGallery(-1) : null,
                    ),
                    _FullscreenIconNavButton(
                      tooltip: '下一张',
                      icon: Icons.chevron_right_rounded,
                      fg: fg,
                      onTap: _targetPage + 1 < widget.items.length
                          ? () => _stepGallery(1)
                          : null,
                    ),
                  ],
                )
              : null;

          final actionPill = _FullscreenGlassPill(
            useGoo: navPill != null,
            glass: glass,
            style: dockStyle,
            fallbackColor: fallbackSurface,
            shadows: dockShadows(viewerScheme),
            grouped: true,
            children: [
              _FullscreenBarButton(
                icon: _fitWidth
                    ? Icons.fit_screen_rounded
                    : Icons.swap_horiz_rounded,
                label: _fitWidth ? '适应全屏' : '适应宽度',
                dockLabelCharacters: 4,
                fg: fg,
                onTap: _toggleFitWidth,
              ),
              _FullscreenBarButton(
                icon: _backdropIcon(),
                label: _backdropLabel(),
                dockLabelCharacters: 3,
                fg: fg,
                onTap: _cycleBackdrop,
              ),
              _FullscreenBarButton(
                icon: Icons.rotate_right_rounded,
                label: '旋转',
                dockLabelCharacters: 2,
                fg: fg,
                onTap: _rotateRight,
              ),
            ],
          );

          final dockBar = navPill != null
              ? GooSurface(
                  glass: glass ? dockStyle : null,
                  color: fallbackSurface,
                  shadows: dockShadows(viewerScheme),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [navPill, const SizedBox(width: 6), actionPill],
                  ),
                )
              : actionPill;

          final topFadeBase = isDarkSurface
              ? const Color(0xFF0B0C10)
              : const Color(0xFFF8F9FB);

          return Material(
            color: Colors.transparent,
            child: Focus(
              focusNode: _focusNode,
              autofocus: true,
              onKeyEvent: _onKeyEvent,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: _dismissOffset,
                      child: buildFullscreenBackdrop(
                        mode: _backdrop,
                        child: const SizedBox.expand(),
                      ),
                      builder: (context, child) => Opacity(
                        opacity: 1 - 0.65 * _dismissProgress,
                        child: child,
                      ),
                    ),
                  ),
                  // 全屏画布在玻璃控件下方绘制，跟随下拉独立移动和缩小。
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: _dismissOffset,
                      child: _buildGallery(
                        topInset: topInset,
                        bottomInset: bottomInset,
                        motionDuration: motionDur,
                      ),
                      builder: (context, child) => Transform.translate(
                        offset: Offset(0, _dismissOffset.value),
                        child: Transform.scale(
                          scale: 1 - 0.18 * _dismissProgress,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                  // 2. 悬浮顶栏：同色系无发灰渐变底衬 + 平滑进出场的「复原」玻璃胶囊 + 固定关闭球
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: _buildChrome(
                      hiddenOffset: -0.14,
                      duration: motionDur,
                      reducedMotion: reducedMotion,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              topFadeBase.withValues(
                                alpha: isDarkSurface ? 0.70 : 0.86,
                              ),
                              topFadeBase.withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                        child: SafeArea(
                          bottom: false,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 10, 14, 14),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        widget.items.length > 1
                                            ? '${widget.title} · ${_index + 1}/${widget.items.length}'
                                            : widget.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                          color: fg,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      ValueListenableBuilder<double>(
                                        valueListenable: _scaleNotifier,
                                        builder: (context, scale, _) {
                                          final pct =
                                              (scale - 1.0).abs() < 0.015
                                              ? 100
                                              : (scale * 100).round();
                                          final sizeText = _imageSize == null
                                              ? ''
                                              : '${_imageSize!.width.round()}×${_imageSize!.height.round()} · ';
                                          return Text(
                                            '$sizeText$pct% · 双击缩放 · 双指缩放',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: subFg,
                                            ),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                // 「复原」仅在缩放或旋转后从关闭球左侧平滑滑出，绝不推挤底部操作栏！
                                AnimatedSize(
                                  duration: motionDur,
                                  curve: Curves.easeOutCubic,
                                  alignment: Alignment.centerRight,
                                  clipBehavior: Clip.none,
                                  child: AnimatedSwitcher(
                                    duration: motionDur,
                                    switchInCurve: Curves.easeOutCubic,
                                    switchOutCurve: Curves.easeInCubic,
                                    transitionBuilder: (child, animation) =>
                                        reducedMotion
                                        ? FadeTransition(
                                            opacity: animation,
                                            child: child,
                                          )
                                        : FadeTransition(
                                            opacity: animation,
                                            child: ScaleTransition(
                                              scale: Tween<double>(
                                                begin: 0.86,
                                                end: 1.0,
                                              ).animate(animation),
                                              child: child,
                                            ),
                                          ),
                                    child: modified
                                        ? Padding(
                                            key: const ValueKey('reset-pill'),
                                            padding: const EdgeInsets.only(
                                              right: 8,
                                            ),
                                            child: _FullscreenGlassPill(
                                              useGoo: false,
                                              glass: glass,
                                              style: controlStyle,
                                              fallbackColor: fallbackSurface,
                                              shadows: dockShadows(
                                                viewerScheme,
                                              ),
                                              grouped: false,
                                              children: [
                                                _FullscreenBarButton(
                                                  icon:
                                                      Icons.restart_alt_rounded,
                                                  label: '复原',
                                                  fg: fg,
                                                  onTap: _resetView,
                                                ),
                                              ],
                                            ),
                                          )
                                        : const SizedBox.shrink(
                                            key: ValueKey('reset-empty'),
                                          ),
                                  ),
                                ),
                                _FullscreenGlassPill(
                                  useGoo: false,
                                  glass: glass,
                                  style: controlStyle,
                                  fallbackColor: fallbackSurface,
                                  shadows: dockShadows(viewerScheme),
                                  grouped: false,
                                  children: [
                                    Tooltip(
                                      message: '关闭预览',
                                      child: CloseButton(
                                        color: fg,
                                        onPressed: _closePreview,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // 3. 悬浮底部原生液态玻璃底栏（恒定宽度与稳定槽位 + GooSurface 水桥融合）
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: _buildChrome(
                      hiddenOffset: 0.18,
                      duration: motionDur,
                      reducedMotion: reducedMotion,
                      child: SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                          child: Center(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              clipBehavior: Clip.none,
                              child: dockBar,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

const double _fullscreenDockButtonHeight = 40;
const double _fullscreenTopButtonHeight = 44;

class _FullscreenGlassPill extends StatelessWidget {
  const _FullscreenGlassPill({
    required this.useGoo,
    required this.glass,
    required this.style,
    required this.fallbackColor,
    required this.shadows,
    required this.grouped,
    required this.children,
  });

  final bool useGoo;
  final bool glass;
  final LiquidGlassStyle style;
  final Color fallbackColor;
  final List<BoxShadow> shadows;
  final bool grouped;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final iconButtonSize = grouped
        ? const Size(34, _fullscreenDockButtonHeight)
        : const Size.square(_fullscreenTopButtonHeight);
    final innerRow = Padding(
      padding: EdgeInsets.symmetric(horizontal: grouped ? 3 : 0),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
    final row = IconButtonTheme(
      data: IconButtonThemeData(
        style: IconButton.styleFrom(
          fixedSize: iconButtonSize,
          minimumSize: iconButtonSize,
          padding: EdgeInsets.zero,
          foregroundColor: scheme.onSurface,
          backgroundColor: Colors.transparent,
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ).merge(glass ? ElasticPress.buttonStyle : null),
      ),
      child: glass
          ? GlassHoverGroup(grouped: grouped, child: innerRow)
          : innerRow,
    );

    if (useGoo) {
      final gooChild = GooPane(
        child: Material(
          color: Colors.transparent,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: row,
        ),
      );
      return glass ? ElasticButton(child: gooChild) : gooChild;
    }

    final material = Material(
      color: glass ? Colors.transparent : fallbackColor,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: row,
    );
    final framed = DecoratedBox(
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        shadows: shadows,
      ),
      child: glass ? LiquidGlass(style: style, child: material) : material,
    );
    return glass ? ElasticButton(child: framed) : framed;
  }
}

class _FullscreenBarButton extends StatelessWidget {
  const _FullscreenBarButton({
    required this.icon,
    required this.label,
    required this.fg,
    required this.onTap,
    this.dockLabelCharacters,
  });

  final IconData icon;
  final String label;
  final Color fg;
  final VoidCallback onTap;
  // 以最长文案的字数固定底栏标签槽，切换文案时相邻按钮不会移动。
  final int? dockLabelCharacters;

  @override
  Widget build(BuildContext context) {
    final characters = dockLabelCharacters;
    final compact = characters != null;
    final labelSize = compact ? 11.5 : 12.0;
    final labelWidth = characters == null
        ? null
        : characters * MediaQuery.textScalerOf(context).scale(labelSize) + 2;
    final duration = context.motionDuration(
      const Duration(milliseconds: 180),
      reduced: const Duration(milliseconds: 100),
    );
    final reduced = MediaQuery.disableAnimationsOf(context);
    Widget switchBuilder(Widget child, Animation<double> animation) => reduced
        ? FadeTransition(opacity: animation, child: child)
        : FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.88, end: 1.0).animate(animation),
              child: child,
            ),
          );

    final labelWidget = AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: switchBuilder,
      child: Text(
        label,
        key: ValueKey(label),
        maxLines: 1,
        softWrap: false,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: labelSize,
          fontWeight: FontWeight.w600,
          letterSpacing: compact ? 0 : null,
          color: fg,
        ),
      ),
    );

    return TextButton(
      style: TextButton.styleFrom(
        minimumSize: Size(
          0,
          compact ? _fullscreenDockButtonHeight : _fullscreenTopButtonHeight,
        ),
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: 5)
            : const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        foregroundColor: fg,
        backgroundColor: Colors.transparent,
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ).merge(LiquidGlassScope.of(context) ? ElasticPress.buttonStyle : null),
      onPressed: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: duration,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: switchBuilder,
            child: Icon(
              icon,
              key: ValueKey(icon),
              size: compact ? 15 : 17,
              color: fg,
            ),
          ),
          SizedBox(width: compact ? 3 : 5),
          if (labelWidth != null)
            ConstrainedBox(
              constraints: BoxConstraints(minWidth: labelWidth),
              child: Center(widthFactor: 1, child: labelWidget),
            )
          else
            labelWidget,
        ],
      ),
    );
  }
}

class _FullscreenIconNavButton extends StatelessWidget {
  const _FullscreenIconNavButton({
    required this.tooltip,
    required this.icon,
    required this.fg,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final Color fg;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      icon: Icon(
        icon,
        size: 20,
        color: onTap != null ? fg : fg.withValues(alpha: 0.30),
      ),
    );
  }
}

/// 连续多张图片的智能并排画廊组件（供卡片正文、预览页与实时写卡画布共用）：
/// - 自动根据每张图真实宽高比计算 Justified 等高并排（2 列、3 列、2×2 田字格，超宽图独立满宽）；
/// - 卡片正文内点击直接打开带左右翻页的全屏相册；写卡画布内支持传入 [onTapItem] 弹出单图独立操作菜单。
class AdaptiveMediaGallery extends StatefulWidget {
  const AdaptiveMediaGallery({
    super.key,
    required this.mediaIds,
    required this.store,
    this.pendingMedia = const {},
    this.replace = false,
    this.compact = false,
    this.onTapItem,
    this.onLongPressItem,
  });

  final List<String> mediaIds;
  final AppStore store;
  final Map<String, Uint8List> pendingMedia;
  final bool replace;
  final bool compact;
  final ValueChanged<int>? onTapItem;
  final ValueChanged<int>? onLongPressItem;

  @override
  State<AdaptiveMediaGallery> createState() => _AdaptiveMediaGalleryState();
}

class _AdaptiveMediaGalleryState extends State<AdaptiveMediaGallery> {
  final Map<String, Uint8List?> _loadedBytes = {};
  final Map<String, Size?> _resolvedSizes = {};
  final Set<String> _finished = {};
  final Map<String, (ImageStream, ImageStreamListener)> _streams = {};
  int _mediaRevision = -1;
  int _ticket = 0;

  @override
  void initState() {
    super.initState();
    widget.store.mediaRevision.addListener(_onMediaChanged);
    _reloadAll();
  }

  @override
  void didUpdateWidget(AdaptiveMediaGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.mediaRevision.removeListener(_onMediaChanged);
      widget.store.mediaRevision.addListener(_onMediaChanged);
      _mediaRevision = -1;
    }
    if (!listEquals(oldWidget.mediaIds, widget.mediaIds) ||
        oldWidget.pendingMedia != widget.pendingMedia ||
        _mediaRevision != widget.store.mediaRevision.value) {
      _reloadAll();
    }
  }

  @override
  void dispose() {
    widget.store.mediaRevision.removeListener(_onMediaChanged);
    _clearStreams();
    super.dispose();
  }

  void _clearStreams() {
    for (final entry in _streams.values) {
      entry.$1.removeListener(entry.$2);
    }
    _streams.clear();
  }

  void _onMediaChanged() {
    if (_mediaRevision != widget.store.mediaRevision.value) {
      _reloadAll();
    }
  }

  void _ensureSizeProbe(String id, Uint8List bytes) {
    final probed = probeImageSize(bytes);
    if (probed != null) {
      _resolvedSizes[id] = probed;
      return;
    }
    if (_streams.containsKey(id)) return;
    final stream = MemoryImage(bytes).resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        final sz = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        final removed = _streams.remove(id);
        removed?.$1.removeListener(removed.$2);
        if (mounted && sz.width > 0 && sz.height > 0) {
          setState(() => _resolvedSizes[id] = sz);
        }
      },
      onError: (_, _) {
        final removed = _streams.remove(id);
        removed?.$1.removeListener(removed.$2);
      },
    );
    _streams[id] = (stream, listener);
    stream.addListener(listener);
  }

  void _reloadAll() {
    _mediaRevision = widget.store.mediaRevision.value;
    final ticket = ++_ticket;
    final uniqueIds = widget.mediaIds.toSet();
    // 清理已从画廊移除的媒体缓存与图片流，避免长期滞留内存。
    _loadedBytes.removeWhere((id, _) => !uniqueIds.contains(id));
    _resolvedSizes.removeWhere((id, _) => !uniqueIds.contains(id));
    _finished.removeWhere((id) => !uniqueIds.contains(id));
    final staleStreams = _streams.keys
        .where((id) => !uniqueIds.contains(id))
        .toList();
    for (final id in staleStreams) {
      final entry = _streams.remove(id);
      entry?.$1.removeListener(entry.$2);
    }

    final toFetch = <String>[];
    for (final id in uniqueIds) {
      final pending = widget.pendingMedia[id];
      if (pending != null) {
        _loadedBytes[id] = pending;
        _finished.add(id);
        _ensureSizeProbe(id, pending);
      } else {
        toFetch.add(id);
      }
    }
    if (toFetch.isEmpty) return;

    // 并行拉取整组缺失/更新媒体并单次合并 setState，避免 7 张图触发 7 次连续全画廊重排闪跳。
    Future.wait<({String id, Uint8List? bytes})>([
      for (final id in toFetch)
        widget.store.media(id).then((bytes) => (id: id, bytes: bytes)),
    ]).then((results) {
      if (!mounted || ticket != _ticket) return;
      var changed = false;
      for (final entry in results) {
        final id = entry.id;
        final bytes = entry.bytes;
        if (!identical(_loadedBytes[id], bytes) || !_finished.contains(id)) {
          changed = true;
        }
        _loadedBytes[id] = bytes;
        _finished.add(id);
        if (bytes != null) _ensureSizeProbe(id, bytes);
      }
      if (changed) setState(() {});
    });
  }

  Uint8List? _bytesFor(String id) =>
      widget.pendingMedia[id] ?? _loadedBytes[id];

  void _openGalleryFullscreen(BuildContext context, int tappedIndex) {
    final items = <FullscreenImageItem>[];
    var mappedIndex = 0;
    for (var i = 0; i < widget.mediaIds.length; i++) {
      final id = widget.mediaIds[i];
      final bytes = _bytesFor(id);
      if (bytes == null) continue;
      if (i == tappedIndex) mappedIndex = items.length;
      items.add(
        FullscreenImageItem(bytes: bytes, knownSize: _resolvedSizes[id]),
      );
    }
    if (items.isEmpty) return;
    showAdaptiveFullscreenImage(
      context: context,
      bytes: items[mappedIndex].bytes,
      knownSize: items[mappedIndex].knownSize,
      gallery: items,
      initialIndex: mappedIndex,
    );
  }

  Widget _buildMissingTile(BuildContext context, String id, Size tileSize) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: tileSize.width,
      height: tileSize.height,
      padding: const EdgeInsets.all(12),
      decoration: ShapeDecoration(
        color: scheme.surfaceContainerHigh,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.image_outlined,
                size: 24,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(height: 4),
              Text(
                '未找到图片',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              if (widget.replace)
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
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
                        id: id,
                      );
                      if (mounted) _reloadAll();
                    }
                  },
                  child: const Text('关联图片', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTile(
    BuildContext context,
    GalleryTileLayout tile, {
    required bool multiInRow,
  }) {
    final id = widget.mediaIds[tile.index];
    final bytes = _bytesFor(id);
    final loaded =
        widget.pendingMedia.containsKey(id) || _finished.contains(id);
    final radius = multiInRow ? 14.0 : 16.0;

    if (bytes == null) {
      if (!loaded) {
        return SizedBox(
          width: tile.size.width,
          height: tile.size.height,
          child: AdaptiveImagePlaceholder(
            compact: true,
            height: tile.size.height,
            borderRadius: radius,
          ),
        );
      }
      final missing = _buildMissingTile(context, id, tile.size);
      if (widget.onTapItem != null || widget.onLongPressItem != null) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTapItem == null
              ? null
              : () => widget.onTapItem!(tile.index),
          onLongPress: widget.onLongPressItem == null
              ? null
              : () => widget.onLongPressItem!(tile.index),
          child: missing,
        );
      }
      return missing;
    }

    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final image = Image.memory(
      bytes,
      width: tile.size.width,
      height: tile.size.height,
      fit: tile.fit,
      alignment: tile.alignment,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      cacheWidth: tile.cacheBounds.cacheWidth,
      cacheHeight: tile.cacheBounds.cacheHeight,
      errorBuilder: (_, _, _) =>
          AdaptiveImageErrorCard(compact: true, borderRadius: radius),
    );

    final inner = SizedBox(
      width: tile.size.width,
      height: tile.size.height,
      child: tile.isLongClipped
          ? Stack(
              fit: StackFit.expand,
              children: [
                image,
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: multiInRow ? 44 : 60,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            Colors.black.withValues(alpha: dark ? 0.60 : 0.50),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          shape: StadiumBorder(
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.22),
                            ),
                          ),
                        ),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: multiInRow ? 8 : 10,
                            vertical: 3,
                          ),
                          child: Text(
                            multiInRow ? '长图' : '长图 · 查看全图',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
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

    final label = widget.onTapItem != null
        ? '操作第 ${tile.index + 1} 张图片'
        : (tile.isLongClipped ? '放大查看完整长图' : '放大查看第 ${tile.index + 1} 张图片');

    return Semantics(
      button: true,
      label: label,
      child: AdaptiveImageFrame(
        borderRadius: radius,
        minHeight: tile.minFrameHeight,
        fillWidth: tile.fillWidth,
        onTap: () {
          if (widget.onTapItem != null) {
            widget.onTapItem!(tile.index);
          } else {
            _openGalleryFullscreen(context, tile.index);
          }
        },
        onLongPress: widget.onLongPressItem == null
            ? null
            : () => widget.onLongPressItem!(tile.index),
        child: inner,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    const gap = 8.0;

    return Padding(
      padding: EdgeInsets.symmetric(vertical: widget.compact ? 6 : 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final sizes = <Size?>[
            for (final id in widget.mediaIds) _resolvedSizes[id],
          ];
          final rows = computeImageGalleryRows(
            imageSizes: sizes,
            maxWidth: constraints.maxWidth,
            viewportHeight: viewportHeight,
            dpr: dpr,
            compact: widget.compact,
            gap: gap,
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var r = 0; r < rows.length; r++) ...[
                if (r > 0) const SizedBox(height: gap),
                if (rows[r].tiles.length == 1)
                  Center(
                    child: _buildTile(
                      context,
                      rows[r].tiles.first,
                      multiInRow: false,
                    ),
                  )
                else
                  Row(
                    mainAxisAlignment: rows[r].centered
                        ? MainAxisAlignment.center
                        : MainAxisAlignment.start,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      for (var c = 0; c < rows[r].tiles.length; c++) ...[
                        if (c > 0) const SizedBox(width: gap),
                        _buildTile(context, rows[r].tiles[c], multiInRow: true),
                      ],
                    ],
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}
