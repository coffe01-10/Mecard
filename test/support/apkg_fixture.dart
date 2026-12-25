import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:sqlite3/sqlite3.dart';

/// 最小 Anki 牌组包：一张问答卡（带图片）和一条两张卡的挖空笔记，位于“生物”下两个子牌组。
final apkgPng = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  ),
);

/// 按 Anki 2.1 旧版 schema 构造一个 .apkg：基础问答、挖空各一条，附一张图片。
Uint8List buildApkg({
  bool withAudio = false,
  bool withTts = false,
  bool withHistory = false,
  // cid、时间戳、评分、日志类型、factor；用于验证重置与无排期练习。
  List<List<int>> extraReviewRows = const [],
  Map<int, int> cardTypes = const {},
  int schedulerVersion = 2,
  bool separateConfig = false,
  Object? configValue,
}) {
  final dir = Directory.systemTemp.createTempSync('mecard_apkg');
  try {
    final path = '${dir.path}/collection.anki2';
    final db = sqlite3.open(path);
    db.execute('CREATE TABLE col (models TEXT, decks TEXT, conf TEXT)');
    db.execute(
      'CREATE TABLE notes (id INTEGER PRIMARY KEY, mid INTEGER, flds TEXT, tags TEXT)',
    );
    db.execute(
      'CREATE TABLE cards (id INTEGER PRIMARY KEY, nid INTEGER, did INTEGER, ord INTEGER, type INTEGER DEFAULT 0, reps INTEGER DEFAULT 0)',
    );
    db.execute(
      'CREATE TABLE revlog (id INTEGER PRIMARY KEY, cid INTEGER, ease INTEGER, type INTEGER, factor INTEGER)',
    );
    final models = {
      '1': {
        'id': 1,
        'type': 0,
        'flds': [
          {'name': 'Front', 'ord': 0},
          {'name': 'Back', 'ord': 1},
        ],
        'tmpls': [
          {
            'ord': 0,
            'qfmt':
                '{{Front}}${withTts ? '{{tts zh_CN speed=0.8:Front}}' : ''}',
            'afmt':
                '{{FrontSide}}<hr id=answer>{{Back}}${withTts ? '[anki:tts lang=zh_CN]{{Back}}[/anki:tts]' : ''}',
          },
        ],
      },
      '2': {
        'id': 2,
        'type': 1,
        'flds': [
          {'name': 'Text', 'ord': 0},
          {'name': 'Extra', 'ord': 1},
        ],
        'tmpls': [
          {
            'ord': 0,
            'qfmt': '{{cloze:Text}}',
            'afmt': '{{cloze:Text}}<br>{{Extra}}',
          },
        ],
      },
    };
    final decks = {
      '10': {'id': 10, 'name': '生物::细胞'},
      '11': {'id': 11, 'name': '生物::遗传'},
    };
    db.execute('INSERT INTO col VALUES (?,?,?)', [
      jsonEncode(models),
      jsonEncode(decks),
      separateConfig ? '' : jsonEncode({'schedVer': schedulerVersion}),
    ]);
    if (separateConfig) {
      db.execute('CREATE TABLE config (key TEXT PRIMARY KEY, val BLOB)');
      db.execute('INSERT INTO config VALUES (?,?)', [
        'schedVer',
        configValue ?? utf8.encode(jsonEncode(schedulerVersion)),
      ]);
    }
    final note1Fields =
        '<b>线粒体</b>的作用？<br><img src="cell.png">'
        '${withAudio ? '[sound:voice.wav]' : ''}'
        '\x1f产生 ATP &amp; 能量 [1]'
        '${withAudio ? '<audio src="voice.wav"></audio>' : ''}';
    db.execute('INSERT INTO notes VALUES (?,?,?,?)', [
      100,
      1,
      note1Fields,
      ' 细胞 基础 ',
    ]);
    db.execute('INSERT INTO notes VALUES (?,?,?,?)', [
      200,
      2,
      'DNA 由{{c1::脱氧核苷酸}}组成，呈{{c2::双螺旋::结构}}\x1f\\(A=T\\)',
      '',
    ]);
    db.execute('INSERT INTO cards (id,nid,did,ord) VALUES (1,100,10,0)');
    db.execute('INSERT INTO cards (id,nid,did,ord) VALUES (2,200,11,0)');
    db.execute('INSERT INTO cards (id,nid,did,ord) VALUES (3,200,11,1)');
    final base = DateTime(2024, 1, 1, 12).millisecondsSinceEpoch;
    final rows = [
      if (withHistory) ...[
        [1, base, 3, 0, 2500],
        [1, base + Duration.millisecondsPerDay, 1, 1, 2500],
        [1, base + 2 * Duration.millisecondsPerDay, 2, 2, 2500],
        [1, base + 4 * Duration.millisecondsPerDay, 4, 1, 2500],
        [1, base + 5 * Duration.millisecondsPerDay, 0, 4, 2500],
        [1, base + 6 * Duration.millisecondsPerDay, 3, 3, 0],
        [2, base + 1, 3, 0, 2500],
        [3, base + 2, 1, 0, 2500],
      ],
      ...extraReviewRows,
    ];
    for (final row in rows) {
      db.execute(
        'INSERT INTO revlog (cid,id,ease,type,factor) VALUES (?,?,?,?,?)',
        row,
      );
      db.execute('UPDATE cards SET type=2,reps=reps+1 WHERE id=?', [row[0]]);
    }
    for (final entry in cardTypes.entries) {
      db.execute('UPDATE cards SET type=? WHERE id=?', [
        entry.value,
        entry.key,
      ]);
    }
    db.close();
    final collection = File(path).readAsBytesSync();
    final media = utf8.encode(
      jsonEncode({'0': 'cell.png', if (withAudio) '1': 'voice.wav'}),
    );
    final archive = Archive()
      ..addFile(ArchiveFile('collection.anki2', collection.length, collection))
      ..addFile(ArchiveFile('media', media.length, media))
      ..addFile(ArchiveFile('0', apkgPng.length, apkgPng));
    if (withAudio) archive.addFile(ArchiveFile('1', apkgWav.length, apkgWav));
    return Uint8List.fromList(ZipEncoder().encode(archive));
  } finally {
    dir.deleteSync(recursive: true);
  }
}

/// 可解码的 PCM WAV 提示音，8000 Hz、单声道、两秒；同时供浏览器导入验证。
final apkgWav = () {
  const samples = 16000;
  final bytes = Uint8List(44 + samples * 2);
  final data = ByteData.sublistView(bytes);
  void word(int offset, String value) =>
      bytes.setRange(offset, offset + value.length, ascii.encode(value));
  word(0, 'RIFF');
  data.setUint32(4, bytes.length - 8, Endian.little);
  word(8, 'WAVE');
  word(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, 8000, Endian.little);
  data.setUint32(28, 16000, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  word(36, 'data');
  data.setUint32(40, samples * 2, Endian.little);
  for (var i = 0; i < samples; i++) {
    data.setInt16(
      44 + i * 2,
      (6000 * sin(2 * pi * 440 * i / 8000)).round(),
      Endian.little,
    );
  }
  return bytes;
}();
