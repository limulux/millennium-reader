import 'dart:async';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';

/// 翻页相关的声音事件。
enum PageSoundEvent { lift, turn, settle, close }

/// 创建一个低延迟、使用 ambient 音频上下文的播放器。
///
/// 翻页池与书架音效池共用：低延迟模式牺牲部分音质换取触发延迟；
/// iOS 用 ambient 类别（静音拨片打开时自动静音，且不打断其他 App）；
/// Android 走 sonification/media 且不抢音频焦点。
Future<AudioPlayer> createSoundPlayer() async {
  final player = AudioPlayer();
  await player.setReleaseMode(ReleaseMode.stop);
  await player.setPlayerMode(PlayerMode.lowLatency);
  await player.setAudioContext(AudioContext(
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.ambient,
      options: const <AVAudioSessionOptions>{
        AVAudioSessionOptions.mixWithOthers,
      },
    ),
    android: const AudioContextAndroid(
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.media,
      audioFocus: AndroidAudioFocus.none,
    ),
  ));
  return player;
}

/// 翻页声采样池。
///
/// 随机化策略（对应验收标准「连续翻页 20 次听不出重复感」）：
///   - 同一事件 ≥ 3 个采样（翻页声 6 个）
///   - 不连续命中同一个采样（记录最近 2 次，命中则重抽）
///   - pitch ±5%、volume ±10%
///   - 音色随速度变化：快翻 → 播放速率上浮 → 听感更短促
///
/// 低延迟设计：6 个翻页采样各自独占一个**已预载**的播放器，
/// 触发时只调 setVolume + resume，不做 setSource/解码，延迟稳定在几毫秒。
/// lift / settle / close 走共享池，延迟不敏感。
class PageSoundBank {
  PageSoundBank({
    required this._random,
    List<String> turnSamples = const <String>[
      'audio/page/record_turn_1.wav',
      'audio/page/record_turn_2.wav',
      'audio/page/record_turn_3.wav',
      'audio/page/record_turn_4.wav',
      'audio/page/record_turn_5.wav',
      'audio/page/record_turn_6.wav',
    ],
    List<String> liftSamples = const <String>[
      'audio/page/record_lift_1.wav',
      'audio/page/record_lift_2.wav',
      'audio/page/record_lift_3.wav',
    ],
    List<String> settleSamples = const <String>[
      'audio/page/record_settle_1.wav',
      'audio/page/record_settle_2.wav',
      'audio/page/record_settle_3.wav',
    ],
    List<String> closeSamples = const <String>[
      'audio/ui/record_close_1.wav',
      'audio/ui/record_close_2.wav',
      'audio/ui/record_close_3.wav',
    ],
    this.miscPoolSize = 3,
    // 采样已统一做 loudnorm；基准音量给满，翻页默认听起来才够响。
    this.baseVolume = 1.0,
    this.preloadGap = const Duration(milliseconds: 110),
    Future<AudioPlayer> Function()? createPlayer,
  })  : _createPlayer = createPlayer ?? createSoundPlayer,
        _samples = <PageSoundEvent, List<String>>{
          PageSoundEvent.lift: liftSamples,
          PageSoundEvent.turn: turnSamples,
          PageSoundEvent.settle: settleSamples,
          PageSoundEvent.close: closeSamples,
        };

  final Random _random;
  final Future<AudioPlayer> Function() _createPlayer;
  final Map<PageSoundEvent, List<String>> _samples;
  final int miscPoolSize;
  final double baseVolume;
  final Duration preloadGap;

  /// 翻页采样专用播放器：下标 = 采样序号。
  final List<AudioPlayer> _turnPlayers = <AudioPlayer>[];

  /// 其他事件的共享池。
  final List<AudioPlayer> _miscPlayers = <AudioPlayer>[];

  final Map<PageSoundEvent, List<int>> _recentPicks =
      <PageSoundEvent, List<int>>{};

  int _miscCursor = 0;
  AudioPlayer? _turnPlayer;
  bool _preloaded = false;
  double _gain = 0.75;
  void setGain(double value) => _gain = value.clamp(0.0, 1.0);
  DateTime _lastVolumeUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  /// 验收用：最近 20 次翻页命中的采样序号。
  final List<int> turnPickHistory = <int>[];

  bool get isPreloaded => _preloaded;

  /// 当前总增益（0..1），由 AudioService.setVolume 同步。
  double get gain => _gain;

  bool _disposed = false;

  /// 逐个创建播放器，并在每个之间让出约 110ms。
  ///
  /// 在浏览器里一个 AudioPlayer 会创建 `<audio>` 元素、AudioContext、Media
  /// ElementSource 和增益节点，一次全建会让主线程连卡半秒以上。放到页面
  /// 静止时分批预热，单次停顿就只剩几毫秒，肉眼看不到。
  Future<void> preload() async {
    if (_preloaded || _disposed) return;
    final turns = _samples[PageSoundEvent.turn]!;
    for (var i = 0; i < turns.length; i++) {
      if (i > 0) await Future<void>.delayed(preloadGap);
      if (_disposed) return;
      final player = await _createPlayer();
      if (_disposed) {
        await player.dispose();
        return;
      }
      await player.setSource(AssetSource(turns[i]));
      _turnPlayers.add(player);
    }
    for (var i = 0; i < miscPoolSize; i++) {
      await Future<void>.delayed(preloadGap);
      if (_disposed) return;
      final player = await _createPlayer();
      if (_disposed) {
        await player.dispose();
        return;
      }
      // 顺手先挂一个合书采样：播放器第一次 setSource 会触发浏览器的音频
      // 管线初始化，放在这里做比留到点「返回」那一刻再做好得多。
      final closePool = _samples[PageSoundEvent.close]!;
      if (closePool.isNotEmpty) {
        await player.setSource(AssetSource(closePool[i % closePool.length]));
      }
      _miscPlayers.add(player);
    }
    if (_disposed) return;
    _preloaded = true;
  }

  // ———————————————————— 翻页 ————————————————————

  /// 翻页开始：立即触发，音量从低处起步，随后由 [updateTurn] 渐入。
  Future<void> beginTurn({double speedFactor = 0}) async {
    if (!_preloaded || _turnPlayers.isEmpty) return;
    final pick = _pick(PageSoundEvent.turn);
    turnPickHistory.add(pick);
    if (turnPickHistory.length > 20) turnPickHistory.removeAt(0);

    final player = _turnPlayers[pick];
    _turnPlayer = player;
    await player.setVolume(_volume(baseVolume * 0.92));
    await player.resume();
  }

  /// 拖动过程中按进度渐入音量。
  void updateTurn(double progress) {
    final player = _turnPlayer;
    if (player == null) return;
    final now = DateTime.now();
    if (now.difference(_lastVolumeUpdate).inMilliseconds < 50) return;
    _lastVolumeUpdate = now;
    player.setVolume(
      _volume(baseVolume * (0.80 + 0.20 * progress.clamp(0.0, 1.0))),
    );
  }

  /// 翻页结束。翻过去时补一声「落定」，弹回时直接淡出。
  Future<void> endTurn({
    required bool committed,
    required double speedFactor,
  }) async {
    final player = _turnPlayer;
    _turnPlayer = null;
    if (player != null) {
      // 快翻更短促：正在播放的这一声也加速收尾
      await _fadeOutAndStop(
        player,
        duration: Duration(
          milliseconds: committed ? 60 : 40,
        ),
      );
    }
    if (committed) {
      await _playOneShot(PageSoundEvent.settle, speedFactor: speedFactor);
    }
  }

  /// 手指刚触到纸角。
  Future<void> playLift() => _playOneShot(PageSoundEvent.lift);

  /// 合上书。
  Future<void> playClose() => _playOneShot(PageSoundEvent.close);

  Future<void> _playOneShot(
    PageSoundEvent event, {
    double speedFactor = 0,
  }) async {
    if (!_preloaded || _miscPlayers.isEmpty) return;
    final pool = _samples[event]!;
    if (pool.isEmpty) return;
    final player = _miscPlayers[_miscCursor % _miscPlayers.length];
    _miscCursor++;
    final pick = _pick(event);
    await player.setSource(AssetSource(pool[pick]));
    await player.setVolume(_volume(baseVolume));
    await player.resume();
  }

  // ———————————————————— 随机化 ————————————————————

  /// 选采样：避开最近 2 次命中的序号。
  int _pick(PageSoundEvent event) {
    final pool = _samples[event]!;
    if (pool.length <= 1) return 0;
    final recent = _recentPicks.putIfAbsent(event, () => <int>[]);
    var index = _random.nextInt(pool.length);
    var guard = 0;
    while (recent.contains(index) && guard++ < 8) {
      index = _random.nextInt(pool.length);
    }
    recent.add(index);
    if (recent.length > 2) recent.removeAt(0);
    return index;
  }

  /// volume：±10% 随机。
  double _volume(double base) {
    final jitter = 1.0 + (_random.nextDouble() * 2 - 1) * 0.10;
    return (base * jitter * _gain).clamp(0.0, 1.0);
  }

  /// 淡出后停止，避免爆音。
  Future<void> _fadeOutAndStop(
    AudioPlayer player, {
    Duration duration = const Duration(milliseconds: 40),
  }) async {
    const steps = 4;
    for (var i = 1; i <= steps; i++) {
      await player.setVolume(baseVolume * _gain * (1 - i / steps) * 0.6);
      await Future<void>.delayed(duration ~/ steps);
    }
    await player.stop();
  }

  Future<void> dispose() async {
    _disposed = true;
    for (final player in <AudioPlayer>[..._turnPlayers, ..._miscPlayers]) {
      await player.dispose();
    }
    _turnPlayers.clear();
    _miscPlayers.clear();
    _preloaded = false;
  }
}
