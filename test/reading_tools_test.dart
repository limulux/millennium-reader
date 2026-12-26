import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:paper_book_reader/library/reading_tools.dart';
import 'package:paper_book_reader/models/book_data.dart';

void main() {
  test('全文搜索返回可恢复的章节偏移并限制结果数量', () {
    const chapters = [
      ChapterData(index: 0, title: '一', content: '春天到了，春天很美。'),
      ChapterData(index: 1, title: '二', content: '春天又来了。'),
    ];
    final hits = searchChapters(chapters, '春天', limit: 2);
    expect(hits.length, 2);
    expect(hits.first.chapter, 0);
    expect(hits.first.offset, 0);
    expect(hits.last.offset, 5);
    expect(searchChapters(chapters, '  '), isEmpty);
  });

  test('书签和归档独立保存且可恢复', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReadingToolsStore();
    await store.saveBookmarks(7, [const ReadingLocation(2, 15, '第三章')]);
    await store.saveArchived({7});
    final marks = await store.bookmarks(7);
    expect(marks.single.offset, 15);
    expect(await store.archived(), {7});
    await store.saveArchived({});
    expect(await store.archived(), isEmpty);
    expect((await store.bookmarks(7)).length, 1);
  });
}
