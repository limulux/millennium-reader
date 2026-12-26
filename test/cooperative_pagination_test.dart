import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/layout/layout_cache.dart';
import 'package:paper_book_reader/theme/book_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('长段落分批分页让出事件循环并保持相同偏移', () async {
    final text = List.filled(5000, '晨光照在书页上，读者安静地阅读。').join();
    final service = LayoutService();
    const size = Size(390, 760);
    const theme = BookTheme.standard;
    var yielded = false;
    final event = Future<void>(() {
      yielded = true;
    });
    final pages = await service.paginateCooperatively(
        bookId: 1,
        chapterIndex: 0,
        chapterTitle: '长章',
        content: text,
        pageSize: size,
        theme: theme);
    expect(yielded, isTrue);
    await event;
    final synchronous = LayoutService().paginate(
        bookId: 1,
        chapterIndex: 0,
        chapterTitle: '长章',
        content: text,
        pageSize: size,
        theme: theme);
    expect(pages.length, synchronous.length);
    for (var i = 0; i < pages.length; i++) {
      expect(pages[i].startOffset, synchronous[i].startOffset);
      expect(pages[i].endOffset, synchronous[i].endOffset);
      expect(pages[i].lines.map((l) => l.text),
          synchronous[i].lines.map((l) => l.text));
    }
  });
}
