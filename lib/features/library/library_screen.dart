import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../audio/audio_service.dart';
import '../../demo/demo_app.dart' show DemoCover;
import '../../demo/demo_data.dart';
import '../../debug/debug_flags.dart';
import '../../features/reader/reader_screen.dart';
import '../../features/reader/reader_preferences.dart';
import '../../layout/book_spread.dart';
import '../../library/reader_library.dart';
import '../../library/shelf_order.dart';
import '../../library/shelf_title_store.dart';
import '../../library/reading_tools.dart';
import '../../models/book_data.dart';
import '../../render/texture_store.dart';
import '../../render/book_open_transition.dart';
import '../../render/book_scene_renderer.dart';
import '../../render/shader_warmup.dart';
import '../../shelf/bookshelf.dart';
import '../../shelf/spine_painter.dart' show LibraryBackdropPainter;
import '../../theme/book_theme.dart';
import '../../theme/shelf_theme.dart';
import 'library_organizer_sheet.dart';
import 'reading_deck.dart';

part 'library_screen_widgets.dart';
part 'library_intro.dart';

/// 横屏显示紧凑续读卡所需的最小安全区高度：
/// 顶栏 36 + 排序行 ≈16 + 紧凑续读卡 66 + 最低一整排书 (200+40+14)×0.85
/// ≈ 334dp。低于它时先收起续读卡，保证书架完整露出一排（见 build 中
/// `showDeck`）；914×411 手势导航（安全区约 363）与 900×420 / 1200×540
/// 都在这条线之上，会正常显示紧凑续读卡。
const double _landscapeWithDeckMinHeight = 334;

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with TickerProviderStateMixin {
  final ReaderLibrary _library = ReaderLibrary();
  List<LibraryBook> _entries = [];
  bool _loading = true;
  bool _importing = false;
  Set<int> _archived = {};
  ShelfOrder _order = ShelfOrder.recent;
  List<int> _recent = [];
  final _orderStore = ShelfOrderStore();
  int? _openingBookId;
  final GlobalKey _latestCoverKey = GlobalKey();
  final Map<int, GlobalKey<BookSpineTileState>> _spineKeys = {};
  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  bool _searchOpen = false;
  String _query = '';
  String _shelfTitle = ShelfTitleStore.defaultTitle;

  // —— 冷启动入场（移动端 / Web；桌面与「减弱动态」走原有加载与淡入）——
  // 时间线由自己的 Ticker 逐帧推进，单帧最多走 _introMaxStepMs：真机冷启动
  // 头几帧常有字体 / 贴图 / 首绘长帧，按真实时钟跑会把整段入场一口吃掉
  // （只剩几帧），所以卡顿帧只算一小步，宁可稍慢也不跳阶段。
  static const double _introMaxStepMs = 34;
  late final _IntroTimeline _intro = _IntroTimeline();
  late final _introTicker = createTicker(_onIntroTick);
  late final AnimationController _waitDust = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );
  late final CurvedAnimation _shelfGrow = CurvedAnimation(
    parent: _intro,
    curve: const Interval(
      _introShelfStartMs / _introTotalMs,
      _introShelfEndMs / _introTotalMs,
    ),
  );
  late final CurvedAnimation _shelfBooks = CurvedAnimation(
    parent: _intro,
    curve: const Interval(
      _introGateMs / _introTotalMs,
      _introBooksEndMs / _introTotalMs,
    ),
  );
  Duration _introLastElapsed = Duration.zero;
  double _introElapsedMs = 0;
  bool _introFastForward = false;
  bool _introEnabled = false;
  bool _introConfigured = false;
  bool _introDone = false;
  bool _waitingForBooks = false;
  bool _deferredPrewarm = false;

  @override
  void dispose() {
    _introTicker.dispose();
    _shelfGrow.dispose();
    _shelfBooks.dispose();
    _intro.dispose();
    _waitDust.dispose();
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_introConfigured) return;
    _introConfigured = true;
    // 只在手机 / Web 上播放入场：桌面冷启动极快，不需要为品牌动画等 1 秒。
    final capable = kIsWeb ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final reduceMotion = MediaQuery.disableAnimationsOf(context) ||
        !ref.read(readerPreferencesProvider).motion;
    _introEnabled = capable && !reduceMotion;
    if (_introEnabled) {
      _startIntro();
    } else {
      _introDone = true;
      _intro.advance(1);
    }
  }

  /// 启动 / 续播入场 Ticker（重复调用安全）。
  void _startIntro() {
    if (!_introEnabled || _introDone || _introTicker.isActive) return;
    _introLastElapsed = Duration.zero;
    _introTicker.start();
  }

  /// 入场帧回调：按「实际帧间隔，但封顶 [_introMaxStepMs]」推进时间线。
  ///
  /// 冷启动 / 数据落地那几帧可能一次性耗时几百毫秒；若直接用真实时间，
  /// 入场会在一两帧内从 0 跳到 1（看起来只有几帧）。封顶后每个长帧只
  /// 前进两帧 60Hz 的量，卡顿过去后入场从原处继续，不跳阶段。
  void _onIntroTick(Duration elapsed) {
    if (!_introEnabled || _introDone) return;
    final dtMs = (elapsed - _introLastElapsed).inMicroseconds / 1000.0;
    _introLastElapsed = elapsed;
    var step = dtMs.clamp(0.0, _introMaxStepMs);
    if (_introFastForward) {
      // 点屏快进：按 180ms 的倍率走，但同样封顶，免得一帧直接跳完。
      step = dtMs.clamp(0.0, 60.0) * (_introTotalMs / 180);
    }
    final nextMs = _introElapsedMs + step;
    // 书架已经长好、书却还没读完：停在交界点等书，期间只飘灯下微尘。
    if (_loading) {
      final gateMs = _introGateMs.toDouble();
      if (nextMs >= gateMs) {
        _introElapsedMs = gateMs;
        _intro.advance(gateMs / _introTotalMs);
        _introTicker.stop();
        if (!_waitingForBooks) {
          _waitingForBooks = true;
          _waitDust.repeat();
          if (mounted) setState(() {});
        }
        return;
      }
    }
    if (nextMs >= _introTotalMs) {
      _introElapsedMs = _introTotalMs.toDouble();
      _intro.advance(1);
      _introTicker.stop();
      _introDone = true;
      _introFastForward = false;
      if (_waitDust.isAnimating) {
        _waitDust.stop();
        _waitDust.value = 0;
      }
      if (mounted) setState(() {});
      _afterIntroIdle();
      return;
    }
    _introElapsedMs = nextMs;
    _intro.advance(nextMs / _introTotalMs);
  }

  /// 入场播完后才开始背景预热（音效池、书影纹理、阅读分页），
  /// 不跟入场帧抢主线程和光栅。
  void _afterIntroIdle() {
    if (!_deferredPrewarm) return;
    _deferredPrewarm = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _prewarmSceneTextures();
    });
  }

  /// 入场播到一半、数据已就绪时点一下屏幕：快进到书架，不让人干等。
  void _skipIntro() {
    if (!_introEnabled || _loading || _introDone) return;
    _introFastForward = true;
    _startIntro();
  }

  void _toggleSearch() {
    _searchDebounce?.cancel();
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) {
        _query = '';
        _searchController.clear();
      }
    });
  }

  /// 输入停顿后再筛选：避免每敲一个字就重建整个木质书架。
  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 120), () {
      if (!mounted) return;
      final next = value.trim().toLowerCase();
      if (next != _query) setState(() => _query = next);
    });
  }

  void _setOrder(ShelfOrder order) {
    setState(() => _order = order);
    _orderStore
        .save(order, _recent)
        .catchError((Object e) => _message('排序保存失败'));
  }

  @override
  void initState() {
    super.initState();
    TextureStore.ensure();
    _load();
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// 点书架左上角标题：弹一张纸面输入框自定义（留空恢复默认「纸质书架」）。
  Future<void> _editShelfTitle() async {
    if (_loading) return;
    final controller = TextEditingController(text: _shelfTitle);
    final theme = _theme;
    final result = await showDialog<String>(
      context: context,
      barrierColor: const Color(0x99000000),
      builder: (context) => AlertDialog(
        backgroundColor: theme.sheet,
        surfaceTintColor: Colors.transparent,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text('书架标题',
            style: TextStyle(
                color: theme.ink,
                fontFamily: theme.fontFamily,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2)),
        content: SizedBox(
          width: 300,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('显示在书架左上角，留空恢复默认「纸质书架」',
                style: TextStyle(color: theme.inkFaint, fontSize: 12.5)),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              maxLength: ShelfTitleStore.maxChars,
              textInputAction: TextInputAction.done,
              onSubmitted: (v) => Navigator.pop(context, v),
              style: TextStyle(color: theme.ink, fontSize: 17),
              cursorColor: theme.accent,
              decoration: InputDecoration(
                hintText: ShelfTitleStore.defaultTitle,
                hintStyle:
                    TextStyle(color: theme.inkFaint.withValues(alpha: .6)),
                filled: true,
                fillColor: theme.paper,
                counterStyle:
                    TextStyle(color: theme.inkFaint, fontSize: 11),
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 12),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: theme.line)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: theme.accent, width: 1.6)),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(foregroundColor: theme.inkFaint),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(context, controller.text),
              style: TextButton.styleFrom(foregroundColor: theme.accent),
              child: const Text('保存')),
        ],
      ),
    );
    controller.dispose();
    if (result == null || !mounted) return;
    final normalized = ShelfTitleStore.normalize(result);
    try {
      await ShelfTitleStore().save(normalized);
    } catch (e) {
      debugPrint('保存书架标题失败 $e');
    }
    if (mounted) setState(() => _shelfTitle = normalized);
  }

  BookTheme get _theme =>
      Theme.of(context).extension<BookTheme>() ?? BookTheme.standard;

  Future<void> _load() async {
    try {
      await _library.load();
    } catch (e) {
      _message('本地书库读取失败：$e');
    }
    // 内置样书：首次启动自动入架，之后直接从书库读取，不必每次手动导入。
    for (final spec in ReaderLibrary.builtinBooks) {
      try {
        await _library.ensureBuiltinBook(spec);
      } catch (e) {
        debugPrint('内置样书《${spec.title}》加载失败：$e');
      }
    }
    final sample = await DemoData.loadEpubTestBook();
    Set<int> archived = {};
    try {
      archived = await ReadingToolsStore().archived();
    } catch (_) {
      _message('书架整理记录读取失败');
    }
    final (order, recent) = await _orderStore.load();
    final shelfTitle = await ShelfTitleStore().load();
    if (!mounted) return;
    if (_waitingForBooks) {
      _waitingForBooks = false;
      _waitDust.stop();
      _waitDust.value = 0;
    }
    setState(() {
      _order = order;
      _recent = recent;
      _archived = archived;
      _shelfTitle = shelfTitle;
      _entries = [
        for (final b in _library.imported)
          LibraryBook(_library.restore(b.book), b.chapters),
        if (sample != null)
          LibraryBook(_library.restore(sample.book), sample.chapters),
      ];
      _loading = false;
    });
    // 书晚于书架长好才到：从等待点继续播「书脊立起 → 题字显现」。
    if (_introEnabled && !_introDone) {
      _startIntro();
    }
    // 首屏稳定后，趁空闲把书架上最可能被点开的几本书的三维纹理烘好。
    // 入场还在播时先压后：预热（音效解码 / 贴图烘焙 / 分页）全部挪到
    // 入场播完再做，避免和入场动画抢主线程。
    if (_introEnabled && !_introDone) {
      _deferredPrewarm = true;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _prewarmSceneTextures();
      });
    }
  }

  /// 预热开书场景纹理（封面 + 扉页），串行并让出帧，不和首屏交互抢主线程。
  Future<void> _prewarmSceneTextures() async {
    // 取书 / 归架的小音效池和纹理互不依赖，趁书架空闲一起预热：
    // 第一次点书就能响，不用等阅读页里 1.75s 后才开始的翻页池预热。
    _prewarmShelfAudio();
    if (!mounted || !TextureStore.ready) {
      // 等书架贴图先就绪，再轮到书影纹理。
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    if (!mounted) return;
    final theme = ref.read(readerPreferencesProvider).apply(_theme);
    final visible =
        _entries.where((e) => !_archived.contains(e.book.id)).toList();
    if (visible.isEmpty) return;
    final ordered = <BookData>[
      ...sortShelfBooks(
          visible.map((e) => e.book), ShelfOrder.recent, _recent),
      ...sortShelfBooks(visible.map((e) => e.book), _order, _recent),
    ];
    final seen = <int>{};
    var warmed = 0;
    for (final book in ordered) {
      if (!seen.add(book.id)) continue;
      if (warmed >= 4) break;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (!mounted) return;
      try {
        await BookSceneTextures.warm(book, theme: theme);
        warmed++;
      } catch (e) {
        debugPrint('书影纹理预热失败 ${book.title}: $e');
      }
    }
    await _prewarmReaderLayout();
  }

  /// 按阅读页完全相同的尺寸与主题，提前把「最近在读」这本书的当前章节分页好。
  ///
  /// 开书动画进行到中段时阅读页会被预先挂载，如果此时才同步分页，会在
  /// 翻书过程中卡一帧；趁书架空闲分好页并写入 LayoutService 缓存，开书时
  /// 直接命中。
  Future<void> _prewarmReaderLayout() async {
    if (!mounted) return;
    final visible =
        _entries.where((e) => !_archived.contains(e.book.id)).toList();
    if (visible.isEmpty) return;
    final recentOrder =
        sortShelfBooks(visible.map((e) => e.book), ShelfOrder.recent, _recent);
    final target = visible.firstWhere((e) => e.book.id == recentOrder.first.id);
    if (target.chapters.isEmpty) return;
    final book = target.book;
    var chapterPos = target.chapters.indexWhere(
        (c) => c.index == book.lastReadChapter);
    if (chapterPos < 0) chapterPos = 0;
    final chapter = target.chapters[chapterPos];

    final padding = MediaQuery.paddingOf(context);
    final screen = MediaQuery.sizeOf(context);
    final size = Size(math.max(0, screen.width - padding.horizontal),
        math.max(0, screen.height - padding.vertical));
    if (size.isEmpty) return;
    final baseTheme = ref.read(readerPreferencesProvider).apply(_theme);
    // 与阅读页完全一致的书框、页边距与页尺寸：阅读页 LayoutBuilder 拿到的
    // 是 BookViewport 里的书框（横屏双页比视口窄），这里用同一套计算。
    final frame = bookFrameSize(size);
    final readerTheme = baseTheme.copyWith(
        pageMargin: readerPageMargin(baseTheme.pageMargin, frame));
    final flags = ref.read(debugFlagsProvider);
    final service = ref.read(layoutServiceProvider);
    final pageSize = bookPageSize(frame);
    try {
      await service.paginateCooperatively(
        bookId: book.id,
        chapterIndex: chapter.index,
        chapterTitle: chapter.title,
        content: chapter.content,
        images: chapter.images,
        pageSize: pageSize,
        theme: readerTheme,
        applyChapterTitleSpacing: flags.chapterTitleSpacing,
      );
    } catch (e) {
      debugPrint('阅读页分页预热失败 ${book.title}: $e');
    }
  }

  Future<void> _organize() async {
    final theme = _theme;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: theme.sheet,
      barrierColor: Colors.black.withValues(alpha: .42),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (_) => LibraryOrganizerSheet(
        books: _entries.map((e) => e.book).toList(),
        archived: _archived,
        onDelete: _deleteBook,
        coverBuilder: (book, width, height) =>
            DemoCover(book: book, width: width, height: height),
        // 整理即时生效：收起/放回立刻保存并刷新书架。
        onChanged: (next) async {
          await ReadingToolsStore().saveArchived(next);
          if (mounted) setState(() => _archived = next);
        },
      ),
    );
  }

  /// 永久删除：书库记录、本地文件、阅读进度与书签一并清掉。
  Future<void> _deleteBook(BookData book) async {
    await _library.deleteBook(book.id);
    if (!mounted) return;
    setState(() {
      _entries = [
        for (final e in _entries)
          if (e.book.id != book.id) e
      ];
      _archived = {..._archived}..remove(book.id);
      _recent = [
        for (final id in _recent)
          if (id != book.id) id
      ];
      if (_openingBookId == book.id) _openingBookId = null;
    });
    // 同步落盘：收起记录里的这本书与「最近阅读」顺序
    try {
      await ReadingToolsStore().saveArchived(_archived);
    } catch (_) {
      _message('书架整理保存失败');
    }
    try {
      await _orderStore.save(_order, _recent);
    } catch (_) {
      _message('排序保存失败');
    }
  }

  Future<void> _import() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final entry = await _library.pickAndImport();
      if (!mounted || entry == null) return;
      setState(() => _entries = [entry, ..._entries]);
      _message('已导入《${entry.book.title}》');
    } catch (e) {
      _message('导入失败：$e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _haptic({bool opening = false}) {
    if (!ref.read(debugFlagsProvider).haptic ||
        !ref.read(readerPreferencesProvider).haptic) {
      return;
    }
    if (opening) {
      HapticFeedback.lightImpact();
    } else {
      HapticFeedback.selectionClick();
    }
  }

  /// 第一次点书（书脊开始抽出）时的触感 + 抽书轻响。
  void _onGrab() {
    _haptic();
    _shelfSound(pull: true);
  }

  /// 抽出的书还没打开、又被点一下推回书架：触感 + 归架轻响。
  void _onPutBack() {
    _haptic();
    _shelfSound(pull: false);
  }

  /// 书架空闲时预热取书 / 归架音效：只建 4 个播放器，不碰翻页池。
  void _prewarmShelfAudio() {
    final audio = ref.read(audioServiceProvider)
      ..setVolume(ref.read(readerPreferencesProvider).volume);
    unawaited(audio
        .preloadShelf()
        .catchError((Object e) => debugPrint('书架音效预热失败 $e')));
  }

  /// 放取书（抽出）或归架（放回）的轻响。
  ///
  /// 受「阅读设置 → 声音触感 → 取书 / 归架音效」和调试总开关控制；
  /// 音量走设置里的「声音音量」，与翻页 / 合书 / 环境音统一。
  void _shelfSound({required bool pull}) {
    final prefs = ref.read(readerPreferencesProvider);
    final flags = ref.read(debugFlagsProvider);
    if (!flags.sound || !prefs.shelfSound) return;
    final audio = ref.read(audioServiceProvider)..setVolume(prefs.volume);
    unawaited((pull ? audio.onBookPull(flags) : audio.onBookShelve(flags))
        .catchError((Object e) => debugPrint('书架音效播放失败 $e')));
  }

  /// 封面翻开的轻响（开书动画到 .48 时）。和翻页 / 取书的声音分开：
  /// 取书是抽出书本的闷响，翻开封面是短促的 "fwump"。
  void _shelfOpenSound() {
    final prefs = ref.read(readerPreferencesProvider);
    final flags = ref.read(debugFlagsProvider);
    if (!flags.sound || !prefs.shelfSound) return;
    final audio = ref.read(audioServiceProvider)..setVolume(prefs.volume);
    unawaited(audio.onBookOpen(flags)
        .catchError((Object e) => debugPrint('开书音效播放失败 $e')));
  }

  void _openLatest(BookData book) {
    final box = _latestCoverKey.currentContext?.findRenderObject();
    Rect? source;
    if (box is RenderBox && box.hasSize) {
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.isFinite && !rect.isEmpty) source = rect;
    }
    _haptic();
    _shelfSound(pull: true);
    _open(book, source);
  }

  GlobalKey<BookSpineTileState> _spineKeyFor(int bookId) =>
      _spineKeys.putIfAbsent(bookId, () => GlobalKey<BookSpineTileState>());

  /// 书脊在屏幕上的位置；书被搜索过滤或滚出屏幕时返回 null。
  Rect? _spineBounds(int bookId) {
    final box = _spineKeys[bookId]?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    if (!rect.isFinite || rect.isEmpty) return null;
    final view = MediaQuery.sizeOf(context);
    return rect.overlaps(Rect.fromLTWH(0, 0, view.width, view.height))
        ? rect
        : null;
  }

  void _open(BookData book, [Rect? source]) {
    if (_openingBookId != null) return;
    final entry = _entries.firstWhere((e) => e.book.id == book.id);
    if (entry.chapters.isEmpty) {
      _message('这本书没有可阅读的章节');
      return;
    }
    // 合书返回时的落点：书架上的书脊位置（不在视口内则退回打开位置）。
    final closeTarget = _spineBounds(book.id);
    // 从续读卡等不经过抽书动画的入口开书时，也让书架槽位先空出来：
    // 关书动画期间三维书本飞回的位置不会和静态书脊重叠。
    _spineKeys[book.id]?.currentState?.holdForOpen();
    setState(() {
      _recent = [book.id, ..._recent.where((id) => id != book.id)];
    });
    _orderStore
        .save(_order, _recent)
        .catchError((Object e) => _message("排序保存失败"));
    final reader = ReaderScreen(
      book: book,
      useRouteClose: true,
      chapter: entry.chapters.first,
      chapters: entry.chapters,
      onPositionChanged: (chapter, offset, page) {
        final index = _entries.indexWhere((e) => e.book.id == book.id);
        if (!mounted || index < 0) return;
        final old = _entries[index];
        _entries[index] = LibraryBook(
            old.book.copyWith(
              hasReadingProgress: true,
              lastReadChapter: chapter,
              lastReadOffset: offset,
              lastReadPage: page,
            ),
            old.chapters);
        _library
            .savePosition(book.id, chapter, offset, page)
            .catchError((Object e) => _message('进度保存失败：$e'));
      },
    );
    final reduceMotion = MediaQuery.disableAnimationsOf(context) ||
        !ref.read(readerPreferencesProvider).motion;
    final withOpenTransition = !reduceMotion && source != null;
    final route = reduceMotion
        ? PageRouteBuilder<void>(
            pageBuilder: (_, __, ___) => reader,
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero)
        : source == null
            ? MaterialPageRoute<void>(builder: (_) => reader)
            : PageRouteBuilder<void>(
                opaque: false,
                transitionDuration: const Duration(milliseconds: 1150),
                reverseTransitionDuration: const Duration(milliseconds: 850),
                pageBuilder: (_, __, ___) => reader,
                transitionsBuilder: (context, animation, secondary, child) =>
                    BookOpenTransition(
                  animation: animation,
                  source: source,
                  returnTarget: closeTarget,
                  book: book,
                  theme: ref.read(readerPreferencesProvider).apply(
                      Theme.of(context).extension<BookTheme>() ??
                          BookTheme.standard),
                  onOpenHaptic: () {
                    _haptic(opening: true);
                    _shelfOpenSound();
                  },
                  cover: BookCoverView(
                    book: book,
                    width: source.width,
                    height: source.height,
                    rotation: 1,
                    coverBuilder: (book, width, height) =>
                        DemoCover(book: book, width: width, height: height),
                  ),
                  child: child,
                ),
              );
    setState(() => _openingBookId = book.id);
    final navigator = Navigator.of(context);
    // 路由完全关闭（合书动画结束）后才把书放回书架：三维书本飞回空槽位
    // 落定的同一刻书脊出现并回弹；同时立刻解除开书锁，返回后的下一次点击
    // 一定能播放完整的开书动画。
    route.completed.whenComplete(() {
      if (!mounted) return;
      try {
        _spineKeys[book.id]
            ?.currentState
            ?.settleBack(animate: !reduceMotion);
      } catch (e) {
        debugPrint('书脊落位动画失败 $e');
      }
      // 书脊落回书架的同一刻：放一声归架轻响。
      _shelfSound(pull: false);
      setState(() => _openingBookId = null);
    });
    try {
      navigator.push(route);
      // 没有封面展开动画的入口（直接路由 / 关闭动效）：开书瞬间补一声翻开轻响。
      if (!withOpenTransition) _shelfOpenSound();
    } catch (e) {
      _spineKeys[book.id]?.currentState?.settleBack(animate: false);
      setState(() => _openingBookId = null);
      _message('打开书籍失败：$e');
    }
  }

  /// 按字符偏移估算全书进度（与阅读器内计算口径一致）。
  double _progressOf(LibraryBook entry) {
    final book = entry.book;
    if (!book.hasReadingProgress) return 0;
    return estimateReadingProgress(entry.chapters,
        chapterIndex: book.lastReadChapter, offset: book.lastReadOffset);
  }

  @override
  Widget build(BuildContext context) {
    const shelf = ShelfTheme.standard;
    final theme = _theme;
    final foreground = theme.highlightTint;
    final introEnabled = _introEnabled;
    final introActive = introEnabled && !_introDone;
    final shelfMotion = introEnabled
        ? ShelfIntroMotion(grow: _shelfGrow, books: _shelfBooks)
        : null;

    // 入场小工具：非入场模式（桌面 / 减弱动态）直接返回原样。
    Widget reveal(
      Widget child, {
      required int startMs,
      required int endMs,
      Offset offset = const Offset(0, 10),
      double scaleFrom = 1.0,
    }) =>
        introEnabled
            ? _ShelfIntroReveal(
                animation: _intro,
                startMs: startMs,
                endMs: endMs,
                offset: offset,
                scaleFrom: scaleFrom,
                child: child,
              )
            : child;

    // 横屏宽屏（手机横屏 914×411、900×420、1200×540 等）：顶部 chrome 压缩，
    // 把高度让给书架，保证至少能完整露出一排书。竖屏（如 390×844）走原有
    // 参数，一个像素都不变。
    final screenSize = MediaQuery.sizeOf(context);
    final compact = screenSize.width > screenSize.height * 1.2;
    // 横屏很矮时（411dp 屏 + 三键导航 / 分屏）优先保证书架完整露出一排：
    // 安全区可用高度放得下「header + 排序行 + 紧凑续读卡 + 一整排书」才
    // 显示续读卡；放不下就先收起来（书架、搜索、导入、排序都还在，点书脊
    // 一样能开书——不丢任何功能，只是少一个「继续阅读」快捷入口）。
    // 900×420 / 1200×540 与 914×411（手势导航）都会显示紧凑续读卡。
    final safeHeight =
        screenSize.height - MediaQuery.paddingOf(context).vertical;
    final visible =
        _entries.where((e) => !_archived.contains(e.book.id)).toList();
    final ordered = sortShelfBooks(visible.map((e) => e.book), _order, _recent)
        .where((book) =>
            _query.isEmpty ||
            '${book.title} ${book.author}'.toLowerCase().contains(_query))
        .toList();
    final recentBooks =
        sortShelfBooks(visible.map((e) => e.book), ShelfOrder.recent, _recent);
    // 按 id 建一次索引：原来对每本最近读的书都 visible.firstWhere 一遍
    // （O(n²)），书多时每次 build / 搜索重建都会白扫很多遍。
    final visibleById = <int, LibraryBook>{
      for (final entry in visible) entry.book.id: entry,
    };
    final latest =
        recentBooks.isEmpty ? null : visibleById[recentBooks.first.id];
    // 是否显示续读卡：竖屏/正常高度横屏显示；横屏很矮或正在搜索时收起，
    // 把高度让给书架，保证完整露出一排（见上方 safeHeight 注释）。
    final showDeck = latest != null &&
        _query.isEmpty &&
        (!compact || (!_searchOpen && safeHeight >= _landscapeWithDeckMinHeight));
    // 卡片堆叠顺序：所有在架的书按最近阅读排（读过在前，未读在后）。
    final deckItems = <LibraryBook>[
      for (final b in recentBooks)
        if (visibleById[b.id] != null) visibleById[b.id]!,
    ];
    // 「最后读的那本」的丝带书签：优先用最近阅读列表首项；如果旧记录
    // 指向已删除/重新导入前的 id（或最近列表为空），退回到「继续阅读」卡
    // 那本有进度的书，丝带标签不会丢。
    final lastOpenedId = _recent.isNotEmpty &&
            visibleById.containsKey(_recent.first)
        ? _recent.first
        : (latest != null && latest.book.hasReadingProgress
            ? latest.book.id
            : null);
    final emptyShelf = ordered.isEmpty && _query.isEmpty;
    final allHidden = visible.isEmpty && _entries.isNotEmpty && _query.isEmpty;
    final showFab = !_loading && !emptyShelf;

    final Widget titleText = Text(_shelfTitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.titleStyle.copyWith(
          color: const Color(0xFFF3E4C8),
          fontSize: compact ? 17.5 : 22,
          letterSpacing: compact ? 1.8 : 2.2,
          shadows: const <Shadow>[
            Shadow(color: Color(0x99FFB45E), blurRadius: 18),
          ],
        ));
    final Widget titleEditIcon = Icon(Icons.edit_outlined,
        size: compact ? 13 : 15,
        color: const Color(0xFFE8D6BA).withValues(alpha: .45));

    final Widget emptyShelfWidget = _EmptyShelf(
      query: _query,
      allHidden: allHidden,
      theme: theme,
      foreground: foreground,
      onImport: _importing ? null : _import,
      onOrganize: _loading || _entries.isEmpty ? null : _organize,
    );
    final Widget bookshelfWidget = Bookshelf(
      books: [
        for (final book in ordered)
          book.copyWith(isLastOpened: book.id == lastOpenedId)
      ],
      onOpenBook: _open,
      onOpenFromShelf: _open,
      onGrab: _onGrab,
      onPutBack: _onPutBack,
      spineKeys: {
        for (final book in ordered) book.id: _spineKeyFor(book.id),
      },
      coverBuilder: (book, width, height) =>
          DemoCover(book: book, width: width, height: height),
      intro: shelfMotion,
    );

    final Widget shelfColumn = Column(
      children: [
        // 顶栏：只留题头与两个图标入口
        Padding(
          padding: compact
              ? const EdgeInsets.fromLTRB(16, 0, 4, 0)
              : const EdgeInsets.fromLTRB(20, 12, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Tooltip(
                  message: '点按自定义书架标题',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _editShelfTitle,
                    child: Row(children: [
                      Flexible(
                        child: introEnabled
                            ? _ShelfTitleReveal(
                                animation: _intro, child: titleText)
                            : titleText,
                      ),
                      SizedBox(width: compact ? 6 : 8),
                      reveal(
                        titleEditIcon,
                        startMs: _introTitleEndMs - 150,
                        endMs: _introTitleEndMs,
                        offset: Offset.zero,
                      ),
                    ]),
                  ),
                ),
              ),
              reveal(
                IconButton(
                    tooltip: _searchOpen ? '关闭搜索' : '搜索书架',
                    onPressed: _toggleSearch,
                    style: compact ? _compactIconButtonStyle : null,
                    icon: Icon(_searchOpen ? Icons.close : Icons.search,
                        size: compact ? 20 : 24,
                        color:
                            const Color(0xFFE8D6BA).withValues(alpha: .88))),
                startMs: _introIconsStartMs,
                endMs: _introIconsEndMs,
                offset: Offset.zero,
                scaleFrom: .9,
              ),
              reveal(
                IconButton(
                    tooltip: '整理书架',
                    onPressed:
                        _loading || _entries.isEmpty ? null : _organize,
                    style: compact ? _compactIconButtonStyle : null,
                    icon: Icon(Icons.inventory_2_outlined,
                        size: compact ? 20 : 24,
                        color:
                            const Color(0xFFE8D6BA).withValues(alpha: .88))),
                startMs: _introIconsStartMs,
                endMs: _introIconsEndMs,
                offset: Offset.zero,
                scaleFrom: .9,
              ),
              // 横屏紧凑模式：书架只有一排高，右下角的导入悬浮按钮会
              // 盖住书脊；把导入收进顶栏（同样可点、同样显示进度），
              // 竖屏仍保留原来的悬浮按钮。
              if (compact && showFab)
                reveal(
                  IconButton(
                      tooltip: '导入书籍',
                      onPressed: _importing ? null : _import,
                      style: _compactIconButtonStyle,
                      icon: _importing
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: const Color(0xFFE8D6BA)
                                      .withValues(alpha: .88)))
                          : Icon(Icons.add_rounded,
                              size: 20,
                              color: const Color(0xFFE8D6BA)
                                  .withValues(alpha: .88))),
                  startMs: _introIconsStartMs,
                  endMs: _introIconsEndMs,
                  offset: Offset.zero,
                  scaleFrom: .9,
                ),
            ],
          ),
        ),
        if (_searchOpen)
          Padding(
            padding: compact
                ? const EdgeInsets.fromLTRB(16, 2, 16, 4)
                : const EdgeInsets.fromLTRB(20, 6, 20, 8),
            child: TextField(
              controller: _searchController,
              autofocus: true,
              style: TextStyle(color: foreground, fontSize: 14.5),
              cursorColor: foreground,
              decoration: InputDecoration(
                hintText: '搜索书名或作者',
                hintStyle: TextStyle(
                    color: foreground.withValues(alpha: .45), fontSize: 13.5),
                prefixIcon: Icon(Icons.search,
                    color: foreground.withValues(alpha: .55), size: 19),
                filled: true,
                fillColor: Colors.white.withValues(alpha: .08),
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                    vertical: compact ? 8 : 12),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide:
                        BorderSide(color: Colors.white.withValues(alpha: .2))),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                        color: foreground.withValues(alpha: .55))),
              ),
              onChanged: _onSearchChanged,
            ),
          ),
        // 加载期间先占住续读卡的位置：书架长好后卡片在同一位置淡入，
        // 书架不会因为卡片插入而上下跳。
        if (introEnabled && _loading)
          Padding(
            padding: compact
                ? const EdgeInsets.fromLTRB(16, 0, 16, 0)
                : const EdgeInsets.fromLTRB(20, 6, 20, 8),
            child: SizedBox(
              height: compact ? 66 : ReadingDeck.portraitDeckHeight,
              width: double.infinity,
            ),
          ),
        // 横屏搜索时暂隐续读卡，给搜索框 + 过滤结果留出整排书架高度；
        // 关闭搜索后立即恢复（竖屏仍与原来一样，搜索时也显示续读卡）。
        if (showDeck)
          Padding(
            padding: compact
                ? const EdgeInsets.fromLTRB(16, 0, 16, 0)
                : const EdgeInsets.fromLTRB(20, 6, 20, 8),
            child: reveal(
              ReadingDeck(
                compact: compact,
                items: deckItems,
                progressOf: _progressOf,
                onOpen: (entry) => _openLatest(entry.book),
                coverKey: _latestCoverKey,
                openingBookId: _openingBookId,
                // 预热层藏在最前一张卡的封面下面：照着真实尺寸画一遍
                // 三维书，让 drawVertices 程序在书架静止时就编译好。
                coverWarmup: ShaderWarmup(
                  book: latest.book,
                  theme: ref.read(readerPreferencesProvider).apply(theme),
                ),
              ),
              startMs: _introDeckStartMs,
              endMs: _introDeckEndMs,
              offset: const Offset(0, -10),
            ),
          ),
        reveal(
          Padding(
            padding: compact
                ? const EdgeInsets.fromLTRB(16, 0, 6, 0)
                : const EdgeInsets.fromLTRB(20, 4, 14, 2),
            child: Row(children: [
              Expanded(
                  child: Text('全部书籍 · ${ordered.length}',
                      style: TextStyle(
                          color: const Color(0xFFD8C2A2).withValues(alpha: .88),
                          fontSize: compact ? 11.5 : 12.5,
                          height: compact ? 1.0 : null,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.4))),
              PopupMenuButton<ShelfOrder>(
                tooltip: '书架排序',
                initialValue: _order,
                onSelected: _setOrder,
                color: theme.sheet,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                itemBuilder: (_) => [
                  for (final order in ShelfOrder.values)
                    CheckedPopupMenuItem(
                        value: order,
                        checked: order == _order,
                        child: Text(order.label,
                            style: TextStyle(
                                color: order == _order
                                    ? theme.accent
                                    : theme.ink,
                                fontSize: 13.5,
                                fontWeight: order == _order
                                    ? FontWeight.w600
                                    : FontWeight.w400))),
                ],
                child: Padding(
                    padding: compact
                        ? const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2)
                        : const EdgeInsets.all(8),
                    child: Text('按${_order.label}排序 ▾',
                        style: TextStyle(
                            color:
                                const Color(0xFFBFA582).withValues(alpha: .9),
                            fontSize: compact ? 11.5 : 12.5,
                            height: compact ? 1.0 : null))),
              ),
            ]),
          ),
          startMs: _introSortStartMs,
          endMs: _introSortEndMs,
          offset: const Offset(0, 8),
        ),
        Expanded(
          child: introEnabled
              ? (_loading
                  ? Bookshelf(
                      books: const <BookData>[],
                      skeleton: true,
                      intro: shelfMotion,
                      onOpenBook: (_) {},
                    )
                  : ordered.isEmpty
                      ? reveal(emptyShelfWidget,
                          startMs: _introDeckStartMs,
                          endMs: _introSortEndMs)
                      : bookshelfWidget)
              : (_loading
                  ? Center(
                      child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: foreground.withValues(alpha: .7))))
                  : ordered.isEmpty
                      ? emptyShelfWidget
                      : bookshelfWidget),
        ),
      ],
    );

    return Scaffold(
      backgroundColor: shelf.woodWall,
      body: SafeArea(
        child: Stack(children: [
          // 夜里的书房墙面：暖棕墙 + 左上角一盏台灯 + 暗角。整幅静态画一次
          // 缓存成图层，不在入场里逐帧重画（整屏渐变 + 肌理很贵）。
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: LibraryBackdropPainter(shelfTheme: shelf),
              ),
            ),
          ),
          // 入场开场「台灯渐亮」：整幅上面盖一层纯色木墙（与原生启动页同色），
          // 透明度随 light 从 1→0 淡出——纯色 alpha 混合极便宜，等价于把背景
          // 各项按 light 淡入（结果 = light·场景 + (1-light)·woodWall）。
          if (introEnabled)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _intro,
                  builder: (context, _) {
                    final light = Curves.easeOutCubic.transform(
                        _introPhase(_intro.value, 0, _introLightEndMs));
                    if (light >= 1) return const SizedBox.shrink();
                    return ColoredBox(
                      color: shelf.woodWall.withValues(alpha: 1 - light),
                    );
                  },
                ),
              ),
            ),
          // 非入场模式保留原来的整屏淡入上浮；入场模式各部分各自入画。
          if (!introEnabled)
            TweenAnimationBuilder<double>(
              key: ValueKey(_loading ? 'shelf-loading' : 'shelf-ready'),
              tween: Tween<double>(begin: 0, end: 1),
              duration: const Duration(milliseconds: 460),
              curve: Curves.easeOutCubic,
              builder: (context, t, child) => Opacity(
                opacity: t,
                child: Transform.translate(
                    offset: Offset(0, 12 * (1 - t)), child: child),
              ),
              child: shelfColumn,
            ),
          if (introEnabled)
            IgnorePointer(ignoring: introActive, child: shelfColumn),
          // 加载慢于书架生长时：台灯下浮尘，只在等待期间存在。
          if (introEnabled && _waitingForBooks)
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    key: const ValueKey<String>('shelf-waiting-dust'),
                    painter: _WaitingDustPainter(
                        animation: _waitDust, shelfTheme: shelf),
                  ),
                ),
              ),
            ),
          if (showFab && !compact)
            Positioned(
              right: 20,
              bottom: 20,
              child: reveal(
                _ImportButton(
                  theme: theme,
                  importing: _importing,
                  onTap: _importing ? null : _import,
                ),
                startMs: _introFabStartMs,
                endMs: _introFabEndMs,
                offset: const Offset(0, 10),
                scaleFrom: .92,
              ),
            ),
          // 搜索过滤时续读卡不显示，这里保留一枚 1×1 的兜底预热。
          if (!_loading && latest != null && _query.isNotEmpty)
            Positioned(
              right: 0,
              bottom: 0,
              width: 1,
              height: 1,
              child: ShaderWarmup(
                  book: latest.book,
                  theme: ref.read(readerPreferencesProvider).apply(theme)),
            ),
          // 入场播到一半且数据已就绪：点一下快进到书架。
          if (introActive && !_loading)
            Positioned.fill(
              child: GestureDetector(
                key: const ValueKey<String>('shelf-intro-skip'),
                behavior: HitTestBehavior.opaque,
                onTap: _skipIntro,
                child: const SizedBox.expand(),
              ),
            ),
        ]),
      ),
    );
  }
}
