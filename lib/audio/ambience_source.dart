import 'package:audioplayers/audioplayers.dart';

import 'ambience_source_web.dart' if (dart.library.io) 'ambience_source_io.dart'
    as platform;
import 'custom_ambience.dart';

/// 把自定义环境音转成播放器可用的音源（原生用文件路径，Web 用 Blob URL）。
Source ambienceSourceFor(CustomAmbience ambience) =>
    platform.ambienceSourceFor(ambience);
