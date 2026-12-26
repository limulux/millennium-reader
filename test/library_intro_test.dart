import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/features/library/library_screen.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/shelf/bookshelf.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 冷启动「打开书房」入场动画回归测试：
/// - 骨架书架：加载时先长木柜空层板、不可滚动、不摆假书；
/// - 入场节奏：木柜逐排裁切长出，书脊逐本从层板下升起；
/// - 慢加载：书架长好后停在等待态（浮尘），数据到达再从书脊立起接着播；
/// - 题字：自定义书架名最后按自身宽度从左到右显现；
/// - 减弱动态：走原来的转圈加载，不播入场。

class _TempPathProvider extends PathProviderPlatform {
  _TempPathProvider(this.root, {this.gate});
  final String root;
  final Future<void>? gate;

  @override
  Future<String?> getApplicationSupportPath() async {
    final g = gate;
    if (g != null) await g;
    return root;
  }
}

Widget _shelfHost(Widget child) => MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(body: child),
    );

/// 逐帧推进（60Hz）：入场时钟单帧步长封顶 34ms，测试跟随真实帧节奏走。
Future<void> _pumpFrames(WidgetTester tester, int ms) async {
  final frames = (ms / 16).ceil();
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

List<BookData> _sampleBooks(int count) => <BookData>[
      for (var i = 0; i < count; i++)
        BookData(
          id: 3000 + i,
          title: '测试书$i',
          author: '作者',
          totalChars: 80000,
        ),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Bookshelf 入场部件', () {
    testWidgets('加载骨架：空层板铺满视口、不可滚动、不摆假书', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final grow = AnimationController(vsync: const TestVSync(), value: 1);
      final books = AnimationController(vsync: const TestVSync(), value: 1);
      addTearDown(grow.dispose);
      addTearDown(books.dispose);

      await tester.pumpWidget(_shelfHost(Bookshelf(
        books: const <BookData>[],
        skeleton: true,
        intro: ShelfIntroMotion(grow: grow, books: books),
        onOpenBook: (_) {},
      )));

      expect(tester.takeException(), isNull);
      expect(find.byType(BookSpineTile), findsNothing);
      expect(find.byKey(const ValueKey('shelf-empty-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('shelf-empty-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('shelf-footer')), findsOneWidget);
      final list = tester.widget<ListView>(find.byType(ListView));
      expect(list.physics, isA<NeverScrollableScrollPhysics>());
      // 骨架从书架视口顶部开始铺：第一排贴顶、总高度覆盖视口。
      final listRect = tester.getRect(find.byType(ListView));
      expect(listRect.height, 760);
      expect(
        tester.getRect(find.byKey(const ValueKey('shelf-empty-0'))).top,
        moreOrLessEquals(listRect.top),
      );
    });

    testWidgets('木柜逐排长出、书脊逐本从层板下升起，落定回到槽位', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final grow = AnimationController(vsync: const TestVSync(), value: 0);
      final books = AnimationController(vsync: const TestVSync(), value: 0);
      addTearDown(grow.dispose);
      addTearDown(books.dispose);

      await tester.pumpWidget(_shelfHost(Bookshelf(
        books: _sampleBooks(3),
        intro: ShelfIntroMotion(grow: grow, books: books),
        onOpenBook: (_) {},
      )));
      expect(find.byType(BookSpineTile), findsNWidgets(3));

      // 入场起点：整排木柜被底边对齐裁切到 0 高（布局高度不变）。
      final rowFinder = find.byKey(const ValueKey('shelf-row-0'));
      final rowClip = find.ancestor(
          of: rowFinder, matching: find.byType(ClipRect));
      expect(rowClip, findsWidgets);
      final clipper = tester.widget<ClipRect>(rowClip.first).clipper;
      expect(clipper, isNotNull);
      expect(clipper!.getClip(tester.getSize(rowClip.first)).height,
          moreOrLessEquals(0, epsilon: .01));

      // 木柜长好、书还没立起：每本书被平移一个自身书高（在层板下）。
      grow.value = 1;
      await tester.pump();
      final tileFinder = find.byType(BookSpineTile).first;
      final tileHeight = tester.getSize(tileFinder).height;
      final topHidden = tester.getRect(tileFinder).top;

      // 第一本在 books 序列 .48 处落定；取 .15（约 1/3 行程）应在上升途中。
      books.value = .15;
      await tester.pump();
      final topMid = tester.getRect(tileFinder).top;
      expect(topMid, lessThan(topHidden));

      // 落定：回到槽位，位移正好等于一个书高。
      books.value = 1;
      await tester.pump();
      final topRest = tester.getRect(tileFinder).top;
      expect(topRest, lessThan(topMid));
      expect(topHidden - topRest, moreOrLessEquals(tileHeight, epsilon: 1.5));
    });
  });

  group('LibraryScreen 冷启动入场', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('paper_reader_intro_');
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
            'content': '这是一本用于测试书架入场的书。' * 15,
            'images': <Object>[],
          },
        ],
      }));
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    Future<void> pumpReader(WidgetTester tester, Widget home,
        {Size size = const Size(390, 844)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(home);
      await tester.pump();
    }

    Future<void> waitForRealBooks(WidgetTester tester) async {
      for (var i = 0; i < 80; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
        if (find.byType(BookSpineTile).evaluate().isNotEmpty) break;
      }
      expect(find.byType(BookSpineTile), findsWidgets);
    }

    Future<void> unmount(WidgetTester tester) async {
      // 让加载后的预热延时跑完，避免测试结束留下 pending timer。
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('加载慢停在书架长好：等待态浮尘 → 书到后书脊立起 → 自定义题字最后显字',
        (tester) async {
      final gate = Completer<void>();
      PathProviderPlatform.instance =
          _TempPathProvider(tempDir.path, gate: gate.future);
      SharedPreferences.setMockInitialValues(
          <String, Object>{'reader.shelf.title.v1': '我的书房'});

      await pumpReader(
        tester,
        const ProviderScope(
            child: MaterialApp(
                debugShowCheckedModeBanner: false, home: LibraryScreen())),
      );

      // 首帧：加载中 → 骨架书架（无假书脊），题字在树里但被裁切隐藏。
      expect(find.byType(BookSpineTile), findsNothing);
      expect(tester.widget<Bookshelf>(find.byType(Bookshelf)).skeleton, isTrue);
      expect(find.byKey(const ValueKey('shelf-title-reveal')), findsOneWidget);
      final initialClip = tester.widget<ClipRect>(
          find.byKey(const ValueKey('shelf-title-reveal')));
      expect(
          initialClip.clipper!
              .getClip(tester.getSize(
                  find.byKey(const ValueKey('shelf-title-reveal'))))
              .width,
          moreOrLessEquals(0, epsilon: .01));

      // 推进到书架长好之后（>450ms）但书还没到：停在等待态，浮尘出现。
      await _pumpFrames(tester, 600);
      expect(find.byKey(const ValueKey('shelf-waiting-dust')), findsOneWidget);
      expect(tester.widget<Bookshelf>(find.byType(Bookshelf)).skeleton, isTrue);
      expect(find.byKey(const ValueKey('shelf-intro-skip')), findsNothing,
          reason: '书还没到，不提供跳过入场');

      // 再等很久也保持等待态，不会把空书架自己播完。
      await tester.pump(const Duration(milliseconds: 1500));
      expect(find.byKey(const ValueKey('shelf-waiting-dust')), findsOneWidget);

      // 放行加载：真实书脊出现，待机状态解除。
      gate.complete();
      await waitForRealBooks(tester);
      expect(tester.widget<Bookshelf>(find.byType(Bookshelf)).skeleton, isFalse);
      await tester.pump();
      expect(find.byKey(const ValueKey('shelf-waiting-dust')), findsNothing);

      // 恢复后从 450ms 交界点继续逐帧播「书脊立起 → 题字显现」：
      // 题字在 850–1140ms 之间按自身宽度从左到右连续显现，逐帧采样应看到
      // 多个中间宽度（不是一两帧就跳完）。
      final textW = tester.getSize(find.text('我的书房')).width;
      expect(textW, greaterThan(0));
      const revealKey = ValueKey<String>('shelf-title-reveal');
      final widths = <double>[];
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final finder = find.byKey(revealKey);
        if (finder.evaluate().isEmpty) break;
        widths.add(tester.widget<ClipRect>(finder).clipper!
            .getClip(tester.getSize(finder)).width);
      }
      final mid = widths
          .where((w) => w > textW * .08 && w < textW * .92)
          .toList();
      expect(mid.length, greaterThanOrEqualTo(5),
          reason: '题字应逐帧连续显现，而不是几帧跳完（共采到 ${widths.length} 帧）');
      for (var i = 1; i < widths.length; i++) {
        expect(widths[i], greaterThanOrEqualTo(widths[i - 1] - .01),
            reason: '题字裁切宽度应逐帧单调递增');
      }

      // 题字 1140ms 显完，入场 1160ms 收尾：再走两帧等遮罩撤掉。
      for (var i = 0;
          i < 10 &&
              find.byKey(const ValueKey('shelf-intro-skip')).evaluate().isNotEmpty;
          i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      // 播完：题字裁切层移除、可跳过遮罩移除、自定义名称原样显示。
      expect(find.byKey(revealKey), findsNothing);
      expect(find.byKey(const ValueKey('shelf-intro-skip')), findsNothing);
      expect(find.text('我的书房'), findsOneWidget);
      expect(find.text('纸质书架'), findsNothing,
          reason: '应显示用户自定义的书架名');
      await unmount(tester);
    });

    testWidgets('数据先到但入场没播完：点屏可快进到书架', (tester) async {
      PathProviderPlatform.instance = _TempPathProvider(tempDir.path);
      await pumpReader(
        tester,
        const ProviderScope(
            child: MaterialApp(
                debugShowCheckedModeBanner: false, home: LibraryScreen())),
      );
      // 零时长 pump 下假时钟停在 0：书已加载，但入场还在最开头可跳过。
      await waitForRealBooks(tester);
      expect(find.byKey(const ValueKey('shelf-intro-skip')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('shelf-intro-skip')));
      await tester.pump();
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (find.byKey(const ValueKey('shelf-intro-skip')).evaluate().isEmpty) {
          break;
        }
      }
      expect(find.byKey(const ValueKey('shelf-intro-skip')), findsNothing);
      expect(find.byKey(const ValueKey('shelf-title-reveal')), findsNothing);
      // 书脊已经落定在书架视口里，落定后可以正常点到书。
      expect(find.byType(BookSpineTile), findsWidgets);
      final listRect = tester.getRect(find.byType(ListView));
      final tileRect = tester.getRect(find.byType(BookSpineTile).first);
      expect(tileRect.bottom, lessThanOrEqualTo(listRect.bottom + .5));
      await unmount(tester);
    });

    testWidgets('卡顿长帧不吞掉入场：单帧隔 2 秒也只前进一小步', (tester) async {
      PathProviderPlatform.instance = _TempPathProvider(tempDir.path);
      await pumpReader(
        tester,
        const ProviderScope(
            child: MaterialApp(
                debugShowCheckedModeBanner: false, home: LibraryScreen())),
      );
      await waitForRealBooks(tester);
      expect(find.byKey(const ValueKey('shelf-intro-skip')), findsOneWidget);

      // 模拟冷启动 / 首绘的一次 2 秒长卡顿帧：入场时钟单帧步长封顶 34ms，
      // 进度只走一小步，而不是直接跳到结尾（「基本就几帧」的根因）。
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const ValueKey('shelf-intro-skip')), findsOneWidget,
          reason: '长帧后入场仍在播放，不能被一次性吞掉');
      final reveal = find.byKey(const ValueKey('shelf-title-reveal'));
      expect(reveal, findsOneWidget);
      expect(
        tester
            .widget<ClipRect>(reveal)
            .clipper!
            .getClip(tester.getSize(reveal))
            .width,
        lessThan(1),
        reason: '2 秒长帧只走了 34ms，题字还没开始显现',
      );

      // 之后按正常 60Hz 帧节奏把入场走完。
      for (var i = 0; i < 140; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (find.byKey(const ValueKey('shelf-intro-skip')).evaluate().isEmpty) {
          break;
        }
      }
      expect(find.byKey(const ValueKey('shelf-intro-skip')), findsNothing);
      expect(find.byKey(const ValueKey('shelf-title-reveal')), findsNothing);
      await unmount(tester);
    });

    testWidgets('减弱动态：不播入场，沿用原来的转圈加载与直接显示', (tester) async {
      PathProviderPlatform.instance = _TempPathProvider(tempDir.path);
      await pumpReader(
        tester,
        ProviderScope(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const LibraryScreen(),
          ),
        ),
      );

      // 加载中仍是原来的居中转圈，没有骨架书架。
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(Bookshelf), findsNothing);
      expect(find.byKey(const ValueKey('shelf-title-reveal')), findsNothing);

      await waitForRealBooks(tester);
      final shelf = tester.widget<Bookshelf>(find.byType(Bookshelf));
      expect(shelf.intro, isNull, reason: '减弱动态时不给书架挂入场动画');
      expect(find.byKey(const ValueKey('shelf-intro-skip')), findsNothing);
      expect(find.byKey(const ValueKey('shelf-title-reveal')), findsNothing);
      // 不需要等动画：书脊就在最终位置。
      final listRect = tester.getRect(find.byType(ListView));
      final tileRect = tester.getRect(find.byType(BookSpineTile).first);
      expect(tileRect.bottom, lessThanOrEqualTo(listRect.bottom + .5));
      await unmount(tester);
    });
  });
}
