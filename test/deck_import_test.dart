import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/content/card_syntax.dart';
import 'package:mecard/data/anki_import.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/data/deck_package_native.dart';
import 'package:mecard/data/import_control.dart';
import 'package:mecard/domain/entities.dart';

import 'support/apkg_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('原生文件解析支持旧包及 zstd 数据库，解析后释放临时文件', () async {
    final directory = await Directory.systemTemp.createTemp(
      'mecard_file_test-',
    );
    try {
      final path = '${directory.path}/test.apkg';
      await File(path).writeAsBytes(buildApkg(withHistory: true));
      final old = await readApkgFile(path, control: ImportControl());
      expect(old.entries, hasLength(2));
      expect(old.media, hasLength(1));
      expect(old.entries.first.reviews.map((r) => r.score), [3, 1, 2, 4]);
      final streamed = await DeckPackage(
        directory,
        path,
      ).read(ImportControl(), (_) {});
      final entries = await streamed.entries().toList();
      expect(entries.first.reviews.map((r) => r.score), [3, 1, 2, 4]);
      expect(entries.last.sourceCards, 2);
      expect(entries.last.previouslyStudied, isTrue);
      final archive = ZipDecoder().decodeBytes(buildApkg(withHistory: true));
      final compressed = ZstdEncoder().encodeBytes(
        archive.findFile('collection.anki2')!.content,
      );
      final modern = Archive()
        ..addFile(
          ArchiveFile('collection.anki21b', compressed.length, compressed),
        );
      await File(path).writeAsBytes(ZipEncoder().encode(modern));
      final latest = await readApkgFile(path, control: ImportControl());
      expect(latest.entries, hasLength(2));
      expect(latest.entries.first.source, contains('线粒体'));
      expect(latest.entries.first.reviews, hasLength(4));
      // 读取器不会删除调用方的原始文件。
      expect(await File(path).exists(), isTrue);
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('取消原生 APKG 解析时不泄漏 mecard-parse 临时目录', () async {
    final directory = await Directory.systemTemp.createTemp(
      'mecard_cancel_test-',
    );
    Set<String> parseTempDirs() => Directory.systemTemp
        .listSync()
        .whereType<Directory>()
        .map((d) => d.path)
        .where((p) => p.contains('mecard-parse-'))
        .toSet();

    final before = parseTempDirs();
    try {
      final path = '${directory.path}/test.apkg';
      await File(path).writeAsBytes(buildApkg(withHistory: true));
      final control = ImportControl();
      final pending = readApkgFile(
        path,
        control: control,
        onProgress: (_) => control.cancel(),
      );
      await expectLater(pending, throwsA(isA<ImportCancelled>()));
      expect(parseTempDirs().difference(before), isEmpty);
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('中途取消本地导入写入会回滚卡片与媒体，乱序复习时间间隔钳制为非负', () async {
    final store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    try {
      await store.initialize(legacy: {});
      await store.putDeck(DeckData(id: 'd', name: '测试'));
      final control = ImportControl();
      final entries = [
        for (var i = 0; i < 80; i++) ImportEntry('问题 $i\n---\n答案'),
      ];
      await expectLater(
        store.importEntries(
          'd',
          entries,
          control: control,
          onProgress: (p) {
            if (p > .3) control.cancel();
          },
        ),
        throwsA(isA<ImportCancelled>()),
      );
      expect(await store.db.rows('SELECT * FROM cards'), isEmpty);
      expect(await store.db.rows('SELECT * FROM media'), isEmpty);

      final withMedia = await readApkg(buildApkg());
      final lateCancel = ImportControl();
      final mediaEntries = [
        for (var i = 0; i < 40; i++)
          ImportEntry('${withMedia.entries.first.source}\n编号 $i'),
      ];
      await expectLater(
        store.importEntries(
          'd',
          mediaEntries,
          media: withMedia.media,
          control: lateCancel,
          onProgress: (p) {
            if (p > .7) lateCancel.cancel();
          },
        ),
        throwsA(isA<ImportCancelled>()),
      );
      expect(await store.db.rows('SELECT * FROM cards'), isEmpty);
      expect(await store.db.rows('SELECT * FROM media'), isEmpty);

      final t2 = DateTime(2026, 10, 20, 12).millisecondsSinceEpoch;
      final t1 = DateTime(2026, 10, 18, 12).millisecondsSinceEpoch;
      final imported = await store.importEntries('d', [
        ImportEntry(
          '乱序历史\n---\n答案',
          reviews: [ImportReview(t2, 3), ImportReview(t1, 3)],
        ),
      ], restoreAnkiProgress: true);
      expect(imported.added, 1);
      final card = (await store.cards(deckId: 'd')).single;
      final history = await store.historyFor(card.id);
      expect(history.map((h) => h['interval_days']), [0.0, 0.0]);
    } finally {
      store.dispose();
      await store.db.close();
    }
  });
}
