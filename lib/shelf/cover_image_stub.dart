import 'package:material_ui/material_ui.dart';

/// web 平台没有 dart:io，无法读本地文件：返回占位色块。
///
/// demo 里通过 [Bookshelf.coverBuilder] 注入一个纯 widget 封面来替代。
Widget buildCoverImage({
  required String? path,
  required double width,
  required double height,
  required Color fallbackColor,
}) {
  return Container(width: width, height: height, color: fallbackColor);
}
