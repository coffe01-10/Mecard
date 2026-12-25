/// Web 端安全凭据存储：密码仅驻留当前页面内存会话，不向浏览器 SQLite/IndexedDB 写入明文密码。
abstract final class SecureCredentials {
  static final _session = <String, String>{};

  static bool get usesPersistentKeychain => false;

  static String get storageLabel => '浏览器当前会话内存（关闭标签页后自动清除，不写入本地数据库）';

  static Future<bool> write(String key, String value) async {
    if (value.isEmpty) {
      _session.remove(key);
      return true;
    }
    _session[key] = value;
    return false;
  }

  static Future<String?> read(String key) async => _session[key];

  static Future<void> delete(String key) async {
    _session.remove(key);
  }
}
