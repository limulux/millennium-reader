import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/features/reader/reader_navigation_sheets.dart';
import 'package:paper_book_reader/features/reader/reader_panel.dart';
import 'package:paper_book_reader/features/reader/reader_settings_sheet.dart';
import 'package:paper_book_reader/library/reading_tools.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('设置分类切换并保存音量', (tester) async {
    SharedPreferences.setMockInitialValues({});
    // 声音 tab 现在多了场景列表；给足高度，两条音量滑杆才都在视口里构建。
    tester.view.physicalSize = const Size(800, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: Scaffold(body: ReaderSettingsSheet())),
    ));
    await tester.pump();
    expect(find.text('纸张颜色'), findsOneWidget);
    await tester.tap(find.text('声音触感'));
    await tester.pump();
    expect(find.text('翻页声音'), findsOneWidget);
    expect(find.text('内置场景'), findsOneWidget);
    // 「声音触感」现在有两条独立音量：声音音量（翻页/取书/合书）与环境音音量。
    expect(find.byType(Slider), findsNWidgets(2));
    expect(find.text('环境音音量'), findsOneWidget);
    final sfxSlider = find.byKey(const ValueKey('sfx-volume-slider'));
    expect(sfxSlider, findsOneWidget);
    final slider = tester.widget<Slider>(sfxSlider);
    slider.onChanged!(0.4);
    await tester.pump();
    tester.widget<Slider>(sfxSlider).onChangeEnd!(0.4);
    await tester.pump();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('reader.preferences.v1.volume'), 0.4);
    expect(prefs.getDouble('reader.preferences.v1.ambienceVolume'), 0.8,
        reason: '保存时环境音音量保持自己的默认值，不跟着声音音量变');
  });

  testWidgets('目录筛选与进度跳转', (tester) async {
    const chapters = [
      ChapterData(index: 0, title: '第一章', content: '甲乙丙丁'),
      ChapterData(index: 1, title: '第二章', content: '戊己庚辛'),
    ];
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: ReaderContentsSheet(
      chapters: chapters,
      current: 0,
    ))));
    await tester.enterText(find.byType(TextField), '第二');
    await tester.pump();
    expect(find.text('第一章'), findsNothing);
    expect(find.text('第二章'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '不存在');
    await tester.pump();
    expect(find.text('没有匹配的章节'), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: ReaderProgressSheet(
      chapters: chapters,
      current: ReadingLocation(0, 0, '第一章'),
    ))));
    tester.widget<Slider>(find.byType(Slider)).onChanged!(0.75);
    await tester.pump();
    expect(find.text('第二章'), findsOneWidget);
    expect(find.text('全书进度 75%'), findsOneWidget);
  });

  testWidgets('横屏阅读菜单使用侧面板', (tester) async {
    tester.view.physicalSize = const Size(1100, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
      builder: (context) => TextButton(
        onPressed: () =>
            showReaderPanel<void>(context, (_) => const Text('面板')),
        child: const Text('打开'),
      ),
    ))));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('面板'), findsOneWidget);
  });
}
