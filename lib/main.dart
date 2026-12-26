import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'debug/debug_flags.dart';
import 'features/library/library_screen.dart';
import 'perf/frame_budget.dart';
import 'theme/book_theme.dart';

/// 桌面端滚动行为：默认的 [MaterialScrollBehavior] 只允许触摸/触控笔拖动
/// 列表（dragDevices 不含鼠标），桌面窗口里鼠标按住列表拖动会毫无反应
/// （书架纵向列表、设置里的横向纸纹条都是这样）。把鼠标与触控板也加入
/// 可拖动设备。
final ScrollBehavior desktopScrollBehavior =
    const MaterialScrollBehavior().copyWith(
  dragDevices: PointerDeviceKind.values.toSet(),
);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSizeBytes = 48 << 20;
  runApp(const ProviderScope(child: PaperBookApp()));
}

class PaperBookApp extends ConsumerStatefulWidget {
  const PaperBookApp({super.key});

  @override
  ConsumerState<PaperBookApp> createState() => _PaperBookAppState();
}

class _PaperBookAppState extends ConsumerState<PaperBookApp>
    with WidgetsBindingObserver {
  final FrameBudgetMonitor _budget = FrameBudgetMonitor();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _budget.start(ref.read(debugFlagsProvider.notifier));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 声音服务在 reader_screen 里按需读取；这里只做全局的生命周期转发
    super.didChangeAppLifecycleState(state);
  }

  @override
  Widget build(BuildContext context) {
    const theme = BookTheme.standard;
    return MaterialApp(
      title: '纸质书架',
      debugShowCheckedModeBanner: false,
      // 桌面端没有触摸屏：默认行为只允许触摸拖动列表，鼠标按住拖动无效。
      // 用全局的 desktopScrollBehavior 放开鼠标/触控板拖动。
      scrollBehavior: desktopScrollBehavior,
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: theme.fontFamily,
        fontFamilyFallback: BookTheme.serifFallback,
        extensions: const <ThemeExtension<dynamic>>[theme],
      ),
      home: const LibraryScreen(),
    );
  }
}
