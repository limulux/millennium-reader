import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/shelf/spine_painter.dart';
import 'package:paper_book_reader/shelf/spine_title.dart';

void main() {
  test('书脊保留卷号并与主标题分离', () {
    expect(spineTitleParts('故事 第12卷'), ('故事', '第12卷'));
    expect(spineTitleParts('小书痴的下克上：为了成为图书管理员不择手段！第一部 士兵的女儿 I'),
        ('小书痴的下克上', '第1卷'));
    expect(spineTitleParts('故事'), ('故事', null));
  });

  test('书脊名字只留纯名字：去掉符号、副标题、作者与状态词', () {
    expect(
        parseSpineTitle(
            '《小书痴的下克上：为了成为图书管理员不择手段！第一部 士兵的女儿 I》作者：香月美夜【完结】'),
        const SpineTitle('小书痴的下克上', 1,
            displayTitle: '小书痴的下克上 第一部 士兵的女儿',
            part: 1,
            partLabel: '第一部'));
    expect(parseSpineTitle('《故事》作者：某某【完结+番外】'), const SpineTitle('故事', null));
    expect(parseSpineTitle('故事（精校版）'), const SpineTitle('故事', null));
    expect(parseSpineTitle('故事_全本_20261213.txt'), const SpineTitle('故事', null));
    expect(parseSpineTitle('哈利·波特与魔法石'), const SpineTitle('哈利波特与魔法石', null));
    expect(parseSpineTitle('1984'), const SpineTitle('1984', null));
    expect(parseSpineTitle('故事！'), const SpineTitle('故事', null));
    expect(parseSpineTitle('书名（网络版）'), const SpineTitle('书名', null));
    expect(parseSpineTitle('《(XX同人)书名》作者：XX【完结】'),
        const SpineTitle('书名', null));
  });

  test('卷号识别：阿拉伯、中文、大写中文、罗马数字与上下册', () {
    expect(parseSpineTitle('故事 第12卷'), const SpineTitle('故事', 12));
    expect(parseSpineTitle('故事（第3卷）'), const SpineTitle('故事', 3));
    expect(parseSpineTitle('故事 卷十二'), const SpineTitle('故事', 12));
    expect(parseSpineTitle('故事 第十一卷'), const SpineTitle('故事', 11));
    expect(parseSpineTitle('故事 第壹册'), const SpineTitle('故事', 1));
    // 裸罗马数字现在也算「第几部」（partLabel 统一成中文）。
    expect(parseSpineTitle('故事 III'),
        const SpineTitle('故事', 3, part: 3, partLabel: '第三部'));
    expect(parseSpineTitle('故事 Vol.4'), const SpineTitle('故事', 4));
    expect(parseSpineTitle('故事 上册'), const SpineTitle('故事', 1));
    expect(parseSpineTitle('故事（中）'), const SpineTitle('故事', 2));
    expect(parseSpineTitle('故事（2）'),
        const SpineTitle('故事', 2, part: 2, partLabel: '第二部'));
    expect(parseSpineTitle('故事2'),
        const SpineTitle('故事', 2, part: 2, partLabel: '第二部'));
    expect(parseSpineTitle('故事 卷12'), const SpineTitle('故事', 12));
    expect(parseSpineTitle('小书痴的下克上 第一部 士兵的女儿 2'),
        const SpineTitle('小书痴的下克上', 2,
            displayTitle: '小书痴的下克上 第一部 士兵的女儿',
            part: 1,
            partLabel: '第一部'));
    expect(
        parseSpineTitle('斗破苍穹 第二部 演讲稿'),
        const SpineTitle('斗破苍穹', 2,
            displayTitle: '斗破苍穹 第二部 演讲稿',
            part: 2,
            partLabel: '第二部'));
    // 第X部与卷号并存：卷号优先于部名，部名连同后面的部内说明一起剥掉
    expect(
        parseSpineTitle('故事 第二部 第3卷'),
        const SpineTitle('故事', 3,
            displayTitle: '故事 第二部', part: 2, partLabel: '第二部'));
    expect(
        parseSpineTitle('故事 第二部 第三卷'),
        const SpineTitle('故事', 3,
            displayTitle: '故事 第二部', part: 2, partLabel: '第二部'));
    expect(
        parseSpineTitle('故事 第二部 下册'),
        const SpineTitle('故事', 3,
            displayTitle: '故事 第二部', part: 2, partLabel: '第二部'));
    expect(
        parseSpineTitle('故事 第一部 士兵的女儿 I'),
        const SpineTitle('故事', 1,
            displayTitle: '故事 第一部 士兵的女儿',
            part: 1,
            partLabel: '第一部'));
    expect(parseSpineTitle('故事 第三部'),
        const SpineTitle('故事', 3,
            displayTitle: '故事 第三部', part: 3, partLabel: '第三部'));
  });

  test('第X部保留在书脊显示名里，系列名仍共用同一装帧', () {
    final a = parseSpineTitle('小书痴的下克上 第一部 士兵的女儿 I');
    final b = parseSpineTitle('小书痴的下克上 第二部 神殿的见习生 II');
    // 显示名包含第几部与部名，系列纯名字不变（同系列同色）。
    expect(a.spineName, '小书痴的下克上 第一部 士兵的女儿');
    expect(b.spineName, '小书痴的下克上 第二部 神殿的见习生');
    expect(a.title, b.title);
    expect(a.part, 1);
    expect(b.part, 2);
    // 带冒号副标题时，部名在冒号之后也不能丢。
    expect(
        parseSpineTitle('小书痴的下克上：为了成为图书管理员不择手段！第二部 神殿的见习生 II')
            .spineName,
        '小书痴的下克上 第二部 神殿的见习生');
    // 没有第X部时显示名退回系列纯名字。
    expect(parseSpineTitle('故事 第12卷').spineName, '故事');
  });

  test('书脊短标签：约 10 字，有第X部时优先保留、不拆散', () {
    expect(parseSpineTitle('小书痴的下克上：为了成为图书管理员不择手段！第一部 士兵的女儿 I')
        .spineLabel(), '小书痴的下克上 第一部');
    expect(parseSpineTitle('小书痴的下克上 第二部 神殿的见习生 II').spineLabel(),
        '小书痴的下克上 第二部');
    expect(parseSpineTitle('斗破苍穹 第二部 演讲稿').spineLabel(), '斗破苍穹 第二部');
    expect(parseSpineTitle('明朝那些事儿 第一部 洪武大帝').spineLabel(), '明朝那些事儿 第一部');
    expect(parseSpineTitle('故事 第一部 士兵的女儿 I').spineLabel(), '故事 第一部');
    // 主书名太长时截主书名，让「第X部」始终出现。
    expect(
        parseSpineTitle('在异世界获得超强能力的我在现实世界照样无敌 第二部 副标题')
            .spineLabel(),
        '在异世界获得超 第二部');
    // 没有部号：截到 10 字，被截断时末尾留一个空格（不画省略号）。
    expect(
        parseSpineTitle('一个很长很长的中文书名用来测试多列竖排显示效果到底如何').spineLabel(),
        '一个很长很长的中文书 ');
    expect(parseSpineTitle('在异世界获得超强能力的我在现实世界照样无敌').spineLabel(),
        '在异世界获得超强能力 ');
    expect(parseSpineTitle('三体').spineLabel(), '三体');
    expect(parseSpineTitle('故事 第12卷').spineLabel(), '故事');
    // 英文：按整词截断，不在单词中间切开。
    expect(parseSpineTitle('The Lord of the Rings Vol.2').spineLabel(), 'The Lord ');
    expect(parseSpineTitle('The Great Gatsby').spineLabel(), 'The Great ');
    expect(parseSpineTitle('Dune 沙丘').spineLabel(), 'Dune 沙丘');
    // 括号里的第X部也不能丢（括号清理后回退到原始串再找）。
    final bracketed = parseSpineTitle('小书痴的下克上（第二部 神殿的见习生）');
    expect(bracketed.partLabel, '第二部');
    expect(bracketed.spineLabel(), '小书痴的下克上 第二部');
  });

  test('中文数字解析：小写与大写', () {
    expect(parseChineseNumber('一'), 1);
    expect(parseChineseNumber('十'), 10);
    expect(parseChineseNumber('十二'), 12);
    expect(parseChineseNumber('二十'), 20);
    expect(parseChineseNumber('一百零五'), 105);
    expect(parseChineseNumber('两千零三'), 2003);
    expect(parseChineseNumber('壹'), 1);
    expect(parseChineseNumber('拾贰'), 12);
    expect(parseChineseNumber('壹佰'), 100);
    expect(parseChineseNumber('三三'), null);
  });

  test('英文书名保留单词空格，拉丁书名判定为横排', () {
    expect(parseSpineTitle('The Great Gatsby').title, 'The Great Gatsby');
    expect(parseSpineTitle('The Great Gatsby Vol.2'),
        const SpineTitle('The Great Gatsby', 2));
    expect(parseSpineTitle('To Kill a Mockingbird').title,
        'To Kill a Mockingbird');
    expect(isLatinTitle('The Great Gatsby'), true);
    expect(isLatinTitle('1984'), true);
    expect(isLatinTitle('三国演义'), false);
    expect(isLatinTitle('小书痴的下克上'), false);
    // 中英混合：只要含汉字就竖排，不能被误判成英文横排。
    expect(isLatinTitle('龙族IV'), false);
    expect(isLatinTitle('S级怪物'), false);
    expect(isLatinTitle('Dune 沙丘'), false);
  });

  test('罗马数字只接受严格写法', () {
    expect(parseRomanNumeral('IV'), 4);
    expect(parseRomanNumeral('IX'), 9);
    expect(parseRomanNumeral('XIV'), 14);
    expect(parseRomanNumeral('CIVIL'), null);
    expect(parseRomanNumeral('ABC'), null);
  });

  test('自然排序：阿拉伯数字、罗马数字、中文数字都按数值排', () {
    final volumeList = ['故事 第10卷', '故事 第2卷', '故事 第1卷'];
    volumeList.sort(compareShelfTitles);
    expect(volumeList, ['故事 第1卷', '故事 第2卷', '故事 第10卷']);

    final mixed = ['书 第4卷', '书 第三卷', '书 第2卷', '书 第一卷'];
    mixed.sort(compareShelfTitles);
    expect(mixed, ['书 第一卷', '书 第2卷', '书 第三卷', '书 第4卷']);

    final upper = ['书 第拾卷', '书 第壹卷', '书 第拾壹卷', '书 第贰卷'];
    upper.sort(compareShelfTitles);
    expect(upper, ['书 第壹卷', '书 第贰卷', '书 第拾卷', '书 第拾壹卷']);

    final roman = ['卷 X', '卷 II', '卷 IV', '卷 I', '卷 III'];
    roman.sort(compareShelfTitles);
    expect(roman, ['卷 I', '卷 II', '卷 III', '卷 IV', '卷 X']);

    final natural = ['书10', '书2', '书1'];
    natural.sort(compareShelfTitles);
    expect(natural, ['书1', '书2', '书10']);

    final series = ['故事 第2卷', '故事', '故事 第1卷'];
    series.sort(compareShelfTitles);
    expect(series, ['故事', '故事 第1卷', '故事 第2卷']);

    // 同系列先按第X部，再按卷；不会把第二部第1卷排到第一部第2卷前面。
    final parts = [
      '故事 第二部 第1卷',
      '故事 第一部 第2卷',
      '故事 第一部 第1卷',
      '故事 第二部 第2卷',
    ];
    parts.sort(compareShelfTitles);
    expect(parts, [
      '故事 第一部 第1卷',
      '故事 第一部 第2卷',
      '故事 第二部 第1卷',
      '故事 第二部 第2卷',
    ]);
  });

  test('第X部与卷号并存的边界：部后裸数字/中置数字当卷号，纯部号不重复', () {
    // 部号后紧跟的裸数字是这一部的卷号，不是部名（与「第二部 第3卷」一致）。
    expect(
        parseSpineTitle('故事 第二部 3'),
        const SpineTitle('故事', 3,
            displayTitle: '故事 第二部', part: 2, partLabel: '第二部'));
    expect(
        parseSpineTitle('故事 第二部3'),
        const SpineTitle('故事', 3,
            displayTitle: '故事 第二部', part: 2, partLabel: '第二部'));
    expect(
        parseSpineTitle('故事 第二部 3 演讲稿'),
        const SpineTitle('故事', 3,
            displayTitle: '故事 第二部 演讲稿', part: 2, partLabel: '第二部'));
    expect(parseSpineTitle('故事 第二部 3 个故事').volume, 2,
        reason: '「3 个故事」的量词数字不是卷号');
    // 书名只有部号时，显示与短标签都不再叠加成「第二部 第二部」。
    final onlyPart = parseSpineTitle('第2部 第3卷');
    expect(onlyPart.volume, 3);
    expect(onlyPart.partLabel, '第二部');
    expect(onlyPart.spineLabel(), '第二部');
    expect(parseSpineTitle('第2部').spineLabel(), '第二部');
  });
}
