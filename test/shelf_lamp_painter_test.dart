import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/shelf/spine_painter.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:paper_book_reader/theme/shelf_theme.dart';

/// 柔光从「AnimatedBuilder 每帧重建 widget」改成「painter 直接监听
/// ScrollController」后，两条路径的绘制结果必须逐像素一致。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Uint8List> render(CustomPainter painter) async {
    const size = Size(320, 260);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Offset.zero & size);
    painter.paint(canvas, size);
    final picture = recorder.endRecording();
    final image = await picture.toImage(size.width.toInt(), size.height.toInt());
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    picture.dispose();
    image.dispose();
    return data!.buffer.asUint8List();
  }

  test('ShelfLampPainter：滚动控制器驱动的绘制 == 旧静态 viewportTop 的绘制',
      () async {
    final controller = _FakeScrollController(37.5);
    const contentTop = 123.0;
    const viewportHeight = 600.0;
    const insets = (
      left: kShelfStileWidth,
      right: kShelfStileWidth,
      top: 12.0,
      bottom: 14.0,
    );

    ShelfLampPainter legacy() => ShelfLampPainter(
          shelfTheme: ShelfTheme.standard,
          // 旧 `_RowLamp` 的做法：每帧用 controller.offset 算出 viewportTop。
          viewportTop: contentTop - controller.offset,
          viewportHeight: viewportHeight,
          insetLeft: insets.left,
          insetRight: insets.right,
          insetTop: insets.top,
          insetBottom: insets.bottom,
        );
    final driven = ShelfLampPainter(
      shelfTheme: ShelfTheme.standard,
      contentTop: contentTop,
      scrollController: controller,
      viewportHeight: viewportHeight,
      insetLeft: insets.left,
      insetRight: insets.right,
      insetTop: insets.top,
      insetBottom: insets.bottom,
    );

    final a = await render(legacy());
    final b = await render(driven);
    expect(b, orderedEquals(a), reason: '柔光像素必须完全一致');

    // 滚动后依然一致：动态 painter 自己读 controller.offset。
    controller.offsetValue = 180.25;
    final a2 = await render(legacy());
    final b2 = await render(driven);
    expect(b2, orderedEquals(a2));
    expect(b2, isNot(orderedEquals(a)), reason: '滚动后柔光应当真的动了');
  });

  test('ShelfTheme 值相等：同视口缩放的两次 scaled() 相等，参数不同则不等', () {
    const base = ShelfTheme.standard;
    final a = base.scaled(1.37);
    final b = base.scaled(1.37);
    expect(identical(a, b), isFalse);
    expect(a, equals(b));
    expect(a.hashCode, b.hashCode);
    expect(a == base.scaled(1.38), isFalse);
    expect(a == base, isFalse);
    // palette 内容相同但列表实例不同，仍应相等。
    final c = ShelfTheme(palette: List<Color>.of(base.palette));
    expect(c, equals(base));
    expect(c.hashCode, base.hashCode);
    // shouldRepaint 依赖值相等：参数没变就不应重绘。
    expect(
      WoodShelfPainter(shelfTheme: b, theme: BookTheme.standard).shouldRepaint(
          WoodShelfPainter(shelfTheme: a, theme: BookTheme.standard)),
      isFalse,
    );
    expect(
      WoodShelfPainter(shelfTheme: base.scaled(1.38), theme: BookTheme.standard)
          .shouldRepaint(
              WoodShelfPainter(shelfTheme: a, theme: BookTheme.standard)),
      isTrue,
    );
  });
}

class _FakeScrollController extends ScrollController {
  _FakeScrollController(this.offsetValue);

  double offsetValue;

  @override
  bool get hasClients => true;

  @override
  double get offset => offsetValue;
}
