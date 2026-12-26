import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../theme/book_theme.dart';
import '../theme/shelf_theme.dart';
import 'cover_design.dart';

/// 封面生成：把书名 + 作者排版成一张图，存入本地。
///
/// 与书架统一封面（`CoverBakeCache` / `DemoCover` / 3D 开书兜底封面）
/// 共用 [CoverDesign.paintDefault]：同一款墨绿书布、双金线框、宋体书名、
/// 作者与「纸间藏书」小印。旧版「按 palette 随机底色 + 纯文字」的模板已废弃，
/// 避免原生导入生成的封面和书架里看到的封面是两张脸。
///
/// 走引擎渲染（PictureRecorder → PNG），不依赖外部字体渲染库；
/// 标题的缩字号/换行由 [CoverDesign.layoutFor] 统一处理。
class CoverGenerator {
  const CoverGenerator._();

  static const Size size = Size(600, 900);

  static Future<File> generate({
    required String title,
    required String author,
    required String outputPath,
    required BookTheme theme,
    ShelfTheme shelfTheme = ShelfTheme.standard,
    int seed = 0,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Offset.zero & size);
    CoverDesign.paintDefault(
      canvas,
      Offset.zero & size,
      title: title,
      author: author,
      seed: seed,
      fontFamily: theme.fontFamily,
    );
    final image = await recorder.endRecording().toImage(
          size.width.toInt(),
          size.height.toInt(),
        );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (data == null) {
      throw StateError('封面编码失败');
    }

    final file = File(outputPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    return file;
  }
}
