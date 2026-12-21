import '../content/speech.dart';

abstract interface class SpeechEngine {
  Future<void> configure(SpeechUtterance utterance);
  Future<void> speak(String text);
  Future<void> stop();
}
