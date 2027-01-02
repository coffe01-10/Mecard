import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/app_updater.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/ui/app.dart';

void main() {
  test('更新源默认指向 GitHub Releases 且目录自动补全、相对 APK 路径与架构匹配正确', () {
    expect(
      AppUpdateService.effectiveUrl(),
      'https://github.com/coffe01-10/Mecard/releases/latest/download/latest.json',
    );
    expect(
      normalizeUpdateManifestUri('https://nas.example.com/mecard').toString(),
      'https://nas.example.com/mecard/latest.json',
    );
    expect(
      normalizeUpdateManifestUri('http://192.168.1.10:8080/').toString(),
      'http://192.168.1.10:8080/latest.json',
    );
    expect(
      normalizeUpdateManifestUri(
        'https://github.com/coffe01-10/Mecard/releases/latest/download/latest.json',
      ).toString(),
      'https://github.com/coffe01-10/Mecard/releases/latest/download/latest.json',
    );
    expect(
      () => normalizeUpdateManifestUri('ftp://nas.example.com/mecard'),
      throwsFormatException,
    );

    final manifestUri = Uri.parse(
      'https://github.com/coffe01-10/Mecard/releases/latest/download/latest.json',
    );
    final manifest = UpdateManifest.fromJson({
      'version': '1.0.25',
      'displayVersion': '1.25',
      'build': 26,
      'notes': '同步发布 Android 与 iOS 1.0.25',
      'downloads': {
        'arm64-v8a': {
          'url': 'mecard-1.0.25-arm64-v8a.apk',
          'sha256': 'abc123',
          'size': 30561202,
        },
        'armeabi-v7a': 'mecard-1.0.25-armeabi-v7a.apk',
      },
    }, manifestUri);

    expect(
      pickUpdateArtifact(manifest, const ['arm64-v8a', 'armeabi-v7a'])?.url,
      Uri.parse(
        'https://github.com/coffe01-10/Mecard/releases/latest/download/mecard-1.0.25-arm64-v8a.apk',
      ),
    );
    expect(
      pickUpdateArtifact(manifest, const ['armeabi-v7a'])?.url,
      Uri.parse(
        'https://github.com/coffe01-10/Mecard/releases/latest/download/mecard-1.0.25-armeabi-v7a.apk',
      ),
    );
    final armOnly = UpdateManifest.fromJson({
      'version': '1.0.25',
      'downloads': {'arm64-v8a': 'arm64.apk'},
    }, manifestUri);
    expect(pickUpdateArtifact(armOnly, const ['x86_64']), isNull);
    expect(pickUpdateArtifact(armOnly, const ['arm64-v8a'])?.abi, 'arm64-v8a');
    expect(pickUpdateArtifact(armOnly, const [])?.abi, 'arm64-v8a');
    final universal = UpdateManifest.fromJson({
      'version': '1.0.25',
      'downloads': {'universal': 'universal.apk', 'arm64-v8a': 'arm64.apk'},
    }, manifestUri);
    expect(pickUpdateArtifact(universal, const ['x86_64'])?.abi, 'universal');
    expect(
      isRemoteVersionNewer(
        currentVersion: '1.0.24',
        currentBuild: 25,
        remoteVersion: '1.0.24',
        remoteBuild: 26,
      ),
      isTrue,
    );
    expect(
      isRemoteVersionNewer(
        currentVersion: '1.0.24',
        currentBuild: 25,
        remoteVersion: '1.0.24',
        remoteBuild: 25,
      ),
      isFalse,
    );
  });

  testWidgets('关于页移除更新源配置入口并固定从 GitHub 源检查更新、下载与拉起安装', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final payload = utf8.encode('fake-apk-bytes');
    final digest = sha256.convert(payload).toString();
    var installPermissionGranted = false;
    var openedSettings = false;
    String? installedPath;

    final previous = AppUpdateService.instance;
    addTearDown(() => AppUpdateService.instance = previous);
    AppUpdateService.instance = AppUpdateService(
      inAppInstallSupported: true,
      currentVersion: '1.0.24',
      currentBuild: 25,
      deviceAbis: () async => const ['arm64-v8a', 'armeabi-v7a'],
      canInstallPackages: () async => installPermissionGranted,
      openInstallPermissionSettings: () async {
        openedSettings = true;
        installPermissionGranted = true;
      },
      installApk: (path) async => installedPath = path,
      downloader:
          ({
            required uri,
            required fileName,
            required client,
            expectedSha256,
            expectedSize,
            onProgress,
            isCancelled,
          }) async {
            expect(
              uri.toString(),
              'https://github.com/coffe01-10/Mecard/releases/latest/download/mecard-1.0.25-arm64-v8a.apk',
            );
            expect(expectedSha256, digest);
            onProgress?.call(payload.length ~/ 2, payload.length);
            onProgress?.call(payload.length, payload.length);
            return '${Directory.systemTemp.path}/$fileName';
          },
      clientFactory: () => MockClient((request) async {
        expect(
          request.url.toString(),
          'https://github.com/coffe01-10/Mecard/releases/latest/download/latest.json',
        );
        return http.Response(
          jsonEncode({
            'version': '1.0.25',
            'displayVersion': '1.25',
            'build': 26,
            'notes': '支持 GitHub Releases 应用内更新',
            'downloads': {
              'arm64-v8a': {
                'url': 'mecard-1.0.25-arm64-v8a.apk',
                'sha256': digest,
                'size': payload.length,
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );

    final db = AppDatabase(NativeDatabase.memory());
    final store = AppStore(db, loadOfficialDecks: false);
    await store.initialize(legacy: {});
    // 即使旧数据残留过自定义源地址，检查更新仍应固定使用 GitHub 官方更新源。
    store.updatePreferences(
      (p) => p.updateManifestUrl = 'http://1.15.121.33/mecard',
    );
    addTearDown(() async {
      store.dispose();
      await db.close();
    });

    await tester.pumpWidget(MecardApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('关于'), 150);
    await tester.pumpAndSettle();
    await tester.tap(find.text('关于'));
    await tester.pumpAndSettle();

    expect(find.text('更新源'), findsNothing);
    expect(find.text('未配置（离线模式）'), findsNothing);
    expect(find.text('协议与政策'), findsOneWidget);
    expect(find.text('开源许可'), findsOneWidget);

    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.textContaining('发现新版本 v1.25'), findsOneWidget);
    expect(find.text('支持 GitHub Releases 应用内更新'), findsOneWidget);

    await tester.tap(find.text('下载并安装'));
    await tester.pumpAndSettle();
    expect(find.text('安装包已下载并校验通过'), findsOneWidget);
    await tester.tap(find.text('前往授权'));
    await tester.pumpAndSettle();
    expect(openedSettings, isTrue);

    await tester.tap(find.text('立即安装'));
    await tester.pumpAndSettle();
    expect(installedPath, endsWith('mecard-1.0.25-arm64-v8a.apk'));
    expect(tester.takeException(), isNull);
  });
}
