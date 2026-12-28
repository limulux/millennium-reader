import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../import/book_importer.dart';
import '../import/epub_importer.dart';
import '../import/txt_importer.dart';
import '../layout/layout_types.dart';
import '../models/book_data.dart';
import 'library_storage.dart';

class LibraryBook {
  const LibraryBook(this.book, this.chapters);
  final BookData book;
  final List<ChapterData> chapters;
}

/// 打包在应用资源里的样书。
///
/// 首次启动时自动解析并写入书库，之后和手动导入的书一样保存进度、书签；
/// 书库里已经有同一本书（内置 id 或同书名同作者）时不会重复添加。
class BuiltinBookSpec {
  const BuiltinBookSpec({
    required this.id,
    required this.asset,
    required this.title,
    required this.author,
  });

  final int id;
  final String asset;
  final String title;
  final String author;
}

/// 导入内容和阅读位置分开保存，翻页时无需重写整本书。
class ReaderLibrary {
  final List<LibraryBook> imported = [];

  /// 内置样书。id 固定在 9000 段，不会与按时间戳生成的手动导入书冲突。
  ///
  /// 默认留空：本仓库不附带任何受版权保护的书籍，首次启动是空书架，
  /// 由读者导入自己合法拥有的 EPUB / TXT。如需随包附带样书，把自己的
  /// EPUB 放进 `assets/books/`、在 pubspec.yaml 里声明，再在这里登记：
  ///
  /// ```dart
  /// BuiltinBookSpec(
  ///   id: 9001,
  ///   asset: 'assets/books/my_sample.epub',
  ///   title: '样书书名',
  ///   author: '作者',
  /// ),
  /// ```
  static const List<BuiltinBookSpec> builtinBooks = [];
  Future<void> _positionWrites = Future<void>.value();
  SharedPreferences? _prefs;
  bool _loaded = false;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final raw = await readLibrary();
    final decoded = <LibraryBook>[];
    if (separateBookRecords) {
      // 所有书记录放进同一次 isolate 批量解码：以前每本书各起一次 compute，
      // 书库几十本时冷启动会串行等几十次 isolate 启动。
      final records = await readBookRecords();
      if (records.isNotEmpty) {
        decoded.addAll(await compute(_decodeBookRecords, records));
      }
    }
    if (raw != null) {
      final legacy = await compute(_decodeLegacy, raw);
      if (separateBookRecords) {
        final ids = decoded.map((b) => b.book.id).toSet();
        final fresh = [
          for (final book in legacy)
            if (ids.add(book.book.id)) book,
        ];
        if (fresh.isNotEmpty) {
          // 迁移同样只起一次 isolate，再逐本落盘。
          final encoded = await compute(_encodeBookRecords, fresh);
          for (final book in fresh) {
            await writeBookRecord(book.book.id, encoded[book.book.id]!);
            decoded.add(book);
          }
        }
        await markLibraryMigrated();
      } else {
        decoded.addAll(legacy);
      }
    }
    decoded.sort((a, b) => b.book.id.compareTo(a.book.id));
    imported
      ..clear()
      ..addAll(decoded);
    _loaded = true;
  }

  /// 确保内置样书已进入书库。
  ///
  /// 返回新加入的条目；书库里已有这本书、资源缺失或解析失败时返回 null。
  /// 判定不依赖额外标记：用户手动导入过同一本书（id 不同）也会被识别并跳过，
  /// 清空书库后再次启动能重新补回。
  Future<LibraryBook?> ensureBuiltinBook(BuiltinBookSpec spec) async {
    if (!_loaded) return null;
    // 用户主动永久删除过内置样书：不再补回。
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    final deleted = prefs.getStringList(_deletedBuiltinsKey) ?? const <String>[];
    if (deleted.contains('${spec.id}')) return null;
    if (imported.any((b) => _matchesSpec(b, spec))) return null;
    final data = await rootBundle.load(spec.asset);
    final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    final epub = await compute(_parseEpubInBackground,
        (bytes: bytes, title: spec.title, directory: 'builtin_${spec.id}'));
    final entry = _buildEntry(spec.id, spec.title, epub.book,
        epub.chapterImages,
        declaredCover: epub.cover?.bytes);
    await _saveNewEntry(entry);
    imported.insert(0, entry);
    return entry;
  }

  BookData restore(BookData book) {
    final raw = _prefs?.getString('reader.position.${book.id}');
    if (raw == null) return book;
    try {
      final p = jsonDecode(raw) as Map<String, dynamic>;
      return book.copyWith(
        hasReadingProgress: true,
        lastReadChapter: p['chapter'] as int,
        lastReadOffset: p['offset'] as int,
        lastReadPage: p['page'] as int,
      );
    } catch (_) {
      return book;
    }
  }

  bool hasPosition(int id) =>
      _prefs?.containsKey('reader.position.$id') ?? false;

  Future<void> savePosition(int id, int chapter, int offset, int page) {
    final value =
        jsonEncode({'chapter': chapter, 'offset': offset, 'page': page});
    _positionWrites = _positionWrites.catchError((Object _) {}).then((_) async {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      if (!await prefs.setString('reader.position.$id', value)) {
        throw StateError('无法保存阅读进度');
      }
    });
    return _positionWrites;
  }

  Future<LibraryBook?> pickAndImport() async {
    if (!_loaded) throw StateError('本地书库尚未成功读取，请重新启动后重试');
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(
        label: '电子书',
        extensions: kBookImportExtensions,
        mimeTypes: [
          'application/epub+zip',
          'text/plain',
          'text/html',
          'application/xhtml+xml',
          'text/markdown',
          'text/x-markdown',
          'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
          'application/x-fictionbook+xml',
          'application/rtf',
          'text/rtf',
        ],
        uniformTypeIdentifiers: [
          'org.idpf.epub-container',
          'public.plain-text',
          'public.html',
          'net.daringfireball.markdown',
          'org.openxmlformats.wordprocessingml.document',
          'public.rtf',
        ],
      ),
    ]);
    if (file == null) return null;
    final name = file.name;
    if (!isSupportedBookFile(name)) {
      throw const FormatException(
          '不支持的文件格式，请选择 $kSupportedFormatsLabel 文件');
    }
    final id = DateTime.now().microsecondsSinceEpoch;
    final bytes = await file.readAsBytes();
    final dot = name.lastIndexOf('.');
    final fallback = dot > 0 ? name.substring(0, dot) : name;
    final parsed = await compute(_parseImportInBackground,
        (bytes: bytes, fileName: name, title: fallback, directory: 'book_$id'));
    final images = parsed.chapterImages;
    final declaredCover = parsed.cover?.bytes;
    final chapters = [
      for (final c in parsed.book.chapters)
        ChapterData(
            index: c.index,
            title: c.title,
            content: c.content,
            images: [
              for (final image in images[c.index] ?? const <EpubImage>[])
                InlineImage(
                    path: image.path,
                    intrinsicWidth: image.width,
                    intrinsicHeight: image.height,
                    bytes: image.bytes),
            ]),
    ];
    final entry = LibraryBook(
        BookData(
            id: id,
            title: parsed.book.title.isEmpty ? fallback : parsed.book.title,
            author: parsed.book.author.isEmpty ? '未知作者' : parsed.book.author,
            totalChars: parsed.book.totalChars,
            coverBytes: declaredCover ?? _coverOf(chapters)),
        chapters);
    await _saveNewEntry(entry);
    imported.insert(0, entry);
    return entry;
  }

  /// 把解析结果转成书库条目；封面优先取出版方声明的封面，其次取第一张图页。
  static LibraryBook _buildEntry(int id, String fallbackTitle, ParsedBook parsed,
      Map<int, List<EpubImage>> images,
      {Uint8List? declaredCover}) {
    final chapters = [
      for (final c in parsed.chapters)
        ChapterData(
            index: c.index,
            title: c.title,
            content: c.content,
            images: [
              for (final image in images[c.index] ?? const <EpubImage>[])
                InlineImage(
                    path: image.path,
                    intrinsicWidth: image.width,
                    intrinsicHeight: image.height,
                    bytes: image.bytes),
            ]),
    ];
    return LibraryBook(
        BookData(
            id: id,
            title: parsed.title.isEmpty ? fallbackTitle : parsed.title,
            author: parsed.author.isEmpty ? '未知作者' : parsed.author,
            totalChars: parsed.totalChars,
            coverBytes: declaredCover ?? _coverOf(chapters)),
        chapters);
  }

  /// 同一本书：内置 id 相同，或题名去标点空格后相同/互相包含
  /// （兼容用户先前手动导入、题名略有差异的同一本书）。
  static String _normalizeTitle(String value) => value
      .replaceAll(RegExp(r'[\s\p{P}\p{S}]', unicode: true), '')
      .toLowerCase();

  static bool _matchesSpec(LibraryBook book, BuiltinBookSpec spec) {
    if (book.book.id == spec.id) return true;
    final a = _normalizeTitle(book.book.title);
    final b = _normalizeTitle(spec.title);
    return a.isNotEmpty && b.isNotEmpty && (a == b || a.contains(b) || b.contains(a));
  }

  static const String _deletedBuiltinsKey = 'reader.builtin.deleted.v1';

  /// 永久删除一本书：书库记录、封面、阅读进度与书签一起清掉，不可恢复。
  ///
  /// 内置样书删除后会记一笔，下次启动不再自动补回；之后想再看只能重新导入。
  Future<void> deleteBook(int id) async {
    if (!_loaded) throw StateError('本地书库尚未成功读取，请重新启动后重试');
    final index = imported.indexWhere((b) => b.book.id == id);
    final removed = index >= 0 ? imported.removeAt(index) : null;
    try {
      if (separateBookRecords) {
        await deleteBookRecord(id);
      } else {
        await writeLibrary(await compute(_encodeLegacy, imported));
      }
    } catch (_) {
      if (index >= 0 && removed != null) imported.insert(index, removed);
      rethrow;
    }
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    await prefs.remove('reader.position.$id');
    await prefs.remove('reader.bookmarks.v1.$id');
    if (builtinBooks.any((spec) => spec.id == id)) {
      final deleted = <String>{
        ...?prefs.getStringList(_deletedBuiltinsKey),
        '$id',
      };
      await prefs.setStringList(_deletedBuiltinsKey, deleted.toList());
    }
  }

  /// 新书落盘。web 端整库一条记录，原生端每本一个文件。
  Future<void> _saveNewEntry(LibraryBook entry) async {
    if (separateBookRecords) {
      await writeBookRecord(
          entry.book.id, await compute(_encodeBookJson, entry));
    } else {
      await writeLibrary(await compute(_encodeLegacy, [entry, ...imported]));
    }
  }

  static Map<String, Object?> _encode(LibraryBook entry) => {
        'id': entry.book.id,
        'title': entry.book.title,
        'author': entry.book.author,
        'total': entry.book.totalChars,
        // 只有「封面页启发式取不到、但 OPF 明确声明了封面图」的书才单独存
        // 一份封面字节；其余书的封面仍能从 chapters 首图还原，不重复占空间。
        if (entry.book.coverBytes != null &&
            _coverOf(entry.chapters) == null)
          'cover': base64Encode(entry.book.coverBytes!),
        'chapters': [
          for (final c in entry.chapters)
            {
              'title': c.title,
              'content': c.content,
              'images': [
                for (final i in c.images)
                  {
                    'path': i.path,
                    'width': i.intrinsicWidth,
                    'height': i.intrinsicHeight,
                    'bytes': i.bytes == null ? null : base64Encode(i.bytes!),
                  },
              ],
            },
        ],
      };

  static LibraryBook _decode(Map<String, dynamic> m) {
    final chapters = (m['chapters'] as List<dynamic>).asMap().entries.map((e) {
      final c = e.value as Map<String, dynamic>;
      return ChapterData(
          index: e.key,
          title: c['title'] as String,
          content: c['content'] as String,
          images: [
            for (final v in c['images'] as List<dynamic>)
              _decodeImage(v as Map<String, dynamic>),
          ]);
    }).toList();
    final derivedCover = _coverOf(chapters);
    Uint8List? cover = derivedCover;
    final rawCover = m['cover'];
    if (cover == null && rawCover is String && rawCover.isNotEmpty) {
      try {
        cover = Uint8List.fromList(base64Decode(rawCover));
      } catch (_) {
        cover = null;
      }
    }
    return LibraryBook(
        BookData(
            id: m['id'] as int,
            title: m['title'] as String,
            author: m['author'] as String,
            totalChars: m['total'] as int,
            coverBytes: cover),
        chapters);
  }

  static InlineImage _decodeImage(Map<String, dynamic> m) => InlineImage(
        path: m['path'] as String,
        intrinsicWidth: (m['width'] as num).toDouble(),
        intrinsicHeight: (m['height'] as num).toDouble(),
        bytes: m['bytes'] == null
            ? null
            : Uint8List.fromList(base64Decode(m['bytes'] as String)),
      );

  static Uint8List? _coverOf(List<ChapterData> chapters) {
    if (chapters.isEmpty || chapters.first.images.isEmpty) return null;
    final first = chapters.first;
    if (first.title.toLowerCase().contains('cover') ||
        first.title.contains('封面') ||
        first.content.trim() == kImagePlaceholder) {
      return first.images.first.bytes;
    }
    return null;
  }
}

Future<ParsedEpub> _parseEpubInBackground(
        ({Uint8List bytes, String title, String directory}) input) =>
    parseEpub(input.bytes,
        fallbackTitle: input.title, imageDir: input.directory, inMemory: true);

Future<ParsedEpub> _parseImportInBackground(
        ({Uint8List bytes, String fileName, String title, String directory}) input) =>
    parseBookFile(input.bytes,
        fileName: input.fileName,
        fallbackTitle: input.title,
        imageDir: input.directory,
        inMemory: true);

String _encodeBookJson(LibraryBook book) =>
    jsonEncode(ReaderLibrary._encode(book));
String _encodeLegacy(List<LibraryBook> books) =>
    jsonEncode(books.map(ReaderLibrary._encode).toList());
LibraryBook _decodeBookJson(String raw) =>
    ReaderLibrary._decode(jsonDecode(raw) as Map<String, dynamic>);
List<LibraryBook> _decodeBookRecords(List<String> raws) =>
    [for (final raw in raws) _decodeBookJson(raw)];
Map<int, String> _encodeBookRecords(List<LibraryBook> books) =>
    {for (final book in books) book.book.id: _encodeBookJson(book)};
List<LibraryBook> _decodeLegacy(String raw) => [
      for (final record in jsonDecode(raw) as List<dynamic>)
        ReaderLibrary._decode(record as Map<String, dynamic>),
    ];
