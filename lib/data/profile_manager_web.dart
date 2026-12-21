import 'dart:convert';

import 'package:web/web.dart' as web;

import 'connection_web.dart';

const _storageKey = 'mecard_profiles_v1';

Future<Map<String, dynamic>?> readProfilesJson() async {
  final raw = web.window.localStorage.getItem(_storageKey);
  if (raw == null || raw.isEmpty) return null;
  final decoded = jsonDecode(raw);
  return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
}

Future<void> writeProfilesJson(Map<String, dynamic> data) async {
  web.window.localStorage.setItem(_storageKey, jsonEncode(data));
}

Future<void> deleteProfileStorage(String profileId) =>
    deleteWebProfileDatabase(profileId);
