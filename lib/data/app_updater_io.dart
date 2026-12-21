import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// 将远程 APK 流式下载到应用缓存目录下的 updates/，边下载边计算 SHA-256。
Future<String> downloadApkToCache({
  required Uri uri,
  required String fileName,
  required http.Client client,
  String? expectedSha256,
  int? expectedSize,
  void Function(int received, int? total)? onProgress,
  bool Function()? isCancelled,
}) async {
  final tempDir = await getTemporaryDirectory();
  final updatesDir = Directory(p.join(tempDir.path, 'updates'));
  await updatesDir.create(recursive: true);

  final safeName = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final target = File(p.join(updatesDir.path, safeName));
  final partial = File('${target.path}.part');
  if (await partial.exists()) await partial.delete();

  final request = http.Request('GET', uri);
  final response = await client
      .send(request)
      .timeout(const Duration(seconds: 25));
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw HttpException('下载失败（HTTP ${response.statusCode}）', uri: uri);
  }

  final total = response.contentLength ?? expectedSize;
  final sink = partial.openWrite();
  final digestSink = _DigestSink();
  final hasher = sha256.startChunkedConversion(digestSink);
  var received = 0;

  try {
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 30),
    )) {
      if (isCancelled?.call() == true) {
        throw const _DownloadCancelled();
      }
      sink.add(chunk);
      hasher.add(chunk);
      received += chunk.length;
      onProgress?.call(received, total);
    }
    await sink.flush();
    await sink.close();
    hasher.close();
  } catch (_) {
    await sink.close();
    if (await partial.exists()) await partial.delete();
    rethrow;
  }

  if (received == 0) {
    if (await partial.exists()) await partial.delete();
    throw const FormatException('下载的安装包为空');
  }
  if (expectedSize != null && expectedSize > 0 && received != expectedSize) {
    if (await partial.exists()) await partial.delete();
    throw const FormatException('安装包大小与清单不一致，请重新下载');
  }

  final actualSha256 = digestSink.value?.toString().toLowerCase();
  final wantedSha256 = expectedSha256?.trim().toLowerCase();
  if (wantedSha256 != null &&
      wantedSha256.isNotEmpty &&
      actualSha256 != wantedSha256) {
    if (await partial.exists()) await partial.delete();
    throw const FormatException('安装包校验失败（SHA-256 不一致），请重新下载');
  }

  if (await target.exists()) await target.delete();
  await partial.rename(target.path);

  // 清理历史残留的旧版安装包，避免占用缓存空间。
  await for (final entity in updatesDir.list()) {
    if (entity is File && entity.path != target.path) {
      try {
        await entity.delete();
      } catch (_) {}
    }
  }
  return target.path;
}

class _DownloadCancelled implements Exception {
  const _DownloadCancelled();

  @override
  String toString() => '已取消下载';
}
