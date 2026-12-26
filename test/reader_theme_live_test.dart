import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/reader/reader_preferences.dart';
import 'package:paper_book_reader/features/reader/reader_screen.dart';
import 'package:paper_book_reader/layout/layout_types.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/render/page_text_layer.dart';
import 'package:paper_book_reader/render/page_theme_fingerprint.dart';
import 'package:paper_book_reader/render/page_turn_painter.dart';
import 'package:paper_book_reader/render/paper_finish.dart';
import 'package:paper_book_reader/render/spread_page_painter.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:paper_book_reader/theme/paper_texture.dart';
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
  Future<void> enterReader(DebugFlags flags) async {}
  @override
  Future<void> dispose() async {}
}

BookTheme _warm() => const ReaderPreferences().apply(BookTheme.standard);
BookTheme _night() =>
    const ReaderPreferences(tone: PaperTone.night).apply(BookTheme.standard);

/// 当前测试里阅读位置回调收到的页码（换主题不应让它变化）。
final List<int> _positions = <int>[];

PageLayout _singleLineLayout() => const PageLayout(
      pageIndex: 0,
      lines: [
        LineBox(
          text: '窗前的纸页安静地展开',
          startOffset: 0,
          endOffset: 10,
          x: 40,
          y: 100,
          width: 220,
          height: 29,
          blockIndex: 0,
          isFirstLineOfBlock: true,
          isLastLineOfBlock: true,
        ),
      ],
      images: [],
      startOffset: 0,
      endOffset: 10,
      isFirstPage: true,
      isLastPage: true,
    );

/// 真实 ReaderScreen 宿主：竖屏 400x800；传入更宽的尺寸即进入横屏双页。
Future<ProviderContainer> _pumpReader(
  WidgetTester tester, {
  Size size = const Size(400, 800),
  int bookId = 1,
}) async {
  SharedPreferences.setMockInitialValues({
    'reader.preferences.v1.motion': false,
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final chapter = ChapterData(
      index: 0,
      title: '测试',
      content: List.filled(400, '窗前的纸页安静地展开，夜色慢慢落下来。').join('\n'));
  final container = ProviderContainer(overrides: [
    debugFlagsProvider.overrideWith(_QuietFlags.new),
    audioServiceProvider.overrideWith((ref) => _QuietAudio()),
  ]);
  addTearDown(container.dispose);
  _positions.clear();
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: ThemeData(extensions: const [BookTheme.standard]),
      home: ReaderScreen(
        book: BookData(id: bookId, title: '书', author: '作者'),
        chapter: chapter,
        onPositionChanged: (chapter, offset, page) {
          // 位置回调只用于确认换主题不会触发翻页/重新定位。
          _positions.add(page);
        },
      ),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return container;
}

PageTurnPainter _turn(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((w) => w.painter)
    .whereType<PageTurnPainter>()
    .single;

SpreadPagePainter _spread(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((w) => w.painter)
    .whereType<SpreadPagePainter>()
    .single;

PaperFinish _finish(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((w) => w.painter)
    .whereType<PaperFinish>()
    .single;

/// 页面绘制 / 全屏纸面光影外层 RepaintBoundary 的主题代际。
int _revisionOf(WidgetTester tester, Type painterType) {
  final paint = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter.runtimeType == painterType);
  final boundaryFinder =
      find.ancestor(of: paint, matching: find.byType(RepaintBoundary));
  final boundary = tester.widget<RepaintBoundary>(boundaryFinder.first);
  final key = boundary.key;
  expect(key, isA<ValueKey<int>>(),
      reason: '页面/PaperFinish 的 RepaintBoundary 应按主题代际换 key');
  return (key! as ValueKey<int>).value;
}

void _setTone(ProviderContainer container, PaperTone tone) {
  container
      .read(readerPreferencesProvider.notifier)
      .update(container.read(readerPreferencesProvider).copyWith(tone: tone));
}

void main() {
  testWidgets('光栅预热后切夜读/暖纸：当前页立即换主题，旧 raster 作废', (tester) async {
    final container = await _pumpReader(tester);
    final before = _turn(tester);
    final layer = before.current;
    final layout = before.current.layout;
    final revision = _revisionOf(tester, PageTurnPainter);
    expect(before.theme.paper, _warm().paper);

    // 等光栅预热跑完（真实异步），确认旧主题的 raster 已经烘好。
    await tester.runAsync(() async {
      await layer.prepareRaster(const Size(400, 800), 1);
    });
    await tester.pump();
    expect(layer.debugHasRaster, isTrue);
    expect(layer.theme.paper, _warm().paper);
    expect(layer.debugHasPicture, isTrue);
    final positionsBefore = List<int>.of(_positions);

    // —— 暖纸 → 夜读 ——
    _setTone(container, PaperTone.night);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final night = _turn(tester);
    expect(night.theme.paper, _night().paper);
    expect(night.current.theme.paper, _night().paper);
    expect(night.current.layout, same(layout), reason: '换主题不重新分页、不跳页');
    expect(night.current, same(layer), reason: '同 layout 复用图层对象，但缓存必须原地作废');
    expect(layer.debugHasRaster, isFalse, reason: '旧主题光栅不得残留');
    expect(layer.debugHasPicture, isTrue, reason: '已按新主题重新录制 picture');
    expect(_revisionOf(tester, PageTurnPainter), greaterThan(revision));
    expect(_revisionOf(tester, PaperFinish), greaterThan(revision));
    expect(_positions, positionsBefore, reason: '换主题不应触发翻页/位置回调');
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(CustomPaint), findsWidgets);

    // 等新主题的光栅预热后仍然保持夜读（迟到的旧光栅不能写回）。
    await tester.runAsync(() async {
      await layer.prepareRaster(const Size(400, 800), 1);
    });
    await tester.pump();
    expect(layer.debugHasRaster, isTrue);
    expect(_turn(tester).theme.paper, _night().paper);
    expect(_turn(tester).current.theme.paper, _night().paper);

    // —— 夜读 → 暖纸 ——
    final nightRevision = _revisionOf(tester, PageTurnPainter);
    _setTone(container, PaperTone.warm);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final warmAgain = _turn(tester);
    expect(warmAgain.theme.paper, _warm().paper);
    expect(warmAgain.current.theme.paper, _warm().paper);
    expect(layer.debugHasRaster, isFalse, reason: '夜读的 raster 不能继续用在暖纸上');
    expect(_revisionOf(tester, PageTurnPainter), greaterThan(nightRevision));
    expect(warmAgain.current.layout, same(layout));
    expect(_positions, positionsBefore, reason: '来回切纸色都不跳页');

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('设置浮层内点夜读：浮层还开着时当前页已换主题，关闭后不回退', (tester) async {
    final container = await _pumpReader(tester);
    final warmRevision = _revisionOf(tester, PageTurnPainter);

    await tester.tap(find.byTooltip('阅读设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('夜读'), findsOneWidget);

    await tester.tap(find.text('夜读'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // 浮层还开着，背后当前页已经按夜读重绘。
    expect(_turn(tester).theme.paper, _night().paper);
    expect(_turn(tester).current.theme.paper, _night().paper);
    expect(_turn(tester).current.debugHasRaster, isFalse);
    expect(_revisionOf(tester, PageTurnPainter), greaterThan(warmRevision));
    expect(_revisionOf(tester, PaperFinish), greaterThan(warmRevision));

    // 点遮罩关闭设置浮层。
    await tester.tapAt(const Offset(200, 60));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('阅读设置'), findsNothing);
    expect(_turn(tester).theme.paper, _night().paper);
    expect(_turn(tester).current.theme.paper, _night().paper);

    // 再切回暖纸：同样立即生效。
    await tester.tap(find.byTooltip('阅读设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('暖纸'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_turn(tester).theme.paper, _warm().paper);
    expect(_turn(tester).current.theme.paper, _warm().paper);
    expect(container.read(readerPreferencesProvider).tone, PaperTone.warm);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('横屏双页 idle 走 raster：切夜读后当前跨页立即换主题', (tester) async {
    final container = await _pumpReader(tester, size: const Size(900, 500));
    final before = _spread(tester);
    final layer = before.current;
    expect(before.theme.paper, _warm().paper);
    final revision = _revisionOf(tester, SpreadPagePainter);

    await tester.runAsync(() async {
      await layer.prepareRaster(const Size(900, 500), 1);
    });
    await tester.pump();
    expect(layer.debugHasRaster, isTrue);

    _setTone(container, PaperTone.night);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final night = _spread(tester);
    expect(night.theme.paper, _night().paper);
    expect(night.current.theme.paper, _night().paper);
    expect(night.current, same(layer));
    expect(layer.debugHasRaster, isFalse,
        reason: 'spread idle 用 drawTurningSheet，旧 raster 必须被作废');
    expect(layer.debugHasPicture, isTrue);
    expect(_revisionOf(tester, SpreadPagePainter), greaterThan(revision));
    expect(_revisionOf(tester, PaperFinish), greaterThan(revision));
    expect(night.current.layout, same(before.current.layout));

    // 新主题重新预热后仍是夜读。
    await tester.runAsync(() async {
      await layer.prepareRaster(const Size(900, 500), 1);
    });
    await tester.pump();
    expect(layer.debugHasRaster, isTrue);
    expect(_spread(tester).theme.paper, _night().paper);
    expect(_spread(tester).current.theme.paper, _night().paper);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('PageTextLayer：换主题作废 picture/raster，在途光栅完成后被丢弃', (tester) async {
    final layer = PageTextLayer(layout: _singleLineLayout(), theme: _warm());
    const size = Size(300, 400);
    expect(layer.picture(size), isNotNull);
    expect(layer.debugHasPicture, isTrue);

    // 在途的暖纸光栅：还没完成就切到夜读。
    await tester.runAsync(() async {
      final pending = layer.prepareRaster(size, 1);
      expect(layer.updateTheme(_night()), isTrue);
      expect(layer.debugHasPicture, isFalse, reason: '旧主题 picture 立即作废');
      expect(layer.debugHasRaster, isFalse);
      await pending;
    });
    expect(layer.theme.paper, _night().paper);
    expect(layer.debugHasRaster, isFalse,
        reason: '切换前发起、切换后才完成的 toImage 不得写回新主题');

    // 作废后按新主题重新烘焙：这一张才是夜读的 raster。
    await tester.runAsync(() async {
      await layer.prepareRaster(size, 1);
    });
    expect(layer.debugHasRaster, isTrue);
    expect(layer.debugHasPicture, isTrue);
    expect(layer.theme.paper, _night().paper);

    // 同值的新实例不重复作废；换回暖纸才作废。
    expect(layer.updateTheme(_night()), isFalse);
    expect(layer.debugHasRaster, isTrue);
    expect(layer.updateTheme(_warm()), isTrue);
    expect(layer.debugHasRaster, isFalse);
    expect(layer.debugHasPicture, isFalse);
    layer.dispose();
    expect(layer.debugIsDisposed, isTrue);
    expect(layer.debugHasRaster, isFalse);
  });

  test('主题值指纹与显式 revision 让 shouldRepaint 不依赖实例引用', () {
    final warm = _warm();
    final night = _night();
    expect(pageThemeFingerprint(warm), isNot(pageThemeFingerprint(night)));
    // 新的同值实例：指纹一致（不需要重绘）；换墨色/纸色则不一致。
    expect(
        pageThemeFingerprint(warm),
        pageThemeFingerprint(
            const ReaderPreferences().apply(BookTheme.standard)));
    expect(
        pageThemeFingerprint(warm),
        isNot(pageThemeFingerprint(
            const ReaderPreferences(fontSize: 22).apply(BookTheme.standard))));

    final layout = _singleLineLayout();
    final layer = PageTextLayer(layout: layout, theme: warm);
    final view = ValueNotifier<TurnViewState>(TurnViewState.idle);
    addTearDown(view.dispose);
    const flags = DebugFlags(
        sound: false, haptic: false, ambience: false, lighting: false);

    PageTurnPainter turn(int revision) => PageTurnPainter(
        theme: warm,
        themeRevision: revision,
        flags: flags,
        current: layer,
        next: layer,
        view: view);
    expect(turn(1).shouldRepaint(turn(0)), isTrue,
        reason: '主题实例相同但代际变了也必须重绘（兜底缓存复用）');
    expect(turn(0).shouldRepaint(turn(0)), isFalse);

    SpreadPagePainter spread(int revision) => SpreadPagePainter(
        theme: warm,
        themeRevision: revision,
        flags: flags,
        current: layer,
        next: layer,
        view: view);
    expect(spread(1).shouldRepaint(spread(0)), isTrue);
    expect(spread(0).shouldRepaint(spread(0)), isFalse);

    expect(
        PaperFinish(warm, themeRevision: 1)
            .shouldRepaint(PaperFinish(warm, themeRevision: 0)),
        isTrue);
    expect(
        PaperFinish(warm, themeRevision: 0)
            .shouldRepaint(PaperFinish(warm, themeRevision: 0)),
        isFalse);
    // 纸纹切换仍单独触发 PaperFinish 重绘。
    expect(
        PaperFinish(warm, texture: PaperTexture.kraft)
            .shouldRepaint(PaperFinish(warm)),
        isTrue);
    layer.dispose();
  });

  testWidgets('音量/触感/声音/纸纹等无关偏好不换主题代际、不重建当前页图层', (tester) async {
    final container = await _pumpReader(tester);
    final before = _turn(tester);
    final revision = _revisionOf(tester, PageTurnPainter);
    final finishBefore = _finish(tester);

    final prefs = container.read(readerPreferencesProvider);
    container.read(readerPreferencesProvider.notifier).update(prefs.copyWith(
        volume: 0.2,
        ambienceVolume: 0.2,
        haptic: false,
        sound: false,
        shelfSound: false,
        texture: PaperTexture.kraft,
        motion: false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final after = _turn(tester);
    expect(_revisionOf(tester, PageTurnPainter), revision,
        reason: '不影响书页外观的偏好不应触发主题代际变化');
    expect(after.current, same(before.current));
    expect(after.theme, same(before.theme));
    expect(after.next, same(before.next));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // 纸纹是真实变化：PaperFinish 自身重绘，但页面代际不变。
    expect(_finish(tester).texture, PaperTexture.kraft);
    expect(_revisionOf(tester, PaperFinish), revision);
    expect(_finish(tester).theme, same(finishBefore.theme));

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
