import 'dart:convert';

import 'card_syntax.dart';

class CardTemplate {
  CardTemplate({
    required this.id,
    required this.name,
    this.description = '',
    this.category = '自定义',
    required this.content,
    List<String> suggestedTags = const [],
    this.builtin = false,
    this.updatedAt,
  }) : suggestedTags = List.unmodifiable(suggestedTags);

  final String id;
  final String name;
  final String description;
  final String category;
  final String content;
  final List<String> suggestedTags;
  final bool builtin;
  final DateTime? updatedAt;

  CardTemplate copyWith({
    String? id,
    String? name,
    String? description,
    String? category,
    String? content,
    List<String>? suggestedTags,
    bool? builtin,
    DateTime? updatedAt,
  }) => CardTemplate(
    id: id ?? this.id,
    name: name ?? this.name,
    description: description ?? this.description,
    category: category ?? this.category,
    content: content ?? this.content,
    suggestedTags: suggestedTags ?? this.suggestedTags,
    builtin: builtin ?? this.builtin,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'category': category,
    'content': content,
    'suggestedTags': suggestedTags,
    'builtin': builtin,
    'updatedAt': updatedAt?.toIso8601String(),
  };

  factory CardTemplate.fromJson(Map<String, Object?> json) {
    String readText(String key) => switch (json[key]) {
      final String value => value,
      _ => '',
    };
    final tags = json['suggestedTags'];
    final category = readText('category').trim();
    return CardTemplate(
      id: readText('id').trim(),
      name: readText('name').trim(),
      description: readText('description'),
      category: category.isEmpty ? '自定义' : category,
      content: readText('content'),
      suggestedTags: tags is List
          ? mergeCardTemplateTags(const [], tags.whereType<String>())
          : const [],
      builtin: json['builtin'] == true,
      updatedAt: DateTime.tryParse(readText('updatedAt')),
    );
  }
}

final List<CardTemplate> builtinCardTemplates = List.unmodifiable([
  CardTemplate(
    id: 'builtin-vocabulary',
    name: '单词词组卡',
    description: '结合语境回忆词条、常见搭配和近义词的用法。',
    category: '语言',
    content: '''## 词条
adapt · /əˈdæpt/ · 动词

## 语境例句
It took her a week to {{c1::adapt}} to the new schedule.
---
## 核心释义
适应，调整以适合新的情况。

## 常见搭配与近义辨析
- adapt to sth. 表示适应某事。
- adjust 更常指小幅调整，adapt 强调适应新的环境。''',
    suggestedTags: const ['单词'],
    builtin: true,
  ),
  CardTemplate(
    id: 'builtin-error-analysis',
    name: '错题解析卡',
    description: '回忆关键考点，记录错因、标准思路和迁移练习。',
    category: '刷题',
    content: '''## 题干
两地往返路程相同，去程时速 60 千米，返程时速 40 千米，平均时速是多少？

## 关键考点
平均速度等于{{c1::总路程除以总用时}}。
---
## 错因复盘
直接取两个速度的算术平均，忽略了用时不同。

## 标准思路
设单程为 120 千米，往返用时为 2 + 3 小时，平均时速为 48 千米。

## 举一反三
若去程和返程的用时相同，应该怎样计算？''',
    suggestedTags: const ['错题'],
    builtin: true,
  ),
  CardTemplate(
    id: 'builtin-comparison',
    name: '概念对比表格卡',
    description: '用 Markdown 表格并列比较易混概念。',
    category: '概念',
    content: '''## 概念对比
| 维度 | 概念 A：充分条件 | 概念 B：必要条件 |
| --- | --- | --- |
| 推出方向 | {{c1::由条件推出结论}} | 由结论推出条件 |
| 记忆提示 | 有它就够 | 缺它不行 |
---
## 核心区别
判断条件与结论时，先写出箭头指向。

## 记忆抓手
正方形能推出矩形，所以正方形是矩形的充分条件。''',
    suggestedTags: const ['概念对比'],
    builtin: true,
  ),
  CardTemplate(
    id: 'builtin-formula',
    name: '公式推导卡',
    description: '挖空公式的一部分，再回忆推导过程和适用条件。',
    category: '理科',
    content: r'''## 核心公式
$$a_n = {{c1::a_1 + (n-1)d}}$$

## 符号说明
首项为 a₁，公差为 d，项数为 n。
---
## 推导要点
从首项走到第 n 项，共增加了 n − 1 次公差。

## 适用条件
相邻两项的差恒定，且 n 为正整数。''',
    suggestedTags: const ['公式'],
    builtin: true,
  ),
  CardTemplate(
    id: 'builtin-image',
    name: '图文遮挡卡',
    description: '配图后遮住图中标注，回忆步骤和对应细节。',
    category: '图文',
    content: '''## 图题说明
水循环示意图：海洋上方的水汽如何到达陆地？

## 待配图与遮挡
用图片工具添加示意图，遮住海洋上方箭头的标注。

## 关键步骤
海水受热后发生{{c1::蒸发}}，水汽随气流移动。
---
## 细节解析
水汽遇冷后凝结，形成云滴。

## 关联要点
降水补给河流，径流将一部分水带回海洋。''',
    suggestedTags: const ['图文'],
    builtin: true,
  ),
]);

List<CardTemplate> decodeCustomCardTemplates(String? raw) {
  if (raw == null) return [];
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    return [];
  }
  if (decoded is! List) return [];
  final byId = <String, CardTemplate>{};
  final builtinIds = builtinCardTemplates.map((item) => item.id).toSet();
  for (final json in decoded.whereType<Map<String, Object?>>()) {
    final item = CardTemplate.fromJson(json);
    if (!item.builtin &&
        !builtinIds.contains(item.id) &&
        item.id.isNotEmpty &&
        item.name.isNotEmpty &&
        item.content.trim().isNotEmpty) {
      byId[item.id] = item;
    }
  }
  return byId.values.toList();
}

String encodeCustomCardTemplates(List<CardTemplate> items) => jsonEncode([
  for (final item in items)
    if (!item.builtin) item.toJson(),
]);

String applyCardTemplateContent({
  required String existing,
  required String template,
  required bool append,
}) {
  if (!append || existing.trim().isEmpty) return template;
  if (template.trim().isEmpty) return existing;
  final original = _templateSides(existing);
  final addition = _templateSides(template);
  final front = _joinTemplateSide(original.front, addition.front);
  if (original.back == null && addition.back == null) return front;

  final back = _joinTemplateSide(original.back ?? '', addition.back ?? '');
  return [
    if (front.isNotEmpty) front,
    '---',
    if (back.isNotEmpty) back,
  ].join('\n');
}

({String front, String? back}) _templateSides(String source) {
  final normalized = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (!normalized.contains('---')) return (front: normalized, back: null);
  final dividers = CardSyntaxParser()
      .parse(normalized)
      .nodes
      .where((node) => node.kind == 'answer');
  if (dividers.isEmpty) return (front: normalized, back: null);

  final first = dividers.first.offset;
  final back = StringBuffer();
  var start = first + 3;
  for (final divider in dividers.skip(1)) {
    back
      ..write(normalized.substring(start, divider.offset))
      ..write(escapeAnswerLines('---'));
    start = divider.offset + 3;
  }
  back.write(normalized.substring(start));
  return (
    front: normalized.substring(0, first).replaceFirst(RegExp(r'\n+$'), ''),
    back: back.toString().replaceFirst(RegExp(r'^\n+'), ''),
  );
}

String _joinTemplateSide(String left, String right) => [
  if (left.isNotEmpty) left.replaceFirst(RegExp(r'\n+$'), ''),
  if (right.isNotEmpty) right.replaceFirst(RegExp(r'^\n+'), ''),
].where((part) => part.isNotEmpty).join('\n\n');

List<String> mergeCardTemplateTags(
  Iterable<String> existing,
  Iterable<String> suggested,
) => {
  for (final raw in [...existing, ...suggested])
    if (raw.trim().isNotEmpty) raw.trim(),
}.toList();
