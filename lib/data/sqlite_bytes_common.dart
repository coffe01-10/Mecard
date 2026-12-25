import 'dart:async';
import 'dart:typed_data';

import 'package:sqlite3/common.dart';

export 'package:sqlite3/common.dart'
    show CommonDatabase, CommonPreparedStatement;

var _vfsSequence = 0;

Future<T> readWithVfs<T>(
  CommonSqlite3 sqlite,
  Uint8List bytes,
  FutureOr<T> Function(CommonDatabase db) read,
) async {
  if (bytes.length < 100 ||
      String.fromCharCodes(bytes.sublist(0, 15)) != 'SQLite format 3') {
    throw const FormatException('数据库文件已损坏或格式不正确');
  }
  final data = Uint8List.fromList(bytes);
  // 内存文件系统没有 WAL 所需的共享内存，按回滚日志模式读取。
  if (data[18] == 2) data[18] = 1;
  if (data[19] == 2) data[19] = 1;
  final vfs = InMemoryFileSystem(name: 'mecard-import-${_vfsSequence++}');
  final file = vfs
      .xOpen(
        Sqlite3Filename('/import.sqlite'),
        SqlFlag.SQLITE_OPEN_CREATE | SqlFlag.SQLITE_OPEN_READWRITE,
      )
      .file;
  file.xWrite(data, 0);
  file.xClose();
  sqlite.registerVirtualFileSystem(vfs);
  CommonDatabase? db;
  try {
    db = sqlite.open('/import.sqlite', vfs: vfs.name);
    // Anki 新版数据库的名称列使用 unicase 排序规则。
    db.createCollation(
      name: 'unicase',
      function: (a, b) =>
          (a ?? '').toLowerCase().compareTo((b ?? '').toLowerCase()),
    );
    return await read(db);
  } finally {
    db?.close();
    sqlite.unregisterVirtualFileSystem(vfs);
  }
}

/// 在内存虚拟文件系统中创建并填充一个全新 SQLite 数据库，关闭后直接导出其完整字节。
Future<Uint8List> writeWithVfs(
  CommonSqlite3 sqlite,
  FutureOr<void> Function(CommonDatabase db) populate,
) async {
  final vfs = InMemoryFileSystem(name: 'mecard-export-${_vfsSequence++}');
  sqlite.registerVirtualFileSystem(vfs);
  CommonDatabase? db;
  try {
    db = sqlite.open('/export.sqlite', vfs: vfs.name);
    db.execute('PRAGMA journal_mode = MEMORY');
    await populate(db);
    db.close();
    db = null;

    final opened = vfs.xOpen(
      Sqlite3Filename('/export.sqlite'),
      SqlFlag.SQLITE_OPEN_READONLY,
    );
    try {
      final size = opened.file.xFileSize();
      final out = Uint8List(size);
      if (size > 0) {
        opened.file.xRead(out, 0);
      }
      return out;
    } finally {
      opened.file.xClose();
    }
  } finally {
    db?.close();
    sqlite.unregisterVirtualFileSystem(vfs);
  }
}
