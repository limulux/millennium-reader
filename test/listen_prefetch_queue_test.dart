import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/listen/listen_controller.dart';
import 'package:paper_book_reader/tts/fallback_speech_engine.dart';
import 'package:paper_book_reader/tts/speech_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_speech_engine.dart';

const List<String> _titles = ['第一章'];
final List<String> _contents = [
  List.generate(8, (i) => '这是第 ${i + 1} 句正文。').join('\n'),
];

class _FakeQueueEngine implements SpeechEngine, SpeechQueueEngine {
  final StreamController<SpeechEvent> _events =
      StreamController<SpeechEvent>.broadcast();
  final List<SpeechRequest> queueAll = [];
  final List<SpeechRequest> startQueueCalls = [];
  final List<SpeechRequest> enqueueCalls = [];
  final List<SpeechRequest> speakCalls = [];
  int stopCalls = 0;

  @override
  Stream<SpeechEvent> get events => _events.stream;

  @override
  Future<TtsSnapshot> init() async => FakeSpeechEngine.readySnapshot;

  @override
  Future<TtsSnapshot> switchEngine(String engineId) async =>
      FakeSpeechEngine.readySnapshot;

  @override
  Future<void> speak(SpeechRequest request) async {
    speakCalls.add(request);
  }

  @override
  Future<void> startQueue(SpeechRequest first) async {
    startQueueCalls.add(first);
    queueAll.add(first);
  }

  @override
  Future<void> enqueue(SpeechRequest request) async {
    enqueueCalls.add(request);
    queueAll.add(request);
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<bool> openSystemSettings() async => true;

  @override
  Future<void> dispose() async {
    await _events.close();
  }

  void emit(String id, SpeechEventType type) {
    _events.add(SpeechEvent(id, type));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('云端预取窗口：初始化、跳句、改规则都提前备好后续 4 句并清理旧排队预取', (tester) async {
    final fake = FakeSpeechEngine(
        snapshot: FakeSpeechEngine.cloudReadySnapshot);
    final c = ListenController(
      bookId: 'pf-book',
      chapterTitles: _titles,
      chapterContents: _contents,
      engine: fake,
    );
    addTearDown(c.dispose);
    await c.initialize();
    await tester.pump();

    expect(fake.clearedPrefetches, greaterThanOrEqualTo(1));
    final initialTexts = fake.prefetched.map((r) => r.text).toSet();
    for (var i = 0; i <= ListenController.prefetchAhead; i++) {
      expect(initialTexts, contains(c.lines[i].text));
    }

    fake.prefetched.clear();
    await c.seekToLine(3); // 暂停中跳句（includeCurrent: true）：预取 3..7 共 5 句
    expect(fake.prefetched, hasLength(ListenController.prefetchAhead + 1));
    expect(fake.prefetched.first.text, c.lines[3].text);
    expect(fake.prefetched.last.text, c.lines[7].text);

    // 改规则后清空预取队列并按新音色重发
    fake.prefetched.clear();
    final role = await c.addRole('系统', presetId: 'system_voice');
    await c.saveFeatureRule(left: '第', right: '', roleId: role.id);
    expect(fake.prefetched, isNotEmpty);
    expect(fake.clearedPrefetches, greaterThanOrEqualTo(2));
  });

  testWidgets('本机原生队列播放：一次排 4 句，start 才推进字幕，complete 补队尾，暂停后忽略迟到事件',
      (tester) async {
    final qe = _FakeQueueEngine();
    final c = ListenController(
      bookId: 'nq-book',
      chapterTitles: _titles,
      chapterContents: _contents,
      engine: qe,
    );
    addTearDown(c.dispose);
    await c.initialize();
    await c.play();
    await tester.pump();

    expect(qe.startQueueCalls, hasLength(1));
    expect(qe.startQueueCalls.single.text, '这是第 1 句正文。');
    expect(qe.enqueueCalls, hasLength(ListenController.nativeQueueDepth - 1));
    expect(qe.queueAll, hasLength(ListenController.nativeQueueDepth));
    expect(qe.speakCalls, isEmpty, reason: '本机队列模式不走逐句 speak');
    expect(c.cursor, 0, reason: '还没收到 start，字幕不动');

    // 第 1 句 start：字幕在句 0；complete 后补进第 5 句，但字幕仍停在句 0 直到句 1 start
    final firstId = qe.queueAll[0].utteranceId;
    qe.emit(firstId, SpeechEventType.start);
    await tester.pump();
    expect(c.speaking, isTrue);
    expect(c.cursor, 0);

    qe.emit(firstId, SpeechEventType.complete);
    await tester.pump();
    expect(qe.queueAll, hasLength(ListenController.nativeQueueDepth + 1));
    expect(qe.queueAll.last.text, '这是第 5 句正文。');
    expect(c.cursor, 0, reason: '下一句还没 start，字幕不抢跑');

    final secondId = qe.queueAll[1].utteranceId;
    qe.emit(secondId, SpeechEventType.start);
    await tester.pump();
    expect(c.cursor, 1);
    expect(c.speaking, isTrue);

    // 暂停清空原生队列；迟到的 complete 不应触发补句
    await c.pause();
    final queuedBefore = qe.queueAll.length;
    qe.emit(qe.queueAll[2].utteranceId, SpeechEventType.complete);
    await tester.pump();
    expect(qe.queueAll, hasLength(queuedBefore));
    expect(c.playing, isFalse);
  });

  testWidgets('FallbackSpeechEngine 包裹本机队列引擎：队列事件透传给控制器', (tester) async {
    final localQe = _FakeQueueEngine();
    final hybrid = FallbackSpeechEngine(local: localQe, cloud: null);
    final c = ListenController(
      bookId: 'nq-hybrid',
      chapterTitles: _titles,
      chapterContents: _contents,
      engine: hybrid,
    );
    addTearDown(() async {
      c.dispose();
      await hybrid.dispose();
    });
    await c.initialize();
    await c.play();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(localQe.startQueueCalls, hasLength(1));
    expect(localQe.enqueueCalls, hasLength(ListenController.nativeQueueDepth - 1));

    final id0 = localQe.queueAll[0].utteranceId;
    localQe.emit(id0, SpeechEventType.start);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(c.cursor, 0);
    expect(c.speaking, isTrue);

    localQe.emit(id0, SpeechEventType.complete);
    localQe.emit(localQe.queueAll[1].utteranceId, SpeechEventType.start);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(c.cursor, 1, reason: '第 2 句 start 透传后字幕推进');
    await c.pause();
  });
}
