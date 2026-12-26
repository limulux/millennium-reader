import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/reader/reader_screen.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _QuietFlags extends DebugFlagsNotifier {
  @override
  DebugFlags build() => const DebugFlags(sound: false, haptic: false, ambience: false, lighting: false);
}
class _QuietAudio extends AudioService {
  @override
  Future<void> init() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  testWidgets('屏幕中部向左长滑翻页并可向右返回', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    tester.view.padding = const FakeViewPadding(top: 30, bottom: 24);
    addTearDown(tester.view.reset);
    final positions = <int>[];
    const chapters = [
      ChapterData(index: 0, title: '第一章', content: '春天到了。'),
      ChapterData(index: 1, title: '第二章', content: '雨落在窗前。'),
    ];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        debugFlagsProvider.overrideWith(_QuietFlags.new),
        audioServiceProvider.overrideWith((ref) => _QuietAudio()),
      ],
      child: MaterialApp(theme: ThemeData(extensions: const [BookTheme.standard]),
        home: ReaderScreen(book: const BookData(id: 1, title: '测试', author: '作者'),
          chapter: chapters.first, chapters: chapters,
          onPositionChanged: (chapter, offset, page) => positions.add(chapter))),
    ));
    await tester.pump();
    expect(positions.last, 0);
    await tester.dragFrom(const Offset(340, 350), const Offset(-300, 0));
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(positions.last, 1);
    await tester.dragFrom(const Offset(50, 350), const Offset(300, 0));
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(positions.last, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('滑屏翻页只看方向和距离：短快甩不翻，慢拖过 28% 短边也翻', (tester) async {
    SharedPreferences.setMockInitialValues(
        {'reader.preferences.v1.motion': false});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    tester.view.padding = const FakeViewPadding(top: 30, bottom: 24);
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
                  positions.add(chapter))),
    ));
    await tester.pump();
    expect(positions.last, 0);

    // 1) 很快但只甩了短边的 20%（80 < 400×0.28=112）：不看速度，不翻页
    await tester.flingFrom(const Offset(340, 350), const Offset(-80, 0), 2400);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(positions.last, 0, reason: '不足 1/4 屏的快甩不应翻页');

    // 2) 慢慢拖过短边的 30%（120 ≥ 112）：只看距离，照样翻页
    await tester.timedDragFrom(const Offset(340, 350),
        const Offset(-120, 0), const Duration(milliseconds: 900));
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(positions.last, 1, reason: '朝翻页方向慢拖过 1/4–1/3 屏也应翻页');

    // 3) 左手式：在屏幕左侧向右拖 120（≥112）→ 上一页，方向只看滑动方向
    await tester.timedDragFrom(const Offset(60, 500),
        const Offset(120, 0), const Duration(milliseconds: 900));
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(positions.last, 0, reason: '向右滑只看方向，应回到上一页');

    // 4) 向右只拖 90（<112）→ 不翻页
    await tester.dragFrom(const Offset(60, 500), const Offset(90, 0));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(positions.last, 0);

    // 5) 关闭动画时角落竖滑同样只看方向与距离：
    //    右上角向下 80（<112）不翻；
    final shortV = await tester.startGesture(const Offset(350, 110));
    await shortV.moveBy(const Offset(0, 80));
    await shortV.up();
    await tester.pump();
    expect(positions.last, 0, reason: '不足 1/4 屏的竖滑不翻页');

    //    右上角向下 140（≥112）→ 下一页；
    final nextV = await tester.startGesture(const Offset(350, 110));
    await nextV.moveBy(const Offset(0, 140));
    await nextV.up();
    await tester.pump();
    expect(positions.last, 1, reason: '关闭动画时右上角下滑过阈值也应翻页');

    //    左下角向上 140（≥112）→ 上一页；
    final prevV = await tester.startGesture(const Offset(50, 700));
    await prevV.moveBy(const Offset(0, -140));
    await prevV.up();
    await tester.pump();
    expect(positions.last, 0, reason: '左下角上滑应回上一页');

    //    中间底部向上 140：不在角落，不产生翻页。
    final midV = await tester.startGesture(const Offset(200, 700));
    await midV.moveBy(const Offset(0, -140));
    await midV.up();
    await tester.pump();
    expect(positions.last, 0, reason: '只有左右角落的竖滑才翻页');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
