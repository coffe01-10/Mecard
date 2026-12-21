import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../platform_dir_io.dart' as legacy;
import '../storage_names.dart';

QueryExecutor openConnection([String? profileId]) => LazyDatabase(() async {
  return NativeDatabase.createInBackground(
    await appDatabaseFile(profileId),
    setup: (db) {
      // 启用 WAL、内存映射读与缓存参数，加速冷启动、牌组分页加载并降低评分提交延迟。
      db.execute('PRAGMA journal_mode = WAL');
      db.execute('PRAGMA synchronous = NORMAL');
      db.execute('PRAGMA busy_timeout = 5000');
      db.execute('PRAGMA cache_size = -16000');
      db.execute('PRAGMA temp_store = MEMORY');
      try {
        db.execute('PRAGMA mmap_size = 67108864');
      } catch (_) {
        // 部分精简或受限平台不支持 mmap 时自动回退常规文件读取。
      }
    },
  );
});

Future<File> appDatabaseFile([String? profileId]) async {
  final directory = await getApplicationSupportDirectory();
  await directory.create(recursive: true);
  return File(p.join(directory.path, profileDatabaseFileName(profileId)));
}

Future<Map<String, String>> legacyFiles() async {
  final dir = await legacy.dataDir();
  final result = <String, String>{};
  for (final name in ['cards', 'decks', 'logs']) {
    final file = File(p.join(dir, '$name.json'));
    if (await file.exists()) result[name] = await file.readAsString();
  }
  return result;
}
