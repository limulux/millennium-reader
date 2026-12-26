import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/demo/demo_data.dart';
import 'package:paper_book_reader/render/book_open_transition.dart';

void main() {
  testWidgets('开书交接：阅读页快进慢收淡入并轻推近，缩短半透明叠影', (tester) async {
    final controller = AnimationController(
      vsync: tester,
      duration: const Duration(seconds: 1),
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: BookOpenTransition(
          animation: controller,
          book: DemoData.books().first,
          source: const Rect.fromLTWH(40, 100, 100, 150),
          cover: const ColoredBox(color: Colors.blue),
          child: const SizedBox.expand(),
        ),
      ),
    ));
    // t = 0.9：揭示段 (0.9 - 0.80) / (0.965 - 0.80) = 0.606，
    // smoothstep 约 0.755；快进慢收后透明度应明显高于该值。
    controller.value = 0.9;
    await tester.pump();

    final insideOpacity = find.descendant(
        of: find.byType(BookOpenTransition), matching: find.byType(Opacity));
    final opacity = tester.widget<Opacity>(insideOpacity);
    expect(opacity.opacity, greaterThan(0.9),
        reason: '前段迅速盖住三维书本，半透明叠影只存在于极短一瞬');

    final insideTransform = find.descendant(
        of: find.byType(BookOpenTransition), matching: find.byType(Transform));
    final scale = tester.widget<Transform>(insideTransform);
    // 取 x 轴缩放：Matrix4.getMaxScaleOnAxis 会把 z=1 也算进去，恒为 1.0。
    final s = scale.transform.storage[0];
    expect(s, lessThan(1.0), reason: '淡入中阅读页略小，呈镜头推近');
    expect(s, greaterThan(0.986), reason: '推近幅度克制，不改变页面比例');

    // 完全打开后直接显示阅读内容，不再套透明度/缩放。
    controller.value = 1;
    await tester.pump();
    expect(
        find.descendant(
            of: find.byType(BookOpenTransition),
            matching: find.byType(Opacity)),
        findsNothing);
    expect(
        find.descendant(
            of: find.byType(BookOpenTransition),
            matching: find.byType(Transform)),
        findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
