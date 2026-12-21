import 'dart:typed_data';

/// Web 端无本地独立文件系统路径，恢复前快照自动回退至 SQLite settings 存储。
class RecoveryFileStorage {
  RecoveryFileStorage({
    String? profileId,
    Future<Object?> Function()? directoryProvider,
  });
  RecoveryFileStorage.disabled();

  Future<bool> write(Uint8List bytes) async => false;

  Future<Uint8List?> read() async => null;

  Future<bool> exists() async => false;

  Future<int> byteLength() async => 0;

  Future<void> delete() async {}

  Future<int?> databaseFileBytes() async => null;
}
