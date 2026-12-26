import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/library/shelf_order.dart';
import 'package:paper_book_reader/models/book_data.dart';

void main() {
  test('书架按阅读记录、导入时间和书名稳定排序', () {
    const books = [
      BookData(id: 1, title: 'B', author: 'Y'),
      BookData(id: 3, title: 'A', author: 'Z'),
      BookData(id: 2, title: 'C', author: 'X'),
    ];
    expect(sortShelfBooks(books, ShelfOrder.recent, [1, 2]).map((b) => b.id), [1, 2, 3]);
    expect(sortShelfBooks(books, ShelfOrder.added, []).map((b) => b.id), [3, 2, 1]);
    expect(sortShelfBooks(books, ShelfOrder.title, []).map((b) => b.id), [3, 1, 2]);
    expect(sortShelfBooks(books, ShelfOrder.author, []).map((b) => b.id), [2, 1, 3]);
  });

  test('按书名排序：同系列按卷号（数字、中文、大写、罗马）自然排', () {
    const books = [
      BookData(id: 1, title: '《故事》第10卷', author: '甲'),
      BookData(id: 2, title: '故事 第2卷', author: '甲'),
      BookData(id: 3, title: '故事 第一卷', author: '甲'),
      BookData(id: 4, title: '故事 II', author: '甲'),
      BookData(id: 5, title: '故事 第壹卷', author: '甲'),
    ];
    final sorted = sortShelfBooks(books, ShelfOrder.title, []).map((b) => b.id);
    // 一卷：第壹卷(5)、第一卷(3) 同卷再按原始标题；
    // 二卷：故事 II(4) 在 第2卷(2) 前；第10卷(1) 最后。
    expect(sorted.toList(), [5, 3, 4, 2, 1]);
  });
}
