import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'e2ee.dart';

class WebDavConfig {
  const WebDavConfig({
    required this.address,
    required this.username,
    required this.password,
    this.folder = 'mecard',
    this.keepCount = 0,
    this.autoSyncOnLaunch = false,
    this.autoSyncAfterStudy = false,
    this.e2eeEnabled = false,
    this.e2eePassphrase = '',
  });

  final String address, username, password, folder;

  /// 自动保留的远端全量备份份数；0 表示不自动清理。
  final int keepCount;

  /// 启动应用时在后台静默增量同步。
  final bool autoSyncOnLaunch;

  /// 完成今日或牌组学习时自动静默增量同步。
  final bool autoSyncAfterStudy;

  /// 上传同步数据与全量快照前启用端到端认证加密（E2EE）。
  final bool e2eeEnabled;

  /// 端到端加密口令（运行时从系统密钥库读取，不写入公共 JSON）。
  final String e2eePassphrase;

  Uri get root {
    final uri = Uri.parse(address.trim());
    if (!['https', 'http'].contains(uri.scheme) || uri.host.isEmpty) {
      throw const FormatException('请填写完整的 HTTP 或 HTTPS WebDAV 地址');
    }
    if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      throw const FormatException('地址只填写服务器路径，账号密码请填写在下方');
    }
    return uri.replace(
      path: uri.path.endsWith('/') ? uri.path : '${uri.path}/',
    );
  }

  List<String> get folders {
    final parts = folder.trim().split('/').where((s) => s.isNotEmpty).toList();
    if (parts.any((s) => s == '.' || s == '..')) {
      throw const FormatException('备份目录不能包含 . 或 ..');
    }
    return parts;
  }

  Uri get directory => root.replace(
    pathSegments: [
      ...root.pathSegments.where((s) => s.isNotEmpty),
      ...folders,
      '',
    ],
  );

  WebDavConfig copyWith({
    String? address,
    String? username,
    String? password,
    String? folder,
    int? keepCount,
    bool? autoSyncOnLaunch,
    bool? autoSyncAfterStudy,
    bool? e2eeEnabled,
    String? e2eePassphrase,
  }) => WebDavConfig(
    address: address ?? this.address,
    username: username ?? this.username,
    password: password ?? this.password,
    folder: folder ?? this.folder,
    keepCount: keepCount ?? this.keepCount,
    autoSyncOnLaunch: autoSyncOnLaunch ?? this.autoSyncOnLaunch,
    autoSyncAfterStudy: autoSyncAfterStudy ?? this.autoSyncAfterStudy,
    e2eeEnabled: e2eeEnabled ?? this.e2eeEnabled,
    e2eePassphrase: e2eePassphrase ?? this.e2eePassphrase,
  );

  /// 完整 JSON（仅内存序列化或测试使用）。
  Map<String, dynamic> toJson() => {
    'address': address,
    'username': username,
    'password': password,
    'folder': folder,
    if (keepCount > 0) 'keepCount': keepCount,
    if (autoSyncOnLaunch) 'autoSyncOnLaunch': true,
    if (autoSyncAfterStudy) 'autoSyncAfterStudy': true,
    if (e2eeEnabled) 'e2eeEnabled': true,
    if (e2eePassphrase.isNotEmpty) 'e2eePassphrase': e2eePassphrase,
  };

  /// 持久化到 SQLite 的非敏感配置，不含明文密码与加密口令；凭据独立存入系统密钥库。
  Map<String, dynamic> toPublicJson() => {
    'address': address,
    'username': username,
    'folder': folder,
    if (keepCount > 0) 'keepCount': keepCount,
    if (autoSyncOnLaunch) 'autoSyncOnLaunch': true,
    if (autoSyncAfterStudy) 'autoSyncAfterStudy': true,
    if (e2eeEnabled) 'e2eeEnabled': true,
    'credentialInKeychain': password.isNotEmpty,
  };

  factory WebDavConfig.fromJson(Map<String, dynamic> json) => WebDavConfig(
    address: json['address'] as String? ?? '',
    username: json['username'] as String? ?? '',
    password: json['password'] as String? ?? '',
    folder: json['folder'] as String? ?? 'mecard',
    keepCount: (json['keepCount'] as num? ?? 0).toInt().clamp(0, 100),
    autoSyncOnLaunch: json['autoSyncOnLaunch'] == true,
    autoSyncAfterStudy: json['autoSyncAfterStudy'] == true,
    e2eeEnabled: json['e2eeEnabled'] == true,
    e2eePassphrase: json['e2eePassphrase'] as String? ?? '',
  );
}

class WebDavBackup {
  const WebDavBackup({
    required this.uri,
    required this.name,
    required this.bytes,
    required this.modified,
  });
  final Uri uri;
  final String name, modified;
  final int bytes;

  /// 是否为 Mecard 自动命名的全量快照；仅托管快照参与自动保留份数清理。
  bool get isManagedSnapshot => WebDavClient.isManagedBackupName(name);
}

class WebDavObject {
  const WebDavObject({required this.bytes, this.etag, this.encrypted = false});
  final Uint8List bytes;
  final String? etag;
  final bool encrypted;
}

class WebDavException implements Exception {
  const WebDavException(this.message);
  final String message;
  @override
  String toString() => message;
}

class WebDavConflictException extends WebDavException {
  const WebDavConflictException([super.message = '检测到远端同步状态已被其他设备更新，正在重新合并']);
}

class WebDavClient {
  WebDavClient(this.config, {http.Client? client})
    : _client = client ?? http.Client();
  final WebDavConfig config;
  final http.Client _client;

  static final _managedBackupPattern = RegExp(
    r'^mecard-\d{4}-\d{2}-\d{2}(?:-\d+)?\.zip$',
    caseSensitive: false,
  );

  /// 仅匹配 Mecard 生成的标准快照文件名，避免自动清理误删同目录下的其他私人压缩包。
  static bool isManagedBackupName(String name) =>
      _managedBackupPattern.hasMatch(name.trim());

  void close() => _client.close();

  Future<http.Response> _request(
    String method,
    Uri uri, {
    String? depth,
    List<int>? bytes,
    String contentType = 'application/zip',
    Map<String, String>? headers,
  }) async {
    final request = http.Request(method, uri)..followRedirects = false;
    if (config.username.isNotEmpty || config.password.isNotEmpty) {
      request.headers['Authorization'] =
          'Basic ${base64Encode(utf8.encode('${config.username}:${config.password}'))}';
    }
    if (headers != null) {
      request.headers.addAll(headers);
    }
    if (depth != null) {
      request.headers['Depth'] = depth;
      request.headers['Content-Type'] = 'application/xml; charset=utf-8';
      request.body = '''<?xml version="1.0" encoding="utf-8"?>
<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/><d:getlastmodified/></d:prop></d:propfind>''';
    }
    if (bytes != null) {
      request.headers['Content-Type'] = contentType;
      request.bodyBytes = bytes;
    }
    return _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 60));
  }

  void _check(http.Response response, List<int> accepted) {
    if (accepted.contains(response.statusCode)) return;
    throw WebDavException(switch (response.statusCode) {
      401 => 'WebDAV 认证失败，请检查用户名和密码',
      403 => 'WebDAV 没有访问或写入权限',
      404 => 'WebDAV 地址或备份目录不存在',
      301 || 302 || 307 || 308 => 'WebDAV 地址发生跳转，请填写服务器最终的目录地址',
      _ => 'WebDAV 请求失败（HTTP ${response.statusCode}）',
    });
  }

  Uri _relativeUri(List<String> segments, {bool trailingSlash = false}) {
    for (final s in segments) {
      if (s.isEmpty || s == '.' || s == '..' || s.contains('/')) {
        throw const FormatException('WebDAV 相对路径不合法');
      }
    }
    final directory = config.directory;
    return directory.replace(
      pathSegments: [
        ...directory.pathSegments.where((s) => s.isNotEmpty),
        ...segments,
        if (trailingSlash) '',
      ],
    );
  }

  Future<void> connect() async {
    var directory = config.root;
    _check(await _request('PROPFIND', directory, depth: '0'), [207]);
    for (final folder in config.folders) {
      directory = directory.replace(
        pathSegments: [
          ...directory.pathSegments.where((s) => s.isNotEmpty),
          folder,
          '',
        ],
      );
      var response = await _request('PROPFIND', directory, depth: '0');
      if (response.statusCode == 404) {
        _check(await _request('MKCOL', directory), [201, 405]);
        response = await _request('PROPFIND', directory, depth: '0');
      }
      _check(response, [207]);
    }
  }

  /// 确保备份目录下的嵌套子目录存在（如 `['sync', 'media']`）。
  Future<void> ensureSubdirectory(List<String> segments) async {
    final built = <String>[];
    for (final segment in segments) {
      built.add(segment);
      final dir = _relativeUri(built, trailingSlash: true);
      var response = await _request('PROPFIND', dir, depth: '0');
      if (response.statusCode == 404) {
        _check(await _request('MKCOL', dir), [201, 405]);
        response = await _request('PROPFIND', dir, depth: '0');
      }
      _check(response, [207]);
    }
  }

  Future<List<WebDavBackup>> listBackups() async {
    final directory = config.directory;
    final response = await _request('PROPFIND', directory, depth: '1');
    _check(response, [207]);
    final document = XmlDocument.parse(utf8.decode(response.bodyBytes));
    final backups = <WebDavBackup>[];
    for (final item in document.findAllElements(
      'response',
      namespaceUri: 'DAV:',
    )) {
      if (item.findAllElements('collection', namespaceUri: 'DAV:').isNotEmpty) {
        continue;
      }
      final href = item
          .findElements('href', namespaceUri: 'DAV:')
          .firstOrNull
          ?.innerText;
      if (href == null) continue;
      final uri = directory.resolve(href);
      // 服务器返回的 href 只用于当前目录，避免把认证信息发往外站。
      if (uri.origin != directory.origin ||
          uri.resolve('.').path != directory.path ||
          !uri.path.toLowerCase().endsWith('.zip')) {
        continue;
      }
      String prop(String name) =>
          item
              .findAllElements(name, namespaceUri: 'DAV:')
              .firstOrNull
              ?.innerText ??
          '';
      backups.add(
        WebDavBackup(
          uri: uri,
          name: uri.pathSegments.last,
          bytes: int.tryParse(prop('getcontentlength')) ?? 0,
          modified: prop('getlastmodified'),
        ),
      );
    }
    backups.sort((a, b) => b.name.compareTo(a.name));
    return backups;
  }

  /// 列出子目录下的文件名集合（目录不存在时返回空集合）。
  Future<Set<String>> listRelativeNames(List<String> dirSegments) async {
    final dir = _relativeUri(dirSegments, trailingSlash: true);
    final response = await _request('PROPFIND', dir, depth: '1');
    if (response.statusCode == 404) return {};
    _check(response, [207]);
    final document = XmlDocument.parse(utf8.decode(response.bodyBytes));
    final names = <String>{};
    for (final item in document.findAllElements(
      'response',
      namespaceUri: 'DAV:',
    )) {
      if (item.findAllElements('collection', namespaceUri: 'DAV:').isNotEmpty) {
        continue;
      }
      final href = item
          .findElements('href', namespaceUri: 'DAV:')
          .firstOrNull
          ?.innerText;
      if (href == null) continue;
      final uri = dir.resolve(href);
      if (uri.origin != dir.origin || uri.resolve('.').path != dir.path) {
        continue;
      }
      final name = uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
      if (name != null && name.isNotEmpty) names.add(name);
    }
    return names;
  }

  Future<Uint8List> _prepareUploadBytesAsync(Uint8List bytes) async {
    if (!config.e2eeEnabled) return bytes;
    if (config.e2eePassphrase.isEmpty) {
      throw const WebDavException('已开启端到端加密，请先填写加密口令');
    }
    try {
      return await E2eeCipher.encryptAsync(bytes, config.e2eePassphrase);
    } on FormatException catch (e) {
      throw WebDavException(e.message);
    }
  }

  Future<Uint8List> _decodeDownloadBytesAsync(Uint8List bytes) async {
    if (!E2eeCipher.isEncrypted(bytes)) {
      // 已开启端到端加密时严禁接收明文远端数据，防止服务端或中间人实施明文降级覆盖。
      if (config.e2eeEnabled) {
        throw const WebDavException('已开启端到端加密，拒绝读取未加密的远端数据');
      }
      return bytes;
    }
    // 未开启 E2EE 时严禁复用残留口令静默解密远端密文，防止后续以明文覆写云端。
    if (!config.e2eeEnabled) {
      throw const WebDavException('远端数据已启用端到端加密，请在 WebDAV 设置中开启加密并填写口令');
    }
    try {
      return await E2eeCipher.decryptAsync(bytes, config.e2eePassphrase);
    } on FormatException catch (e) {
      throw WebDavException(e.message);
    }
  }

  Future<void> upload(String name, Uint8List bytes) async {
    final uri = _relativeUri([name]);
    final payload = await _prepareUploadBytesAsync(bytes);
    _check(
      await _request(
        'PUT',
        uri,
        bytes: payload,
        contentType: config.e2eeEnabled
            ? 'application/octet-stream'
            : 'application/zip',
      ),
      [200, 201, 204],
    );
  }

  Future<Uint8List> download(WebDavBackup backup) async {
    final directory = config.directory;
    if (backup.uri.origin != directory.origin ||
        backup.uri.resolve('.').path != directory.path) {
      throw const WebDavException('备份文件不在当前 WebDAV 目录中');
    }
    final response = await _request('GET', backup.uri);
    _check(response, [200]);
    return _decodeDownloadBytesAsync(response.bodyBytes);
  }

  /// 删除当前 WebDAV 备份目录中的一份远端快照。
  Future<void> delete(WebDavBackup backup) async {
    final directory = config.directory;
    if (backup.uri.origin != directory.origin ||
        backup.uri.resolve('.').path != directory.path) {
      throw const WebDavException('备份文件不在当前 WebDAV 目录中');
    }
    _check(await _request('DELETE', backup.uri), [200, 204, 404]);
  }

  /// 按保留份数清理远端较旧的 Mecard 托管快照（绝不删除其他非 Mecard 命名的 ZIP），返回删除份数。
  Future<int> pruneBackups(int keepCount) async {
    if (keepCount <= 0) return 0;
    final managed = (await listBackups())
        .where((file) => file.isManagedSnapshot)
        .toList();
    if (managed.length <= keepCount) return 0;
    var removed = 0;
    for (final obsolete in managed.skip(keepCount)) {
      await delete(obsolete);
      removed++;
    }
    return removed;
  }

  /// 上传子路径对象，支持 `If-Match` / `If-None-Match: *` 条件写入防止并发覆盖。
  Future<String?> putRelative(
    List<String> segments,
    Uint8List bytes, {
    String contentType = 'application/octet-stream',
    String? ifMatch,
    bool ifNoneMatchAny = false,
  }) async {
    final uri = _relativeUri(segments);
    final headers = <String, String>{
      if (ifMatch != null && ifMatch.isNotEmpty) 'If-Match': ifMatch,
      if (ifNoneMatchAny) 'If-None-Match': '*',
    };
    final payload = await _prepareUploadBytesAsync(bytes);
    final response = await _request(
      'PUT',
      uri,
      bytes: payload,
      contentType: config.e2eeEnabled
          ? 'application/octet-stream'
          : contentType,
      headers: headers.isEmpty ? null : headers,
    );
    if (response.statusCode == 412 || response.statusCode == 409) {
      throw const WebDavConflictException();
    }
    _check(response, [200, 201, 204]);
    final etag = response.headers['etag']?.trim();
    return (etag == null || etag.isEmpty) ? null : etag;
  }

  Future<WebDavObject?> getRelativeWithMeta(List<String> segments) async {
    final uri = _relativeUri(segments);
    final response = await _request('GET', uri);
    if (response.statusCode == 404) return null;
    _check(response, [200]);
    final etag = response.headers['etag']?.trim();
    return WebDavObject(
      bytes: await _decodeDownloadBytesAsync(response.bodyBytes),
      etag: (etag == null || etag.isEmpty) ? null : etag,
      encrypted: E2eeCipher.isEncrypted(response.bodyBytes),
    );
  }

  Future<Uint8List?> getRelative(List<String> segments) async =>
      (await getRelativeWithMeta(segments))?.bytes;

  Future<void> deleteRelative(List<String> segments) async {
    final uri = _relativeUri(segments);
    _check(await _request('DELETE', uri), [200, 204, 404]);
  }
}
