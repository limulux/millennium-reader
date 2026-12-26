import 'dart:typed_data';

/// 用户自定义的环境音：本地音频文件。
///
/// 原生端保存到应用支持目录并记住路径；Web 端把字节存进 IndexedDB。
class CustomAmbience {
  const CustomAmbience({required this.name, this.bytes, this.path});

  /// 原始文件名，用于在设置里显示。
  final String name;

  /// Web：音频数据；原生端为 null。
  final Uint8List? bytes;

  /// 原生端：应用目录下的文件路径；Web 为 null。
  final String? path;
}

/// 去掉路径与分隔符后的安全文件名。
String ambienceDisplayName(String name) {
  final parts = name.split(RegExp(r'[/\\]'));
  return parts.isEmpty ? name : parts.last;
}
