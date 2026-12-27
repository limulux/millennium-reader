import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'speech_engine.dart';

/// Android 原生系统 TTS（`paper_book_reader/tts` 通道）。
///
/// 对应 MainActivity 里的 `TextToSpeech` 封装：支持枚举系统语音引擎与中文
/// 音色、按句合成（`QUEUE_FLUSH` + utteranceId 回调）、音高 / 语速 / 音量，
/// 以及跳到系统「文字转语音」设置页安装语音包。
class AndroidSpeechEngine implements SpeechEngine, SpeechQueueEngine {
  static const MethodChannel _channel =
      MethodChannel('paper_book_reader/tts');

  final StreamController<SpeechEvent> _events =
      StreamController<SpeechEvent>.broadcast();
  bool _listening = false;

  @override
  Stream<SpeechEvent> get events => _events.stream;

  void _ensureHandler() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'event') return null;
      final args = _stringMap(call.arguments);
      final id = args['id'] as String? ?? '';
      final type = args['type'] as String? ?? '';
      final message = args['message'] as String?;
      if (id.isEmpty) return null;
      switch (type) {
        case 'start':
          _emit(SpeechEvent(id, SpeechEventType.start));
        case 'complete':
          _emit(SpeechEvent(id, SpeechEventType.complete));
        case 'error':
          _emit(SpeechEvent(id, SpeechEventType.error, message: message));
        case 'stopped':
          _emit(SpeechEvent(id, SpeechEventType.stopped));
      }
      return null;
    });
  }

  void _emit(SpeechEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  static Map<String, dynamic> _stringMap(Object? raw) {
    if (raw is! Map) return const <String, dynamic>{};
    return <String, dynamic>{
      for (final entry in raw.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
  }

  Future<TtsSnapshot> _probe(String method, Map<String, Object?>? args) async {
    _ensureHandler();
    try {
      final raw = await _channel.invokeMethod<Object?>(method, args);
      return _parseSnapshot(_stringMap(raw));
    } on MissingPluginException {
      return const TtsSnapshot.unsupported('当前设备没有系统语音朗读能力');
    } on PlatformException catch (e) {
      return TtsSnapshot(
        availability: TtsAvailability.unavailable,
        message: e.message ?? '系统语音引擎不可用（${e.code}）',
      );
    } catch (e) {
      return TtsSnapshot(
        availability: TtsAvailability.unavailable,
        message: '系统语音引擎初始化失败：$e',
      );
    }
  }

  TtsSnapshot _parseSnapshot(Map<String, dynamic> map) {
    final rawAvail = map['availability'] as String? ?? 'unavailable';
    final availability = switch (rawAvail) {
      'ready' => TtsAvailability.ready,
      'missingChineseVoice' => TtsAvailability.missingChineseVoice,
      'unsupported' => TtsAvailability.unsupported,
      _ => TtsAvailability.unavailable,
    };
    final engines = <TtsEngineInfo>[];
    final rawEngines = map['engines'];
    if (rawEngines is List) {
      for (final item in rawEngines) {
        final m = _stringMap(item);
        final id = m['id'] as String? ?? '';
        final label = m['label'] as String? ?? '';
        if (id.isNotEmpty) {
          engines.add(TtsEngineInfo(
              id: id, label: label.isEmpty ? id : label));
        }
      }
    }
    final voices = <TtsVoice>[];
    final rawVoices = map['voices'];
    if (rawVoices is List) {
      for (final item in rawVoices) {
        final m = _stringMap(item);
        final id = m['id'] as String? ?? '';
        if (id.isEmpty) continue;
        voices.add(TtsVoice(
          id: id,
          name: m['name'] as String? ?? id,
          locale: m['locale'] as String? ?? '',
          networkRequired: m['network'] == true,
          engineId: map['engineId'] as String? ?? '',
        ));
      }
    }
    return TtsSnapshot(
      availability: availability,
      engineId: map['engineId'] as String? ?? '',
      engines: engines,
      voices: voices,
      message: map['message'] as String?,
    );
  }

  @override
  Future<TtsSnapshot> init() => _probe('init', null);

  @override
  Future<TtsSnapshot> switchEngine(String engineId) =>
      _probe('init', <String, Object?>{'engineId': engineId});

  @override
  Future<void> speak(SpeechRequest request) =>
      _invokeSpeak('speak', request);

  @override
  Future<void> startQueue(SpeechRequest first) =>
      _invokeSpeak('speak', first);

  @override
  Future<void> enqueue(SpeechRequest request) =>
      _invokeSpeak('enqueue', request);

  Future<void> _invokeSpeak(String method, SpeechRequest request) async {
    _ensureHandler();
    try {
      final ok = await _channel.invokeMethod<bool>(method, <String, Object?>{
        'id': request.utteranceId,
        'text': request.text,
        'voice': request.voiceId,
        'pitch': request.pitch,
        'rate': request.rate,
        'volume': request.volume,
      });
      if (ok == false) {
        _emit(SpeechEvent(request.utteranceId, SpeechEventType.error,
            message: '系统语音拒绝了这次朗读（引擎可能未就绪）'));
      }
    } on MissingPluginException {
      _emit(SpeechEvent(request.utteranceId, SpeechEventType.error,
          message: '当前设备没有系统语音朗读能力'));
    } on PlatformException catch (e) {
      _emit(SpeechEvent(request.utteranceId, SpeechEventType.error,
          message: e.message ?? '系统语音调用失败（${e.code}）'));
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (e) {
      debugPrint('停止系统语音失败 $e');
    }
  }

  @override
  Future<bool> openSystemSettings() async {
    try {
      final ok = await _channel.invokeMethod<bool>('openSettings');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> dispose() async {
    await stop();
    if (_listening) {
      _listening = false;
      try {
        _channel.setMethodCallHandler(null);
      } catch (_) {}
    }
    await _events.close();
  }
}
