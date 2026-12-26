import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/demo/demo_data.dart';
import 'package:paper_book_reader/render/book_open_transition.dart';
import 'package:paper_book_reader/shelf/bookshelf.dart';

void main() {
  testWidgets('抽书时传递有效的封面位置并仅触发一次抓取', (tester) async {
    Rect? source;
    var grabs = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Bookshelf(
        books: DemoData.books(),
        onOpenBook: (_) => fail('应传递封面位置'),
        onOpenFromShelf: (_, rect) => source = rect,
        onGrab: () => grabs++,
      )),
    ));
    await tester.tap(find.byType(BookSpineTile).first);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(grabs, 1);
    expect(source, isNotNull);
    expect(source!.isFinite && !source!.isEmpty, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('展开阶段仅反馈一次并最终显示阅读内容', (tester) async {
    final controller = AnimationController(
      vsync: tester,
      duration: const Duration(seconds: 1),
    );
    var haptics = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: BookOpenTransition(
        animation: controller,
        book: DemoData.books().first,
        source: const Rect.fromLTWH(40, 100, 100, 150),
        cover: const ColoredBox(color: Colors.blue),
        onOpenHaptic: () => haptics++,
        child: const Text('正文'),
      )),
    ));
    controller.forward();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(haptics, 0);
    await tester.pump(const Duration(milliseconds: 300));
    expect(haptics, 1);
    await tester.pump(const Duration(milliseconds: 500));
    expect(haptics, 1);
    expect(find.text('正文'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('开书交接后槽位保持空白，归位时书脊回弹且可立刻再次抽出', (tester) async {
    var opens = 0;
    Rect? lastSource;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Bookshelf(
      books: [DemoData.books().first],
      onOpenBook: (_) {},
      onOpenFromShelf: (_, rect) {
        opens++;
        lastSource = rect;
      },
    ))));
    await tester.tap(find.byType(BookSpineTile));
    for (var i = 0; i < 40 && opens == 0; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(opens, 1);
    expect(lastSource, isNotNull);
    await tester.pump();
    expect(find.byType(BookCoverView), findsNothing);

    // 交接后不再靠定时器猜归位时机：等再久书脊也不该自己冒出来。
    await tester.pump(const Duration(milliseconds: 2000));
    expect(find.byType(BookCoverView), findsNothing);

    // 阅读页关闭 → 书架调用 settleBack：书脊出现并做落位回弹。
    tester.state<BookSpineTileState>(find.byType(BookSpineTile)).settleBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(BookCoverView), findsOneWidget);

    // 归位后立刻再点，应完整地再抽一次并带有效封面位置（不再出现无动画开书）。
    await tester.tap(find.byType(BookSpineTile));
    for (var i = 0; i < 40 && opens == 1; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(opens, 2);
    expect(lastSource, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
