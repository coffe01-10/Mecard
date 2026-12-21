import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../storage_names.dart';

/// 本地独立临时恢复快照文件存储（原生端）。
/// 避免把完整 ZIP 再次 Base64 写入 SQLite `settings` 表导致数据库翻倍膨胀。
class RecoveryFileStorage {
  RecoveryFileStorage({
    this.profileId,
    Future<Directory?> Function()? directoryProvider,
  }) : _directoryProvider = directoryProvider ?? _defaultDirectory;

  /// 禁用本地独立文件存储（用于内存测试库，避免访问宿主机应用支持目录）。
  RecoveryFileStorage.disabled()
    : profileId = null,
      _directoryProvider = _noDirectory;

  final String? profileId;
  final Future<Directory?> Function() _directoryProvider;

  static Future<Directory?> _noDirectory() async => null;

  static Future<Directory?> _defaultDirectory() async {
    try {
      final dir = await getApplicationSupportDirectory();
      await dir.create(recursive: true);
      return dir;
    } catch (_) {
      // 无平台通道的纯单元测试环境优雅回退到 SQLite settings。
      return null;
    }
  }

  Future<File?> _file() async {
    final dir = await _directoryProvider();
    if (dir == null) return null;
    return File(p.join(dir.path, profileRecoveryFileName(profileId)));
  }

  /// 将恢复前备份安全替换至独立 `.zip` 文件，避免先删后改名中途崩溃导致新旧快照同时丢失。
  Future<bool> write(Uint8List bytes) async {
    final file = await _file();
    if (file == null) return false;
    final tmp = File('${file.path}.tmp');
    final bak = File('${file.path}.bak');
    await tmp.writeAsBytes(bytes, flush: true);
    try {
      // POSIX 原地原子 rename 直接覆盖目标文件；Windows 若目标已存在则通过 .bak 中转保护旧快照。
      await tmp.rename(file.path);
    } on FileSystemException {
      if (await bak.exists()) {
        await bak.delete();
      }
      final hadExisting = await file.exists();
      if (hadExisting) {
        await file.rename(bak.path);
      }
      try {
        await tmp.rename(file.path);
      } catch (_) {
        if (hadExisting && await bak.exists() && !await file.exists()) {
          await bak.rename(file.path);
        }
        rethrow;
      }
      if (await bak.exists()) {
        try {
          await bak.delete();
        } catch (_) {}
      }
    }
    return true;
  }

  Future<Uint8List?> read() async {
    final file = await _file();
    if (file == null || !await file.exists()) return null;
    return file.readAsBytes();
  }

  Future<bool> exists() async {
    final file = await _file();
    return file != null && await file.exists();
  }

  Future<int> byteLength() async {
    final file = await _file();
    if (file == null || !await file.exists()) return 0;
    return file.length();
  }

  Future<void> delete() async {
    final file = await _file();
    if (file == null) return;
    for (final target in [
      file,
      File('${file.path}.tmp'),
      File('${file.path}.bak'),
    ]) {
      if (await target.exists()) {
        await target.delete();
      }
    }
  }

  /// 返回原生 SQLite 主库及 WAL/SHM 附属文件占用的真实字节数；无法读取时返回 null。
  Future<int?> databaseFileBytes() async {
    final dir = await _directoryProvider();
    if (dir == null) return null;
    final base = p.join(dir.path, profileDatabaseFileName(profileId));
    var total = 0;
    var found = false;
    for (final suffix in const ['', '-wal', '-shm']) {
      final f = File('$base$suffix');
      if (await f.exists()) {
        found = true;
        total += await f.length();
      }
    }
    return found ? total : null;
  }
}
