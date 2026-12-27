import 'speech_engine.dart';
import 'speech_engine_factory_web.dart'
    if (dart.library.io) 'speech_engine_factory_io.dart' as platform;

/// 按平台创建默认语音引擎：Android 走原生 TTS，Web 走 speechSynthesis，
/// 其它桌面平台暂不支持（由上层给出提示）。
SpeechEngine createSpeechEngine() => platform.createSpeechEngine();
