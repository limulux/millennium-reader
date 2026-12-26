import 'dart:async';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';

import 'sound_bank.dart' show createSoundPlayer;

/// 书架音效事件：把书从书架抽出 / 翻开封面 / 放回。
enum ShelfSoundEvent { pull, open, shelve }

/// 书架「取书 / 归架」音效池。
///
/// 单独于翻页池：书架空闲时只预热 6 个播放器（2 抽出 + 2 翻开 + 2 归架），
/// 每个播放器固定挂一个采样，触发时只 setVolume + stop/resume。这样第一次
/// 点书就能出声，又不会像整套翻页池那样在书架首屏同步创建 9 个播放器。
///
/// 随机化与翻页池一致：不连续命中同一个采样、音量 ±6% 抖动；
/// 音量走 [setGain]（由 AudioService.setVolume 同步设置里的「声音音量」）。
class ShelfSoundBank {
  ShelfSoundBank({
    required this._random,
    List<String> pullSamples = const <String>[
      'audio/ui/shelf_pull_1.wav',
      'audio/ui/shelf_pull_2.wav',
    ],
    List<String> openSamples = const <String>[
      'audio/ui/shelf_open_1.wav',
      'audio/ui/shelf_open_2.wav',
    ],
    List<String> shelveSamples = const <String>[
      'audio/ui/shelf_shelve_1.wav',
      'audio/ui/shelf_shelve_2.wav',
    ],
    this.pullVolume = 1.0,
    this.openVolume = 1.0,
    this.shelveVolume = 0.85,
    this.preloadGap = const Duration(milliseconds: 110),
    Future<AudioPlayer> Function()? createPlayer,
  })  : _createPlayer = createPlayer ?? createSoundPlayer,
        _samples = <ShelfSoundEvent, List<String>>{
          ShelfSoundEvent.pull: pullSamples,
          ShelfSoundEvent.open: openSamples,
          ShelfSoundEvent.shelve: shelveSamples,
        };

  final Random _random;
  final Future<AudioPlayer> Function() _createPlayer;
  final Map<ShelfSoundEvent, List<String>> _samples;

  /// 取书 / 翻开封面 / 归架各自的基准音量（再乘设置里的总音量与随机抖动）。
  final double pullVolume;
  final double openVolume;
  final double shelveVolume;

  /// 逐个创建播放器时的间隔：分帧预热，不和书架首屏抢主线程。
  final Duration preloadGap;

  /// 每个事件各自的预载播放器：下标 = 采样序号。
  final Map<ShelfSoundEvent, List<AudioPlayer>> _players =
      <ShelfSoundEvent, List<AudioPlayer>>{
    ShelfSoundEvent.pull: <AudioPlayer>[],
    ShelfSoundEvent.open: <AudioPlayer>[],
    ShelfSoundEvent.shelve: <AudioPlayer>[],
  };

  /// 最近命中的采样序号（每个事件保留 1 个，避免连续重复）。
  final Map<ShelfSoundEvent, List<int>> _recentPicks =
      <ShelfSoundEvent, List<int>>{};

  double _gain = 0.75;
  bool _preloaded = false;
  bool _disposed = false;
  Future<void>? _preloading;

  bool get isPreloaded => _preloaded;

  double get gain => _gain;

  void setGain(double value) => _gain = value.clamp(0.0, 1.0);

  /// 逐个创建并预载 6 个播放器，每个之间让出 [preloadGap]。
  ///
  /// 幂等：重复调用（或与第一次点书并发）共用同一个 Future，
  /// 不会重复创建播放器。
  Future<void> preload() {
    if (_preloaded || _disposed) return Future<void>.value();
    return _preloading ??= _preload();
  }

  Future<void> _preload() async {
    try {
      var created = 0;
      for (final event in ShelfSoundEvent.values) {
        final pool = _samples[event]!;
        final players = _players[event]!;
        for (var i = 0; i < pool.length; i++) {
          if (created > 0) await Future<void>.delayed(preloadGap);
          created++;
          if (_disposed) return;
          final player = await _createPlayer();
          if (_disposed) {
            await player.dispose();
            return;
          }
          await player.setSource(AssetSource(pool[i]));
          if (_disposed) {
            await player.dispose();
            return;
          }
          players.add(player);
        }
      }
      if (_disposed) return;
      _preloaded = true;
    } catch (_) {
      // 预热失败：清掉半成品，下次（例如下一次点书）还能重新预热。
      for (final players in _players.values) {
        for (final player in players) {
          try {
            await player.dispose();
          } catch (_) {}
        }
        players.clear();
      }
      rethrow;
    } finally {
      _preloading = null;
    }
  }

  /// 播放一声取书 / 翻开封面 / 归架。必须先 [preload] 就绪，否则静默跳过。
  Future<void> play(ShelfSoundEvent event) async {
    if (!_preloaded || _disposed) return;
    final pool = _samples[event]!;
    final players = _players[event]!;
    if (players.isEmpty || pool.isEmpty) return;
    final pick = _pick(event, pool.length);
    final player = players[pick];
    final base = event == ShelfSoundEvent.pull
        ? pullVolume
        : event == ShelfSoundEvent.open
            ? openVolume
            : shelveVolume;
    // 每个事件只有 2 个播放器轮换，同一条采样可能在上一声还没播完时就
    // 再次触发；先 stop 回到开头，保证重放不会哑掉或从中途接着放。
    await player.stop();
    await player.setVolume(_volume(base));
    await player.resume();
  }

  /// 选采样：避开上一次命中的序号。
  int _pick(ShelfSoundEvent event, int length) {
    if (length <= 1) return 0;
    final recent = _recentPicks.putIfAbsent(event, () => <int>[]);
    var index = _random.nextInt(length);
    var guard = 0;
    while (recent.contains(index) && guard++ < 8) {
      index = _random.nextInt(length);
    }
    recent.add(index);
    if (recent.length > 1) recent.removeAt(0);
    return index;
  }

  /// volume：±6% 随机，再乘以总增益；保持在 0..1。
  double _volume(double base) {
    final jitter = 1.0 + (_random.nextDouble() * 2 - 1) * 0.06;
    return (base * jitter * _gain).clamp(0.0, 1.0);
  }

  Future<void> dispose() async {
    _disposed = true;
    for (final players in _players.values) {
      for (final player in players) {
        try {
          await player.dispose();
        } catch (_) {}
      }
      players.clear();
    }
    _preloaded = false;
  }
}
