import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/features/library/library_organizer_sheet.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/theme/book_theme.dart';

void main() {
  const books = <BookData>[
    BookData(id: 1, title: '甲书', author: '作者甲'),
    BookData(id: 2, title: '乙书', author: '作者乙'),
  ];

  Widget host({
    required Future<void> Function(BookData) onDelete,
    Set<int> archived = const <int>{},
  }) =>
      MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          extensions: const <ThemeExtension<dynamic>>[BookTheme.standard],
        ),
        home: Scaffold(
          body: LibraryOrganizerSheet(
            books: books,
            archived: archived,
            onChanged: (_) async {},
            onDelete: onDelete,
          ),
        ),
      );

  testWidgets('整理书架：永久删除需二次确认，确认后该行消失', (tester) async {
    final deleted = <int>[];
    await tester.pumpWidget(host(onDelete: (b) async => deleted.add(b.id)));
    await tester.pump();

    expect(find.text('甲书'), findsOneWidget);
    // 点第一行的垃圾桶
    await tester.tap(find.byIcon(Icons.delete_outline_rounded).first);
    await tester.pumpAndSettle();
    expect(find.text('永久删除这本书？'), findsOneWidget);
    expect(find.textContaining('无法恢复'), findsOneWidget);

    // 取消：不删
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(deleted, isEmpty);
    expect(find.text('甲书'), findsOneWidget);

    // 再来一次并确认
    await tester.tap(find.byIcon(Icons.delete_outline_rounded).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '永久删除'));
    await tester.pumpAndSettle();
    expect(deleted, [1]);
    expect(find.text('甲书'), findsNothing);
    expect(find.text('乙书'), findsOneWidget);
  });

  testWidgets('整理书架：删除失败时恢复该行并提示', (tester) async {
    await tester.pumpWidget(host(
      onDelete: (b) async => throw StateError('io'),
    ));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.delete_outline_rounded).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '永久删除'));
    await tester.pumpAndSettle();
    expect(find.text('甲书'), findsOneWidget);
    expect(find.text('删除失败，请重试'), findsOneWidget);
  });
}
