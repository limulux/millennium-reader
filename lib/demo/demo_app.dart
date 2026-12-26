import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../debug/debug_flags.dart';
import '../debug/debug_panel.dart';
import '../features/reader/reader_screen.dart';
import '../models/book_data.dart';
import '../perf/frame_budget.dart';
import '../render/texture_store.dart';
import '../shelf/bookshelf.dart';
import '../shelf/cover_design.dart';
import '../theme/book_theme.dart';
import '../theme/shelf_theme.dart';
import 'demo_data.dart';

/// 可直接运行的 demo：书架 → 抽出 → 阅读器全链路。
///
/// 不依赖数据库（纯内存数据），因此可以在 web 上跑。
class DemoApp extends ConsumerStatefulWidget {
  const DemoApp({super.key});

  @override
  ConsumerState<DemoApp> createState() => _DemoAppState();
}

class _DemoAppState extends ConsumerState<DemoApp> {
  final FrameBudgetMonitor _budget = FrameBudgetMonitor();
  late List<BookData> _books = DemoData.books();

  /// 真实 EPUB 测试书的章节（按书 id 缓存）；其余书走 DemoData 的示例文本。
  final Map<int, List<ChapterData>> _chapters = <int, List<ChapterData>>{};

  /// 用 navigatorKey 导航，而不是 `Navigator.of(context)`：
  /// State 的 context 在 MaterialApp **之上**，而 Navigator 在 MaterialApp 内部，
  /// 祖先链里找不到 Navigator → `Navigator.of` 返回 null → `!` 抛异常，
  /// 结果是点书永远进不了阅读器。
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    _budget.start(ref.read(debugFlagsProvider.notifier));
    // 书架页也要用质感贴图（背板木纹 / 书脊与封面的织纹），
    // 提前加载；painter 监听 TextureStore.revision，就绪后自动重绘。
    TextureStore.ensure();
    _loadEpubBook();
  }

  /// 载入真实 EPUB 测试书并放到书架最前面（失败则静默忽略）。
  Future<void> _loadEpubBook() async {
    final loaded = await DemoData.loadEpubTestBook();
    if (!mounted || loaded == null) return;
    setState(() {
      _chapters[loaded.book.id] = loaded.chapters;
      _books = <BookData>[
        loaded.book,
        for (final b in _books)
          if (b.id != loaded.book.id) b,
      ];
    });
  }

  void _openBook(BookData book) {
    final chapters = _chapters[book.id] ?? DemoData.chaptersOf(book.id);
    final nav = _navKey.currentState;
    if (nav == null) return;
    nav.push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(
          book: book,
          chapter: chapters.first,
          chapters: chapters,
          onPositionChanged: (chapterIndex, charOffset, pageIndex) {
            // demo 里只存在内存；正式工程由 ReaderLibrary.savePosition 保存
            setState(() {
              _books = <BookData>[
                for (final b in _books)
                  b.id == book.id
                      ? b.copyWith(
                          lastReadChapter: chapterIndex,
                          lastReadOffset: charOffset,
                          lastReadPage: pageIndex,
                        )
                      : b,
              ];
            });
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const theme = BookTheme.standard;
    return MaterialApp(
      title: '纸质书 · demo',
      debugShowCheckedModeBanner: false,
      navigatorKey: _navKey,
      theme: ThemeData(
        useMaterial3: true,
        extensions: const <ThemeExtension<dynamic>>[theme],
      ),
      home: _ShelfPage(
        books: _books,
        onOpenBook: _openBook,
      ),
    );
  }
}

class _ShelfPage extends ConsumerWidget {
  const _ShelfPage({required this.books, required this.onOpenBook});

  final List<BookData> books;
  final void Function(BookData) onOpenBook;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const shelfTheme = ShelfTheme.standard;
    final theme =
        Theme.of(context).extension<BookTheme>() ?? BookTheme.standard;

    return Scaffold(
      backgroundColor: shelfTheme.woodDark,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            // 顶栏
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
              child: Row(
                children: <Widget>[
                  Text(
                    '书架',
                    style: theme.titleStyle.copyWith(
                      color: theme.highlightTint,
                      fontSize: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '${books.length} 本',
                    style: TextStyle(
                      color: theme.highlightTint.withValues(alpha: 0.6),
                      fontSize: 12,
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () => DebugPanel.show(context),
                    icon: Icon(
                      Icons.tune,
                      size: 18,
                      color: theme.highlightTint.withValues(alpha: 0.8),
                    ),
                    label: Text(
                      '调试面板',
                      style: TextStyle(
                        color: theme.highlightTint.withValues(alpha: 0.8),
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Text(
              '点一本书：抽出 → 转成封面 → 进入阅读器',
              style: TextStyle(
                color: theme.highlightTint.withValues(alpha: 0.45),
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 8),

            // 书架
            Expanded(
              child: Bookshelf(
                books: books,
                onOpenBook: onOpenBook,
                shelfTheme: shelfTheme,
                coverBuilder: (book, width, height) =>
                    DemoCover(book: book, width: width, height: height),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 封面（web 没有文件系统，真封面直接读 [BookData.coverBytes]）。
///
/// - 有 `coverBytes`：原样读文件里的真封面（`BoxFit.cover` 居中裁切，
///   与烘焙缓存 `_drawCoverFit` 同一裁法），只在外圈叠一层精装书壳边，
///   不改画面主体。
/// - 无封面：统一封面（[DefaultCoverPainter]），与 `CoverBakeCache`、
///   `CoverGenerator`、3D 开书兜底封面共用 [CoverDesign] 的同一套绘制。
///
/// 用 CustomPaint 而不是 Column/Text：题名/作者缩字号、换行、避让都在画布
/// 里一次算好，300×450 的大封面与 50×70 的缩略图都能套同一套版式不溢出。
class DemoCover extends StatelessWidget {
  const DemoCover({
    super.key,
    required this.book,
    required this.width,
    required this.height,
  });

  final BookData book;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (book.coverBytes != null) {
      return SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Image.memory(
              book.coverBytes!,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              cacheWidth: 240,
            ),
            // 精装书壳包边：与烘焙缓存里 overlay 的 CoverDesign.paintCaseEdge 同源。
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: CoverCaseEdgePainter(seed: book.id),
                ),
              ),
            ),
          ],
        ),
      );
    }
    final theme =
        Theme.of(context).extension<BookTheme>() ?? BookTheme.standard;
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: DefaultCoverPainter(
          title: book.title,
          author: book.author,
          seed: book.id,
          fontFamily: theme.fontFamily,
        ),
      ),
    );
  }
}
