import 'dart:io';

import 'package:material_ui/material_ui.dart';

/// 原生平台：从本地文件加载封面。
Widget buildCoverImage({
  required String? path,
  required double width,
  required double height,
  required Color fallbackColor,
}) {
  if (path == null || !File(path).existsSync()) {
    return Container(width: width, height: height, color: fallbackColor);
  }
  return Image.file(
    File(path),
    width: width,
    height: height,
    fit: BoxFit.cover,
    filterQuality: FilterQuality.medium,
    gaplessPlayback: true,
  );
}
