import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../storage_names.dart';
import 'app_updater_stub.dart'
    if (dart.library.io) 'app_updater_io.dart'
    as updater_io;

/// GitHub Releases 官方更新清单地址。
const githubReleaseManifestUrl =
    'https://github.com/coffe01-10/Mecard/releases/latest/download/latest.json';

/// 默认内置 GitHub Releases 更新清单地址；编译期仍可通过
/// `--dart-define=MECARD_UPDATE_URL=...` 覆盖。
const defaultUpdateManifestUrl = String.fromEnvironment(
  'MECARD_UPDATE_URL',
  defaultValue: githubReleaseManifestUrl,
);

/// 单个架构对应的安装包信息。
class UpdateArtifact {
  const UpdateArtifact({
    required this.abi,
    required this.url,
    this.sha256,
    this.size,
  });

  final String abi;
  final Uri url;
  final String? sha256;
  final int? size;
}

/// 静态托管目录中的 `latest.json` 版本清单。
class UpdateManifest {
  const UpdateManifest({
    required this.version,
    required this.displayVersion,
    required this.build,
    required this.notes,
    required this.downloads,
    this.publishedAt,
    this.fallbackUrl,
  });

  final String version;
  final String displayVersion;
  final int build;
  final String notes;
  final Map<String, UpdateArtifact> downloads;
  final String? publishedAt;
  final Uri? fallbackUrl;

  factory UpdateManifest.fromJson(Map<String, dynamic> json, Uri manifestUri) {
    final version = (json['version'] as String?)?.trim() ?? '';
    if (version.isEmpty) {
      throw const FormatException('更新清单缺少 version 字段');
    }
    final displayVersion = (json['displayVersion'] as String?)?.trim();
    final buildValue = json['build'];
    final build = switch (buildValue) {
      final int v => v,
      final num v => v.toInt(),
      final String s => int.tryParse(s.trim()) ?? 0,
      _ => 0,
    };
    final notes = (json['notes'] as String?)?.trim() ?? '';
    final publishedAt = (json['publishedAt'] as String?)?.trim();
    final rawDownloads = json['downloads'];
    final downloads = <String, UpdateArtifact>{};
    if (rawDownloads is Map) {
      for (final entry in rawDownloads.entries) {
        final abi = entry.key.toString().trim();
        if (abi.isEmpty) continue;
        final value = entry.value;
        if (value is String && value.trim().isNotEmpty) {
          downloads[abi] = UpdateArtifact(
            abi: abi,
            url: _resolveArtifactUri(manifestUri, value.trim()),
          );
        } else if (value is Map) {
          final rawUrl = (value['url'] as String?)?.trim() ?? '';
          if (rawUrl.isEmpty) continue;
          final rawSize = value['size'];
          downloads[abi] = UpdateArtifact(
            abi: abi,
            url: _resolveArtifactUri(manifestUri, rawUrl),
            sha256: (value['sha256'] as String?)?.trim(),
            size: rawSize is num ? rawSize.toInt() : null,
          );
        }
      }
    }
    final rawFallback =
        (json['url'] as String?)?.trim() ??
        (json['pageUrl'] as String?)?.trim();
    final fallbackUrl = rawFallback != null && rawFallback.isNotEmpty
        ? _resolveArtifactUri(manifestUri, rawFallback)
        : null;
    if (downloads.isEmpty && fallbackUrl != null) {
      downloads['universal'] = UpdateArtifact(
        abi: 'universal',
        url: fallbackUrl,
      );
    }
    return UpdateManifest(
      version: version,
      displayVersion: (displayVersion != null && displayVersion.isNotEmpty)
          ? displayVersion
          : version,
      build: build,
      notes: notes,
      downloads: downloads,
      publishedAt: publishedAt,
      fallbackUrl: fallbackUrl,
    );
  }
}

/// 一次检查更新的结果。
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.manifest,
    required this.hasUpdate,
    required this.artifact,
  });

  final UpdateManifest manifest;
  final bool hasUpdate;
  final UpdateArtifact? artifact;
}

Uri _resolveArtifactUri(Uri manifestUri, String raw) {
  final resolved = manifestUri.resolve(raw);
  if (resolved.scheme != 'http' && resolved.scheme != 'https') {
    throw FormatException('不支持的下载协议：${resolved.scheme}');
  }
  return resolved;
}

/// 规范化用户输入的更新源地址：支持直接填静态目录（自动补全 `latest.json`）或完整 JSON 地址。
Uri normalizeUpdateManifestUri(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('请先填写更新源地址');
  }
  final parsed = Uri.tryParse(trimmed);
  if (parsed == null ||
      (parsed.scheme != 'http' && parsed.scheme != 'https') ||
      parsed.host.isEmpty) {
    throw const FormatException('请输入以 http:// 或 https:// 开头的有效地址');
  }
  final path = parsed.path;
  if (path.isEmpty || path == '/') {
    return parsed.replace(path: '/latest.json');
  }
  if (path.endsWith('/')) {
    return parsed.replace(path: '${path}latest.json');
  }
  final lastSegment = parsed.pathSegments.isEmpty
      ? ''
      : parsed.pathSegments.last;
  if (!lastSegment.contains('.')) {
    return parsed.replace(path: '$path/latest.json');
  }
  return parsed;
}

/// 判断远程版本是否高于本地版本。优先比对递增的 build 号，缺失时回退到语义版本号。
bool isRemoteVersionNewer({
  required String currentVersion,
  required int currentBuild,
  required String remoteVersion,
  required int remoteBuild,
}) {
  if (remoteBuild > 0 && currentBuild > 0 && remoteBuild != currentBuild) {
    return remoteBuild > currentBuild;
  }
  return compareSemanticVersions(remoteVersion, currentVersion) > 0;
}

/// 比较点分版本号（如 `1.0.12` 与 `1.0.11`），兼容 `v` 前缀。
int compareSemanticVersions(String a, String b) {
  List<int> parse(String raw) {
    final clean = raw
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first;
    final core = clean.split('-').first;
    return core.split('.').map((part) => int.tryParse(part) ?? 0).toList();
  }

  final left = parse(a);
  final right = parse(b);
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    if (l != r) return l.compareTo(r);
  }
  return 0;
}

/// 根据设备支持的 ABI 优先级匹配对应安装包，未命中时回退到通用包。
UpdateArtifact? pickUpdateArtifact(UpdateManifest manifest, List<String> abis) {
  for (final abi in abis) {
    final hit = manifest.downloads[abi];
    if (hit != null) return hit;
  }
  for (final fallbackKey in const ['universal', 'android', 'apk']) {
    final hit = manifest.downloads[fallbackKey];
    if (hit != null) return hit;
  }
  if (abis.isEmpty && manifest.downloads.length == 1) {
    return manifest.downloads.values.first;
  }
  return null;
}

/// 应用内更新服务，支持 GitHub Releases 清单检查、校验与 Android 原生安装。
class AppUpdateService {
  AppUpdateService({
    http.Client Function()? clientFactory,
    Future<List<String>> Function()? deviceAbis,
    Future<bool> Function()? canInstallPackages,
    Future<void> Function()? openInstallPermissionSettings,
    Future<void> Function(String apkPath)? installApk,
    Future<String> Function({
      required Uri uri,
      required String fileName,
      required http.Client client,
      String? expectedSha256,
      int? expectedSize,
      void Function(int received, int? total)? onProgress,
      bool Function()? isCancelled,
    })?
    downloader,
    bool? inAppInstallSupported,
    String? currentVersion,
    int? currentBuild,
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _deviceAbis = deviceAbis ?? _nativeDeviceAbis,
       _canInstallPackages = canInstallPackages ?? _nativeCanInstallPackages,
       _openInstallPermissionSettings =
           openInstallPermissionSettings ?? _nativeOpenInstallSettings,
       _installApk = installApk ?? _nativeInstallApk,
       _downloader = downloader ?? updater_io.downloadApkToCache,
       inAppInstallSupported =
           inAppInstallSupported ??
           (!kIsWeb && defaultTargetPlatform == TargetPlatform.android),
       currentVersion = currentVersion ?? appVersion,
       currentBuild = currentBuild ?? (int.tryParse(appBuild) ?? 0);

  /// 供组件测试注入的全局覆盖实例；生产环境为默认实例。
  static AppUpdateService instance = AppUpdateService();

  static const _channel = MethodChannel('mecard/app_updater');

  final http.Client Function() _clientFactory;
  final Future<List<String>> Function() _deviceAbis;
  final Future<bool> Function() _canInstallPackages;
  final Future<void> Function() _openInstallPermissionSettings;
  final Future<void> Function(String apkPath) _installApk;
  final Future<String> Function({
    required Uri uri,
    required String fileName,
    required http.Client client,
    String? expectedSha256,
    int? expectedSize,
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
  })
  _downloader;

  final bool inAppInstallSupported;
  final String currentVersion;
  final int currentBuild;

  static Future<List<String>> _nativeDeviceAbis() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const [];
    }
    final raw = await _channel.invokeListMethod<String>('deviceAbis');
    return raw ?? const [];
  }

  static Future<bool> _nativeCanInstallPackages() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    return (await _channel.invokeMethod<bool>('canInstallPackages')) ?? false;
  }

  static Future<void> _nativeOpenInstallSettings() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    await _channel.invokeMethod<void>('openInstallPermissionSettings');
  }

  static Future<void> _nativeInstallApk(String apkPath) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      throw UnsupportedError('仅 Android 支持应用内拉起安装包');
    }
    await _channel.invokeMethod<void>('installApk', {'path': apkPath});
  }

  /// 获取生效的更新源地址（固定使用内置 GitHub Releases 清单或编译期覆盖地址）。
  static String effectiveUrl() => defaultUpdateManifestUrl.trim();

  /// 拉取并解析远程 `latest.json`，比对版本并匹配当前设备架构的安装包。
  Future<UpdateCheckResult> check([String? rawUrl]) async {
    final uri = normalizeUpdateManifestUri(rawUrl ?? effectiveUrl());
    final client = _clientFactory();
    try {
      final response = await client
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'Cache-Control': 'no-cache',
            },
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('获取更新信息失败（HTTP ${response.statusCode}）');
      }
      final body = utf8.decode(response.bodyBytes);
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('更新清单格式无效，应为 JSON 对象');
      }
      final manifest = UpdateManifest.fromJson(decoded, uri);
      final hasUpdate = isRemoteVersionNewer(
        currentVersion: currentVersion,
        currentBuild: currentBuild,
        remoteVersion: manifest.version,
        remoteBuild: manifest.build,
      );
      final abis = await _deviceAbis();
      final artifact = pickUpdateArtifact(manifest, abis);
      return UpdateCheckResult(
        manifest: manifest,
        hasUpdate: hasUpdate,
        artifact: artifact,
      );
    } finally {
      client.close();
    }
  }

  /// 流式下载 APK 到应用缓存目录并校验 SHA-256。
  Future<String> download({
    required UpdateManifest manifest,
    required UpdateArtifact artifact,
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final client = _clientFactory();
    try {
      final fileName = 'mecard-${manifest.version}-${artifact.abi}.apk';
      return await _downloader(
        uri: artifact.url,
        fileName: fileName,
        client: client,
        expectedSha256: artifact.sha256,
        expectedSize: artifact.size,
        onProgress: onProgress,
        isCancelled: isCancelled,
      );
    } finally {
      client.close();
    }
  }

  Future<bool> canInstallPackages() => _canInstallPackages();

  Future<void> openInstallPermissionSettings() =>
      _openInstallPermissionSettings();

  Future<void> installApk(String apkPath) => _installApk(apkPath);
}
