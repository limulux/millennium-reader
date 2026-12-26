import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/features/reader/image_viewer.dart';
import 'package:paper_book_reader/layout/layout_types.dart';

InlineImage _image(String path, Uint8List? bytes) =>
    InlineImage(path: path, intrinsicWidth: 800, intrinsicHeight: 600, bytes: bytes);

PageLayout _page(List<PlacedImage> images) => PageLayout(
      pageIndex: 0,
      lines: const [],
      images: images,
      startOffset: 0,
      endOffset: 10,
      isFirstPage: true,
      isLastPage: true,
    );

void main() {
  test('图片命中：竖屏单页、横屏对页坐标、后画的优先、边沿容差', () {
    final a = _image('a', null);
    final b = _image('b', null);
    final layout = _page([
      PlacedImage(blockIndex: 0, image: a, rect: const Rect.fromLTWH(40, 80, 200, 160)),
      // 横屏时右页图片被平移了半屏宽。
      PlacedImage(blockIndex: 1, image: b, rect: const Rect.fromLTWH(260, 80, 200, 160)),
    ]);
    expect(imageHit(layout, const Offset(100, 120))?.image.path, 'a');
    expect(imageHit(layout, const Offset(300, 120))?.image.path, 'b');
    // 重叠处取后画的那张。
    expect(imageHit(layout, const Offset(262, 120))?.image.path, 'b');
    // 边沿外扩 6 逻辑像素内仍算点中，再远就落空。
    expect(imageHit(layout, const Offset(36, 120))?.image.path, 'a');
    expect(imageHit(layout, const Offset(30, 120)), isNull);
    expect(imageHit(layout, const Offset(100, 300)), isNull);
  });

  testWidgets('查看器：显示图片，双击放大，放大后点按先还原，再点才关闭', (tester) async {
    // 1×1 透明 PNG，足够走完真实解码路径。
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showReaderImageViewer(context,
                  image: _image('inline.png', png)),
              child: const Text('看图'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('看图'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(InteractiveViewer), findsOneWidget);

    final viewer = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
    final controller = viewer.transformationController!;
    expect(controller.value.getMaxScaleOnAxis(), closeTo(1, 1e-6));

    // 双击放大。
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    expect(controller.value.getMaxScaleOnAxis(), greaterThan(2));

    // 放大状态点一下：只还原，不关闭。
    await tester.tapAt(const Offset(200, 300));
    // 点按要等双击窗口（300ms）过去才判定为单击，再等还原动画走完。
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(controller.value.getMaxScaleOnAxis(), closeTo(1, 1e-3));

    // 再点一下：关闭查看器。
    await tester.tapAt(const Offset(200, 300));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.text('看图'), findsOneWidget);
  });
}
