import 'dart:async';

import 'speech_engine.dart';

/// 没有系统 TTS 的平台（桌面等）：所有探测都返回 unsupported，由界面给出说明。
class UnsupportedSpeechEngine implements SpeechEngine {
  const UnsupportedSpeechEngine(this.message);
  final String message;

  @override
  Stream<SpeechEvent> get events => const Stream<SpeechEvent>.empty();

  @override
  Future<TtsSnapshot> init() async => TtsSnapshot.unsupported(message);

  @override
  Future<TtsSnapshot> switchEngine(String engineId) async =>
      TtsSnapshot.unsupported(message);

  @override
  Future<void> speak(SpeechRequest request) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<bool> openSystemSettings() async => false;

  @override
  Future<void> dispose() async {}
}
