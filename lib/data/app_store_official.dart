part of 'app_store.dart';

const _deckOnboardingSetting = 'deckOnboarding';
const _officialVocabRetiredSetting = 'officialVocabRetired';

mixin _AppStoreOfficialMixin on _AppStoreBase, _AppStoreBackupMixin {
  Future<void> finishDeckOnboarding() async {
    await setSetting(_deckOnboardingSetting, 'done');
    needsDeckOnboarding = false;
    changed();
  }

  Future<void> addExamples() async {
    final d = DeckData(
      id: newId(),
      name: '记忆的起点',
      description: '三张示例，认识你的新学习空间',
      group: '示例',
      chapters: ['开始使用'],
      newLimit: preferences.defaultLimit,
      reviewLimit: preferences.defaultReviewLimit,
    );
    await putDeck(d, announce: false);
    await importCards(d.id, [
      '[P#H1#让知识，真正留下来]\n比起一次反复阅读，更有效的记忆方法是什么？\n---\n[T#B#主动回忆 + 间隔重复]。\n先尝试回忆，再揭晓答案。根据真实感受评分，下一次复习交给算法。',
      '[P#H1#微积分 · 基本定理]\n如果 F 是 f 的一个原函数，定积分如何计算？\n---\n[E##\\int_a^b f(x)\\,dx = F(b)-F(a)]',
      '[P#H1#一个小小的填空]\n记忆不是一次完成的，而是在[F#1#恰当的时间]进行[F#2#主动回忆]。\n---\n点开同一编号的空格会一起揭晓。所有空格共用这张卡的学习进度。',
    ], chapter: '开始使用');
  }

  /// 首次启动写入使用教程，并把旧版内置词表转为普通牌组或移除。
  Future<void> _prepareOfficialContent({
    String? preloadedOnboarding,
    bool vocabRetired = false,
  }) async {
    if (!vocabRetired) {
      await _retireOfficialVocabulary();
    }
    final onboarding =
        preloadedOnboarding ?? await setting(_deckOnboardingSetting);
    if (onboarding == 'pending') needsDeckOnboarding = true;
    if (onboarding != null) return;
    // 升级前已有牌组的资料库不再写入教程，也不弹出首次引导。
    if ((await decks()).isNotEmpty) {
      await setSetting(_deckOnboardingSetting, 'done');
      return;
    }
    needsDeckOnboarding = true;
    await putDeck(
      DeckData(
        id: tutorialDeckId,
        name: tutorialDeckName,
        description: '几张卡片带你走一遍学习流程',
        group: officialDeckGroup,
        chapters: const [tutorialChapter],
        newLimit: preferences.defaultLimit,
        reviewLimit: preferences.defaultReviewLimit,
      ),
      announce: false,
    );
    await importCards(
      tutorialDeckId,
      tutorialCards,
      chapter: tutorialChapter,
      announce: false,
    );
    // 教程直接进入计划，打开今日页就能试一遍学习。
    final ids = (await db.rows('SELECT id FROM cards WHERE deck_id=?', [
      tutorialDeckId,
    ])).map((r) => r['id'] as String);
    await bulkUpdate(ids, {'plan': 'active'});
    await setSetting(_deckOnboardingSetting, 'pending');
  }

  /// 旧版四套词表共用一份隐藏词库。学过的牌组保留为普通牌组并接管自己的卡片，
  /// 没学过的连同词库一起删除。
  Future<void> _retireOfficialVocabulary({bool force = false}) async {
    final ids = [retiredOfficialLibraryId, ...retiredOfficialDeckIds];
    final placeholders = List.filled(ids.length, '?').join(',');
    final found = await db.rows(
      'SELECT 1 FROM decks WHERE id IN ($placeholders) LIMIT 1',
      ids,
    );
    if (found.isEmpty) {
      if (!force) {
        await setSetting(_officialVocabRetiredSetting, '1');
      }
      return;
    }
    await db.transaction(() async {
      final dropped = <String>[retiredOfficialLibraryId];
      for (final id in retiredOfficialDeckIds) {
        final current = await deck(id);
        if (current == null) continue;
        final studied = (await db.rows(
          "SELECT 1 FROM card_decks cd JOIN cards c ON c.id=cd.card_id WHERE cd.deck_id=? AND (c.plan!='library' OR c.first_learned IS NOT NULL) LIMIT 1",
          [id],
        )).isNotEmpty;
        if (!studied) {
          dropped.add(id);
          continue;
        }
        await db.customStatement(
          "UPDATE cards SET deck_id=?, payload=json_set(payload,'\$.deckId',?) WHERE deck_id=? AND id IN (SELECT card_id FROM card_decks WHERE deck_id=?)",
          [id, id, retiredOfficialLibraryId, id],
        );
        await putDeck(
          DeckData.fromJson({...current.toJson(), 'group': '英语词库'}),
          announce: false,
        );
      }
      final marks = List.filled(dropped.length, '?').join(',');
      await db.customStatement(
        'DELETE FROM card_decks WHERE deck_id IN ($marks)',
        dropped,
      );
      await db.customStatement(
        'DELETE FROM reviews WHERE card_id IN (SELECT id FROM cards WHERE deck_id=?)',
        [retiredOfficialLibraryId],
      );
      await db.customStatement('DELETE FROM cards WHERE deck_id=?', [
        retiredOfficialLibraryId,
      ]);
      await db.customStatement(
        'DELETE FROM decks WHERE id IN ($marks)',
        dropped,
      );
      _decksCache = null;
      _countsByDeckCache = null;
      _totalCountsCache = null;
      for (final id in dropped) {
        await clearSetting('examPlan:$id');
        await clearSetting('cardUpdateUndo:$id');
      }
      await clearSetting('officialLibraryVersion');
      await clearSetting('undo');
      await setSetting(_officialVocabRetiredSetting, '1');
    });
  }
}
