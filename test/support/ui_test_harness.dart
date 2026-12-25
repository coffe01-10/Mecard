import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/domain/recall_grade.dart';
import 'package:mecard/domain/statistics.dart';

import 'apkg_fixture.dart';

/// 模拟文件选择器，直接返回内存生成的 `.apkg` 测试夹具。
class TestApkgPicker extends FilePicker {
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    final bytes = buildApkg(withHistory: true);
    return FilePickerResult([
      PlatformFile(name: '迁移测试.apkg', size: bytes.length, bytes: bytes),
    ]);
  }
}

final Uint8List onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// 可挂起真实异步读写的测试仓库，用于验证拖拽、批量写入与评分期间的加载过渡状态。
class InteractionStore extends AppStore {
  InteractionStore(super.db) : super(loadOfficialDecks: false);
  int countQueries = 0, sessionQueries = 0;
  int cardQueries = 0;
  Completer<void>? countGate, reorderGate, bulkGate, cardsGate, gradeGate;
  Completer<void>? statisticsGate;

  @override
  Future<List<LearningBucket>> learningStatistics({
    StatisticsPeriod period = StatisticsPeriod.day,
    DateTime? at,
    String? deckId,
  }) async {
    await statisticsGate?.future;
    return super.learningStatistics(period: period, at: at, deckId: deckId);
  }

  int bulkCalls = 0, gradeCalls = 0;
  bool failBulk = false;
  final reorderGates = <Completer<void>>[];

  @override
  Future<Map<String, int>> counts(String deckId) async {
    countQueries++;
    await countGate?.future;
    return super.counts(deckId);
  }

  @override
  Future<void> reorderDecks(List<String> ids) async {
    final gate = reorderGates.isEmpty ? reorderGate : reorderGates.removeAt(0);
    await gate?.future;
    await super.reorderDecks(ids);
  }

  @override
  Future<PracticeSession?> practiceSession() {
    sessionQueries++;
    return super.practiceSession();
  }

  @override
  Future<void> bulkUpdate(
    Iterable<String> ids,
    Map<String, dynamic> values,
  ) async {
    bulkCalls++;
    await bulkGate?.future;
    if (failBulk) throw StateError('模拟写入失败');
    await super.bulkUpdate(ids, values);
  }

  @override
  Future<List<StudyCard>> cards({
    required String deckId,
    String search = '',
    String? chapter,
    String? plan,
    String? tag,
    int? flag,
    String? focus,
    bool randomOrder = false,
    CardSort sort = CardSort.original,
    int offset = 0,
    int limit = 60,
  }) async {
    cardQueries++;
    await cardsGate?.future;
    return super.cards(
      deckId: deckId,
      search: search,
      chapter: chapter,
      plan: plan,
      tag: tag,
      flag: flag,
      focus: focus,
      randomOrder: randomOrder,
      sort: sort,
      offset: offset,
      limit: limit,
    );
  }

  @override
  Future<bool> grade(
    RecallGrade grade, {
    required int elapsedMs,
    DateTime? at,
    String? deckId,
    QueueEntry? displayed,
  }) async {
    gradeCalls++;
    await gradeGate?.future;
    return super.grade(
      grade,
      elapsedMs: elapsedMs,
      at: at,
      deckId: deckId,
      displayed: displayed,
    );
  }

  @override
  Future<void> gradePractice(
    RecallGrade grade, {
    int elapsedMs = 0,
    DateTime? at,
  }) async {
    gradeCalls++;
    await gradeGate?.future;
    await super.gradePractice(grade, elapsedMs: elapsedMs, at: at);
  }
}

/// 统一管理每个 UI 测试用例的内存仓库生命周期，支持按需切换到 [InteractionStore]。
class UiStoreHarness {
  AppStore? _store;

  AppStore get store => _store!;

  Future<AppStore> openDefault() async {
    await close();
    final next = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    await next.initialize(legacy: const {});
    _store = next;
    return next;
  }

  Future<InteractionStore> openObserved() async {
    await close();
    final next = InteractionStore(AppDatabase(NativeDatabase.memory()));
    await next.initialize(legacy: const {});
    _store = next;
    return next;
  }

  Future<void> close() async {
    final cur = _store;
    _store = null;
    if (cur != null) {
      cur.dispose();
      await cur.db.close();
    }
  }
}

/// 设置页内容会延伸到浮动顶栏下方，先滚到视口中间再操作，避免点到顶栏。
Future<void> centerInView(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: .5);
  await tester.pumpAndSettle();
}
