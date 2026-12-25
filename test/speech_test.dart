import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mecard/content/card_syntax.dart';
import 'package:mecard/content/speech.dart';
import 'package:mecard/data/speech_engine.dart';
import 'package:mecard/ui/card_playback.dart';
import 'package:mecard/ui/speech_controller.dart';

class _SpeechEngine implements SpeechEngine {
  Completer<void>? configurationGate, completion;
  final spoken = <String>[];
  bool fail = false;
  @override
  Future<void> configure(SpeechUtterance utterance) async {
    await configurationGate?.future;
    if (fail) throw StateError('没有可用语音');
  }

  @override
  Future<void> speak(String text) {
    spoken.add(text);
    completion = Completer<void>();
    return completion!.future;
  }

  @override
  Future<void> stop() async {
    completion?.complete();
    completion = null;
  }
}

void main() {
  test('仅识别已有语音，分开题面和答案，嵌套选择题按显示顺序播放', () {
    final parser = CardSyntaxParser();
    expect(cardMediaNodes(parser.parse('普通题面\n---\n普通答案')), isEmpty);
    final parsed = parser.parse(
      '题目 [F#1#隐藏]\n[P##[Speak#lang/en-US#front]]\n[Choice#fixed#\n* [Audio#ID/a#first.wav]\n- [Speak#lang/en-US#second]\n]\n---\n[Speak#lang/en-US#answer]',
    );
    final choice = parsed.questionChoices.single;
    final question = cardMediaNodes(
      parsed,
      choiceOrder: {
        choice.offset: [1, 0],
      },
    );
    expect(question.map((n) => n.text), ['front', 'second', 'first.wav']);
    expect(cardMediaNodes(parsed, answer: true).single.text, 'answer');
    expect(const SpeechUtterance('你好').resolvedLanguage, 'zh-CN');
    expect(const SpeechUtterance('Hello').resolvedLanguage, 'en-US');
  });
  test('加载中切卡取消旧请求，新朗读仍能开始，旧卡销毁不会停止新卡', () async {
    final engine = _SpeechEngine()..configurationGate = Completer<void>();
    final speech = CardSpeechController(engine);
    final first = Object(), next = Object();
    final loading = speech.toggle(
      first,
      'question',
      const SpeechUtterance('旧卡'),
    );
    await Future<void>.delayed(Duration.zero);
    speech.stop(owner: first);
    final playing = speech.toggle(
      next,
      'question',
      const SpeechUtterance('新卡'),
    );
    engine.configurationGate!.complete();
    await loading;
    await playing;
    expect(engine.spoken, ['新卡']);
    speech.stop(owner: first);
    expect(speech.speaking, isTrue);
    speech.stop(owner: next);
    await Future<void>.delayed(Duration.zero);
    expect(speech.speaking, isFalse);
    speech.dispose();
  });

  test('录音与朗读互斥，导航停止当前播放；语音失败后允许重试', () async {
    final engine = _SpeechEngine()..fail = true;
    final speech = CardSpeechController(engine);
    final owner = Object();
    await speech.toggle(owner, 'q', const SpeechUtterance('Hello'));
    expect(speech.error, '没有可用语音');
    engine.fail = false;
    var recordingStopped = false;
    final recording = Object();
    CardPlayback.claim(recording, () {
      recordingStopped = true;
      CardPlayback.release(recording);
    });
    await speech.toggle(owner, 'q', const SpeechUtterance('Hello'));
    expect(recordingStopped, isTrue);
    expect(speech.speaking, isTrue);
    CardPlayback.claim(recording, () => CardPlayback.release(recording));
    expect(speech.speaking, isFalse);
    await Future<void>.delayed(Duration.zero);
    await speech.toggle(owner, 'q', const SpeechUtterance('Again'));
    CardPlayback.stopCurrent();
    expect(speech.speaking, isFalse);
    await Future<void>.delayed(Duration.zero);
    speech.dispose();
  });
}
