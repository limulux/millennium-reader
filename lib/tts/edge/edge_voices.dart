import '../speech_engine.dart';
import 'edge_ssml.dart';

/// 生成给引擎快照用的云端中文音色列表（14 个，`edge:` 前缀、云端来源）。
List<TtsVoice> buildEdgeVoices() => [
      for (final s in edgeChineseVoiceSpecs)
        TtsVoice(
          id: '$edgeVoicePrefix${s.shortName}',
          name: s.label,
          locale: s.locale,
          networkRequired: true,
          engineId: 'edge',
          source: VoiceSource.cloud,
          genderFemale: s.female,
        ),
    ];
