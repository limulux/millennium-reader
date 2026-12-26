import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/library/reader_library.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TempPathProvider extends PathProviderPlatform {
  _TempPathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
}

Map<String, Object?> _record({
  required int id,
  required String title,
  String content = '正文',
  String? coverBase64,
}) =>
    {
      'id': id,
      'title': title,
      'author': '作者',
      'total': content.length,
      if (coverBase64 != null) 'cover': coverBase64,
      'chapters': [
        {
          'title': '第一章',
          'content': content,
          'images': <Object?>[],
        },
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory recordsDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('paper_reader_batch_');
    PathProviderPlatform.instance = _TempPathProvider(tempDir.path);
    SharedPreferences.setMockInitialValues({});
    recordsDir = Directory('${tempDir.path}/reader_library.json.books');
    await recordsDir.create(recursive: true);
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('多本书的分文件记录一次全部读回，按 id 倒序并还原封面', () async {
    final cover = base64Encode([1, 2, 3, 4]);
    await File('${recordsDir.path}/11.json').writeAsString(jsonEncode(
        _record(id: 11, title: '甲书', content: '甲书正文', coverBase64: cover)));
    await File('${recordsDir.path}/22.json').writeAsString(
        jsonEncode(_record(id: 22, title: '乙书', content: '乙书正文')));
    await File('${recordsDir.path}/33.json').writeAsString(
        jsonEncode(_record(id: 33, title: '丙书', content: '丙书正文')));

    final library = ReaderLibrary();
    await library.load();

    expect(library.imported.map((b) => b.book.id), [33, 22, 11]);
    expect(library.imported.map((b) => b.book.title), ['丙书', '乙书', '甲书']);
    expect(library.imported[1].chapters.single.content, '乙书正文');
    // 没有封面图页时取记录里单独的 cover 字段。
    expect(library.imported.last.book.coverBytes, [1, 2, 3, 4]);
    expect(library.imported.first.book.coverBytes, isNull);
  });

  test('旧版整库 JSON 一次迁移成每本一个记录文件，重启后仍能读回', () async {
    final legacy = [
      _record(id: 101, title: '旧甲', content: '旧甲正文'),
      _record(id: 202, title: '旧乙', content: '旧乙正文'),
    ];
    await File('${tempDir.path}/reader_library.json')
        .writeAsString(jsonEncode(legacy));

    final library = ReaderLibrary();
    await library.load();
    expect(library.imported.map((b) => b.book.id), [202, 101]);
    expect(library.imported.first.chapters.single.content, '旧乙正文');

    final files = recordsDir
        .listSync()
        .whereType<File>()
        .map((f) => f.path.replaceAll('\\', '/').split('/').last)
        .toSet();
    expect(files, {'101.json', '202.json'});

    // 重启：旧库已标记迁移，直接读分文件记录。
    final restarted = ReaderLibrary();
    await restarted.load();
    expect(restarted.imported.map((b) => b.book.id), [202, 101]);
    expect(restarted.imported.last.chapters.single.content, '旧甲正文');
  });
}
