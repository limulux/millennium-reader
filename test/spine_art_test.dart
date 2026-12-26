// 书脊美术 / 书架边框光线的纯绘制测试（不依赖截图）。
//
// 覆盖：装帧款式稳定选择、字色/行距调整、书脊各款式可绘制、
// 以及「柔光只落背板内腔」的像素级验证（立梃/顶冠/层板不被提亮）。
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/randomness/seeded_rng.dart';
import 'package:paper_book_reader/shelf/spine_painter.dart';
import 'package:paper_book_reader/shelf/spine_title.dart'
    show parseSpineTitle, shelfBaseColor;
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:paper_book_reader/theme/shelf_theme.dart';

double _luma(ByteData data, int width, int x, int y) {
  final o = (y * width + x) * 4;
  return 0.2126 * data.getUint8(o) +
      0.7152 * data.getUint8(o + 1) +
      0.0722 * data.getUint8(o + 2);
}

bool _samePixel(ByteData a, ByteData b, int width, int x, int y) {
  final o = (y * width + x) * 4;
  for (var i = 0; i < 4; i++) {
    if (a.getUint8(o + i) != b.getUint8(o + i)) return false;
  }
  return true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('装帧款式由 seed 稳定决定，三种款式都会被用到', () {
    for (var id = 1; id <= 40; id++) {
      final seed = staticSeed(id, 0);
      // 抽出 / 放回 / bake 前后 seed 相同 → 款式必须一致。
      expect(spineBindingStyleForSeed(seed), spineBindingStyleForSeed(seed),
          reason: 'id=$id');
      expect(
        spineBindingStyleForSeed(staticSeed(id, 0)),
        spineBindingStyleForSeed(staticSeed(id, 0)),
      );
    }
    final seen = <SpineBindingStyle>{
      for (var i = 0; i < 200; i++)
        spineBindingStyleForSeed(mix32(i ^ 0x9E3779B9)),
    };
    expect(seen.length, SpineBindingStyle.values.length,
        reason: '三种装帧款式都应能出现');
  });

  test('字色：深布面暖象牙金、浅赭布面提亮；三种款式不改底色', () {
    const brass = Color(0xFFD9B26A);
    const warm = Color(0xFFFFC98B);
    final dark = spineFoilInk(const Color(0xFF33503F), brass, warm);
    final light = spineFoilInk(const Color(0xFFA57A44), brass, warm);
    // 深色布：暖金（R>G>B），比 brass 亮，但不到刺眼的近白。
    expect(dark.r, greaterThan(dark.g));
    expect(dark.g, greaterThan(dark.b));
    expect(dark.computeLuminance(), greaterThan(brass.computeLuminance()));
    expect(dark.computeLuminance(), lessThan(0.90));
    // 浅赭布：再提亮一档，避免「金压金」看不清。
    expect(light.computeLuminance(), greaterThan(dark.computeLuminance()));
    expect(spineClothIsLight(const Color(0xFFA57A44)), isTrue);
    for (final c in ShelfTheme.standard.palette) {
      if (c == const Color(0xFFA57A44)) continue;
      expect(spineClothIsLight(c), isFalse, reason: '$c');
    }
    // 底色规则没有被款式影响：同系列同色。
    const a = BookData(id: 1, title: '小书痴的下克上 第一部', author: 'x');
    const b = BookData(id: 2, title: '小书痴的下克上 第二部', author: 'x');
    expect(shelfBaseColor(ShelfTheme.standard, a),
        shelfBaseColor(ShelfTheme.standard, b));
  });

  test('行距/列距加宽后书名仍完整放得下，短名字号略大', () {
    expect(kSpineLineFactor, greaterThanOrEqualTo(1.08));
    expect(kSpineColumnFactor, greaterThanOrEqualTo(1.17));
    for (final n in <int>[1, 2, 5, 9, 10, 16, 27, 60]) {
      for (final w in <double>[20.0, 30.0, 46.0]) {
        for (final hasVol in <bool>[false, true]) {
          final f = fitSpineTitle(
              charCount: n, width: w, height: 195, hasVolume: hasVol);
          final reason = 'n=$n w=$w hasVolume=$hasVol';
          expect(f.capacity, greaterThanOrEqualTo(n), reason: reason);
          expect(f.blockHeight, lessThanOrEqualTo(f.usableHeight + 1e-6),
              reason: reason);
          expect(f.blockWidth, lessThanOrEqualTo(f.usableWidth + 1e-6),
              reason: reason);
          expect(
            f.usableHeight,
            moreOrLessEquals(
                spineTitleBottom(195, hasVol) - spineTitleTop(195),
                epsilon: 1e-9),
          );
        }
      }
    }
    // 两个字的短名不再被 .66w 卡死：30 宽的书脊可到 .70w = 21px。
    final short =
        fitSpineTitle(charCount: 2, width: 30, height: 195, hasVolume: false);
    expect(short.fontSize, closeTo(21.0, 1e-6));
  });

  test('部号与卷号同源时底部大数字让位，真正的卷号仍保留', () {
    bool shows(String t) => spineShowsVolumeNumber(parseSpineTitle(t));
    // 裸数字 / 罗马 / 显式第X部：标签里已有「第N部」→ 底部不再重复大数字。
    expect(shows('故事 II'), isFalse);
    expect(shows('故事 2'), isFalse);
    expect(shows('故事 第2部'), isFalse);
    final t = parseSpineTitle('故事 II');
    expect(t.partLabel, '第二部');
    expect(t.volume, 2);
    expect(t.spineLabel(), contains('第二部'));
    // 真正的卷号：必须保留底部数字。
    expect(shows('龙族 第4卷'), isTrue);
    expect(shows('故事 第12册'), isTrue);
    expect(shows('斗破苍穹 第2卷'), isTrue);
    // 部号 + 不同卷号：保留卷号（2），部号（第三部）在标签里。
    expect(shows('小书痴的下克上 第三部 第2卷'), isTrue);
    // 普通无卷号书：没有底部数字，上下双线呼应。
    expect(shows('三体'), isFalse);
  });

  test('三种款式 × 有无卷号 × 窄/宽书脊都能画且不越界', () async {
    final titles = <String>[
      '三体',
      '在异世界获得超强能力',
      'The Great Gatsby',
      '龙族 第4卷',
    ];
    for (var id = 1; id <= 12; id++) {
      final book = BookData(
        id: id,
        title: titles[id % titles.length],
        author: 'x',
        totalChars: 200000,
      );
      for (final w in <double>[22.0, 32.0, 46.0]) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        SpinePainter(
          book: book,
          theme: BookTheme.standard,
          shelfTheme: ShelfTheme.standard,
          seed: staticSeed(id, 0),
        ).paint(canvas, Size(w, 195));
        final picture = recorder.endRecording();
        final image = await picture.toImage(w.round(), 195);
        expect(image.width, w.round());
        expect(image.height, 195);
        image.dispose();
        picture.dispose();
      }
    }
  });

  test('柔光只落在背板内腔：立梃 / 顶冠 / 层板像素不被提亮', () async {
    const w = 360, h = 240;
    const size = Size(w * 1.0, h * 1.0);
    const theme = ShelfTheme.standard;

    Future<ByteData> render({required bool withLamp, required double viewportTop}) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      WoodShelfPainter(
        shelfTheme: theme,
        theme: BookTheme.standard,
        rowIndex: 0,
        rowHeight: h.toDouble(),
      ).paint(canvas, size);
      if (withLamp) {
        ShelfLampPainter(
          shelfTheme: theme,
          viewportTop: viewportTop,
          viewportHeight: 800,
          insetLeft: kShelfStileWidth,
          insetRight: kShelfStileWidth,
          insetTop: kShelfCrownHeight,
          insetBottom: theme.boardThickness,
        ).paint(canvas, size);
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(w, h);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      picture.dispose();
      return data!;
    }

    // viewportTop 覆盖三种姿势：这一排恰好在视口顶部、被滚到下方、被滚到上方。
    // 裁剪必须跟着「这一排的局部坐标」走；否则一滚动柔光就会漏到木框上。
    for (final viewportTop in <double>[0, 120, -80]) {
      final base = await render(withLamp: false, viewportTop: viewportTop);
      final lit = await render(withLamp: true, viewportTop: viewportTop);

      // 木框上：一个像素都不该被柔光改掉（顶冠 / 左立梃 / 右立梃 / 层板）。
      final framePixels = <(int, int, String)>[
        (180, 3, '顶冠'),
        (180, 9, '顶冠'),
        (2, 80, '左立梃受光边'),
        (5, 120, '左立梃面'),
        (356, 80, '右立梃'),
        (358, 150, '右立梃暗边'),
        (180, 236, '层板前沿'),
        (60, 232, '层板面'),
      ];
      for (final (x, y, label) in framePixels) {
        expect(_samePixel(base, lit, w, x, y), isTrue,
            reason: 'viewportTop=$viewportTop $label ($x,$y) 不应被柔光罩到');
      }

      // 内腔背板：应当被暖光提亮（否则灯就失效了）。
      // 取视口内的内腔点（viewportTop=-80 时，y<80 已在视口之外、不参与绘制）。
      final interior = <(int, int)>[(180, 120), (260, 160)];
      for (final (x, y) in interior) {
        expect(_luma(lit, w, x, y),
            greaterThan(_luma(base, w, x, y) + 1.0),
            reason: 'viewportTop=$viewportTop 背板 ($x,$y) 应被灯池提亮');
      }
    }

    // inset 变化要触发重绘（否则滚动/换主题后裁剪不更新）。
    const a = ShelfLampPainter(shelfTheme: theme, insetTop: 0);
    const b = ShelfLampPainter(shelfTheme: theme, insetTop: 12);
    expect(b.shouldRepaint(a), isTrue);
    const c = ShelfLampPainter(shelfTheme: theme, insetBottom: 0);
    const d = ShelfLampPainter(shelfTheme: theme, insetBottom: 14);
    expect(d.shouldRepaint(c), isTrue);
  });
}
