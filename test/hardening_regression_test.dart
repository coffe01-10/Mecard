import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/algorithms/fsrs6_simulator.dart';
import 'package:mecard/content/card_syntax.dart';
import 'package:mecard/content/external_import.dart';
import 'package:mecard/content/image_mask.dart';
import 'package:mecard/content/latex_mathml.dart';
import 'package:mecard/content/table_import.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/data/deck_export.dart';
import 'package:mecard/data/e2ee.dart';
import 'package:mecard/data/webdav.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/domain/recall_grade.dart';
import 'package:mecard/storage_names.dart';

/// 基于 `package:crypto` 的参考版 PBKDF2-HMAC-SHA256，用于逐字节校验零分配实现。
Uint8List _referencePbkdf2Sha256(
  Uint8List password,
  Uint8List salt,
  int iterations,
  int dkLen,
) {
  final hmac = crypto.Hmac(crypto.sha256, password);
  final out = Uint8List(dkLen);
  var written = 0;
  var blockIndex = 1;
  while (written < dkLen) {
    final firstInput = Uint8List(salt.length + 4)
      ..setRange(0, salt.length, salt)
      ..[salt.length] = (blockIndex >> 24) & 0xFF
      ..[salt.length + 1] = (blockIndex >> 16) & 0xFF
      ..[salt.length + 2] = (blockIndex >> 8) & 0xFF
      ..[salt.length + 3] = blockIndex & 0xFF;
    var u = Uint8List.fromList(hmac.convert(firstInput).bytes);
    final t = Uint8List.fromList(u);
    for (var i = 1; i < iterations; i++) {
      u = Uint8List.fromList(hmac.convert(u).bytes);
      for (var j = 0; j < t.length; j++) {
        t[j] ^= u[j];
      }
    }
    final take = (dkLen - written).clamp(0, t.length);
    out.setRange(written, written + take, t);
    written += take;
    blockIndex++;
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('E2EE 零分配 PBKDF2 互操作与关闭加密拒绝静默解密远端密文', () async {
    // 同时覆盖短口令与 >64 字节长口令（触发 HMAC 预哈希分支）
    for (final pass in [
      'short-pass-123',
      '这是一个超过六十四字节的超长端到端加密测试口令_ABCDEFGHIJKLMNOPQRSTUVWXYZ_0123456789!',
    ]) {
      final plain = Uint8List.fromList(
        List<int>.generate(2048, (i) => (i * 31) & 0xFF),
      );
      final cipher = await E2eeCipher.encryptAsync(plain, pass);
      expect(E2eeCipher.isEncrypted(cipher), isTrue);

      final salt = Uint8List.sublistView(cipher, 4, 20);
      final embeddedMac = Uint8List.sublistView(cipher, 32, 64);
      final derivedRef = _referencePbkdf2Sha256(
        Uint8List.fromList(utf8.encode(pass)),
        salt,
        100000,
        64,
      );
      final refMacKey = Uint8List.sublistView(derivedRef, 32, 64);
      final macInput = BytesBuilder(copy: false)
        ..add(Uint8List.sublistView(cipher, 0, 32))
        ..add(Uint8List.sublistView(cipher, 64));
      final expectedMac = crypto.Hmac(
        crypto.sha256,
        refMacKey,
      ).convert(macInput.takeBytes()).bytes;
      expect(embeddedMac, expectedMac);

      final recovered = await E2eeCipher.decryptAsync(cipher, pass);
      expect(recovered, plain);

      final tampered = Uint8List.fromList(cipher)..[cipher.length - 1] ^= 1;
      await expectLater(
        E2eeCipher.decryptAsync(tampered, pass),
        throwsA(isA<FormatException>()),
      );
    }

    // 关闭 E2EE 时严禁使用残留口令静默解密远端密文
    final cipher = E2eeCipher.encrypt(
      Uint8List.fromList(utf8.encode('secret-backup')),
      'top-secret',
    );
    const config = WebDavConfig(
      address: 'https://dav.example.com/dav',
      username: 'u',
      password: 'p',
      e2eeEnabled: false,
      e2eePassphrase: 'top-secret',
    );
    final client = WebDavClient(
      config,
      client: MockClient((req) async => http.Response.bytes(cipher, 200)),
    );
    final backup = WebDavBackup(
      name: 'backup.zip',
      uri: config.directory.resolve('backup.zip'),
      bytes: cipher.length,
      modified: '2026-12-15T00:00:00Z',
    );
    await expectLater(client.download(backup), throwsA(isA<WebDavException>()));
  });

  test('数据层事务、树形移卡、单调墓碑、同日重置重学与重名媒体导出加固', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final store = AppStore(db, loadOfficialDecks: false);
    await store.initialize(legacy: const {});
    addTearDown(() async {
      store.dispose();
      await db.close();
    });

    // 1. 父牌组移出子牌组卡不产生残留共享双计数
    await store.putDeck(DeckData(id: 'parent', name: '父牌组'));
    await store.putDeck(
      DeckData(id: 'child', name: '子牌组', parentDeckId: 'parent'),
    );
    await store.putDeck(DeckData(id: 'target', name: '目标牌组'));
    await store.putCard(
      StudyCard(
        id: 'c1',
        deckId: 'child',
        source: '问题 --- 答案',
        chapter: '第一章',
        plan: 'active',
      ),
    );
    await store.moveCards(['c1'], fromDeckId: 'parent', toDeckId: 'target');
    final moved = await store.card('c1');
    expect(moved?.deckId, 'target');
    expect(moved?.chapter, '');
    expect((await store.counts('child'))['total'], 0);
    expect((await store.counts('parent'))['total'], 0);
    expect((await store.counts('target'))['total'], 1);
    expect((await store.totalCounts())['total'], 1);

    // 2. 删除墓碑单调高于实体未来 updatedAt，且 deleteDeck 清理草稿与练习会话
    await store.putDeck(DeckData(id: 'd1', name: '牌组一'));
    final futureTime = DateTime.now().add(const Duration(hours: 2));
    await store.putCard(
      StudyCard(
        id: 'c_future',
        deckId: 'd1',
        source: '未来时间卡片',
        updatedAt: futureTime,
      ),
    );
    await store.deleteCards(['c_future']);
    final tombRows = await db.rows(
      "SELECT deleted_at FROM deleted_entities WHERE entity_type='card' AND entity_id='c_future'",
    );
    expect(tombRows, hasLength(1));
    expect(
      tombRows.first['deleted_at'] as int,
      greaterThan(futureTime.millisecondsSinceEpoch),
    );
    await store.setSetting('draft:d1', '未完成草稿');
    await store.setSetting(
      'practiceSession',
      jsonEncode({'deckId': 'd1', 'ids': <String>[]}),
    );
    await store.deleteDeck('d1');
    expect(await store.setting('draft:d1'), isNull);
    expect(await store.setting('practiceSession'), isNull);

    // 3. 同日 resetCardsProgress 后筛选牌组回写排期可再次正式评分
    final t1 = DateTime(2026, 12, 15, 9, 0);
    final tReset = DateTime(2026, 12, 15, 11, 0);
    final t2 = DateTime(2026, 12, 15, 14, 0);
    await store.putDeck(DeckData(id: 'd_reset', name: '重置牌组'));
    await store.putCard(
      StudyCard(
        id: 'c_reset',
        deckId: 'd_reset',
        source: 'Q --- A',
        plan: 'active',
      ),
    );
    await store.prepareSession(at: t1);
    expect(
      await store.grade(
        RecallGrade.know,
        elapsedMs: 1200,
        at: t1,
        deckId: 'd_reset',
      ),
      isTrue,
    );
    await store.resetCardsProgress(['c_reset'], at: tReset);
    final afterReset = await store.card('c_reset');
    expect(afterReset?.state, isNull);
    expect(afterReset?.resetAt, isNotNull);
    await store.gradeFilteredCard(
      'c_reset',
      RecallGrade.know,
      reschedule: true,
      elapsedMs: 1500,
      at: t2,
    );
    final afterRelearn = await store.card('c_reset');
    expect(afterRelearn?.state, isNotNull);
    expect(afterRelearn?.dueAt, isNotNull);

    // 4. 重名媒体导出按线性序号递增不发生后缀膨胀
    await store.putDeck(DeckData(id: 'd_media', name: '媒体牌组'));
    final ids = <String>[];
    for (var i = 0; i < 4; i++) {
      ids.add(
        await store.addMedia(
          'image.png',
          Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, i]),
        ),
      );
    }
    await store.putCard(
      StudyCard(
        id: 'c_media',
        deckId: 'd_media',
        source: ids.map((id) => '![](media:$id)').join('\n'),
      ),
    );
    final zipBytes = await exportDeckAsMarkdownZip(store, 'd_media');
    final archive = ZipDecoder().decodeBytes(zipBytes);
    final mediaNames =
        archive.files
            .where((f) => f.isFile && f.name.startsWith('assets/'))
            .map((f) => f.name.substring('assets/'.length))
            .toList()
          ..sort();
    expect(mediaNames, [
      'image.png',
      'image_2.png',
      'image_3.png',
      'image_4.png',
    ]);
  });

  test('安全解压、算法参数回退、遮挡 NaN 防护与 LaTeX 代理对边界防护', () {
    // 1. decodeDeckPackage 拦截非法路径穿越媒体标识
    final archive = Archive();
    final manifest = utf8.encode(
      jsonEncode({
        'format': deckPackageFormat,
        'version': 1,
        'deck': {'name': '测试包'},
        'cards': [
          {'source': '题面', 'chapter': '', 'tags': <String>[]},
        ],
        'media': [
          {'id': '../evil.bin', 'name': 'evil.bin'},
        ],
      }),
    );
    archive.addFile(ArchiveFile('deck.json', manifest.length, manifest));
    final parsed = decodeDeckPackage(
      Uint8List.fromList(ZipEncoder().encode(archive)),
    );
    expect(parsed.media, isEmpty);
    expect(parsed.warnings.any((w) => w.contains('不合法')), isTrue);

    // 2. parseXlsx 遇到损坏 XML 时统一抛出 FormatException
    final badArchive = Archive();
    final badXml = utf8.encode('<workbook><unclosed>');
    badArchive.addFile(ArchiveFile('xl/workbook.xml', badXml.length, badXml));
    expect(
      () => parseXlsx(Uint8List.fromList(ZipEncoder().encode(badArchive))),
      throwsA(isA<FormatException>()),
    );

    // 3. Fsrs6Prepared 非法参数安全回退且模拟器钳制极端到期偏移
    final prepared = Fsrs6Prepared(const [0.0]);
    expect(prepared.params.length, Fsrs6.paramCount);
    final r = prepared.forgettingCurve(5, 10);
    expect(r.isFinite && r >= 0 && r <= 1, isTrue);
    final sim = simulateFsrs6(
      const SimulationConfig(
        days: 14,
        existingCards: [
          SimCardSeed(stability: 10, difficulty: 5, dueDayOffset: 999999999),
          SimCardSeed(stability: 10, difficulty: 5, dueDayOffset: -999999999),
        ],
      ),
    );
    expect(sim.daily, hasLength(14));
    expect(sim.avgDailyReviews.isFinite, isTrue);

    // 4. ImageMaskRect.clamped 拦截 NaN/Infinity、LaTeX 完整保留 UTF-16 代理对、空答案不崩溃
    final rect = ImageMaskRect.clamped(
      group: '1',
      x: double.nan,
      y: double.infinity,
      width: double.nan,
      height: double.negativeInfinity,
    );
    expect(rect.x.isFinite && rect.x >= 0 && rect.x <= 1, isTrue);
    expect(rect.y.isFinite && rect.y >= 0 && rect.y <= 1, isTrue);
    expect(rect.width.isFinite && rect.width >= 0.02, isTrue);
    expect(rect.height.isFinite && rect.height >= 0.02, isTrue);
    const boldX = '\u{1D431}';
    expect(latexToMathMl(boldX), contains('<mtext>$boldX</mtext>'));
    expect(
      const TypeQuestion(answers: []).evaluate('test').exactMatch,
      isFalse,
    );
  });
}
