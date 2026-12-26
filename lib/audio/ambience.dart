import 'dart:async';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';

import 'ambience_scene.dart';

/// 环境音分层。
enum AmbienceLayer {
  /// 房间底噪：很低、持续
  room,

  /// 远处鸟鸣：稀疏、随机间隔
  birds,

  /// 微风：可选
  wind,
}

/// 环境音混音器：
/// * [AmbienceScene.classic]（默认「纸间风声」）：3 层内置短循环实时混合
///   （房间底噪 + 鸟鸣 + 微风）；
/// * 其他内置场景：播放一条约 5 分钟的成品长音频并循环；
/// * 设置里换成自定义音频后：单个循环播放的本地音源，优先于内置场景。
///
/// 淡入淡出用定时器逐步改 volume，不用音频淡入淡出 API，
/// 这样在 Impeller/低延迟模式下行为一致、可中断。
class AmbienceMixer {
  AmbienceMixer({
    required this._random,
    this.defaultTotal = 0.15,
    this.fadeInDelay = const Duration(seconds: 2),
    this.fadeInDuration = const Duration(milliseconds: 2500),
    this.fadeOutDuration = const Duration(seconds: 1),
    AudioPlayer Function()? createPlayer,
  }) {
    // 默认就是 audioplayers 的真实播放器；测试里可注入假播放器来验证
    // 场景长音频 / classic 三层 / 自定义源之间的切换与淡入淡出。
    _createPlayer = createPlayer ?? () => AudioPlayer();
    _weights = <AmbienceLayer, double>{
      AmbienceLayer.room: 0.55,
      AmbienceLayer.birds: 0.30,
      AmbienceLayer.wind: 0.15,
    };
  }

  static const String _roomAsset = 'audio/ambience/room_loop.wav';
  static const String _windAsset = 'audio/ambience/wind_loop.wav';
  static const List<String> _birdAssets = <String>[
    'audio/ambience/bird_1.wav',
    'audio/ambience/bird_2.wav',
    'audio/ambience/bird_3.wav',
  ];

  /// 自定义音频与预混好的场景长音频都是“成品”，比 classic 三层短循环更
  /// 「实在」，用同一档更高的基准音量补偿；仍受「环境音音量」滑杆控制。
  static const double _customBoost = 4.0;

  final Random _random;
  final double defaultTotal;
  final Duration fadeInDelay;
  final Duration fadeInDuration;
  final Duration fadeOutDuration;

  late final AudioPlayer Function() _createPlayer;
  late final Map<AmbienceLayer, double> _weights;

  final Map<AmbienceLayer, AudioPlayer> _loops = <AmbienceLayer, AudioPlayer>{};
  AudioPlayer? _birdPlayer;
  AudioPlayer? _customPlayer;
  AudioPlayer? _scenePlayer;
  Source? _customSource;
  AmbienceScene _scene = AmbienceScene.classic;

  Timer? _fadeTimer;
  Timer? _birdTimer;
  double _master = 0; // 当前淡入系数 0..1
  double _total = 0.15;
  bool _running = false;

  double get total => _total;

  bool get isRunning => _running;

  /// 当前是否使用自定义环境音。
  bool get usesCustom => _customSource != null;

  /// 当前选中的内置场景（[AmbienceScene.classic] 为三层实时混音）。
  AmbienceScene get scene => _scene;

  /// 当前是否正在播放某个内置成品场景（而不是 classic 三层或自定义音频）。
  bool get usesBuiltInScene => _customSource == null && _scene.isLongAudio;

  /// 选择内置场景。新场景在下次 [restart] / [start] 时生效；正在播放时
  /// 由调用方（AudioService.refreshAmbience）负责重启。
  ///
  /// 自定义音源仍然优先：设置了 [_customSource] 时仍播自定义音频，
  /// 直到清除自定义源并重启。
  void setScene(AmbienceScene scene) {
    _scene = scene;
  }

  /// 设置总音量（0..1）。各层按权重分配。
  void setTotal(double value) {
    _total = value.clamp(0.0, 1.0);
    _applyVolumes();
  }

  /// 设置单层权重（相对比例）。
  void setLayerWeight(AmbienceLayer layer, double weight) {
    _weights[layer] = weight.clamp(0.0, 1.0);
    _applyVolumes();
  }

  double layerVolume(AmbienceLayer layer) =>
      (_total * (_weights[layer] ?? 0) * _master).clamp(0.0, 1.0);

  /// 设置（或清除）自定义环境音源；正在播放时用 [restart] 让新音源生效。
  void setCustomSource(Source? source) {
    _customSource = source;
  }

  /// 进入阅读器：延迟 2 秒后淡入。
  Future<void> start() async {
    if (_running) return;
    _running = true;
    await _beginPlayback();
    _applyVolumes();

    _fadeTimer?.cancel();
    _fadeTimer = Timer(fadeInDelay, () {
      if (!_running) return;
      _ramp(to: 1.0, duration: fadeInDuration);
    });
  }

  /// 更换音源后立即用新音源重新淡入（不打断阅读）。
  Future<void> restart() async {
    if (!_running) {
      await start();
      return;
    }
    _fadeTimer?.cancel();
    _birdTimer?.cancel();
    _master = 0;
    await _haltPlayback();
    if (!_running) return;
    await _beginPlayback();
    _applyVolumes();
    _fadeTimer = Timer(const Duration(milliseconds: 200), () {
      if (!_running) return;
      _ramp(to: 1.0, duration: fadeInDuration);
    });
  }

  Future<void> _beginPlayback() async {
    final custom = _customSource;
    if (custom != null) {
      final player = _customPlayer ??= _createPlayer();
      await player.setReleaseMode(ReleaseMode.loop);
      await player.setSource(custom);
      await player.setVolume(0);
      await player.resume();
      return;
    }
    final sceneAsset = _scene.asset;
    if (sceneAsset != null) {
      // 成品场景：一条 5 分钟长音频整段循环。
      final player = _scenePlayer ??= _createPlayer();
      await player.setReleaseMode(ReleaseMode.loop);
      await player.setSource(AssetSource(sceneAsset));
      await player.setVolume(0);
      await player.resume();
      return;
    }
    await _ensurePlayers();
    // 先以 0 音量起播，再淡入，避免爆音
    for (final entry in _loops.entries) {
      await entry.value.setReleaseMode(ReleaseMode.loop);
      await entry.value.setSource(AssetSource(
        entry.key == AmbienceLayer.room ? _roomAsset : _windAsset,
      ));
      await entry.value.setVolume(0);
      await entry.value.resume();
    }
    _scheduleBirds();
  }

  Future<void> _haltPlayback() async {
    for (final player in _loops.values) {
      await player.stop();
    }
    await _birdPlayer?.stop();
    await _customPlayer?.stop();
    await _scenePlayer?.stop();
  }

  /// 退出阅读器：1 秒淡出后停止。
  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    _birdTimer?.cancel();
    _fadeTimer?.cancel();
    _ramp(
      to: 0.0,
      duration: fadeOutDuration,
      onDone: _haltPlayback,
    );
  }

  /// App 切后台：立刻静默（不销毁播放器）。
  Future<void> suspend() async {
    for (final player in _loops.values) {
      await player.pause();
    }
    await _birdPlayer?.pause();
    await _customPlayer?.pause();
    await _scenePlayer?.pause();
  }

  Future<void> resume() async {
    if (!_running) return;
    // 只恢复当前音源，别把切换到别的音源后已 stop 的旧播放器又拉起来。
    if (_customSource != null) {
      await _customPlayer?.resume();
      return;
    }
    if (_scene.isLongAudio) {
      await _scenePlayer?.resume();
      return;
    }
    for (final player in _loops.values) {
      await player.resume();
    }
  }

  void _ramp({
    required double to,
    required Duration duration,
    Future<void> Function()? onDone,
  }) {
    const stepMs = 50;
    final steps = (duration.inMilliseconds / stepMs).round().clamp(1, 200);
    final from = _master;
    var i = 0;
    _fadeTimer?.cancel();
    _fadeTimer = Timer.periodic(const Duration(milliseconds: stepMs), (timer) {
      i++;
      final t = (i / steps).clamp(0.0, 1.0);
      _master = from + (to - from) * t;
      _applyVolumes();
      if (i >= steps) {
        timer.cancel();
        onDone?.call();
      }
    });
  }

  void _applyVolumes() {
    for (final entry in _loops.entries) {
      entry.value.setVolume(layerVolume(entry.key));
    }
    final mixGain =
        (_total * _customBoost).clamp(0.0, 1.0) * _master.clamp(0.0, 1.0);
    _customPlayer?.setVolume(mixGain.clamp(0.0, 1.0));
    _scenePlayer?.setVolume(mixGain.clamp(0.0, 1.0));
  }

  /// 鸟鸣：稀疏、随机间隔、随机音高与音量。
  void _scheduleBirds() {
    _birdTimer?.cancel();
    if (!_running || _customSource != null || _scene.isLongAudio) return;
    final next = 9 + _random.nextInt(18); // 9–26 秒
    _birdTimer = Timer(Duration(seconds: next), () async {
      if (!_running) return;
      final player = _birdPlayer;
      if (player != null) {
        final asset = _birdAssets[_random.nextInt(_birdAssets.length)];
        await player.setSource(AssetSource(asset));
        await player.setPlaybackRate(0.95 + _random.nextDouble() * 0.12);
        await player.setVolume(
          layerVolume(AmbienceLayer.birds) * (0.7 + _random.nextDouble() * 0.3),
        );
        await player.resume();
      }
      _scheduleBirds();
    });
  }

  Future<void> _ensurePlayers() async {
    if (_loops.isNotEmpty) return;
    for (final layer in <AmbienceLayer>[
      AmbienceLayer.room,
      AmbienceLayer.wind,
    ]) {
      final player = _createPlayer();
      await player.setReleaseMode(ReleaseMode.loop);
      _loops[layer] = player;
    }
    final bird = _createPlayer();
    await bird.setReleaseMode(ReleaseMode.stop);
    _birdPlayer = bird;
  }

  Future<void> dispose() async {
    _fadeTimer?.cancel();
    _birdTimer?.cancel();
    for (final player in _loops.values) {
      await player.dispose();
    }
    await _birdPlayer?.dispose();
    await _customPlayer?.dispose();
    await _scenePlayer?.dispose();
    _loops.clear();
    _birdPlayer = null;
    _customPlayer = null;
    _scenePlayer = null;
  }
}
