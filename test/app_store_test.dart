import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/algorithms/fsrs6.dart';
import 'package:mecard/domain/recall_grade.dart';
import 'package:mecard/content/card_syntax.dart';
import 'package:mecard/content/official_decks.dart';
import 'package:mecard/data/app_store.dart';
import 'package:mecard/data/database.dart';
import 'package:mecard/data/profile_manager.dart';
import 'package:mecard/data/recovery_storage.dart';
import 'package:mecard/data/secure_credentials.dart';
import 'package:mecard/domain/entities.dart';
import 'package:mecard/domain/planning.dart';
import 'package:mecard/storage_names.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppStore store;
  final now = DateTime(2026, 10, 21, 9);
  // 按日历日推进，避免夏令时切换造成一小时偏差。
  DateTime addDays(DateTime at, int days) =>
      DateTime(at.year, at.month, at.day + days, at.hour, at.minute);
  setUp(() async {
    store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    await store.initialize(legacy: {});
    await store.putDeck(DeckData(id: 'd', name: '学习', newLimit: 2));
  });
  tearDown(() async {
    store.dispose();
    await store.db.close();
  });
  Future<void> add(String id, {String plan = 'active'}) => store.putCard(
    StudyCard(
      id: id,
      deckId: 'd',
      source: '问题$id\n---\n答案',
      plan: plan,
      createdAt: now,
      enrolledAt: now,
    ),
  );

  Future<void> resetStore() async {
    store.dispose();
    await store.db.close();
    store = AppStore(
      AppDatabase(NativeDatabase.memory()),
      loadOfficialDecks: false,
    );
    await store.initialize(legacy: {});
    await store.putDeck(DeckData(id: 'd', name: '学习', newLimit: 2));
  }

  test('卡片移动、预估评分、按时搜索共享归属与流式导入去重', () async {
    // 1. 移动牌组移除来源关联，保留排期历史和其他共享关联
    {
      await store.putDeck(DeckData(id: 'target', name: '目标'));
      await store.putDeck(DeckData(id: 'shared', name: '共享'));
      await add('move');
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 1, at: now);
      final before = (await store.card('move'))!;
      await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
        'move',
        'shared',
      ]);
      await store.moveCards(['move'], fromDeckId: 'd', toDeckId: 'target');
      expect(await store.cardCount(deckId: 'd'), 0);
      expect(await store.cardIds(deckId: 'd'), isEmpty);
      expect(await store.cardIds(deckId: 'target'), ['move']);
      expect(await store.cardIds(deckId: 'shared'), ['move']);
      final after = (await store.card('move'))!;
      expect(after.deckId, 'target');
      expect(after.state, before.state);
      expect(after.dueAt, before.dueAt);
      expect(after.plan, before.plan);
      expect(await store.historyFor('move'), hasLength(1));
      expect(await store.setting('undo'), isNull);
      await store.putCard(after.withValues({'favorite': true}));
      expect(await store.cardCount(deckId: 'd'), 0);
      await store.restore(await store.backup());
      expect(await store.cardCount(deckId: 'd'), 0);
      expect(await store.cardIds(deckId: 'target'), ['move']);
    }

    // 2. 评分间隔预估不写入数据，四种评分与真实排期一致
    await resetStore();
    {
      for (final grade in RecallGrade.values) {
        await add(grade.name);
      }
      final first = (await store.card(RecallGrade.know.name))!;
      final forecasts = await store.reviewIntervals(first, at: now);
      expect((await store.card(first.id))!.state, isNull);
      expect(await store.historyFor(first.id), isEmpty);
      expect(await store.session(), isNull);
      for (final grade in RecallGrade.values) {
        await store.putDeck(DeckData(id: 'd', name: '学习', newLimit: 20));
        // 只把当前待验证的卡加入队列，逐一比较预估和落库日期。
        await store.clearSetting('session');
        await store.bulkUpdate(RecallGrade.values.map((g) => g.name), {
          'plan': 'library',
        });
        await store.bulkUpdate([grade.name], {'plan': 'active'});
        await store.prepareSession(at: now);
        await store.grade(grade, elapsedMs: 1, at: now);
        final c = (await store.card(grade.name))!;
        expect(c.dueAt, addDays(now, forecasts[grade]!));
      }
      final trained = (await store.card(RecallGrade.know.name))!;
      final later = now.add(const Duration(days: 9));
      final next = await store.reviewIntervals(trained, at: later);
      await store.bulkUpdate(RecallGrade.values.map((g) => g.name), {
        'plan': 'library',
      });
      await store.bulkUpdate([trained.id], {'plan': 'active'});
      await store.clearSetting('session');
      await store.prepareSession(at: later);
      await store.grade(RecallGrade.vague, elapsedMs: 1, at: later);
      expect(
        (await store.card(trained.id))!.dueAt,
        addDays(later, next[RecallGrade.vague]!),
      );
    }

    // 3. 按新增时间搜索能跳过整页过期卡，并只汇总当前分组的共享归属
    await resetStore();
    {
      await store.putDeck(DeckData(id: 'other', name: '副本', group: '备考'));
      final yesterday = DateTime.now().subtract(const Duration(days: 8));
      for (var i = 0; i < 4; i++) {
        await store.putCard(
          StudyCard(
            id: 'c$i',
            deckId: 'd',
            source: '政治经济学$i',
            chapter: i == 2 ? '第一章节' : '',
            createdAt: i < 2 ? yesterday : null,
            tags: ['标签$i'],
          ),
        );
      }
      await store.shareCardsToDeck(['c2'], 'other');
      final hits = await store.searchCards('added:7', limit: 2);
      expect(hits.map((hit) => hit.card.id), ['c2', 'c3']);
      expect(hits.first.deckNames, unorderedEquals(['学习', '副本']));
      final grouped = await store.searchCards('政治经济学', group: '备考');
      expect(grouped.single.card.id, 'c2');
      expect(grouped.single.deckNames, ['副本']);
      final chapterHits = await store.searchCards('added:7 第一章节', limit: 1);
      expect(chapterHits.map((hit) => hit.card.id), ['c2']);
      final counts = await store.countsByDeck();
      expect(counts['d']!['total'], 4);
      expect(counts['other']!['total'], 1);
      expect((await store.totalCounts())['total'], 4);
      expect(await store.tags('other'), ['标签2']);
    }

    // 4. 列表和流式导入都精确跳过共享卡和跨批重复，保留同题不同原文
    await resetStore();
    {
      await store.putDeck(DeckData(id: 'b', name: '第二组'));
      await add('old');
      await store.shareCardsToDeck(['old'], 'b');
      const old = ImportEntry('问题old\n---\n答案');
      const other = ImportEntry('问题old\n---\n答案 ');
      final entries = [
        old,
        other,
        for (var i = 0; i < 130; i++) ImportEntry('内容$i'),
        other,
      ];
      expect(await store.importEntries('b', entries), (added: 131, skipped: 2));
      expect(
        await store.importEntries(
          'b',
          const [],
          entryStream: Stream.fromIterable([
            ...entries,
            const ImportEntry('新增'),
            const ImportEntry('新增'),
          ]),
        ),
        (added: 1, skipped: entries.length + 1),
      );
      expect(
        await store.importEntries('b', [other, other], keepDuplicates: true),
        (added: 2, skipped: 0),
      );
    }
  });

  test('旗标时间回拨、新卡三种顺序、前缀搜索、编辑保序与牌组顺序落库', () async {
    // 1. 批量旗标与入计划保留复习数据，系统时间回拨仍推进版本且重复旗标不写入
    {
      final future = DateTime.utc(2099, 1, 2, 3, 4, 5, 6, 789);
      await store.putCard(
        StudyCard(
          id: 'v',
          deckId: 'd',
          source: '原文',
          lastReview: future,
          firstLearned: now,
          tags: const ['旧标签'],
          mnemonic: '提示',
          favorite: true,
        ),
      );
      expect(await store.setCardFlag(['v', 'v', 'missing'], 4), 1);
      final flagged = (await store.card('v'))!;
      expect(flagged.updatedAt!.isAfter(future), isTrue);
      expect(await store.setCardFlag(['v'], 4), 0);
      expect((await store.card('v'))!.updatedAt, flagged.updatedAt);
      await store.enroll(['v']);
      final enrolled = (await store.card('v'))!;
      expect(enrolled.updatedAt!.isAfter(flagged.updatedAt!), isTrue);
      expect(enrolled.enrolledAt, isNotNull);
      expect(enrolled.lastReview, future);
      expect(enrolled.mnemonic, '提示');
      expect(enrolled.favorite, isTrue);
      expect(enrolled.tags, ['旧标签']);
      expect(await store.setCardFlag(['v'], 0), 1);
      expect((await store.card('v'))!.flag, 0);
      expect((await store.countsByDeck())['d']!['learned'], 1);
    }

    // 2. 新卡三种顺序可持久化，穿插续学和重学位置稳定，首轮进度不倒退
    await resetStore();
    {
      await store.putDeck(DeckData(id: 'd', name: '学习', newLimit: 20));
      for (var i = 0; i < 3; i++) {
        await add('new$i');
        await store.putCard(
          StudyCard(
            id: 'review$i',
            deckId: 'd',
            source: '旧$i',
            plan: 'active',
            firstLearned: now.subtract(const Duration(days: 10)),
            lastReview: now.subtract(const Duration(days: 2)),
            dueAt: now,
          ),
        );
      }
      expect((await store.prepareSession(at: now)).queue.map((e) => e.stage), [
        'review',
        'review',
        'review',
        'new',
        'new',
        'new',
      ]);
      store.preferences.newCardOrder = 'newFirst';
      await store.savePreferences();
      expect((await store.prepareSession(at: now)).queue.map((e) => e.stage), [
        'new',
        'new',
        'new',
        'review',
        'review',
        'review',
      ]);
      store.preferences.newCardOrder = 'mixed';
      await store.savePreferences();
      expect(
        Preferences.fromJson(jsonDecode((await store.setting('preferences'))!))
            .newCardOrder,
        'mixed',
      );
      final mixed = await store.prepareSession(at: now);
      expect(mixed.queue.map((e) => e.stage), [
        'review',
        'new',
        'review',
        'new',
        'review',
        'new',
      ]);
      await store.grade(RecallGrade.forgot, elapsedMs: 1, at: now);
      final after = (await store.session())!;
      expect(after.firstPassProgress, closeTo(1 / 6, .00001));
      expect(after.queue.first.stage, 'new');
      expect((await store.prepareSession(at: now)).toJson(), after.toJson());
      final scoped = await store.deckSession('d', at: now);
      expect(scoped.firstPassProgress, after.firstPassProgress);
      await store.grade(RecallGrade.know, elapsedMs: 1, at: now);
      expect((await store.prepareSession(at: now)).queue.first.stage, 'review');
      expect(
        (await store.session())!.firstPassProgress,
        closeTo(2 / 6, .00001),
      );
      await store.undo();
      expect(
        (await store.session())!.firstPassProgress,
        after.firstPassProgress,
      );
    }

    // 3. 搜索单词时开头命中优先，计数与全选编号使用同一筛选
    await resetStore();
    {
      for (final (id, source) in [
        ('a', 'reaction\n---\nn. 反应'),
        ('b', 'act\n---\nv. 行动'),
        ('c', 'factor\n---\nn. 因素'),
        ('d', 'action\n---\nn. 行动'),
      ]) {
        await store.putCard(StudyCard(id: id, deckId: 'd', source: source));
      }
      expect(
        (await store.cards(deckId: 'd', search: ' act ')).map((c) => c.id),
        ['b', 'd', 'a', 'c'],
      );
      expect(await store.cardCount(deckId: 'd', search: 'act'), 4);
      expect(await store.cardCount(deckId: 'd', search: '行动'), 2);
      expect(await store.cardIds(deckId: 'd', search: '行动'), ['b', 'd']);
    }

    // 4. 加入计划、编辑和评分保留卡片顺序，分页不跳卡
    await resetStore();
    {
      for (final id in ['a', 'b', 'c', 'd']) {
        await add(id, plan: 'library');
      }
      await store.bulkUpdate(['a', 'b'], {'plan': 'active'});
      expect((await store.cards(deckId: 'd', limit: 2)).map((c) => c.id), [
        'a',
        'b',
      ]);
      expect((await store.cards(deckId: 'd', offset: 2)).map((c) => c.id), [
        'c',
        'd',
      ]);
      await store.putCard(
        (await store.card('b'))!.withValues({'source': '编辑后的内容\n---\n答案'}),
      );
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 1000, at: now);
      expect((await store.cards(deckId: 'd')).map((c) => c.id), [
        'a',
        'b',
        'c',
        'd',
      ]);
      expect((await store.card('b'))!.source, contains('编辑后的内容'));
    }

    // 5. 牌组顺序落库，旧数据保留原顺序，备份恢复和重新初始化不丢失
    await resetStore();
    {
      for (final id in ['a', 'b']) {
        await store.putDeck(DeckData.fromJson({'id': id, 'name': id}));
      }
      expect((await store.decks()).map((d) => d.id), ['d', 'a', 'b']);
      await store.reorderDecks(['b', 'd', 'a']);
      final backup = await store.backup();
      await store.reorderDecks(['a', 'b', 'd']);
      await store.restore(backup);
      await store.initialize(legacy: {});
      expect((await store.decks()).map((d) => d.id), ['b', 'd', 'a']);
      expect((await store.decks()).map((d) => d.sortOrder), [0, 1, 2]);
    }
  });

  test('外观偏好恢复、资料库导入去重、当日重学间隔与每日新卡额度', () async {
    // 1. 外观选项保存后可恢复，旧设置保留默认值
    {
      store.preferences
        ..liquidGlass = 'standard'
        ..floatingNavigation = false
        ..tabAnimation = 'fade'
        ..pureBlack = true
        ..colorStyle = 'neutral'
        ..textScale = 1.2
        ..fontFamily = 'serif'
        ..cardLayout = 'spacious';
      store.preferences
        ..dockOpacity = .3
        ..dockBlur = 24
        ..relearnGap = 5
        ..studyHaptics = false
        ..showStudyProgress = false
        ..showRecallHint = false
        ..studyReminder = true
        ..reminderHour = 21
        ..reminderMinute = 35
        ..practiceLimit = 50
        ..defaultReviewLimit = 40
        ..practiceShuffle = false;
      await store.savePreferences();
      final restored = Preferences.fromJson(
        jsonDecode((await store.setting('preferences'))!)
            as Map<String, dynamic>,
      );
      expect(restored.liquidGlass, 'standard');
      expect(restored.floatingNavigation, isFalse);
      expect(restored.tabAnimation, 'fade');
      expect(restored.pureBlack, isTrue);
      expect(restored.colorStyle, 'neutral');
      expect(restored.textScale, 1.2);
      expect(restored.fontFamily, 'serif');
      expect(restored.cardLayout, 'spacious');
      expect(restored.dockOpacity, .3);
      expect(restored.dockBlur, 24);
      expect(restored.relearnGap, 5);
      expect(restored.studyHaptics, isFalse);
      expect(restored.showStudyProgress, isFalse);
      expect(restored.showRecallHint, isFalse);
      expect(restored.studyReminder, isTrue);
      expect(restored.reminderHour, 21);
      expect(restored.reminderMinute, 35);
      expect((restored.practiceLimit, restored.practiceShuffle), (50, false));
      expect(restored.defaultReviewLimit, 40);
      expect((await store.createDeck('默认复习额度')).reviewLimit, 40);
      final legacy = Preferences.fromJson({'theme': 'dark', 'fontSize': 22});
      expect(legacy.theme, 'dark');
      expect(legacy.defaultReviewLimit, isNull);
      expect(
        DeckData.fromJson({'id': 'old', 'name': '旧牌组'}).reviewLimit,
        isNull,
      );
      expect(legacy.fontSize, 22);
      expect(legacy.cardLayout, 'compact');
      expect(legacy.liquidGlass, 'ultra');
      expect(legacy.relearnGap, 3);
      expect(legacy.dockBlur, 16);
      expect(legacy.studyReminder, isFalse);
      expect((legacy.reminderHour, legacy.reminderMinute), (20, 0));
      expect((legacy.practiceLimit, legacy.practiceShuffle), (20, true));
    }

    // 2. 资料库不自动加入计划，重复导入可跳过或保留
    await resetStore();
    {
      final one = await store.importCards('d', ['A', 'A', 'B']);
      expect(one.added, 2);
      expect(one.skipped, 1);
      expect((await store.prepareSession(at: now)).queue, isEmpty);
      final two = await store.importCards('d', ['A'], keepDuplicates: true);
      expect(two.added, 1);
    }

    // 3. 当日重学使用设置中的间隔，重进仍保留队列
    await resetStore();
    {
      await store.putDeck(DeckData(id: 'd', name: '学习', newLimit: 5));
      for (final id in ['a', 'b', 'c', 'd', 'e']) {
        await add(id);
      }
      store.preferences.relearnGap = 1;
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.forgot, elapsedMs: 1000, at: now);
      final queue = (await store.prepareSession(at: now)).queue;
      expect(queue.map((e) => e.cardId), ['b', 'a', 'c', 'd', 'e']);
      expect(queue[1].stage, 'relearn');
    }

    // 4. 反复进入不突破每日新卡额度
    await resetStore();
    {
      await add('a');
      await add('b');
      await add('c');
      expect((await store.prepareSession(at: now)).queue.length, 2);
      await store.grade(RecallGrade.know, elapsedMs: 1000, at: now);
      expect((await store.prepareSession(at: now)).queue.map((e) => e.cardId), [
        'b',
      ]);
      await store.grade(RecallGrade.know, elapsedMs: 1000, at: now);
      expect((await store.prepareSession(at: now)).queue, isEmpty);
      expect(
        (await store.prepareSession(at: now.add(const Duration(days: 1)))).queue
            .any((e) => e.cardId == 'c'),
        isTrue,
      );
    }
  });

  test('复习上限与共享卡额度、重学状态保持与撤销恢复额度', () async {
    // 1. 复习上限独立于新学和重学，重进不超额，撤销、调整和跨日恢复额度
    {
      final yesterday = now.subtract(const Duration(days: 1));
      await store.putDeck(DeckData(id: 'd', name: '学习', newLimit: 3));
      for (final id in ['r1', 'r2', 'r3']) {
        await add(id);
      }
      await store.prepareSession(at: yesterday);
      for (var i = 0; i < 3; i++) {
        await store.grade(RecallGrade.know, elapsedMs: 100, at: yesterday);
      }
      for (var i = 1; i <= 3; i++) {
        final card = (await store.card('r$i'))!;
        await store.putCard(
          card.withValues({
            'dueAt': now.subtract(Duration(days: 4 - i)).toIso8601String(),
          }),
        );
      }
      Future<void> limit(int? value) async => store.putDeck(
        DeckData.fromJson({
          ...(await store.deck('d'))!.toJson(),
          'newLimit': 1,
          'reviewLimit': value,
        }),
      );
      await limit(1);
      await add('new');
      var session = await store.prepareSession(at: now);
      expect(session.queue.map((e) => (e.cardId, e.stage)), [
        ('r1', 'review'),
        ('new', 'new'),
      ]);
      final held = (await store.card('r2'))!.toJson();
      await store.grade(RecallGrade.forgot, elapsedMs: 100, at: now);
      expect(await store.undo(), isTrue);
      expect((await store.prepareSession(at: now)).queue.first.cardId, 'r1');
      await store.grade(RecallGrade.forgot, elapsedMs: 100, at: now);
      await limit(0);
      for (var i = 0; i < 3; i++) {
        session = await store.prepareSession(at: now);
        expect(session.queue.map((e) => e.stage), ['new', 'relearn']);
      }
      await limit(1);
      await store.grade(RecallGrade.know, elapsedMs: 100, at: now);
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 100, at: now);
      expect((await store.overview(at: now))['remaining'], 0);
      expect((await store.card('r2'))!.toJson(), held);
      await limit(2);
      expect((await store.prepareSession(at: now)).queue.single.cardId, 'r2');
      await limit(null);
      expect(
        (await store.prepareSession(at: now)).queue.map((e) => e.cardId),
        unorderedEquals(['r2', 'r3']),
      );
      await limit(1);
      session = await store.prepareSession(
        at: now.add(const Duration(days: 1)),
      );
      expect(session.queue.where((e) => e.stage == 'review').length, 1);
    }

    // 2. 共享卡片复习上限按所在牌组计算，并与积压恢复取较小安排
    await resetStore();
    {
      final yesterday = now.subtract(const Duration(days: 1));
      await add('shared');
      await store.prepareSession(at: yesterday);
      await store.grade(RecallGrade.know, elapsedMs: 100, at: yesterday);
      final card = (await store.card('shared'))!;
      await store.putCard(
        card.withValues({'dueAt': yesterday.toIso8601String()}),
      );
      await store.putDeck(DeckData(id: 'd', name: '学习', reviewLimit: 0));
      expect((await store.prepareSession(at: now)).queue, isEmpty);
      await store.putDeck(DeckData(id: 'other', name: '共享牌组', reviewLimit: 1));
      await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
        'shared',
        'other',
      ]);
      expect(
        (await store.prepareSession(at: now)).queue.single.cardId,
        'shared',
      );
      await store.grade(RecallGrade.know, elapsedMs: 100, at: now);
      await store.undo();
      for (var i = 0; i < 3; i++) {
        await store.putCard(
          StudyCard(
            id: 'backlog$i',
            deckId: 'other',
            source: '积压$i',
            plan: 'active',
            state: card.state,
            firstLearned: yesterday,
            lastReview: yesterday,
            dueAt: yesterday.add(Duration(minutes: i + 1)),
          ),
        );
      }
      await store.saveLearningPlan(
        LearningPlanSettings(recoveryUntil: now.add(const Duration(days: 1))),
      );
      expect((await store.prepareSession(at: now)).queue.length, 1);
      await store.putDeck(DeckData(id: 'other', name: '共享牌组', reviewLimit: 10));
      expect((await store.prepareSession(at: now)).queue.length, 2);
    }

    // 3. 新加入计划的共享卡片从首页进入学习时不被其他牌组额度移除
    await resetStore();
    {
      await store.putDeck(DeckData(id: 'd', name: '已达上限', newLimit: 0));
      await store.putDeck(DeckData(id: 'shared', name: '待学习', newLimit: 2));
      await add('new-shared', plan: 'library');
      await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
        'new-shared',
        'shared',
      ]);
      await store.prepareSession(at: now);
      await store.bulkUpdate(['new-shared'], {'plan': 'active'});
      expect((await store.overview(at: now))['remaining'], 1);
      for (var i = 0; i < 3; i++) {
        expect(
          (await store.prepareSession(at: now)).queue.map((e) => e.cardId),
          ['new-shared'],
        );
      }
    }

    // 4. 重学不改记忆状态，撤销恢复日志、队列和额度
    await resetStore();
    {
      await add('a');
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.forgot, elapsedMs: 1200, at: now);
      final scheduled = await store.card('a');
      expect((await store.session())!.queue.single.stage, 'relearn');
      expect((await store.session())!.completed, 0);
      expect((await store.session())!.firstPassProgress, 1);
      await store.grade(
        RecallGrade.know,
        elapsedMs: 900,
        at: now.add(const Duration(minutes: 3)),
      );
      expect((await store.card('a'))!.state, scheduled!.state);
      expect((await store.card('a'))!.dueAt, scheduled.dueAt);
      expect((await store.historyFor('a')).length, 1);
      expect((await store.session())!.queue, isEmpty);
      expect((await store.session())!.firstPassProgress, 1);
      expect(await store.undo(), isTrue);
      expect((await store.session())!.queue.single.stage, 'relearn');
      expect(
        (await store.db.rows(
          "SELECT count(*) n FROM reviews WHERE kind='practice'",
        )).first['n'],
        0,
      );
    }

    // 5. 撤销首次评分恢复新卡额度
    await resetStore();
    {
      await add('a');
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 1, at: now);
      await store.undo();
      expect((await store.card('a'))!.firstLearned, isNull);
      expect((await store.card('a'))!.state, isNull);
      expect(await store.historyFor('a'), isEmpty);
      expect((await store.prepareSession(at: now)).queue.single.cardId, 'a');
    }
  });

  test('隔夜到期正式评分、日切边界重算、只提交屏幕卡与零额度巩固', () async {
    // 1. 隔夜到期卡的第一次回忆直接正式评分，支持撤销及旧日志
    {
      final night = DateTime(2026, 10, 20, 22);
      await add('a');
      await store.prepareSession(at: night);
      await store.grade(RecallGrade.forgot, elapsedMs: 1, at: night);
      final before = (await store.card('a'))!;
      final carried = await store.prepareSession(at: now);
      expect(carried.queue.single.stage, 'review');
      expect(carried.firstPassTotal, 1);
      final overview = await store.overview(at: now);
      expect(overview['remaining'], 1);
      expect(overview['relearn'], 0);
      expect(overview['decks'], {'d': 1});
      final intervals = await store.reviewIntervals(before, at: now);
      expect(intervals[RecallGrade.know], 4);
      await store.grade(RecallGrade.know, elapsedMs: 1, at: now);
      expect((await store.session())!.completed, 1);
      expect((await store.deckSession('d', at: now)).completed, 1);
      expect((await store.card('a'))!.dueAt, now.add(const Duration(days: 4)));
      expect((await store.session())!.queue, isEmpty);
      expect((await store.studySummary(at: now))['practice'], 0);
      expect(await store.undo(), isTrue);
      expect((await store.card('a'))!.state, before.state);
      expect(
        (await store.prepareSession(at: now)).queue.single.stage,
        'review',
      );
      await store.grade(RecallGrade.know, elapsedMs: 1, at: now);
      final after = (await store.card('a'))!;
      final original = await store.reviewIntervals(after, at: after.dueAt);
      await store.db.customStatement(
        r"UPDATE reviews SET payload=json_remove(payload,'$.interval_days','$.study_day') WHERE kind='formal'",
      );
      expect((await store.historyFor('a')).map((r) => r['interval_days']), [
        0,
        1,
      ]);
      await store.putCard(after.withValues({'state': null}));
      expect(
        await store.reviewIntervals((await store.card('a'))!, at: after.dueAt),
        original,
      );
    }

    // 2. 日切前已展示的巩固按原阶段提交，当天不再重复考查
    await resetStore();
    {
      final night = DateTime(2026, 10, 21, 3, 59);
      final morning = DateTime(2026, 10, 21, 4, 1);
      await add('a');
      await store.prepareSession(at: night);
      await store.grade(RecallGrade.forgot, elapsedMs: 1, at: night);
      final shown = (await store.session())!.queue.single;
      expect(shown.stage, 'relearn');
      final before = (await store.card('a'))!;
      expect(
        await store.grade(
          RecallGrade.know,
          elapsedMs: 1,
          at: morning,
          displayed: shown,
        ),
        isTrue,
      );
      expect((await store.card('a'))!.state, before.state);
      expect((await store.prepareSession(at: morning)).queue, isEmpty);
      expect((await store.studySummary(at: morning))['practice'], 1);
      expect((await store.historyFor('a')), hasLength(1));
    }

    // 3. 修改日切后，全局和牌组按新边界重算首轮进度
    await resetStore();
    {
      final early = DateTime(2026, 10, 21, 3);
      final morning = DateTime(2026, 10, 21, 8);
      await add('a');
      await add('b');
      await store.prepareSession(at: early);
      await store.grade(RecallGrade.know, elapsedMs: 1, at: early);

      Future<void> check(DateTime at, int started) async {
        for (final s in [
          await store.prepareSession(at: at),
          await store.deckSession('d', at: at),
        ]) {
          expect(s.started, started);
          expect(s.firstPassTotal, started + 1);
        }
      }

      store.preferences.dayStartHour = 0;
      await store.savePreferences();
      await check(early, 1);
      await check(morning, 1);
      // 这次修改后学习日名称相同，但凌晨的回答已在新边界之外。
      store.preferences.dayStartHour = 4;
      await store.savePreferences();
      await check(morning, 0);
    }

    // 4. 日切时只提交屏幕上的卡，保留当天首轮和撤销
    await resetStore();
    {
      final night = DateTime(2026, 10, 21, 3, 59);
      final morning = DateTime(2026, 10, 21, 4, 1);
      await add('a');
      final old = await store.prepareSession(at: night);
      await store.putCard(
        StudyCard(
          id: 'due',
          deckId: 'd',
          source: '到期',
          plan: 'active',
          firstLearned: DateTime(2026, 10, 1),
          dueAt: morning,
        ),
      );
      expect(
        await store.grade(
          RecallGrade.know,
          elapsedMs: 1,
          at: morning,
          displayed: old.queue.first,
        ),
        true,
      );
      expect((await store.prepareSession(at: morning)).started, 1);
      expect((await store.historyFor('due')), isEmpty);
      expect(await store.historyFor('a'), hasLength(1));
      expect(await store.undo(), true);
      expect(await store.historyFor('a'), isEmpty);
      expect((await store.session())!.day, store.studyDayKey(morning));
    }

    // 5. 零额度可单独巩固，当天已巩固的卡次日再正式复习
    await resetStore();
    {
      final yesterday = now.subtract(const Duration(days: 1));
      await add('a');
      await store.prepareSession(at: yesterday);
      await store.grade(RecallGrade.forgot, elapsedMs: 1, at: yesterday);
      final before = (await store.card('a'))!;
      expect(
        (await store.prepareSession(at: now)).queue.single.stage,
        'review',
      );
      await store.putDeck(DeckData(id: 'd', name: '学习', reviewLimit: 0));
      final carried = await store.prepareSession(at: now);
      expect(carried.queue.single.stage, 'relearn');
      await store.grade(RecallGrade.know, elapsedMs: 1, at: now);
      Future<void> completed(int n) async {
        final global = await store.prepareSession(at: now);
        expect(global.completed, n);
        expect((await store.deckSession('d', at: now)).completed, n);
      }

      await completed(1);
      await store.putDeck(DeckData(id: 'd', name: '学习', reviewLimit: 1));
      await completed(1);
      expect((await store.session())!.queue, isEmpty);
      expect((await store.card('a'))!.state, before.state);
      expect((await store.card('a'))!.dueAt, before.dueAt);
      expect((await store.historyFor('a')), hasLength(1));
      final tomorrow = now.add(const Duration(days: 1));
      expect(
        (await store.prepareSession(at: tomorrow)).queue.single.stage,
        'review',
      );
    }
  });

  test('积压恢复巩固、旧卡换参重放、间隔基线、复习优先与凌晨日切重置', () async {
    // 1. 积压恢复选中跨日巩固卡，正式评为模糊后按本牌组间隔巩固
    {
      final earlier = now.subtract(const Duration(days: 2));
      await add('a');
      await store.prepareSession(at: earlier);
      await store.grade(RecallGrade.forgot, elapsedMs: 1, at: earlier);
      await store.saveLearningPlan(
        LearningPlanSettings(recoveryUntil: now, pauseNew: false),
      );
      await add('b');
      await add('c');
      store.preferences.relearnGap = 2;
      final s = await store.deckSession('d', at: now);
      expect(s.queue.first.stage, 'review');
      await store.grade(RecallGrade.vague, elapsedMs: 1, at: now, deckId: 'd');
      final next = await store.deckSession('d', at: now);
      expect(next.queue.map((e) => e.cardId), ['b', 'c', 'a']);
      expect(next.queue.last.stage, 'relearn');
      expect(
        (await store.historyFor('a')).last['grade'],
        RecallGrade.vague.appCode,
      );
      expect(next.firstPassTotal, s.firstPassTotal);
    }

    // 2. 缺日志的旧卡继续沿用状态，换参数重放仍保留起点
    await resetStore();
    {
      const seed = MemoryState(difficulty: 4, stability: 40);
      const model = Fsrs6();
      await store.putCard(
        StudyCard(
          id: 'old',
          deckId: 'd',
          source: '旧卡',
          plan: 'active',
          state: seed.toJsonString(),
          firstLearned: now.subtract(const Duration(days: 80)),
          lastReview: now.subtract(const Duration(days: 40)),
          dueAt: now,
        ),
      );
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 1, at: now);
      final state = model.review(seed, RecallGrade.know, 40);
      final old = (await store.card('old'))!;
      expect(old.state, state.toJsonString());
      final params = [...kFsrs6DefaultParams]..[8] = 2.0;
      await store.putDeck(DeckData(id: 'd', name: '学习', params: params));
      final revised = Fsrs6(params);
      final refreshed = revised.review(seed, RecallGrade.know, 40);
      expect((await store.card('old'))!.state, refreshed.toJsonString());
      final next = await store.reviewIntervals(
        old,
        at: now.add(const Duration(days: 30)),
      );
      for (final grade in RecallGrade.values) {
        expect(
          next[grade],
          revised.nextInterval(revised.review(refreshed, grade, 30).stability),
        );
      }
    }

    // 3. 间隔基于上次正式复习而不是到期日
    await resetStore();
    {
      await add('a');
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 500, at: now);
      final c = (await store.card('a'))!;
      final later = now.add(const Duration(days: 8));
      await store.putCard(
        c.withValues({
          'dueAt': now.add(const Duration(days: 5)).toIso8601String(),
        }),
      );
      await store.prepareSession(at: later);
      await store.grade(RecallGrade.know, elapsedMs: 500, at: later);
      expect((await store.historyFor('a')).last['interval_days'], 8);
    }

    // 4. 复习先于新学，重学插入三张之后
    await resetStore();
    {
      await store.putDeck(DeckData(id: 'd', name: '学习', newLimit: 10));
      for (final id in ['a', 'b', 'c', 'd', 'e']) {
        await add(id);
      }
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.forgot, elapsedMs: 1, at: now);
      expect((await store.session())!.queue.map((e) => e.cardId), [
        'b',
        'c',
        'd',
        'a',
        'e',
      ]);
      expect((await store.prepareSession(at: now)).queue.map((e) => e.cardId), [
        'b',
        'c',
        'd',
        'a',
        'e',
      ]);
    }

    // 5. 跨日保留未完成重学，暂停卡不再出队
    await resetStore();
    {
      await add('a');
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.vague, elapsedMs: 1, at: now);
      expect(
        (await store.prepareSession(at: now.add(const Duration(days: 1))))
            .queue
            .single
            .stage,
        'relearn',
      );
      await store.bulkUpdate(['a'], {'plan': 'paused'});
      expect(
        (await store.prepareSession(at: now.add(const Duration(days: 1))))
            .queue,
        isEmpty,
      );
    }

    // 6. 凌晨学习仍属前一天，到设定时刻才重置额度和撤销
    await resetStore();
    {
      await add('a');
      await add('b');
      await add('c');
      final night = DateTime(2026, 10, 21, 23, 40);
      await store.prepareSession(at: night);
      await store.grade(RecallGrade.know, elapsedMs: 1, at: night);
      await store.grade(RecallGrade.know, elapsedMs: 1, at: night);
      final lateNight = DateTime(2026, 10, 22, 1, 30);
      expect((await store.prepareSession(at: lateNight)).queue, isEmpty);
      expect(await store.setting('undo'), isNotNull);
      expect((await store.studySummary(at: lateNight))['formal'], 2);
      final morning = DateTime(2026, 10, 22, 4);
      expect(
        (await store.prepareSession(at: morning)).queue.map((e) => e.cardId),
        ['c'],
      );
      expect(await store.setting('undo'), isNull);
      store.preferences.dayStartHour = 0;
      expect(store.studyDayKey(lateNight), '2026-10-22');
    }
  });

  test('牌组独立学习、熟知与暂停撤销、分散恢复到期、事务回滚与并发评分保护', () async {
    // 1. 按牌组学习只取该牌组卡片，重学间隔按本牌组计数，其余留在今日队列
    {
      await store.putDeck(DeckData(id: 'd', name: '学习', newLimit: 5));
      await store.putDeck(DeckData(id: 'e', name: '另一副', newLimit: 5));
      for (final id in ['a', 'b', 'c']) {
        await add(id);
      }
      for (final id in ['x', 'y']) {
        await store.putCard(
          StudyCard(id: id, deckId: 'e', source: id, plan: 'active'),
        );
      }
      store.preferences.relearnGap = 1;
      expect((await store.overview(at: now))['decks'], {'d': 3, 'e': 2});
      var session = await store.deckSession('e', at: now);
      expect(session.queue.map((e) => e.cardId), ['x', 'y']);
      await store.grade(RecallGrade.forgot, elapsedMs: 1, at: now, deckId: 'e');
      session = await store.deckSession('e', at: now);
      expect(session.firstPassProgress, .5);
      expect((await store.deckSession('d', at: now)).firstPassProgress, 0);
      expect(session.queue.map((e) => (e.cardId, e.stage)), [
        ('y', 'new'),
        ('x', 'relearn'),
      ]);
      await store.grade(RecallGrade.know, elapsedMs: 1, at: now, deckId: 'e');
      await store.grade(RecallGrade.know, elapsedMs: 1, at: now, deckId: 'e');
      session = await store.deckSession('e', at: now);
      expect(session.queue, isEmpty);
      expect(session.completed, 2);
      expect((await store.session())!.queue.map((e) => e.cardId), [
        'a',
        'b',
        'c',
      ]);
    }

    // 2. 已掌握按熟知评分推迟，暂停当前卡可连同队列位置撤销
    await resetStore();
    {
      await add('a');
      await add('b');
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.familiar, elapsedMs: 1, at: now);
      final easy = (await store.card('a'))!;
      expect(easy.dueAt!.isAfter(now.add(const Duration(days: 2))), isTrue);
      expect((await store.historyFor('a')).single['grade'], 4);
      await store.pauseQueued(at: now);
      expect((await store.card('b'))!.plan, 'paused');
      expect((await store.prepareSession(at: now)).queue, isEmpty);
      expect(await store.undo(), isTrue);
      expect((await store.card('b'))!.plan, 'active');
      expect((await store.session())!.queue.single.cardId, 'b');
      expect((await store.historyFor('a')).length, 1);
    }

    // 3. 跨日暂停仍只作用于显示的卡，刷新后可撤销到当天队列
    await resetStore();
    {
      final before = DateTime(2026, 10, 21, 3, 59);
      final after = DateTime(2026, 10, 21, 4, 1);
      await add('shown');
      final shown = (await store.prepareSession(at: before)).queue.first;
      await store.putCard(
        StudyCard(
          id: 'due',
          deckId: 'd',
          source: '到期',
          plan: 'active',
          firstLearned: before,
          dueAt: after,
        ),
      );
      expect(
        await store.pauseQueued(at: after, displayed: shown, deckId: 'd'),
        true,
      );
      expect(
        (await store.prepareSession(at: after)).queue.single.cardId,
        'due',
      );
      expect(await store.undo(), true);
      expect((await store.card('shown'))!.plan, 'active');
      final restored = (await store.session())!;
      expect(restored.day, store.studyDayKey(after));
      expect(restored.queue.map((e) => e.cardId), ['due', 'shown']);
    }

    // 4. 恢复暂停卡时可把已到期部分分散到之后几天
    await resetStore();
    {
      for (var i = 0; i < 4; i++) {
        await store.putCard(
          StudyCard(
            id: 'p$i',
            deckId: 'd',
            source: '暂停$i',
            plan: 'paused',
            firstLearned: now.subtract(const Duration(days: 30)),
            lastReview: now.subtract(const Duration(days: 20)),
            dueAt: now.subtract(Duration(days: 10 - i)),
          ),
        );
      }
      await add('later', plan: 'paused');
      await store.putCard(
        (await store.card('later'))!.withValues({
          'dueAt': now.add(const Duration(days: 9)).toIso8601String(),
        }),
      );
      final ids = ['p0', 'p1', 'p2', 'p3', 'later'];
      expect(await store.overdueOutsidePlan(ids, at: now), [
        'p0',
        'p1',
        'p2',
        'p3',
      ]);
      await store.enroll(ids, spreadDays: 2, at: now);
      final days = [
        for (final id in ids) dayKey((await store.card(id))!.dueAt!),
      ];
      expect(days, [
        '2026-10-21',
        '2026-10-21',
        '2026-10-22',
        '2026-10-22',
        '2026-10-30',
      ]);
      expect((await store.card('p0'))!.plan, 'active');
      expect(
        (await store.prepareSession(at: now)).queue
            .where((e) => e.stage == 'review')
            .map((e) => e.cardId),
        unorderedEquals(['p0', 'p1']),
      );
    }

    // 5. 评分写入失败时整体回滚
    await resetStore();
    {
      await add('a');
      await store.prepareSession(at: now);
      await store.db.customStatement(
        "CREATE TRIGGER reject_review BEFORE INSERT ON reviews BEGIN SELECT RAISE(ABORT, 'simulated disk failure'); END",
      );
      await expectLater(
        store.grade(RecallGrade.know, elapsedMs: 1, at: now),
        throwsA(anything),
      );
      expect((await store.card('a'))!.state, isNull);
      expect((await store.session())!.queue.single.cardId, 'a');
    }

    // 6. 首页刷新与评分同时发生，不把已评分卡塞回队列
    await resetStore();
    {
      await add('a');
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 1, at: now);
      final later = now.add(const Duration(days: 10));
      await store.prepareSession(at: later);
      await Future.wait([
        store.prepareSession(at: later),
        store.grade(RecallGrade.know, elapsedMs: 1, at: later),
      ]);
      expect((await store.session())!.queue, isEmpty);
      expect((await store.historyFor('a')).length, 2);
    }

    // 7. 评分后编辑卡片，不允许撤销操作覆盖新内容
    await resetStore();
    {
      await add('a');
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 1, at: now);
      final card = (await store.card('a'))!;
      await store.putCard(card.withValues({'source': '改过的内容'}));
      expect(await store.undo(), isFalse);
      expect((await store.card('a'))!.source, '改过的内容');
    }
  });

  test('清缓存与原子重置、备份恢复完整闭环与找回恢复前资料', () async {
    // 1. 清缓存保留持久数据，重置原子清空资料且不再迁回旧数据，备份仍可恢复
    {
      await add('a');
      await store.addMedia(
        'voice.wav',
        Uint8List.fromList([1, 2, 3]),
        id: 'voice',
      );
      store.preferences.cardLayout = 'spacious';
      await store.savePreferences();
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.forgot, elapsedMs: 123, at: now);
      await store.db.customStatement(
        'INSERT INTO practice_activity VALUES (?,?,?,?,?)',
        ['practice', now.millisecondsSinceEpoch, 321, 'a', 1],
      );
      await store.setSetting('draft:a', '草稿');
      await store.setSetting('recoveryBackup', '旧备份');
      await store.setSetting(AppStore.webDavSetting, '本机密码');
      final overview = store.overview();
      await overview;
      final settingsWithOverview = await store.db.rows(
        'SELECT * FROM settings ORDER BY key',
      );
      store.clearCachedQueries();
      expect(
        await store.db.rows('SELECT * FROM settings ORDER BY key'),
        settingsWithOverview,
      );
      expect(await store.media('voice'), [1, 2, 3]);
      expect(await store.card('a'), isNotNull);
      expect(identical(store.overview(), overview), isFalse);
      await store.overview();
      final backup = await store.backup();

      // 删除到中途出错时，前面已删的历史、关系及设置也必须回滚。
      await store.db.customStatement(
        "CREATE TRIGGER fail_reset BEFORE DELETE ON cards BEGIN SELECT RAISE(ABORT, 'reset failed'); END",
      );
      await expectLater(store.resetData(), throwsException);
      expect(await store.card('a'), isNotNull);
      expect((await store.historyFor('a')).length, 1);
      expect(await store.cardCount(deckId: 'd'), 1);
      expect(store.preferences.cardLayout, 'spacious');
      await store.db.customStatement('DROP TRIGGER fail_reset');

      expect(await store.hasRecoveryBackup(), isTrue);
      await store.resetData();
      expect(await store.hasRecoveryBackup(), isFalse);
      for (final table in [
        'decks',
        'cards',
        'card_decks',
        'reviews',
        'practice_activity',
        'media',
      ]) {
        expect(
          await store.db.rows('SELECT * FROM $table'),
          isEmpty,
          reason: table,
        );
      }
      for (final key in [
        'draft:a',
        'recoveryBackup',
        AppStore.webDavSetting,
        'session',
        'undo',
        'preferences',
      ]) {
        expect(await store.setting(key), isNull, reason: key);
      }
      expect(store.preferences.cardLayout, Preferences().cardLayout);
      final reopened = AppStore(store.db);
      await reopened.initialize(
        legacy: {
          'decks': jsonEncode([
            {'id': 'legacy', 'name': '旧牌组'},
          ]),
        },
      );
      expect(await reopened.decks(), isEmpty);
      expect(reopened.needsDeckOnboarding, isFalse);
      reopened.dispose();
      await store.restore(backup);
      expect(await store.card('a'), isNotNull);
      expect(await store.media('voice'), [1, 2, 3]);
      expect(await store.setting('draft:a'), '草稿');
      expect(store.preferences.cardLayout, 'spacious');
    }

    // 2. 备份恢复包含图片、会话与历史，并可找回恢复前资料
    await resetStore();
    {
      await add('a');
      await store.addMedia(
        'photo.png',
        Uint8List.fromList([1, 2, 3]),
        id: 'image',
      );
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.forgot, elapsedMs: 1000, at: now);
      await store.putDeck(DeckData(id: 'shared', name: '共享'));
      await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
        'a',
        'shared',
      ]);
      await store.setSetting(AppStore.webDavSetting, 'local-credential');
      final bytes = await store.backup();
      final fresh = AppStore(
        AppDatabase(NativeDatabase.memory()),
        loadOfficialDecks: false,
      );
      await fresh.initialize(legacy: {});
      await fresh.setSetting(AppStore.webDavSetting, 'other-device-credential');
      try {
        await fresh.restore(bytes);
        expect((await fresh.cards(deckId: 'd')).single.id, 'a');
        expect((await fresh.cards(deckId: 'shared')).single.id, 'a');
        expect(
          await fresh.setting(AppStore.webDavSetting),
          'other-device-credential',
        );
        await fresh.clearSetting(AppStore.webDavSetting);
        await fresh.restore(bytes);
        expect(await fresh.setting(AppStore.webDavSetting), isNull);
        final backupArchive = ZipDecoder().decodeBytes(bytes);
        final legacy =
            decodeObject(
                utf8.decode(backupArchive.findFile('mecard.json')!.content),
              )
              ..['version'] = 1
              ..remove('card_decks')
              ..remove('practice_activity');
        legacy['media'] = [
          for (final m in legacy['media'] as List)
            {
              'id': m['id'],
              'name': m['name'],
              'bytes': base64Encode(
                backupArchive.findFile(m['entry'] as String)!.content,
              ),
            },
        ];
        final legacyJson = utf8.encode(jsonEncode(legacy));
        await fresh.restore(
          Uint8List.fromList(
            ZipEncoder().encode(
              Archive()..addFile(
                ArchiveFile(backupEntryName, legacyJson.length, legacyJson),
              ),
            ),
          ),
        );
        expect((await fresh.cards(deckId: 'd')).single.id, 'a');
      } finally {
        fresh.dispose();
        await fresh.db.close();
      }
      await add('later');
      await store.restore(bytes);
      expect(await store.card('later'), isNull);
      expect(await store.media('image'), [1, 2, 3]);
      expect((await store.session())!.queue.single.stage, 'relearn');
      expect((await store.historyFor('a')).length, 1);
      final recovery = base64Decode((await store.setting('recoveryBackup'))!);
      await store.restore(recovery);
      expect(await store.card('later'), isNotNull);
    }
  });

  test('新手教程引导、旧词库清理、旧 JSON 迁移与原生多档案凭证隔离', () async {
    // 1. 新资料库写入使用教程并提示挑选牌组，已有资料不再打扰
    {
      store.dispose();
      await store.db.close();
      store = AppStore(AppDatabase(NativeDatabase.memory()));
      await store.initialize(legacy: {});
      expect(store.needsDeckOnboarding, isTrue);
      final tutorial = (await store.deck(tutorialDeckId))!;
      expect(tutorial.group, officialDeckGroup);
      expect(
        (await store.counts(tutorialDeckId))['active'],
        tutorialCards.length,
      );
      for (final source in tutorialCards) {
        expect(
          CardSyntaxParser().parse(source).issues,
          isEmpty,
          reason: source,
        );
      }
      // 关闭前没完成挑选，下次打开继续提示，教程不重复写入。
      await store.initialize(legacy: {});
      expect(store.needsDeckOnboarding, isTrue);
      expect(
        (await store.counts(tutorialDeckId))['total'],
        tutorialCards.length,
      );
      await store.finishDeckOnboarding();
      await store.deleteDeck(tutorialDeckId);
      store.needsDeckOnboarding = false;
      await store.initialize(legacy: {});
      expect(store.needsDeckOnboarding, isFalse);
      expect(await store.deck(tutorialDeckId), isNull);
    }

    // 2. 升级时旧内置词表：学过的保留为普通牌组，没学过的连同词库移除
    await resetStore();
    {
      store.dispose();
      await store.db.close();
      store = AppStore(AppDatabase(NativeDatabase.memory()));
      await store.db.customStatement('SELECT 1');
      await store.setSetting('migrated', '1');
      await store.putDeck(DeckData(id: 'mine', name: '自建'));
      await store.putDeck(DeckData(id: retiredOfficialLibraryId, name: '官方词库'));
      for (final id in retiredOfficialDeckIds.take(2)) {
        await store.putDeck(DeckData(id: id, name: id, group: '官方'));
      }
      for (final (id, plan) in [('w1', 'active'), ('w2', 'library')]) {
        await store.putCard(
          StudyCard(
            id: id,
            deckId: retiredOfficialLibraryId,
            source: '$id\n---\n释义',
            plan: plan,
          ),
        );
        await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
          id,
          retiredOfficialDeckIds[id == 'w1' ? 0 : 1],
        ]);
      }
      await store.initialize(legacy: {});
      expect(store.needsDeckOnboarding, isFalse);
      expect(await store.deck(tutorialDeckId), isNull);
      expect(await store.deck(retiredOfficialLibraryId), isNull);
      expect(await store.deck(retiredOfficialDeckIds[1]), isNull);
      expect(await store.card('w2'), isNull);
      final kept = (await store.deck(retiredOfficialDeckIds[0]))!;
      expect(kept.group, '英语词库');
      expect((await store.card('w1'))!.deckId, kept.id);
      expect((await store.counts(kept.id))['active'], 1);
      await store.deleteDeck(kept.id);
      expect(await store.card('w1'), isNull);
    }

    // 3. 旧 JSON 一次性迁移，保持 ID 和评分映射
    await resetStore();
    {
      final migrated = AppStore(
        AppDatabase(NativeDatabase.memory()),
        loadOfficialDecks: false,
      );
      final legacy = {
        'decks': jsonEncode([
          {'id': 'legacy', 'name': '旧牌组'},
        ]),
        'cards': jsonEncode([
          {
            'id': 'old',
            'deck_id': 'legacy',
            'front': '[问题]',
            'back': '答案',
            'created_at': now.toIso8601String(),
            'algo_version': 5,
          },
        ]),
        'logs': '[]',
      };
      await migrated.initialize(legacy: legacy);
      final c = (await migrated.card('old'))!;
      expect(c.plan, 'active');
      expect(c.algorithm, 5);
      expect(c.source, '\\[问题\\]\n---\n答案');
      await migrated.initialize(legacy: {});
      expect((await migrated.cards(deckId: 'legacy')).length, 1);
      migrated.dispose();
      await migrated.db.close();

      final profile = AppStore(
        AppDatabase(NativeDatabase.memory(), 'new-profile'),
        loadOfficialDecks: false,
      );
      addTearDown(() async {
        profile.dispose();
        await profile.db.close();
      });
      await profile.initialize(legacy: legacy);
      expect(await profile.decks(), isEmpty);
      expect(await profile.card('old'), isNull);
    }

    // 4. 原生资料档案隔离恢复快照和 WebDAV 凭据，关闭后删除档案
    await resetStore();
    {
      final directory = await Directory.systemTemp.createTemp(
        'mecard_profiles_',
      );
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
      SecureCredentials.debugDirectoryProvider = () async => directory;
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        SecureCredentials.debugDirectoryProvider = null;
        await directory.delete(recursive: true);
      });

      final manager = ProfileManager.instance;
      await manager.load();
      final profile = await manager.createProfile('待删除档案');
      final closed = <AppStore>{};
      Future<void> close(AppStore store) async {
        if (!closed.add(store)) return;
        store.dispose();
        await store.db.close();
      }

      Future<AppStore> open(String profileId) async {
        final profileStore = AppStore(
          AppDatabase(null, profileId),
          loadOfficialDecks: false,
        );
        addTearDown(() => close(profileStore));
        await profileStore.initialize(legacy: {});
        return profileStore;
      }

      final original = await open(defaultProfileId);
      final second = await open(profile.id);
      await original.putDeck(DeckData(id: 'private-first', name: '主档案'));
      await original.restore(await store.backup());
      final recovery = await original.readRecoveryBackupBytes();
      expect(recovery, isNotNull);
      expect(await second.hasRecoveryBackup(), isFalse);

      await second.restore(await store.backup());
      expect(await second.hasRecoveryBackup(), isTrue);
      await second.clearRecoveryBackup();
      expect(await second.hasRecoveryBackup(), isFalse);
      expect(await original.readRecoveryBackupBytes(), recovery);
      expect(
        directory.listSync().whereType<File>().map(
          (file) => file.uri.pathSegments.last,
        ),
        contains(recoveryBackupFileName),
      );

      if (Platform.isWindows) {
        await original.writeWebDavPassword('first-password');
        await original.writeWebDavE2eePassphrase('first-phrase');
        expect(await second.readWebDavPassword(), isNull);
        expect(await second.readWebDavE2eePassphrase(), isNull);
        await second.writeWebDavPassword('second-password');
        await second.writeWebDavE2eePassphrase('second-phrase');
        expect(await second.readWebDavPassword(), 'second-password');
        expect(await second.readWebDavE2eePassphrase(), 'second-phrase');
        await second.clearWebDavPassword();
        await second.clearWebDavE2eePassphrase();
        expect(await original.readWebDavPassword(), 'first-password');
        expect(await original.readWebDavE2eePassphrase(), 'first-phrase');
      }
      await second.restore(await store.backup());
      await manager.switchProfile(profile.id);
      final profileDb = File.fromUri(
        directory.uri.resolve(profileDatabaseFileName(profile.id)),
      );
      final profileRecovery = File.fromUri(
        directory.uri.resolve(profileRecoveryFileName(profile.id)),
      );
      expect(await profileDb.exists(), isTrue);
      expect(await profileRecovery.exists(), isTrue);
      manager.waitForDatabaseSwitch = () async {
        expect(manager.activeId, defaultProfileId);
        expect(manager.profiles.map((p) => p.id), contains(profile.id));
        expect(await profileDb.exists(), isTrue);
        await close(second);
      };
      addTearDown(() => manager.waitForDatabaseSwitch = null);
      await manager.deleteProfile(profile.id);
      expect(await profileDb.exists(), isFalse);
      expect(await profileRecovery.exists(), isFalse);
      expect(manager.profiles.map((p) => p.id), isNot(contains(profile.id)));
      expect(await original.readRecoveryBackupBytes(), recovery);
    }
  });
  test('万张导入、分页、正文和标签搜索', () async {
    final watch = Stopwatch()..start();
    await store.importCards(
      'd',
      List.generate(10000, (i) => '概念 $i\n---\n知识点 $i'),
    );
    expect((await store.counts('d'))['total'], 10000);
    expect((await store.cards(deckId: 'd', limit: 60)).length, 60);
    expect((await store.cards(deckId: 'd', search: '概念 9999')).length, 1);
    final c = (await store.cards(deckId: 'd', limit: 1)).single;
    await store.putCard(
      c.withValues({
        'tags': ['数学'],
      }),
    );
    expect((await store.cards(deckId: 'd', tag: '数学')).length, 1);
    await store.putDeck(DeckData(id: 'shared', name: '共享资料', group: '备考'));
    await store.db.customStatement(
      'INSERT INTO card_decks(card_id,deck_id) VALUES (?,?)',
      [c.id, 'shared'],
    );
    final matches = await store.searchCards('数学');
    expect(matches.map((hit) => hit.card.id), [c.id]);
    expect(matches.single.deckNames, containsAll(['学习', '共享资料']));
    expect((await store.searchCards('数学', group: '备考')).single.card.id, c.id);
    expect(await store.searchCards('数学', group: '其他'), isEmpty);
    expect(
      (await store.searchCards('知识点 9999')).single.card.source,
      contains('9999'),
    );
    expect((await store.searchCards('概念', limit: 10)).length, 10);

    expect((await store.prepareSession(at: now)).queue, isEmpty);
    // Report timing, without an environment-dependent performance gate.
    // ignore: avoid_print
    print(
      '10,000 cards import + pagination + search: ${watch.elapsedMilliseconds} ms',
    );
  });

  test('删牌组共享迁移、外观版本并发恢复、查询缓存失败重建、共享计数与 Backup v2 兼容', () async {
    // 1. deleteDeck 迁移存活共享卡主牌组，清理孤儿媒体和已删卡专项练习记录
    {
      await store.putDeck(DeckData(id: 'other', name: '保留牌组'));
      final mShared = await store.addMedia(
        'shared.png',
        Uint8List.fromList([1, 2]),
        id: 'm_shared',
      );
      final mOrphan = await store.addMedia(
        'orphan.png',
        Uint8List.fromList([3, 4]),
        id: 'm_orphan',
      );
      final mDraft = await store.addMedia(
        'draft.png',
        Uint8List.fromList([5, 6]),
        id: 'm_draft',
      );
      await store.putCard(
        StudyCard(
          id: 'shared',
          deckId: 'd',
          source: '共享\n![](media:$mShared)\n---\n答案',
          plan: 'active',
          enrolledAt: now,
        ),
      );
      await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
        'shared',
        'other',
      ]);
      await store.putCard(
        StudyCard(
          id: 'exclusive',
          deckId: 'd',
          source: '专属\n![](media:$mOrphan)\n---\n答案',
          plan: 'active',
          enrolledAt: now,
        ),
      );
      await store.setSetting(
        'draft:other',
        jsonEncode({'source': '草稿\n![](media:$mDraft)'}),
      );
      await store.db.customStatement(
        'INSERT INTO practice_activity VALUES (?,?,?,?,?)',
        ['p_exclusive', now.millisecondsSinceEpoch, 1200, 'exclusive', 1],
      );
      await store.db.customStatement(
        'INSERT INTO practice_activity VALUES (?,?,?,?,?)',
        ['p_shared', now.millisecondsSinceEpoch, 2300, 'shared', 1],
      );

      await store.deleteDeck('d');

      final surviving = (await store.card('shared'))!;
      expect(surviving.deckId, 'other');
      expect(
        decodeObject(
          (await store.db.rows('SELECT payload FROM cards WHERE id=?', [
                'shared',
              ])).single['payload']
              as String,
        )['deckId'],
        'other',
      );
      expect(await store.reviewIntervals(surviving, at: now), isNotEmpty);
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 500, at: now);
      expect((await store.historyFor('shared')).length, 1);

      expect(await store.card('exclusive'), isNull);
      expect(await store.media(mOrphan), isNull);
      expect(await store.media(mShared), [1, 2]);
      expect(await store.media(mDraft), [5, 6]);
      expect(
        await store.db.rows('SELECT id FROM practice_activity ORDER BY id'),
        [
          {'id': 'p_shared'},
        ],
      );
    }

    // 2. appearanceRevision 仅随外观与偏好变更递增，支持恢复备份管理与并发保护
    await resetStore();
    {
      var appearanceTicks = 0;
      void onAppearance() => appearanceTicks++;
      store.appearanceRevision.addListener(onAppearance);
      addTearDown(() => store.appearanceRevision.removeListener(onAppearance));

      await add('a');
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 300, at: now);
      expect(appearanceTicks, 0);

      store.updatePreferences((p) => p.pureBlack = true);
      expect(appearanceTicks, 1);
      await store.savePreferences();
      expect(appearanceTicks, 2);

      expect(await store.hasRecoveryBackup(), isFalse);
      final backup = await store.backup();
      final firstRestore = store.restore(backup);
      await expectLater(store.restore(backup), throwsStateError);
      await firstRestore;
      expect(appearanceTicks, 3);
      expect(await store.hasRecoveryBackup(), isTrue);

      await store.clearRecoveryBackup();
      expect(await store.hasRecoveryBackup(), isFalse);

      await store.resetData();
      expect(appearanceTicks, 4);
      expect(await store.hasRecoveryBackup(), isFalse);
    }

    // 3. 统计查询缓存失败后自动清除，恢复后可重新计算
    await resetStore();
    {
      await add('a');
      await store.db.customStatement(
        'ALTER TABLE decks RENAME TO decks_broken',
      );
      await expectLater(store.overview(), throwsException);
      await expectLater(store.retentionStats(), throwsException);
      await expectLater(store.learningStatistics(), throwsException);

      await store.db.customStatement(
        'ALTER TABLE decks_broken RENAME TO decks',
      );
      expect((await store.overview())['totalCards'], 1);
      expect((await store.retentionStats())['modeledCards'], 0);
      expect(await store.learningStatistics(), isNotEmpty);
    }

    // 4. counts、totalCounts 与 overview 统计已规划和已学卡，共享卡全局只计一次
    await resetStore();
    {
      await store.putDeck(DeckData(id: 'other', name: '其他牌组'));
      await add('active-new', plan: 'active');
      await add('library-only', plan: 'library');
      await add('paused-only', plan: 'paused');
      await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
        'active-new',
        'other',
      ]);

      expect(await store.counts('d'), {
        'total': 3,
        'active': 1,
        'library': 1,
        'paused': 1,
        'learned': 0,
      });
      expect(await store.counts('other'), {
        'total': 1,
        'active': 1,
        'library': 0,
        'paused': 0,
        'learned': 0,
      });
      expect(await store.totalCounts(), {
        'total': 3,
        'active': 1,
        'library': 1,
        'paused': 1,
        'learned': 0,
      });

      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 500, at: now);
      expect((await store.counts('d'))['learned'], 1);
      expect((await store.counts('other'))['learned'], 1);
      expect((await store.totalCounts())['learned'], 1);
      final summary = await store.overview(at: now);
      expect(summary['totalCards'], 3);
      expect(summary['plannedCards'], 1);
      expect(summary['learnedCards'], 1);

      await store.bulkUpdate(['active-new'], {'plan': 'paused'});
      expect(await store.totalCounts(), {
        'total': 3,
        'active': 0,
        'library': 1,
        'paused': 2,
        'learned': 0,
      });
      await store.bulkUpdate(['active-new'], {'plan': 'active'});
      expect(await store.totalCounts(), {
        'total': 3,
        'active': 1,
        'library': 1,
        'paused': 1,
        'learned': 1,
      });
    }

    // 5. Backup v2 将媒体存为独立 ZIP 条目，兼容 v1 恢复，独立恢复快照不膨胀 settings
    await resetStore();
    {
      final tempDir = await Directory.systemTemp.createTemp('mecard_recovery_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final fileStore = AppStore(
        AppDatabase(NativeDatabase.memory()),
        loadOfficialDecks: false,
        recoveryStorage: RecoveryFileStorage(
          directoryProvider: () async => tempDir,
        ),
      );
      addTearDown(() async {
        fileStore.dispose();
        await fileStore.db.close();
      });
      await fileStore.initialize(legacy: {});
      await fileStore.putDeck(DeckData(id: 'd1', name: '图谱牌组'));
      final mediaBytes = Uint8List.fromList([137, 80, 78, 71, 10, 20, 30, 40]);
      final mId = await fileStore.addMedia(
        'atlas.png',
        mediaBytes,
        id: 'm_atlas',
      );
      await fileStore.putCard(
        StudyCard(
          id: 'c1',
          deckId: 'd1',
          source: '图示\n![](media:$mId)\n---\n解析',
          plan: 'active',
          enrolledAt: now,
        ),
      );
      await fileStore.prepareSession(at: now);
      await fileStore.grade(RecallGrade.know, elapsedMs: 600, at: now);

      // 1. Backup v2 结构：mecard.json 内不写 Base64 媒体 bytes，二进制位于 media/<id>
      final v2Bytes = await fileStore.backup();
      final archive = ZipDecoder().decodeBytes(v2Bytes);
      final jsonEntry = archive.files.firstWhere(
        (f) => f.name == backupEntryName,
      );
      final meta = jsonDecode(
        utf8.decode(jsonEntry.content as List<int>),
      ) as Map<String, dynamic>;
      expect(meta['version'], 2);
      final mediaMeta = (meta['media'] as List).cast<Map<String, dynamic>>();
      expect(mediaMeta.single['id'], mId);
      expect(mediaMeta.single['entry'], 'media/$mId');
      expect(mediaMeta.single.containsKey('bytes'), isFalse);
      final zipMedia = archive.files.firstWhere((f) => f.name == 'media/$mId');
      expect(zipMedia.content, mediaBytes);

      // 2. inspectBackup 与 localSummary 摘要准确
      final backupSummary = await fileStore.inspectBackup(v2Bytes);
      final localSummary = await fileStore.localSummary();
      expect(backupSummary.version, 2);
      expect(backupSummary.deckCount, 1);
      expect(backupSummary.cardCount, 1);
      expect(backupSummary.reviewCount, 1);
      expect(backupSummary.mediaCount, 1);
      expect(backupSummary.lastStudiedAt, now);
      expect(localSummary.cardCount, 1);
      expect(localSummary.lastStudiedAt, now);

      // 3. 恢复前快照落入独立 .zip 文件而非 SQLite settings
      await fileStore.restore(v2Bytes);
      expect(await fileStore.setting('recoveryBackup'), isNull);
      expect(await fileStore.hasRecoveryBackup(), isTrue);
      final savedRecovery = await fileStore.readRecoveryBackupBytes();
      expect(savedRecovery, isNotNull);
      expect(savedRecovery!.length, greaterThan(0));
      final usage = await fileStore.storageUsage();
      expect(usage.mediaCount, 1);
      expect(usage.mediaBytes, mediaBytes.length);
      expect(usage.recoveryBackupBytes, savedRecovery.length);
      await fileStore.clearRecoveryBackup();
      expect(await fileStore.hasRecoveryBackup(), isFalse);

      // 4. 构造 v1 旧备份（媒体 Base64 内联在 JSON）验证向后兼容恢复
      final v1Archive = Archive();
      final v1Payload = utf8.encode(
        jsonEncode({
          'version': 1,
          'createdAt': now.toIso8601String(),
          'decks': [
            {
              'id': 'v1d',
              'payload': jsonEncode(DeckData(id: 'v1d', name: '旧版牌组').toJson()),
            },
          ],
          'cards': [
            {
              'id': 'v1c',
              'deck_id': 'v1d',
              'source': '旧版\n![](media:v1m)\n---\n答',
              'search_text': '旧版 [图片] 答',
              'chapter': '',
              'tags': '[]',
              'plan': 'active',
              'due_at': null,
              'enrolled_at': now.millisecondsSinceEpoch,
              'first_learned': null,
              'payload': jsonEncode(
                StudyCard(
                  id: 'v1c',
                  deckId: 'v1d',
                  source: '旧版\n![](media:v1m)\n---\n答',
                  plan: 'active',
                  enrolledAt: now,
                ).toJson(),
              ),
            },
          ],
          'reviews': const [],
          'settings': const [],
          'media': [
            {
              'id': 'v1m',
              'name': 'old.png',
              'bytes': base64Encode([9, 8, 7]),
            },
          ],
        }),
      );
      v1Archive.addFile(
        ArchiveFile(backupEntryName, v1Payload.length, v1Payload),
      );
      final v1Zip = Uint8List.fromList(ZipEncoder().encode(v1Archive));
      final v1Summary = await fileStore.inspectBackup(v1Zip);
      expect(v1Summary.version, 1);
      expect(v1Summary.mediaCount, 1);
      await fileStore.restore(v1Zip);
      expect((await fileStore.deck('v1d'))?.name, '旧版牌组');
      expect(await fileStore.media('v1m'), [9, 8, 7]);
    }
  });

  test('删卡媒体回收与 FTS5、残缺备份拒绝、共享新卡归并、Fuzz 错峰、多步撤销与改期入队', () async {
    // 1. deleteCards 与编辑删图自动回收孤立媒体并清理专项练习残留，FTS5 与短词检索保持同步
    {
      final mKeep = await store.addMedia(
        'keep.png',
        Uint8List.fromList([1, 2]),
        id: 'm_keep',
      );
      final mDel = await store.addMedia(
        'del.png',
        Uint8List.fromList([3, 4, 5]),
        id: 'm_del',
      );
      final mEdit = await store.addMedia(
        'edit.png',
        Uint8List.fromList([6, 7, 8, 9]),
        id: 'm_edit',
      );
      final mDraft = await store.addMedia(
        'draft.png',
        Uint8List.fromList([10]),
        id: 'm_draft',
      );

      await store.putCard(
        StudyCard(
          id: 'c_keep',
          deckId: 'd',
          source: '微积分公式 ![](media:$mKeep)\n---\n牛顿莱布尼茨',
        ),
      );
      await store.putCard(
        StudyCard(
          id: 'c_del',
          deckId: 'd',
          source: '待删卡片 ![](media:$mDel)\n---\n临时答案',
        ),
      );
      await store.putCard(
        StudyCard(
          id: 'c_edit',
          deckId: 'd',
          source: '编辑前量子力学 ![](media:$mEdit)\n---\n薛定谔方程',
        ),
      );
      await store.setSetting(
        'draft:d',
        jsonEncode({'source': '草稿 ![](media:$mDraft)'}),
      );
      await store.db.customStatement(
        'INSERT INTO practice_activity VALUES (?,?,?,?,?)',
        ['p_del', now.millisecondsSinceEpoch, 1000, 'c_del', 1],
      );

      // 删除单卡：回收专属媒体 m_del，清理 practice_activity，但保留 m_keep / m_edit / m_draft
      await store.deleteCards(['c_del']);
      expect(await store.media(mDel), isNull);
      expect(await store.media(mKeep), [1, 2]);
      expect(await store.media(mDraft), [10]);
      expect(await store.db.rows('SELECT id FROM practice_activity'), isEmpty);

      // 编辑卡片移除图片并开启 pruneMedia：自动回收 m_edit，且同步更新 FTS 索引
      final edited = (await store.card('c_edit'))!
          .withValues({'source': '编辑后热力学\n---\n熵增原理'});
      await store.putCard(edited, touchUpdatedAt: true, pruneMedia: true);
      expect(await store.media(mEdit), isNull);
      expect(await store.searchCards('量子力学'), isEmpty);
      expect((await store.searchCards('熵增原理')).single.card.id, 'c_edit');
      // 1-2 字短词回退检索正常命中
      expect((await store.searchCards('熵增')).single.card.id, 'c_edit');

      // 手动遗留的孤立媒体能被 storageUsage 检出并被 pruneOrphanMedia 回收
      final mLoose = await store.addMedia(
        'loose.png',
        Uint8List.fromList([1, 2, 3, 4, 5]),
        id: 'm_loose',
      );
      final beforePrune = await store.storageUsage();
      expect(beforePrune.orphanMediaCount, 1);
      expect(beforePrune.orphanMediaBytes, 5);
      final pruned = await store.pruneOrphanMedia();
      expect(pruned, (removed: 1, freedBytes: 5));
      expect(await store.media(mLoose), isNull);
      expect((await store.storageUsage()).orphanMediaCount, 0);
    }

    // 2. Backup v2 清单声明的媒体在 ZIP 中缺失时拒绝恢复，且不覆盖本机资料库
    await resetStore();
    {
      final mId = await store.addMedia(
        'diagram.png',
        Uint8List.fromList([7, 8, 9]),
        id: 'm_diagram',
      );
      await store.putCard(
        StudyCard(
          id: 'orig_card',
          deckId: 'd',
          source: '原卡\n![](media:$mId)\n---\n原答',
          plan: 'active',
          enrolledAt: now,
        ),
      );
      final validZip = await store.backup();

      // 构造残缺 v2 备份：保留 mecard.json（声明了 media/m_diagram），删除实际媒体文件
      final archive = ZipDecoder().decodeBytes(validZip);
      final corruptedArchive = Archive();
      for (final file in archive.files) {
        if (file.name == 'media/$mId') continue;
        corruptedArchive.addFile(
          ArchiveFile(file.name, file.content.length, file.content),
        );
      }
      final corruptedZip = Uint8List.fromList(
        ZipEncoder().encode(corruptedArchive),
      );

      // 修改本机内容以验证失败恢复绝不覆盖当前资料库
      await store.putCard(
        StudyCard(id: 'local_new', deckId: 'd', source: '本地新卡\n---\n新答'),
      );

      await expectLater(
        store.inspectBackup(corruptedZip),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('缺少媒体文件'),
          ),
        ),
      );
      await expectLater(
        store.restore(corruptedZip),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('缺少媒体文件'),
          ),
        ),
      );
      expect(await store.card('local_new'), isNotNull);
      expect(await store.card('orig_card'), isNotNull);
      expect(await store.media(mId), [7, 8, 9]);
    }

    // 3. 共享新卡按 enrolledAt 与 rowid 精确归并进今日队列，移动与删牌组保持索引同步
    await resetStore();
    {
      await store.putDeck(DeckData(id: 'd', name: '牌组 A', newLimit: 3));
      await store.putDeck(DeckData(id: 'b', name: '牌组 B', newLimit: 3));
      final t0 = DateTime(2026, 6, 1, 8);
      await store.putCard(
        StudyCard(
          id: 'c1',
          deckId: 'd',
          source: 'S1',
          plan: 'active',
          enrolledAt: t0,
        ),
      );
      await store.putCard(
        StudyCard(
          id: 'c2',
          deckId: 'b',
          source: 'S2',
          plan: 'active',
          enrolledAt: t0.add(const Duration(minutes: 1)),
        ),
      );
      await store.putCard(
        StudyCard(
          id: 'c3',
          deckId: 'd',
          source: 'S3',
          plan: 'active',
          enrolledAt: t0.add(const Duration(minutes: 2)),
        ),
      );
      await store.putCard(
        StudyCard(
          id: 'c4',
          deckId: 'b',
          source: 'S4',
          plan: 'active',
          enrolledAt: t0.add(const Duration(minutes: 3)),
        ),
      );
      await store.putCard(
        StudyCard(
          id: 'c5',
          deckId: 'd',
          source: 'S5',
          plan: 'active',
          enrolledAt: t0.add(const Duration(minutes: 4)),
        ),
      );
      await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
        'c2',
        'd',
      ]);
      await store.db.customStatement('INSERT INTO card_decks VALUES (?,?)', [
        'c1',
        'b',
      ]);

      final first = await store.prepareSession(at: now);
      expect(first.queue.map((e) => e.cardId).toList(), [
        'c1',
        'c2',
        'c3',
        'c4',
      ]);

      // 将 c2 从共享牌组 d 移除（通过移动到 b），仅保留 c1 跨牌组共享
      await store.moveCards(['c2'], fromDeckId: 'd', toDeckId: 'b');
      await store.clearSetting('session');
      final moved = await store.prepareSession(at: now);
      expect(moved.queue.map((e) => e.cardId).toList(), [
        'c1',
        'c3',
        'c5',
        'c2',
        'c4',
      ]);

      // 删除主牌组 d 后，存活共享卡 c1 迁入 b 且 card_shared_decks 归零
      await store.deleteDeck('d');
      expect(await store.db.rows('SELECT * FROM card_shared_decks'), isEmpty);
      await store.clearSetting('session');
      final afterDelete = await store.prepareSession(at: now);
      expect(afterDelete.queue.map((e) => e.cardId).toList(), [
        'c1',
        'c2',
        'c4',
      ]);
    }

    // 4. Fuzz 错峰与最大间隔上限生效，且预估与实际排期严格一致
    await resetStore();
    {
      await store.putDeck(
        DeckData(id: 'd', name: '备考', newLimit: 20, maxInterval: 10),
      );
      store.preferences.enableFuzz = true;
      await store.savePreferences();
      for (var i = 0; i < 6; i++) {
        await add('c$i');
      }
      await store.prepareSession(at: now);
      final dueDays = <int>{};
      for (var i = 0; i < 6; i++) {
        final card = (await store.card('c$i'))!;
        final forecast = await store.reviewIntervals(card, at: now);
        // 任意评分间隔不得突破最大间隔上限，且保持单调
        expect(forecast[RecallGrade.familiar]!, lessThanOrEqualTo(10));
        expect(
          forecast[RecallGrade.forgot]!,
          lessThanOrEqualTo(forecast[RecallGrade.vague]!),
        );
        expect(
          forecast[RecallGrade.vague]!,
          lessThanOrEqualTo(forecast[RecallGrade.know]!),
        );
        expect(
          forecast[RecallGrade.know]!,
          lessThanOrEqualTo(forecast[RecallGrade.familiar]!),
        );
        await store.grade(RecallGrade.familiar, elapsedMs: 500, at: now);
        final after = (await store.card('c$i'))!;
        expect(
          after.dueAt,
          now.add(Duration(days: forecast[RecallGrade.familiar]!)),
        );
        dueDays.add(forecast[RecallGrade.familiar]!);
      }
      // 开启 Fuzz 后，不同卡片在同一评分下可产生错峰分布
      expect(dueDays.length, greaterThanOrEqualTo(2));
    }

    // 5. 单卡耗时封顶、多步撤销、搁置到明天、手动调到期日与重置进度
    await resetStore();
    {
      await store.putDeck(DeckData(id: 'd', name: '调度增强', newLimit: 20));
      store.preferences.maxAnswerSeconds = 30;
      await store.savePreferences();
      await add('a');
      await add('b');
      await add('c');
      await store.prepareSession(at: now);

      // 1. 单卡耗时封顶（传 5 分钟只计入 30 秒）
      await store.grade(RecallGrade.know, elapsedMs: 300000, at: now);
      expect((await store.studySummary(at: now))['elapsed'], 30000);

      // 2. 搁置 b 到明天（不记正式评分、当天移出队列、次日自动恢复）
      expect(await store.buryQueued(at: now), isTrue);
      final buried = (await store.card('b'))!;
      expect(buried.isBuriedAt(now), isTrue);
      expect((await store.prepareSession(at: now)).queue.map((e) => e.cardId), [
        'c',
      ]);
      final tomorrow = now.add(const Duration(days: 1));
      expect(buried.isBuriedAt(tomorrow), isFalse);

      // 3. 连续再评 c，然后验证多步撤销栈（连撤 3 步依次还原 c、b 搁置、a 评分）
      await store.grade(RecallGrade.know, elapsedMs: 1000, at: now);
      expect(await store.undoCount(), 3);
      expect(await store.undo(), isTrue); // 撤销 c
      expect((await store.card('c'))!.state, isNull);
      expect(await store.undo(), isTrue); // 撤销 b 搁置
      expect((await store.card('b'))!.buriedUntil, isNull);
      expect(await store.undo(), isTrue); // 撤销 a 评分
      expect((await store.card('a'))!.state, isNull);
      expect(await store.undoCount(), 0);
      expect(await store.undo(), isFalse);

      // 4. 手动调整到期日与重置进度（保留历史统计但截断 FSRS 重放）
      await store.prepareSession(at: now);
      await store.grade(RecallGrade.know, elapsedMs: 2000, at: now);
      final targetDue = now.add(const Duration(days: 14));
      expect(await store.rescheduleCards(['a'], targetDue, at: now), 1);
      expect((await store.card('a'))!.dueAt, targetDue);

      expect(
        await store.resetCardsProgress([
          'a',
        ], at: now.add(const Duration(seconds: 5))),
        1,
      );
      final reset = (await store.card('a'))!;
      expect(reset.state, isNull);
      expect(reset.dueAt, isNull);
      expect(reset.firstLearned, isNull);
      expect(reset.resetAt, isNotNull);
      // 历史记录仍保留用于累计统计，但修改牌组参数重放不会复活旧记忆状态
      expect(await store.historyFor('a'), hasLength(1));
      await store.putDeck(
        DeckData(
          id: 'd',
          name: '调度增强',
          newLimit: 20,
          params: [...kFsrs6DefaultParams]..[2] = 3.5,
        ),
      );
      expect((await store.card('a'))!.state, isNull);

      // 5. 复制卡片生成独立新卡
      final copy = await store.duplicateCard('a');
      expect(copy, isNotNull);
      expect(copy!.id, isNot('a'));
      expect(copy.source, (await store.card('a'))!.source);
      expect(copy.plan, 'library');
    }

    // 6. 改期后的未学卡在指定学习日按新卡额度入队
    await resetStore();
    {
      await store.putDeck(
        DeckData(id: 'd', name: '原牌组', newLimit: 1, reviewLimit: 0),
      );
      await store.putDeck(
        DeckData(id: 'shared', name: '共享牌组', newLimit: 1, reviewLimit: 0),
      );
      await add('local');
      await add('shared-card');
      await store.shareCardsToDeck(['shared-card'], 'shared');
      final selectedDay = store.studyDayStart(now.add(const Duration(days: 7)));
      await store.rescheduleCards(
        ['local', 'shared-card'],
        selectedDay,
        at: now,
      );
      expect((await store.prepareSession(at: now)).queue, isEmpty);
      expect(
        (await store.prepareSession(
          at: selectedDay.subtract(const Duration(minutes: 1)),
        )).queue,
        isEmpty,
      );
      final queue = (await store.prepareSession(at: selectedDay)).queue;
      expect(
        {for (final entry in queue) entry.cardId: entry.stage},
        {'local': 'new', 'shared-card': 'new'},
      );
    }
  });
}
