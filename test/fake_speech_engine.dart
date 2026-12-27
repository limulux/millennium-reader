import 'dart:async';

import 'package:paper_book_reader/tts/speech_engine.dart';

/// 测试用假 TTS 引擎：不发声，记录请求，由测试手动回传 start / complete / error。
class FakeSpeechEngine
    implements SpeechEngine, SpeechPrefetcher, SpeechPrefetchQueueControl {
  FakeSpeechEngine({TtsSnapshot? snapshot}) {
    this.snapshot = snapshot ?? readySnapshot;
  }

  static const TtsVoice femaleVoice = TtsVoice(
      id: 'zh-female', name: 'Chinese Female', locale: 'zh-CN');
  static const TtsVoice maleVoice = TtsVoice(
      id: 'zh-male', name: 'Chinese Male', locale: 'zh-CN');
  static const TtsSnapshot readySnapshot = TtsSnapshot(
    availability: TtsAvailability.ready,
    engineId: 'fake',
    engines: [TtsEngineInfo(id: 'fake', label: '测试引擎')],
    voices: [femaleVoice, maleVoice],
  );

  static const TtsVoice cloudFemaleVoice = TtsVoice(
      id: 'edge:zh-CN-XiaoxiaoNeural',
      name: '晓晓 · 温暖女声',
      locale: 'zh-CN',
      networkRequired: true,
      engineId: 'edge',
      source: VoiceSource.cloud,
      genderFemale: true);
  static const TtsVoice cloudMaleVoice = TtsVoice(
      id: 'edge:zh-CN-YunyangNeural',
      name: '云扬 · 新闻男声',
      locale: 'zh-CN',
      networkRequired: true,
      engineId: 'edge',
      source: VoiceSource.cloud,
      genderFemale: false);
  static const TtsVoice cloudYouthVoice = TtsVoice(
      id: 'edge:zh-CN-YunxiaNeural',
      name: '云夏 · 少年音',
      locale: 'zh-CN',
      networkRequired: true,
      engineId: 'edge',
      source: VoiceSource.cloud,
      genderFemale: false);

  /// 带云端音色 + 系统音色的组合快照（默认云端场景）。
  static const TtsSnapshot cloudReadySnapshot = TtsSnapshot(
    availability: TtsAvailability.ready,
    engineId: 'hybrid',
    engines: [
      TtsEngineInfo(id: 'edge', label: '云端神经音色（Edge TTS）'),
      TtsEngineInfo(id: 'fake', label: '测试引擎'),
    ],
    voices: [
      cloudFemaleVoice,
      cloudMaleVoice,
      cloudYouthVoice,
      femaleVoice,
      maleVoice,
    ],
  );

  final StreamController<SpeechEvent> _events =
      StreamController<SpeechEvent>.broadcast();

  late TtsSnapshot snapshot;
  Object? initError;
  bool settingsResult = true;
  bool disposed = false;
  int initCount = 0;
  final List<SpeechRequest> requests = [];
  final List<SpeechRequest> prefetched = [];
  final List<String> calls = [];

  @override
  Stream<SpeechEvent> get events => _events.stream;

  @override
  Future<TtsSnapshot> init() async {
    initCount++;
    calls.add('init');
    final err = initError;
    if (err != null) throw err;
    return snapshot;
  }

  @override
  Future<TtsSnapshot> switchEngine(String engineId) async {
    calls.add('switch:$engineId');
    return snapshot;
  }

  @override
  Future<void> speak(SpeechRequest request) async {
    calls.add('speak');
    requests.add(request);
  }

  @override
  void prefetch(SpeechRequest request) {
    prefetched.add(request);
  }

  int clearedPrefetches = 0;

  @override
  void clearQueuedPrefetches() {
    clearedPrefetches++;
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
  }

  @override
  Future<bool> openSystemSettings() async {
    calls.add('settings');
    return settingsResult;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _events.close();
  }

  /// 当前最后一条合成请求的 utteranceId。
  String get lastId => requests.last.utteranceId;

  void emit(String utteranceId, SpeechEventType type,
      {String? message, bool fallback = false}) {
    _events.add(SpeechEvent(utteranceId, type,
        message: message, fallback: fallback));
  }

  void startLast({bool fallback = false}) =>
      emit(lastId, SpeechEventType.start, fallback: fallback);
  void completeLast({bool fallback = false}) =>
      emit(lastId, SpeechEventType.complete, fallback: fallback);
  void failLast([String message = '合成失败']) =>
      emit(lastId, SpeechEventType.error, message: message);
}
