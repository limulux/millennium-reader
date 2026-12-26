/// 内置环境音场景。
///
/// 每个场景是一段约 5 分钟、首尾可循环的成品音频（见 `assets/audio/ambience/`
/// 与 `tools/generate_ambience_scenes.py`）。[classic] 不落盘：沿用原来
/// AmbienceMixer 的三层短循环（房间底噪 + 鸟鸣 + 微风）实时混音，保证老用户
/// 与旧设备的行为不变。
///
/// 顺序即设置页里的展示顺序；`name` 就是持久化用的 id（旧用户没有该 key 时
/// 回落到 [classic]）。新增场景请追加在末尾，不要改动已有 id。
enum AmbienceScene {
  classic(
    label: '纸间风声',
    description: '微风翻过纸页，远处几声鸟鸣',
    asset: null,
  ),
  rain(
    label: '雨夜书房',
    description: '雨打窗棂，远雷隐约，檐角滴答',
    asset: 'audio/ambience/scene_rain.mp3',
  ),
  hearth(
    label: '炉火夜读',
    description: '炉膛低鸣，柴火噼啪，偶有爆响',
    asset: 'audio/ambience/scene_hearth.mp3',
  ),
  morning(
    label: '晨光窗边',
    description: '鸟鸣远近起伏，微风捎来一声风铃',
    asset: 'audio/ambience/scene_morning.mp3',
  ),
  library(
    label: '旧图书馆',
    description: '钟摆轻走，纸页偶翻，远处木响',
    asset: 'audio/ambience/scene_library.mp3',
  );

  const AmbienceScene({
    required this.label,
    required this.description,
    required this.asset,
  });

  /// 持久化 id；用枚举名而不是 index，方便以后增删而不串位。
  String get id => name;

  /// 设置页展示名（中文、有画面感）。
  final String label;

  /// 一句话描述（设置页副标题）。
  final String description;

  /// 成品音频的 Flutter asset key；[classic] 为 null（走三层实时混音）。
  final String? asset;

  /// 是否是需要单条长音频播放的内置成品场景。
  bool get isLongAudio => asset != null;

  /// 是否为保留的默认“纸间风声”。
  bool get isClassic => this == AmbienceScene.classic;

  /// 从持久化 id 还原；未知/缺失（旧用户）一律回落到 [classic]。
  static AmbienceScene fromId(String? id) {
    for (final scene in AmbienceScene.values) {
      if (scene.name == id) return scene;
    }
    return AmbienceScene.classic;
  }
}
