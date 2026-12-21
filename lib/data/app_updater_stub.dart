import 'package:http/http.dart' as http;

/// 非 IO 平台（Web）不支持直接落盘并拉起 APK 安装。
Future<String> downloadApkToCache({
  required Uri uri,
  required String fileName,
  required http.Client client,
  String? expectedSha256,
  int? expectedSize,
  void Function(int received, int? total)? onProgress,
  bool Function()? isCancelled,
}) => throw UnsupportedError('当前平台不支持应用内下载安装包，请直接打开下载链接。');
