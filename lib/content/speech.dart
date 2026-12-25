import 'card_syntax.dart';

/// 一段待朗读内容。语速使用相对正常速度的倍数，与平台 API 分离。
class SpeechUtterance {
  const SpeechUtterance(
    this.text, {
    this.language = 'auto',
    this.rate = 1,
    this.voices = const [],
  });

  factory SpeechUtterance.fromNode(ContentNode node) => SpeechUtterance(
    node.text,
    language: node.param('lang/') ?? 'auto',
    rate: double.tryParse(node.param('speed/') ?? '') ?? 1,
    voices:
        node.param('voices/')?.split('|').map(Uri.decodeComponent).toList() ??
        const [],
  );

  final String text, language;
  final double rate;
  final List<String> voices;

  String get resolvedLanguage {
    if (language != 'auto') return language.replaceAll('_', '-');
    if (RegExp(r'[\u3040-\u30ff]').hasMatch(text)) return 'ja-JP';
    if (RegExp(r'[\uac00-\ud7af]').hasMatch(text)) return 'ko-KR';
    if (RegExp(r'[\u3400-\u9fff]').hasMatch(text)) return 'zh-CN';
    return 'en-US';
  }
}

/// 只收集卡片已有的录音和 TTS，不从普通文字合成新的朗读内容。
List<ContentNode> cardMediaNodes(
  ParsedContent content, {
  bool answer = false,
  Map<int, List<int>> choiceOrder = const {},
}) {
  final result = <ContentNode>[];
  void collect(ContentNode node) {
    if ((node.kind == 'Audio' && (node.param('id/') ?? '').isNotEmpty) ||
        (node.kind == 'Speak' && node.text.trim().isNotEmpty)) {
      result.add(node);
    }
    for (final child in node.children) {
      collect(child);
    }
    if (node.choice != null) {
      final options = node.choice!.options;
      final order =
          choiceOrder[node.offset] ?? List.generate(options.length, (i) => i);
      for (final i in order) {
        for (final child in options[i].nodes) {
          collect(child);
        }
      }
    }
    if (node.matchQuestion != null) {
      for (final pair in node.matchQuestion!.pairs) {
        for (final child in pair.leftNodes) {
          collect(child);
        }
        for (final child in pair.rightNodes) {
          collect(child);
        }
      }
    }
  }

  for (final node
      in answer
          ? content.nodes.skipWhile((n) => n.kind != 'answer').skip(1)
          : content.nodes.takeWhile((n) => n.kind != 'answer')) {
    collect(node);
  }
  return result;
}

String cardAutoplayLabel(String mode) => switch (mode) {
  'question' => '显示题面时',
  'answer' => '揭晓答案后',
  'both' => '题面与答案',
  _ => '仅手动播放',
};

String speechLanguageLabel(String language) =>
    switch (language.replaceAll('_', '-')) {
      'auto' => '自动识别',
      'zh-CN' => '中文',
      'en-US' => '英语 · 美式',
      'en-GB' => '英语 · 英式',
      'ja-JP' => '日语',
      'ko-KR' => '韩语',
      'fr-FR' => '法语',
      'de-DE' => '德语',
      'es-ES' => '西班牙语',
      _ => language.replaceAll('_', '-'),
    };

String speechRateLabel(double rate) =>
    '${rate.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}×';
