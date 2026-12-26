import 'dart:convert';

import 'package:flutter/services.dart' show AssetManifest, rootBundle;

import '../layout/layout_types.dart';
import '../models/book_data.dart';

/// demo 用示例数据：纯内存，不碰数据库。
///
/// 文本为原创示例文字，用于验证分页、避头尾、孤行控制与翻页动画。
/// 另有一本由真实 EPUB 解析导出的测试书（assets/demo/epub_book.json），
/// 用来验证真实长文本的分页与翻章表现。
class DemoData {
  const DemoData._();

  /// 真实 EPUB 测试书的固定 id。
  // 新版样书包含图页，章节编号与旧版纯文本样书不同。
  static const int epubTestBookId = 101;

  /// 读取 assets/demo/epub_book.json（由 `tools/epub_to_json` 生成）。
  ///
  /// 文件缺失或损坏时返回 null —— demo 其余 6 本书照常可用。
  static Future<({BookData book, List<ChapterData> chapters})?>
      loadEpubTestBook() async {
    try {
      // 先查资源清单再加载：样书未随包发布时不必发两次必然 404 的请求。
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final assets = manifest.listAssets().toSet();
      String? path;
      for (final candidate in const [
        'assets/demo/epub_book_with_images.json',
        'assets/demo/epub_book.json',
      ]) {
        if (assets.contains(candidate)) {
          path = candidate;
          break;
        }
      }
      if (path == null) return null;
      final raw = await rootBundle.loadString(path);
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final list =
          (map['chapters'] as List<dynamic>).cast<Map<String, dynamic>>();
      final chapters = <ChapterData>[];
      for (var i = 0; i < list.length; i++) {
        final images = <InlineImage>[];
        for (final value in (list[i]['images'] as List<dynamic>? ?? const [])) {
          final image = value as Map<String, dynamic>;
          final path = image['asset'] as String;
          final data = await rootBundle.load(path);
          images.add(InlineImage(
            path: path,
            intrinsicWidth: (image['width'] as num).toDouble(),
            intrinsicHeight: (image['height'] as num).toDouble(),
            bytes:
                data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          ));
        }
        chapters.add(ChapterData(
          index: i,
          title: (list[i]['title'] as String?) ?? '第 ${i + 1} 章',
          content: (list[i]['content'] as String?) ?? '',
          images: images,
        ));
      }
      if (chapters.isEmpty) return null;
      final total = chapters.fold<int>(0, (s, c) => s + c.content.length);
      return (
        book: BookData(
          id: epubTestBookId,
          title: (map['title'] as String?) ?? '未知书名',
          author: (map['author'] as String?) ?? '',
          coverBytes: chapters.first.images.isEmpty
              ? null
              : chapters.first.images.first.bytes,
          totalChars: total,
          // 样书保留前置页，首次阅读从序章开始。
          lastReadChapter:
              chapters.length > 7 && chapters[7].title == '序章' ? 7 : 3,
        ),
        chapters: chapters,
      );
    } catch (_) {
      return null;
    }
  }

  static const List<String> _paperParagraphs = <String>[
    '纸是从水里捞出来的东西。工匠把帘子斜着插进纸槽，槽里的纤维散在水里，'
        '像一场还没落定的雪。帘子提起来，水从帘缝里漏下去，纤维留在帘面上，'
        '薄薄一层，湿着的时候几乎透明。',
    '这一层叫湿纸。它还不能碰，一碰就破。工匠把它翻过来，扣在另一张帘子上，'
        '两张帘子一上一下，像一次很轻的呼吸。揭帘的动作要快，'
        '快了纸会起皱，慢了纤维会重新散开。',
    '晾纸的时候，纸被刷在墙上，一叠一叠，像被风吹干的叶子。'
        '纸干之后会自己从墙上翘起来，发出很轻的、几乎听不见的声音。'
        '老师傅说，那是纸在说话。',
    '纸的厚薄取决于帘子的目数与抄纸的次数。抄一次叫单宣，抄两次叫二层，'
        '抄三次的纸拿在手里有分量，适合写大字，也适合做书的封面。'
        '薄的纸透光，对着窗子看，能看见帘子的纹路。',
    '好的纸有韧性。把它对折再展开，折痕处不会断裂，只是留下一道白色的线。'
        '这道线是纤维被压过的地方，也是纸张开始衰老的地方。'
        '书翻得多了，书页边缘会先从这里发软。',
    '所以做书的人对纸很挑剔。他们要纸既挺括又柔软：挺括，书才能立得住；'
        '柔软，翻页的时候才不会发出刺耳的声音。'
        '这两件事看起来矛盾，其实都指望同一件事——纤维的排列。',
  ];

  static const List<String> _bindingParagraphs = <String>[
    '装订的第一件事是折页。印好的大张纸对折再对折，折出十六页或者三十二页，'
        '折的时候要用骨刀压过折痕，压得实，书脊才挺。',
    '折好的页子叫书帖。一本书由很多书帖组成，书帖之间用线缝起来，'
        '线要穿过每一帖的折缝，一针一针，不能跳。'
        '跳了，书就会散。',
    '锁线之后是上胶。胶不能多，多了书脊会硬得像石头；也不能少，'
        '少了书帖之间会滑动。好的胶量让书脊既结实又能弯曲。',
    '然后是压平。书被压在两块木板之间，木板上再压石头。'
        '压过一夜，书帖之间的空气被挤出去，书变得平整而紧实。',
    '最后是包封面。封面的纸要比内页厚，边缘要折进去一点，'
        '折进去的那一圈叫飘口，它保护内页的边缘不被磨坏。',
    '一本装订得好的书，翻开的时候能平摊在桌上，不需要用手压着。'
        '这个特性叫「能摊平」，它取决于书脊的柔软度与锁线的方式。',
  ];

  static const List<String> _readingParagraphs = <String>[
    '读书的姿势有很多种。有的人喜欢端正地坐着，有的人喜欢歪在沙发里，'
        '还有人躺着举着书，举久了手臂会酸，但舍不得放下。',
    '纸书有一个屏幕没有的好处：它有厚度。厚度意味着进度是可以用手感知的——'
        '左手边是读过的，右手边是没读的，中间夹着的那一页就是当下。',
    '翻页的声音也是一种进度。读到入神的地方，翻页会变快，'
        '纸和纸摩擦的声音连成一片；读到需要停下来想的地方，翻页就慢了。',
    '书页的右下角常常会卷起来。那是被手指反复捏过的地方。'
        '一本书读得越多，卷角越明显，像树的年轮。',
    '光线落在纸上是漫反射。纸不会像屏幕那样发光，它只是把光借过来，'
        '再还回去。所以同一页书在清晨和黄昏是两个颜色。',
    '合上书的时候会有「啪」的一声。这一声很轻，但足够让人知道：'
        '这一段读完了。',
  ];

  static String _compose(List<String> base, int repeats, int seed) {
    final buffer = StringBuffer();
    for (var i = 0; i < repeats; i++) {
      final p = base[(i + seed) % base.length];
      buffer
        ..writeln(p)
        ..writeln();
    }
    return buffer.toString().trimRight();
  }

  static List<BookData> books() {
    return <BookData>[
      const BookData(
        id: 1,
        title: '纸的简史',
        author: '示例作者',
        totalChars: 86000,
      ),
      const BookData(
        id: 2,
        title: '装帧手记',
        author: '示例作者',
        totalChars: 132000,
      ),
      const BookData(
        id: 3,
        title: '读书的姿势',
        author: '示例作者',
        totalChars: 54000,
      ),
      const BookData(
        id: 4,
        title: '夜航船',
        author: '示例作者',
        totalChars: 210000,
      ),
      const BookData(
        id: 5,
        title: '墨与水',
        author: '示例作者',
        totalChars: 38000,
      ),
      const BookData(
        id: 6,
        title: '旧书店',
        author: '示例作者',
        totalChars: 95000,
      ),
    ];
  }

  static List<ChapterData> chaptersOf(int bookId) {
    switch (bookId) {
      case 1:
        return <ChapterData>[
          ChapterData(
            index: 0,
            title: '第一章 水里的纤维',
            content: _compose(_paperParagraphs, 14, 0),
          ),
          ChapterData(
            index: 1,
            title: '第二章 晾在墙上的纸',
            content: _compose(_paperParagraphs, 16, 3),
          ),
          ChapterData(
            index: 2,
            title: '第三章 折痕与年轮',
            content: _compose(_paperParagraphs, 12, 5),
          ),
        ];
      case 2:
        return <ChapterData>[
          ChapterData(
            index: 0,
            title: '第一章 折页',
            content: _compose(_bindingParagraphs, 15, 0),
          ),
          ChapterData(
            index: 1,
            title: '第二章 锁线与上胶',
            content: _compose(_bindingParagraphs, 14, 2),
          ),
        ];
      case 3:
        return <ChapterData>[
          ChapterData(
            index: 0,
            title: '第一章 厚度',
            content: _compose(_readingParagraphs, 15, 0),
          ),
          ChapterData(
            index: 1,
            title: '第二章 翻页的声音',
            content: _compose(_readingParagraphs, 13, 2),
          ),
        ];
      default:
        return <ChapterData>[
          ChapterData(
            index: 0,
            title: '第一章',
            content: _compose(_paperParagraphs, 12, bookId),
          ),
          ChapterData(
            index: 1,
            title: '第二章',
            content: _compose(_bindingParagraphs, 12, bookId),
          ),
        ];
    }
  }
}
