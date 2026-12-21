enum RecallGrade {
  know(appCode: 1, score: 3, label: '认识'),
  vague(appCode: 2, score: 2, label: '模糊'),
  forgot(appCode: 3, score: 1, label: '忘记'),
  familiar(appCode: 4, score: 4, label: '熟知');

  const RecallGrade({
    required this.appCode,
    required this.score,
    required this.label,
  });

  final int appCode;
  final int score;
  final String label;

  static RecallGrade? fromAppCode(int code) {
    for (final grade in values) {
      if (grade.appCode == code) return grade;
    }
    return null;
  }
}
