import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:sqlite3/sqlite3.dart';

import '../content/external_import.dart';
import '../content/card_syntax.dart';
import 'anki_import.dart';
import 'import_control.dart';
import 'parsed_deck.dart';

class DeckPackage {
  DeckPackage(this.directory, this.path);
  final Directory directory;
  final String path;

  Future<ParsedDeck> read(
    ImportControl control,
    void Function(double) onProgress,
  ) async {
    final cardsPath = '${directory.path}/cards.jsonl';
    final (content, count) = await _parseFile(
      path,
      control: control,
      onProgress: onProgress,
      cardsPath: cardsPath,
    );
    return ParsedDeck(
      content,
      count,
      () =>
          File(cardsPath)
              .openRead()
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .map((line) {
                final item = jsonDecode(line) as List;
                return ImportEntry(
                  item[0] as String,
                  chapter: item[1] as String,
                  tags: List<String>.from(item[2] as List),
                  reviews: (item[3] as List)
                      .map((r) => ImportReview.fromJson(r as List))
                      .toList(),
                  previouslyStudied: item[4] as bool,
                  sourceCards: item[5] as int,
                );
              }),
    );
  }

  Future<void> dispose() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  }
}

/// 解析线程只发送小份进度和最终卡片；压缩包与解压数据库不进入 UI 内存。
Future<ExternalImport> readApkgFile(
  String path, {
  required ImportControl control,
  void Function(double)? onProgress,
}) async =>
    (await _parseFile(path, control: control, onProgress: onProgress)).$1;

Future<(ExternalImport, int)> _parseFile(
  String path, {
  required ImportControl control,
  void Function(double)? onProgress,
  String? cardsPath,
}) async {
  control.check();
  // 临时解析目录由外部创建与兜底清理，防止后台 isolate 被 kill 时目录泄漏。
  final directory = await Directory.systemTemp.createTemp('mecard-parse-');
  final messages = ReceivePort();
  final exited = Completer<void>();
  final result = Completer<(ExternalImport, int)>();
  SendPort? cancelPort;
  final subscription = messages.listen((message) {
    if (message is SendPort) {
      cancelPort = message;
      if (control.cancelled) message.send(null);
    } else if (message is double) {
      onProgress?.call(message);
    } else if (message is (ExternalImport, int)) {
      if (!result.isCompleted) result.complete(message);
    } else if (message is List) {
      if (!result.isCompleted) {
        result.completeError(
          control.cancelled
              ? const ImportCancelled()
              : FormatException('${message[0]}'),
          StackTrace.fromString('${message[1]}'),
        );
      }
    } else if (message == null) {
      if (!exited.isCompleted) exited.complete();
      if (!result.isCompleted) {
        result.completeError(StateError('解析线程提前结束，请重试'));
      }
    }
  });
  unawaited(control.whenCancelled.then((_) => cancelPort?.send(null)));
  Isolate? worker;
  try {
    worker = await Isolate.spawn(
      _readWorker,
      (path, messages.sendPort, cardsPath, directory.path),
      onError: messages.sendPort,
      onExit: messages.sendPort,
    );
    final data = await result.future;
    control.check();
    return data;
  } finally {
    cancelPort = null;
    if (worker != null) {
      worker.kill(priority: Isolate.immediate);
      await exited.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    }
    await subscription.cancel();
    messages.close();
    await _deleteDirectorySafely(directory);
  }
}

Future<void> _deleteDirectorySafely(Directory directory) async {
  for (var attempt = 0; attempt < 5; attempt++) {
    if (!await directory.exists()) return;
    try {
      await directory.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 4) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }
}

Future<void> _readWorker((String, SendPort, String?, String) args) async {
  final (path, messages, cardsPath, tempDirPath) = args;
  final cancellation = ReceivePort();
  final control = ImportControl();
  cancellation.listen((_) => control.cancel());
  messages.send(cancellation.sendPort);
  InputFileStream? input;
  RandomAccessFile? cardsFile;
  var count = 0;
  Object? outcome;
  try {
    input = InputFileStream(path);
    if (cardsPath != null) {
      cardsFile = await File(cardsPath).open(mode: FileMode.write);
    }
    final archive = ZipDecoder().decodeStream(input);
    final result = await readApkgArchive(
      archive,
      control: control,
      onProgress: (p) => messages.send(.5 + p * .5),
      onEntry: cardsFile == null
          ? null
          : (entry) async {
              await cardsFile!.writeFrom(
                utf8.encode(
                  '${jsonEncode([entry.source, entry.chapter, entry.tags, entry.reviews.map((r) => r.toJson()).toList(), entry.previouslyStudied, entry.sourceCards])}\n',
                ),
              );
              count++;
            },
      readDatabase: (file, compressed, read) async {
        const maxDbBytes = 512 * 1024 * 1024;
        // 先校验 ZIP 头记录的解压尺寸，防止超大数据库在访问 file.content 时直接打爆内存。
        if (file.size > maxDbBytes) {
          throw const FormatException('牌组数据库解压体积超出安全上限（512MB）');
        }
        final databasePath = '$tempDirPath/collection.sqlite';
        final output = OutputFileStream(databasePath);
        try {
          final source = InputMemoryStream(file.content);
          final decoded = compressed
              ? ZstdDecoder().decodeLazy(source)
              : source;
          var totalWritten = 0;
          var blocks = 0;
          while (!decoded.isEOS) {
            final chunk = decoded.readBytes(128 * 1024).toUint8List();
            if (chunk.isEmpty) break;
            totalWritten += chunk.length;
            if (totalWritten > maxDbBytes) {
              throw const FormatException('牌组数据库解压体积超出安全上限（512MB）');
            }
            output.writeBytes(chunk);
            if (++blocks % 32 == 0) {
              final progress = source.totalLength > 0
                  ? (source.position / source.totalLength).clamp(0.0, 1.0) * .5
                  : 0.0;
              messages.send(progress);
              await Future<void>.delayed(Duration.zero);
              control.check();
            }
          }
        } finally {
          output.closeSync();
        }
        control.check();
        // 导出的 Anki 库可能保留 WAL 标志，改成普通单文件只读模式。
        final header = await File(databasePath).open(mode: FileMode.append);
        try {
          await header.setPosition(18);
          await header.writeFrom([1, 1]);
        } finally {
          await header.close();
        }
        final db = sqlite3.open(databasePath, mode: OpenMode.readOnly);
        try {
          db.createCollation(
            name: 'unicase',
            function: (a, b) =>
                (a ?? '').toLowerCase().compareTo((b ?? '').toLowerCase()),
          );
          return await read(db);
        } finally {
          db.close();
        }
      },
    );
    outcome = (result, cardsFile == null ? result.entries.length : count);
  } catch (error, stack) {
    outcome = [error.toString(), stack.toString()];
  } finally {
    input?.closeSync();
    await cardsFile?.close();
    cancellation.close();
  }
  messages.send(outcome);
}
