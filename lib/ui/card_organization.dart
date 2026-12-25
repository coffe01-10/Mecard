part of 'app.dart';

class _CardSortPage extends StatelessWidget {
  const _CardSortPage({required this.store, required this.deckId});
  final AppStore store;
  final String deckId;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: store.dataRevision,
    builder: (_, _, _) => _SettingsDetail(
      title: '卡片列表排序',
      child: _Load(
        future: store.cardSort(deckId),
        builder: (sort) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _AppearanceCard(
              child: _AppearanceMenu<CardSort>(
                title: '排序方式',
                value: sort,
                options: {for (final s in CardSort.values) s: s.label},
                onChanged: (s) =>
                    _action(context, () => store.setCardSort(deckId, s)),
              ),
            ),
            _settingsFootnote(
              context,
              '到期时间优先显示最早到期的卡片，未排期的卡片放在最后。难度按当前记忆状态排列；最近错误依据正式评分中的模糊或忘记，专项练习不改变排序依据。排序会记住此牌组的选择，不改变学习队列。',
            ),
          ],
        ),
      ),
    ),
  );
}

class _ChapterManagerPage extends StatelessWidget {
  const _ChapterManagerPage({
    required this.store,
    required this.deckId,
    required this.onChanged,
  });
  final AppStore store;
  final String deckId;
  final void Function(String from, String to) onChanged;

  Future<void> _change(BuildContext context, String from, bool delete) async {
    String to;
    if (delete) {
      final confirmed = await _confirm(
        context,
        '删除章节“$from”？',
        '卡片移到未分类，卡片与学习记录保留。此章节对应的考试计划会移除；共享卡片的章节也会同步。',
        confirmLabel: '删除章节',
        destructive: true,
      );
      if (!confirmed) return;
      to = '';
    } else {
      final value = await _textPrompt(
        context,
        '重命名章节',
        initial: from,
        hint: '同名章节会合并，卡片和学习记录保留',
      );
      if (value == null) return;
      to = value.trim();
      if (to.isEmpty) throw const FormatException('章节名称不能为空');
    }
    await store.changeChapter(deckId, from, to);
    onChanged(from, to);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: store.dataRevision,
    builder: (_, _, _) => _SettingsDetail(
      title: '管理章节',
      child: _Load(
        future: store.planningChapters(deckId),
        builder: (chapters) {
          final named = chapters.where((c) => c.isNotEmpty).toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (named.isEmpty)
                _AppearanceCard(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 28,
                    ),
                    child: Text(
                      '还没有章节，可从牌组菜单新建章节。',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              else
                _AppearanceCard(
                  child: Column(
                    children: [
                      for (var i = 0; i < named.length; i++) ...[
                        if (i > 0) _settingsDivider,
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                          ),
                          title: Text(named[i]),
                          trailing: _ActionMenu<String>(
                            tooltip: '管理章节 ${named[i]}',
                            options: const {'rename': '重命名', 'delete': '删除章节'},
                            destructive: const {'delete'},
                            onSelected: (v) => _action(
                              context,
                              () => _change(context, named[i], v == 'delete'),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              _settingsFootnote(
                context,
                '删除章节会把卡片移到未分类，不会删除卡片。章节保存在卡片上，其他牌组共享的同一卡片会同步变化。',
              ),
            ],
          );
        },
      ),
    ),
  );
}
