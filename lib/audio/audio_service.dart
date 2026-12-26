import 'package:flutter/foundation.dart';
import 'dart:math';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../debug/debug_flags.dart';
import 'ambience.dart';
import 'ambience_scene.dart';
import 'ambience_source.dart';
import 'ambience_store.dart';
import 'shelf_sound_bank.dart';
import 'sound_bank.dart';

/// 声音服务：把「翻页/取书/归架/进入/退出/生命周期」翻译成音频动作。
///
/// 所有方法都接收 [DebugFlags]，开关判断集中在这里，
/// 渲染层和物理层不需要知道声音的存在。
class AudioService {
  AudioService({
    Random? random,
    ShelfSoundBank? shelfBank,
    AmbienceMixer? ambience,
    double ambienceVolume = 0.8,
  })  : _bank = PageSoundBank(random: random ?? Random()),
        _shelf = shelfBank ?? ShelfSoundBank(random: random ?? Random()),
        _ambience = ambience ?? AmbienceMixer(random: random ?? Random()) {
    // 构造里直接设字段并应用，不走可被测试子类覆盖的 setAmbienceVolume。
    _ambienceGain = ambienceVolume.clamp(0.0, 1.0);
    _applyAmbienceVolume();
  }

  final PageSoundBank _bank;
  final ShelfSoundBank _shelf;
  final AmbienceMixer _ambience;

  bool _initialized = false;
  int _turnGeneration = 0;
  Future<void>? _initializing;

  /// 环境音独立音量（0..1）；不随 [setVolume] 变化。
  double _ambienceGain = 0.8;

  /// 当前选中的内置场景（默认 classic「纸间风声」）。
  AmbienceScene _ambienceScene = AmbienceScene.classic;

  PageSoundBank get bank => _bank;

  ShelfSoundBank get shelf => _shelf;

  AmbienceMixer get ambience => _ambience;

  double get ambienceGain => _ambienceGain;

  AmbienceScene get ambienceScene => _ambienceScene;

  /// 选择内置场景。自定义音频仍然优先；要让内置场景立即生效，调用
  /// [refreshAmbience]（设置页选场景时就是这样做的）。
  ///
  /// 用独立 setter 而不是给 [enterReader]/[refreshAmbience] 加参数，是为了
  /// 不破坏测试/调用方已有的 `enterReader(DebugFlags)` 覆写签名。
  void setAmbienceScene(AmbienceScene scene) {
    _ambienceScene = scene;
    _ambience.setScene(scene);
  }

  /// 翻页 / 取书 / 归架 / 合书等音效的音量；不再影响环境音。
  void setVolume(double value) {
    _bank.setGain(value);
    // 取书 / 归架音效与控制音量同步，调小音量时书架音效也跟着小。
    _shelf.setGain(value);
  }

  /// 环境音（纸间风声 / 自定义音频）的独立音量；不影响翻页 / 取书 / 合书。
  void setAmbienceVolume(double value) {
    _ambienceGain = value.clamp(0.0, 1.0);
    _applyAmbienceVolume();
  }

  /// 把当前环境音音量应用到 [AmbienceMixer.total]。
  ///
  /// [enterReader] / [refreshAmbience] 开始或重启环境音前都会再调一次，
  /// 保证无论 mixer 之前是什么状态，淡入用的都是设置里的独立音量。
  void _applyAmbienceVolume() {
    _ambience.setTotal(_ambience.defaultTotal * _ambienceGain);
  }

  /// 预载翻页采样（阅读页静止后调用）。取书 / 归架另走 [preloadShelf]，
  /// 两者分开，避免把翻页池的 9 个播放器压到书架首屏。
  Future<void> init() {
    if (_initialized) return Future<void>.value();
    return _initializing ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      await _bank.preload();
      _initialized = true;
    } finally {
      _initializing = null;
    }
  }

  /// 书架空闲时预热「取书 / 归架」音效。
  ///
  /// 只创建小型书架池（2 取书 + 2 归架），不会把翻页池的 9 个播放器
  /// 搬到书架首屏；第一次点书要响靠的就是这份预热。
  Future<void> preloadShelf() => _shelf.preload();

  // ———————————————————— 取书 / 归架 ————————————————————

  /// 书从书架抽出。调用方把 `debugFlags.sound && prefs.shelfSound`
  /// 合并进 [flags.sound] 即可；音量由 [setVolume] 同步到书架音效池。
  Future<void> onBookPull(DebugFlags flags) =>
      _playShelf(flags, ShelfSoundEvent.pull);

  /// 封面翻开（开书动画到封面展开的瞬间）：一声专属的轻 "fwump"，
  /// 与翻页 / 抬起纸页的声音完全分开。
  Future<void> onBookOpen(DebugFlags flags) =>
      _playShelf(flags, ShelfSoundEvent.open);

  /// 合书落回书脊、书被放回书架的同一刻放一声归架轻响。
  Future<void> onBookShelve(DebugFlags flags) =>
      _playShelf(flags, ShelfSoundEvent.shelve);

  Future<void> _playShelf(DebugFlags flags, ShelfSoundEvent event) async {
    if (!flags.sound) return;
    try {
      // 通常书架空闲时已经预热好；如果用户点得比预热还快，就等同一份
      // preload 完成后再播，保证第一次点书也能响。
      await _shelf.preload();
      await _shelf.play(event);
    } catch (e) {
      debugPrint('书架音效播放失败 $e');
    }
  }

  // ———————————————————— 翻页 ————————————————————

  Future<void> onTurnStart(DebugFlags flags, int direction) async {
    if (flags.haptic) {
      // 轻触反馈：与翻页声叠加，闭着眼也能感到「翻了一页」
      HapticFeedback.selectionClick();
    }
    if (!flags.sound) return;
    final generation = ++_turnGeneration;
    try {
      await init();
      if (generation == _turnGeneration) {
        await _bank.beginTurn(speedFactor: 0.3);
      }
    } catch (e) {
      debugPrint("翻页声音播放失败 $e");
    }
  }

  void onTurnProgress(DebugFlags flags, double progress) {
    if (!flags.sound) return;
    _bank.updateTurn(progress);
  }

  Future<void> onTurnEnd(
    DebugFlags flags, {
    required bool committed,
    required double speedFactor,
  }) async {
    if (!flags.sound) return;
    ++_turnGeneration;
    try {
      await _bank.endTurn(committed: committed, speedFactor: speedFactor);
    } catch (e) {
      debugPrint("翻页声音收尾失败 $e");
    }
  }

  // ———————————————————— 进出阅读器 ————————————————————

  /// 进入阅读器：环境音延迟 2 秒淡入。若用户在设置里换了本地音频，
  /// 则改播自定义音源（不再播内置分层混音）。
  Future<void> enterReader(DebugFlags flags) async {
    if (!flags.ambience) return;
    _applyAmbienceVolume();
    _ambience.setScene(_ambienceScene);
    await _applyCustomAmbience();
    await _ambience.start();
  }

  /// 设置里更换/恢复环境音后调用：立即换音源并重新淡入。
  Future<void> refreshAmbience(DebugFlags flags) async {
    if (!flags.ambience) return;
    _applyAmbienceVolume();
    _ambience.setScene(_ambienceScene);
    await _applyCustomAmbience(force: true);
    await _ambience.restart();
  }

  String? _customKey;

  Future<void> _applyCustomAmbience({bool force = false}) async {
    try {
      final custom = await readCustomAmbience();
      if (custom == null) {
        _customKey = null;
        _ambience.setCustomSource(null);
        return;
      }
      final key =
          '${custom.name}|${custom.path ?? ''}|${custom.bytes?.length ?? 0}';
      if (!force && key == _customKey) return;
      _customKey = key;
      _ambience.setCustomSource(ambienceSourceFor(custom));
    } catch (e) {
      debugPrint('读取自定义环境音失败 $e');
      _customKey = null;
      _ambience.setCustomSource(null);
    }
  }

  /// 退出阅读器：环境音 1 秒淡出 + 合书声。
  Future<void> exitReader(DebugFlags flags) async {
    await _ambience.stop();
    if (flags.sound) {
      await _bank.playClose();
    }
  }

  /// 只停环境音（不播合书声）。阅读页 dispose 时兜底：无论从顶部返回、
  /// 系统返回还是路由被直接弹出，环境音都必须停。
  Future<void> stopAmbience() => _ambience.stop();

  // ———————————————————— 生命周期 ————————————————————

  /// 后台/前台切换：后台立即静默（不销毁播放器），前台恢复。
  Future<void> onLifecycle(
    AppLifecycleState state,
    DebugFlags flags,
  ) async {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        await _ambience.suspend();
      case AppLifecycleState.resumed:
        if (flags.ambience) await _ambience.resume();
      case AppLifecycleState.inactive:
        break; // 来电/通知栏：保持播放，避免频繁启停
    }
  }

  Future<void> dispose() async {
    await _ambience.dispose();
    await _bank.dispose();
    await _shelf.dispose();
    _initialized = false;
  }
}

final audioServiceProvider = Provider<AudioService>((ref) {
  final service = AudioService();
  ref.onDispose(service.dispose);
  return service;
});
