import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/reader/reader_preferences.dart';
import 'package:paper_book_reader/features/reader/reader_screen.dart';
import 'package:paper_book_reader/models/book_data.dart';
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
  Future<void> enterReader(DebugFlags flags) async {}

  @override
  Future<void> dispose() async {}
}

/// 等翻页动画 / 底部浮层转场跑完（60fps × 50 帧）。
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 50; i++) {
    await tester.pump(const Duration(milliseconds: 30));
  }
}

Future<ProviderContainer> _pumpReader(
  WidgetTester tester,
  List<int> pages, {
  Map<String, Object> prefs = const <String, Object>{},
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(400, 800);
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: [
    debugFlagsProvider.overrideWith(_QuietFlags.new),
    audioServiceProvider.overrideWith((ref) => _QuietAudio()),
  ]);
  addTearDown(container.dispose);
  final chapter = ChapterData(
    index: 0,
    title: '测试',
    content: List.filled(400, '窗前的纸页安静地展开，夜色慢慢落下来。').join('\n'),
  );
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: ThemeData(extensions: const [BookTheme.standard]),
      home: ReaderScreen(
        book: const BookData(id: 1, title: '书', author: '作者'),
        chapter: chapter,
        onPositionChanged: (chapter, offset, page) => pages.add(page),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return container;
}

void main() {
  testWidgets('音量键翻页默认开启：音量下下一页 / 音量上上一页；长按重复不连翻、不误翻', (tester) async {
    final pages = <int>[];
    await _pumpReader(tester, pages, prefs: {
      // 关动画 → 按键立即提交，便于精确断言页码。
      'reader.preferences.v1.motion': false,
    });
    expect(pages.last, 0, reason: '初始在第 1 页');
    expect(
        (await SharedPreferences.getInstance())
            .getBool('reader.preferences.v1.volumeKeys'),
        isNull,
        reason: '没有保存过 → 走默认值 true');

    // 音量下 = 下一页；按下与抬起都由 ReaderScreen 消费掉。
    final downHandled =
        await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeDown);
    final downUpHandled =
        await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump();
    expect(pages.last, 1, reason: '音量下应翻到下一页');
    expect(downHandled, isTrue, reason: '按下应被消费，避免同时改系统音量');
    expect(downUpHandled, isTrue, reason: '抬起也要消费');

    // 按住不放：KeyDown 之后再来的 KeyRepeatEvent 只吞掉、不再翻页。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump();
    expect(pages.last, 2);
    final repeatHandled =
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump();
    expect(repeatHandled, isTrue, reason: '长按重复也应消费，不能漏给系统音量');
    expect(pages.last, 2, reason: '长按重复不连翻');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump();

    // 音量上 = 上一页。
    final upHandled =
        await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeUp);
    await tester.pump();
    expect(pages.last, 1, reason: '音量上应翻回上一页');
    expect(upHandled, isTrue);

    // 回到第一页后再按音量上：不越界，但依然消费掉。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeUp);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeUp);
    await tester.pump();
    expect(pages.last, 0, reason: '第一页再按音量上不会跳到上一章/越界');
    expect(tester.takeException(), isNull);

    // 其它按键不受影响，也不会被吞。
    final otherHandled = await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
    expect(otherHandled, isFalse, reason: '非音量键不应被 ReaderScreen 抢走');

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('默认动画路径：音量键也走 _requestTurn 的翻页动画，动画结束后页码才提交', (tester) async {
    final pages = <int>[];
    await _pumpReader(tester, pages); // 不关动画
    expect(pages.last, 0);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump();
    expect(pages.last, 0, reason: '翻页动画未结束前还不提交新页码');
    await _settle(tester);
    expect(pages.last, 1, reason: '动画结束后提交到下一页');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeUp);
    await _settle(tester);
    expect(pages.last, 0, reason: '音量上动画返回上一页');

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('设置浮层盖住阅读页时不翻页/不抢键；关闭「音量键翻页」后交还系统默认', (tester) async {
    final pages = <int>[];
    final container = await _pumpReader(tester, pages, prefs: {
      'reader.preferences.v1.motion': false,
    });
    expect(pages.last, 0);

    // 打开阅读设置（showReaderPanel 会压一条新路由 → 阅读页 isCurrent=false）。
    await tester.tap(find.byTooltip('阅读设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('阅读设置'), findsOneWidget);
    expect(find.text('翻页'), findsOneWidget);

    // 设置浮层在时：音量键不翻页，也不被 ReaderScreen 消费（交给浮层/系统）。
    final whilePanelDown =
        await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump();
    expect(pages.last, 0, reason: '设置浮层打开时阅读页不翻页');
    expect(whilePanelDown, isFalse, reason: '阅读页不是最上层路由时不抢音量键');

    // 切到「翻页」tab：看到新开关及副标题；默认开启。
    await tester.tap(find.text('翻页'));
    await tester.pump();
    expect(find.text('音量键翻页'), findsOneWidget);
    expect(find.text('音量下下一页 / 音量上上一页'), findsOneWidget);
    final switchFinder = find.descendant(
      of: find.byKey(const ValueKey('volume-keys-switch')),
      matching: find.byType(Switch),
    );
    expect(switchFinder, findsOneWidget);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);
    expect(container.read(readerPreferencesProvider).volumeKeys, isTrue);

    // 关掉开关 → 立即写偏好（key 为 reader.preferences.v1.volumeKeys）。
    await tester.tap(switchFinder);
    await tester.pump();
    expect(tester.widget<Switch>(switchFinder).value, isFalse);
    expect(container.read(readerPreferencesProvider).volumeKeys, isFalse);
    expect(
      (await SharedPreferences.getInstance())
          .getBool('reader.preferences.v1.volumeKeys'),
      isFalse,
    );

    // 关掉浮层回到阅读页：音量键恢复系统默认 → 不翻页、不消费。
    Navigator.of(tester.element(find.text('音量键翻页'))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('阅读设置'), findsNothing);
    final offDown =
        await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeDown);
    final offUp =
        await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump();
    expect(offDown, isFalse, reason: '开关关闭后不消费音量键，交还系统调音量');
    expect(offUp, isFalse);
    expect(pages.last, 0, reason: '开关关闭后音量下不翻页');

    // 重新打开开关（直接改偏好，等价于设置页点开）→ 恢复翻页。
    container.read(readerPreferencesProvider.notifier).update(
        container.read(readerPreferencesProvider).copyWith(volumeKeys: true));
    await tester.pump();
    final onDown =
        await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump();
    expect(onDown, isTrue);
    expect(pages.last, 1, reason: '重新开启后音量下恢复下一页');

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('ReaderScreen dispose 后不再处理音量键（不泄漏全局键盘回调）', (tester) async {
    final pages = <int>[];
    await _pumpReader(tester, pages, prefs: {
      'reader.preferences.v1.motion': false,
    });
    await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump();
    expect(pages.last, 1);

    // 销毁阅读页：全局 HardwareKeyboard handler 必须被移除。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final handled =
        await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump();
    expect(handled, isFalse, reason: 'dispose 后不应再消费/处理音量键');
    expect(pages.last, 1, reason: 'dispose 后不再翻页');
  });

  testWidgets('Android 原生通道：gate 跟随路由与开关；原生 down 翻页，repeat/up 只被吞掉',
      (tester) async {
    const channel = MethodChannel('paper_book_reader/volume_keys');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final gateCalls = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setEnabled') gateCalls.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final pages = <int>[];
    final container = await _pumpReader(tester, pages, prefs: {
      'reader.preferences.v1.motion': false,
    });
    await tester.pump();
    expect(gateCalls, isNotEmpty, reason: 'Android 上阅读页建好后应告诉原生可以拦截音量键');
    expect(gateCalls.last, isTrue);

    Future<void> nativeKey(String action, String direction) async {
      final data = const StandardMethodCodec()
          .encodeMethodCall(MethodCall('volumeKey', <String, String>{
        'action': action,
        'direction': direction,
      }));
      await messenger.handlePlatformMessage(
          'paper_book_reader/volume_keys', data, null);
      await tester.pump();
    }

    // 原生层吞掉按键后转给 Dart：只有 down 翻页，repeat / up 不翻。
    await nativeKey('down', 'next');
    expect(pages.last, 1, reason: '原生拦下音量下 → 下一页');
    await nativeKey('repeat', 'next');
    await nativeKey('up', 'next');
    expect(pages.last, 1, reason: '长按 repeat 与抬起 up 不翻页');
    await nativeKey('down', 'previous');
    expect(pages.last, 0, reason: '原生音量上 → 上一页');

    // 设置浮层打开：阅读页不再是 current → gate 下发 false，音量键交还系统。
    await tester.tap(find.byTooltip('阅读设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('阅读设置'), findsOneWidget);
    expect(gateCalls.last, isFalse, reason: '设置浮层压在阅读页上时应关闭原生拦截');
    // 即使有漏网的原生事件到达，也不应翻页。
    await nativeKey('down', 'next');
    expect(pages.last, 0, reason: '浮层打开时原生事件也不应翻页');

    // 关闭浮层：恢复拦截。
    Navigator.of(tester.element(find.text('阅读设置'))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(gateCalls.last, isTrue, reason: '关闭浮层后恢复原生拦截');
    await nativeKey('down', 'next');
    expect(pages.last, 1);

    // 关掉「音量键翻页」：gate 下发 false，原生不再吞键；即便事件到达也不翻。
    container.read(readerPreferencesProvider.notifier).update(
        container.read(readerPreferencesProvider).copyWith(volumeKeys: false));
    await tester.pump();
    expect(gateCalls.last, isFalse, reason: '关掉开关后原生不再拦截音量键');
    await nativeKey('down', 'next');
    expect(pages.last, 1, reason: '开关关闭时原生事件不应翻页');

    // 重新打开：gate 恢复 true。
    container.read(readerPreferencesProvider.notifier).update(
        container.read(readerPreferencesProvider).copyWith(volumeKeys: true));
    await tester.pump();
    expect(gateCalls.last, isTrue);
    await nativeKey('down', 'next');
    expect(pages.last, 2);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(gateCalls.last, isFalse, reason: 'dispose 时必须把原生拦截关掉');
  });
}
