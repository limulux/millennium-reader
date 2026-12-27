import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'speech_engine.dart';

/// Web 端语音合成：浏览器 `speechSynthesis`（系统 / 浏览器自带中文语音）。
///
/// 各浏览器中文语音数量不同（Edge 自带多个 Neural 语音，Chrome 通常一个），
/// 全部列出让用户按角色选择；后台标签页会被浏览器节流，离开页面即暂停。
class WebSpeechEngine implements SpeechEngine, SpeechQueueEngine {
  final StreamController<SpeechEvent> _events =
      StreamController<SpeechEvent>.broadcast();
  final Set<String> _queuedIds = <String>{};
  bool _queueOpen = false;

  @override
  Stream<SpeechEvent> get events => _events.stream;

  bool get _supported => globalContext.has('speechSynthesis');

  web.SpeechSynthesis get _synth => web.window.speechSynthesis;

  void _emit(SpeechEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  Future<List<web.SpeechSynthesisVoice>> _readVoices({bool wait = true}) async {
    if (!_supported) return const <web.SpeechSynthesisVoice>[];
    final synth = _synth;
    var list = synth.getVoices().toDart;
    if (list.isEmpty && wait) {
      final done = Completer<void>();
      synth.onvoiceschanged = ((web.Event _) {
        if (!done.isCompleted) done.complete();
      }).toJS;
      try {
        await done.future.timeout(const Duration(milliseconds: 1100));
      } catch (_) {
        // 浏览器一直不回调：按没有可用语音列表处理，仍用默认中文朗读。
      }
      synth.onvoiceschanged = null;
      list = synth.getVoices().toDart;
    }
    return list;
  }

  TtsSnapshot _snapshot(List<web.SpeechSynthesisVoice> all) {
    final voices = <TtsVoice>[];
    for (final v in all) {
      final lang = v.lang;
      final l = lang.toLowerCase();
      if (!(l.startsWith('zh') || l.startsWith('yue') || l.startsWith('cmn'))) {
        continue;
      }
      voices.add(TtsVoice(
        id: v.voiceURI,
        name: v.name,
        locale: lang,
        networkRequired: !v.localService,
        engineId: 'web',
      ));
    }
    // 本地语音优先（离线可用、断网不哑）。
    voices.sort((a, b) {
      if (a.networkRequired != b.networkRequired) {
        return a.networkRequired ? 1 : -1;
      }
      return a.name.compareTo(b.name);
    });
    return TtsSnapshot(
      availability: TtsAvailability.ready,
      engineId: 'web',
      engines: const <TtsEngineInfo>[
        TtsEngineInfo(id: 'web', label: '浏览器语音合成'),
      ],
      voices: voices,
      message: voices.isEmpty ? '未检测到中文语音列表，将使用浏览器默认语音朗读' : null,
    );
  }

  @override
  Future<TtsSnapshot> init() async {
    if (!_supported) {
      return const TtsSnapshot.unsupported('当前浏览器不支持语音合成（speechSynthesis）');
    }
    return _snapshot(await _readVoices());
  }

  @override
  Future<TtsSnapshot> switchEngine(String engineId) => init();

  @override
  Future<void> speak(SpeechRequest request) => startQueue(request);

  @override
  Future<void> startQueue(SpeechRequest first) async {
    if (!_supported) {
      _emit(SpeechEvent(first.utteranceId, SpeechEventType.error,
          message: '当前浏览器不支持语音合成'));
      return;
    }
    _queuedIds.clear();
    _queueOpen = true;
    try {
      _synth.cancel();
    } catch (_) {}
    await _enqueueInternal(first);
  }

  @override
  Future<void> enqueue(SpeechRequest request) async {
    if (!_supported || !_queueOpen) {
      // 队列已被外部停掉时不往里塞残句。
      return;
    }
    await _enqueueInternal(request);
  }

  Future<void> _enqueueInternal(SpeechRequest request) async {
    final synth = _synth;
    final id = request.utteranceId;
    _queuedIds.add(id);

    final utterance = web.SpeechSynthesisUtterance(request.text);
    web.SpeechSynthesisVoice? voice;
    if (request.voiceId != null && request.voiceId!.isNotEmpty) {
      final all = await _readVoices(wait: false);
      for (final v in all) {
        if (v.voiceURI == request.voiceId) {
          voice = v;
          break;
        }
      }
    }
    if (voice != null) {
      utterance.voice = voice;
      utterance.lang = voice.lang;
    } else {
      utterance.lang = 'zh-CN';
    }
    utterance.pitch = request.pitch.clamp(0.1, 2.0);
    utterance.rate = request.rate.clamp(0.1, 4.0);
    utterance.volume = request.volume.clamp(0.0, 1.0);
    utterance.onstart = ((web.Event _) {
      if (_queuedIds.contains(id)) _emit(SpeechEvent(id, SpeechEventType.start));
    }).toJS;
    utterance.onend = ((web.Event _) {
      if (_queuedIds.remove(id)) {
        _emit(SpeechEvent(id, SpeechEventType.complete));
      }
    }).toJS;
    utterance.onerror = ((web.Event event) {
      final code = (event as web.SpeechSynthesisErrorEvent).error;
      if (!_queuedIds.remove(id)) return;
      if (code == 'interrupted' || code == 'canceled') {
        _emit(SpeechEvent(id, SpeechEventType.stopped));
      } else {
        _emit(SpeechEvent(id, SpeechEventType.error,
            message: '浏览器语音合成失败：$code'));
      }
    }).toJS;
    try {
      // 不清队列：浏览器会按顺序无缝衔接队列里的下一句。
      synth.speak(utterance);
    } catch (e) {
      _queuedIds.remove(id);
      _emit(SpeechEvent(
          id, SpeechEventType.error, message: '浏览器语音合成启动失败：$e'));
    }
  }

  @override
  Future<void> stop() async {
    _queueOpen = false;
    _queuedIds.clear();
    if (!_supported) return;
    try {
      _synth.cancel();
    } catch (_) {
      // 忽略：页面关闭 / 浏览器状态异常时 cancel 可能抛错。
    }
  }

  @override
  Future<bool> openSystemSettings() async => false;

  @override
  Future<void> dispose() async {
    await stop();
    await _events.close();
  }
}
