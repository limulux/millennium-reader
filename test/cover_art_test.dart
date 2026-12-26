// 封面 / 封皮美术回归测试：
//   A. 无封面书统一封面：版式不溢出（大小封面 + 短/长书名）、三处绘制同源；
//   B. 有 coverBytes 的书继续展示文件里的真封面，不被假封面盖掉；
//   C. 封壳装饰（CoverFinishPainter / 书壳边）可正常绘制；
//   D. CoverGenerator 生成同源 PNG；
//   E. CoverBakeCache 的 key 反映作者 / 封面变化，烘焙可完成且无残留队列；
//   F. EPUB 只采信出版方声明的封面，不把普通第一章的内文插图当封面。

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paper_book_reader/demo/demo_app.dart';
import 'package:paper_book_reader/features/library/reading_deck.dart';
import 'package:paper_book_reader/import/epub_importer.dart';
import 'package:paper_book_reader/library/reader_library.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/shelf/cover_bake.dart';
import 'package:paper_book_reader/shelf/cover_design.dart';
import 'package:paper_book_reader/shelf/cover_generator.dart';
import 'package:paper_book_reader/theme/book_theme.dart';

/// 1×1 的合法 PNG（RGB 200,180,160）。
final Uint8List _png = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
  0x0C, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x38, 0xB1, 0x65, 0x01,
  0x00, 0x04, 0x64, 0x02, 0x1D, 0x8D, 0xCC, 0x33, 0x01, 0x00, 0x00, 0x00,
  0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

BookData _book({
  int id = 1,
  String title = '三体',
  String author = '刘慈欣',
  Uint8List? coverBytes,
}) =>
    BookData(
      id: id,
      title: title,
      author: author,
      totalChars: 1000,
      coverBytes: coverBytes,
    );

Widget _host(Widget child) => MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        extensions: const <ThemeExtension<dynamic>>[BookTheme.standard],
      ),
      home: Scaffold(body: Center(child: child)),
    );

Future<void> _waitFor(bool Function() done,
    {Duration timeout = const Duration(seconds: 8)}) async {
  final sw = Stopwatch()..start();
  while (!done()) {
    if (sw.elapsed > timeout) {
      fail('等待条件超时（${timeout.inSeconds}s）');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('无封面统一封面', () {
    const titles = <String>[
      '三体',
      '在异世界获得超强能力的我',
      '小书痴的下克上：为了成为图书管理员不择手段！',
      '一个非常非常非常非常非常非常长的中文书名用来测试省略与缩字号',
    ];
    const sizes = <Size>[
      Size(600, 900),
      Size(300, 441),
      Size(200, 294),
      Size(50, 70),
      Size(50, 73.5),
    ];

    test('标题/作者/藏书印都在双金线框内，互不重叠，不溢出', () {
      for (final size in sizes) {
        for (final title in titles) {
          final l = CoverDesign.layoutFor(
            size: size,
            title: title,
            author: '测试作者',
          );
          final why = 'size=$size title=$title';
          expect(l.frameInner.width, greaterThan(0), reason: why);
          expect(l.titleRect.left,
              greaterThanOrEqualTo(l.frameInner.left - .01), reason: why);
          expect(l.titleRect.right,
              lessThanOrEqualTo(l.frameInner.right + .01), reason: why);
          expect(l.titleRect.top,
              greaterThanOrEqualTo(l.frameInner.top - .01), reason: why);
          expect(l.titleRect.bottom,
              lessThanOrEqualTo(l.frameInner.bottom + .01), reason: why);
          // 标题在上、分隔饰居中、作者在下，三者不叠。
          expect(l.titleRect.bottom,
              lessThanOrEqualTo(l.ruleY - l.ruleRadius + .01), reason: why);
          expect(l.authorRect.top,
              greaterThanOrEqualTo(l.ruleY + l.ruleRadius - .01), reason: why);
          expect(l.authorRect.bottom,
              lessThanOrEqualTo(l.sealRect.top - .01), reason: why);
          expect(l.authorRect.left,
              greaterThanOrEqualTo(l.frameInner.left - .01), reason: why);
          expect(l.authorRect.right,
              lessThanOrEqualTo(l.frameInner.right + .01), reason: why);
          // 藏书印落在内框之内。
          expect(l.sealRect.left,
              greaterThanOrEqualTo(l.frameInner.left - .01), reason: why);
          expect(l.sealRect.right,
              lessThanOrEqualTo(l.frameInner.right + .01), reason: why);
          expect(l.sealRect.bottom,
              lessThanOrEqualTo(l.frameInner.bottom + .01), reason: why);
          expect(l.emblemY, greaterThan(l.frameInner.top), reason: why);
          expect(l.emblemY, lessThan(l.titleRect.top), reason: why);
        }
      }
    });

    test('短书名比长书名字号大：自动缩字号，4 行内尽量完整显示', () {
      final short = CoverDesign.layoutFor(
          size: const Size(200, 294), title: '三体', author: '刘慈欣');
      final medium = CoverDesign.layoutFor(
          size: const Size(200, 294),
          title: '在异世界获得超强能力的我',
          author: '测试作者');
      final long = CoverDesign.layoutFor(
          size: const Size(200, 294),
          title: '小书痴的下克上：为了成为图书管理员不择手段！',
          author: '香月美夜');
      expect(short.titleFontSize, greaterThan(medium.titleFontSize));
      expect(medium.titleFontSize, greaterThanOrEqualTo(long.titleFontSize));
      expect(short.titlePainter.didExceedMaxLines, isFalse);
      expect(medium.titlePainter.didExceedMaxLines, isFalse);
      expect(long.titlePainter.didExceedMaxLines, isFalse);
      // 小缩略图也保留标题与作者，不是只画一个字。
      final mini = CoverDesign.layoutFor(
          size: const Size(50, 70), title: '三体', author: '刘慈欣');
      expect(mini.compact, isTrue);
      expect(mini.titleFontSize, greaterThanOrEqualTo(5));
      expect(mini.authorPainter, isNotNull);
      expect(mini.titleRect.height, greaterThan(0));
      expect(mini.authorRect.height, greaterThan(0));
    });

    test('极小缩略图（整理面板 42×58、续读卡 50×70 等）也不重叠：放不下时让掉作者行', () {
      for (final w in <double>[36, 40, 42, 44, 48, 50, 64, 84, 90, 96, 120, 200, 600]) {
        for (final ratio in <double>[.68, .714, .75]) {
          final size = Size(w, w / ratio);
          for (final title in titles) {
            final l = CoverDesign.layoutFor(
                size: size, title: title, author: '测试作者');
            final why = 'size=$size title=$title';
            expect(l.titleRect.bottom,
                lessThan(l.sealRect.top), reason: why);
            expect(l.sealRect.bottom,
                lessThanOrEqualTo(l.frameInner.bottom + .01), reason: why);
            expect(l.emblemY, lessThan(l.titleRect.top), reason: why);
            if (l.authorPainter != null) {
              expect(l.authorRect.bottom,
                  lessThanOrEqualTo(l.sealRect.top - .01), reason: why);
            } else {
              // 只有挤到放不下时才允许省掉作者；不能悄悄丢。
              expect(w, lessThan(48), reason: why);
            }
            // 50×70 的续读卡缩略图，长书名也保留作者。
            if (w >= 48) {
              expect(l.authorPainter, isNotNull, reason: why);
            }
          }
        }
      }
    });

    test('无封面统一封面：三款材质稳定选择，同底色/同框饰/同版式', () {
      expect(CoverDesign.finishForSeed(1), CoverFinishKind.leather);
      expect(CoverDesign.finishForSeed(2), CoverFinishKind.paper);
      expect(CoverDesign.finishForSeed(3), CoverFinishKind.cloth);
      expect(CoverDesign.finishForSeed(12), CoverDesign.finishForSeed(3));
      // 三款只在底纹上不同：版式结果完全一致。
      final layouts = <CoverTextLayout>[
        for (var i = 0; i < 3; i++)
          CoverDesign.layoutFor(
              size: const Size(200, 294), title: '三体', author: '刘慈欣'),
      ];
      for (final l in layouts.skip(1)) {
        expect(l.titleRect, layouts.first.titleRect);
        expect(l.authorRect, layouts.first.authorRect);
        expect(l.sealRect, layouts.first.sealRect);
        expect(l.frameInner, layouts.first.frameInner);
      }
      expect(CoverDesign.version, greaterThan(0));
    });

    test('三种材质 / 多种尺寸的封皮绘制均可出图（含封壳装饰）', () async {
      for (final seed in <int>[0, 1, 2]) {
        for (final size in <Size>[
          const Size(600, 900),
          const Size(200, 294),
          const Size(50, 70),
        ]) {
          final rec = ui.PictureRecorder();
          final canvas = Canvas(rec);
          CoverDesign.paintDefault(
            canvas,
            Offset.zero & size,
            title: '小书痴的下克上：为了成为图书管理员不择手段！',
            author: '香月美夜',
            seed: seed,
          );
          const CoverFinishPainter(rotation: .55, theme: BookTheme.standard)
              .paint(canvas, size);
          final image = await rec.endRecording().toImage(
                size.width.ceil(),
                size.height.ceil(),
              );
          expect(image.width, size.width.ceil());
          expect(image.height, size.height.ceil());
          image.dispose();
        }
      }
    });
  });

  group('有封面读文件 + 精装书壳边', () {
    testWidgets('有 coverBytes：DemoCover 继续用 Image 展示真封面，不画统一封面', (tester) async {
      final book = _book(id: 5, title: '小书痴的下克上', coverBytes: _png);
      await tester.pumpWidget(_host(
        SizedBox(
          width: 200,
          height: 294,
          child: DemoCover(book: book, width: 200, height: 294),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);

      final images = tester.widgetList<Image>(find.byType(Image)).toList();
      expect(images, hasLength(1));
      // cacheWidth 会让 Image.memory 外面包一层 ResizeImage；里面仍是文件字节。
      final provider = images.first.image;
      final memory = provider is ResizeImage ? provider.imageProvider : provider;
      expect(memory, isA<MemoryImage>());
      expect((memory as MemoryImage).bytes, same(_png));
      expect(images.first.fit, BoxFit.cover);

      // 假封面不出现；只叠了一层书壳包边。
      expect(
        find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is DefaultCoverPainter),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is CoverCaseEdgePainter),
        findsOneWidget,
      );
    });

    testWidgets('无封面：DemoCover 用统一封面画笔（标题/作者），大小尺寸均不溢出', (tester) async {
      for (final size in <Size>[const Size(50, 70), const Size(200, 294)]) {
        final book = _book(
          id: 9,
          title: '在异世界获得超强能力的我',
          author: '测试作者',
        );
        await tester.pumpWidget(_host(
          SizedBox(
            width: size.width,
            height: size.height,
            child: DemoCover(book: book, width: size.width, height: size.height),
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byType(Image), findsNothing);
        final paints = tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .where((w) => w.painter is DefaultCoverPainter)
            .toList();
        expect(paints, hasLength(1));
        final painter = paints.first.painter as DefaultCoverPainter;
        expect(painter.title, '在异世界获得超强能力的我');
        expect(painter.author, '测试作者');
      }
    });

    testWidgets('续读卡无封面缩略图走同一款统一封面（不再只是首字色块）', (tester) async {
      final entry = LibraryBook(
        _book(id: 12, title: '三体', author: '刘慈欣'),
        const <ChapterData>[
          ChapterData(index: 0, title: '第一章', content: '正文'),
        ],
      );
      await tester.pumpWidget(_host(SizedBox(
        width: 350,
        child: ReadingDeck(
          items: <LibraryBook>[entry],
          progressOf: (_) => 0,
          onOpen: (_) {},
          coverKey: GlobalKey(),
        ),
      )));
      await tester.pump();
      expect(tester.takeException(), isNull);
      final paints = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .where((w) => w.painter is DefaultCoverPainter)
          .toList();
      expect(paints, isNotEmpty);
      final painter = paints.first.painter as DefaultCoverPainter;
      expect(painter.title, '三体');
      expect(painter.author, '刘慈欣');
      // 封面槽仍是 50×70（紧凑版式阈值 84 以下）。
      expect(painter.title.isNotEmpty, isTrue);
      expect(
        CoverDesign.layoutFor(
            size: const Size(50, 70), title: '三体', author: '刘慈欣')
            .compact,
        isTrue,
      );
    });

    test('书壳包边在真封面边缘绘制不抛异常', () async {
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec);
      CoverDesign.paintCaseEdge(canvas, const Rect.fromLTWH(0, 0, 200, 294), 5);
      CoverDesign.paintCaseEdge(canvas, const Rect.fromLTWH(0, 0, 20, 30), 5);
      final image = await rec.endRecording().toImage(200, 294);
      image.dispose();
    });
  });

  group('CoverGenerator 与烘焙缓存', () {
    test('CoverGenerator 生成与统一封面同源的 600×900 PNG', () async {
      final dir = Directory.systemTemp.createTempSync('cover_art_gen_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = await CoverGenerator.generate(
        title: '三体',
        author: '刘慈欣',
        outputPath: '${dir.path}/cover_0001.png',
        theme: BookTheme.standard,
        seed: 3,
      );
      expect(file.existsSync(), isTrue);
      final bytes = file.readAsBytesSync();
      expect(bytes.length, greaterThan(2000));
      expect(bytes.sublist(0, 8), <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      expect(frame.image.width, 600);
      expect(frame.image.height, 900);
      frame.image.dispose();
      codec.dispose();
    });

    test('测试环境默认不排烘焙队列（不残留定时器）', () {
      expect(CoverBakeCache.enabledInTests, isFalse);
      final book = _book(id: 9200, title: '不应烘焙', author: '测试');
      CoverBakeCache.ensure(
        book: book,
        width: 200,
        height: 294,
        theme: BookTheme.standard,
        pixelRatio: 2,
      );
      expect(CoverBakeCache.pendingCount, 0);
      expect(
        CoverBakeCache.peek(
          book: book,
          width: 200,
          height: 294,
          theme: BookTheme.standard,
          pixelRatio: 2,
        ),
        isNull,
      );
    });

    test('烘焙 key 反映作者与封面变化；无封面/有封面都能烘焙并 peek', () async {
      CoverBakeCache.enabledInTests = true;
      addTearDown(() => CoverBakeCache.enabledInTests = false);

      final a = _book(id: 9301, title: '测试书', author: '作者甲');
      const w = 200.0, h = 294.0;
      const theme = BookTheme.standard;
      final before = CoverBakeCache.bakedCount;
      CoverBakeCache.ensure(
          book: a, width: w, height: h, theme: theme, pixelRatio: 2);
      await _waitFor(() => CoverBakeCache.peek(
              book: a, width: w, height: h, theme: theme, pixelRatio: 2) !=
          null);
      expect(CoverBakeCache.bakedCount, before + 1);
      expect(
        CoverBakeCache.peek(
            book: a, width: w, height: h, theme: theme, pixelRatio: 2),
        isNotNull,
      );

      // 同 id、同书名，只换作者：旧贴图不能复用（作者进了 key）。
      final b = _book(id: 9301, title: '测试书', author: '作者乙');
      expect(
        CoverBakeCache.peek(
            book: b, width: w, height: h, theme: theme, pixelRatio: 2),
        isNull,
      );
      CoverBakeCache.ensure(
          book: b, width: w, height: h, theme: theme, pixelRatio: 2);

      // 有真封面的书走解码 + 居中裁切 + 书壳边 + 封壳装饰。
      final c = _book(id: 9302, title: '有封面', author: '某作者', coverBytes: _png);
      CoverBakeCache.ensure(
          book: c, width: w, height: h, theme: theme, pixelRatio: 2);
      await _waitFor(() =>
          CoverBakeCache.peek(
              book: b, width: w, height: h, theme: theme, pixelRatio: 2) !=
              null &&
          CoverBakeCache.peek(
              book: c, width: w, height: h, theme: theme, pixelRatio: 2) !=
              null);
      await _waitFor(() => CoverBakeCache.pendingCount == 0);
      expect(CoverBakeCache.pendingCount, 0);
      expect(CoverBakeCache.bakedCount, before + 3);
      expect(CoverBakeCache.lastError, isNull);
    });
  });

  group('EPUB 封面识别（保守）', () {
    test('properties="cover-image" 的封面（不在 spine 里）能被取到', () async {
      final parsed = await parseEpub(
        _buildEpub(coverMode: 'properties'),
        fallbackTitle: '未知',
        imageDir: 'memory_properties',
        inMemory: true,
      );
      expect(parsed.cover, isNotNull);
      expect(parsed.cover!.bytes, orderedEquals(_png));
      expect(parsed.cover!.path, endsWith('cover.png'));
      // 正文第一章的插图仍归第一章，不被当成封面。
      expect(parsed.chapterImages[0], hasLength(1));
      expect(parsed.chapterImages[0]!.first.path, isNot(contains('cover')));
    });

    test('EPUB2 <meta name="cover"> 指向的封面能被取到', () async {
      final parsed = await parseEpub(
        _buildEpub(coverMode: 'meta'),
        fallbackTitle: '未知',
        imageDir: 'memory_meta',
        inMemory: true,
      );
      expect(parsed.cover, isNotNull);
      expect(parsed.cover!.bytes, orderedEquals(_png));
    });

    test('guide 的封面页（只有一张图、几乎无正文）能被取到', () async {
      final parsed = await parseEpub(
        _buildEpub(coverMode: 'guide'),
        fallbackTitle: '未知',
        imageDir: 'memory_guide',
        inMemory: true,
      );
      expect(parsed.cover, isNotNull);
      expect(parsed.cover!.bytes, orderedEquals(_png));
    });

    test('没有任何封面声明时，不把第一章的内文插图当封面', () async {
      final parsed = await parseEpub(
        _buildEpub(coverMode: 'none'),
        fallbackTitle: '未知',
        imageDir: 'memory_none',
        inMemory: true,
      );
      expect(parsed.cover, isNull);
      expect(parsed.chapterImages[0], hasLength(1));
    });

    test('持久化的 cover 字段（声明封面）在重启后仍能还原', () async {
      final tempDir = await Directory.systemTemp.createTemp('cover_art_lib_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      PathProviderPlatform.instance = _TempPathProvider(tempDir.path);
      SharedPreferences.setMockInitialValues(<String, Object>{});

      final records = Directory('${tempDir.path}/reader_library.json.books')
        ..createSync(recursive: true);
      // 1) 声明式封面：chapters 里没有封面页，只靠 cover 字段还原。
      File('${records.path}/4242.json').writeAsStringSync(jsonEncode(<String, Object?>{
        'id': 4242,
        'title': '有声明封面的书',
        'author': '某作者',
        'total': 2,
        'cover': base64Encode(_png),
        'chapters': <Object?>[
          <String, Object?>{
            'title': '第一章',
            'content': '正文',
            'images': <Object?>[],
          },
        ],
      }));
      // 2) 旧记录（没有 cover 字段）：仍靠「封面页」启发式还原。
      File('${records.path}/4243.json').writeAsStringSync(jsonEncode(<String, Object?>{
        'id': 4243,
        'title': '旧的封面页书',
        'author': '旧作者',
        'total': 0,
        'chapters': <Object?>[
          <String, Object?>{
            'title': '封面',
            'content': '\uFFFC',
            'images': <Object?>[
              <String, Object?>{
                'path': 'img_0.png',
                'width': 1,
                'height': 1,
                'bytes': base64Encode(_png),
              },
            ],
          },
        ],
      }));

      final library = ReaderLibrary();
      await library.load();
      final declared =
          library.imported.firstWhere((b) => b.book.id == 4242);
      expect(declared.book.coverBytes, orderedEquals(_png));
      final legacy =
          library.imported.firstWhere((b) => b.book.id == 4243);
      expect(legacy.book.coverBytes, orderedEquals(_png));
    });
  });
}

class _TempPathProvider extends PathProviderPlatform {
  _TempPathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
}

/// 内存里造一本迷你 EPUB。封面图只按 [coverMode] 声明的途径出现：
///   properties → EPUB3 manifest properties="cover-image"（不在 spine）
///   meta       → EPUB2 <meta name="cover" content="id">
///   guide      → <guide><reference type="cover" href="封面页.xhtml">
///   none       → 完全没有封面声明（第一章只有内文插图）
Uint8List _buildEpub({String coverMode = 'none'}) {
  final archive = Archive();
  void addText(String name, String text) {
    final bytes = utf8.encode(text);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  final coverItem = switch (coverMode) {
    'properties' =>
      '<item id="cover-image" href="Images/cover.png" media-type="image/png" properties="cover-image"/>',
    'meta' =>
      '<item id="cover-image" href="Images/cover.png" media-type="image/png"/>',
    'guide' =>
      '<item id="cover-page" href="Text/cover.xhtml" media-type="application/xhtml+xml"/>',
    _ => '',
  };
  final coverMeta = coverMode == 'meta'
      ? '<meta name="cover" content="cover-image"/>'
      : '';
  final guide = coverMode == 'guide'
      ? '<guide><reference type="cover" href="Text/cover.xhtml"/></guide>'
      : '';

  addText('mimetype', 'application/epub+zip');
  addText(
    'META-INF/container.xml',
    '<?xml version="1.0"?>'
        '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles>'
        '</container>',
  );
  addText(
    'OEBPS/content.opf',
    '<?xml version="1.0" encoding="utf-8"?>'
        '<package xmlns="http://www.idpf.org/2007/opf" version="3.0">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '<dc:title>测试书</dc:title><dc:creator>测试作者</dc:creator>'
        '$coverMeta'
        '</metadata><manifest>'
        '<item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/>'
        '<item id="img" href="Images/pic.png" media-type="image/png"/>'
        '$coverItem'
        '</manifest><spine><itemref idref="c1"/></spine>'
        '$guide'
        '</package>',
  );
  addText(
    'OEBPS/Text/ch1.xhtml',
    '<?xml version="1.0" encoding="utf-8"?>'
        '<html><head><title>第一章</title></head><body><div>'
        '<p>本须丽乃爱书。</p>'
        '<p>第二段。</p>'
        '<img src="../Images/pic.png" />'
        '</div></body></html>',
  );
  addText(
    'OEBPS/Text/cover.xhtml',
    '<html><head><title>Cover</title></head><body>'
        '<div><img src="../Images/cover.png" /></div>'
        '</body></html>',
  );
  archive.addFile(ArchiveFile('OEBPS/Images/pic.png', _png.length, _png));
  if (coverMode != 'none') {
    archive.addFile(ArchiveFile('OEBPS/Images/cover.png', _png.length, _png));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}
