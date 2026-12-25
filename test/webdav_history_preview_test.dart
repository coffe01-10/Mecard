import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/diagnostics.dart';
import 'package:mecard/data/webdav.dart';
import 'package:mecard/data/webdav_sync.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/domain/recall_grade.dart';
import 'package:mecard/storage_names.dart';
import 'package:mecard/ui/app.dart';
import 'package:mecard/ui/glass/dialog.dart';

import 'support/ui_test_harness.dart';

const _config = WebDavConfig(
  address: 'https://dav.example.com/dav/',
  username: '测试账户',
  password: '测试服务器密码',
);
const _syncRoot = '/dav/mecard/sync/';

class _MemoryWebDav {
  final directories = {'/dav/'};
  final files = <String, Uint8List>{};
  final methods = <String>[];
  Future<void> Function(http.Request)? beforeRequest;

  MockClient httpClient() => MockClient((request) async {
    final path = request.url.path;
    methods.add(request.method);
    await beforeRequest?.call(request);
    switch (request.method) {
      case 'MKCOL':
        directories.add(path);
        return http.Response('', 201);
      case 'PUT':
        if (request.headers['if-none-match'] == '*' &&
            files.containsKey(path)) {
          return http.Response('', 412);
        }
        files[path] = Uint8List.fromList(request.bodyBytes);
        return http.Response('', 201);
      case 'GET':
        final bytes = files[path];
        return bytes == null
            ? http.Response('', 404)
            : http.Response.bytes(bytes, 200);
      case 'PROPFIND':
        if (!directories.contains(path)) return http.Response('', 404);
        final children = request.headers['depth'] == '1'
            ? files.keys.where(
                (file) =>
                    file.startsWith(path) &&
                    !file.substring(path.length).contains('/'),
              )
            : const <String>[];
        return http.Response(
          '<multistatus xmlns="DAV:">'
          '${children.map((child) => '<response><href>$child</href></response>').join()}'
          '</multistatus>',
          207,
          headers: {'content-type': 'application/xml; charset=utf-8'},
        );
      default:
        fail('收到意外的 WebDAV 请求：${request.method}');
    }
  });

  WebDavClient client([WebDavConfig config = _config]) {
    final client = WebDavClient(config, client: httpClient());
    addTearDown(client.close);
    return client;
  }

  Map<String, Object> snapshot() => {
    '目录': directories.toList()..sort(),
    '文件': files.map((key, bytes) => MapEntry(key, bytes.toList())),
  };
}

Future<AppStore> _openStore() async {
  final harness = UiStoreHarness();
  addTearDown(harness.close);
  return harness.openDefault();
}

Future<Map<String, Object>> _databaseSnapshot(AppStore store) async => {
  for (final table in [
    'decks',
    'cards',
    'card_decks',
    'card_links',
    'reviews',
    'practice_activity',
    'deleted_entities',
    'media',
    'settings',
  ])
    table: await store.db.rows('SELECT * FROM $table'),
  '写入计数': (await store.db.rows('SELECT total_changes() AS count')).single,
};

Future<void> _putCard(
  AppStore store,
  String id,
  String source,
  DateTime at, {
  String deckId = 'common',
  bool active = false,
}) => store.putCard(
  StudyCard(
    id: id,
    deckId: deckId,
    source: '$source\n---\n答案',
    plan: active ? 'active' : 'library',
    enrolledAt: at,
    createdAt: at,
    updatedAt: at,
  ),
  touchUpdatedAt: false,
);

void main() {
  test('超过 180 天的删除标记在连续两次同步中挡住离线设备的旧卡', () async {
    final store = await _openStore();
    final server = _MemoryWebDav();
    final client = server.client();
    final created = DateTime(2024, 1, 1);
    await store.putDeck(
      DeckData(id: 'common', name: '共享牌组', updatedAt: created),
    );
    await _putCard(store, 'removed', '离线设备的旧卡', created);
    final stale = await WebDavSyncService.readLocalSnapshot(store);
    await store.deleteCards(['removed']);
    final deleted = await WebDavSyncService.readLocalSnapshot(store);
    final deletedAt = deleted.tombstones['card:removed']!;
    final now = DateTime.fromMillisecondsSinceEpoch(deletedAt)
        .add(const Duration(days: 181));

    await client.connect();
    await client.ensureSubdirectory(['sync', 'devices']);
    server.files['${_syncRoot}state.json.gz'] =
        WebDavSyncService.encodeSnapshot(deleted);
    server.files['${_syncRoot}devices/dev_offline.json.gz'] =
        WebDavSyncService.encodeSnapshot(stale);

    for (var day = 0; day < 2; day++) {
      await WebDavSyncService.sync(
        store,
        client,
        at: now.add(Duration(days: day)),
      );
      expect(await store.card('removed'), isNull);
    }
    final merged = WebDavSyncService.decodeSnapshot(
      server.files['${_syncRoot}state.json.gz']!,
    );
    expect(merged.cards, isNot(contains('removed')));
    expect(merged.tombstones['card:removed'], deletedAt);
  });

  test('预览、同步异常、历史和诊断日志对凭据脱敏', () async {
    final store = await _openStore();
    final config = _config.copyWith(
      e2eeEnabled: true,
      e2eePassphrase: '仅供测试的加密口令',
      autoSyncAfterStudy: true,
    );
    final basic = base64Encode(
      utf8.encode('${config.username}:${config.password}'),
    );
    const bearer = 'fake-bearer-token';
    const responseBody = '不应对外展示的原始响应';
    final rawError = WebDavException(
      '$responseBody\n'
      '{"username":"${config.username}","password":"${config.password}"}\n'
      'e2eePassphrase=${config.e2eePassphrase}\n'
      'Authorization: Basic $basic\n'
      'Bearer $bearer',
    );
    MockClient failingTransport() => MockClient((_) async => throw rawError);
    final client = WebDavClient(config, client: failingTransport());
    addTearDown(client.close);
    final log = DiagnosticLog.instance;
    log.start();
    addTearDown(() {
      log.stop();
      log.clear();
    });

    final safeError = isA<WebDavException>().having(
      (error) => error.toString(),
      '安全提示',
      '同步失败，请检查连接与远端同步数据',
    );
    await expectLater(
      WebDavSyncService.previewSync(store, client),
      throwsA(safeError),
    );
    await expectLater(
      WebDavSyncService.sync(store, client),
      throwsA(safeError),
    );

    await store.setSetting(
      AppStore.webDavSetting,
      jsonEncode(config.toPublicJson()),
    );
    await store.writeWebDavPassword(config.password);
    await store.writeWebDavE2eePassphrase(config.e2eePassphrase);
    await http.runWithClient(() async {
      expect(
        await WebDavSyncService.tryAutoSync(store, trigger: 'study'),
        isNull,
      );
    }, failingTransport);
    final history = (await store.setting(WebDavSyncService.historySettingKey))!;
    final autoSyncLog = log.report;
    expect(autoSyncLog, contains('WebDAV 自动同步(study)'));
    expect(autoSyncLog, isNot(contains(responseBody)));
    expect(history, isNot(contains(responseBody)));

    log.error('凭据脱敏测试', rawError, StackTrace.empty);
    log.event('凭据脱敏测试', '{"Authorization": "Basic $basic"}');
    log.event('凭据脱敏测试', 'Basic $basic');
    expect(log.report, contains('[已隐藏]'));
    for (final secret in [
      config.username,
      config.password,
      config.e2eePassphrase,
      basic,
      bearer,
    ]) {
      expect(history, isNot(contains(secret)));
      expect(log.report, isNot(contains(secret)));
    }
  });

  test('增量预览和正式同步只上传卡片和自定义模板使用的媒体', () async {
    final store = await _openStore();
    final server = _MemoryWebDav();
    final client = server.client();
    final now = DateTime.now();
    final draft = await store.addMedia(
      '未保存.png',
      onePixelPng,
      id: 'editor-draft',
    );
    expect(await store.media(draft), isNotNull);
    final emptyPreview = await WebDavSyncService.previewSync(
      store,
      client,
      at: now,
    );
    expect(emptyPreview.pushed.count(WebDavSyncChange.media), 0);
    await client.connect();
    expect(
      (await WebDavSyncService.sync(store, client, at: now)).uploadedMedia,
      0,
    );

    final attached = await store.addMedia(
      '已保存.png',
      onePixelPng,
      id: 'saved-card',
    );
    final template = await store.addMedia(
      '模板.png',
      onePixelPng,
      id: 'saved-template',
    );
    await store.saveCustomCardTemplate(
      name: '带图模板',
      content: '模板 ![](media:$template)\n---\n答案',
    );
    await store.putDeck(DeckData(id: 'common', name: '本机牌组', updatedAt: now));
    await _putCard(store, 'saved', '已保存卡片 ![](media:$attached)', now);
    final preview = await WebDavSyncService.previewSync(store, client, at: now);
    expect(preview.pushed.count(WebDavSyncChange.media), 2);
    final report = await WebDavSyncService.sync(store, client, at: now);
    expect(report.uploadedMedia, 2);
    expect(
      await client.listRelativeNames(['sync', 'media']),
      unorderedEquals([attached, template]),
    );
  });

  test('明文或篡改的远端媒体在加密同步发布设备槽前被拒绝', () async {
    final local = await _openStore();
    final remote = await _openStore();
    final server = _MemoryWebDav();
    final client = server.client(
      _config.copyWith(e2eeEnabled: true, e2eePassphrase: '媒体测试口令'),
    );
    final now = DateTime.now();
    final media = await remote.addMedia(
      '云端图.png',
      onePixelPng,
      id: 'encrypted-media',
    );
    await remote.putDeck(DeckData(id: 'common', name: '云端牌组', updatedAt: now));
    await _putCard(remote, 'cloud-card', '云端卡片 ![](media:$media)', now);
    await client.connect();
    await WebDavSyncService.sync(remote, client, at: now);
    final mediaPath = '${_syncRoot}media/$media';
    final altered = Uint8List.fromList(server.files[mediaPath]!);
    altered[altered.length - 1] ^= 1;

    for (final (bytes, message) in [
      (onePixelPng, '拒绝读取未加密的远端数据'),
      (altered, '远端数据已被篡改'),
    ]) {
      server.files[mediaPath] = bytes;
      final before = server.snapshot();
      final preview = await WebDavSyncService.previewSync(
        local,
        client,
        at: now,
      );
      expect(preview.pulled.count(WebDavSyncChange.media), 1);
      expect(server.snapshot(), before);
      server.methods.clear();
      await expectLater(
        WebDavSyncService.sync(local, client, at: now),
        throwsA(
          isA<WebDavException>().having(
            (error) => error.message,
            '提示',
            contains(message),
          ),
        ),
      );
      expect(server.snapshot(), before);
      expect(server.methods, isNot(contains('PUT')));
      expect(await local.card('cloud-card'), isNull);
      expect(await local.setting(AppStore.webDavLastSyncSetting), isNull);
    }
  });

  test('不同目录的预览确认等待旧目录同步，再执行确认的目标', () async {
    final store = await _openStore();
    final remote = await _openStore();
    final server = _MemoryWebDav();
    final oldClient = server.client(_config.copyWith(folder: 'old'));
    final newClient = server.client(_config.copyWith(folder: 'new'));
    final now = DateTime.now();
    await remote.putDeck(DeckData(id: 'common', name: '新目录牌组', updatedAt: now));
    await _putCard(remote, 'new-directory-card', '新目录的卡片', now);
    await oldClient.connect();
    await newClient.connect();
    await WebDavSyncService.sync(remote, newClient, at: now);
    final preview = await WebDavSyncService.previewSync(
      store,
      newClient,
      at: now,
    );
    expect(preview.pulled.count(WebDavSyncChange.addedCards), 1);

    final oldEntered = Completer<void>();
    final releaseOld = Completer<void>();
    final newRequests = <String>[];
    server.beforeRequest = (request) async {
      final path = request.url.path;
      if (path.startsWith('/dav/new/')) newRequests.add(path);
      if (path == '/dav/old/sync/state.json.gz' &&
          request.method == 'GET' &&
          !oldEntered.isCompleted) {
        oldEntered.complete();
        await releaseOld.future;
      }
    };
    final oldSync = WebDavSyncService.sync(
      store,
      oldClient,
      at: now,
      trigger: 'launch',
    );
    await oldEntered.future;
    final sameSync = WebDavSyncService.sync(store, oldClient, at: now);
    final confirmed = WebDavSyncService.sync(
      store,
      newClient,
      at: now,
      trigger: 'preview_confirmed',
    );
    await Future<void>.delayed(Duration.zero);
    final requestsBeforeRelease = newRequests.toList();
    releaseOld.complete();

    final [oldReport, sameReport, newReport] = await Future.wait([
      oldSync,
      sameSync,
      confirmed,
    ]);
    expect(requestsBeforeRelease, isEmpty);
    expect(sameReport, same(oldReport));
    expect(oldReport.addedCards, 0);
    expect(newReport.addedCards, 1);
    expect(await store.card('new-directory-card'), isNotNull);
    expect(newRequests, isNotEmpty);
    expect(
      (await WebDavSyncService.loadSyncHistory(store))
          .map((entry) => entry.trigger),
      orderedEquals(['preview_confirmed', 'launch']),
    );
  });

  test('恢复 WebDAV 全量快照保留本机历史并忽略备份包中的同名设置', () async {
    final store = await _openStore();
    final remote = await _openStore();
    final client = _MemoryWebDav().client();
    final now = DateTime.now();
    await client.connect();
    await WebDavSyncService.sync(store, client, at: now);
    final historyBefore = (await store.setting(
      WebDavSyncService.historySettingKey,
    ))!;
    expect(await WebDavSyncService.loadSyncHistory(store), hasLength(1));

    await remote.putDeck(DeckData(id: 'common', name: '恢复的牌组', updatedAt: now));
    await _putCard(remote, 'restored', '来自全量快照的卡片', now);
    await WebDavSyncService.appendSyncHistory(
      remote,
      WebDavSyncHistoryEntry(
        id: '远端的历史记录',
        timestamp: now,
        trigger: 'launch',
        success: true,
        durationMs: 3,
      ),
    );
    await client.upload(
      '过滤历史的快照.zip',
      await WebDavSyncService.backupForWebDav(remote),
    );
    await client.upload('仍含历史的旧版快照.zip', await remote.backup());
    final backups = await client.listBackups();
    expect(backups, hasLength(2));
    for (final file in backups) {
      const key = WebDavSyncService.historySettingKey;
      await store.restore(await client.download(file));
      expect(await store.card('restored'), isNotNull);
      expect(await store.setting(key), historyBefore);
    }
  });

  test('预览使用实际合并口径并且只读，错误口令明确提示', () async {
    final local = await _openStore();
    final remote = await _openStore();
    final server = _MemoryWebDav();
    final config = _config.copyWith(
      e2eeEnabled: true,
      e2eePassphrase: '正确的测试口令',
    );
    final client = server.client(config);
    final now = DateTime.now();
    final baseline = now.subtract(const Duration(days: 2));
    final edited = now.subtract(const Duration(days: 1));

    await local.putDeck(
      DeckData(id: 'common', name: '共享牌组', updatedAt: baseline),
    );
    await _putCard(local, 'edited', '旧卡面', baseline);
    await _putCard(local, 'deleted', '待删除的卡', baseline);
    final emptyLocal = await _databaseSnapshot(local);
    final emptyRemote = server.snapshot();
    final initial = await WebDavSyncService.previewSync(
      local,
      client,
      at: baseline,
    );
    expect(initial.remoteReachable, isTrue);
    expect(initial.isFirstRemoteInit, isTrue);
    expect(initial.pushed.count(WebDavSyncChange.addedCards), 2);
    expect(initial.pulled.hasChanges, isFalse);
    expect(await _databaseSnapshot(local), emptyLocal);
    expect(server.snapshot(), emptyRemote);
    expect(server.methods, everyElement(anyOf('GET', 'PROPFIND')));

    await client.connect();
    await WebDavSyncService.sync(local, client, at: baseline);
    await WebDavSyncService.sync(remote, client, at: baseline);
    await WebDavSyncService.clearSyncHistory(local);

    final old = (await local.card('edited'))!;
    await local.putCard(
      old.withValues({
        'source': '编辑后的卡面\n---\n答案',
        'updatedAt': edited.toIso8601String(),
      }),
      touchUpdatedAt: false,
    );
    await local.deleteCards(['deleted']);
    final localMedia = await local.addMedia(
      '本地图.png',
      Uint8List.fromList([1, 2]),
      id: 'local-media',
    );
    await _putCard(local, 'local-new', '本机新增 ![](media:$localMedia)', edited);

    await remote.putDeck(
      DeckData(id: 'cloud', name: '云端新牌组', updatedAt: edited),
    );
    final remoteMedia = await remote.addMedia(
      '云端图.png',
      Uint8List.fromList([3, 4]),
      id: 'cloud-media',
    );
    await _putCard(
      remote,
      'remote-new',
      '云端新增 ![](media:$remoteMedia)',
      edited,
      deckId: 'cloud',
      active: true,
    );
    await remote.prepareSession(at: now);
    expect(
      await remote.grade(
        RecallGrade.know,
        elapsedMs: 120,
        at: now,
        deckId: 'cloud',
      ),
      isTrue,
    );
    await WebDavSyncService.sync(remote, client, at: now);

    final localBefore = await _databaseSnapshot(local);
    final remoteBefore = server.snapshot();
    server.methods.clear();
    final preview = await WebDavSyncService.previewSync(local, client, at: now);
    expect(preview.remoteReachable, isTrue);
    expect(preview.isFirstRemoteInit, isFalse);
    expect(preview.hasChanges, isTrue);
    expect(preview.remoteDeviceCount, 1);
    expect(preview.pulled.count(WebDavSyncChange.addedDecks), 1);
    expect(preview.pulled.count(WebDavSyncChange.addedCards), 1);
    expect(preview.pulled.count(WebDavSyncChange.addedReviews), 1);
    expect(preview.pulled.count(WebDavSyncChange.media), 1);
    expect(preview.pushed.count(WebDavSyncChange.addedCards), 1);
    expect(preview.pushed.count(WebDavSyncChange.updatedCards), 1);
    expect(preview.pushed.count(WebDavSyncChange.deletedCards), 1);
    expect(preview.pushed.count(WebDavSyncChange.deletionMarks), 1);
    expect(preview.pushed.count(WebDavSyncChange.media), 1);
    expect(preview.sampleChanges.join(' '), contains('云端新牌组'));
    expect(preview.sampleChanges.join(' '), contains('编辑后的卡面'));
    expect(preview.sampleChanges.length, lessThanOrEqualTo(5));

    final wrongClient = server.client(
      config.copyWith(e2eePassphrase: '错误的测试口令'),
    );
    await expectLater(
      WebDavSyncService.previewSync(local, wrongClient, at: now),
      throwsA(
        isA<WebDavException>().having(
          (e) => e.message,
          '提示',
          contains('加密口令错误'),
        ),
      ),
    );
    expect(await _databaseSnapshot(local), localBefore);
    expect(server.snapshot(), remoteBefore);
    expect(server.methods, everyElement(anyOf('GET', 'PROPFIND')));
    expect(await WebDavSyncService.loadSyncHistory(local), isEmpty);

    final report = await WebDavSyncService.sync(
      local,
      client,
      at: now,
      trigger: 'preview_confirmed',
    );
    expect(report.pulled!.details, orderedEquals(preview.pulled.details));
    expect(report.pushed!.details, orderedEquals(preview.pushed.details));
    expect(
      (await WebDavSyncService.loadSyncHistory(local)).single.triggerLabel,
      '预览后同步',
    );
  });

  test('同步历史记录结果与耗时，脱敏、裁剪且只保存在本机', () async {
    final store = await _openStore();
    final server = _MemoryWebDav();
    final client = server.client();
    final now = DateTime.now();
    await client.connect();
    await store.putDeck(DeckData(id: 'common', name: '本机牌组', updatedAt: now));
    await _putCard(store, 'one', '只有本机的卡片', now);
    final report = await WebDavSyncService.sync(store, client);
    final success = (await WebDavSyncService.loadSyncHistory(store)).single;
    expect(success.success, isTrue);
    expect(success.timestamp.isUtc, isTrue);
    expect(success.triggerLabel, '手动同步');
    expect(success.durationMs, greaterThanOrEqualTo(0));
    expect(success.pushed!.count(WebDavSyncChange.addedCards), 1);
    expect(success.summary, report.summary());
    expect(success.summary, contains('新增卡片 1 张'));

    final config = _config.copyWith(
      e2eeEnabled: true,
      e2eePassphrase: '不可写入历史的口令',
    );
    final failingClient = WebDavClient(
      config,
      client: MockClient((_) async {
        throw http.ClientException(
          '${config.username} ${config.password} ${config.e2eePassphrase}',
        );
      }),
    );
    addTearDown(failingClient.close);
    await expectLater(
      WebDavSyncService.sync(store, failingClient, trigger: 'study'),
      throwsA(isA<WebDavException>()),
    );
    final entries = await WebDavSyncService.loadSyncHistory(store);
    expect(entries, hasLength(2));
    final failure = entries.first;
    expect(failure.success, isFalse);
    expect(failure.triggerLabel, '学完自动同步');
    expect(failure.durationMs, greaterThanOrEqualTo(0));
    expect(failure.errorMessage, contains('网络请求失败'));
    final stored = (await store.setting(WebDavSyncService.historySettingKey))!;
    for (final secret in [
      config.username,
      config.password,
      config.e2eePassphrase,
    ]) {
      expect(stored, isNot(contains(secret)));
    }

    final unchanged = await WebDavSyncService.previewSync(store, client);
    expect(unchanged.remoteReachable, isTrue);
    expect(unchanged.hasChanges, isFalse);
    await WebDavSyncService.sync(store, client);
    for (final bytes in server.files.values) {
      expect(
        utf8.decode(GZipDecoder().decodeBytes(bytes)),
        isNot(contains(WebDavSyncService.historySettingKey)),
      );
    }
    final media = Uint8List.fromList([9, 8, 7]);
    final mediaId = await store.addMedia('备份图片.png', media, id: 'backup-media');
    final backup = ZipDecoder().decodeBytes(
      await WebDavSyncService.backupForWebDav(store),
    );
    final manifest = utf8.decode(backup.findFile(backupEntryName)!.content);
    expect(manifest, isNot(contains(WebDavSyncService.historySettingKey)));
    expect(manifest, contains('本机牌组'));
    expect(backup.findFile('media/$mediaId')!.content, orderedEquals(media));

    final newest = (await WebDavSyncService.loadSyncHistory(store)).first;
    final seedAt = newest.timestamp.add(const Duration(seconds: 1));
    for (var i = 0; i < 35; i++) {
      await WebDavSyncService.appendSyncHistory(
        store,
        WebDavSyncHistoryEntry(
          id: '记录-$i',
          timestamp: seedAt.add(Duration(seconds: i)),
          trigger: 'auto',
          success: true,
          durationMs: i,
        ),
      );
    }
    final recent = await WebDavSyncService.loadSyncHistory(store);
    expect(recent, hasLength(30));
    expect(recent.first.id, '记录-34');
    expect(recent.last.id, '记录-5');
    for (final malformed in ['{', '[{}]']) {
      await store.setSetting(WebDavSyncService.historySettingKey, malformed);
      expect(await WebDavSyncService.loadSyncHistory(store), isEmpty);
    }
    await WebDavSyncService.clearSyncHistory(store);
    expect(await store.setting(WebDavSyncService.historySettingKey), isNull);
  });

  for (final size in [const Size(360, 640), const Size(320, 568)]) {
    testWidgets(
      'WebDAV 在 ${size.width.toInt()}×${size.height.toInt()} 大字号下可预览、确认和清空',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: size.width == 320);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );

        final store = await _openStore();
        final server = _MemoryWebDav();
        final now = DateTime.now();
        await store.putDeck(
          DeckData(id: 'common', name: '窄屏预览牌组', updatedAt: now),
        );
        await _putCard(store, 'one', '用于同步预览的卡片', now);
        await store.setSetting(
          AppStore.webDavSetting,
          jsonEncode(_config.copyWith(autoSyncAfterStudy: true).toPublicJson()),
        );
        await store.setSetting(
          AppStore.webDavLastSyncSetting,
          DateTime(2024, 1, 2, 3, 4).toIso8601String(),
        );
        for (var i = 0; i < 4; i++) {
          await WebDavSyncService.appendSyncHistory(
            store,
            WebDavSyncHistoryEntry(
              id: '历史-$i',
              timestamp: now,
              trigger: i == 0 ? 'launch' : 'manual',
              success: true,
              durationMs: i + 10,
            ),
          );
        }

        Future<void> tapVisible(Finder finder) async {
          await centerInView(tester, finder);
          await tester.tap(finder);
          await tester.pump();
          for (var i = 0; i < 120; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await tester.pump();
            if (find.byType(ProgressIndicator).evaluate().isEmpty) {
              break;
            }
          }
          await tester.pumpAndSettle();
        }

        await http.runWithClient(() async {
          await tester.pumpWidget(MecardApp(store: store));
          await tester.pumpAndSettle();
          await tester.tap(find.text('设置').last);
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(find.text('资料与备份'), 120);
          await tapVisible(find.text('资料与备份'));
          await tapVisible(find.text('WebDAV 备份'));
          expect(find.text('同步历史'), findsOneWidget);
          expect(find.text('启动自动同步'), findsNothing);
          await tapVisible(find.text('展开全部（4 条）'));
          expect(find.text('启动自动同步'), findsOneWidget);
          await tapVisible(find.text('收起'));

          await tapVisible(find.text('连接并刷新'));
          expect(find.text('立即同步'), findsOneWidget);
          final oldSyncTime = find.text('上次增量同步：2024-01-02 03:04');
          expect(oldSyncTime, findsOneWidget);
          final previewButton = find.text('预览变更');
          final dialog = find.byType(GlassAlertDialog);
          Finder dialogButton(String label) =>
              find.descendant(of: dialog, matching: find.text(label));

          await tapVisible(previewButton);
          expect(find.text('同步变更预览'), findsOneWidget);
          expect(find.text('将从云端拉取'), findsOneWidget);
          expect(find.text('将上传至云端'), findsOneWidget);
          expect(find.text('新增卡片 1 张'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tapVisible(dialogButton('取消'));
          expect(await WebDavSyncService.loadSyncHistory(store), hasLength(4));

          expect(
            await WebDavSyncService.tryAutoSync(store, trigger: 'study'),
            isNotNull,
          );
          await tester.pumpAndSettle();
          final persisted = (await store.setting(
            AppStore.webDavLastSyncSetting,
          ))!;
          final timeLabel = persisted.substring(0, 16).replaceFirst('T', ' ');
          expect(oldSyncTime, findsNothing);
          expect(find.text('上次增量同步：$timeLabel'), findsOneWidget);
          expect(find.text('学完自动同步'), findsOneWidget);

          await tapVisible(previewButton);
          await tapVisible(dialogButton('确认并立即同步'));
          expect(find.text('预览后同步'), findsOneWidget);
          expect(
            (await WebDavSyncService.loadSyncHistory(store)).first.trigger,
            'preview_confirmed',
          );

          final clear = find.text('清空记录');
          await tapVisible(clear);
          expect(find.text('清空同步历史？'), findsOneWidget);
          await tapVisible(dialogButton('清空记录'));
          expect(find.text('暂无同步记录'), findsOneWidget);
          expect(await WebDavSyncService.loadSyncHistory(store), isEmpty);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }, server.httpClient);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
}
