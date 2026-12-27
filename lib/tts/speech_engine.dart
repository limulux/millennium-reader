import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'speech_engine_factory.dart';

/// 声线来源：云端神经音色（Edge TTS）或本机系统 TTS。
enum VoiceSource { cloud, system }

/// 一个可用的语音（系统语音默认只列中文；云端语音带 `edge:` 前缀）。
@immutable
class TtsVoice {
  const TtsVoice({
    required this.id,
    required this.name,
    required this.locale,
    this.networkRequired = false,
    this.engineId = '',
    this.source = VoiceSource.system,
    this.genderFemale,
  });

  /// 引擎内稳定标识：Android 用 Voice.name，Web 用 voiceURI，云端为 `edge:<ShortName>`。
  final String id;
  final String name;
  final String locale;
  final bool networkRequired;
  final String engineId;
  final VoiceSource source;

  /// 明确的性别标注（云端音色已知时直接给出，避免靠名字猜）。
  final bool? genderFemale;

  bool get isCloud => source == VoiceSource.cloud;

  bool get isChinese {
    final l = locale.toLowerCase();
    return l.startsWith('zh') || l.startsWith('yue') || l.startsWith('cmn');
  }

  /// 系统语音名里的性别线索（用于自动给男女角色分配不同声线）；
  /// 名字看不出来时返回 null，交给音高 / 语速区分。
  bool? get femaleHint {
    final explicit = genderFemale;
    if (explicit != null) return explicit;
    final n = name.toLowerCase();
    const female = <String>[
      'female', 'woman', 'xiaoxiao', 'xiaoyi', 'xiaohan', 'xiaomeng',
      'xiaomo', 'xiaorui', 'xiaoshuang', 'xiaoxuan', 'xiaoyan', 'xiaoyou',
      'xiaozhen', 'huihui', 'yaoyao', 'tingting', 'meijia', 'sinji',
      'hanhan', '女',
    ];
    const male = <String>[
      'male', 'man', 'yunxi', 'yunyang', 'yunjian', 'yunxia', 'yunye',
      'yunze', 'yunkai', 'kangkang', 'yunfeng', '男',
    ];
    for (final k in female) {
      if (n.contains(k)) return true;
    }
    for (final k in male) {
      if (n.contains(k)) return false;
    }
    return null;
  }

  @override
  String toString() => 'TtsVoice($id, $locale)';
}

/// 系统里安装的语音引擎（如「讯飞语音」「Google 语音识别和合成」）。
@immutable
class TtsEngineInfo {
  const TtsEngineInfo({required this.id, required this.label});
  final String id;
  final String label;
}

enum TtsAvailability {
  /// 可以朗读。
  ready,

  /// 平台没有系统 TTS（桌面 / 未知平台）。
  unsupported,

  /// 引擎初始化失败或引擎崩溃。
  unavailable,

  /// 引擎可用但没有中文语音（需到系统设置里下载语音包）。
  missingChineseVoice,
}

/// 一次引擎探测的结果：当前引擎、可选引擎列表与中文语音列表。
@immutable
class TtsSnapshot {
  const TtsSnapshot({
    required this.availability,
    this.engineId = '',
    this.engines = const <TtsEngineInfo>[],
    this.voices = const <TtsVoice>[],
    this.message,
  });

  const TtsSnapshot.unsupported(String message)
      : this(availability: TtsAvailability.unsupported, message: message);

  final TtsAvailability availability;
  final String engineId;
  final List<TtsEngineInfo> engines;
  final List<TtsVoice> voices;
  final String? message;

  bool get ready => availability == TtsAvailability.ready;

  /// 云端音色（Edge TTS），失败时由组合引擎自动退回本机语音。
  List<TtsVoice> get cloudVoices => [
        for (final v in voices)
          if (v.source == VoiceSource.cloud) v,
      ];

  /// 本机系统语音。
  List<TtsVoice> get systemVoices => [
        for (final v in voices)
          if (v.source != VoiceSource.cloud) v,
      ];

  bool get hasCloud => voices.any((v) => v.source == VoiceSource.cloud);

  TtsVoice? voiceById(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final v in voices) {
      if (v.id == id) return v;
    }
    return null;
  }
}

enum SpeechEventType { start, complete, error, stopped }

@immutable
class SpeechEvent {
  const SpeechEvent(this.utteranceId, this.type,
      {this.message, this.fallback = false});
  final String utteranceId;
  final SpeechEventType type;
  final String? message;

  /// 这一句原定用云端音色，失败后由本机系统语音兜底朗读。
  final bool fallback;
}

/// 一次合成请求：一句文本 + 该角色此刻的声线参数。
@immutable
class SpeechRequest {
  const SpeechRequest({
    required this.utteranceId,
    required this.text,
    this.voiceId,
    this.fallbackVoiceId,
    this.pitch = 1.0,
    this.rate = 1.0,
    this.volume = 1.0,
  });

  final String utteranceId;
  final String text;
  final String? voiceId;

  /// 云端音色失败时，本机系统语音兜底用哪个系统 voiceId（可空 = 自动）。
  final String? fallbackVoiceId;

  /// 1.0 为原始音高；角色区分主要靠它（+ 系统多语音时的不同 voice）。
  final double pitch;

  /// 1.0 为原始语速；已包含全局倍速。
  final double rate;
  final double volume;
}

/// 系统语音合成引擎的统一接口。
///
/// 上层（分句、分角色、高亮、自动翻页）只依赖这个接口：
/// - Android 走原生 `TextToSpeech`（MethodChannel）；
/// - Web 走浏览器 `speechSynthesis`；
/// - 其它平台返回 unsupported；测试用假引擎。
///
/// 约定：每次 [speak] 只合成一句；同一时刻只有一句在播；引擎通过 [events]
/// 回传每句的 start / complete / error / stopped，事件带 utteranceId 防串台。
abstract class SpeechEngine {
  Stream<SpeechEvent> get events;

  /// 初始化并探测系统引擎 / 中文语音。可重复调用，返回当前快照。
  Future<TtsSnapshot> init();

  /// 切换到另一个系统语音引擎（Android 多引擎时使用）。
  Future<TtsSnapshot> switchEngine(String engineId);

  /// 合成并播放一句。同一时刻只保留这一句（新句会顶掉旧句）。
  Future<void> speak(SpeechRequest request);

  Future<void> stop();

  /// 打开系统「文字转语音」设置页（下载语音包 / 切换引擎）。
  Future<bool> openSystemSettings();

  Future<void> dispose();
}

/// 可选能力：提前合成下一句，避免逐句播报之间等云端。
/// 只有云端引擎（或组合引擎）实现；系统 TTS 即时出声，不需要。
abstract interface class SpeechPrefetcher {
  void prefetch(SpeechRequest request);
}

/// 可选能力：清空还没开始合成的排队预取任务（跳句 / 换角色规则后避免旧预取挡路）。
/// 已经开始下载/合成的任务让它自然落盘进缓存，不作废。
abstract interface class SpeechPrefetchQueueControl {
  void clearQueuedPrefetches();
}

/// 可选能力：系统语音原生队列播放（Android `QUEUE_ADD` / 浏览器 `speechSynthesis` 队列）。
///
/// 纯本机声线连续朗读时，把后续几句一次排进系统队列，由引擎内部无缝接句，
/// 不再每读完一句就重启一次 TTS 或播放器。每句的 start / complete 事件仍带
/// 各自的 utteranceId 回传；暂停、跳句、改人时用 [SpeechEngine.stop] 清空队列。
abstract interface class SpeechQueueEngine {
  /// 清空原生队列并立即开始读第一句。
  Future<void> startQueue(SpeechRequest first);

  /// 往原生队列尾部追加一句（不打断正在读的句子）。
  Future<void> enqueue(SpeechRequest request);
}

/// 全局唯一的语音引擎。测试里用 `speechEngineProvider.overrideWithValue(fake)`。
final speechEngineProvider = Provider<SpeechEngine>((ref) {
  final engine = createSpeechEngine();
  ref.onDispose(() {
    unawaited(engine.dispose());
  });
  return engine;
});
