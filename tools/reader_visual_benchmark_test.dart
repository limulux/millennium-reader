// ignore_for_file: avoid_print, invalid_use_of_visible_for_testing_member
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/reader/reader_screen.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Flags extends DebugFlagsNotifier {
  @override
  DebugFlags build() => const DebugFlags(sound: false, haptic: false, ambience: false, lighting: false);
}

class _Audio extends AudioService {
  @override
  Future<void> init() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('NotoSerifSC')..addFont(rootBundle.load('assets/fonts/NotoSerifCJKsc-Regular.otf'));
    await loader.load();
  });
  testWidgets('Capture forward and backward page rendering', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final key = GlobalKey();
    final text = List.generate(160, (i) => '第$i 段。晨光落在窗边，纸页轻轻翻动。').join('\n');
    await tester.pumpWidget(ProviderScope(overrides: [
      debugFlagsProvider.overrideWith(_Flags.new),
      audioServiceProvider.overrideWith((ref) => _Audio()),
    ], child: MaterialApp(theme: ThemeData(extensions: const [BookTheme.standard]),
      home: RepaintBoundary(key: key, child: ReaderScreen(
        book: const BookData(id: 77, title: '测试', author: '测试'),
        chapter: ChapterData(index: 0, title: '晨光', content: text),
      )))));
    Future<void> capture(String name) async {
      await tester.runAsync(() async {
        final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage();
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('.tmp/$name.png').writeAsBytes(data!.buffer.asUint8List());
        } finally { image.dispose(); }
      });
    }
    await tester.pump();
    await capture('page-before');
    await tester.tap(find.byTooltip('下一页'));
    await tester.pump();
    for (var i = 0; i < 5; i++) { await tester.pump(const Duration(milliseconds: 16)); }
    await capture('page-forward');
    await tester.pumpAndSettle();
    await capture('page-after');
    await tester.tap(find.byTooltip('上一页'));
    await tester.pump();
    for (var i = 0; i < 5; i++) { await tester.pump(const Duration(milliseconds: 16)); }
    await capture('page-backward');
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
