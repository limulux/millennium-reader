import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/reader/reader_screen.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/physics/page_turn_physics.dart';
import 'package:paper_book_reader/render/page_turn_painter.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _QuietFlags extends DebugFlagsNotifier {
  @override
  DebugFlags build() => const DebugFlags(
      sound: false, haptic: false, ambience: false, lighting: false);
}

class _QuietAudio extends AudioService {
  @override
  Future<void> init() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  testWidgets('上下角都能跟手折叠，折角始终从书角掀起，松手后才提交', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    final positions = <int>[];
    const chapters = [
      ChapterData(index: 0, title: '第一章', content: '春天到了。'),
      ChapterData(index: 1, title: '第二章', content: '雨落在窗前。'),
      ChapterData(index: 2, title: '第三章', content: '风穿过走廊。'),
    ];
    await tester.pumpWidget(ProviderScope(
        overrides: [
          debugFlagsProvider.overrideWith(_QuietFlags.new),
          audioServiceProvider.overrideWith((ref) => _QuietAudio()),
        ],
        child: MaterialApp(
            theme: ThemeData(extensions: const [BookTheme.standard]),
            home: ReaderScreen(
                book: const BookData(id: 1, title: '测试', author: '作者'),
                chapter: chapters.first,
                chapters: chapters,
                onPositionChanged: (chapter, offset, page) =>
                    positions.add(chapter)))));
    await tester.pump();
    PageTurnPainter painter() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<PageTurnPainter>()
        .first;
    Future<void> settle() async {
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    // 1) 顶部起手：折角仍锚在纸面底角（不再整页上下镜像、像从顶边扯下来）
    final top = await tester.startGesture(const Offset(350, 110));
    await top.moveBy(const Offset(-250, 45));
    await tester.pump();
    final topView = painter().view.value;
    expect(topView.turn.direction, 1);
    expect(topView.turn.phase, TurnPhase.dragging);
    expect(topView.finger, isNotNull);
    expect(topView.finger!.dy, greaterThan(400),
        reason: '顶部起手也只在纸面底角折叠，不从顶边掀开');
    expect(positions.last, 0);
    await top.up();
    await settle();
    expect(positions.last, 1);

    // 2) 底部起手向左上拖：折角锚在底角（上一页为左下）
    final bottom = await tester.startGesture(const Offset(45, 650));
    await bottom.moveBy(const Offset(250, -45));
    await tester.pump();
    expect(painter().view.value.turn.direction, -1);
    expect(painter().view.value.turn.phase, TurnPhase.dragging);
    expect(painter().view.value.finger!.dy, greaterThan(400));
    expect(positions.last, 1);
    await bottom.up();
    await settle();
    expect(positions.last, 0);

    // 3) 顶部右下角垂直起手：只拖 60（< 400×0.28=112）→ 松手弹回
    final short = await tester.startGesture(const Offset(350, 110));
    await short.moveBy(const Offset(0, 60));
    await tester.pump();
    expect(painter().view.value.turn.phase, TurnPhase.dragging);
    expect(painter().view.value.finger!.dy, greaterThan(400),
        reason: '垂直起手同样从底角掀起，不从顶边撕开');
    await short.up();
    await settle();
    expect(positions.last, 0, reason: '短距离下拖应弹回原页');

    // 4) 顶部垂直向下拖过阈值（70+60=130 ≥ 112）→ 翻下一页
    final vertical = await tester.startGesture(const Offset(350, 110));
    await vertical.moveBy(const Offset(0, 70));
    await tester.pump();
    expect(painter().view.value.turn.direction, 1);
    expect(painter().view.value.turn.phase, TurnPhase.dragging);
    expect(painter().view.value.finger!.dy, greaterThan(400));
    expect(positions.last, 0);
    await vertical.moveBy(const Offset(0, 60));
    await tester.pump();
    // 竖向也按手指位移 1:1 跟手折页：总共拖 130，页宽 400，
    // 进度 = 130 / (400 × 1.4) ≈ 0.232，不再只抬 ~9%。
    expect(painter().view.value.turn.progress, closeTo(130 / (400 * 1.4), 0.03));
    await vertical.up();
    await settle();
    expect(positions.last, 1, reason: '顶部向下拖过阈值应翻到下一页');

    // 5) 动画中途按住往回带再取消 → 不提交
    await tester.tap(find.byTooltip('下一页'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final grab = await tester.startGesture(const Offset(330, 400));
    await grab.moveBy(const Offset(35, 0));
    await tester.pump();
    expect(painter().view.value.turn.phase, TurnPhase.dragging);
    expect(positions.last, 1);
    await grab.cancel();
    await settle();
    expect(positions.last, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
