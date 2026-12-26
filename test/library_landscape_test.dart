import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/features/library/library_screen.dart';
import 'package:paper_book_reader/features/library/reading_deck.dart';
import 'package:paper_book_reader/shelf/bookshelf.dart';
import 'package:paper_book_reader/theme/shelf_theme.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 书架页横屏自适应回归测试。
///
/// 用户报「横屏模式比例有问题」：914×411 下顶部 header + 续读大卡 + 排序行
/// 占满高度，书架只剩一条缝、书脊被底边切掉。这里在 900×420（小号手机横屏）
/// / 1200×540（大号横屏）下断言：
///   - 没有 RenderFlex overflow（有的话 flutter_test 会直接报错）；
///   - 续读卡进入紧凑模式（总高 66dp，而不是竖屏的 124dp）；
///   - 书架区域至少能完整放进一排书（最低 k=0.85 时的一排高度）；
///   - 一排书真的完整落在书架视口内（不是被底边切掉）；
///   - 竖屏 390×844 仍走原来的尺寸（续读卡 124dp、标题 22、书架正常）。
/// 文字/按钮等仍全部存在（功能未减），紧凑模式的上下滑动切换由
/// `reading_deck_test.dart` 的 compact 用例覆盖。

class _TempPathProvider extends PathProviderPlatform {
  _TempPathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
}

/// 最低 k = 0.85 时，一排书 + 层板的高度（Bookshelf 的下限）。
const double _minRowHeight = (200.0 + 40.0 + 14.0) * 0.85;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('paper_reader_landscape_');
    PathProviderPlatform.instance = _TempPathProvider(tempDir.path);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // 仓库不内置样书：预先在临时书库里放一本测试书，让书架有真实书脊可画。
    final books = Directory('${tempDir.path}/reader_library.json.books');
    await books.create(recursive: true);
    await File('${books.path}/3001.json').writeAsString(jsonEncode(<String, Object>{
      'id': 3001,
      'title': '测试书',
      'author': '作者',
      'total': 240,
      'chapters': <Object>[
        <String, Object>{
          'title': '第一章',
          'content': '这是一本用于测试横屏书架的书。' * 15,
          'images': <Object>[],
        },
      ],
    }));
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// 设置逻辑视口、挂载 `LibraryScreen`，等真实书库读取完成
  /// （isolate + 文件 IO 要在 runAsync 里等），直到书架出现。
  Future<void> pumpLibraryAt(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        home: LibraryScreen(),
      ),
    ));

    // 先让首帧建立；再轮询等待异步 load 把 _loading 置 false、真实书脊出现
    // （加载期间是书架骨架 Bookshelf(skeleton: true)，没有 BookSpineTile）。
    await tester.pump();
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      if (find.byType(BookSpineTile).evaluate().isNotEmpty) break;
    }
    expect(find.byType(BookSpineTile), findsWidgets,
        reason: '书库里的书加载后应出现真实书脊');
    expect(find.byType(Bookshelf), findsOneWidget);
    // 等冷启动入场播完（灯亮 → 书架长出 → 书脊立起 → 题字显现，共 1160ms；
    // 入场时钟单帧步长封顶 34ms，所以按 60Hz 帧节奏逐帧走完），之后的几何
    // 断言测的是落定后的稳定布局。
    await tester.pump();
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (find.byKey(const ValueKey('shelf-intro-skip')).evaluate().isEmpty) {
        break;
      }
    }
    // 让加载后的 post-frame 预热回调至少跑起来一帧（不 await 其异步）。
    await tester.pump(const Duration(milliseconds: 50));
  }

  void expectWholeRowVisible(WidgetTester tester, String label) {
    final shelfRect = tester.getRect(find.byType(Bookshelf));
    final listRect = tester.getRect(find.byType(ListView));
    final rowFinder = find.byKey(const ValueKey<String>('shelf-row-0'));
    expect(rowFinder, findsOneWidget, reason: '$label: 第一排书架应已构建');
    final rowRect = tester.getRect(rowFinder);
    // 一排的高度不应超过书架视口。
    expect(shelfRect.height, greaterThanOrEqualTo(_minRowHeight),
        reason: '$label: 书架区 ${shelfRect.height.toStringAsFixed(1)}dp '
            '应至少放得下一排 ${_minRowHeight.toStringAsFixed(1)}dp 的书');
    // 第一排完整落在 ListView 视口里（底边不被截掉）。
    expect(rowRect.top, greaterThanOrEqualTo(listRect.top - 0.5),
        reason: '$label: 第一排顶部应在视口内');
    expect(rowRect.bottom, lessThanOrEqualTo(listRect.bottom + 0.5),
        reason: '$label: 第一排底部 ${rowRect.bottom.toStringAsFixed(1)} '
            '应不超过视口底部 ${listRect.bottom.toStringAsFixed(1)}（不能被切）');
    expect(rowRect.width, greaterThan(0));
    // 书脊 tile 也应在视口内。
    final tileRect = tester.getRect(find.byType(BookSpineTile).first);
    expect(tileRect.bottom, lessThanOrEqualTo(listRect.bottom + 0.5),
        reason: '$label: 书脊底边不能被切');
    expect(tileRect.height, greaterThan(40));
  }

  testWidgets('横屏 900×420：紧凑续读卡 + 书架完整放下一排书、无溢出',
      (tester) async {
    await pumpLibraryAt(tester, const Size(900, 420));

    expect(tester.takeException(), isNull);

    // 续读卡紧凑：总高 66（竖屏是 124）。
    expect(find.byType(ReadingDeck), findsOneWidget);
    final deck = tester.getSize(find.byType(ReadingDeck));
    expect(deck.height, 66,
        reason: '横屏续读卡应压缩到 66dp，实际 ${deck.height}');
    // 关键信息仍在：最近加入/继续阅读 标签、书名、章节。
    // （未读书的卡显示「最近加入」「N 章 · 未读」；带进度的「已读 xx%」
    // 由 reading_deck_test 的 compact 用例覆盖。）
    expect(find.textContaining('最近加入'), findsWidgets);
    expect(find.textContaining('章'), findsWidgets);
    expect(find.textContaining('未读'), findsWidgets);

    // 标题字号压到 17.5（竖屏 22）。
    final title = tester.widget<Text>(find.text('纸质书架'));
    expect(title.style?.fontSize, 17.5);

    // 无明显溢出的 Row/Column（overflow 会被 flutter_test 报错；这里再兜底）。
    expect(tester.takeException(), isNull);
    expectWholeRowVisible(tester, '900×420');

    // 排序入口仍可用（PopupMenuButton 仍在，点击能弹出排序项）。
    expect(find.byTooltip('书架排序'), findsOneWidget);
    expect(find.textContaining('按'), findsWidgets);
    // 导入功能仍在：紧凑横屏把悬浮按钮收进顶栏（避免盖住唯一一排书的书脊），
    // 不再有会挡住书脊的「导入书籍」胶囊按钮。
    expect(find.byTooltip('导入书籍'), findsOneWidget);
    expect(find.text('导入书籍'), findsNothing,
        reason: '横屏紧凑模式不显示会压住书脊的悬浮导入胶囊');

    // 清掉预热留下的定时器，避免测试结束报 pending timer。
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('横屏 1200×540：书架仍至少完整一排、无溢出', (tester) async {
    await pumpLibraryAt(tester, const Size(1200, 540));
    expect(tester.takeException(), isNull);
    expect(find.byType(ReadingDeck), findsOneWidget);
    final deck = tester.getSize(find.byType(ReadingDeck));
    expect(deck.height, 66);
    expectWholeRowVisible(tester, '1200×540');
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('竖屏 390×844 保持原样：续读卡 124、标题 22、书架正常',
      (tester) async {
    await pumpLibraryAt(tester, const Size(390, 844));
    expect(tester.takeException(), isNull);
    expect(find.byType(ReadingDeck), findsOneWidget);
    final deck = tester.getSize(find.byType(ReadingDeck));
    expect(deck.height, 124,
        reason: '竖屏续读卡应保持原来的 124dp，实际 ${deck.height}');
    final title = tester.widget<Text>(find.text('纸质书架'));
    expect(title.style?.fontSize, 22, reason: '竖屏标题字号保持 22');
    // 竖屏仍保留右下角「导入书籍」悬浮按钮。
    expect(find.text('导入书籍'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expectWholeRowVisible(tester, '390×844');
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('914×411 + 系统栏：安全区 339 显示紧凑续读卡；安全区更小时先收续读卡保整排',
      (tester) async {
    // 模拟 Android 模拟器 2400×1080 @2.625 ≈ 914×411dp：状态栏 24 + 三键导航 48。
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 48);
    addTearDown(tester.view.resetPadding);
    await pumpLibraryAt(tester, const Size(914, 411));
    expect(tester.takeException(), isNull);
    // 安全区 339 ≥ 334：紧凑续读卡仍显示。
    expect(find.byType(ReadingDeck), findsOneWidget);
    expect(tester.getSize(find.byType(ReadingDeck)).height, 66);
    expectWholeRowVisible(tester, '914×411+安全区');

    // 安全区更小（例如底部导航 72 → 安全区 315）：优先保证书架一整排，
    // 续读卡先收起；其它功能（书架/搜索/导入/排序）都还在。
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 72);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    expect(find.byType(Bookshelf), findsOneWidget);
    expect(find.byType(ReadingDeck), findsNothing,
        reason: '安全区不足时先收起续读卡，把高度让给书架整排');
    expectWholeRowVisible(tester, '914×411+更小安全区');

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  test('书架最低 k=0.85 时的一排高度与预算一致', () {
    // 与 Bookshelf.build 的 rowHeight 公式保持一致；只做常量核对。
    // rowHeight = bookHeight*k + 40*k + boardThickness*k，k 下限 0.85。
    final rowHeight = (ShelfTheme.standard.bookHeight +
            40 +
            ShelfTheme.standard.boardThickness) *
        0.85;
    expect(rowHeight, moreOrLessEquals(_minRowHeight, epsilon: 1e-9));
    // 420 测试视口无需安全区即可放下：
    // header(36+2) + deck(66+4) + 排序行(≈16~22) + 一排书(215.9) ≈ 340。
    expect(36 + 2 + 66 + 4 + 22 + rowHeight, lessThan(420));
  });
}
