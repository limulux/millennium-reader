// 使用 SAMPLE_EPUB 指定本机拥有的 EPUB。仅在显式运行本工具时导出样书。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/import/epub_importer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('导出本地适配样书', () async {
    final source = Platform.environment['SAMPLE_EPUB'];
    if (source == null || source.isEmpty) {
      throw StateError('请设置 SAMPLE_EPUB');
    }
    final parsed = await parseEpub(await File(source).readAsBytes(),
        fallbackTitle: '样书', imageDir: 'sample', inMemory: true);
    final dir = Directory('assets/demo/sample_images')
      ..createSync(recursive: true);
    final chapters = <Map<String, Object?>>[];
    var imageIndex = 0;
    for (final chapter in parsed.book.chapters) {
      final images = <Map<String, Object?>>[];
      for (final image
          in parsed.chapterImages[chapter.index] ?? const <EpubImage>[]) {
        if (image.bytes == null || image.width <= 0 || image.height <= 0) {
          continue;
        }
        final ext = image.path.split('.').last;
        final name = 'img_${imageIndex++}.$ext';
        final path = '${dir.path}/$name';
        File(path).writeAsBytesSync(image.bytes!);
        images.add({
          'asset': path.replaceAll('\\', '/'),
          'width': image.width,
          'height': image.height
        });
      }
      chapters.add({
        'title': chapter.title,
        'content': chapter.content,
        'images': images
      });
    }
    File('assets/demo/epub_book_with_images.json')
        .writeAsStringSync(jsonEncode({
      'title': parsed.book.title,
      'author': parsed.book.author,
      'chapters': chapters,
    }));
    expect(chapters.length, greaterThan(1));
  });
}
