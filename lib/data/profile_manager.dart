import 'package:flutter/foundation.dart';

import '../storage_names.dart';
import 'app_store.dart';
import 'profile_manager_native.dart'
    if (dart.library.js_interop) 'profile_manager_web.dart'
    as storage;

/// 独立资料库档案（Profile），各自拥有隔离的 SQLite 数据库、牌组、学习进度与偏好。
class StudyProfile {
  const StudyProfile({
    required this.id,
    required this.name,
    required this.createdAt,
  });

  static const defaultId = defaultProfileId;

  final String id;
  final String name;
  final DateTime createdAt;

  bool get isDefault => id == defaultId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt.toIso8601String(),
  };

  factory StudyProfile.fromJson(Map<String, dynamic> json) => StudyProfile(
    id: json['id'] as String? ?? defaultId,
    name: json['name'] as String? ?? '默认资料库',
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
  );
}

/// 跨平台多资料档案管理器；默认档案 `'default'` 沿用历史数据库路径，零迁移成本。
class ProfileManager extends ChangeNotifier {
  ProfileManager._();
  static final instance = ProfileManager._();

  Future<void>? _loading;
  Future<void> _changes = Future.value();

  /// 由应用启动层提供，删除档案前等正在切换的数据库连接关闭。
  Future<void> Function()? waitForDatabaseSwitch;
  String _activeId = StudyProfile.defaultId;
  List<StudyProfile> _profiles = [
    StudyProfile(
      id: StudyProfile.defaultId,
      name: '默认资料库',
      createdAt: DateTime.fromMillisecondsSinceEpoch(0),
    ),
  ];

  String get activeId => _activeId;
  List<StudyProfile> get profiles => List.unmodifiable(_profiles);
  StudyProfile get activeProfile => _profiles.firstWhere(
    (p) => p.id == _activeId,
    orElse: () => _profiles.first,
  );

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await storage.readProfilesJson();
      if (raw != null) {
        final rawList = raw['profiles'];
        final loaded = <StudyProfile>[
          if (rawList is List)
            for (final item in rawList)
              if (item is Map)
                StudyProfile.fromJson(Map<String, dynamic>.from(item)),
        ];
        if (!loaded.any((p) => p.id == StudyProfile.defaultId)) {
          loaded.insert(
            0,
            StudyProfile(
              id: StudyProfile.defaultId,
              name: '默认资料库',
              createdAt: DateTime.fromMillisecondsSinceEpoch(0),
            ),
          );
        }
        _profiles = loaded;
        final savedActive = raw['activeId'] as String?;
        if (savedActive != null && loaded.any((p) => p.id == savedActive)) {
          _activeId = savedActive;
        }
      }
    } catch (_) {
      // 读取失败回退到默认档案，绝不阻断启动。
    }
    notifyListeners();
  }

  Future<T> _change<T>(Future<T> Function() operation) {
    final next = _changes.then((_) => operation());
    _changes = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> _persist({
    required String activeId,
    required List<StudyProfile> profiles,
  }) async {
    await storage.writeProfilesJson({
      'activeId': activeId,
      'profiles': [for (final p in profiles) p.toJson()],
    });
    _activeId = activeId;
    _profiles = profiles;
    notifyListeners();
  }

  Future<StudyProfile> createProfile(String name) => _change(() async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw const FormatException('档案名称不能为空');
    final id = 'p_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    final created = StudyProfile(
      id: id,
      name: trimmed,
      createdAt: DateTime.now(),
    );
    await _persist(activeId: _activeId, profiles: [..._profiles, created]);
    return created;
  });

  Future<void> renameProfile(String id, String name) => _change(() async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw const FormatException('档案名称不能为空');
    final profiles = [
      for (final p in _profiles)
        if (p.id == id)
          StudyProfile(id: p.id, name: trimmed, createdAt: p.createdAt)
        else
          p,
    ];
    await _persist(activeId: _activeId, profiles: profiles);
  });

  Future<void> switchProfile(String id) => _change(() => _switchProfile(id));

  Future<void> _switchProfile(String id) async {
    if (id == _activeId || !_profiles.any((p) => p.id == id)) return;
    await _persist(activeId: id, profiles: _profiles);
  }

  Future<void> deleteProfile(String id) => _change(() async {
    if (id == StudyProfile.defaultId) {
      throw const FormatException('默认资料库不能删除');
    }
    if (!_profiles.any((p) => p.id == id)) return;
    if (_activeId == id) await _switchProfile(StudyProfile.defaultId);
    await waitForDatabaseSwitch?.call();
    await storage.deleteProfileStorage(id);
    await AppStore.clearProfileWebDavCredentials(id);
    await _persist(
      activeId: _activeId,
      profiles: _profiles.where((p) => p.id != id).toList(),
    );
  });
}
