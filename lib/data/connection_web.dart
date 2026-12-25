import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';

import '../storage_names.dart';

String _databaseName(String? profileId) => isDefaultProfile(profileId)
    ? webDatabaseName
    : '${webDatabaseName}_profile_$profileId';

final _sqliteUri = Uri.parse('sqlite3.wasm');
final _workerUri = Uri.parse('drift_worker.dart.js');

/// Web 端按 [webDatabaseName] 在浏览器存储（OPFS / IndexedDB）中独立建库。
/// 同一库内的表结构升级由 `AppDatabase.migration` 自动处理；由于浏览器沙盒按库名隔离
/// 且不支持跨库文件直接搬迁，若需从更早名称的本地库迁移资料，请通过完整备份导出/恢复。
QueryExecutor openConnection([String? profileId]) => DatabaseConnection.delayed(
  Future(() async {
    final result = await WasmDatabase.open(
      databaseName: _databaseName(profileId),
      sqlite3Uri: _sqliteUri,
      driftWorkerUri: _workerUri,
    );
    return result.resolvedExecutor;
  }),
);

Future<void> deleteWebProfileDatabase(String profileId) async {
  if (isDefaultProfile(profileId)) return;
  final name = _databaseName(profileId);
  final storage = await WasmDatabase.probe(
    databaseName: name,
    sqlite3Uri: _sqliteUri,
    driftWorkerUri: _workerUri,
  );
  for (final database in storage.existingDatabases) {
    if (database.$2 == name) await storage.deleteDatabase(database);
  }
}

Future<Map<String, String>> legacyFiles() async => {};
