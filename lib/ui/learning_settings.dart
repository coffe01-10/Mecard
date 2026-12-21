part of 'app.dart';

class _AlgorithmPlanSection extends StatefulWidget {
  const _AlgorithmPlanSection({required this.store});
  final AppStore store;
  @override
  State<_AlgorithmPlanSection> createState() => _AlgorithmPlanSectionState();
}

class _AlgorithmPlanSectionState extends State<_AlgorithmPlanSection> {
  String _days = '30';
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AppearanceHeader('记忆算法', Icons.psychology_outlined),
        _AppearanceCard(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: const Text('当前算法'),
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: ShapeDecoration(
                color: c.primaryContainer,
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                'FSRS-6',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: c.onPrimaryContainer,
                ),
              ),
            ),
          ),
        ),
        _AppearanceHeader('学习计划与学习量', Icons.calendar_month_outlined),
        _AppearanceCard(
          child: Column(
            children: [
              _AppearanceMenu(
                title: '统计范围',
                value: _days,
                options: const {'7': '近 7 天', '30': '近 30 天', '90': '近 90 天'},
                onChanged: (v) => setState(() => _days = v),
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              _Load(
                future: widget.store.learningLoad(days: int.parse(_days)),
                builder: (load) => Column(
                  children: [
                    _LearningValue(
                      title: '学习计划卡片数',
                      value: '${load.planned}',
                      unit: '张',
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    _LearningValue(
                      title: '平均每天新学卡片数',
                      value: load.dailyNew.toStringAsFixed(1),
                      unit: '张',
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    _LearningValue(
                      title: '平均每天复习卡片数',
                      value: load.dailyReview.toStringAsFixed(1),
                      unit: '张',
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        _AppearanceHeader('每日安排', Icons.auto_stories_outlined),
      ],
    );
  }
}

class _LearningValue extends StatelessWidget {
  const _LearningValue({
    required this.title,
    required this.value,
    required this.unit,
  });
  final String title, value, unit;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        children: [
          Expanded(child: Text(title, style: const TextStyle(fontSize: 15))),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: ShapeDecoration(
              color: c.primaryContainer,
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(
              unit.isEmpty ? value : '$value $unit',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: c.onPrimaryContainer,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
