import 'dart:async';

import 'edge/edge_ssml.dart';
import 'speech_engine.dart';

/// 云端优先、失败自动退回本机的组合语音引擎。
///
/// - 快照里合并云端音色（`edge:` 前缀，排前）与本机系统音色。
/// - [speak] 收到云端音色请求：先走 [cloud]；云端报错/抛异常/失败时，
///   自动改用 [local] 读同一句（用请求里的 `fallbackVoiceId` 本机声线），
///   并把之后本机事件标上 `fallback: true` 让界面提示。
/// - 失败后进入冷却期（默认 45 秒）：期间云端音色请求直接走本机，不再白等
///   一次网络超时；冷却过后下一句会重试云端，成功则自动恢复。
/// - 本机音色请求（无 `edge:` 前缀）直接走 [local]，完全不碰云端。
class FallbackSpeechEngine
    implements
        SpeechEngine,
        SpeechPrefetcher,
        SpeechPrefetchQueueControl,
        SpeechQueueEngine {
  FallbackSpeechEngine({
    required SpeechEngine local,
    SpeechEngine? cloud,
    this.cloudUnsupportedMessage,
    this.cloudCooldown = const Duration(seconds: 45),
    DateTime Function()? now,
  })  :
        // ignore: prefer_initializing_formals
        _local = local,
        // ignore: prefer_initializing_formals
        _cloud = cloud,
        _now = now ?? DateTime.now;

  final SpeechEngine _local;
  final SpeechEngine? _cloud;

  /// 没有云端实现时（Web 预览 / 非 Android）给界面的一句说明。
  final String? cloudUnsupportedMessage;
  final Duration cloudCooldown;
  final DateTime Function() _now;

  final StreamController<SpeechEvent> _events =
      StreamController<SpeechEvent>.broadcast();
  StreamSubscription<SpeechEvent>? _localSub;
  StreamSubscription<SpeechEvent>? _cloudSub;
  TtsSnapshot? _snapshot;
  DateTime? _cloudDownUntil;
  /// 本机引擎是否真的能出声；不能时云端失败无处可退，直接把错误报给界面。
  bool _localReady = false;

  String? _activeId;
  SpeechRequest? _activeRequest;
  bool _activeWantsCloud = false;
  bool _fallbackRoute = false;
  bool _localQueueMode = false;
  bool _localQueueOpen = false;
  final Set<String> _localQueueIds = <String>{};
  bool _wired = false;
  bool _disposed = false;

  TtsSnapshot? get snapshot => _snapshot;

  /// 云端冷却中（最近失败过，正在临时走本机）。
  bool get cloudDegraded {
    final until = _cloudDownUntil;
    return until != null && _now().isBefore(until);
  }

  void _emit(SpeechEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  void _wire() {
    if (_wired) return;
    _wired = true;
    _localSub = _local.events.listen(_onLocalEvent);
    _cloudSub = _cloud?.events.listen(_onCloudEvent);
  }

  @override
  Stream<SpeechEvent> get events => _events.stream;

  Future<TtsSnapshot> _safeInit(SpeechEngine engine, String label) async {
    try {
      return await engine.init();
    } catch (e) {
      return TtsSnapshot(
        availability: TtsAvailability.unavailable,
        message: '$label初始化失败：$e',
      );
    }
  }

  @override
  Future<TtsSnapshot> init() async {
    _wire();
    _cloudDownUntil = null;
    final localSnap = await _safeInit(_local, '本机语音');
    TtsSnapshot? cloudSnap;
    if (_cloud != null) {
      cloudSnap = await _safeInit(_cloud, '云端语音');
    }
    if (_disposed) {
      return _snapshot ??
          const TtsSnapshot(
              availability: TtsAvailability.unavailable, message: '语音引擎已关闭');
    }
    _localReady = localSnap.ready;
    _snapshot = _merge(localSnap, cloudSnap);
    return _snapshot!;
  }

  TtsSnapshot _merge(TtsSnapshot local, TtsSnapshot? cloud) {
    final cloudVoices = cloud?.voices ?? const <TtsVoice>[];
    final cloudReady = cloud != null && cloud.ready && cloudVoices.isNotEmpty;
    final localReady = local.ready;
    final voices = <TtsVoice>[
      ...cloudVoices,
      ...local.voices,
    ];
    final messages = <String>[];
    if (cloud == null) {
      final m = cloudUnsupportedMessage;
      if (m != null && m.isNotEmpty) messages.add(m);
    } else if (!cloudReady) {
      final m = cloud.message;
      messages.add((m != null && m.isNotEmpty) ? m : '云端神经声线暂不可用');
    }
    if (!localReady) {
      final m = local.message;
      if (m != null && m.isNotEmpty) messages.add(m);
    }
    final ready = localReady || cloudReady;
    String? message;
    if (!ready) {
      message = messages.isEmpty ? '没有可用的语音合成引擎' : messages.join('；');
    } else if (cloud != null && !cloudReady && localReady) {
      message = '${messages.join('；')}；当前使用本机系统语音';
    } else if (cloud != null && cloudReady && !localReady) {
      // 只有云端能出声（如 Windows 桌面）：直接用本机侧给出的说明，
      // 避免拼出「本机语音不可用（……），仅云端音色可用」这种绕口的长句。
      final m = local.message;
      message = (m != null && m.isNotEmpty) ? m : '仅云端音色可用';
    } else {
      message = messages.isEmpty ? null : messages.join('；');
    }
    final availability = ready
        ? TtsAvailability.ready
        : (local.availability == TtsAvailability.unsupported &&
                (cloud == null ||
                    cloud.availability == TtsAvailability.unsupported)
            ? TtsAvailability.unsupported
            : TtsAvailability.unavailable);
    return TtsSnapshot(
      availability: availability,
      engineId: 'hybrid',
      engines: [
        if (cloudReady) ...cloud.engines,
        ...local.engines,
      ],
      voices: voices,
      message: message,
    );
  }

  @override
  Future<TtsSnapshot> switchEngine(String engineId) => init();

  @override
  Future<void> speak(SpeechRequest request) async {
    _localQueueMode = false;
    _localQueueOpen = false;
    _localQueueIds.clear();
    final id = request.utteranceId;
    _activeId = id;
    _activeRequest = request;
    _fallbackRoute = false;
    final wantsCloud = _cloud != null && isEdgeVoiceId(request.voiceId);
    _activeWantsCloud = wantsCloud;
    if (!wantsCloud) {
      try {
        await _local.speak(request);
      } catch (e) {
        if (!_disposed && _activeId == id) {
          _emit(SpeechEvent(id, SpeechEventType.error,
              message: '本机语音启动失败：$e'));
        }
      }
      return;
    }
    if (cloudDegraded) {
      await _startLocalFallback(request);
      return;
    }
    try {
      await _cloud.speak(request);
    } catch (e) {
      if (!_disposed && _activeId == id) {
        await _handleCloudFailure(request, message: '$e');
      }
    }
  }

  Future<void> _handleCloudFailure(SpeechRequest request,
      {String? message}) async {
    if (_disposed || _activeId != request.utteranceId) return;
    _cloudDownUntil = _now().add(cloudCooldown);
    try {
      await _cloud?.stop();
    } catch (_) {}
    await _startLocalFallback(request, cloudError: message);
  }

  Future<void> _startLocalFallback(SpeechRequest request,
      {String? cloudError}) async {
    if (_disposed ||
        _activeId != request.utteranceId ||
        _fallbackRoute) {
      return;
    }
    _fallbackRoute = true;
    if (!_localReady) {
      // 本机没有可用的系统语音（如 Windows 桌面）：没有兜底声线可退，
      // 直接把云端失败原因报给界面，让播放停在出错这一句，而不是静默卡住。
      final detail = cloudError?.trim() ?? '';
      _emit(SpeechEvent(
        request.utteranceId,
        SpeechEventType.error,
        message: detail.isEmpty
            ? '云端神经声线连不上，请检查网络后重试'
            : '云端神经声线连不上：$detail',
      ));
      return;
    }
    final localRequest = SpeechRequest(
      utteranceId: request.utteranceId,
      text: request.text,
      voiceId: request.fallbackVoiceId,
      pitch: request.pitch,
      rate: request.rate,
      volume: request.volume,
    );
    try {
      await _local.speak(localRequest);
    } catch (e) {
      if (!_disposed && _activeId == request.utteranceId) {
        _emit(SpeechEvent(request.utteranceId, SpeechEventType.error,
            message: '本机语音朗读失败：$e', fallback: true));
      }
    }
  }

  void _onCloudEvent(SpeechEvent event) {
    if (_disposed) return;
    final id = _activeId;
    if (id == null || event.utteranceId != id || !_activeWantsCloud) return;
    if (_fallbackRoute) return; // 已切回本机：忽略云端余音
    if (event.type == SpeechEventType.error) {
      final request = _activeRequest;
      if (request == null) return;
      unawaited(_handleCloudFailure(request, message: event.message));
      return;
    }
    if (event.type == SpeechEventType.start) {
      _cloudDownUntil = null; // 云端恢复：清掉冷却
    }
    _emit(SpeechEvent(event.utteranceId, event.type,
        message: event.message, fallback: event.fallback));
  }

  @override
  Future<void> startQueue(SpeechRequest first) async {
    if (!isEdgeVoiceId(first.voiceId)) {
      _localQueueMode = true;
      _localQueueOpen = true;
      _localQueueIds.clear();
      _localQueueIds.add(first.utteranceId);
      _activeId = first.utteranceId;
      _activeRequest = first;
      _activeWantsCloud = false;
      _fallbackRoute = false;
      if (_local case final SpeechQueueEngine q) {
        await q.startQueue(first);
      } else {
        await _local.speak(first);
      }
    }
  }

  @override
  Future<void> enqueue(SpeechRequest request) async {
    if (!_localQueueMode ||
        !_localQueueOpen ||
        isEdgeVoiceId(request.voiceId)) {
      return;
    }
    _localQueueIds.add(request.utteranceId);
    if (_local case final SpeechQueueEngine q) {
      await q.enqueue(request);
    } else {
      await _local.speak(request);
    }
  }

  void _onLocalEvent(SpeechEvent event) {
    if (_disposed) return;
    if (_localQueueMode) {
      if (!_localQueueIds.contains(event.utteranceId)) return;
      if (event.type == SpeechEventType.complete ||
          event.type == SpeechEventType.error ||
          event.type == SpeechEventType.stopped) {
        _localQueueIds.remove(event.utteranceId);
      }
      _emit(SpeechEvent(event.utteranceId, event.type,
          message: event.message, fallback: event.fallback));
      return;
    }
    final id = _activeId;
    if (id == null || event.utteranceId != id) return;
    if (_activeWantsCloud && !_fallbackRoute) {
      // 本机不该为云端请求发声（可能是上一次的残留事件），忽略。
      return;
    }
    final tagFallback = _activeWantsCloud && _fallbackRoute;
    _emit(SpeechEvent(event.utteranceId, event.type,
        message: event.message, fallback: tagFallback || event.fallback));
  }

  @override
  void prefetch(SpeechRequest request) {
    if (_disposed || !isEdgeVoiceId(request.voiceId)) return;
    final cloud = _cloud;
    if (cloud == null || cloudDegraded) return;
    if (cloud case final SpeechPrefetcher prefetcher) {
      prefetcher.prefetch(request);
    }
  }

  @override
  void clearQueuedPrefetches() {
    if (_cloud case final SpeechPrefetchQueueControl ctrl) {
      ctrl.clearQueuedPrefetches();
    }
  }

  @override
  Future<void> stop() async {
    _localQueueMode = false;
    _localQueueOpen = false;
    _localQueueIds.clear();
    _activeId = null;
    _activeRequest = null;
    _activeWantsCloud = false;
    _fallbackRoute = false;
    try {
      await _local.stop();
    } catch (_) {}
    try {
      await _cloud?.stop();
    } catch (_) {}
  }

  @override
  Future<bool> openSystemSettings() => _local.openSystemSettings();

  @override
  Future<void> dispose() async {
    _disposed = true;
    _activeId = null;
    _activeRequest = null;
    try {
      await _localSub?.cancel();
    } catch (_) {}
    try {
      await _cloudSub?.cancel();
    } catch (_) {}
    try {
      await _local.dispose();
    } catch (_) {}
    try {
      await _cloud?.dispose();
    } catch (_) {}
    if (!_events.isClosed) await _events.close();
  }
}
