import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 着色器降级档位。full → reduced → off。
enum ShaderTier {
  /// 全效果：纸纹采样 + 双层树影 + 书脊凹陷
  full,

  /// 降级：单层树影、无纸纹采样（省掉两次纹理/噪声叠加）
  reduced,

  /// 关闭：不绘制 overlay
  off,
}

/// 每个真实感模块的独立开关。
///
/// 关闭某模块时必须退回朴素实现（而不是隐藏 UI），这样才能单独验收该模块的贡献。
@immutable
class DebugFlags {
  const DebugFlags({
    // —— 阶段 3：翻页 ——
    this.pageTurn = true,
    this.pageTurnShadow = true,
    this.pageThickness = true,
    this.backlight = true,
    // —— 细节打磨（逐项可验收）——
    this.inkNoise = true,
    this.cornerCurl = true,
    this.turnRandomness = true,
    this.irregularSelection = true,
    this.chapterTitleSpacing = true,
    this.bookCloseAnimation = true,
    // —— 声音 ——
    this.sound = true,
    this.haptic = true,
    this.ambience = true,
    // —— 光影 ——
    this.lighting = true,
    this.lightingTier = ShaderTier.full,
    // —— 调试 ——
    this.showPhysicsOverlay = false,
    this.freezeSeed = false,
    this.timeAcceleration = 1.0,
    this.autoDegrade = true,
  });

  final bool pageTurn;
  final bool pageTurnShadow;
  final bool pageThickness;
  final bool backlight;

  final bool inkNoise;
  final bool cornerCurl;
  final bool turnRandomness;
  final bool irregularSelection;
  final bool chapterTitleSpacing;
  final bool bookCloseAnimation;

  final bool sound;
  final bool haptic;
  final bool ambience;

  final bool lighting;
  final ShaderTier lightingTier;

  final bool showPhysicsOverlay;

  /// 固定随机种子：同一页同一次翻页的扰动完全可复现（验收用）。
  final bool freezeSeed;

  /// 时间加速倍率。1.0 = 真实时间；1440.0 = 1 分钟 ≈ 1 天（演示光影用）。
  final double timeAcceleration;

  /// 连续掉帧时自动把 lightingTier 降一档。
  final bool autoDegrade;

  DebugFlags copyWith({
    bool? pageTurn,
    bool? pageTurnShadow,
    bool? pageThickness,
    bool? backlight,
    bool? inkNoise,
    bool? cornerCurl,
    bool? turnRandomness,
    bool? irregularSelection,
    bool? chapterTitleSpacing,
    bool? bookCloseAnimation,
    bool? sound,
    bool? haptic,
    bool? ambience,
    bool? lighting,
    ShaderTier? lightingTier,
    bool? showPhysicsOverlay,
    bool? freezeSeed,
    double? timeAcceleration,
    bool? autoDegrade,
  }) =>
      DebugFlags(
        pageTurn: pageTurn ?? this.pageTurn,
        pageTurnShadow: pageTurnShadow ?? this.pageTurnShadow,
        pageThickness: pageThickness ?? this.pageThickness,
        backlight: backlight ?? this.backlight,
        inkNoise: inkNoise ?? this.inkNoise,
        cornerCurl: cornerCurl ?? this.cornerCurl,
        turnRandomness: turnRandomness ?? this.turnRandomness,
        irregularSelection: irregularSelection ?? this.irregularSelection,
        chapterTitleSpacing: chapterTitleSpacing ?? this.chapterTitleSpacing,
        bookCloseAnimation: bookCloseAnimation ?? this.bookCloseAnimation,
        sound: sound ?? this.sound,
        haptic: haptic ?? this.haptic,
        ambience: ambience ?? this.ambience,
        lighting: lighting ?? this.lighting,
        lightingTier: lightingTier ?? this.lightingTier,
        showPhysicsOverlay: showPhysicsOverlay ?? this.showPhysicsOverlay,
        freezeSeed: freezeSeed ?? this.freezeSeed,
        timeAcceleration: timeAcceleration ?? this.timeAcceleration,
        autoDegrade: autoDegrade ?? this.autoDegrade,
      );
}

class DebugFlagsNotifier extends Notifier<DebugFlags> {
  @override
  DebugFlags build() => const DebugFlags();

  void toggle(String key) {
    final s = state;
    switch (key) {
      case 'pageTurn':
        state = s.copyWith(pageTurn: !s.pageTurn);
      case 'pageTurnShadow':
        state = s.copyWith(pageTurnShadow: !s.pageTurnShadow);
      case 'pageThickness':
        state = s.copyWith(pageThickness: !s.pageThickness);
      case 'backlight':
        state = s.copyWith(backlight: !s.backlight);
      case 'inkNoise':
        state = s.copyWith(inkNoise: !s.inkNoise);
      case 'cornerCurl':
        state = s.copyWith(cornerCurl: !s.cornerCurl);
      case 'turnRandomness':
        state = s.copyWith(turnRandomness: !s.turnRandomness);
      case 'irregularSelection':
        state = s.copyWith(irregularSelection: !s.irregularSelection);
      case 'chapterTitleSpacing':
        state = s.copyWith(chapterTitleSpacing: !s.chapterTitleSpacing);
      case 'bookCloseAnimation':
        state = s.copyWith(bookCloseAnimation: !s.bookCloseAnimation);
      case 'sound':
        state = s.copyWith(sound: !s.sound);
      case 'haptic':
        state = s.copyWith(haptic: !s.haptic);
      case 'ambience':
        state = s.copyWith(ambience: !s.ambience);
      case 'lighting':
        state = s.copyWith(lighting: !s.lighting);
      case 'showPhysicsOverlay':
        state = s.copyWith(showPhysicsOverlay: !s.showPhysicsOverlay);
      case 'freezeSeed':
        state = s.copyWith(freezeSeed: !s.freezeSeed);
      case 'autoDegrade':
        state = s.copyWith(autoDegrade: !s.autoDegrade);
      default:
        throw ArgumentError('未知的 debug flag: $key');
    }
  }

  void setLightingTier(ShaderTier tier) =>
      state = state.copyWith(lightingTier: tier);

  void setTimeAcceleration(double value) =>
      state = state.copyWith(timeAcceleration: value);

  bool get autoDegradeEnabled => state.autoDegrade;

  /// 自动降级：只降不升，避免来回抖动。
  void degradeLighting() {
    final tier = state.lightingTier;
    if (tier == ShaderTier.off) return;
    state = state.copyWith(
      lightingTier:
          tier == ShaderTier.full ? ShaderTier.reduced : ShaderTier.off,
    );
  }
}

final debugFlagsProvider =
    NotifierProvider<DebugFlagsNotifier, DebugFlags>(DebugFlagsNotifier.new);
