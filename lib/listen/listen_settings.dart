import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'script.dart';
import '../tts/speech_engine.dart' show VoiceSource;

/// 声线预设档位：一键同时填好「云端音色 + 音高 + 语速」，填完还能单独微调。
@immutable
class VoicePreset {
  const VoicePreset({
    required this.id,
    required this.name,
    required this.description,
    required this.pitch,
    required this.rate,
    this.cloudVoiceId = '',
  });

  final String id;
  final String name;
  final String description;
  final double pitch;
  final double rate;

  /// 推荐搭配的云端音色 id（`edge:<ShortName>`）；空串表示交给自动挑选。
  final String cloudVoiceId;
}

const List<VoicePreset> voicePresets = [
  VoicePreset(
      id: 'steady',
      name: '沉稳旁白',
      description: '平缓叙述 · 云扬',
      pitch: .94,
      rate: .92,
      cloudVoiceId: 'edge:zh-CN-YunyangNeural'),
  VoicePreset(
      id: 'deep_male',
      name: '低沉磁性',
      description: '大叔 / 厚重男声 · 云健',
      pitch: .8,
      rate: .96,
      cloudVoiceId: 'edge:zh-CN-YunjianNeural'),
  VoicePreset(
      id: 'warm_female',
      name: '温暖女声',
      description: '旁白 / 成年女性 · 晓晓',
      pitch: 1.0,
      rate: .98,
      cloudVoiceId: 'edge:zh-CN-XiaoxiaoNeural'),
  VoicePreset(
      id: 'gentle_female',
      name: '温柔女声',
      description: '温柔舒缓 · 晓伊',
      pitch: 1.04,
      rate: .94,
      cloudVoiceId: 'edge:zh-CN-XiaoyiNeural'),
  VoicePreset(
      id: 'bright_female',
      name: '清亮少女',
      description: '少女 / 活泼女声 · 晓伊',
      pitch: 1.16,
      rate: 1.03,
      cloudVoiceId: 'edge:zh-CN-XiaoyiNeural'),
  VoicePreset(
      id: 'youth',
      name: '少年音',
      description: '少年 / 少年感男声 · 云夏',
      pitch: 1.22,
      rate: 1.05,
      cloudVoiceId: 'edge:zh-CN-YunxiaNeural'),
  VoicePreset(
      id: 'sunshine_male',
      name: '阳光男声',
      description: '青年 / 热血 · 云希',
      pitch: 1.02,
      rate: 1.06,
      cloudVoiceId: 'edge:zh-CN-YunxiNeural'),
  VoicePreset(
      id: 'elder',
      name: '年长者',
      description: '苍老、缓慢 · 云健',
      pitch: .76,
      rate: .86,
      cloudVoiceId: 'edge:zh-CN-YunjianNeural'),
  VoicePreset(
      id: 'system_voice',
      name: '系统播报',
      description: '平直利落 · 云希',
      pitch: 1.0,
      rate: 1.12,
      cloudVoiceId: 'edge:zh-CN-YunxiNeural'),
  VoicePreset(
      id: 'neutral',
      name: '中性平和',
      description: '不偏男女 · 云希',
      pitch: 1.0,
      rate: 1.0,
      cloudVoiceId: 'edge:zh-CN-YunxiNeural'),
  VoicePreset(
      id: 'custom',
      name: '自定义',
      description: '手动调节音高语速',
      pitch: 1.0,
      rate: 1.0),
];

VoicePreset voicePresetById(String id) {
  for (final p in voicePresets) {
    if (p.id == id) return p;
  }
  return voicePresets.first;
}

/// 某个角色当前用哪套声线：预设 + 可选的云端/本机语音 + 音高 / 语速。
@immutable
class RoleVoice {
  const RoleVoice({
    required this.presetId,
    this.voiceId = '',
    this.cloudVoiceId = '',
    required this.pitch,
    required this.rate,
  });

  final String presetId;

  /// 本机系统语音 id（TtsVoice.id）；空串 = 自动挑选。
  final String voiceId;

  /// 云端音色 id（`edge:<ShortName>`）；空串 = 自动挑选。
  final String cloudVoiceId;
  final double pitch;
  final double rate;

  RoleVoice copyWith({
    String? presetId,
    String? voiceId,
    String? cloudVoiceId,
    double? pitch,
    double? rate,
  }) =>
      RoleVoice(
        presetId: presetId ?? this.presetId,
        voiceId: voiceId ?? this.voiceId,
        cloudVoiceId: cloudVoiceId ?? this.cloudVoiceId,
        pitch: (pitch ?? this.pitch).clamp(0.5, 2.0),
        rate: (rate ?? this.rate).clamp(0.5, 2.0),
      );

  Map<String, dynamic> toJson() => {
        'preset': presetId,
        'voice': voiceId,
        'cloud': cloudVoiceId,
        'pitch': pitch,
        'rate': rate,
      };

  static RoleVoice? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final preset = raw['preset'];
    if (preset is! String) return null;
    final pitch = raw['pitch'];
    final rate = raw['rate'];
    final voice = raw['voice'];
    final cloud = raw['cloud'];
    return RoleVoice(
      presetId: preset,
      voiceId: voice is String ? voice : '',
      cloudVoiceId: cloud is String ? cloud : '',
      pitch: pitch is num ? pitch.toDouble().clamp(0.5, 2.0) : 1.0,
      rate: rate is num ? rate.toDouble().clamp(0.5, 2.0) : 1.0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RoleVoice &&
      other.presetId == presetId &&
      other.voiceId == voiceId &&
      other.cloudVoiceId == cloudVoiceId &&
      other.pitch == pitch &&
      other.rate == rate;

  @override
  int get hashCode =>
      Object.hash(presetId, voiceId, cloudVoiceId, pitch, rate);
}

/// 预设档位转成角色声线：默认把预设推荐的云端音色也一并带上（可传参覆盖）。
RoleVoice voiceFromPreset(
  String presetId, {
  String voiceId = '',
  String cloudVoiceId = '',
  bool keepVoice = false,
}) {
  final p = voicePresetById(presetId);
  return RoleVoice(
    presetId: p.id,
    voiceId: voiceId,
    cloudVoiceId: keepVoice && cloudVoiceId.isNotEmpty
        ? cloudVoiceId
        : (cloudVoiceId.isNotEmpty ? cloudVoiceId : p.cloudVoiceId),
    pitch: p.pitch,
    rate: p.rate,
  );
}

/// 没设置过时的默认声线：旁白沉稳，其余按性别给推荐预设（性别未知给少年音）。
RoleVoice defaultRoleVoice(String roleId, RoleGender gender) {
  if (roleId == narratorId) return voiceFromPreset('steady');
  switch (gender) {
    case RoleGender.female:
      return voiceFromPreset('warm_female');
    case RoleGender.male:
      return voiceFromPreset('sunshine_male');
    case RoleGender.unknown:
      return voiceFromPreset('neutral');
  }
}

@immutable
class ListenSettings {
  const ListenSettings({
    this.voiceSource = VoiceSource.cloud,
    this.castEnabled = true,
    this.rate = 1.0,
    this.voices = const {},
    this.overrides = const {},
    this.roles = const [ListenRole(id: narratorId, name: '旁白', order: 0)],
    this.rules = const [],
  });

  /// 声线来源：默认云端神经音色（连不上自动退回本机）。
  final VoiceSource voiceSource;

  /// 特征匹配开关：关掉后所有句子都用旁白声线（逐句手动指定除外）。
  final bool castEnabled;

  /// 全局倍速（0.75–2.0），乘到每个角色的语速上。
  final double rate;

  /// roleId -> 声线。
  final Map<String, RoleVoice> voices;

  /// 句子 key（`章:偏移`）-> 人工指定的说话人 roleId（最高优先级）。
  final Map<String, String> overrides;

  /// 用户自建角色列表；第一项固定是旁白（id = [narratorId]）。
  final List<ListenRole> roles;

  /// 特征规则列表，顺序即优先级（同分时排前面先生效）。
  final List<FeatureRule> rules;

  ListenRole? roleById(String id) {
    for (final r in roles) {
      if (r.id == id) return r;
    }
    return null;
  }

  ListenSettings copyWith({
    VoiceSource? voiceSource,
    bool? castEnabled,
    double? rate,
    Map<String, RoleVoice>? voices,
    Map<String, String>? overrides,
    List<ListenRole>? roles,
    List<FeatureRule>? rules,
  }) =>
      ListenSettings(
        voiceSource: voiceSource ?? this.voiceSource,
        castEnabled: castEnabled ?? this.castEnabled,
        rate: rate ?? this.rate,
        voices: voices ?? this.voices,
        overrides: overrides ?? this.overrides,
        roles: roles ?? this.roles,
        rules: rules ?? this.rules,
      );

  Map<String, dynamic> toJson() => {
        'source': voiceSource == VoiceSource.cloud ? 'cloud' : 'system',
        'cast': castEnabled,
        'rate': rate,
        'voices': {
          for (final e in voices.entries) e.key: e.value.toJson(),
        },
        'overrides': overrides,
        'roles': [for (final r in roles) r.toJson()],
        'rules': [for (final r in rules) r.toJson()],
      };

  static ListenSettings fromJson(Object? raw) {
    if (raw is! Map) return const ListenSettings();
    final voices = <String, RoleVoice>{};
    final rawVoices = raw['voices'];
    if (rawVoices is Map) {
      for (final e in rawVoices.entries) {
        final rv = RoleVoice.fromJson(e.value);
        if (e.key is String && rv != null) voices[e.key as String] = rv;
      }
    }

    final parsedRoles = <ListenRole>[];
    final rawRoles = raw['roles'];
    if (rawRoles is List) {
      for (final item in rawRoles) {
        final r = ListenRole.fromJson(item);
        if (r != null && !parsedRoles.any((x) => x.id == r.id)) {
          parsedRoles.add(r);
        }
      }
    }
    // 旁白固定在第一位，名字取用户自定义或默认「旁白」。
    ListenRole narrator = ListenRole.narrator();
    for (final r in parsedRoles) {
      if (r.id == narratorId) {
        narrator = r.copyWith(order: 0);
        break;
      }
    }
    final orderedRoles = <ListenRole>[narrator];
    for (final r in parsedRoles) {
      if (r.id != narratorId) {
        orderedRoles.add(r.copyWith(order: orderedRoles.length));
      }
    }
    final validIds = orderedRoles.map((r) => r.id).toSet();

    final overrides = <String, String>{};
    final rawOverrides = raw['overrides'];
    if (rawOverrides is Map) {
      for (final e in rawOverrides.entries) {
        // 只保留仍然指向现存角色的逐句指定（清掉 1.0.13 旧自动角色残留）。
        if (e.key is String &&
            e.value is String &&
            validIds.contains(e.value)) {
          overrides[e.key as String] = e.value as String;
        }
      }
    }

    final rules = <FeatureRule>[];
    final rawRules = raw['rules'];
    if (rawRules is List) {
      for (final item in rawRules) {
        final r = FeatureRule.fromJson(item);
        if (r != null && validIds.contains(r.roleId)) rules.add(r);
      }
    }

    final rate = raw['rate'];
    return ListenSettings(
      voiceSource:
          raw['source'] == 'system' ? VoiceSource.system : VoiceSource.cloud,
      castEnabled: raw['cast'] is bool ? raw['cast'] as bool : true,
      rate: rate is num ? rate.toDouble().clamp(0.75, 2.0) : 1.0,
      voices: voices,
      overrides: overrides,
      roles: orderedRoles,
      rules: rules,
    );
  }
}

/// 按书持久化听书设置（角色、特征规则、声线、逐句改人）。
class ListenSettingsStore {
  const ListenSettingsStore();

  static const String prefix = 'listen.settings.v1.';

  static String keyFor(String bookId) => '$prefix$bookId';

  Future<ListenSettings> load(String bookId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(keyFor(bookId));
      if (raw == null || raw.isEmpty) return const ListenSettings();
      return ListenSettings.fromJson(jsonDecode(raw));
    } catch (_) {
      return const ListenSettings();
    }
  }

  Future<void> save(String bookId, ListenSettings settings) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(keyFor(bookId), jsonEncode(settings.toJson()));
    } catch (_) {
      // 存不上不影响这次听书。
    }
  }

  /// 列出本机存过听书配置的书 id（用于「从另一本书复制角色与特征」）。
  Future<List<String>> listSavedBookIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = <String>[];
      for (final k in prefs.getKeys()) {
        if (k.startsWith(prefix)) ids.add(k.substring(prefix.length));
      }
      ids.sort();
      return ids;
    } catch (_) {
      return const <String>[];
    }
  }
}
