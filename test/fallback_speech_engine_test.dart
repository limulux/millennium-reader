import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/tts/fallback_speech_engine.dart';
import 'package:paper_book_reader/tts/speech_engine.dart';

import 'fake_speech_engine.dart';

const TtsSnapshot _cloudOnlySnapshot = TtsSnapshot(
  availability: TtsAvailability.ready,
  engineId: 'edge',
  engines: [TtsEngineInfo(id: 'edge', label: '云端神经音色（Edge TTS）')],
  voices: [
    FakeSpeechEngine.cloudFemaleVoice,
    FakeSpeechEngine.cloudMaleVoice,
  ],
);

SpeechRequest _cloudReq(String id, {String text = '你好。'}) => SpeechRequest(
      utteranceId: id,
      text: text,
      voiceId: FakeSpeechEngine.cloudFemaleVoice.id,
      fallbackVoiceId: 'zh-male',
      pitch: 0.94,
      rate: 0.92,
    );

SpeechRequest _localReq(String id) => SpeechRequest(
      utteranceId: id,
      text: '本机朗读。',
      voiceId: 'zh-male',
      pitch: 1.0,
      rate: 1.0,
    );

Future<void> _flush([int ms = 8]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

class _ThrowingCloud extends FakeSpeechEngine {
  _ThrowingCloud() : super(snapshot: _cloudOnlySnapshot);

  @override
  Future<void> speak(SpeechRequest request) async {
    calls.add('speak');
    requests.add(request);
    throw StateError('boom');
  }
}

void main() {
  test('init 合并云端与本机快照：云端音色排前、都有来源标记', () async {
    final local = FakeSpeechEngine();
    final cloud = FakeSpeechEngine(snapshot: _cloudOnlySnapshot);
    final engine = FallbackSpeechEngine(local: local, cloud: cloud);
    addTearDown(engine.dispose);

    final snap = await engine.init();
    expect(snap.ready, isTrue);
    expect(snap.engineId, 'hybrid');
    expect(snap.voices, hasLength(4));
    expect(snap.cloudVoices, hasLength(2));
    expect(snap.systemVoices, hasLength(2));
    expect(snap.voices.take(2).every((v) => v.isCloud), isTrue);
    expect(snap.hasCloud, isTrue);
    expect(snap.message, isNull);
    expect(snap.engines.map((e) => e.id), ['edge', 'fake']);
    expect(local.initCount, 1);
    expect(cloud.initCount, 1);
  });

  test('云端音色请求走云端并原样转发事件；本机音色请求完全不走云端', () async {
    final local = FakeSpeechEngine();
    final cloud = FakeSpeechEngine(snapshot: _cloudOnlySnapshot);
    final engine = FallbackSpeechEngine(local: local, cloud: cloud);
    addTearDown(engine.dispose);
    await engine.init();
    final events = <SpeechEvent>[];
    engine.events.listen(events.add);

    await engine.speak(_cloudReq('u1'));
    expect(cloud.requests, hasLength(1));
    expect(local.requests, isEmpty);
    cloud.startLast();
    cloud.completeLast();
    await _flush();
    expect(events.map((e) => e.type),
        [SpeechEventType.start, SpeechEventType.complete]);
    expect(events.every((e) => e.utteranceId == 'u1'), isTrue);
    expect(events.any((e) => e.fallback), isFalse);

    await engine.speak(_localReq('l1'));
    expect(local.requests, hasLength(1));
    expect(local.requests.single.voiceId, 'zh-male');
    expect(cloud.requests, hasLength(1), reason: '本机请求不碰云端');
    local.startLast();
    local.completeLast();
    await _flush();
    expect(events.last.type, SpeechEventType.complete);
    expect(events.last.fallback, isFalse);
  });

  test('云端失败自动退回本机（同一句同一 utteranceId、用兜底声线、事件标 fallback）；冷却期内直接本机，过期重试云端',
      () async {
    var now = DateTime(2026, 12, 27, 12, 0, 0);
    final local = FakeSpeechEngine();
    final cloud = FakeSpeechEngine(snapshot: _cloudOnlySnapshot);
    final engine = FallbackSpeechEngine(
        local: local, cloud: cloud, now: () => now);
    addTearDown(engine.dispose);
    await engine.init();
    final events = <SpeechEvent>[];
    engine.events.listen(events.add);

    // 冷却前预取会传给云端；本机请求预取不会
    engine.prefetch(_cloudReq('p1'));
    engine.prefetch(_localReq('p2'));
    expect(cloud.prefetched, hasLength(1));
    expect(local.prefetched, isEmpty);

    await engine.speak(_cloudReq('u1'));
    cloud.failLast('云端网络断了');
    await _flush(15);

    expect(local.requests, hasLength(1), reason: '云端失败后自动用本机重读');
    final fb = local.requests.single;
    expect(fb.utteranceId, 'u1');
    expect(fb.voiceId, 'zh-male', reason: '用请求里的本机兜底声线');
    expect(fb.text, '你好。');
    expect(fb.pitch, closeTo(0.94, .001));
    expect(fb.rate, closeTo(0.92, .001));
    expect(cloud.calls, contains('stop'));
    expect(events, isEmpty, reason: '云端错误被兜底吞掉，不让播放停掉');

    local.startLast();
    await _flush();
    expect(events.last.type, SpeechEventType.start);
    expect(events.last.fallback, isTrue);
    expect(events.last.utteranceId, 'u1');
    local.completeLast(fallback: false);
    await _flush();
    expect(events.last.type, SpeechEventType.complete);
    expect(events.last.fallback, isTrue, reason: '兜底路由发出的事件统一标 fallback');

    // 冷却期内：再点云端音色直接走本机，不请求云端
    expect(engine.cloudDegraded, isTrue);
    await engine.speak(_cloudReq('u2'));
    expect(cloud.requests, hasLength(1));
    expect(local.requests, hasLength(2));
    local.startLast();
    await _flush();
    expect(events.last.type, SpeechEventType.start);
    expect(events.last.fallback, isTrue);
    local.completeLast();
    await _flush();

    // 冷却期内预取不再请求云端
    engine.prefetch(_cloudReq('p3'));
    expect(cloud.prefetched, hasLength(1));

    // 冷却过期：重新尝试云端，成功后清掉降级
    now = now.add(const Duration(seconds: 46));
    expect(engine.cloudDegraded, isFalse);
    await engine.speak(_cloudReq('u3'));
    expect(cloud.requests, hasLength(2));
    cloud.startLast();
    await _flush();
    expect(engine.cloudDegraded, isFalse);
    expect(events.last.type, SpeechEventType.start);
    expect(events.last.fallback, isFalse);
    cloud.completeLast();
    await _flush();
    expect(events.last.type, SpeechEventType.complete);
    expect(events.last.fallback, isFalse);

    // 云端恢复后预取重新交给云端
    engine.prefetch(_cloudReq('p4'));
    expect(cloud.prefetched, hasLength(2));
  });

  test('cloud.speak 直接抛异常也会退回本机', () async {
    final local = FakeSpeechEngine();
    final cloud = _ThrowingCloud();
    final engine = FallbackSpeechEngine(local: local, cloud: cloud);
    addTearDown(engine.dispose);
    await engine.init();
    final events = <SpeechEvent>[];
    engine.events.listen(events.add);

    await engine.speak(_cloudReq('t1'));
    await _flush(15);
    expect(local.requests, hasLength(1));
    expect(local.requests.single.utteranceId, 't1');
    local.startLast();
    await _flush();
    expect(events.last.type, SpeechEventType.start);
    expect(events.last.fallback, isTrue);
    expect(engine.cloudDegraded, isTrue);
  });

  test('云端初始化失败 / 无云端实现 / 只有云端可用：合并快照与提示', () async {
    final brokenCloud = FakeSpeechEngine(snapshot: _cloudOnlySnapshot)
      ..initError = StateError('断网');
    final local = FakeSpeechEngine();
    final e1 = FallbackSpeechEngine(local: local, cloud: brokenCloud);
    addTearDown(e1.dispose);
    final s1 = await e1.init();
    expect(s1.ready, isTrue);
    expect(s1.hasCloud, isFalse);
    expect(s1.systemVoices, hasLength(2));
    expect(s1.message, contains('云端语音初始化失败'));
    expect(s1.message, contains('当前使用本机系统语音'));

    final e2 = FallbackSpeechEngine(
        local: FakeSpeechEngine(), cloudUnsupportedMessage: '浏览器没有云端');
    addTearDown(e2.dispose);
    final s2 = await e2.init();
    expect(s2.ready, isTrue);
    expect(s2.hasCloud, isFalse);
    expect(s2.message, '浏览器没有云端');

    final e3 = FallbackSpeechEngine(
      local: FakeSpeechEngine(
          snapshot: const TtsSnapshot.unsupported('本机没有系统语音')),
      cloud: FakeSpeechEngine(snapshot: _cloudOnlySnapshot),
    );
    addTearDown(e3.dispose);
    final s3 = await e3.init();
    expect(s3.ready, isTrue, reason: '本机不可用但云端可用仍能读');
    expect(s3.hasCloud, isTrue);
    expect(s3.message, '本机没有系统语音', reason: '只有云端可用时直接给出本机侧说明');

    final e4 = FallbackSpeechEngine(
      local: FakeSpeechEngine(
          snapshot: const TtsSnapshot.unsupported('本机没有系统语音')),
      cloud: FakeSpeechEngine(snapshot: _cloudOnlySnapshot)
        ..initError = StateError('断网'),
    );
    addTearDown(e4.dispose);
    final s4 = await e4.init();
    expect(s4.ready, isFalse);
    expect(s4.message, contains('本机没有系统语音'));
  });

  test('本机没有系统语音（桌面端）：云端失败直接把错误报给界面，不静默卡住', () async {
    final cloud = FakeSpeechEngine(snapshot: _cloudOnlySnapshot);
    final engine = FallbackSpeechEngine(
      local: FakeSpeechEngine(
          snapshot: const TtsSnapshot.unsupported('电脑端没有本机系统语音')),
      cloud: cloud,
    );
    addTearDown(engine.dispose);
    final snap = await engine.init();
    expect(snap.ready, isTrue);
    expect(snap.systemVoices, isEmpty);
    final events = <SpeechEvent>[];
    engine.events.listen(events.add);

    await engine.speak(_cloudReq('d1'));
    cloud.failLast('连接超时');
    await _flush(15);
    expect(events, hasLength(1), reason: '没有本机可退回，不能再吞掉错误');
    expect(events.single.type, SpeechEventType.error);
    expect(events.single.utteranceId, 'd1');
    expect(events.single.message, contains('连接超时'));
    expect(events.single.fallback, isFalse);

    // 冷却期内再次播放：不请求云端，直接给出错误提示
    events.clear();
    await engine.speak(_cloudReq('d2'));
    expect(cloud.requests, hasLength(1));
    await _flush(15);
    expect(events, hasLength(1));
    expect(events.single.type, SpeechEventType.error);
    expect(events.single.utteranceId, 'd2');
    expect(events.single.message, contains('云端神经声线连不上'));
  });

  test('stop 同时停掉两边并忽略旧请求的后续云端事件；dispose 释放子引擎', () async {
    final local = FakeSpeechEngine();
    final cloud = FakeSpeechEngine(snapshot: _cloudOnlySnapshot);
    final engine = FallbackSpeechEngine(local: local, cloud: cloud);
    await engine.init();
    final events = <SpeechEvent>[];
    engine.events.listen(events.add);

    await engine.speak(_cloudReq('s1'));
    await engine.stop();
    expect(local.calls, contains('stop'));
    expect(cloud.calls, contains('stop'));
    cloud.startLast();
    cloud.completeLast();
    await _flush();
    expect(events, isEmpty);

    await engine.dispose();
    expect(local.disposed, isTrue);
    expect(cloud.disposed, isTrue);
  });
}
