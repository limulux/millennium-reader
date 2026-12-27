import '../../physics/page_turn_physics.dart' show TurnPhase;
import 'package:flutter/gestures.dart'
    show DragStartBehavior, PointerScrollEvent, PointerSignalEvent;
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../audio/audio_service.dart';
import '../../debug/debug_flags.dart';
import '../../layout/layout_cache.dart';
import '../../layout/book_spread.dart';
import '../../render/spread_page_painter.dart';
import '../../layout/layout_types.dart';
import '../../lighting/ambient_light_overlay.dart';
import '../../library/reading_tools.dart';
import '../../models/book_data.dart';
import '../../render/book_close_transition.dart';
import '../../render/image_decode_size.dart';
import '../../render/page_text_layer.dart';
import '../../render/page_theme_fingerprint.dart';
import '../../render/paper_finish.dart';
import '../../render/book_viewport.dart';
import '../../render/texture_store.dart';
import '../../render/page_turn_controller.dart';
import '../../render/page_turn_painter.dart';
import '../../theme/book_theme.dart';
import 'image_viewer.dart';
import 'reader_preferences.dart';
import 'reader_settings_sheet.dart';
import 'reader_panel.dart';
import 'reader_index_sheet.dart';
import 'reader_navigation_sheets.dart';
import 'reader_ui.dart';
import '../listen/listen_screen.dart';

part 'reader_control_bars.dart';

final layoutServiceProvider = Provider<LayoutService>((ref) => LayoutService());

/// 阅读器：把分页、翻页、光影、声音装配到一起。
///
/// 这一层只做装配，不含任何版式或物理逻辑。
class ReaderScreen extends ConsumerStatefulWidget {
  const ReaderScreen({
    super.key,
    required this.book,
    required this.chapter,
    this.chapters,
    this.onPositionChanged,
    this.useRouteClose = false,
  });

  final BookData book;
  final ChapterData chapter;
  final List<ChapterData>? chapters;
  final bool useRouteClose;

  /// 阅读位置变化（章节序号、字符偏移、页码）。
  /// 上层负责持久化 —— 阅读器本身不碰数据库。
  final void Function(int chapterIndex, int charOffset, int pageIndex)?
      onPositionChanged;

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final PageTurnController _turn;
  final GlobalKey<BookCloseTransitionState> _closeKey =
      GlobalKey<BookCloseTransitionState>();

  List<PageLayout> _pages = const <PageLayout>[];
  int _pageIndex = 0;
  int _charOffset = 0;
  int _chapterPosition = 0;
  late final List<ChapterData> _chapters;
  String _signature = '';
  bool _layersDirty = false;
  String _layerStyle = '';
  String _layerThemeKey = '';
  String? _pendingLayout;
  String? _failedLayout;
  bool _layoutPending = false;
  final Set<String> _prefetching = {};

  PageTextLayer? _currentLayer;
  PageTextLayer? _nextLayer;
  PageTextLayer? _previousLayer;
  final Map<String, ui.Image> _images = <String, ui.Image>{};
  final Set<String> _failedImages = <String>{};
  bool _imagesDecoding = false;
  bool _imagesScheduled = false;
  Timer? _rasterTimer;
  bool _rasterStarted = false;

  DateTime _lastDragAt = DateTime.now();
  double _plainDrag = 0;
  double _plainDragY = 0;
  Offset? _dragOrigin;
  bool _dragActive = false;
  bool _landscapeLocked = false;
  bool _chromeVisible = true;
  Timer? _audioTimer;

  /// 已经点了退出 / 系统返回：防止 PopScope 与合书回调互相递归，也防止
  /// 在途的音频预热在退出后又把环境音拉起来。
  bool _leaving = false;
  late final List<int> _chapterStarts;

  /// Android 原生层「音量键翻页」的 MethodChannel。原生用 dispatchKeyEvent
  /// 吞掉音量键（这样系统音量条不会同时弹出）后，通过它把 down/up 转给阅读页。
  static const MethodChannel _volumeKeyChannel =
      MethodChannel('paper_book_reader/volume_keys');

  /// 已下发给原生的「是否拦截音量键」状态；null = 还没发过。
  /// 只有「阅读页是最上层路由 + 音量键翻页开启 + 没在退出」时才让原生拦截。
  bool? _nativeVolumeKeyGate;

  /// 最近一次来自原生的音量键事件时间。Android 原生拦截生效时 FlutterView
  /// 收不到该事件；若极端情况下两路都到，用它去重，避免一次按键翻两页。
  DateTime? _lastNativeVolumeKeyAt;

  // 桌面鼠标滚轮翻页：滚轮/触控板会连续发多个小事件，累计到阈值才翻页，
  // 并用短冷却避免一次轻拨连翻多页。
  double _wheelAccum = 0;
  Timer? _wheelResetTimer;
  Timer? _wheelCooldownTimer;

  // 主题缓存：BookTheme 没有值相等，重建时若每次生成新实例，
  // 翻页绘制器与纸面光影（全屏纹理着色器）会被判定为「变了」而重绘。
  // 但「输入没变」不能用 prefs 引用判断：实例被复用而 tone 变了时，
  // _themeBase 不会重算，整页就一直停在旧纸色，翻页重建图层后才刷新。
  // 这里输入按值 key（根主题引用 + 字号/行距/纸色），输出按值指纹判断。
  String? _themeInputKey;
  String _themeFingerprint = '';

  /// 主题视觉代际：纸色/墨色/版式等画面主题真的变了才 +1。
  /// 传给绘制器与 RepaintBoundary 的 Key，作为「必须重绘」的硬信号。
  int _themeRevision = 0;
  BookTheme? _themeBase;
  Size? _frameSize;
  String _frameFingerprint = '';
  BookTheme? _frameTheme;

  double get _bookProgress {
    if (_pages.isEmpty) return 0;
    final total = _chapterStarts.last;
    if (total <= 0) return 0;
    final position = _chapterPosition.clamp(0, _chapterStarts.length - 2);
    final page = _pageIndex.clamp(0, _pages.length - 1);
    return ((_chapterStarts[position] + _pages[page].startOffset) / total)
        .clamp(0.0, 1.0);
  }

  void _toggleOrientation() {
    setState(() => _landscapeLocked = !_landscapeLocked);
    SystemChrome.setPreferredOrientations(_landscapeLocked
        ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
        : []);
  }

  bool _canTurn(int direction) => direction < 0
      ? _pageIndex > 0 || _chapterPosition > 0
      : _pageIndex < _pages.length - 1 ||
          _chapterPosition < _chapters.length - 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 硬件音量键翻页：全局按键回调（见 _onHardwareKey）。
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
    // Android 原生 dispatchKeyEvent 拦截到音量键后，经这里转给阅读页。
    _volumeKeyChannel.setMethodCallHandler(_onNativeVolumeKey);
    TextureStore.ensure();
    _chapters = widget.chapters?.isNotEmpty == true
        ? widget.chapters!
        : <ChapterData>[widget.chapter];
    _chapterStarts = [0];
    for (final chapter in _chapters) {
      _chapterStarts
          .add(_chapterStarts.last + math.max(1, chapter.content.length));
    }
    _chapterPosition = _chapters.indexWhere(
      (c) => c.index == widget.book.lastReadChapter,
    );
    if (_chapterPosition < 0) _chapterPosition = 0;
    _charOffset =
        _chapters[_chapterPosition].index == widget.book.lastReadChapter
            ? widget.book.lastReadOffset
            : 0;

    _turn = PageTurnController(
      vsync: this,
      bookId: widget.book.id,
      onTurnStart: (direction) {
        final flags = _effectiveFlags();
        final prefs = ref.read(readerPreferencesProvider);
        final audio = ref.read(audioServiceProvider)
          ..setVolume(prefs.volume)
          ..setAmbienceVolume(prefs.ambienceVolume);
        audio.onTurnStart(flags, direction);
      },
      onTurnProgress: (progress) {
        final flags = _effectiveFlags();
        ref.read(audioServiceProvider).onTurnProgress(flags, progress);
      },
      onTurnEnd: (committed, direction) {
        final flags = _effectiveFlags();
        ref.read(audioServiceProvider).onTurnEnd(
              flags,
              committed: committed,
              speedFactor: _turn.state.velocity.abs() / 4.0,
            );
      },
      onPageCommitted: (direction) {
        _commitTurn(direction);
      },
    );

    // 声音初始化要逐个创建播放器、加载采样，在浏览器里是实打实的主线程
    // 开销。不放在开书动画期间：等书本落定、页面静止一会儿后再悄悄预热。
    _audioTimer = Timer(const Duration(milliseconds: 1750), _warmUpAudio);
  }

  /// 页面静止后预热翻页采样；若此时路由已不在最上层（例如又打开了浮层
  /// 或已退出），就等下一次进入阅读器时再说。
  void _warmUpAudio() {
    if (!mounted || _leaving) return;
    final prefs = ref.read(readerPreferencesProvider);
    final audio = ref.read(audioServiceProvider)
      ..setAmbienceScene(prefs.ambienceScene)
      ..setVolume(prefs.volume)
      ..setAmbienceVolume(prefs.ambienceVolume);
    final flags = _effectiveFlags();
    if (!flags.sound && !flags.ambience) return;
    audio.init().then((_) async {
      if (!mounted || _leaving || !_effectiveFlags().ambience) return;
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) return;
      await audio.enterReader(flags);
    }).catchError((Object e) => debugPrint('声音初始化失败 $e'));
  }

  /// App 切后台 / 回前台：环境音跟随生命周期（后台静默，回前台继续）。
  ///
  /// 以前 `AudioService.onLifecycle` 根本没人调用：切后台环境音不静音、
  /// 回来之后播放器被系统暂停却没人 resume → 要开关一次环境音才响。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted || _leaving) return;
    try {
      unawaited(ref
          .read(audioServiceProvider)
          .onLifecycle(state, _effectiveFlags())
          .catchError((Object e) {
        debugPrint('环境音生命周期切换失败 $e');
      }));
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _volumeKeyChannel.setMethodCallHandler(null);
    // 离开阅读页就交还系统默认音量键（不等下一次 build）。
    _syncNativeVolumeKeyGate(false);
    _wheelResetTimer?.cancel();
    _wheelCooldownTimer?.cancel();
    _audioTimer?.cancel();
    _rasterTimer?.cancel();
    if (_landscapeLocked) SystemChrome.setPreferredOrientations([]);
    _turn.dispose();
    _currentLayer?.dispose();
    _nextLayer?.dispose();
    _previousLayer?.dispose();
    for (final image in _images.values) {
      image.dispose();
    }
    // 不论从哪条路离开阅读页（顶部返回 / 系统返回 / 路由被直接弹出），
    // 环境音都必须停：退出时先淡出，读取页销毁时兜底。
    try {
      unawaited(
          ref.read(audioServiceProvider).stopAmbience().catchError((Object e) {
        debugPrint('停止环境音失败 $e');
      }));
    } catch (_) {}
    super.dispose();
  }

  ChapterData get _chapter => _chapters[_chapterPosition];

  DebugFlags _effectiveFlags() {
    final flags = ref.read(debugFlagsProvider);
    final prefs = ref.read(readerPreferencesProvider);
    return flags.copyWith(
      sound: flags.sound && prefs.sound,
      haptic: flags.haptic && prefs.haptic,
      ambience: flags.ambience && prefs.ambience,
      lighting: flags.lighting && prefs.lighting,
    );
  }

  Future<void> _syncAmbience() async {
    if (_leaving) return;
    final audio = ref.read(audioServiceProvider);
    final flags = _effectiveFlags();
    final prefs = ref.read(readerPreferencesProvider);
    // 环境音随时可能被开关 / 换源重新拉起：先把两路音量都同步到当前偏好。
    audio.setVolume(prefs.volume);
    audio.setAmbienceVolume(prefs.ambienceVolume);
    audio.setAmbienceScene(prefs.ambienceScene);
    try {
      if (flags.sound || flags.ambience) await audio.init();
      if (flags.ambience) {
        if (mounted && !_leaving && _effectiveFlags().ambience) {
          await audio.enterReader(flags);
        }
      } else {
        await audio.ambience.stop();
      }
    } catch (e) {
      debugPrint('环境音初始化失败 $e');
    }
  }

  /// 调度可见页内嵌图的解码。
  ///
  /// 不用“递增请求号作废旧任务”的写法：打开书时外层过渡动画会连续重建阅读页，
  /// 若每次重建都作废进行中的解码，动画结束后又不再有新重建，图页就会
  /// 永远停在占位框（翻章后才恢复）。这里同一时间只跑一轮，期间来的请求合并。
  void _scheduleVisibleImages(Size size) {
    if (_imagesDecoding || _imagesScheduled) return;
    _imagesScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _imagesScheduled = false;
      if (!mounted || _imagesDecoding) return;
      _imagesDecoding = true;
      var changed = false;
      try {
        changed = await _decodeVisibleImages(size);
      } finally {
        _imagesDecoding = false;
      }
      // 解码期间可能又翻了页，再检查一遍新页面的图。
      if (changed && mounted) _scheduleVisibleImages(size);
    });
  }

  Future<bool> _decodeVisibleImages(Size size) async {
    final needed = <String, InlineImage>{};
    for (final layer in [_currentLayer, _nextLayer, _previousLayer]) {
      if (layer == null) continue;
      for (final placed in layer.layout.images) {
        needed[placed.image.path] = placed.image;
      }
    }
    if (!mounted) return false;
    final ratio = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
    for (final key in _images.keys.toList()) {
      if (!needed.containsKey(key)) _images.remove(key)?.dispose();
    }
    var changed = false;
    for (final image in needed.values.take(8)) {
      if (!mounted) return false;
      if (_images.containsKey(image.path) ||
          _failedImages.contains(image.path) ||
          image.bytes == null) {
        continue;
      }
      ui.Codec? codec;
      try {
        final target = boundedImageSize(
            image.intrinsicWidth,
            image.intrinsicHeight,
            (size.width * ratio).ceil().clamp(1, 1600),
            (size.height * ratio).ceil().clamp(1, 2400));
        codec = await ui.instantiateImageCodec(image.bytes!,
            targetWidth: target.$1,
            targetHeight: target.$2,
            allowUpscaling: false);
        final frame = await codec.getNextFrame();
        if (!mounted) {
          frame.image.dispose();
          return false;
        }
        _images[image.path] = frame.image;
        changed = true;
      } catch (e) {
        _failedImages.add(image.path);
        debugPrint('内嵌图解码失败 ${image.path}: $e');
      } finally {
        codec?.dispose();
      }
    }
    if (!mounted) return false;
    if (changed) {
      setState(() {
        _layerThemeKey = '';
        _layersDirty = true;
      });
      return true;
    }
    // 静态页的光栅化要回读 GPU（浏览器里每张约 8–20ms），不放在
    // 页面刚出现、开书动画还在跑的那几帧里：交给空闲调度逐张来做。
    _scheduleRasterWarmup(size, ratio);
    return false;
  }

  /// 页面静止后，每隔一小段时间把一层静态页烘焙成位图。
  ///
  /// 逐层分帧、每张相隔 160ms，任何一帧的阻塞都不超过一次回读；
  /// 翻页时若目标层还没烘焙好，绘制会自动退回矢量路径（画面不变）。
  void _scheduleRasterWarmup(Size size, double ratio) {
    if (_rasterTimer != null || !mounted) return;
    final pending = [_currentLayer, _nextLayer, _previousLayer]
        .any((layer) => layer != null && layer.needsRaster(size));
    if (!pending) return;
    // 首次烘焙等开书动画（1.15s）与页面挂载稳定后再开始；之后每层间隔 160ms。
    final delay = _rasterStarted ? 160 : 1250;
    _rasterTimer = Timer(Duration(milliseconds: delay), () async {
      _rasterTimer = null;
      _rasterStarted = true;
      if (!mounted) return;
      for (final layer in [_currentLayer, _nextLayer, _previousLayer]) {
        if (!mounted) return;
        if (layer == null || !layer.needsRaster(size)) continue;
        await layer.prepareRaster(size, ratio);
        break;
      }
      if (mounted) _scheduleRasterWarmup(size, ratio);
    });
  }

  /// 画面主题（纸色/墨色/字号/行距……）变了：让当前页下一帧就用新主题重绘。
  ///
  /// 只 setState 不够——图层复用 key、`PageTextLayer` 里按 size 缓存的
  /// picture/raster、以及 Android/Impeller 可能保留的旧图层缓存，都会让
  /// 旧画面留下来。这里：
  /// - 清空图层 key / style 并标脏，`_rebuildLayers` 会原地作废每个旧图层的
  ///   picture / raster / TextPainter；
  /// - 取消并重置光栅调度（尤其 `_rasterStarted`），换主题后重新预热；
  /// - 不碰 `_signature` / `_pageIndex` / `_charOffset`，不跳页、不丢位置。
  void _invalidateThemeCaches() {
    _layerThemeKey = '';
    _layerStyle = '';
    _layersDirty = true;
    _rasterTimer?.cancel();
    _rasterTimer = null;
    _rasterStarted = false;
  }

  void _commitTurn(int direction) {
    final next = _pageIndex + direction;
    if (next < 0 || next >= _pages.length) {
      final chapter = _chapterPosition + direction;
      if (chapter < 0 || chapter >= _chapters.length) return;
      setState(() {
        _chapterPosition = chapter;
        _pageIndex = 0;
        _charOffset = direction < 0 ? _chapter.content.length : 0;
        _signature = '';
      });
      _turn.pageIndex = 0;
      return;
    }
    setState(() {
      _pageIndex = next;
      _charOffset = _pages[next].startOffset;
      _layersDirty = true;
    });
    _turn.pageIndex = _pageIndex;
    _persistPosition();
  }

  void _requestTurn(int direction, bool motion) {
    final target = _pageIndex + direction;
    if ((target < 0 && _chapterPosition == 0) ||
        (target >= _pages.length && _chapterPosition == _chapters.length - 1)) {
      return;
    }
    if (motion) {
      _turn.tapTurn(direction);
    } else {
      if (_effectiveFlags().haptic) HapticFeedback.selectionClick();
      _commitTurn(direction);
    }
  }

  bool get _androidNativeVolumeKeys =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 告诉 Android 原生层：现在是否由 dispatchKeyEvent 吞掉音量键并转给阅读页。
  ///
  /// 只有「阅读页是最上层路由 + 音量键翻页开启 + 没在退出」时才为 true；
  /// 其余时候原生走 super，音量键保持系统默认（调系统音量）。
  void _syncNativeVolumeKeyGate(bool enabled) {
    if (!_androidNativeVolumeKeys) return;
    if (_nativeVolumeKeyGate == enabled) return;
    _nativeVolumeKeyGate = enabled;
    // 测试 / 无原生实现的宿主会抛 MissingPluginException：静默忽略即可。
    _volumeKeyChannel
        .invokeMethod<void>('setEnabled', enabled)
        .catchError((Object e) => debugPrint('音量键原生开关失败 $e'));
  }

  /// Android 原生 dispatchKeyEvent 拦下音量键后，经 MethodChannel 转到这里。
  /// 原生层已按 gate 只在阅读页最上层且开关打开时拦截；这里只处理翻页。
  Future<dynamic> _onNativeVolumeKey(MethodCall call) async {
    if (call.method != 'volumeKey') return null;
    _lastNativeVolumeKeyAt = DateTime.now();
    final args = call.arguments;
    if (args is! Map) return null;
    if (args['action'] != 'down') return null; // repeat / up 只被原生吞掉，不连翻
    final direction = args['direction'] == 'next' ? 1 : -1;
    _pageByVolumeKey(direction);
    return null;
  }

  /// 音量键翻页公共入口（Android 原生通道 / 其它平台的 HardwareKeyboard 共用）。
  ///
  /// 再次检查当前路由 / 开关 / 退出状态：原生通道是异步的，事件到达时阅读页
  /// 可能已经被浮层盖住或正在关闭。
  void _pageByVolumeKey(int direction) {
    if (!mounted || _leaving) return;
    final prefs = ref.read(readerPreferencesProvider);
    if (!prefs.volumeKeys) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return;
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    _requestTurn(direction, prefs.motion && !disableAnimations);
  }

  /// 硬件音量键翻页：音量下 = 下一页，音量上 = 上一页。
  ///
  /// 只在阅读页处于最上层路由时生效——设置 / 目录 / 搜索 / 进度 / 图片查看器
  /// 都是压在阅读页上面的路由，这时 `ModalRoute.isCurrent` 为 false，不抢键。
  /// 开关关闭后不消费事件，音量键完全交还系统（只调系统音量）。
  /// 按下 / 长按重复 / 抬起都消费；只有 KeyDownEvent 触发翻页，长按的
  /// KeyRepeatEvent 只吞掉、不连翻。
  ///
  /// Android 上真正的「吞掉系统音量 / 不受焦点影响」由 MainActivity 的
  /// dispatchKeyEvent + MethodChannel 完成（HardwareKeyboard 返回 true 拦不住
  /// 系统音量条）；这里保留该回调作为其它平台（桌面 / 浏览器媒体键）与
  /// 原生拦截尚未生效时的兜底，并用原生事件时间戳做去重。
  /// 桌面键盘翻页键：← / PageUp 上一页，→ / PageDown 下一页，Esc 合书。
  ///
  /// 走阅读页的 Focus.onKeyEvent（而不是全局 HardwareKeyboard handler）：
  /// 方向键/PageUp/PageDown 返回 handled 后不会再触发 Flutter 默认的焦点
  /// 方向遍历 / 快捷键；空格键不绑定（否则会激活当前聚焦的按钮）。
  static bool _isPrevPageKey(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.pageUp;

  static bool _isNextPageKey(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.pageDown;

  /// 桌面（Windows / macOS / Linux）键盘操作：翻页键翻页、Esc 合书返回书架。
  ///
  /// 只在阅读页是最上层路由时生效——设置 / 目录 / 搜索 / 进度 / 图片查看器
  /// 都是压在阅读页上面的路由，`isCurrent` 为 false 时不抢键。
  /// 与「音量键翻页」开关无关：桌面上方向键翻页是默认预期；长按产生的
  /// KeyRepeatEvent 只消费、不连翻，避免一按翻好几页。
  KeyEventResult _onReaderKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (!_isPrevPageKey(key) &&
        !_isNextPageKey(key) &&
        key != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (!mounted || _leaving) return KeyEventResult.ignored;
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) _exit();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent) {
      final prefs = ref.read(readerPreferencesProvider);
      final disableAnimations =
          MediaQuery.maybeOf(context)?.disableAnimations ?? false;
      _requestTurn(
          _isNextPageKey(key) ? 1 : -1, prefs.motion && !disableAnimations);
    }
    return KeyEventResult.handled;
  }

  /// 桌面鼠标滚轮翻页：向下滚 = 下一页，向上滚 = 上一页。
  ///
  /// 滚轮一格 / 触控板会连发多个小事件：累计到阈值再翻，并带短冷却，
  /// 避免一次轻拨连翻多页；仅阅读页处于最上层路由时生效。
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (!mounted || _leaving) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return;
    if (_wheelCooldownTimer?.isActive ?? false) {
      _wheelAccum = 0;
      return;
    }
    // 隔了 260ms 没有新滚动事件就重开累计（视为新的一次滚动）。
    _wheelResetTimer?.cancel();
    _wheelResetTimer = Timer(const Duration(milliseconds: 260), () {
      _wheelAccum = 0;
    });
    _wheelAccum += event.scrollDelta.dy;
    if (_wheelAccum.abs() < 36) return;
    final direction = _wheelAccum > 0 ? 1 : -1;
    _wheelAccum = 0;
    _wheelResetTimer?.cancel();
    _wheelCooldownTimer = Timer(const Duration(milliseconds: 180), () {});
    final prefs = ref.read(readerPreferencesProvider);
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    _requestTurn(direction, prefs.motion && !disableAnimations);
  }

  bool _onHardwareKey(KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.audioVolumeDown &&
        key != LogicalKeyboardKey.audioVolumeUp) {
      return false;
    }
    if (!mounted || _leaving) return false;
    final prefs = ref.read(readerPreferencesProvider);
    if (!prefs.volumeKeys) return false;
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return false;

    if (event is KeyDownEvent) {
      final lastNative = _lastNativeVolumeKeyAt;
      final justHandledByNative = lastNative != null &&
          DateTime.now().difference(lastNative).inMilliseconds < 250;
      if (!justHandledByNative) {
        final direction = key == LogicalKeyboardKey.audioVolumeDown ? 1 : -1;
        _pageByVolumeKey(direction);
      }
    }
    // KeyUpEvent / KeyRepeatEvent 也返回 true：尽量吞掉系统音量。
    return true;
  }

  void _jumpToChapter(int index, [int offset = 0]) {
    if (index < 0 || index >= _chapters.length) return;
    _turn.reset();
    setState(() {
      _chapterPosition = index;
      _pageIndex = 0;
      _charOffset = offset.clamp(0, _chapter.content.length);
      _signature = '';
    });
    _turn.pageIndex = 0;
  }

  /// 打开听书模式（木质收音机界面）；返回后把阅读页跳到刚才听到的位置。
  Future<void> _openListen() async {
    if (_chapters.isEmpty) return;
    // 直接用当前阅读光标作起点：跨章 / 目录跳转 / 重新分页时 _pages 与 _pageIndex
    // 可能还停在上一次布局，取 _pages[_pageIndex] 会让听书固定从旧页开始。
    final startOffset = _charOffset;
    final startChapter = _chapterPosition;
    // 进听书前先停环境音，免得和朗读声叠在一起
    unawaited(ref.read(audioServiceProvider).stopAmbience());
    final result = await Navigator.of(context).push<ListenPosition>(
      MaterialPageRoute<ListenPosition>(
        builder: (_) => ListenScreen(
          book: widget.book,
          chapters: _chapters,
          initialChapter: startChapter,
          initialOffset: startOffset,
          onPositionChanged: (chapter, offset) {
            widget.onPositionChanged?.call(chapter, offset, 0);
          },
        ),
      ),
    );
    if (!mounted) return;
    if (result != null) {
      _jumpToChapter(result.chapter, result.offset);
      widget.onPositionChanged?.call(result.chapter, result.offset, 0);
    }
  }

  Future<void> _showIndex(int initialTab) async {
    final page =
        _pages.isEmpty ? null : _pages[_pageIndex.clamp(0, _pages.length - 1)];
    final offset = page?.startOffset ?? 0;
    final location = ReadingLocation(_chapterPosition, offset,
        '${_chapter.title} · 第 ${(_pageIndex + 1).clamp(1, _pages.length)} 页');
    final selected = await showReaderPanel<ReadingLocation>(
        context,
        (_) => ReaderIndexSheet(
              bookId: widget.book.id,
              chapters: _chapters,
              currentChapter: _chapterPosition,
              currentLocation: location,
              initialTab: initialTab,
            ),
        heightFactor: .88);
    if (mounted && selected != null) {
      _jumpToChapter(selected.chapter, selected.offset);
    }
  }

  Future<void> _showContents() => _showIndex(0);

  Future<void> _showReadingTools() => _showIndex(1);

  Future<void> _showSearch() => _showIndex(2);

  Future<void> _showProgress() async {
    if (_pages.isEmpty) return;
    final page = _pages[_pageIndex.clamp(0, _pages.length - 1)];
    final location =
        ReadingLocation(_chapterPosition, page.startOffset, _chapter.title);
    final selected = await showReaderPanel<ReadingLocation>(context,
        (_) => ReaderProgressSheet(chapters: _chapters, current: location),
        heightFactor: .68);
    if (mounted && selected != null) {
      _jumpToChapter(selected.chapter, selected.offset);
    }
  }

  void _openImage(InlineImage image) {
    // 查看器压在最上层；页内已解码的图先顶上，原始字节再解一份高清版。
    showReaderImageViewer(context, image: image, preview: _images[image.path]);
  }

  void _persistPosition() {
    if (_pages.isEmpty) return;
    final page = _pages[_pageIndex];
    // 记录字符偏移，而不是页码 —— 旋转屏幕后靠它恢复位置
    _charOffset = page.startOffset;
    widget.onPositionChanged?.call(
      _chapter.index,
      page.startOffset,
      _pageIndex,
    );
  }

  void _ensureLayout(Size size, BookTheme theme, DebugFlags flags) {
    final style =
        '${theme.ink.toARGB32()}|${theme.paper.toARGB32()}|'
        '${theme.paperBack.toARGB32()}';
    final signature = '${_chapter.index}|${theme.layoutSignature}|$size|'
        '${flags.chapterTitleSpacing}';
    final service = ref.read(layoutServiceProvider);
    if (_chapter.content.length > 16000 &&
        _failedLayout != signature &&
        service.cached(
                bookId: widget.book.id,
                chapterIndex: _chapter.index,
                pageSize: bookPageSize(size),
                theme: theme,
                applyChapterTitleSpacing: flags.chapterTitleSpacing) ==
            null) {
      _layoutPending = true;
      if (_pendingLayout != signature) {
        _pendingLayout = signature;
        final chapter = _chapter;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted || _pendingLayout != signature) return;
          try {
            await service.paginateCooperatively(
                bookId: widget.book.id,
                chapterIndex: chapter.index,
                chapterTitle: chapter.title,
                content: chapter.content,
                images: chapter.images,
                pageSize: bookPageSize(size),
                theme: theme,
                applyChapterTitleSpacing: flags.chapterTitleSpacing);
          } catch (e) {
            _failedLayout = signature;
            debugPrint('长章节分页失败 $e');
          }
          if (mounted && _pendingLayout == signature) {
            setState(() {
              _pendingLayout = null;
              _layoutPending = false;
              _signature = '';
            });
          }
        });
      }
      return;
    }
    _layoutPending = false;
    _pendingLayout = null;
    if (signature == _signature && _pages.isNotEmpty) {
      if (_layersDirty || _layerStyle != style) {
        _layersDirty = false;
        _layerStyle = style;
        _rebuildLayers(theme, size, flags);
      }
      return;
    }

    _signature = signature;
    final rawPages = ref.read(layoutServiceProvider).paginate(
          bookId: widget.book.id,
          chapterIndex: _chapter.index,
          chapterTitle: _chapter.title,
          content: _chapter.content,
          images: _chapter.images,
          pageSize: bookPageSize(size),
          theme: theme,
          applyChapterTitleSpacing: flags.chapterTitleSpacing,
        );

    final pages =
        isBookSpread(size) ? pairBookPages(rawPages, size.width / 2) : rawPages;

    // 尺寸变化（旋转屏幕）后用字符偏移反查页码，位置不丢
    final keep = ReadingPosition.pageIndexFor(pages, _charOffset);
    _pages = pages;
    _pageIndex = keep.clamp(0, pages.length - 1);
    _turn.pageIndex = _pageIndex;
    _layersDirty = false;
    _layerStyle = style;
    _rebuildLayers(theme, size, flags);
    // 导航和首次恢复也需要保存章节位置，回调延后到本帧结束。
    final chapterIndex = _chapter.index;
    final offset = _pages[_pageIndex].startOffset;
    final pageIndex = _pageIndex;
    _charOffset = offset;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _chapter.index == chapterIndex &&
          _pageIndex == pageIndex) {
        widget.onPositionChanged?.call(chapterIndex, offset, pageIndex);
      }
    });
  }

  void _rebuildLayers(BookTheme theme, Size size, DebugFlags flags) {
    final key =
        '${theme.bodyStyle}|${theme.titleStyle}|${theme.paper}|${theme.paperEdgeTint}';
    // 同一页 layout 的图层可以留着复用，但主题变了必须原地作废它录过的
    // picture / raster / TextPainter。旧实现只在 _layerThemeKey 相等时复用，
    // 否则整层 dispose 重建；一旦 key 与主题失配（或主题实例被缓存复用），
    // 旧画面就会被继续沿用，直到翻页换出新的图层。
    final sameTheme = _layerThemeKey == key;
    final reusable = Map<PageLayout, PageTextLayer>.identity();
    // 逆序入表：首页时 previous 与 current 共用同一 layout、末页时 next 与
    // current 共用同一 layout，让 current 最后写入（胜出），避免每次重建都把
    // 正在看的这层 dispose 掉、再换成旧的 previous / next 层。
    for (final layer in [_previousLayer, _nextLayer, _currentLayer]) {
      if (layer == null) continue;
      reusable.remove(layer.layout)?.dispose();
      reusable[layer.layout] = layer;
    }
    _layerThemeKey = key;
    PageTextLayer layerFor(PageLayout layout) {
      final existing = reusable.remove(layout);
      if (existing == null) {
        return PageTextLayer(
            layout: layout, theme: theme, decodedImages: _images);
      }
      final themeChanged = existing.updateTheme(theme);
      // !sameTheme 还涵盖「主题没变但页内图片解码完成 / 主题缓存被清」：
      // 此时 themeChanged 为 false，也要强制作废旧的空白 picture。
      if (!themeChanged && !sameTheme) existing.invalidate();
      return existing;
    }

    _currentLayer = layerFor(_pages[_pageIndex]);
    final nextIndex = _pageIndex + 1;
    PageLayout adjacent(int position, {required bool last}) {
      final chapter = _chapters[position];
      if (chapter.content.length > 16000) {
        final cached = ref.read(layoutServiceProvider).cached(
            bookId: widget.book.id,
            chapterIndex: chapter.index,
            pageSize: bookPageSize(size),
            theme: theme,
            applyChapterTitleSpacing: flags.chapterTitleSpacing);
        if (cached == null) return _pages[_pageIndex];
        final prepared =
            isBookSpread(size) ? pairBookPages(cached, size.width / 2) : cached;
        return last ? prepared.last : prepared.first;
      }
      final rawPages = ref.read(layoutServiceProvider).paginate(
            bookId: widget.book.id,
            chapterIndex: chapter.index,
            chapterTitle: chapter.title,
            content: chapter.content,
            images: chapter.images,
            pageSize: bookPageSize(size),
            theme: theme,
            applyChapterTitleSpacing: flags.chapterTitleSpacing,
          );
      final pages = isBookSpread(size)
          ? pairBookPages(rawPages, size.width / 2)
          : rawPages;
      return last ? pages.last : pages.first;
    }

    _nextLayer = layerFor(nextIndex < _pages.length
        ? _pages[nextIndex]
        : _chapterPosition + 1 < _chapters.length
            ? adjacent(_chapterPosition + 1, last: false)
            : _pages[_pageIndex]);
    _previousLayer = layerFor(_pageIndex > 0
        ? _pages[_pageIndex - 1]
        : _chapterPosition > 0
            ? adjacent(_chapterPosition - 1, last: true)
            : _pages[_pageIndex]);
    for (final layer in reusable.values) {
      layer.dispose();
    }
    _scheduleVisibleImages(size);
    for (final position in [_chapterPosition - 1, _chapterPosition + 1]) {
      if (position < 0 || position >= _chapters.length) continue;
      final chapter = _chapters[position];
      if (chapter.content.length <= 16000) continue;
      final service = ref.read(layoutServiceProvider);
      if (service.cached(
              bookId: widget.book.id,
              chapterIndex: chapter.index,
              pageSize: bookPageSize(size),
              theme: theme,
              applyChapterTitleSpacing: flags.chapterTitleSpacing) !=
          null) {
        continue;
      }
      final key =
          '${chapter.index}|${theme.layoutSignature}|$size|${flags.chapterTitleSpacing}';
      if (!_prefetching.add(key)) continue;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          if (!mounted) return;
          await service.paginateCooperatively(
              bookId: widget.book.id,
              chapterIndex: chapter.index,
              chapterTitle: chapter.title,
              content: chapter.content,
              images: chapter.images,
              pageSize: bookPageSize(size),
              theme: theme,
              applyChapterTitleSpacing: flags.chapterTitleSpacing);
          if (mounted && (_chapterPosition - position).abs() == 1) {
            setState(() => _layersDirty = true);
          }
        } catch (e) {
          debugPrint('预加载章节失败 $e');
        } finally {
          _prefetching.remove(key);
        }
      });
    }
  }

  void _exit() {
    if (_leaving) return;
    _leaving = true;
    _syncNativeVolumeKeyGate(false);
    final flags = _effectiveFlags();
    // 声音收尾（环境音淡出、合书声）与合书动画并行：以前先 await 声音再
    // 合书，浏览器里创建/切换音频源会卡住第一帧，关闭手感发涩。
    unawaited(
      ref.read(audioServiceProvider).exitReader(flags).catchError((Object e) {
        debugPrint('关闭阅读声音失败 $e');
      }),
    );
    _closeKey.currentState?.close();
  }

  @override
  Widget build(BuildContext context) {
    final flags = ref.watch(debugFlagsProvider);
    final prefs = ref.watch(readerPreferencesProvider);
    final motion = prefs.motion && !MediaQuery.disableAnimationsOf(context);
    ref.listen<ReaderPreferences>(readerPreferencesProvider, (previous, next) {
      if (previous?.volume != next.volume) {
        ref.read(audioServiceProvider).setVolume(next.volume);
      }
      if (previous?.ambienceVolume != next.ambienceVolume) {
        ref.read(audioServiceProvider).setAmbienceVolume(next.ambienceVolume);
      }
      if (previous?.ambience != next.ambience ||
          previous?.sound != next.sound) {
        _syncAmbience();
      }
      // 场景切换由设置页负责立刻 refreshAmbience 试听；这里只把选择同步给
      // AudioService，保证开关环境音 / 重新进入时用的是当前场景。
      if (previous?.ambienceScene != next.ambienceScene) {
        ref.read(audioServiceProvider).setAmbienceScene(next.ambienceScene);
      }
    });
    // Android 原生音量键：只有阅读页是最上层路由 + 开关开启 + 没在退出时
    // 才让 MainActivity 的 dispatchKeyEvent 吞掉音量键（不弹系统音量条）。
    // 这里用 ModalRoute.of(context) 顺便建立路由依赖：设置 / 目录 / 搜索等
    // 浮层打开或关闭时 build 会重建，gate 随之关/开。
    final readingRouteIsCurrent = ModalRoute.of(context)?.isCurrent ?? false;
    _syncNativeVolumeKeyGate(
        readingRouteIsCurrent && prefs.volumeKeys && !_leaving);
    final rootTheme =
        Theme.of(context).extension<BookTheme>() ?? BookTheme.standard;
    // 按值判断主题输入：字号/行距/纸色变了就要重算；音量、声音、触感、
    // 环境音、动效等不影响书页的偏好不重算，也不触发 revision（避免闪一下）。
    final themeInputKey =
        '${identityHashCode(rootTheme)}|${prefs.fontSize}|${prefs.lineHeight}|${prefs.tone.index}';
    if (themeInputKey != _themeInputKey) {
      _themeInputKey = themeInputKey;
      _themeBase = prefs.apply(rootTheme);
    }
    final baseTheme = _themeBase!;
    final themeFingerprint = pageThemeFingerprint(baseTheme);
    if (themeFingerprint != _themeFingerprint) {
      _themeFingerprint = themeFingerprint;
      _themeRevision++;
      // 首帧时各缓存本就是空的，调用无副作用。
      _invalidateThemeCaches();
    }
    final screen = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final safeSize = Size(math.max(0, screen.width - padding.horizontal),
        math.max(0, screen.height - padding.vertical));
    final spread = isBookSpread(safeSize);
    final frame = bookFrameSize(safeSize);
    final frameLeft = padding.left + (safeSize.width - frame.width) / 2;
    final frameTop = padding.top + (safeSize.height - frame.height) / 2;
    final bookBounds = spread
        ? Rect.fromLTWH(frameLeft, frameTop, frame.width, frame.height)
        : null;

    // 系统返回（Android 返回键 / 手势）也走 _exit：先停环境音、放合书声，
    // 再走合书返回动画；否则系统返回会直接弹路由，环境音一直响。
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_leaving) {
          // 合书回调里的 maybePop 被 PopScope 拦住后，这里强制 pop（播反向动画）。
          Navigator.of(context).pop();
        } else {
          _exit();
        }
      },
      child: Scaffold(
        backgroundColor: spread ? baseTheme.paperEdgeTint : baseTheme.paper,
        // 桌面键盘翻页 / Esc：用 Focus 拦截，返回 handled 后不再触发默认焦点遍历。
        body: Focus(
          autofocus: true,
          onKeyEvent: _onReaderKeyEvent,
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarContrastEnforced: false,
            statusBarIconBrightness:
                ThemeData.estimateBrightnessForColor(baseTheme.paper) ==
                        Brightness.dark
                    ? Brightness.light
                    : Brightness.dark,
            systemNavigationBarIconBrightness:
                ThemeData.estimateBrightnessForColor(baseTheme.paper) ==
                        Brightness.dark
                    ? Brightness.light
                    : Brightness.dark,
          ),
          child: Stack(children: [
            Positioned.fill(
                child: SafeArea(
                    child: BookViewport(
              theme: baseTheme,
              onSwipe: (direction) => _requestTurn(direction, motion),
              child: BookCloseTransition(
                key: _closeKey,
                enabled: flags.bookCloseAnimation && !widget.useRouteClose,
                onClosed: () {
                  if (mounted) Navigator.of(context).maybePop();
                },
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final size =
                        Size(constraints.maxWidth, constraints.maxHeight);
                    // 手机横屏（很矮的双页）：工具栏压薄，页边距另算，见
                    // readerPageMargin。
                    final compact = isCompactLandscape(size);
                    if (themeFingerprint != _frameFingerprint ||
                        size != _frameSize) {
                      _frameFingerprint = themeFingerprint;
                      _frameSize = size;
                      _frameTheme = baseTheme.copyWith(
                          pageMargin:
                              readerPageMargin(baseTheme.pageMargin, size));
                    }
                    final theme = _frameTheme!;
                    _turn.setViewport(size, spread: isBookSpread(size));
                    _ensureLayout(size, theme, flags);

                    if (_layoutPending) {
                      return Center(
                          child:
                              CircularProgressIndicator(color: theme.accent));
                    }

                    final current = _currentLayer;
                    final next = _nextLayer;
                    if (current == null || next == null) {
                      return const SizedBox.shrink();
                    }

                    return Stack(
                      children: <Widget>[
                        // —— 阅读区：手势 + 翻页绘制 ——
                        Positioned.fill(
                          child: Listener(
                            onPointerSignal: _onPointerSignal,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                            dragStartBehavior: DragStartBehavior.down,
                            onPanStart: (d) {
                              _plainDrag = 0;
                              _plainDragY = 0;
                              _dragOrigin = d.localPosition;
                              _dragActive = false;
                              _lastDragAt = DateTime.now();
                              if (motion &&
                                  _turn.state.phase == TurnPhase.animating) {
                                _turn.dragStart(d.localPosition, size,
                                    direction: _turn.state.direction,
                                    spread: isBookSpread(size));
                                _dragActive = true;
                              }
                            },
                            onPanUpdate: (d) {
                              if (!motion) {
                                _plainDrag += d.delta.dx;
                                _plainDragY += d.delta.dy;
                                return;
                              }
                              final origin = _dragOrigin;
                              if (origin == null) return;
                              final dx = d.localPosition.dx - origin.dx;
                              if (!_dragActive) {
                                final dy = d.localPosition.dy - origin.dy;
                                final corner = origin.dx < size.width * 0.25 ||
                                    origin.dx > size.width * 0.75;
                                if (dx.abs() < 3 && (!corner || dy.abs() < 12)) {
                                  return;
                                }
                                final vertical = dx.abs() < 3;
                                final direction = !vertical
                                    ? (dx < 0 ? 1 : -1)
                                    : (origin.dx < size.width / 2 ? -1 : 1);
                                if (!_canTurn(direction) || _turn.state.isBusy) {
                                  return;
                                }
                                _turn.dragStart(origin, size,
                                    direction: direction,
                                    spread: isBookSpread(size),
                                    vertical: vertical);
                                _dragActive = true;
                              }
                              final now = DateTime.now();
                              final dt =
                                  now.difference(_lastDragAt).inMicroseconds /
                                      1e6;
                              _lastDragAt = now;
                              _turn.dragUpdate(d.localPosition, size, dt);
                            },
                            onPanEnd: (d) {
                              if (motion && _dragActive) {
                                _turn.dragEnd(
                                    velocityX: d.velocity.pixelsPerSecond.dx);
                              } else if (!motion) {
                                // 关闭动画时也只看方向与距离：水平拖过阈值翻
                                // 页；角落竖向拖过阈值同样翻页（与有动画时的
                                // 判定一致，只是直接切页不播折页）。
                                final threshold =
                                    size.shortestSide * swipeCommitFraction;
                                final dx = _plainDrag;
                                final dy = _plainDragY;
                                final origin = _dragOrigin;
                                if (dx.abs() >= dy.abs()) {
                                  if (dx.abs() >= threshold) {
                                    _requestTurn(dx < 0 ? 1 : -1, false);
                                  }
                                } else if (origin != null &&
                                    dy.abs() >= threshold) {
                                  final corner =
                                      origin.dx < size.width * 0.25 ||
                                          origin.dx > size.width * 0.75;
                                  final inward = origin.dy >= size.height / 2
                                      ? -dy
                                      : dy;
                                  if (corner && inward > 0) {
                                    _requestTurn(
                                        origin.dx < size.width / 2 ? -1 : 1,
                                        false);
                                  }
                                }
                              }
                            },
                            onPanCancel: () {
                              if (motion && _dragActive) {
                                _turn.dragEnd(cancel: true);
                              }
                            },
                            onTapUp: (d) {
                              // 先看是否点中插图：图片优先于翻页与工具栏分区。
                              if (_turn.state.phase == TurnPhase.idle) {
                                final hit =
                                    imageHit(current.layout, d.localPosition);
                                if (hit != null) {
                                  _openImage(hit.image);
                                  return;
                                }
                              }
                              // 左 28% 上一页、右 28% 下一页，中间 44% 显隐工具栏。
                              final edge = size.width * .28;
                              if (d.localPosition.dx < edge) {
                                _requestTurn(-1, motion);
                              } else if (d.localPosition.dx >
                                  size.width - edge) {
                                _requestTurn(1, motion);
                              } else {
                                setState(
                                    () => _chromeVisible = !_chromeVisible);
                              }
                            },
                            // 纸色/墨色变了就换掉整棵页面保留图层：不依赖
                            // Android/Impeller 对旧 RepaintBoundary 的 raster
                            // 缓存失效是否及时，新图层必按新主题重画。
                            child: RepaintBoundary(
                              key: ValueKey<int>(_themeRevision),
                              child: CustomPaint(
                                painter: (isBookSpread(size)
                                    ? SpreadPagePainter(
                                        theme: theme,
                                        themeRevision: _themeRevision,
                                        flags: flags,
                                        current: current,
                                        next: next,
                                        previous: _previousLayer,
                                        view: _turn.view,
                                      )
                                    : PageTurnPainter(
                                        theme: theme,
                                        themeRevision: _themeRevision,
                                        flags: flags,
                                        current: current,
                                        next: next,
                                        previous: _previousLayer,
                                        view: _turn.view)),
                                size: size,
                              ),
                            ),
                          ),
                          ),
                        ),

                        // —— 环境光影：最上层 overlay ——

                        // —— 其他 UI：翻页过程中屏蔽误触 ——
                        //
                        // 必须用 Positioned 包住：Stack 里只要有非定位子元素，
                        // RenderStack 就会把自身尺寸 shrink-wrap 到这些子元素
                        // （这里 chrome 约 52px 高），Positioned.fill 的阅读区随之
                        // 被压成 52px —— 纸面只画得到顶部一条，分页尺寸（LayoutBuilder
                        // 的全屏高度）与实际绘制尺寸不一致。全是定位子元素时
                        // Stack 才取 constraints.biggest。
                        // 顶栏与底栏只落在上下留白带里；隐藏时正文位置不变。
                        if (_chromeVisible) ...[
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: ValueListenableBuilder<bool>(
                              valueListenable: _turn.busy,
                              builder: (context, busy, child) =>
                                  AbsorbPointer(absorbing: busy, child: child!),
                              child: _ReaderTopBar(
                                theme: theme,
                                compact: compact,
                                title:
                                    '${widget.book.title} · ${_chapter.title}',
                                onExit: _exit,
                                onSearch: _showSearch,
                                onListen: _openListen,
                              ),
                            ),
                          ),
                          Positioned(
                            bottom: 0,
                            left: 0,
                            right: 0,
                            child: ValueListenableBuilder<bool>(
                              valueListenable: _turn.busy,
                              builder: (context, busy, child) =>
                                  AbsorbPointer(absorbing: busy, child: child!),
                              child: _ReaderBottomBar(
                                theme: theme,
                                compact: compact,
                                pageIndex: _pageIndex,
                                pageCount: _pages.length,
                                bookProgress: _bookProgress.clamp(0.0, 1.0),
                                canPrevious:
                                    _pageIndex > 0 || _chapterPosition > 0,
                                canNext: _pageIndex < _pages.length - 1 ||
                                    _chapterPosition < _chapters.length - 1,
                                onPrevious: () => _requestTurn(-1, motion),
                                onNext: () => _requestTurn(1, motion),
                                onContents: _showContents,
                                onProgress: _showProgress,
                                onBookmark: _showReadingTools,
                                onSettings: () => showReaderPanel<void>(
                                    context,
                                    (_) => ReaderSettingsSheet(
                                        landscapeLocked: _landscapeLocked,
                                        onToggleOrientation: _toggleOrientation,
                                        onHideChrome: () => setState(
                                            () => _chromeVisible = false)),
                                    heightFactor: .82),
                              ),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ))),
            if (prefs.lighting)
              const Positioned.fill(
                  child: RepaintBoundary(child: AmbientLightOverlay())),
            Positioned.fill(
                child: IgnorePointer(
                    // 全屏纸面光影同样按主题代际换保留图层，避免旧纸色残留。
                    child: RepaintBoundary(
                        key: ValueKey<int>(_themeRevision),
                        child: CustomPaint(
                            painter: PaperFinish(baseTheme,
                                bookBounds: bookBounds,
                                texture: prefs.texture,
                                themeRevision: _themeRevision))))),
          ]),
        ),
        ),
      ),
    );
  }
}

