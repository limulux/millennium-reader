import 'fallback_speech_engine.dart';
import 'speech_engine.dart';
import 'web_speech_engine.dart';

SpeechEngine createSpeechEngine() => FallbackSpeechEngine(
      local: WebSpeechEngine(),
      cloudUnsupportedMessage: '云端神经声线仅手机版提供，当前使用浏览器本机语音',
    );
