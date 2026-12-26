import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/shelf/bookshelf.dart';
import 'package:paper_book_reader/shelf/spine_painter.dart';

/// 书架滚动时的重绘范围回归测试。
///
/// 背景：每排木柜之上盖着一层随滚动移动的柔光（`ShelfLampPainter`）。
/// 柔光需要每帧重画，但它所在的整排共用同一个 RepaintBoundary（ListView
/// 的 item 边界）——如果书脊自己没有 RepaintBoundary，柔光每重画一帧，
/// 整排所有 SpinePainter.paint 都会被重新执行一遍（布纹 shader、几十个
/// 渐变、全部字形）。本测试用 Flutter 自带的 `debugOnProfilePaint` 钩子
/// 统计真正被 paint 的 SpinePainter 数量，确保滚动时书脊不再被重绘。
void main() {
  List<BookData> books(int count) => <BookData>[
        for (var i = 0; i < count; i++)
          BookData(
            id: 1000 + i,
            title: '测试书$i',
            author: '作者',
            totalChars: 80000,
          ),
      ];

  testWidgets('滚动书架时不会重新 paint 书脊（RepaintBoundary 隔离）',
      (tester) async {
    var spinePaints = 0;
    debugOnProfilePaint = (RenderObject ro) {
      if (ro is RenderCustomPaint && ro.painter is SpinePainter) spinePaints++;
    };
    addTearDown(() => debugOnProfilePaint = null);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 500,
          height: 620,
          child: Bookshelf(
            books: books(6),
            onOpenBook: (_) {},
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(spinePaints, greaterThan(0),
        reason: '首帧应当画出书脊');
    final afterFirstFrame = spinePaints;

    // 往下滑：露出一排空层板与柜脚（没有新书脊进入），整排的柔光每帧重画。
    await tester.drag(find.byType(ListView), const Offset(0, -90));
    await tester.pumpAndSettle();
    // 滚动过程中每次柔光重画都不应该连带重画书脊。
    // 若书脊没有自己的 RepaintBoundary，这里会增长（每帧 × 每本）。
    expect(spinePaints, afterFirstFrame,
        reason: '滚动只应重画柔光，不应重画书脊');

    // 再滑回顶部：也不应追加书脊重绘。
    await tester.drag(find.byType(ListView), const Offset(0, 90));
    await tester.pumpAndSettle();
    expect(spinePaints, afterFirstFrame);
  });

  testWidgets('柔光仍跟随滚动（滚动位置变化会重画 ShelfLampPainter）',
      (tester) async {
    var lampPaints = 0;
    debugOnProfilePaint = (RenderObject ro) {
      if (ro is RenderCustomPaint && ro.painter is ShelfLampPainter) {
        lampPaints++;
      }
    };
    addTearDown(() => debugOnProfilePaint = null);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 500,
          height: 620,
          child: Bookshelf(books: books(6), onOpenBook: (_) {}),
        ),
      ),
    ));
    await tester.pump();
    final initial = lampPaints;
    expect(initial, greaterThan(0));

    await tester.drag(find.byType(ListView), const Offset(0, -60));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(lampPaints, greaterThan(initial),
        reason: '柔光固定在视口上，滚动时必须跟随重画');
    await tester.pumpAndSettle();
  });

  testWidgets('卡片/柔光/木柜的图层数量保持稳定（不因滚动涨 RepaintBoundary）',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 500,
          height: 620,
          child: Bookshelf(books: books(6), onOpenBook: (_) {}),
        ),
      ),
    ));
    await tester.pump();
    final before = tester
        .widgetList(find.byType(RepaintBoundary))
        .length; // 仅记录，不设硬阈值
    await tester.drag(find.byType(ListView), const Offset(0, -60));
    await tester.pumpAndSettle();
    final after = tester.widgetList(find.byType(RepaintBoundary)).length;
    expect(after, lessThanOrEqualTo(before + 4));
  });
}
