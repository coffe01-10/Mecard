import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../storage_names.dart';

const _profilesFileName = 'mecard_profiles.json';

Future<File> _metaFile() async {
  final dir = await getApplicationSupportDirectory();
  await dir.create(recursive: true);
  return File(p.join(dir.path, _profilesFileName));
}

Future<Map<String, dynamic>?> readProfilesJson() async {
  final file = await _metaFile();
  if (!await file.exists()) return null;
  final raw = await file.readAsString();
  final decoded = jsonDecode(raw);
  return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
}

Future<void> writeProfilesJson(Map<String, dynamic> data) async {
  final file = await _metaFile();
  final tmp = File('${file.path}.tmp');
  try {
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(file.path);
  } finally {
    if (await tmp.exists()) await tmp.delete();
  }
}

Future<void> deleteProfileStorage(String profileId) async {
  if (isDefaultProfile(profileId)) return;
  final dir = await getApplicationSupportDirectory();
  final database = profileDatabaseFileName(profileId);
  final recovery = profileRecoveryFileName(profileId);
  for (final name in [
    database,
    '$database-wal',
    '$database-shm',
    recovery,
    '$recovery.tmp',
    '$recovery.bak',
  ]) {
    final file = File(p.join(dir.path, name));
    if (await file.exists()) await file.delete();
  }
}
