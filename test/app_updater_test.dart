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
  test('更新源目录自动补全 latest.json 并解析相对 APK 路径与架构匹配', () {
    expect(
      normalizeUpdateManifestUri('https://nas.example.com/mecard').toString(),
      'https://nas.example.com/mecard/latest.json',
    );
    expect(
      normalizeUpdateManifestUri('http://192.168.1.10:8080/').toString(),
      'http://192.168.1.10:8080/latest.json',
    );
    expect(
      normalizeUpdateManifestUri('https://nas.example.com/mecard/custom.json')
          .toString(),
      'https://nas.example.com/mecard/custom.json',
    );
    expect(
      () => normalizeUpdateManifestUri('ftp://nas.example.com/mecard'),
      throwsFormatException,
    );

    final manifestUri = Uri.parse('https://nas.example.com/mecard/latest.json');
    final manifest = UpdateManifest.fromJson({
      'version': '1.0.12',
      'displayVersion': '1.12',
      'build': 13,
      'notes': '修复液态玻璃边框',
      'downloads': {
        'arm64-v8a': {
          'url': 'mecard-1.0.12-arm64-v8a.apk',
          'sha256': 'abc123',
          'size': 26000000,
        },
        'armeabi-v7a': 'mecard-1.0.12-armeabi-v7a.apk',
      },
    }, manifestUri);

    expect(
      pickUpdateArtifact(manifest, const ['arm64-v8a', 'armeabi-v7a'])?.url,
      Uri.parse('https://nas.example.com/mecard/mecard-1.0.12-arm64-v8a.apk'),
    );
    expect(
      pickUpdateArtifact(manifest, const ['armeabi-v7a'])?.url,
      Uri.parse('https://nas.example.com/mecard/mecard-1.0.12-armeabi-v7a.apk'),
    );
    final armOnly = UpdateManifest.fromJson({
      'version': '1.0.12',
      'downloads': {'arm64-v8a': 'arm64.apk'},
    }, manifestUri);
    expect(pickUpdateArtifact(armOnly, const ['x86_64']), isNull);
    expect(pickUpdateArtifact(armOnly, const ['arm64-v8a'])?.abi, 'arm64-v8a');
    expect(pickUpdateArtifact(armOnly, const [])?.abi, 'arm64-v8a');
    final universal = UpdateManifest.fromJson({
      'version': '1.0.12',
      'downloads': {'universal': 'universal.apk', 'arm64-v8a': 'arm64.apk'},
    }, manifestUri);
    expect(pickUpdateArtifact(universal, const ['x86_64'])?.abi, 'universal');
    expect(
      isRemoteVersionNewer(
        currentVersion: '1.0.11',
        currentBuild: 12,
        remoteVersion: '1.0.11',
        remoteBuild: 13,
      ),
      isTrue,
    );
    expect(
      isRemoteVersionNewer(
        currentVersion: '1.0.11',
        currentBuild: 12,
        remoteVersion: '1.0.11',
        remoteBuild: 12,
      ),
      isFalse,
    );
  });

  testWidgets('关于页支持配置自托管更新源、检查更新、应用内下载与拉起安装', (tester) async {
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
      currentVersion: '1.0.11',
      currentBuild: 12,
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
            expect(expectedSha256, digest);
            onProgress?.call(payload.length ~/ 2, payload.length);
            onProgress?.call(payload.length, payload.length);
            return '${Directory.systemTemp.path}/$fileName';
          },
      clientFactory: () => MockClient((request) async {
        expect(
          request.url.toString(),
          'https://nas.example.com/mecard/latest.json',
        );
        return http.Response(
          jsonEncode({
            'version': '1.0.12',
            'displayVersion': '1.12',
            'build': 13,
            'notes': '支持自有服务器应用内更新',
            'downloads': {
              'arm64-v8a': {
                'url': 'mecard-1.0.12-arm64-v8a.apk',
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

    expect(find.text('未配置（离线模式）'), findsOneWidget);
    final updateSourceRow = tester.getRect(
      find.ancestor(of: find.text('更新源'), matching: find.byType(ListTile)),
    );
    final policiesRow = tester.getRect(
      find.ancestor(of: find.text('协议与政策'), matching: find.byType(ListTile)),
    );
    expect(
      updateSourceRow.height,
      moreOrLessEquals(policiesRow.height, epsilon: 1.0),
      reason: '更新源条目应与同卡片内其他单行条目高度一致',
    );
    await tester.tap(find.text('更新源'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(EditableText),
      'https://nas.example.com/mecard',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.text('nas.example.com'), findsOneWidget);
    expect(
      store.preferences.updateManifestUrl,
      'https://nas.example.com/mecard',
    );
    final savedJson = await store.setting('preferences');
    expect(
      savedJson,
      contains('https://nas.example.com/mecard'),
      reason: '保存更新源后必须持久化写入 SQLite',
    );

    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.textContaining('发现新版本 v1.12'), findsOneWidget);
    expect(find.text('支持自有服务器应用内更新'), findsOneWidget);

    await tester.tap(find.text('下载并安装'));
    await tester.pumpAndSettle();
    expect(find.text('安装包已下载并校验通过'), findsOneWidget);
    await tester.tap(find.text('前往授权'));
    await tester.pumpAndSettle();
    expect(openedSettings, isTrue);

    await tester.tap(find.text('立即安装'));
    await tester.pumpAndSettle();
    expect(installedPath, endsWith('mecard-1.0.12-arm64-v8a.apk'));
    expect(tester.takeException(), isNull);
  });
}
