import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/library/shelf_title_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('书架标题：默认「纸质书架」，留空/纯空格恢复默认', () {
    expect(ShelfTitleStore.normalize(null), '纸质书架');
    expect(ShelfTitleStore.normalize(''), '纸质书架');
    expect(ShelfTitleStore.normalize('   '), '纸质书架');
    expect(ShelfTitleStore.normalize('  夜  的\n书房 '), '夜 的 书房');
  });

  test('书架标题限长 14 字，不截出半截空白', () {
    const long = '一二三四五六七八九十一二三四五六';
    expect(ShelfTitleStore.normalize(long).length, ShelfTitleStore.maxChars);
    expect(ShelfTitleStore.normalize('  短名  '), '短名');
  });

  test('书架标题保存后可恢复；保存默认标题会清掉自定义记录', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ShelfTitleStore();
    expect(await store.load(), '纸质书架');

    await store.save('  我的夜书房  ');
    expect(await store.load(), '我的夜书房');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('reader.shelf.title.v1'), '我的夜书房');

    await store.save('   ');
    expect(await store.load(), '纸质书架');
    expect(prefs.getString('reader.shelf.title.v1'), isNull);
  });
}
