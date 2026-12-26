import 'dart:typed_data';

import 'ambience_store_web.dart' if (dart.library.io) 'ambience_store_io.dart'
    as platform;
import 'custom_ambience.dart';

export 'custom_ambience.dart';

/// 环境音自定义存储：原生端写应用目录文件，Web 端写 IndexedDB。
Future<void> saveCustomAmbience(Uint8List bytes, String name) =>
    platform.saveCustomAmbience(bytes, name);
Future<CustomAmbience?> readCustomAmbience() => platform.readCustomAmbience();
Future<String?> customAmbienceName() => platform.customAmbienceName();
Future<void> clearCustomAmbience() => platform.clearCustomAmbience();
