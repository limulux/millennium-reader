import 'package:material_ui/material_ui.dart';

import '../layout/book_spread.dart';
import '../theme/book_theme.dart';
import 'page_turn_controller.dart' show swipeCommitFraction;

/// Centers a proportioned open book on wide screens while keeping side
/// margins available for page swipes.
class BookViewport extends StatelessWidget {
  const BookViewport(
      {super.key,
      required this.theme,
      required this.child,
      required this.onSwipe});
  final BookTheme theme;
  final Widget child;
  final ValueChanged<int> onSwipe;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final viewport = constraints.biggest;
        if (!isBookSpread(viewport)) return child;
        final frame = bookFrameSize(viewport);
        var distance = 0.0;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => distance = 0,
          onHorizontalDragUpdate: (details) => distance += details.delta.dx,
          onHorizontalDragEnd: (details) {
            // 只看方向与距离：拖过屏幕短边的 28%（≈ 1/4–1/3）才翻页。
            if (distance.abs() >= viewport.shortestSide * swipeCommitFraction) {
              onSwipe(distance < 0 ? 1 : -1);
            }
          },
          child: ColoredBox(
              color: theme.paperEdgeTint,
              child: Center(
                  child: SizedBox(
                      width: frame.width,
                      height: frame.height,
                      child: DecoratedBox(
                        decoration:
                            BoxDecoration(color: theme.paper, boxShadow: [
                          BoxShadow(
                              color: theme.shadowTint.withValues(alpha: 0.20),
                              blurRadius: 18,
                              offset: const Offset(0, 4)),
                        ]),
                        child: child,
                      )))),
        );
      });
}
