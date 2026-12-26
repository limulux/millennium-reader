import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../audio/ambience_scene.dart';
import '../../theme/book_theme.dart';
import '../../theme/paper_texture.dart';

enum PaperTone { warm, ivory, night }

@immutable
class ReaderPreferences {
  const ReaderPreferences({
    this.fontSize = 17,
    this.lineHeight = 1.72,
    this.tone = PaperTone.warm,
    this.texture = PaperTexture.fine,
    this.sound = true,
    this.shelfSound = true,
    this.volume = 0.9,
    this.ambienceVolume = 0.8,
    this.haptic = true,
    this.ambience = false,
    this.ambienceScene = AmbienceScene.classic,
    this.volumeKeys = true,
    this.lighting = true,
    this.motion = true,
  });

  final double fontSize;
  final double lineHeight;
  final PaperTone tone;
  final PaperTexture texture;
  final bool sound;
  final bool shelfSound;

  /// 翻页 / 取书 / 归架 / 合书等音效的音量。
  final double volume;

  /// 环境音（纸间风声 / 自定义音频）的独立音量，与 [volume] 互不影响。
  final double ambienceVolume;
  final bool haptic;
  final bool ambience;

  /// 内置环境音场景（默认 classic「纸间风声」）。自定义音频存在时仍优先，
  /// 但这里保留用户上次选的场景，清掉自定义源后回到它。
  final AmbienceScene ambienceScene;

  /// 音量键翻页：音量下 = 下一页，音量上 = 上一页。默认开启。
  /// 关闭后音量键完全交还系统（只调系统音量，不翻页）。
  final bool volumeKeys;
  final bool lighting;
  final bool motion;

  ReaderPreferences copyWith({
    double? fontSize,
    double? lineHeight,
    PaperTone? tone,
    PaperTexture? texture,
    bool? sound,
    bool? shelfSound,
    double? volume,
    double? ambienceVolume,
    bool? haptic,
    bool? ambience,
    AmbienceScene? ambienceScene,
    bool? volumeKeys,
    bool? lighting,
    bool? motion,
  }) =>
      ReaderPreferences(
        fontSize: fontSize ?? this.fontSize,
        lineHeight: lineHeight ?? this.lineHeight,
        tone: tone ?? this.tone,
        texture: texture ?? this.texture,
        sound: sound ?? this.sound,
        shelfSound: shelfSound ?? this.shelfSound,
        volume: volume ?? this.volume,
        ambienceVolume: ambienceVolume ?? this.ambienceVolume,
        haptic: haptic ?? this.haptic,
        ambience: ambience ?? this.ambience,
        ambienceScene: ambienceScene ?? this.ambienceScene,
        volumeKeys: volumeKeys ?? this.volumeKeys,
        lighting: lighting ?? this.lighting,
        motion: motion ?? this.motion,
      );

  BookTheme apply(BookTheme base) {
    final sized = base.copyWith(
      bodySize: fontSize,
      lineHeight: lineHeight,
      paragraphIndent: fontSize * 2,
      chapterTitleSize: fontSize * 1.42,
    );
    switch (tone) {
      case PaperTone.warm:
        return sized;
      case PaperTone.ivory:
        return sized.copyWith(
            paper: const Color(0xFFFAF9F4),
            paperBack: const Color(0xFFF0EEE5),
            paperEdgeTint: const Color(0xFFE5E2D8),
            sheet: const Color(0xFFFFFDF8));
      case PaperTone.night:
        return sized.copyWith(
            paper: const Color(0xFF171614),
            paperBack: const Color(0xFF1F1D1A),
            paperEdgeTint: const Color(0xFF26231F),
            ink: const Color(0xFFCFC5B4),
            inkFaint: const Color(0xFF9A9182),
            accent: const Color(0xFFE08A6C),
            onAccent: const Color(0xFF1A1512),
            sheet: const Color(0xFF1E1C19),
            line: const Color(0x26CFC5B4));
    }
  }
}

class ReaderPreferencesController extends StateNotifier<ReaderPreferences> {
  ReaderPreferencesController() : super(const ReaderPreferences()) {
    _load();
  }

  bool _changed = false;
  Future<void> _writes = Future<void>.value();
  static const _key = 'reader.preferences.v1.';

  Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (_changed || !mounted) return;
      final tone =
          (p.getInt('${_key}tone') ?? 0).clamp(0, PaperTone.values.length - 1);
      final texture = (p.getInt('${_key}texture') ?? PaperTexture.fine.index)
          .clamp(0, PaperTexture.values.length - 1);
      state = ReaderPreferences(
        fontSize: (p.getDouble('${_key}size') ?? 17).clamp(14.0, 26.0),
        lineHeight: (p.getDouble('${_key}height') ?? 1.72).clamp(1.3, 2.2),
        tone: PaperTone.values[tone],
        texture: PaperTexture.values[texture],
        volume: (p.getDouble('${_key}volume') ?? 0.9).clamp(0.0, 1.0),
        ambienceVolume:
            (p.getDouble('${_key}ambienceVolume') ?? 0.8).clamp(0.0, 1.0),
        sound: p.getBool('${_key}sound') ?? true,
        shelfSound: p.getBool('${_key}shelfSound') ?? true,
        haptic: p.getBool('${_key}haptic') ?? true,
        ambience: p.getBool('${_key}ambience') ?? false,
        // 旧用户没有该 key → fromId(null) → classic，行为与升级前一致。
        ambienceScene:
            AmbienceScene.fromId(p.getString('${_key}ambienceScene')),
        volumeKeys: p.getBool('${_key}volumeKeys') ?? true,
        lighting: p.getBool('${_key}lighting') ?? true,
        motion: p.getBool('${_key}motion') ?? true,
      );
    } catch (e) {
      debugPrint('读取阅读设置失败 $e');
    }
  }

  void update(ReaderPreferences value) {
    _changed = true;
    state = value;
    _writes = _writes.then((_) async {
      final p = await SharedPreferences.getInstance();
      await p.setDouble('${_key}size', value.fontSize);
      await p.setDouble('${_key}height', value.lineHeight);
      await p.setInt('${_key}tone', value.tone.index);
      await p.setInt('${_key}texture', value.texture.index);
      await p.setBool('${_key}sound', value.sound);
      await p.setBool('${_key}shelfSound', value.shelfSound);
      await p.setDouble('${_key}volume', value.volume);
      await p.setDouble('${_key}ambienceVolume', value.ambienceVolume);
      await p.setBool('${_key}haptic', value.haptic);
      await p.setBool('${_key}ambience', value.ambience);
      await p.setString('${_key}ambienceScene', value.ambienceScene.id);
      await p.setBool('${_key}volumeKeys', value.volumeKeys);
      await p.setBool('${_key}lighting', value.lighting);
      await p.setBool('${_key}motion', value.motion);
    }).catchError((Object e) => debugPrint('保存阅读设置失败 $e'));
  }
}

final readerPreferencesProvider =
    StateNotifierProvider<ReaderPreferencesController, ReaderPreferences>(
  (ref) => ReaderPreferencesController(),
);
