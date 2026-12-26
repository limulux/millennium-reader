// 组件级冒烟测试：书架布局、抽出动画链路、调试面板开关。
//
// 覆盖的是「wiring」而不是算法（算法在 line_breaker / paginator /
// page_turn_physics 测试里）：这里只确认 widget 装配正确。

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/debug/debug_panel.dart';
import 'package:paper_book_reader/demo/demo_data.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/shelf/bookshelf.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:paper_book_reader/theme/shelf_theme.dart';

Widget _host(Widget child, {ProviderContainer? container}) {
  final app = MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      extensions: const <ThemeExtension<dynamic>>[BookTheme.standard],
    ),
    home: Scaffold(body: child),
  );
  return container == null
      ? ProviderScope(child: app)
      : UncontrolledProviderScope(container: container, child: app);
}

void main() {
  testWidgets('书架按视口缩放书高与书脊厚度', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _host(Bookshelf(books: DemoData.books(), onOpenBook: (_) {})),
    );

    expect(find.byType(BookSpineTile), findsNWidgets(DemoData.books().length));

    final tile = tester.getSize(find.byType(BookSpineTile).first);
    // 基准书高 200；1280×800 视口下应被放大，而不是缩在角落。
    expect(tile.height, greaterThan(ShelfTheme.standard.bookHeight * 1.2));
    expect(
      tile.width,
      greaterThanOrEqualTo(ShelfTheme.standard.minSpine * 1.2),
    );

    // 书必须落在层板上：tile 底边 = ListView 底边 = 层板顶面。
    // （horizontal ListView 的 cross-axis 紧约束曾把 tile 拉满整行，
    //   导致书脊居中悬空、投影铺满整行。）
    final tileRect = tester.getRect(find.byType(BookSpineTile).first);
    final listRect = tester.getRect(find.byKey(const ValueKey("shelf-row-0")));
    expect(tileRect.bottom, moreOrLessEquals(listRect.bottom - ShelfTheme.standard.boardThickness * (tile.height / ShelfTheme.standard.bookHeight), epsilon: 0.5));
    // 书脊绘制高度必须等于 tile 高度（没有被拉伸、也没有留白）
    final spinePaint = find.descendant(
      of: find.byType(BookSpineTile).first,
      matching: find.byType(CustomPaint),
    );
    expect(
      tester.getSize(spinePaint.first).height,
      moreOrLessEquals(tile.height, epsilon: 0.5),
    );
  });

  testWidgets('小视口下书高不会缩到不可读', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _host(Bookshelf(books: DemoData.books(), onOpenBook: (_) {})),
    );

    final tile = tester.getSize(find.byType(BookSpineTile).first);
    expect(tile.height,
        greaterThanOrEqualTo(ShelfTheme.standard.bookHeight * 0.85));
  });

  testWidgets('点击书脊：弹簧抽出完成后回调 onOpen', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    BookData? opened;
    await tester.pumpWidget(
      _host(Bookshelf(
        books: DemoData.books(),
        onOpenBook: (book) => opened = book,
      )),
    );

    await tester.tap(find.byType(BookSpineTile).first);
    // 弹簧有阻尼与过冲，不能 pumpAndSettle，手动推进 2 秒。
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(opened, isNotNull);
    expect(opened!.id, DemoData.books().first.id);
  });

  testWidgets('抽出过程中再次点击可打断，且不会重复回调', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var openCount = 0;
    var grabs = 0;
    var putBacks = 0;
    await tester.pumpWidget(
      _host(Bookshelf(
        books: DemoData.books(),
        onOpenBook: (_) => openCount++,
        onGrab: () => grabs++,
        onPutBack: () => putBacks++,
      )),
    );

    final tile = find.byType(BookSpineTile).first;
    await tester.tap(tile);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // 动画进行到一半时反向打断
    await tester.tap(tile);
    expect(grabs, 1);
    expect(putBacks, 1, reason: '推回书架要回调 onPutBack（归架音效）');
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // 被推回书架后不应触发打开
    expect(openCount, 0);

    // 再次点击应能正常抽出
    await tester.tap(tile);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(openCount, 1);
    expect(grabs, 2);
  });

  testWidgets('调试面板列出全部分组', (tester) async {
    // 面板内是 ListView，视口给高一些让全部分组都构建出来。
    await tester.binding.setSurfaceSize(const Size(900, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_host(const DebugPanel()));

    expect(find.text('调试面板'), findsOneWidget);
    for (final group in <String>['翻页', '细节打磨', '声音', '光影', '调试']) {
      expect(find.text(group), findsOneWidget, reason: '缺少分组 $group');
    }
    for (final item in <String>['折页翻页', '油墨噪点', '翻页声', '环境光影']) {
      expect(find.text(item), findsOneWidget, reason: '缺少开关 $item');
    }
    expect(find.text('光影档位'), findsOneWidget);
  });

  testWidgets('调试面板开关真正改变 DebugFlags', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(_host(const DebugPanel(), container: container));

    expect(container.read(debugFlagsProvider).inkNoise, isTrue);

    final inkNoiseSwitch = find.descendant(
      of: find.widgetWithText(SwitchListTile, '油墨噪点'),
      matching: find.byType(Switch),
    );
    await tester.tap(inkNoiseSwitch);
    await tester.pumpAndSettle();

    expect(container.read(debugFlagsProvider).inkNoise, isFalse);
  });
}
