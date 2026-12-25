import 'dart:async';

class ImportCancelled implements Exception {
  const ImportCancelled();
  @override
  String toString() => '导入已取消';
}

/// 下载、解析和入库共享取消信号；只有当前牌组回滚，已完成牌组保留。
class ImportControl {
  final _cancelled = Completer<void>();
  bool get cancelled => _cancelled.isCompleted;
  Future<void> get whenCancelled => _cancelled.future;
  void cancel() {
    if (!cancelled) _cancelled.complete();
  }

  void check() {
    if (cancelled) throw const ImportCancelled();
  }

  Future<T> wait<T>(Future<T> work) {
    check();
    return Future.any([
      work,
      whenCancelled.then<T>((_) => throw const ImportCancelled()),
    ]);
  }
}
