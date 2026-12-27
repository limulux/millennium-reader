import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'edge/edge_client.dart';
import 'edge/edge_ssml.dart';
import 'edge/edge_voices.dart';
import 'speech_engine.dart';

/// 云端合成函数（测试可注入假实现）。
typedef EdgeSynth = Future<Uint8List> Function(EdgeSpeechSpec spec);

/// 云端音频播放出口（默认用 audioplayers；测试可注入假实现）。
abstract interface class EdgeAudioSink {
  Stream<void> get onComplete;
  Future<void> playFile(String path, {required double volume});
  Future<void> stop();
  Future<void> dispose();
}

class AudioplayersEdgeSink implements EdgeAudioSink {
  final AudioPlayer _player = AudioPlayer();
  final StreamController<void> _complete =
      StreamController<void>.broadcast();
  StreamSubscription<void>? _completeSub;
  bool _wired = false;

  void _wire() {
    if (_wired) return;
    _wired = true;
    _completeSub = _player.onPlayerComplete.listen((_) {
      if (!_complete.isClosed) _complete.add(null);
    });
    unawaited(() async {
      try {
        await _player.setReleaseMode(ReleaseMode.stop);
      } catch (_) {
        // 平台插件尚未就绪：开始播放时仍会再试。
      }
    }());
  }

  @override
  Stream<void> get onComplete => _complete.stream;

  @override
  Future<void> playFile(String path, {required double volume}) async {
    _wire();
    try {
      await _player.stop();
    } catch (_) {}
    await _player.play(DeviceFileSource(path), volume: volume);
  }

  @override
  Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    try {
      await _completeSub?.cancel();
    } catch (_) {}
    try {
      await _player.dispose();
    } catch (_) {}
    if (!_complete.isClosed) await _complete.close();
  }
}

/// 云端神经音色引擎（微软 Edge 大声朗读）。
///
/// - 启动时不联网：音色表内置 14 个中文音色，立刻可用；第一句开播时才连云端。
/// - 每句合成 mp3 落到临时缓存目录（LRU 清理），同一句重听不重复请求。
/// - 支持 `prefetch` 预取下一句，逐句播放更连贯。
/// - 任何网络/协议/播放异常都通过 error 事件回传，由 [FallbackSpeechEngine]
///   自动改用本机系统语音。
class EdgeTtsEngine
    implements SpeechEngine, SpeechPrefetcher, SpeechPrefetchQueueControl {
  EdgeTtsEngine({
    EdgeSynth? synth,
    EdgeAudioSink? sink,
    Future<Directory> Function()? cacheDirBuilder,
    this.maxCacheFiles = 160,
  })  : _sink = sink ?? AudioplayersEdgeSink(),
        // ignore: prefer_initializing_formals
        _cacheDirBuilder = cacheDirBuilder {
    if (synth != null) {
      _synth = synth;
    } else {
      final c = EdgeTtsClient();
      _client = c;
      _synth = c.synthesize;
    }
  }

  late final EdgeSynth _synth;
  EdgeTtsClient? _client;

  /// 后台预取最多同时跑 2 路，防止短句瞬间发起一堆 WebSocket 被微软限流。
  static const int maxConcurrentPrefetch = 2;
  final EdgeAudioSink _sink;
  final Future<Directory> Function()? _cacheDirBuilder;
  final int maxCacheFiles;

  final StreamController<SpeechEvent> _events =
      StreamController<SpeechEvent>.broadcast();
  StreamSubscription<void>? _completeSub;
  Directory? _cacheDir;
  final Map<String, Future<File>> _inflight = {};
  final Set<String> _prefetching = {};
  final Map<String, EdgeSpeechSpec> _prefetchQueue = {};
  int _activePrefetches = 0;
  int _seq = 0;
  int _writesSincePrune = 0;
  String? _activeId;
  String? _playingId;
  bool _disposed = false;

  void _emit(SpeechEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  void _wireSink() {
    _completeSub ??= _sink.onComplete.listen((_) => _onPlaybackComplete());
  }

  void _onPlaybackComplete() {
    final id = _playingId;
    if (id == null) return;
    _playingId = null;
    if (!_disposed && id == _activeId) {
      _emit(SpeechEvent(id, SpeechEventType.complete));
    }
  }

  @override
  Stream<SpeechEvent> get events => _events.stream;

  @override
  Future<TtsSnapshot> init() async {
    _wireSink();
    return TtsSnapshot(
      availability: TtsAvailability.ready,
      engineId: 'edge',
      engines: const [
        TtsEngineInfo(id: 'edge', label: '云端神经音色（Edge TTS）'),
      ],
      voices: buildEdgeVoices(),
    );
  }

  @override
  Future<TtsSnapshot> switchEngine(String engineId) => init();

  String? _shortVoice(String? voiceId) {
    if (!isEdgeVoiceId(voiceId)) return null;
    final short = edgeShortName(voiceId!);
    return short.isEmpty ? null : short;
  }

  @override
  Future<void> speak(SpeechRequest request) async {
    final id = request.utteranceId;
    final token = ++_seq;
    _activeId = id;
    _playingId = null;
    final text = edgeSanitizeText(request.text);
    if (text.isEmpty) {
      _emit(SpeechEvent(id, SpeechEventType.error,
          message: '这一句没有可朗读的文字'));
      return;
    }
    final short = _shortVoice(request.voiceId);
    if (short == null) {
      _emit(SpeechEvent(id, SpeechEventType.error,
          message: '没有指定云端音色'));
      return;
    }
    _wireSink();
    try {
      await _sink.stop();
    } catch (_) {}
    if (_disposed || token != _seq) return;
    final spec = EdgeSpeechSpec(
      voice: short,
      text: text,
      rate: edgeRateString(request.rate),
      pitch: edgePitchString(request.pitch),
    );
    final key = _cacheKey(spec);
    File file;
    try {
      file = await _fileFor(key, spec);
    } catch (e) {
      if (_disposed || token != _seq) return;
      _emit(SpeechEvent(
        id,
        SpeechEventType.error,
        message: e is EdgeTtsException ? e.message : '云端语音合成失败：$e',
      ));
      return;
    }
    if (_disposed || token != _seq) return;
    try {
      _playingId = id;
      await _sink.playFile(file.path,
          volume: request.volume.clamp(0.0, 1.0).toDouble());
      if (_disposed || token != _seq) return;
      _emit(SpeechEvent(id, SpeechEventType.start));
    } catch (e) {
      if (token != _seq || _disposed) return;
      _playingId = null;
      _emit(SpeechEvent(id, SpeechEventType.error,
          message: '云端语音播放失败：$e'));
    }
  }

  @override
  void prefetch(SpeechRequest request) {
    if (_disposed) return;
    final short = _shortVoice(request.voiceId);
    if (short == null) return;
    final text = edgeSanitizeText(request.text);
    if (text.isEmpty) return;
    final spec = EdgeSpeechSpec(
      voice: short,
      text: text,
      rate: edgeRateString(request.rate),
      pitch: edgePitchString(request.pitch),
    );
    final key = _cacheKey(spec);
    if (_prefetching.contains(key) || _inflight.containsKey(key)) return;
    _prefetching.add(key);
    _prefetchQueue[key] = spec;
    _pumpPrefetchQueue();
  }

  @override
  void clearQueuedPrefetches() {
    for (final k in _prefetchQueue.keys) {
      _prefetching.remove(k);
    }
    _prefetchQueue.clear();
  }

  void _pumpPrefetchQueue() {
    while (!_disposed &&
        _activePrefetches < maxConcurrentPrefetch &&
        _prefetchQueue.isNotEmpty) {
      final entry = _prefetchQueue.entries.first;
      _prefetchQueue.remove(entry.key);
      if (_inflight.containsKey(entry.key)) {
        _prefetching.remove(entry.key);
        continue;
      }
      _activePrefetches++;
      final key = entry.key;
      unawaited(() async {
        try {
          await _fileFor(key, entry.value);
        } catch (_) {
          // 预取失败不打扰用户；轮到这句时 speak 会重试并回报错误。
        } finally {
          _prefetching.remove(key);
          _activePrefetches--;
          _pumpPrefetchQueue();
        }
      }());
    }
  }

  @override
  Future<void> stop() async {
    _seq++;
    _activeId = null;
    _playingId = null;
    try {
      await _sink.stop();
    } catch (_) {}
  }

  @override
  Future<bool> openSystemSettings() async => false;

  @override
  Future<void> dispose() async {
    _disposed = true;
    _prefetchQueue.clear();
    _client?.dispose();
    _seq++;
    _activeId = null;
    _playingId = null;
    try {
      await _completeSub?.cancel();
    } catch (_) {}
    try {
      await _sink.dispose();
    } catch (_) {}
    if (!_events.isClosed) await _events.close();
  }

  // ---- 缓存 ----

  String _cacheKey(EdgeSpeechSpec spec) {
    final data = utf8.encode(
        '${spec.voice}|${spec.rate}|${spec.pitch}|${spec.text}');
    final a = _fnv1a32(data);
    final b = _fnv1a32(data, basis: 0x2F1B3C5D);
    return a.toRadixString(16).padLeft(8, '0') +
        b.toRadixString(16).padLeft(8, '0');
  }

  int _fnv1a32(List<int> bytes, {int basis = 0x811C9DC5}) {
    var hash = basis;
    for (final b in bytes) {
      hash ^= b;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash;
  }

  Future<Directory> _ensureCacheDir() async {
    final cached = _cacheDir;
    if (cached != null) return cached;
    Directory dir;
    try {
      final builder = _cacheDirBuilder;
      if (builder != null) {
        dir = await builder();
      } else {
        final base = await getTemporaryDirectory();
        dir = Directory('${base.path}${Platform.pathSeparator}edge_tts');
      }
    } catch (_) {
      dir = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}edge_tts');
    }
    _cacheDir = dir;
    return dir;
  }

  Future<File> _fileFor(String key, EdgeSpeechSpec spec) {
    final existing = _inflight[key];
    if (existing != null) return existing;
    final future = _loadOrSynth(key, spec).whenComplete(() {
      _inflight.remove(key);
    });
    _inflight[key] = future;
    return future;
  }

  Future<File> _loadOrSynth(String key, EdgeSpeechSpec spec) async {
    final dir = await _ensureCacheDir();
    final file = File('${dir.path}${Platform.pathSeparator}$key.mp3');
    try {
      if (await file.exists() && await file.length() > 0) {
        unawaited(_touch(file));
        return file;
      }
    } catch (_) {}
    final bytes = await _synth(spec);
    if (bytes.isEmpty) {
      throw EdgeTtsException('云端没有返回语音（可能被限流或音色暂不可用）');
    }
    await dir.create(recursive: true);
    final tmp = File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    try {
      if (await file.exists()) await file.delete();
      await tmp.rename(file.path);
    } catch (_) {
      // 重命名失败（极少见）：退而直接用临时文件路径返回。
      return tmp;
    }
    if (++_writesSincePrune >= 12) {
      _writesSincePrune = 0;
      unawaited(_prune(dir));
    }
    return file;
  }

  Future<void> _touch(File file) async {
    try {
      await file.setLastModified(DateTime.now());
    } catch (_) {}
  }

  Future<void> _prune(Directory dir) async {
    try {
      final files = <File>[];
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.mp3')) {
          files.add(entity);
        }
      }
      if (files.length <= maxCacheFiles) return;
      final stats = <(File, DateTime)>[];
      for (final f in files) {
        try {
          stats.add((f, (await f.stat()).modified));
        } catch (_) {}
      }
      stats.sort((a, b) => a.$2.compareTo(b.$2));
      final removeCount = files.length - (maxCacheFiles * 3 ~/ 4);
      for (var i = 0; i < removeCount && i < stats.length; i++) {
        try {
          await stats[i].$1.delete();
        } catch (_) {}
      }
    } catch (_) {
      // 清理失败不影响播放。
    }
  }
}
