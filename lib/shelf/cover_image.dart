/// 封面图加载的条件导入：原生平台走 dart:io，web 走占位实现。
library;
export 'cover_image_stub.dart' if (dart.library.io) 'cover_image_io.dart';
