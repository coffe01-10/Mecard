import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/data/secure_credentials.dart';
import 'package:mecard/data/webdav.dart';
import 'package:mecard/data/webdav_sync.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/domain/recall_grade.dart';

void main() {
  test('WebDAV 创建目录、解析命名空间，上传下载完整备份后能在新库恢复', () async {
    const config = WebDavConfig(
      address: 'https://dav.example.com/dav/',
      username: 'user',
      password: 'test-password',
      folder: '备份/mecard',
    );
    final directories = {'/dav/'};
    final files = <Uri, List<int>>{};
    final client = WebDavClient(
      config,
      client: MockClient((request) async {
        expect(
          request.headers['Authorization'],
          'Basic ${base64Encode(utf8.encode('user:test-password'))}',
        );
        if (request.method == 'MKCOL') {
          directories.add(request.url.path);
          return http.Response('', 201);
        }
        if (request.method == 'PUT') {
          files[request.url] = request.bodyBytes;
          return http.Response('', 201);
        }
        if (request.method == 'GET') {
          return http.Response.bytes(files[request.url]!, 200);
        }
        expect(request.method, 'PROPFIND');
        if (!directories.contains(request.url.path)) {
          return http.Response('', 404);
        }
        if (request.headers['Depth'] == '0') return http.Response('', 207);
        return http.Response(
          '''<multistatus xmlns="DAV:">
        <response><href>${config.directory}</href><propstat><prop><resourcetype><collection/></resourcetype></prop></propstat></response>
        ${files.entries.map((e) => '<response><href>${e.key}</href><propstat><prop><getcontentlength>${e.value.length}</getcontentlength><getlastmodified>Fri, 23 Oct 2026 00:00:00 GMT</getlastmodified></prop><status>HTTP/1.1 200 OK</status></propstat></response>').join()}
        <response><href>https://other.example.com/private.zip</href></response>
      </multistatus>''',
          207,
          headers: {'content-type': 'application/xml; charset=utf-8'},
        );
      }),
    );
    final source = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    final restored = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    try {
      await source.initialize(legacy: {});
      await source.putDeck(DeckData(id: 'd', name: '远端备份'));
      await source.putCard(
        StudyCard(id: 'c', deckId: 'd', source: '问题\n---\n答案'),
      );
      await client.connect();
      expect(directories.length, 3);
      expect(await client.listBackups(), isEmpty);
      await client.upload('资料 & 图片.zip', await source.backup());
      final backup = (await client.listBackups()).single;
      expect(backup.name, '资料 & 图片.zip');
      expect(backup.bytes, greaterThan(0));
      await restored.initialize(legacy: {});
      await restored.restore(await client.download(backup));
      expect((await restored.cards(deckId: 'd')).single.source, '问题\n---\n答案');
    } finally {
      client.close();
      source.dispose();
      restored.dispose();
      await source.db.close();
      await restored.db.close();
    }
  });

  test('错误的加密口令不会上传设备快照或中断其他设备同步', () async {
    final files = <String, Uint8List>{};
    var writes = 0;
    Completer<void>? firstReadBarrier;
    var initialDeviceReads = 0;
    WebDavClient makeClient(String passphrase) => WebDavClient(
      WebDavConfig(
        address: 'https://dav.example.com/dav/',
        username: 'user',
        password: 'test-password',
        e2eeEnabled: true,
        e2eePassphrase: passphrase,
      ),
      client: MockClient((request) async {
        final path = request.url.path;
        switch (request.method) {
          case 'PUT':
            if (request.headers['If-None-Match'] == '*' &&
                files.containsKey(path)) {
              return http.Response('', 412);
            }
            writes++;
            files[path] = request.bodyBytes;
            return http.Response('', 201, headers: {'etag': '"state"'});
          case 'GET':
            final bytes = files[path];
            return bytes == null
                ? http.Response('', 404)
                : http.Response.bytes(bytes, 200, headers: {'etag': '"state"'});
          case 'MKCOL':
            return http.Response('', 201);
          case 'PROPFIND':
            final children = files.keys.where(
              (file) =>
                  file.startsWith(path) &&
                  !file.substring(path.length).contains('/'),
            );
            final entries = children
                .map(
                  (file) =>
                      '<response><href>$file</href><status>HTTP/1.1 200 OK</status></response>',
                )
                .join();
            final barrier = firstReadBarrier;
            if (barrier != null &&
                path.endsWith('/devices/') &&
                !barrier.isCompleted) {
              if (++initialDeviceReads == 2) barrier.complete();
              await barrier.future;
            }
            return http.Response(
              '<multistatus xmlns="DAV:">$entries</multistatus>',
              207,
            );
          default:
            throw StateError('Unexpected WebDAV method: ${request.method}');
        }
      }),
    );

    Future<AppStore> open() async {
      final store = AppStore(
        AppDatabase(NativeDatabase.memory()),
        loadOfficialDecks: false,
      );
      addTearDown(() async {
        store.dispose();
        await store.db.close();
      });
      await store.initialize(legacy: {});
      return store;
    }

    final first = await open();
    final second = await open();
    final correct = makeClient('test-correct');
    final incorrect = makeClient('test-incorrect');
    addTearDown(correct.close);
    addTearDown(incorrect.close);

    await WebDavSyncService.sync(first, correct);
    for (final peerOnly in [false, true]) {
      if (peerOnly) {
        files.removeWhere((path, _) => path.endsWith('/state.json.gz'));
      }
      final before = writes;
      await expectLater(
        WebDavSyncService.sync(second, incorrect),
        throwsA(isA<WebDavException>()),
      );
      expect(writes, before);
    }
    expect(await second.setting(AppStore.webDavLastSyncSetting), isNull);
    await expectLater(WebDavSyncService.sync(first, correct), completes);

    // 让不同口令的两台设备同时看到空目录。先选定远端加密状态，输家不能发布设备槽。
    files.clear();
    firstReadBarrier = Completer<void>();
    Future<bool> attempt(AppStore store, WebDavClient client) async {
      try {
        await WebDavSyncService.sync(store, client);
        return true;
      } on WebDavException {
        return false;
      }
    }

    final results = await Future.wait([
      attempt(first, correct),
      attempt(second, incorrect),
    ]);
    expect(results.where((ok) => ok), hasLength(1));
    expect(
      files.keys.where((path) => path.contains('/devices/')),
      hasLength(1),
    );
    expect(
      results.first
          ? await attempt(first, correct)
          : await attempt(second, incorrect),
      isTrue,
    );
  });

  test('WebDAV 重放只从重置后的第一次评分建立记忆状态', () {
    final oldReview = DateTime(2026, 12, 1, 12);
    final reset = DateTime(2026, 12, 2, 12);
    final nextReview = DateTime(2026, 12, 3, 12);
    const model = Fsrs6();
    final oldState = model.review(null, RecallGrade.familiar, 0);
    final newState = model.review(null, RecallGrade.know, 0);
    final deck = DeckData(id: 'd', name: '牌组');
    final card = StudyCard(
      id: 'card',
      deckId: deck.id,
      source: '问题\n---\n答案',
      resetAt: reset,
      updatedAt: reset,
    );
    Map<String, dynamic> review(String id, DateTime time) => {
      'id': id,
      'card_id': card.id,
      'deck_id': deck.id,
      'reviewed_at': time.millisecondsSinceEpoch,
      'grade': RecallGrade.know.appCode,
      'kind': 'formal',
      'elapsed_ms': 1,
      'payload': jsonEncode({
        'interval_days': 2,
        'sr_state_before': oldState.toJsonString(),
      }),
    };
    SyncSnapshot snapshot(Map<String, Map<String, dynamic>> reviews) =>
        SyncSnapshot(
          updatedAt: reset.toIso8601String(),
          decks: {deck.id: deck},
          cards: {card.id: card},
          cardDecks: {
            card.id: {deck.id},
          },
          reviews: reviews,
          practiceActivity: {},
          tombstones: {},
          mediaIndex: {},
        );
    final old = review('old', oldReview);
    final fresh = review('fresh', nextReview);
    final result = mergeSyncSnapshots(
      snapshot({'old': old}),
      snapshot({'old': old, 'fresh': fresh}),
      now: nextReview,
    ).merged;
    expect(result.cards[card.id]!.state, newState.toJsonString());
    expect(result.cards[card.id]!.firstLearned, nextReview);
    expect(result.reviews, hasLength(2));
    expect(
      decodeObject(result.reviews['fresh']!['payload'])['interval_days'],
      0,
    );
  });

  test('WebDAV 认证失败显示可操作的错误', () async {
    final client = WebDavClient(
      const WebDavConfig(
        address: 'https://dav.example.com/',
        username: 'user',
        password: 'wrong',
      ),
      client: MockClient((_) async => http.Response('', 401)),
    );
    try {
      await expectLater(
        client.connect(),
        throwsA(
          isA<WebDavException>().having(
            (e) => e.message,
            'message',
            contains('认证失败'),
          ),
        ),
      );
    } finally {
      client.close();
    }
  });

  test('WebDAV 配置公开序列化不含明文密码，原生凭据库加密存储且可清理远端旧备份', () async {
    const config = WebDavConfig(
      address: 'https://dav.example.com/dav/',
      username: 'alice',
      password: 'super-secret-password',
      folder: 'mecard',
      keepCount: 2,
    );
    final pub = config.toPublicJson();
    expect(pub.containsKey('password'), isFalse);
    expect(pub['keepCount'], 2);

    // 验证 Windows DPAPI / 原生密钥库隔离目录加密落盘与读取删除
    final credDir = await Directory.systemTemp.createTemp('mecard_cred_');
    SecureCredentials.debugDirectoryProvider = () async => credDir;
    addTearDown(() async {
      SecureCredentials.debugDirectoryProvider = null;
      if (await credDir.exists()) await credDir.delete(recursive: true);
    });
    final stored = await SecureCredentials.write('test_webdav_pw', 'p@ss#1234');
    // Linux CI 等环境可能没有可用的 Secret Service，此时凭据仅驻留内存。
    if (!Platform.isLinux) expect(stored, isTrue);
    expect(await SecureCredentials.read('test_webdav_pw'), 'p@ss#1234');
    if (Platform.isWindows) {
      final files = credDir.listSync().whereType<File>().toList();
      expect(files, hasLength(1));
      final rawBytes = await files.single.readAsBytes();
      expect(String.fromCharCodes(rawBytes), isNot(contains('p@ss#1234')));
    }
    await SecureCredentials.delete('test_webdav_pw');
    expect(await SecureCredentials.read('test_webdav_pw'), isNull);

    // 验证远端备份按保留份数 pruneBackups 与单文件 delete
    final remoteFiles = <Uri, List<int>>{};
    final dirs = {'/dav/', '/dav/mecard/'};
    final client = WebDavClient(
      config,
      client: MockClient((request) async {
        switch (request.method) {
          case 'MKCOL':
            dirs.add(request.url.path);
            return http.Response('', 201);
          case 'PUT':
            remoteFiles[request.url] = request.bodyBytes;
            return http.Response('', 201);
          case 'DELETE':
            return remoteFiles.remove(request.url) == null
                ? http.Response('', 404)
                : http.Response('', 204);
          case 'PROPFIND':
            if (!dirs.contains(request.url.path)) return http.Response('', 404);
            if (request.headers['Depth'] == '0') return http.Response('', 207);
            return http.Response(
              '''<multistatus xmlns="DAV:">
                <response><href>${request.url}</href><propstat><prop><resourcetype><collection/></resourcetype></prop></propstat></response>
                ${remoteFiles.entries.map((e) => '<response><href>${e.key}</href><propstat><prop><getcontentlength>${e.value.length}</getcontentlength><getlastmodified>Fri, 23 Oct 2026 00:00:00 GMT</getlastmodified></prop><status>HTTP/1.1 200 OK</status></propstat></response>').join()}
              </multistatus>''',
              207,
              headers: {'content-type': 'application/xml; charset=utf-8'},
            );
          default:
            return http.Response('', 405);
        }
      }),
    );
    try {
      await client.upload('mecard-2026-10-01.zip', Uint8List.fromList([1]));
      await client.upload('mecard-2026-10-02.zip', Uint8List.fromList([2]));
      await client.upload('mecard-2026-10-03.zip', Uint8List.fromList([3]));
      await client.upload('mecard-2026-10-04.zip', Uint8List.fromList([4]));
      final pruned = await client.pruneBackups(2);
      expect(pruned, 2);
      final remaining = await client.listBackups();
      expect(remaining.map((b) => b.name), [
        'mecard-2026-10-04.zip',
        'mecard-2026-10-03.zip',
      ]);
      await client.delete(remaining.last);
      expect((await client.listBackups()).map((b) => b.name), [
        'mecard-2026-10-04.zip',
      ]);
    } finally {
      client.close();
    }
  });

  test('双设备无中心服务器 WebDAV 增量合并：并发复习重放、LWW 更新、墓碑删除与按需媒体同步', () async {
    const config = WebDavConfig(
      address: 'https://dav.example.com/dav/',
      username: 'user',
      password: 'pw',
      folder: 'mecard',
    );
    final dirs = <String>{'/dav/'};
    final files = <String, Uint8List>{};

    WebDavClient makeClient() => WebDavClient(
      config,
      client: MockClient((request) async {
        final path = request.url.path;
        switch (request.method) {
          case 'MKCOL':
            dirs.add(path);
            return http.Response('', 201);
          case 'PUT':
            files[path] = Uint8List.fromList(request.bodyBytes);
            return http.Response('', 201);
          case 'GET':
            final body = files[path];
            return body == null
                ? http.Response('', 404)
                : http.Response.bytes(body, 200);
          case 'DELETE':
            return files.remove(path) == null
                ? http.Response('', 404)
                : http.Response('', 204);
          case 'PROPFIND':
            if (!dirs.contains(path)) return http.Response('', 404);
            if (request.headers['Depth'] == '0') return http.Response('', 207);
            final directChildren = files.entries.where((e) {
              if (!e.key.startsWith(path) || e.key == path) return false;
              final rest = e.key.substring(path.length);
              return !rest.contains('/');
            });
            return http.Response(
              '''<multistatus xmlns="DAV:">
                <response><href>${request.url}</href><propstat><prop><resourcetype><collection/></resourcetype></prop></propstat></response>
                ${directChildren.map((e) => '<response><href>https://dav.example.com${e.key}</href><propstat><prop><getcontentlength>${e.value.length}</getcontentlength></prop><status>HTTP/1.1 200 OK</status></propstat></response>').join()}
              </multistatus>''',
              207,
              headers: {'content-type': 'application/xml; charset=utf-8'},
            );
          default:
            return http.Response('', 405);
        }
      }),
    );

    final desktop = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    final phone = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    final clientA = makeClient();
    final clientB = makeClient();
    addTearDown(() async {
      clientA.close();
      clientB.close();
      desktop.dispose();
      phone.dispose();
      await desktop.db.close();
      await phone.db.close();
    });

    final t0 = DateTime(2026, 11, 1, 9);
    final t1 = DateTime(2026, 11, 2, 10);
    final t2 = DateTime(2026, 11, 3, 11);

    await desktop.initialize(legacy: {});
    await phone.initialize(legacy: {});
    await desktop.putDeck(
      DeckData(id: 'd1', name: '双端牌组', targetRetention: 0.90, updatedAt: t0),
    );
    await desktop.putCard(
      StudyCard(
        id: 'c_shared',
        deckId: 'd1',
        source: '原题面\n---\n原答案',
        plan: 'active',
        enrolledAt: t0,
        createdAt: t0,
        updatedAt: t0,
      ),
    );
    await desktop.putCard(
      StudyCard(
        id: 'c_to_delete',
        deckId: 'd1',
        source: '将被删除的卡\n---\n答案',
        plan: 'active',
        enrolledAt: t0,
        createdAt: t0,
        updatedAt: t0,
      ),
    );

    // 1. 桌面首次推送，手机首次拉取，双端进入同一基线
    await WebDavSyncService.sync(desktop, clientA, at: t0);
    final firstPhonePull = await WebDavSyncService.sync(phone, clientB, at: t0);
    expect(firstPhonePull.addedDecks, 1);
    expect(firstPhonePull.addedCards, 2);
    expect((await phone.deck('d1'))!.effectiveTargetRetention, 0.90);

    // 2. 并发变更：
    //    - 手机端在 t1 复习了 c_shared，并新增带图卡片 c_img
    //    - 桌面端在 t2 修订了 c_shared 的内容，并删除了 c_to_delete（写入墓碑）
    await phone.prepareSession(at: t1);
    await phone.grade(RecallGrade.know, elapsedMs: 900, at: t1);
    final imgId = await phone.addMedia(
      'photo.png',
      Uint8List.fromList([11, 22, 33, 44]),
      id: 'm_photo',
    );
    await phone.putCard(
      StudyCard(
        id: 'c_img',
        deckId: 'd1',
        source: '手机拍照 ![](media:$imgId)\n---\n知识点',
        plan: 'library',
        createdAt: t1,
        updatedAt: t1,
      ),
    );

    final latestCard = (await desktop.card('c_shared'))!.withValues({
      'source': '桌面修订后的题面\n---\n桌面修订后的答案',
      'updatedAt': t2.toIso8601String(),
    });
    await desktop.putCard(latestCard, touchUpdatedAt: false);
    await desktop.deleteCards(['c_to_delete']);

    // 3. 手机先同步上传复习与新图 -> 桌面同步合并 -> 手机再次同步拉回桌面修订与删除墓碑
    final phoneSync1 = await WebDavSyncService.sync(phone, clientB, at: t2);
    expect(phoneSync1.uploadedMedia, 1);

    final desktopSync = await WebDavSyncService.sync(desktop, clientA, at: t2);
    expect(desktopSync.addedCards, 1);
    expect(desktopSync.mergedReviews, 1);
    expect(desktopSync.downloadedMedia, 1);

    final phoneSync2 = await WebDavSyncService.sync(phone, clientB, at: t2);
    expect(phoneSync2.updatedCards, 1);
    expect(phoneSync2.deletedCards, 1);

    // 4. 验证双端最终完全一致：
    //    - c_shared 保留了桌面更新的文本（LWW）+ 手机产生的复习历史与重放后的 FSRS-6 记忆状态
    //    - c_to_delete 已被墓碑从两端删除
    //    - c_img 及其二进制图片均同步到桌面端
    for (final s in [desktop, phone]) {
      final shared = (await s.card('c_shared'))!;
      expect(shared.source, '桌面修订后的题面\n---\n桌面修订后的答案');
      expect(shared.state, isNotNull);
      expect(shared.dueAt, isNotNull);
      expect((await s.historyFor('c_shared')).length, 1);
      expect(await s.card('c_to_delete'), isNull);
      expect(await s.card('c_img'), isNotNull);
      expect(await s.media(imgId), [11, 22, 33, 44]);
    }
    expect(
      (await desktop.card('c_shared'))!.dueAt,
      (await phone.card('c_shared'))!.dueAt,
    );
  });

  test('pruneBackups 仅清理 Mecard 自动命名的快照，绝不误删同目录其他私人 ZIP', () async {
    const config = WebDavConfig(
      address: 'https://dav.example.com/dav/',
      username: 'user',
      password: 'pw',
      folder: 'mecard',
      keepCount: 2,
    );
    final remoteFiles = <Uri, List<int>>{};
    final dirs = {'/dav/', '/dav/mecard/'};
    final client = WebDavClient(
      config,
      client: MockClient((request) async {
        switch (request.method) {
          case 'PUT':
            remoteFiles[request.url] = request.bodyBytes;
            return http.Response('', 201);
          case 'DELETE':
            return remoteFiles.remove(request.url) == null
                ? http.Response('', 404)
                : http.Response('', 204);
          case 'PROPFIND':
            if (!dirs.contains(request.url.path)) return http.Response('', 404);
            if (request.headers['Depth'] == '0') return http.Response('', 207);
            return http.Response(
              '''<multistatus xmlns="DAV:">
                <response><href>${request.url}</href><propstat><prop><resourcetype><collection/></resourcetype></prop></propstat></response>
                ${remoteFiles.entries.map((e) => '<response><href>${e.key}</href><propstat><prop><getcontentlength>${e.value.length}</getcontentlength></prop><status>HTTP/1.1 200 OK</status></propstat></response>').join()}
              </multistatus>''',
              207,
              headers: {'content-type': 'application/xml; charset=utf-8'},
            );
          default:
            return http.Response('', 405);
        }
      }),
    );
    addTearDown(client.close);

    // 混合放入同目录的私人 ZIP 与 Mecard 托管快照
    await client.upload('private-photos.zip', Uint8List.fromList([9]));
    await client.upload('work-archive.zip', Uint8List.fromList([8]));
    await client.upload('mecard-manual-copy.zip', Uint8List.fromList([7]));
    await client.upload('mecard-2026-10-01.zip', Uint8List.fromList([1]));
    await client.upload('mecard-2026-10-02-100.zip', Uint8List.fromList([2]));
    await client.upload('mecard-2026-10-03-200.zip', Uint8List.fromList([3]));
    await client.upload('mecard-2026-10-04-300.zip', Uint8List.fromList([4]));

    final removed = await client.pruneBackups(2);
    expect(removed, 2);
    final remaining = (await client.listBackups()).map((b) => b.name).toSet();
    expect(remaining, {
      'private-photos.zip',
      'work-archive.zip',
      'mecard-manual-copy.zip',
      'mecard-2026-10-03-200.zip',
      'mecard-2026-10-04-300.zip',
    });
  });

  test('同步期间本机并发写卡与评分不会丢失，且上传失败不更新最近同步时间', () async {
    const config = WebDavConfig(
      address: 'https://dav.example.com/dav/',
      username: 'user',
      password: 'pw',
      folder: 'mecard',
    );
    final dirs = <String>{'/dav/'};
    final files = <String, Uint8List>{};
    final etags = <String, String>{};
    var version = 0;

    final gateEntered = Completer<void>();
    final releaseGate = Completer<void>();
    var interceptStateGet = false;
    var failStatePut = false;

    final client = WebDavClient(
      config,
      client: MockClient((request) async {
        final path = request.url.path;
        switch (request.method) {
          case 'MKCOL':
            dirs.add(path);
            return http.Response('', 201);
          case 'PUT':
            if (failStatePut && path.endsWith('/sync/state.json.gz')) {
              return http.Response('server error', 500);
            }
            files[path] = Uint8List.fromList(request.bodyBytes);
            final etag = '"v${++version}"';
            etags[path] = etag;
            return http.Response('', 201, headers: {'etag': etag});
          case 'GET':
            if (interceptStateGet && path.endsWith('/sync/state.json.gz')) {
              interceptStateGet = false;
              gateEntered.complete();
              await releaseGate.future;
            }
            final body = files[path];
            return body == null
                ? http.Response('', 404)
                : http.Response.bytes(
                    body,
                    200,
                    headers: {if (etags[path] != null) 'etag': etags[path]!},
                  );
          case 'PROPFIND':
            if (!dirs.contains(path)) return http.Response('', 404);
            if (request.headers['Depth'] == '0') return http.Response('', 207);
            final directChildren = files.entries.where((e) {
              if (!e.key.startsWith(path) || e.key == path) return false;
              final rest = e.key.substring(path.length);
              return !rest.contains('/');
            });
            return http.Response(
              '''<multistatus xmlns="DAV:">
                <response><href>${request.url}</href><propstat><prop><resourcetype><collection/></resourcetype></prop></propstat></response>
                ${directChildren.map((e) => '<response><href>https://dav.example.com${e.key}</href><propstat><prop><getcontentlength>${e.value.length}</getcontentlength></prop><status>HTTP/1.1 200 OK</status></propstat></response>').join()}
              </multistatus>''',
              207,
              headers: {'content-type': 'application/xml; charset=utf-8'},
            );
          default:
            return http.Response('', 405);
        }
      }),
    );

    final store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    addTearDown(() async {
      client.close();
      store.dispose();
      await store.db.close();
    });

    final t0 = DateTime(2026, 11, 1, 9);
    final t1 = DateTime(2026, 11, 2, 9);
    final t2 = DateTime(2026, 11, 3, 9);
    await store.initialize(legacy: {});
    await store.putDeck(DeckData(id: 'd1', name: '牌组', updatedAt: t0));
    await store.putCard(
      StudyCard(
        id: 'c1',
        deckId: 'd1',
        source: '卡1\n---\n答1',
        plan: 'active',
        enrolledAt: t0,
        createdAt: t0,
        updatedAt: t0,
      ),
    );
    await WebDavSyncService.sync(store, client, at: t0);
    expect(
      await store.setting(AppStore.webDavLastSyncSetting),
      t0.toIso8601String(),
    );

    // 1. 同步网络请求挂起期间，本机并发写新卡并完成评分 -> 合并后绝不丢失
    interceptStateGet = true;
    final syncFuture = WebDavSyncService.sync(store, client, at: t1);
    await gateEntered.future;

    await store.putCard(
      StudyCard(
        id: 'c_during_sync',
        deckId: 'd1',
        source: '同步期间新增\n---\n答案',
        plan: 'library',
        createdAt: t1,
        updatedAt: t1,
      ),
    );
    await store.prepareSession(at: t1);
    await store.grade(RecallGrade.know, elapsedMs: 500, at: t1);

    releaseGate.complete();
    await syncFuture;

    expect(await store.card('c_during_sync'), isNotNull);
    expect((await store.historyFor('c1')).length, 1);
    final remoteSnap = WebDavSyncService.decodeSnapshot(
      files['/dav/mecard/sync/state.json.gz']!,
    );
    expect(remoteSnap.cards.containsKey('c_during_sync'), isTrue);
    expect(remoteSnap.reviews.length, 1);
    expect(
      await store.setting(AppStore.webDavLastSyncSetting),
      t1.toIso8601String(),
    );

    // 2. 上传最终状态失败时，最近同步时间仍保持 t1 而非失败时间 t2
    failStatePut = true;
    await expectLater(
      WebDavSyncService.sync(store, client, at: t2),
      throwsA(isA<WebDavException>()),
    );
    expect(
      await store.setting(AppStore.webDavLastSyncSetting),
      t1.toIso8601String(),
    );
  });

  test('两台设备同时同步（支持 ETag 与不支持 ETag 服务器）均不互相覆盖数据', () async {
    for (final supportEtag in [true, false]) {
      const config = WebDavConfig(
        address: 'https://dav.example.com/dav/',
        username: 'user',
        password: 'pw',
        folder: 'mecard',
      );
      final dirs = <String>{'/dav/'};
      final files = <String, Uint8List>{};
      final etags = <String, String>{};
      var seq = 0;

      // 屏障：让两台设备同时读到同一版远端状态后再各自继续上传
      var stateReadsAtBarrier = 0;
      var barrierActive = false;
      final bothRead = Completer<void>();

      WebDavClient makeClient() => WebDavClient(
        config,
        client: MockClient((request) async {
          final path = request.url.path;
          switch (request.method) {
            case 'MKCOL':
              dirs.add(path);
              return http.Response('', 201);
            case 'PUT':
              if (supportEtag) {
                final ifMatch = request.headers['If-Match'];
                final ifNoneMatch = request.headers['If-None-Match'];
                final currentEtag = etags[path];
                if (ifNoneMatch == '*' && files.containsKey(path)) {
                  return http.Response('precondition failed', 412);
                }
                if (ifMatch != null && ifMatch != currentEtag) {
                  return http.Response('precondition failed', 412);
                }
              }
              files[path] = Uint8List.fromList(request.bodyBytes);
              if (supportEtag) {
                final next = '"e${++seq}"';
                etags[path] = next;
                return http.Response('', 201, headers: {'etag': next});
              }
              return http.Response('', 201);
            case 'GET':
              final body = files[path];
              final etag = supportEtag ? etags[path] : null;
              if (barrierActive && path.endsWith('/sync/state.json.gz')) {
                stateReadsAtBarrier++;
                if (stateReadsAtBarrier >= 2 && !bothRead.isCompleted) {
                  barrierActive = false;
                  bothRead.complete();
                } else {
                  await bothRead.future;
                }
              }
              return body == null
                  ? http.Response('', 404)
                  : http.Response.bytes(body, 200, headers: {'etag': ?etag});
            case 'PROPFIND':
              if (!dirs.contains(path)) return http.Response('', 404);
              if (request.headers['Depth'] == '0') {
                return http.Response('', 207);
              }
              final directChildren = files.entries.where((e) {
                if (!e.key.startsWith(path) || e.key == path) return false;
                final rest = e.key.substring(path.length);
                return !rest.contains('/');
              });
              return http.Response(
                '''<multistatus xmlns="DAV:">
                  <response><href>${request.url}</href><propstat><prop><resourcetype><collection/></resourcetype></prop></propstat></response>
                  ${directChildren.map((e) => '<response><href>https://dav.example.com${e.key}</href><propstat><prop><getcontentlength>${e.value.length}</getcontentlength></prop><status>HTTP/1.1 200 OK</status></propstat></response>').join()}
                </multistatus>''',
                207,
                headers: {'content-type': 'application/xml; charset=utf-8'},
              );
            default:
              return http.Response('', 405);
          }
        }),
      );

      final desktop = AppStore(
        AppDatabase(NativeDatabase.memory()),
        loadOfficialDecks: false,
      );
      final phone = AppStore(
        AppDatabase(NativeDatabase.memory()),
        loadOfficialDecks: false,
      );
      final clientA = makeClient();
      final clientB = makeClient();
      try {
        final t0 = DateTime(2026, 11, 1, 9);
        final t1 = DateTime(2026, 11, 2, 10);
        await desktop.initialize(legacy: {});
        await phone.initialize(legacy: {});
        await desktop.putDeck(DeckData(id: 'd1', name: '共学', updatedAt: t0));
        await WebDavSyncService.sync(desktop, clientA, at: t0);
        await WebDavSyncService.sync(phone, clientB, at: t0);

        // 两端离线各自新增卡片
        await desktop.putCard(
          StudyCard(
            id: 'c_desktop',
            deckId: 'd1',
            source: '电脑新卡\n---\n答A',
            createdAt: t1,
            updatedAt: t1,
          ),
        );
        await phone.putCard(
          StudyCard(
            id: 'c_phone',
            deckId: 'd1',
            source: '手机新卡\n---\n答B',
            createdAt: t1,
            updatedAt: t1,
          ),
        );

        // 两端同时启动同步并在读到同一版远端状态时汇合
        barrierActive = true;
        await Future.wait([
          WebDavSyncService.sync(desktop, clientA, at: t1),
          WebDavSyncService.sync(phone, clientB, at: t1),
        ]);

        // 远端权威状态必须同时保有两台设备的修改，无任何覆盖丢失
        final remote = WebDavSyncService.decodeSnapshot(
          files['/dav/mecard/sync/state.json.gz']!,
        );
        expect(
          remote.cards.keys,
          containsAll(['c_desktop', 'c_phone']),
          reason: 'supportEtag=$supportEtag 时远端不应丢失任一设备数据',
        );

        // 再做一轮拉取验证双端收敛一致
        await WebDavSyncService.sync(desktop, clientA, at: t1);
        await WebDavSyncService.sync(phone, clientB, at: t1);
        expect(await desktop.card('c_phone'), isNotNull);
        expect(await phone.card('c_desktop'), isNotNull);
      } finally {
        clientA.close();
        clientB.close();
        desktop.dispose();
        phone.dispose();
        await desktop.db.close();
        await phone.db.close();
      }
    }
  });

  test('同步修复回归：移卡不回原牌组、牌组新排序不被旧设备盖回、保留分散排期、离线复习重算间隔、保留待巩固队列', () async {
    const config = WebDavConfig(
      address: 'https://dav.example.com/dav/',
      username: 'user',
      password: 'pw',
      folder: 'mecard',
    );
    final dirs = <String>{'/dav/'};
    final files = <String, Uint8List>{};
    final etags = <String, String>{};
    var seq = 0;

    WebDavClient makeClient() => WebDavClient(
      config,
      client: MockClient((request) async {
        final path = request.url.path;
        switch (request.method) {
          case 'MKCOL':
            dirs.add(path);
            return http.Response('', 201);
          case 'PUT':
            files[path] = Uint8List.fromList(request.bodyBytes);
            final etag = '"e${++seq}"';
            etags[path] = etag;
            return http.Response('', 201, headers: {'etag': etag});
          case 'GET':
            final body = files[path];
            return body == null
                ? http.Response('', 404)
                : http.Response.bytes(
                    body,
                    200,
                    headers: {if (etags[path] != null) 'etag': etags[path]!},
                  );
          case 'PROPFIND':
            if (!dirs.contains(path)) return http.Response('', 404);
            if (request.headers['Depth'] == '0') return http.Response('', 207);
            final directChildren = files.entries.where((e) {
              if (!e.key.startsWith(path) || e.key == path) return false;
              final rest = e.key.substring(path.length);
              return !rest.contains('/');
            });
            return http.Response(
              '''<multistatus xmlns="DAV:">
                <response><href>${request.url}</href><propstat><prop><resourcetype><collection/></resourcetype></prop></propstat></response>
                ${directChildren.map((e) => '<response><href>https://dav.example.com${e.key}</href><propstat><prop><getcontentlength>${e.value.length}</getcontentlength></prop><status>HTTP/1.1 200 OK</status></propstat></response>').join()}
              </multistatus>''',
              207,
              headers: {'content-type': 'application/xml; charset=utf-8'},
            );
          default:
            return http.Response('', 405);
        }
      }),
    );

    final devA = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    final devB = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    final clientA = makeClient();
    final clientB = makeClient();
    addTearDown(() async {
      clientA.close();
      clientB.close();
      devA.dispose();
      devB.dispose();
      await devA.db.close();
      await devB.db.close();
    });

    final day1 = DateTime(2026, 11, 1, 9);
    final day3 = DateTime(2026, 11, 3, 9);
    final day5 = DateTime(2026, 11, 5, 9);
    final day20 = DateTime(2026, 11, 20, 9);

    await devA.initialize(legacy: {});
    await devB.initialize(legacy: {});
    await devA.putDeck(
      DeckData(id: 'deckA', name: '牌组A', sortOrder: 0, updatedAt: day1),
    );
    await devA.putDeck(
      DeckData(id: 'deckB', name: '牌组B', sortOrder: 1, updatedAt: day1),
    );
    for (final id in [
      'c_move',
      'c_spread1',
      'c_spread2',
      'c_offline',
      'c_relearn',
      'c_other',
    ]) {
      await devA.putCard(
        StudyCard(
          id: id,
          deckId: 'deckA',
          source: '题目$id\n---\n答案$id',
          plan: 'active',
          enrolledAt: day1,
          createdAt: day1,
          updatedAt: day1,
        ),
      );
    }

    // 第 1 天完成初学，并同步到设备 B 建立基线
    await devA.prepareSession(at: day1);
    for (var i = 0; i < 6; i++) {
      await devA.grade(RecallGrade.know, elapsedMs: 400, at: day1);
    }
    await WebDavSyncService.sync(devA, clientA, at: day1);
    await WebDavSyncService.sync(devB, clientB, at: day1);

    // --- 场景 #5 & #9：设备 A 移卡（deckA -> deckB）并重排牌组顺序（deckB 在前）---
    await devA.moveCards(['c_move'], fromDeckId: 'deckA', toDeckId: 'deckB');
    await devA.reorderDecks(['deckB', 'deckA']);
    await WebDavSyncService.sync(devA, clientA, at: day3);
    await WebDavSyncService.sync(devB, clientB, at: day3);

    for (final s in [devA, devB]) {
      expect(
        (await s.cards(deckId: 'deckA')).any((c) => c.id == 'c_move'),
        isFalse,
        reason: '移走的卡片不应再次出现在原牌组 deckA',
      );
      expect(
        (await s.cards(deckId: 'deckB')).any((c) => c.id == 'c_move'),
        isTrue,
      );
      expect((await s.decks()).map((d) => d.id).toList(), [
        'deckB',
        'deckA',
      ], reason: '新牌组排序不应被旧设备覆盖回去');
    }

    // --- 场景 #7：双端第 1 天后离线，A 在第 3 天复习 c_offline，B 在第 5 天复习 c_offline ---
    // 将 c_offline 在两端置为到期，分别离线评分（不先同步）
    Future<void> offlineReview(AppStore s, DateTime at) async {
      final c = (await s.card('c_offline'))!;
      await s.putCard(
        c.withValues({
          'dueAt': at.subtract(const Duration(hours: 1)).toIso8601String(),
        }),
        announce: false,
      );
      await s.clearSetting('session');
      await s.prepareSession(at: at);
      // 逐张推进直到评分 c_offline，或直接临时将其他卡暂停
      await s.db.customStatement(
        "UPDATE cards SET plan='paused' WHERE id!='c_offline'",
      );
      await s.clearSetting('session');
      await s.prepareSession(at: at);
      await s.grade(RecallGrade.know, elapsedMs: 500, at: at);
      await s.db.customStatement("UPDATE cards SET plan='active'");
      await s.clearSetting('session');
    }

    await offlineReview(devA, day3);
    await offlineReview(devB, day5);
    await WebDavSyncService.sync(devA, clientA, at: day5);
    await WebDavSyncService.sync(devB, clientB, at: day5);
    await WebDavSyncService.sync(devA, clientA, at: day5);

    // 验证 c_offline 的最终 FSRS 状态严格按间隔 [0, 2, 2] 重放（而非错误的 [0, 2, 4]）
    const fsrs = Fsrs6();
    var expectedState = fsrs.review(null, RecallGrade.know, 0);
    expectedState = fsrs.review(expectedState, RecallGrade.know, 2);
    expectedState = fsrs.review(expectedState, RecallGrade.know, 2);
    var wrongState = fsrs.review(null, RecallGrade.know, 0);
    wrongState = fsrs.review(wrongState, RecallGrade.know, 2);
    wrongState = fsrs.review(wrongState, RecallGrade.know, 4);

    final mergedOffline = (await devA.card('c_offline'))!;
    final actualState = MemoryState.read(mergedOffline.state)!;
    expect(actualState.stability, closeTo(expectedState.stability, 1e-4));
    expect(actualState.difficulty, closeTo(expectedState.difficulty, 1e-4));
    expect(
      (actualState.stability - wrongState.stability).abs(),
      greaterThan(0.5),
    );
    final historyOffline = await devA.historyFor('c_offline');
    expect(historyOffline.length, 3);
    expect(historyOffline.last['interval_days'], 2.0);

    // --- 场景 #6：分散恢复逾期卡后同步（含首次空远端同步与双端同步），绝不撤销分散排期 ---
    await devA.bulkUpdate(['c_spread1', 'c_spread2'], {'plan': 'paused'});
    await devA.enroll(['c_spread1', 'c_spread2'], spreadDays: 6, at: day20);
    final spreadDue1 = (await devA.card('c_spread1'))!.dueAt!;
    final spreadDue2 = (await devA.card('c_spread2'))!.dueAt!;
    expect(spreadDue2.isAfter(spreadDue1), isTrue);

    // 即使清空远端模拟首次同步，也不应覆盖分散排期
    files.clear();
    etags.clear();
    await WebDavSyncService.sync(devA, clientA, at: day20);
    expect((await devA.card('c_spread1'))!.dueAt, spreadDue1);
    expect((await devA.card('c_spread2'))!.dueAt, spreadDue2);

    // --- 场景 #8：本机把 c_relearn 评为“忘记”处于待巩固状态，同步合入另一端对 c_other 的复习，不清空 c_relearn 巩固任务 ---
    await WebDavSyncService.sync(devB, clientB, at: day20);
    // 准备 devA 的学习队列，只留 c_relearn 和 c_other
    await devA.db.customStatement(
      "UPDATE cards SET plan='paused' WHERE id NOT IN ('c_relearn','c_other')",
    );
    await devA.db.customStatement(
      "UPDATE cards SET due_at=?, payload=json_set(payload,'\$.dueAt',?) WHERE id IN ('c_relearn','c_other')",
      [
        day20.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
        day20.subtract(const Duration(hours: 2)).toIso8601String(),
      ],
    );
    await devA.clearSetting('session');
    final sessBefore = await devA.prepareSession(at: day20);
    expect(sessBefore.queue.first.cardId, 'c_relearn');
    await devA.grade(RecallGrade.forgot, elapsedMs: 500, at: day20);
    final afterForgot = (await devA.session())!;
    expect(
      afterForgot.queue.any(
        (e) => e.cardId == 'c_relearn' && e.stage == 'relearn',
      ),
      isTrue,
    );

    // 设备 B 在同一天正式复习了 c_other 并同步到远端
    await devB.db.customStatement(
      "UPDATE cards SET plan='paused' WHERE id!='c_other'",
    );
    await devB.db.customStatement(
      "UPDATE cards SET due_at=?, payload=json_set(payload,'\$.dueAt',?) WHERE id='c_other'",
      [
        day20.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
        day20.subtract(const Duration(hours: 2)).toIso8601String(),
      ],
    );
    await devB.clearSetting('session');
    await devB.prepareSession(at: day20);
    await devB.grade(RecallGrade.know, elapsedMs: 400, at: day20);
    await WebDavSyncService.sync(devB, clientB, at: day20);

    // 设备 A 同步合入 c_other 的复习记录：c_other 从队列移除，c_relearn 的待巩固任务必须完好保留！
    final syncWithOther = await WebDavSyncService.sync(
      devA,
      clientA,
      at: day20,
    );
    expect(syncWithOther.mergedReviews, greaterThanOrEqualTo(1));
    final sessAfter = (await devA.session())!;
    expect(
      sessAfter.queue.any(
        (e) => e.cardId == 'c_relearn' && e.stage == 'relearn',
      ),
      isTrue,
      reason: '合入其他卡片的复习记录绝不能清掉本机待巩固任务',
    );
    expect(
      sessAfter.queue.any((e) => e.cardId == 'c_other'),
      isFalse,
      reason: '远端今日已完成正式复习的 c_other 应从待学队列精准移除',
    );
  });
}
