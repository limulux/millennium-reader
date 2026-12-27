import 'dart:io' show Platform;

import 'android_speech_engine.dart';
import 'edge_tts_engine.dart';
import 'fallback_speech_engine.dart';
import 'speech_engine.dart';
import 'unsupported_speech_engine.dart';

SpeechEngine createSpeechEngine() {
  if (Platform.isAndroid) {
    return FallbackSpeechEngine(
      local: AndroidSpeechEngine(),
      cloud: EdgeTtsEngine(),
    );
  }
  if (Platform.isWindows) {
    // Windows 桌面端没有系统 TTS 通道：听书直接用云端神经声线（Edge TTS，
    // 纯 Dart + audioplayers 播放），断网/失败时把错误提示给界面（无本机兜底）。
    return FallbackSpeechEngine(
      local: const UnsupportedSpeechEngine('电脑端听书使用云端神经声线（需联网）'),
      cloud: EdgeTtsEngine(),
    );
  }
  return const UnsupportedSpeechEngine(
      '听书目前支持 Android 手机、Windows 桌面与 Web 浏览器');
}
