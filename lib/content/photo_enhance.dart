import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute, kIsWeb;

/// 拍照画质增强模式。
enum PhotoEnhancePreset {
  /// 保留原始色彩与光照。
  original,

  /// 清晰增强：自动黑/白场拉伸与轻度反差增强，适合彩色笔记、PPT、黑板与插图。
  crisp,

  /// 文档白底：局部背景光照归一化去阴影并漂白纸底，适合教材、试卷与手写题。
  document,
}

/// 裁切与矫正交互模式。
enum PhotoCropMode {
  /// 四角独立透视矫正（适合斜拍书页、试卷、PPT 拉正）。
  perspective,

  /// 正交矩形裁切（支持自由比例、4:3、16:9、1:1 与水平倾角微调）。
  rectangle,
}

/// 单张照片的不可变裁切、矫正、旋转与画质增强参数。
class PhotoEditSpec {
  const PhotoEditSpec({
    this.quarterTurns = 0,
    this.straightenDegrees = 0,
    this.quad = defaultQuad,
    this.preset = PhotoEnhancePreset.original,
    this.mode = PhotoCropMode.perspective,
    this.aspectRatio,
  });

  static const defaultQuad = <ui.Offset>[
    ui.Offset.zero,
    ui.Offset(1, 0),
    ui.Offset(1, 1),
    ui.Offset(0, 1),
  ];

  /// 顺时针 90° 旋转次数（规范化到 0..3）。
  final int quarterTurns;

  /// 水平微调倾角（度，建议范围 -15..15，顺时针为正）。
  final double straightenDegrees;

  /// 旋转后画布归一化坐标 `[TL, TR, BR, BL]`，每个分量位于 `0.0..1.0`。
  final List<ui.Offset> quad;

  /// 画质增强预设。
  final PhotoEnhancePreset preset;

  /// 交互裁切模式。
  final PhotoCropMode mode;

  /// 矩形模式下的宽高比锁定（`null` 表示自由比例）。
  final double? aspectRatio;

  int get normalizedTurns => ((quarterTurns % 4) + 4) % 4;

  /// 判断当前是否未做任何有效改动（直接返回原图，避免无谓重编码）。
  bool get isIdentity {
    if (normalizedTurns != 0) return false;
    if (straightenDegrees.abs() >= 0.05) return false;
    if (preset != PhotoEnhancePreset.original) return false;
    if (quad.length != 4) return false;
    for (var i = 0; i < 4; i++) {
      final d = quad[i] - defaultQuad[i];
      if (d.dx.abs() >= 0.002 || d.dy.abs() >= 0.002) return false;
    }
    return true;
  }

  /// 是否仅在几何层面发生裁切/矫正/旋转（不含纯画质滤镜）。
  bool get hasGeometryChanges {
    if (normalizedTurns != 0) return true;
    if (straightenDegrees.abs() >= 0.05) return true;
    for (var i = 0; i < 4; i++) {
      final d = quad[i] - defaultQuad[i];
      if (d.dx.abs() >= 0.002 || d.dy.abs() >= 0.002) return true;
    }
    return false;
  }

  PhotoEditSpec copyWith({
    int? quarterTurns,
    double? straightenDegrees,
    List<ui.Offset>? quad,
    PhotoEnhancePreset? preset,
    PhotoCropMode? mode,
    double? aspectRatio,
    bool clearAspectRatio = false,
  }) => PhotoEditSpec(
    quarterTurns: quarterTurns ?? this.quarterTurns,
    straightenDegrees: straightenDegrees ?? this.straightenDegrees,
    quad: quad ?? this.quad,
    preset: preset ?? this.preset,
    mode: mode ?? this.mode,
    aspectRatio: clearAspectRatio ? null : (aspectRatio ?? this.aspectRatio),
  );

  /// 将当前选区随画布顺时针（`delta = 1`）或逆时针（`delta = -1`）旋转 90°，保持角点语义对齐。
  PhotoEditSpec rotatedBy(int delta) {
    final step = ((delta % 4) + 4) % 4;
    if (step == 0) return this;
    var q = List<ui.Offset>.from(quad);
    for (var s = 0; s < step; s++) {
      // 顺时针 90°：(x, y) -> (1 - y, x)，原 [BL, TL, TR, BR] 对应新 [TL, TR, BR, BL]。
      final mapped = [for (final p in q) ui.Offset(1.0 - p.dy, p.dx)];
      q = [mapped[3], mapped[0], mapped[1], mapped[2]];
    }
    return copyWith(quarterTurns: (normalizedTurns + step) % 4, quad: q);
  }
}

/// 校验 `[TL, TR, BR, BL]` 在屏幕坐标系（Y 轴向下）中是否为合法的顺时针严格凸四边形。
bool isValidConvexQuad(
  List<ui.Offset> quad, {
  double minEdge = 0.04,
  double minArea = 0.006,
}) {
  if (quad.length != 4) return false;
  for (final p in quad) {
    if (!p.dx.isFinite || !p.dy.isFinite) return false;
    if (p.dx < -1e-6 || p.dx > 1 + 1e-6 || p.dy < -1e-6 || p.dy > 1 + 1e-6) {
      return false;
    }
  }
  var area2 = 0.0;
  for (var i = 0; i < 4; i++) {
    final a = quad[i];
    final b = quad[(i + 1) % 4];
    final c = quad[(i + 2) % 4];
    final ab = b - a;
    final bc = c - b;
    if (ab.distance < minEdge) return false;
    // Y 轴向下坐标系中，顺时针凸多边形每组相邻边叉积均为正。
    final cross = ab.dx * bc.dy - ab.dy * bc.dx;
    if (cross <= 0.0003) return false;
    area2 += a.dx * b.dy - b.dx * a.dy;
  }
  return area2.abs() * 0.5 >= minArea;
}

/// 将任意四边形吸附为对应的正交归一化矩形；若指定 [aspectRatio]（相对实际显示尺寸 [canvasSize]），
/// 自动居中按目标宽高比适配在画布范围内。
List<ui.Offset> fitRectangleQuad(
  List<ui.Offset> current, {
  required ui.Size canvasSize,
  double? aspectRatio,
}) {
  var minX = 1.0, minY = 1.0, maxX = 0.0, maxY = 0.0;
  for (final p in current) {
    if (p.dx < minX) minX = p.dx;
    if (p.dy < minY) minY = p.dy;
    if (p.dx > maxX) maxX = p.dx;
    if (p.dy > maxY) maxY = p.dy;
  }
  minX = minX.clamp(0.0, 0.92);
  minY = minY.clamp(0.0, 0.92);
  maxX = maxX.clamp(minX + 0.08, 1.0);
  maxY = maxY.clamp(minY + 0.08, 1.0);

  if (aspectRatio == null ||
      aspectRatio <= 0 ||
      canvasSize.width <= 0 ||
      canvasSize.height <= 0) {
    return [
      ui.Offset(minX, minY),
      ui.Offset(maxX, minY),
      ui.Offset(maxX, maxY),
      ui.Offset(minX, maxY),
    ];
  }

  final cx = (minX + maxX) * 0.5;
  final cy = (minY + maxY) * 0.5;
  final pxW = (maxX - minX) * canvasSize.width;
  final pxH = (maxY - minY) * canvasSize.height;
  double targetPxW;
  double targetPxH;
  if (pxW / pxH > aspectRatio) {
    targetPxH = pxH;
    targetPxW = pxH * aspectRatio;
  } else {
    targetPxW = pxW;
    targetPxH = pxW / aspectRatio;
  }
  // 限幅在整张画布以内。
  if (targetPxW > canvasSize.width) {
    targetPxW = canvasSize.width;
    targetPxH = targetPxW / aspectRatio;
  }
  if (targetPxH > canvasSize.height) {
    targetPxH = canvasSize.height;
    targetPxW = targetPxH * aspectRatio;
  }
  final normW = (targetPxW / canvasSize.width).clamp(0.08, 1.0);
  final normH = (targetPxH / canvasSize.height).clamp(0.08, 1.0);
  final left = (cx - normW * 0.5).clamp(0.0, 1.0 - normW);
  final top = (cy - normH * 0.5).clamp(0.0, 1.0 - normH);
  return [
    ui.Offset(left, top),
    ui.Offset(left + normW, top),
    ui.Offset(left + normW, top + normH),
    ui.Offset(left, top + normH),
  ];
}

/// 求解从源 4 点 [src] 到目标 4 点 [dst] 的 3×3 投影单应性矩阵（行主序 9 个 double，最后一项为 1）。
/// 矩阵退化或奇异时返回 `null`。
Float64List? solveHomography(List<ui.Offset> src, List<ui.Offset> dst) {
  if (src.length != 4 || dst.length != 4) return null;
  // 构建 8×9 增广矩阵 A * h = b。
  final m = List<Float64List>.generate(8, (_) => Float64List(9));
  for (var i = 0; i < 4; i++) {
    final x = src[i].dx;
    final y = src[i].dy;
    final u = dst[i].dx;
    final v = dst[i].dy;

    final r0 = m[i * 2];
    r0[0] = x;
    r0[1] = y;
    r0[2] = 1;
    r0[3] = 0;
    r0[4] = 0;
    r0[5] = 0;
    r0[6] = -u * x;
    r0[7] = -u * y;
    r0[8] = u;

    final r1 = m[i * 2 + 1];
    r1[0] = 0;
    r1[1] = 0;
    r1[2] = 0;
    r1[3] = x;
    r1[4] = y;
    r1[5] = 1;
    r1[6] = -v * x;
    r1[7] = -v * y;
    r1[8] = v;
  }

  // 列主元高斯消元。
  for (var col = 0; col < 8; col++) {
    var pivot = col;
    var best = m[col][col].abs();
    for (var row = col + 1; row < 8; row++) {
      final v = m[row][col].abs();
      if (v > best) {
        best = v;
        pivot = row;
      }
    }
    if (best < 1e-10) return null;
    if (pivot != col) {
      final tmp = m[col];
      m[col] = m[pivot];
      m[pivot] = tmp;
    }
    final pivotRow = m[col];
    final inv = 1.0 / pivotRow[col];
    for (var c = col; c < 9; c++) {
      pivotRow[c] *= inv;
    }
    for (var row = 0; row < 8; row++) {
      if (row == col) continue;
      final factor = m[row][col];
      if (factor == 0) continue;
      final target = m[row];
      for (var c = col; c < 9; c++) {
        target[c] -= factor * pivotRow[c];
      }
    }
  }

  final h = Float64List(9);
  for (var i = 0; i < 8; i++) {
    h[i] = m[i][8];
  }
  h[8] = 1.0;
  return h;
}

/// 后台隔离线程可序列化的图像处理请求（仅含基础类型与 [Uint8List]）。
class PhotoProcessRequest {
  const PhotoProcessRequest({
    required this.rgba,
    required this.srcWidth,
    required this.srcHeight,
    required this.quarterTurns,
    required this.straightenDegrees,
    required this.quadCoords,
    required this.presetIndex,
    required this.aspectRatio,
    required this.maxOutputSide,
  });

  final Uint8List rgba;
  final int srcWidth;
  final int srcHeight;
  final int quarterTurns;
  final double straightenDegrees;
  // 扁平化 8 个 double：[tlX, tlY, trX, trY, brX, brY, blX, blY]
  final Float64List quadCoords;
  final int presetIndex;
  final double? aspectRatio;
  final int maxOutputSide;
}

/// 后台图像处理结果（RGBA 像素缓冲与目标尺寸）。
class PhotoProcessResult {
  const PhotoProcessResult({
    required this.rgba,
    required this.width,
    required this.height,
  });

  final Uint8List rgba;
  final int width;
  final int height;
}

/// 纯 Dart 高性能单次重采样 + 画质增强管线（支持 `compute` 后台隔离运行，也可直接单测）。
PhotoProcessResult processRgbaPhoto(PhotoProcessRequest req) {
  final srcW = req.srcWidth;
  final srcH = req.srcHeight;
  final turns = ((req.quarterTurns % 4) + 4) % 4;
  final rotW = turns.isOdd ? srcH.toDouble() : srcW.toDouble();
  final rotH = turns.isOdd ? srcW.toDouble() : srcH.toDouble();
  final rotMaxX = math.max(1.0, rotW - 1.0);
  final rotMaxY = math.max(1.0, rotH - 1.0);

  // 用真实跨度估算输出分辨率（避免全图导出缩水 1 像素）。
  final spanQuad = <ui.Offset>[
    for (var i = 0; i < 4; i++)
      ui.Offset(req.quadCoords[i * 2] * rotW, req.quadCoords[i * 2 + 1] * rotH),
  ];
  // 采样坐标映射到 [0..rotW-1] × [0..rotH-1] 像素格点，避免边缘半像素偏移与白边。
  final rotQuad = <ui.Offset>[
    for (var i = 0; i < 4; i++)
      ui.Offset(
        req.quadCoords[i * 2] * rotMaxX,
        req.quadCoords[i * 2 + 1] * rotMaxY,
      ),
  ];

  // 1. 根据选区四条边长推算真实输出分辨率（防透视拉伸变形）。
  final topLen = (spanQuad[1] - spanQuad[0]).distance;
  final botLen = (spanQuad[2] - spanQuad[3]).distance;
  final leftLen = (spanQuad[3] - spanQuad[0]).distance;
  final rightLen = (spanQuad[2] - spanQuad[1]).distance;
  var estW = math.max(topLen, botLen).clamp(16.0, 16384.0);
  var estH = math.max(leftLen, rightLen).clamp(16.0, 16384.0);
  final lockedRatio = req.aspectRatio;
  if (lockedRatio != null && lockedRatio > 0) {
    estH = (estW / lockedRatio).clamp(16.0, 16384.0);
  }
  final longest = math.max(estW, estH);
  if (longest > req.maxOutputSide) {
    final scale = req.maxOutputSide / longest;
    estW *= scale;
    estH *= scale;
  }
  final outW = estW.round().clamp(1, req.maxOutputSide);
  final outH = estH.round().clamp(1, req.maxOutputSide);

  // 2. 将微调倾角（逆旋 -theta）与 90° 旋转一并合成到源四边形 4 个像素顶点。
  final rad = -req.straightenDegrees * math.pi / 180.0;
  final cosA = math.cos(rad);
  final sinA = math.sin(rad);
  final cx = rotMaxX * 0.5;
  final cy = rotMaxY * 0.5;

  ui.Offset rotCanvasToSrc(ui.Offset p) {
    var rx = p.dx;
    var ry = p.dy;
    if (req.straightenDegrees.abs() >= 0.05) {
      final dx = rx - cx;
      final dy = ry - cy;
      rx = cx + dx * cosA - dy * sinA;
      ry = cy + dx * sinA + dy * cosA;
    }
    return switch (turns) {
      1 => ui.Offset(ry, srcH - 1.0 - rx),
      2 => ui.Offset(srcW - 1.0 - rx, srcH - 1.0 - ry),
      3 => ui.Offset(srcW - 1.0 - ry, rx),
      _ => ui.Offset(rx, ry),
    };
  }

  final srcQuad = [for (final p in rotQuad) rotCanvasToSrc(p)];
  final src = req.rgba;
  // 2.5 快路径：无旋转、无倾角、未裁切且尺寸未缩放（仅做画质增强）时，直接整块拷贝跳过百万像素重采样。
  final q = req.quadCoords;
  final isFullIdentityGeom =
      turns == 0 &&
      req.straightenDegrees.abs() < 0.05 &&
      outW == srcW &&
      outH == srcH &&
      q[0].abs() < 1e-4 &&
      q[1].abs() < 1e-4 &&
      (q[2] - 1.0).abs() < 1e-4 &&
      q[3].abs() < 1e-4 &&
      (q[4] - 1.0).abs() < 1e-4 &&
      (q[5] - 1.0).abs() < 1e-4 &&
      q[6].abs() < 1e-4 &&
      (q[7] - 1.0).abs() < 1e-4;

  final Uint8List outRgba;
  if (isFullIdentityGeom) {
    outRgba = Uint8List.fromList(src);
  } else {
    final dstRect = <ui.Offset>[
      ui.Offset.zero,
      ui.Offset(math.max(1, outW - 1).toDouble(), 0),
      ui.Offset(
        math.max(1, outW - 1).toDouble(),
        math.max(1, outH - 1).toDouble(),
      ),
      ui.Offset(0, math.max(1, outH - 1).toDouble()),
    ];

    // 求解从输出目标矩形像素 -> 源图像素的逆单应性矩阵。
    final h = solveHomography(dstRect, srcQuad);
    if (h == null) {
      return PhotoProcessResult(rgba: src, width: srcW, height: srcH);
    }
    outRgba = Uint8List(outW * outH * 4);

    final h0 = h[0], h1 = h[1], h2 = h[2];
    final h3 = h[3], h4 = h[4], h5 = h[5];
    final h6 = h[6], h7 = h[7], h8 = h[8];
    final maxX = srcW - 1;
    final maxY = srcH - 1;
    final maxXd = maxX.toDouble();
    final maxYd = maxY.toDouble();
    final stride = srcW * 4;
    final isAffine = h6.abs() < 1e-12 && h7.abs() < 1e-12;

    // 3. 单遍定点 8-bit 权重双线性插值重采样（仿射态免除每像素除法，透视态用增量累加）。
    var dstIdx = 0;
    if (isAffine) {
      final invH8 = 1.0 / h8;
      final stepX = h0 * invH8;
      final stepY = h3 * invH8;
      for (var y = 0; y < outH; y++) {
        final yd = y.toDouble();
        var sx = (h1 * yd + h2) * invH8;
        var sy = (h4 * yd + h5) * invH8;
        for (var x = 0; x < outW; x++) {
          if (sx < -0.5 || sy < -0.5 || sx > maxXd + 0.5 || sy > maxYd + 0.5) {
            outRgba[dstIdx++] = 255;
            outRgba[dstIdx++] = 255;
            outRgba[dstIdx++] = 255;
            outRgba[dstIdx++] = 255;
          } else {
            final cx = sx < 0.0 ? 0.0 : (sx > maxXd ? maxXd : sx);
            final cy = sy < 0.0 ? 0.0 : (sy > maxYd ? maxYd : sy);
            final x0 = cx.toInt();
            final y0 = cy.toInt();
            final x1 = x0 < maxX ? x0 + 1 : maxX;
            final y1 = y0 < maxY ? y0 + 1 : maxY;
            final fx = ((cx - x0) * 256.0).toInt();
            final fy = ((cy - y0) * 256.0).toInt();
            final ifx = 256 - fx;
            final ify = 256 - fy;
            final w00 = ifx * ify;
            final w10 = fx * ify;
            final w01 = ifx * fy;
            final w11 = fx * fy;

            final row0 = y0 * stride;
            final row1 = y1 * stride;
            final x04 = x0 << 2;
            final x14 = x1 << 2;
            final i00 = row0 + x04;
            final i10 = row0 + x14;
            final i01 = row1 + x04;
            final i11 = row1 + x14;

            outRgba[dstIdx++] =
                (src[i00] * w00 +
                    src[i10] * w10 +
                    src[i01] * w01 +
                    src[i11] * w11 +
                    32768) >>
                16;
            outRgba[dstIdx++] =
                (src[i00 + 1] * w00 +
                    src[i10 + 1] * w10 +
                    src[i01 + 1] * w01 +
                    src[i11 + 1] * w11 +
                    32768) >>
                16;
            outRgba[dstIdx++] =
                (src[i00 + 2] * w00 +
                    src[i10 + 2] * w10 +
                    src[i01 + 2] * w01 +
                    src[i11 + 2] * w11 +
                    32768) >>
                16;
            outRgba[dstIdx++] =
                (src[i00 + 3] * w00 +
                    src[i10 + 3] * w10 +
                    src[i01 + 3] * w01 +
                    src[i11 + 3] * w11 +
                    32768) >>
                16;
          }
          sx += stepX;
          sy += stepY;
        }
      }
    } else {
      for (var y = 0; y < outH; y++) {
        final yd = y.toDouble();
        var hx = h1 * yd + h2;
        var hy = h4 * yd + h5;
        var hw = h7 * yd + h8;
        for (var x = 0; x < outW; x++) {
          if (hw > -1e-9 && hw < 1e-9) {
            outRgba[dstIdx++] = 255;
            outRgba[dstIdx++] = 255;
            outRgba[dstIdx++] = 255;
            outRgba[dstIdx++] = 255;
          } else {
            final invW = 1.0 / hw;
            final sx = hx * invW;
            final sy = hy * invW;
            if (sx < -0.5 ||
                sy < -0.5 ||
                sx > maxXd + 0.5 ||
                sy > maxYd + 0.5) {
              outRgba[dstIdx++] = 255;
              outRgba[dstIdx++] = 255;
              outRgba[dstIdx++] = 255;
              outRgba[dstIdx++] = 255;
            } else {
              final cx = sx < 0.0 ? 0.0 : (sx > maxXd ? maxXd : sx);
              final cy = sy < 0.0 ? 0.0 : (sy > maxYd ? maxYd : sy);
              final x0 = cx.toInt();
              final y0 = cy.toInt();
              final x1 = x0 < maxX ? x0 + 1 : maxX;
              final y1 = y0 < maxY ? y0 + 1 : maxY;
              final fx = ((cx - x0) * 256.0).toInt();
              final fy = ((cy - y0) * 256.0).toInt();
              final ifx = 256 - fx;
              final ify = 256 - fy;
              final w00 = ifx * ify;
              final w10 = fx * ify;
              final w01 = ifx * fy;
              final w11 = fx * fy;

              final row0 = y0 * stride;
              final row1 = y1 * stride;
              final x04 = x0 << 2;
              final x14 = x1 << 2;
              final i00 = row0 + x04;
              final i10 = row0 + x14;
              final i01 = row1 + x04;
              final i11 = row1 + x14;

              outRgba[dstIdx++] =
                  (src[i00] * w00 +
                      src[i10] * w10 +
                      src[i01] * w01 +
                      src[i11] * w11 +
                      32768) >>
                  16;
              outRgba[dstIdx++] =
                  (src[i00 + 1] * w00 +
                      src[i10 + 1] * w10 +
                      src[i01 + 1] * w01 +
                      src[i11 + 1] * w11 +
                      32768) >>
                  16;
              outRgba[dstIdx++] =
                  (src[i00 + 2] * w00 +
                      src[i10 + 2] * w10 +
                      src[i01 + 2] * w01 +
                      src[i11 + 2] * w11 +
                      32768) >>
                  16;
              outRgba[dstIdx++] =
                  (src[i00 + 3] * w00 +
                      src[i10 + 3] * w10 +
                      src[i01 + 3] * w01 +
                      src[i11 + 3] * w11 +
                      32768) >>
                  16;
            }
          }
          hx += h0;
          hy += h3;
          hw += h6;
        }
      }
    }
  }

  // 4. 画质增强后处理。
  final preset = PhotoEnhancePreset.values[req.presetIndex];
  if (preset == PhotoEnhancePreset.crisp) {
    _applyCrispEnhance(outRgba, outW, outH);
  } else if (preset == PhotoEnhancePreset.document) {
    _applyDocumentEnhance(outRgba, outW, outH);
  }

  return PhotoProcessResult(rgba: outRgba, width: outW, height: outH);
}

/// 清晰增强：基于亮度直方图 1.5%~98.5% 百分位自适应拉伸并叠加轻度 S 曲线，去灰增清且保色。
void _applyCrispEnhance(Uint8List rgba, int width, int height) {
  final hist = Int32List(256);
  final step = (width * height > 400000) ? 2 : 1;
  var samples = 0;
  for (var y = 0; y < height; y += step) {
    var idx = y * width * 4;
    final rowInc = step * 4;
    for (var x = 0; x < width; x += step) {
      final luma =
          (rgba[idx] * 77 + rgba[idx + 1] * 150 + rgba[idx + 2] * 29) >> 8;
      hist[luma]++;
      samples++;
      idx += rowInc;
    }
  }
  if (samples == 0) return;

  final lowCut = (samples * 0.015).round();
  final highCut = (samples * 0.985).round();
  var acc = 0;
  var lo = 0;
  var hi = 255;
  for (var i = 0; i < 256; i++) {
    acc += hist[i];
    if (acc >= lowCut) {
      lo = i;
      break;
    }
  }
  acc = 0;
  for (var i = 0; i < 256; i++) {
    acc += hist[i];
    if (acc >= highCut) {
      hi = i;
      break;
    }
  }
  if (hi - lo < 24) {
    lo = math.max(0, lo - 12);
    hi = math.min(255, hi + 12);
  }
  final span = math.max(1, hi - lo);
  final lut = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    final t = ((i - lo) / span).clamp(0.0, 1.0);
    // 轻度 S 曲线提亮底色并加深字迹。
    final sCurve = t * t * (3.0 - 2.0 * t);
    final mixed = t * 0.65 + sCurve * 0.35;
    lut[i] = (mixed * 255.0 + 0.5).toInt().clamp(0, 255);
  }
  final total = rgba.length;
  for (var i = 0; i < total; i += 4) {
    rgba[i] = lut[rgba[i]];
    rgba[i + 1] = lut[rgba[i + 1]];
    rgba[i + 2] = lut[rgba[i + 2]];
  }
}

/// 文档白底扫描增强：粗网格估计局部纸面背景光并做除法归一化去阴影，随后拉高字迹反差并漂白纸底。
void _applyDocumentEnhance(Uint8List rgba, int width, int height) {
  final gridW = math.min(24, math.max(4, width ~/ 32));
  final gridH = math.min(24, math.max(4, height ~/ 32));
  final cellCount = gridW * gridH;
  final bgR = Float64List(cellCount);
  final bgG = Float64List(cellCount);
  final bgB = Float64List(cellCount);

  final cellW = width / gridW;
  final cellH = height / gridH;
  final histR = Int32List(256);
  final histG = Int32List(256);
  final histB = Int32List(256);

  int percentile90(Int32List hist, int count) {
    if (count <= 0) return 240;
    final target = (count * 0.90).round();
    var acc = 0;
    for (var i = 0; i < 256; i++) {
      acc += hist[i];
      if (acc >= target) return math.max(i, 48);
    }
    return 240;
  }

  // 1. 统计每个网格的 90% 高亮分位作为局部纸张底色（自动过滤黑色字迹）。
  for (var gy = 0; gy < gridH; gy++) {
    final y0 = (gy * cellH).floor().clamp(0, height - 1);
    final y1 = ((gy + 1) * cellH).ceil().clamp(y0 + 1, height);
    final yStep = math.max(1, (y1 - y0) ~/ 12);
    for (var gx = 0; gx < gridW; gx++) {
      final x0 = (gx * cellW).floor().clamp(0, width - 1);
      final x1 = ((gx + 1) * cellW).ceil().clamp(x0 + 1, width);
      final xStep = math.max(1, (x1 - x0) ~/ 12);
      histR.fillRange(0, 256, 0);
      histG.fillRange(0, 256, 0);
      histB.fillRange(0, 256, 0);
      var count = 0;
      for (var y = y0; y < y1; y += yStep) {
        final rowBase = y * width * 4;
        for (var x = x0; x < x1; x += xStep) {
          final idx = rowBase + (x << 2);
          histR[rgba[idx]]++;
          histG[rgba[idx + 1]]++;
          histB[rgba[idx + 2]]++;
          count++;
        }
      }
      final ci = gy * gridW + gx;
      bgR[ci] = percentile90(histR, count).toDouble();
      bgG[ci] = percentile90(histG, count).toDouble();
      bgB[ci] = percentile90(histB, count).toDouble();
    }
  }

  // 2. 3×3 盒式平滑消除相邻网格边界跳变。
  final smoothR = Float64List(cellCount);
  final smoothG = Float64List(cellCount);
  final smoothB = Float64List(cellCount);
  for (var gy = 0; gy < gridH; gy++) {
    for (var gx = 0; gx < gridW; gx++) {
      var sr = 0.0, sg = 0.0, sb = 0.0;
      var cnt = 0;
      for (var dy = -1; dy <= 1; dy++) {
        final ny = gy + dy;
        if (ny < 0 || ny >= gridH) continue;
        for (var dx = -1; dx <= 1; dx++) {
          final nx = gx + dx;
          if (nx < 0 || nx >= gridW) continue;
          final ni = ny * gridW + nx;
          sr += bgR[ni];
          sg += bgG[ni];
          sb += bgB[ni];
          cnt++;
        }
      }
      final ci = gy * gridW + gx;
      // 预存 255 / 局部背景光（归一化倍率），将内层百万次除法彻底转化为乘法。
      final invCnt = 1.0 / cnt;
      smoothR[ci] = 255.0 / (sr * invCnt);
      smoothG[ci] = 255.0 / (sg * invCnt);
      smoothB[ci] = 255.0 / (sb * invCnt);
    }
  }

  // 3. 文档高对比 LUT：漂白浅灰纸底并保持字迹与红蓝批注清晰锐利。
  final docLut = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    if (i >= 228) {
      docLut[i] = 255;
    } else if (i <= 26) {
      docLut[i] = (i * 0.55).round();
    } else {
      final t = (i - 26) / (228 - 26);
      final boosted = math.pow(t, 1.18).toDouble();
      docLut[i] = (14 + boosted * 241).round().clamp(0, 255);
    }
  }

  // 4. 分离 X/Y 双线性插值：外层按行预插出 gridW(<=24) 个倍率，内层仅做 1D 乘加无除法。
  final invCellW = 1.0 / cellW;
  final invCellH = 1.0 / cellH;
  final maxGx = gridW - 1;
  final maxGy = gridH - 1;
  final maxGxd = maxGx.toDouble();
  final maxGyd = maxGy.toDouble();

  final gx0Lut = Int32List(width);
  final gx1Lut = Int32List(width);
  final fxLut = Float64List(width);
  for (var x = 0; x < width; x++) {
    final raw = (x + 0.5) * invCellW - 0.5;
    final gxf = raw < 0.0 ? 0.0 : (raw > maxGxd ? maxGxd : raw);
    final gx0 = gxf.toInt();
    gx0Lut[x] = gx0;
    gx1Lut[x] = gx0 < maxGx ? gx0 + 1 : maxGx;
    fxLut[x] = gxf - gx0;
  }

  final rowScaleR = Float64List(gridW);
  final rowScaleG = Float64List(gridW);
  final rowScaleB = Float64List(gridW);

  var idx = 0;
  for (var y = 0; y < height; y++) {
    final rawY = (y + 0.5) * invCellH - 0.5;
    final gyf = rawY < 0.0 ? 0.0 : (rawY > maxGyd ? maxGyd : rawY);
    final gy0 = gyf.toInt();
    final gy1 = gy0 < maxGy ? gy0 + 1 : maxGy;
    final fy = gyf - gy0;
    final ify = 1.0 - fy;
    final row0 = gy0 * gridW;
    final row1 = gy1 * gridW;
    for (var gx = 0; gx < gridW; gx++) {
      final i0 = row0 + gx;
      final i1 = row1 + gx;
      rowScaleR[gx] = smoothR[i0] * ify + smoothR[i1] * fy;
      rowScaleG[gx] = smoothG[i0] * ify + smoothG[i1] * fy;
      rowScaleB[gx] = smoothB[i0] * ify + smoothB[i1] * fy;
    }

    for (var x = 0; x < width; x++) {
      final gx0 = gx0Lut[x];
      final gx1 = gx1Lut[x];
      final fx = fxLut[x];
      final ifx = 1.0 - fx;

      final sr = rowScaleR[gx0] * ifx + rowScaleR[gx1] * fx;
      final sg = rowScaleG[gx0] * ifx + rowScaleG[gx1] * fx;
      final sb = rowScaleB[gx0] * ifx + rowScaleB[gx1] * fx;

      final nrD = rgba[idx] * sr + 0.5;
      final ngD = rgba[idx + 1] * sg + 0.5;
      final nbD = rgba[idx + 2] * sb + 0.5;
      final nr = nrD >= 255.0 ? 255 : (nrD <= 0.0 ? 0 : nrD.toInt());
      final ng = ngD >= 255.0 ? 255 : (ngD <= 0.0 ? 0 : ngD.toInt());
      final nb = nbD >= 255.0 ? 255 : (nbD <= 0.0 ? 0 : nbD.toInt());

      rgba[idx] = docLut[nr];
      rgba[idx + 1] = docLut[ng];
      rgba[idx + 2] = docLut[nb];
      idx += 4;
    }
  }
}

Uint8List _asTightUint8List(ByteData data) {
  if (data.offsetInBytes == 0 &&
      data.lengthInBytes == data.buffer.lengthInBytes) {
    return data.buffer.asUint8List();
  }
  return Uint8List.fromList(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
}

/// 将原始图片按 [spec] 执行透视矫正、裁切、旋转与画质增强并输出 PNG 字节流。
/// 未做任何编辑时直接无损返回原 [sourceBytes]；可选传入已解码 RGBA 避免重复解码开销。
Future<Uint8List> renderEditedPhotoBytes(
  Uint8List sourceBytes,
  PhotoEditSpec spec, {
  int maxOutputSide = 1920,
  Uint8List? predecodedRgba,
  int? predecodedWidth,
  int? predecodedHeight,
}) async {
  if (spec.isIdentity) return sourceBytes;

  Uint8List srcRgba;
  int srcWidth;
  int srcHeight;
  if (predecodedRgba != null &&
      predecodedWidth != null &&
      predecodedHeight != null &&
      predecodedWidth > 0 &&
      predecodedHeight > 0) {
    srcRgba = predecodedRgba;
    srcWidth = predecodedWidth;
    srcHeight = predecodedHeight;
  } else {
    final codec = await ui.instantiateImageCodec(sourceBytes);
    final frame = await codec.getNextFrame();
    final srcImage = frame.image;
    try {
      final byteData = await srcImage.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (byteData == null) return sourceBytes;
      srcRgba = _asTightUint8List(byteData);
      srcWidth = srcImage.width;
      srcHeight = srcImage.height;
    } finally {
      srcImage.dispose();
      codec.dispose();
    }
  }

  final coords = Float64List(8);
  for (var i = 0; i < 4; i++) {
    coords[i * 2] = spec.quad[i].dx;
    coords[i * 2 + 1] = spec.quad[i].dy;
  }
  final req = PhotoProcessRequest(
    rgba: srcRgba,
    srcWidth: srcWidth,
    srcHeight: srcHeight,
    quarterTurns: spec.normalizedTurns,
    straightenDegrees: spec.straightenDegrees,
    quadCoords: coords,
    presetIndex: spec.preset.index,
    aspectRatio: spec.mode == PhotoCropMode.rectangle ? spec.aspectRatio : null,
    maxOutputSide: maxOutputSide,
  );

  // 小尺寸图像同步计算仅需数毫秒，避免无谓的 Isolate 启动与跨线程序列化开销；
  // 高分辨率拍照则在非 Web 端交由后台 Isolate 执行，确保界面流畅不掉帧。
  final useIsolate = !kIsWeb && srcWidth * srcHeight > 65536;
  final processed = useIsolate
      ? await compute(processRgbaPhoto, req)
      : processRgbaPhoto(req);

  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    processed.rgba,
    processed.width,
    processed.height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  final outImage = await completer.future;
  try {
    final pngData = await outImage.toByteData(format: ui.ImageByteFormat.png);
    if (pngData == null) return sourceBytes;
    return _asTightUint8List(pngData);
  } finally {
    outImage.dispose();
  }
}
