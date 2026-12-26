// ignore_for_file: avoid_print
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/layout/layout_cache.dart';
import 'package:paper_book_reader/render/page_text_layer.dart';
import 'package:paper_book_reader/render/curved_page_renderer.dart';
import 'package:paper_book_reader/theme/book_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Measure long chapters, cache hits and turning sheet recording',
      () async {
    const paragraph = '晨光落在窗边，桌上的书页微微翘起。读者沿着文字慢慢翻阅，'
        '听见纸张轻轻摩擦的声音。The next chapter begins here.\n';
    final content = List.filled(2500, paragraph).join();
    const size = Size(390, 760);
    final service = LayoutService();
    List<dynamic> paginate() => service.paginate(
          bookId: 42,
          chapterIndex: 0,
          chapterTitle: '长章测试',
          content: content,
          pageSize: size,
          theme: BookTheme.standard,
        );
    final timer = Stopwatch()..start();
    final pages = paginate();
    timer.stop();
    print(
        'BENCH cold: ${content.length} chars, ${pages.length} pages, ${timer.elapsedMilliseconds} ms');
    timer
      ..reset()
      ..start();
    for (var i = 0; i < 2000; i++) {
      paginate();
    }
    timer.stop();
    print('BENCH 2000 cache hits: ${timer.elapsedMicroseconds} us');
    final cooperative = LayoutService();
    final gaps = <int>[];
    final heartbeat = Stopwatch()..start();
    var running = true;
    Future<void> monitor() async {
      while (running) {
        await Future<void>.delayed(Duration.zero);
        gaps.add(heartbeat.elapsedMicroseconds);
        heartbeat.reset();
      }
    }

    final monitoring = monitor();
    timer
      ..reset()
      ..start();
    await cooperative.paginateCooperatively(
        bookId: 42,
        chapterIndex: 0,
        chapterTitle: '长章测试',
        content: content,
        pageSize: size,
        theme: BookTheme.standard);
    timer.stop();
    running = false;
    await monitoring;
    print('BENCH cooperative: ${timer.elapsedMilliseconds} ms, '
        '${gaps.length} yields, max gap ${gaps.reduce((a, b) => a > b ? a : b) / 1000} ms');
    final typedPages = service.paginate(
        bookId: 42,
        chapterIndex: 0,
        chapterTitle: '长章测试',
        content: content,
        pageSize: size,
        theme: BookTheme.standard);
    final layer =
        PageTextLayer(layout: typedPages.first, theme: BookTheme.standard);
    timer
      ..reset()
      ..start();
    for (var i = 1; i <= 60; i++) {
      final recorder = ui.PictureRecorder();
      const CurvedPageRenderer().paint(Canvas(recorder), size, i / 61,
          front: layer, theme: BookTheme.standard);
      recorder.endRecording().dispose();
    }
    timer.stop();
    print('BENCH 60 turn recordings: ${timer.elapsedMilliseconds} ms');
    layer.dispose();
    expect(typedPages.length, greaterThan(100));
    expect(typedPages.last.endOffset, lessThanOrEqualTo(content.length));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
