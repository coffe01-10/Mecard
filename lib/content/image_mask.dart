import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

/// 单个图片遮挡区域，采用 0~1 归一化坐标（以图片真实显示区域为基准）。
class ImageMaskRect {
  const ImageMaskRect({
    required this.group,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  /// 遮挡分组编号（正整数字符串，如 '1'、'2'），同组遮挡一起切换显示/隐藏。
  final String group;

  /// 左上角归一化横纵坐标与归一化宽高，取值范围 [0, 1]。
  final double x, y, width, height;

  /// 按最小尺寸与画布边界钳制遮挡区域，避免越界或退化为不可点击的极小矩形。
  factory ImageMaskRect.clamped({
    required String group,
    required double x,
    required double y,
    required double width,
    required double height,
    double minSize = 0.02,
  }) {
    final normalizedGroup = normalizeMaskGroup(group);
    final safeMin = minSize.isFinite
        ? minSize.clamp(0.001, 1.0).toDouble()
        : 0.02;
    final safeW = width.isFinite ? width : safeMin;
    final safeH = height.isFinite ? height : safeMin;
    final safeX = x.isFinite ? x : 0.0;
    final safeY = y.isFinite ? y : 0.0;
    final w = safeW.clamp(safeMin, 1.0).toDouble();
    final h = safeH.clamp(safeMin, 1.0).toDouble();
    final left = safeX.clamp(0.0, math.max(0.0, 1.0 - w)).toDouble();
    final top = safeY.clamp(0.0, math.max(0.0, 1.0 - h)).toDouble();
    return ImageMaskRect(
      group: normalizedGroup,
      x: left,
      y: top,
      width: w,
      height: h,
    );
  }

  /// 将归一化坐标映射为指定画布尺寸下的像素矩形。
  Rect toRect(Size size) => Rect.fromLTWH(
    x * size.width,
    y * size.height,
    width * size.width,
    height * size.height,
  );

  ImageMaskRect copyWith({
    String? group,
    double? x,
    double? y,
    double? width,
    double? height,
  }) => ImageMaskRect(
    group: group ?? this.group,
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
  );

  /// 编码为 `组号:x,y,w,h`（坐标固定保留 4 位小数）。
  String encode() =>
      '${normalizeMaskGroup(group)}:${_fmt(x)},${_fmt(y)},${_fmt(width)},${_fmt(height)}';

  static String _fmt(double v) => v.clamp(0.0, 1.0).toStringAsFixed(4);

  @override
  bool operator ==(Object other) =>
      other is ImageMaskRect &&
      other.group == group &&
      (other.x - x).abs() < 1e-6 &&
      (other.y - y).abs() < 1e-6 &&
      (other.width - width).abs() < 1e-6 &&
      (other.height - height).abs() < 1e-6;

  @override
  int get hashCode => Object.hash(
    group,
    (x * 10000).round(),
    (y * 10000).round(),
    (width * 10000).round(),
    (height * 10000).round(),
  );

  @override
  String toString() => 'ImageMaskRect(${encode()})';
}

/// 一张图片及其全部遮挡框的完整数据。
class ImageMaskData {
  const ImageMaskData({required this.mediaId, required this.rects});

  final String mediaId;
  final List<ImageMaskRect> rects;

  /// 按出现顺序去重后的全部组号。
  List<String> get groups => {for (final r in rects) r.group}.toList();

  /// 序列化为卡片纯文本语法；清空全部遮罩时自动还原为 `[Pic#ID/<mediaId>#]`。
  String toMarkup() => rects.isEmpty
      ? '[Pic#ID/$mediaId#]'
      : '[Mask#ID/$mediaId#${encodeImageMaskRects(rects)}]';

  /// 解析 `[Mask#ID/<mediaId>#<body>]` 中的参数与正文。
  static ({ImageMaskData? data, String? error}) parse({
    required List<String> params,
    required String body,
  }) {
    String? mediaId;
    for (final p in params) {
      if (p.startsWith('ID/') && p.length > 3) {
        mediaId = p.substring(3).trim();
        break;
      }
    }
    if (mediaId == null || mediaId.isEmpty) {
      return (data: null, error: '图片遮挡缺少有效的图片编号（ID/...），已保留原文');
    }
    final parsed = parseImageMaskRects(body);
    if (parsed.error != null) {
      return (data: null, error: parsed.error);
    }
    return (
      data: ImageMaskData(mediaId: mediaId, rects: parsed.rects),
      error: null,
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is! ImageMaskData ||
        other.mediaId != mediaId ||
        other.rects.length != rects.length) {
      return false;
    }
    for (var i = 0; i < rects.length; i++) {
      if (other.rects[i] != rects[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(mediaId, Object.hashAll(rects));
}

/// 规范化遮挡组号：非正整数统一回退为 `'1'`。
String normalizeMaskGroup(String raw) {
  final parsed = int.tryParse(raw.trim());
  return parsed != null && parsed > 0 ? '$parsed' : '1';
}

/// 将遮罩矩形列表编码为 `1:x,y,w,h;2:x,y,w,h`。
String encodeImageMaskRects(Iterable<ImageMaskRect> rects) =>
    rects.map((r) => r.encode()).join(';');

/// 解析遮罩矩形列表，要求每项为 `组号:x,y,w,h` 且坐标位于归一化范围 `[0, 1]`。
({List<ImageMaskRect> rects, String? error}) parseImageMaskRects(String body) {
  final trimmed = body.trim();
  if (trimmed.isEmpty) {
    return (rects: const [], error: '图片遮挡缺少遮罩坐标，已保留原文');
  }
  final segments = trimmed.split(';');
  final rects = <ImageMaskRect>[];
  for (final rawSegment in segments) {
    final segment = rawSegment.trim();
    if (segment.isEmpty) continue;
    final colon = segment.indexOf(':');
    if (colon <= 0 || colon == segment.length - 1) {
      return (rects: const [], error: '图片遮挡格式应为“组号:x,y,w,h”，已保留原文');
    }
    final groupNum = int.tryParse(segment.substring(0, colon).trim());
    if (groupNum == null || groupNum <= 0) {
      return (rects: const [], error: '图片遮挡组号应为正整数，已保留原文');
    }
    final parts = segment.substring(colon + 1).split(',');
    if (parts.length != 4) {
      return (rects: const [], error: '图片遮挡每个区域须包含 x,y,w,h 四个坐标，已保留原文');
    }
    final x = double.tryParse(parts[0].trim());
    final y = double.tryParse(parts[1].trim());
    final w = double.tryParse(parts[2].trim());
    final h = double.tryParse(parts[3].trim());
    if (x == null ||
        y == null ||
        w == null ||
        h == null ||
        !x.isFinite ||
        !y.isFinite ||
        !w.isFinite ||
        !h.isFinite) {
      return (rects: const [], error: '图片遮挡坐标必须是有效数字，已保留原文');
    }
    // 允许 4 位小数舍入造成的极小误差（如 1.0001），明显越界则视为格式异常。
    const eps = 1e-3;
    if (x < -eps ||
        y < -eps ||
        w <= 0 ||
        h <= 0 ||
        x > 1 + eps ||
        y > 1 + eps ||
        x + w > 1 + eps ||
        y + h > 1 + eps) {
      return (rects: const [], error: '图片遮挡坐标超出 0~1 范围，已保留原文');
    }
    final clampedX = x.clamp(0.0, 1.0);
    final clampedY = y.clamp(0.0, 1.0);
    final clampedW = math.min(w, 1.0 - clampedX);
    final clampedH = math.min(h, 1.0 - clampedY);
    if (clampedW <= 0 || clampedH <= 0) {
      return (rects: const [], error: '图片遮挡宽高必须大于 0，已保留原文');
    }
    rects.add(
      ImageMaskRect(
        group: '$groupNum',
        x: clampedX,
        y: clampedY,
        width: clampedW,
        height: clampedH,
      ),
    );
  }
  if (rects.isEmpty) {
    return (rects: const [], error: '图片遮挡缺少遮罩坐标，已保留原文');
  }
  return (rects: List.unmodifiable(rects), error: null);
}

final _probedImageSizeCache = Expando<Object>('_probedImageSize');
const _probedSizeMiss = Object();

/// 快速从 PNG / JPEG / GIF / WebP / BMP 二进制头读取图片像素尺寸（含 JPEG EXIF 方向矫正）。
/// 首帧即可拿到精确宽高比，避免遮挡框等待异步解码时跳动；并通过弱引用 Expando 缓存结果。
Size? probeImageSize(Uint8List bytes) {
  final cached = _probedImageSizeCache[bytes];
  if (cached != null) {
    return identical(cached, _probedSizeMiss) ? null : cached as Size;
  }
  final parsed = _probeImageSizeUncached(bytes);
  _probedImageSizeCache[bytes] = parsed ?? _probedSizeMiss;
  return parsed;
}

Size? _probeImageSizeUncached(Uint8List bytes) {
  if (bytes.length < 10) return null;
  final data = ByteData.sublistView(bytes);

  // PNG: 8 字节签名 + IHDR (宽高位于偏移 16 和 20，大端 32 位)
  if (bytes.length >= 24 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    final w = data.getUint32(16, Endian.big);
    final h = data.getUint32(20, Endian.big);
    if (w > 0 && h > 0) return Size(w.toDouble(), h.toDouble());
  }

  // GIF: GIF87a / GIF89a (宽高位于偏移 6 和 8，小端 16 位)
  if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) {
    final w = data.getUint16(6, Endian.little);
    final h = data.getUint16(8, Endian.little);
    if (w > 0 && h > 0) return Size(w.toDouble(), h.toDouble());
  }

  // BMP: 'BM' (宽高位于偏移 18 和 22，小端 32 位，高度可能为负表示自上而下)
  if (bytes.length >= 26 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
    final w = data.getInt32(18, Endian.little).abs();
    final h = data.getInt32(22, Endian.little).abs();
    if (w > 0 && h > 0) return Size(w.toDouble(), h.toDouble());
  }

  // WebP: RIFF....WEBP (VP8 / VP8L / VP8X)，直接字节比对避免 sublist 与 String 分配
  if (bytes.length >= 30 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50 &&
      bytes[12] == 0x56 &&
      bytes[13] == 0x50 &&
      bytes[14] == 0x38) {
    final kind = bytes[15];
    if (kind == 0x58) {
      // 'VP8X'
      final w = 1 + (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16));
      final h = 1 + (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16));
      if (w > 0 && h > 0) return Size(w.toDouble(), h.toDouble());
    } else if (kind == 0x20) {
      // 'VP8 '
      final w = data.getUint16(26, Endian.little) & 0x3FFF;
      final h = data.getUint16(28, Endian.little) & 0x3FFF;
      if (w > 0 && h > 0) return Size(w.toDouble(), h.toDouble());
    } else if (kind == 0x4C) {
      // 'VP8L'
      final bits = data.getUint32(21, Endian.little);
      final w = (bits & 0x3FFF) + 1;
      final h = ((bits >> 14) & 0x3FFF) + 1;
      if (w > 0 && h > 0) return Size(w.toDouble(), h.toDouble());
    }
  }

  // JPEG: 扫描 APP1 (EXIF Orientation) 与 SOF 段，避免竖拍照片首帧被误判为横图。
  if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
    var i = 2;
    int? sofW;
    int? sofH;
    int? exifOrientation;
    while (i + 4 < bytes.length) {
      if (bytes[i] != 0xFF) {
        i++;
        continue;
      }
      while (i < bytes.length && bytes[i] == 0xFF) {
        i++;
      }
      if (i >= bytes.length) break;
      final marker = bytes[i++];
      if (marker == 0xD9 || marker == 0xDA) break;
      if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) continue;
      if (i + 2 > bytes.length) break;
      final length = data.getUint16(i, Endian.big);
      if (length < 2 || i + length > bytes.length) break;
      final segmentEnd = i + length;
      if (marker == 0xE1 && exifOrientation == null) {
        exifOrientation = _readJpegExifOrientation(
          bytes,
          data,
          i + 2,
          segmentEnd,
        );
      }
      final isSof =
          marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 &&
          marker != 0xC8 &&
          marker != 0xCC;
      if (isSof && sofW == null && length >= 7) {
        final h = data.getUint16(i + 3, Endian.big);
        final w = data.getUint16(i + 5, Endian.big);
        if (w > 0 && h > 0) {
          sofW = w;
          sofH = h;
        }
      }
      if (sofW != null && exifOrientation != null) break;
      i = segmentEnd;
    }
    if (sofW != null && sofH != null) {
      final swapped =
          exifOrientation != null &&
          exifOrientation >= 5 &&
          exifOrientation <= 8;
      return swapped
          ? Size(sofH.toDouble(), sofW.toDouble())
          : Size(sofW.toDouble(), sofH.toDouble());
    }
  }

  return null;
}

/// 解析 JPEG APP1 段中的 EXIF Orientation (Tag 0x0112)，未找到或损坏时返回 null。
int? _readJpegExifOrientation(
  Uint8List bytes,
  ByteData data,
  int start,
  int end,
) {
  // EXIF 头 6 字节 ("Exif\0\0") + TIFF 头至少 8 字节
  if (start + 14 > end) return null;
  if (bytes[start] != 0x45 ||
      bytes[start + 1] != 0x78 ||
      bytes[start + 2] != 0x69 ||
      bytes[start + 3] != 0x66 ||
      bytes[start + 4] != 0x00 ||
      bytes[start + 5] != 0x00) {
    return null;
  }
  final tiff = start + 6;
  final Endian endian;
  if (bytes[tiff] == 0x49 && bytes[tiff + 1] == 0x49) {
    endian = Endian.little;
  } else if (bytes[tiff] == 0x4D && bytes[tiff + 1] == 0x4D) {
    endian = Endian.big;
  } else {
    return null;
  }
  if (data.getUint16(tiff + 2, endian) != 0x002A) return null;
  final ifdOffset = data.getUint32(tiff + 4, endian);
  final ifd = tiff + ifdOffset;
  if (ifd < tiff || ifd + 2 > end) return null;
  final count = math.min(data.getUint16(ifd, endian), 256);
  for (var k = 0; k < count; k++) {
    final entry = ifd + 2 + k * 12;
    if (entry + 12 > end) break;
    final tag = data.getUint16(entry, endian);
    if (tag == 0x0112) {
      final type = data.getUint16(entry + 2, endian);
      final valueCount = data.getUint32(entry + 4, endian);
      if (type == 3 && valueCount >= 1) {
        return data.getUint16(entry + 8, endian);
      }
      return null;
    }
  }
  return null;
}
