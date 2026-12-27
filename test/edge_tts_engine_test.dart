import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/tts/edge/edge_client.dart';
import 'package:paper_book_reader/tts/edge_tts_engine.dart';
import 'package:paper_book_reader/tts/speech_engine.dart';

class _FakeSink implements EdgeAudioSink {
  final StreamController<void> _complete =
      StreamController<void>.broadcast();
  final List<String> played = [];
  double? lastVolume;
  int stopCalls = 0;
  bool disposed = false;
  Object? playError;

  @override
  Stream<void> get onComplete => _complete.stream;

  @override
  Future<void> playFile(String path, {required double volume}) async {
    final err = playError;
    if (err != null) throw err;
    played.add(path);
    lastVolume = volume;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _complete.close();
  }

  void complete() {
    if (!_complete.isClosed) _complete.add(null);
  }
}

SpeechRequest _req({
  String id = 'u1',
  String text = '你好。',
  String voice = 'edge:zh-CN-XiaoxiaoNeural',
  double pitch = 1.0,
  double rate = 1.0,
  double volume = 1.0,
}) =>
    SpeechRequest(
      utteranceId: id,
      text: text,
      voiceId: voice,
      fallbackVoiceId: 'zh-male',
      pitch: pitch,
      rate: rate,
      volume: volume,
    );

Future<void> _flush([int ms = 10]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late Directory tempRoot;

  setUp(() async {
    tempRoot =
        await Directory.systemTemp.createTemp('edge_tts_engine_test_');
  });

  tearDown(() async {
    try {
      await tempRoot.delete(recursive: true);
    } catch (_) {}
  });

  Future<Directory> cacheDir() async => Directory('${tempRoot.path}/cache');

  test('init 列出 14 个中文云端音色；speak 换算参数、落盘播放并回传 start/complete',
      () async {
    final specs = <EdgeSpeechSpec>[];
    final sink = _FakeSink();
    final engine = EdgeTtsEngine(
      synth: (spec) async {
        specs.add(spec);
        return Uint8List.fromList([1, 2, 3, 4, 5]);
      },
      sink: sink,
      cacheDirBuilder: cacheDir,
    );
    addTearDown(engine.dispose);

    final snap = await engine.init();
    expect(snap.ready, isTrue);
    expect(snap.engineId, 'edge');
    expect(snap.voices, hasLength(14));
    expect(snap.hasCloud, isTrue);
    expect(snap.systemVoices, isEmpty);
    expect(snap.cloudVoices.every((v) => v.id.startsWith('edge:')), isTrue);

    final events = <SpeechEvent>[];
    engine.events.listen(events.add);

    await engine.speak(_req(
      text: '「你好。」',
      pitch: 0.8,
      rate: 1.25,
      volume: 0.5,
    ));
    expect(specs, hasLength(1));
    expect(specs.single.voice, 'zh-CN-XiaoxiaoNeural');
    expect(specs.single.text, '「你好。」');
    expect(specs.single.rate, '+25%');
    expect(specs.single.pitch, '-8Hz');

    expect(sink.played, hasLength(1));
    expect(sink.lastVolume, closeTo(0.5, .001));
    final file = File(sink.played.single);
    expect(await file.exists(), isTrue);
    expect(await file.readAsBytes(), [1, 2, 3, 4, 5]);
    await _flush();
    expect(events.map((e) => e.type), [SpeechEventType.start]);
    expect(events.single.utteranceId, 'u1');

    sink.complete();
    await _flush();
    expect(events.map((e) => e.type),
        [SpeechEventType.start, SpeechEventType.complete]);
  });

  test('同一句同声线同参数命中缓存不重复请求；参数变化重合成；prefetch 预取命中',
      () async {
    final specs = <EdgeSpeechSpec>[];
    final sink = _FakeSink();
    final engine = EdgeTtsEngine(
      synth: (spec) async {
        specs.add(spec);
        return Uint8List.fromList([7, specs.length]);
      },
      sink: sink,
      cacheDirBuilder: cacheDir,
    );
    addTearDown(engine.dispose);
    await engine.init();

    await engine.speak(_req(id: 'a', text: '同一句。'));
    sink.complete();
    await _flush();
    expect(specs, hasLength(1));

    // 换 utteranceId 但同文本/音色/音高/语速：命中缓存，也仍会重新播放
    await engine.speak(_req(id: 'b', text: '同一句。'));
    sink.complete();
    await _flush();
    expect(specs, hasLength(1));
    expect(sink.played, hasLength(2));
    expect(sink.played[0], sink.played[1]);

    // 音高变化 → 新 key
    await engine.speak(_req(id: 'c', text: '同一句。', pitch: 0.8));
    sink.complete();
    await _flush();
    expect(specs, hasLength(2));

    // 预取下一句 → 真正读它时不再请求，且能从缓存播放
    engine.prefetch(_req(id: 'prefetch-x', text: '下一句。', voice: 'edge:zh-CN-YunxiaNeural'));
    for (var i = 0; i < 60 && specs.length < 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(specs, hasLength(3));
    expect(specs.last.voice, 'zh-CN-YunxiaNeural');

    await engine.speak(
        _req(id: 'd', text: '下一句。', voice: 'edge:zh-CN-YunxiaNeural'));
    sink.complete();
    await _flush();
    expect(specs, hasLength(3), reason: '预取已落盘，不应再请求');
    expect(sink.played, hasLength(4));
  });

  test('合成失败发出 error 不播放；播放失败也发出 error', () async {
    final sink = _FakeSink();
    final engine = EdgeTtsEngine(
      synth: (spec) async =>
          throw EdgeTtsException('连不上云端语音，请检查网络'),
      sink: sink,
      cacheDirBuilder: cacheDir,
    );
    addTearDown(engine.dispose);
    await engine.init();
    final events = <SpeechEvent>[];
    engine.events.listen(events.add);

    await engine.speak(_req(id: 'fail-synth'));
    await _flush();
    expect(sink.played, isEmpty);
    expect(events, hasLength(1));
    expect(events.single.type, SpeechEventType.error);
    expect(events.single.utteranceId, 'fail-synth');
    expect(events.single.message, contains('连不上云端语音'));

    // 合成成功但播放器报错
    final sink2 = _FakeSink()..playError = StateError('解码失败');
    final engine2 = EdgeTtsEngine(
      synth: (spec) async => Uint8List.fromList([1, 2, 3]),
      sink: sink2,
      cacheDirBuilder: cacheDir,
    );
    addTearDown(engine2.dispose);
    await engine2.init();
    final events2 = <SpeechEvent>[];
    engine2.events.listen(events2.add);
    await engine2.speak(_req(id: 'fail-play'));
    await _flush();
    expect(events2, hasLength(1));
    expect(events2.single.type, SpeechEventType.error);
    expect(events2.single.message, contains('播放失败'));
  });

  test('stop 取消在途合成：结果返回后不播放、不发事件', () async {
    final pending = Completer<Uint8List>();
    final sink = _FakeSink();
    final engine = EdgeTtsEngine(
      synth: (spec) => pending.future,
      sink: sink,
      cacheDirBuilder: cacheDir,
    );
    addTearDown(engine.dispose);
    await engine.init();
    final events = <SpeechEvent>[];
    engine.events.listen(events.add);

    final future = engine.speak(_req(id: 'slow'));
    await _flush(5);
    await engine.stop();
    pending.complete(Uint8List.fromList([5, 5, 5]));
    await future;
    await _flush();

    expect(sink.played, isEmpty, reason: '停止后合成结果不能再开播');
    expect(events, isEmpty);
  });

  test('批量预取并发上限为 2；clearQueuedPrefetches 清掉未开始的队列项', () async {
    var active = 0;
    var maxActive = 0;
    final done = Completer<void>();
    var completedCount = 0;
    final pending = <Completer<Uint8List>>[];
    final sink = _FakeSink();
    final engine = EdgeTtsEngine(
      synth: (spec) {
        active++;
        if (active > maxActive) maxActive = active;
        final c = Completer<Uint8List>();
        pending.add(c);
        c.future.whenComplete(() {
          active--;
          completedCount++;
          if (completedCount >= 4 && !done.isCompleted) done.complete();
        });
        return c.future;
      },
      sink: sink,
      cacheDirBuilder: cacheDir,
    );
    addTearDown(engine.dispose);
    await engine.init();

    for (var i = 0; i < 6; i++) {
      engine.prefetch(_req(id: 'p$i', text: '预取第 $i 句。'));
    }
    await _flush(20);
    expect(pending, hasLength(2), reason: '同时最多跑 2 路合成，其余排队');
    // 清掉排队的 4 句：正在跑的前 2 句不受影响，后排 4 句不再发起
    engine.clearQueuedPrefetches();
    for (final c in pending) {
      c.complete(Uint8List.fromList([1, 2, 3]));
    }
    await _flush(30);
    expect(pending, hasLength(2), reason: '排队项已被清除，不会继续发起合成');
    expect(done.isCompleted, isFalse);
  });

  test('缺少音色或空文本直接报错；dispose 释放 sink', () async {
    final sink = _FakeSink();
    final engine = EdgeTtsEngine(
      synth: (spec) async => Uint8List.fromList([1]),
      sink: sink,
      cacheDirBuilder: cacheDir,
    );
    await engine.init();
    final events = <SpeechEvent>[];
    engine.events.listen(events.add);
    await engine.speak(_req(id: 'n', voice: 'zh-male'));
    await engine.speak(_req(id: 'e', text: '   '));
    await _flush();
    expect(events.map((e) => e.type),
        everyElement(SpeechEventType.error));
    expect(sink.played, isEmpty);
    await engine.dispose();
    expect(sink.disposed, isTrue);
  });
}
