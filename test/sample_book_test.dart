import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/demo/demo_data.dart';
import 'package:paper_book_reader/layout/layout_types.dart';
import 'package:paper_book_reader/layout/paginator.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:flutter/painting.dart' show Size;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('适配样书包含完整章节和插图', () async {
    final sample = await DemoData.loadEpubTestBook();
    expect(sample, isNotNull);
    expect(sample!.chapters, hasLength(36));
    expect(sample.book.lastReadChapter, 7);
    expect(sample.book.coverBytes, isNotNull);
    expect(sample.chapters.fold<int>(0, (n, c) => n + c.images.length), 20);
  }, skip: '私人样书未包含在 AI 交接源码中');

  test('纯图页可分页并保留字符位置', () {
    const image =
        InlineImage(path: 'cover', intrinsicWidth: 600, intrinsicHeight: 900);
    final pages =
        Paginator(theme: BookTheme.standard, pageSize: const Size(400, 700))
            .paginate(
                chapterTitle: '封面',
                content: kImagePlaceholder,
                images: [image]);
    expect(pages, hasLength(1));
    expect(pages.first.images, hasLength(1));
    expect(pages.first.endOffset, 1);
  });
}

