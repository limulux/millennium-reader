import 'package:shared_preferences/shared_preferences.dart';

import '../models/book_data.dart';
import '../shelf/spine_title.dart';

enum ShelfOrder { recent, added, title, author }

extension ShelfOrderLabel on ShelfOrder {
  String get label => switch (this) {
    ShelfOrder.recent => '最近阅读',
    ShelfOrder.added => '最近导入',
    ShelfOrder.title => '书名',
    ShelfOrder.author => '作者',
  };
}

List<BookData> sortShelfBooks(Iterable<BookData> books, ShelfOrder order, List<int> recent) {
  final rank = {for (var i = 0; i < recent.length; i++) recent[i]: i};
  final result = books.toList();
  result.sort((a, b) {
    int comparison;
    switch (order) {
      case ShelfOrder.recent:
        comparison = (rank[a.id] ?? 0x7fffffff).compareTo(rank[b.id] ?? 0x7fffffff);
      case ShelfOrder.added:
        comparison = b.id.compareTo(a.id);
      case ShelfOrder.title:
        // 自然排序：阿拉伯数字 / 罗马数字 / 中文数字（含大写壹贰叁）按数值比，
        // 同系列按卷号排；书名里混多少符号都不影响。
        comparison = compareShelfTitles(a.title, b.title);
      case ShelfOrder.author:
        comparison = compareNatural(a.author, b.author);
    }
    return comparison != 0 ? comparison : b.id.compareTo(a.id);
  });
  return result;
}

class ShelfOrderStore {
  static const _orderKey = 'reader.shelf.order.v1';
  static const _recentKey = 'reader.shelf.recent.v1';
  Future<(ShelfOrder, List<int>)> load() async {
    final prefs = await SharedPreferences.getInstance();
    final index = prefs.getInt(_orderKey) ?? 0;
    final order = index >= 0 && index < ShelfOrder.values.length ? ShelfOrder.values[index] : ShelfOrder.recent;
    final recent = (prefs.getStringList(_recentKey) ?? []).map(int.tryParse).whereType<int>().toList();
    return (order, recent);
  }
  Future<void> save(ShelfOrder order, List<int> recent) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_orderKey, order.index);
    await prefs.setStringList(_recentKey, recent.map((id) => '$id').toList());
  }
}
