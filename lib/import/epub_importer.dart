import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../layout/layout_types.dart' show kImagePlaceholder;
import 'txt_importer.dart' show ChapterDraft, ParsedBook;
import 'image_header_size.dart';

/// EPUB 内嵌图（已落盘）。
class EpubImage {
  const EpubImage({
    required this.path,
    required this.width,
    required this.height,
    this.bytes,
  });

  final String path;
  final double width;
  final double height;
  final Uint8List? bytes;
}

class ParsedEpub {
  const ParsedEpub(
      {required this.book,
      required this.images,
      this.chapterImages = const <int, List<EpubImage>>{},
      this.cover});

  final ParsedBook book;
  final List<EpubImage> images;
  final Map<int, List<EpubImage>> chapterImages;

  /// 出版方声明的封面（EPUB3 `properties="cover-image"`、EPUB2
  /// `<meta name="cover">` 或 `<guide><reference type="cover">`）。
  ///
  /// 只在 OPF 明确声明、且（若指向封面页）那一页确实只有一张图、几乎没有
  /// 正文时才给出；绝不把任意第一章插图当封面。没有声明时为 null，
  /// 由书库的「封面页」兜底规则决定。
  final EpubImage? cover;
}

class _ManifestItem {
  const _ManifestItem(this.href, this.mediaType);
  final String href;
  final String mediaType;
}

/// 解析 EPUB：container.xml → OPF → spine → 按顺序读 XHTML，去标签保留段落。
///
/// 纯解析逻辑 + 文件写入，不碰 UI，可在 isolate 中运行。
/// 异步的原因：需要用引擎解码内嵌图以取得固有尺寸。
Future<ParsedEpub> parseEpub(
  Uint8List bytes, {
  required String fallbackTitle,
  required String imageDir,
  bool inMemory = false,
}) async {
  final archive = ZipDecoder().decodeBytes(bytes);
  final files = {
    for (final f in archive.files)
      if (f.isFile) f.name: f
  };

  ArchiveFile? find(String name) => files[name];

  // 1) container.xml → OPF 路径
  final containerFile = find('META-INF/container.xml');
  if (containerFile == null) {
    throw const FormatException('EPUB 缺少 META-INF/container.xml');
  }
  final containerDoc = XmlDocument.parse(
      utf8.decode(_bytesOf(containerFile), allowMalformed: true));
  final rootfiles = containerDoc.findAllElements('rootfile', namespace: '*');
  if (rootfiles.isEmpty) {
    throw const FormatException('container.xml 中没有 rootfile');
  }
  final opfPath = rootfiles.first.getAttribute('full-path');
  if (opfPath == null || opfPath.isEmpty) {
    throw const FormatException('rootfile 缺少 full-path');
  }

  // 2) OPF
  final opfFile = find(opfPath);
  if (opfFile == null) {
    throw FormatException('找不到 OPF 文件: $opfPath');
  }
  final opf =
      XmlDocument.parse(utf8.decode(_bytesOf(opfFile), allowMalformed: true));
  final opfDir = opfPath.contains('/')
      ? opfPath.substring(0, opfPath.lastIndexOf('/'))
      : '';

  String? meta(String name) {
    final nodes = opf.findAllElements(name, namespace: '*');
    if (nodes.isEmpty) return null;
    final text = nodes.first.innerText.trim();
    return text.isEmpty ? null : text;
  }

  final manifest = <String, _ManifestItem>{};
  for (final item in opf.findAllElements('item', namespace: '*')) {
    final id = item.getAttribute('id');
    final href = item.getAttribute('href');
    if (id == null || href == null) continue;
    manifest[id] = _ManifestItem(href, item.getAttribute('media-type') ?? '');
  }

  final spineIds = <String>[];
  for (final ref in opf.findAllElements('itemref', namespace: '*')) {
    final idref = ref.getAttribute('idref');
    if (idref != null) spineIds.add(idref);
  }

  // 2.5) 封面：只采信出版方在 OPF 里明确声明的封面（保守，不放宽到任意首图）。
  //      很多 EPUB 的封面图只挂在 manifest 上、不在 spine 里，或封面页是
  //      SVG 包图；这些书靠正文启发式永远拿不到封面，这里补上。
  String? coverHref;
  for (final item in opf.findAllElements('item', namespace: '*')) {
    final props = item.getAttribute('properties') ?? '';
    if (!props.split(RegExp(r'\s+')).contains('cover-image')) continue;
    coverHref = item.getAttribute('href');
    if (coverHref != null) break;
  }
  if (coverHref == null) {
    for (final m in opf.findAllElements('meta', namespace: '*')) {
      if ((m.getAttribute('name') ?? '').toLowerCase() != 'cover') continue;
      final content = m.getAttribute('content');
      if (content == null || content.isEmpty) continue;
      final item = manifest[content];
      // 标准写法 content 是 manifest 的 id；少数书直接写文件名。
      coverHref = item == null ? content : item.href;
      break;
    }
  }
  if (coverHref == null) {
    for (final ref in opf.findAllElements('reference', namespace: '*')) {
      if ((ref.getAttribute('type') ?? '').toLowerCase() != 'cover') continue;
      coverHref = ref.getAttribute('href');
      if (coverHref != null) break;
    }
  }

  EpubImage? cover;
  if (coverHref != null) {
    final path = _resolve(opfDir, coverHref);
    final file = find(path);
    if (file != null) {
      final lower = path.toLowerCase();
      const imageExts = <String>[
        '.jpg',
        '.jpeg',
        '.png',
        '.webp',
        '.gif',
        '.bmp',
        '.avif',
      ];
      Uint8List? data;
      var coverPath = path;
      if (imageExts.any(lower.endsWith)) {
        data = _bytesOf(file);
      } else if (lower.endsWith('.xhtml') ||
          lower.endsWith('.html') ||
          lower.endsWith('.htm')) {
        // 封面页：只有当这一页确实只放了一张图、且几乎没有正文时才认。
        final html = utf8.decode(_bytesOf(file), allowMalformed: true);
        final stripped = _stripNonContent(html);
        final srcs = <String>[
          for (final m in RegExp(r'''<img[^>]*src=["']([^"']+)["']''',
                  caseSensitive: false)
              .allMatches(stripped))
            m.group(1)!,
          for (final m in RegExp(r'''<image[^>]*href=["']([^"']+)["']''',
                  caseSensitive: false)
              .allMatches(stripped))
            m.group(1)!,
        ];
        final bodyText = _plainText(stripped);
        if (srcs.length == 1 && bodyText.length <= 160) {
          final imgPath = _resolve(_dirOf(path), srcs.first);
          final imgFile = find(imgPath);
          if (imgFile != null) {
            data = _bytesOf(imgFile);
            coverPath = imgPath;
          }
        }
      }
      if (data != null && data.isNotEmpty) {
        final size = imageHeaderSize(data);
        cover = EpubImage(
          path: coverPath,
          width: size.$1.toDouble(),
          height: size.$2.toDouble(),
          bytes: data,
        );
      }
    }
  }

  // 3) 按 spine 顺序读 XHTML
  final chapters = <ChapterDraft>[];
  final images = <EpubImage>[];
  final chapterImages = <int, List<EpubImage>>{};
  if (!inMemory) Directory(imageDir).createSync(recursive: true);

  for (final id in spineIds) {
    final item = manifest[id];
    if (item == null) continue;
    if (item.mediaType.isNotEmpty &&
        !item.mediaType.contains('html') &&
        !item.mediaType.contains('xml')) {
      continue;
    }
    final path = _resolve(opfDir, item.href);
    final file = find(path);
    if (file == null) continue;

    final html = utf8.decode(_bytesOf(file), allowMalformed: true);
    final pendingImages = <String>[];
    final text = _htmlToText(
      html,
      onImage: (src) {
        // 注意基准目录：XHTML 里的相对链接是相对**该 XHTML 文件**所在目录，
        // 不是相对 OPF 所在目录。用 opfDir 解析 `../Images/x.jpg` 会得到
        // `Images/x.jpg`（把 OEBPS 弹掉了）→ 内嵌图全部找不到。
        final imgPath = _resolve(_dirOf(path), src);
        final imgFile = find(imgPath);
        if (imgFile == null) return false;
        final data = _bytesOf(imgFile);
        // 注意必须写成 ${_extOf(imgPath)}：`$_extOf(...)` 会把 `_extOf`
        // 当成变量插值（插进去的是函数闭包的 toString），文件名直接非法。
        final outPath = '$imageDir/img_${images.length}${_extOf(imgPath)}';
        if (!inMemory) File(outPath).writeAsBytesSync(data);
        pendingImages.add(outPath);
        images.add(EpubImage(
            path: outPath, width: 0, height: 0, bytes: inMemory ? data : null));
        return true;
      },
    );

    // 只读取图片头，避免导入时解压整张高分辨率图片。
    for (var i = 0; i < pendingImages.length; i++) {
      final idx = images.length - pendingImages.length + i;
      final data =
          images[idx].bytes ?? File(pendingImages[i]).readAsBytesSync();
      final size = imageHeaderSize(data);
      images[idx] = EpubImage(
          path: pendingImages[i],
          width: size.$1.toDouble(),
          height: size.$2.toDouble(),
          bytes: inMemory ? data : null);
    }

    final trimmed = text.trim();
    if (trimmed.isEmpty) continue;
    // 标题取自正文块（h1–h6 / 短首段），并把这一行从正文里去掉，
    // 否则阅读器会在章节页顶部重复显示一次标题。
    final extracted = _extractTitle(html);
    final title = extracted ?? '第 ${chapters.length + 1} 章';
    final body =
        extracted == null ? trimmed : _dropFirstLine(trimmed, extracted);
    if (body.trim().isEmpty) continue;
    chapterImages[chapters.length] = images
        .skip(images.length - pendingImages.length)
        .toList(growable: false);
    chapters.add(ChapterDraft(
      index: chapters.length,
      title: title,
      content: body.trim(),
    ));
  }

  if (chapters.isEmpty) {
    chapters.add(const ChapterDraft(index: 0, title: '正文', content: ''));
  }

  final totalChars = chapters.fold<int>(0, (sum, c) => sum + c.content.length);

  return ParsedEpub(
    book: ParsedBook(
      title: meta('title') ?? fallbackTitle,
      author: meta('creator') ?? '',
      chapters: chapters,
      totalChars: totalChars,
    ),
    images: images,
    chapterImages: chapterImages,
    cover: cover,
  );
}

Uint8List _bytesOf(ArchiveFile file) {
  final content = file.content;
  if (content is Uint8List) return content;
  if (content is List<int>) return Uint8List.fromList(content);
  return Uint8List(0);
}

String _resolve(String dir, String href) {
  final decoded = Uri.decodeComponent(href.split('#').first);
  final raw = decoded.startsWith('/')
      ? decoded.substring(1)
      : (dir.isEmpty ? decoded : '$dir/$decoded');
  // 归一化 `.` 与 `..`：EPUB 里 img src 常写成 `../Images/cover.jpg`，
  // 不归一化的话 `OEBPS/../Images/cover.jpg` 在 zip 里查不到 → 内嵌图全部丢失。
  final parts = <String>[];
  for (final seg in raw.split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    parts.add(seg);
  }
  return parts.join('/');
}

String _dirOf(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

String _extOf(String path) {
  final i = path.lastIndexOf('.');
  return i < 0 ? '.png' : path.substring(i);
}

/// 去掉 `<head>` / `<script>` / `<style>`，只留正文。
String _stripNonContent(String html) {
  var s = html;
  s = s.replaceAll(
    RegExp(r'<head[^>]*>.*?</head>', caseSensitive: false, dotAll: true),
    '',
  );
  s = s.replaceAll(
    RegExp(r'<(script|style)[^>]*>.*?</\1>',
        caseSensitive: false, dotAll: true),
    '',
  );
  return s;
}

/// 标签 + 实体 → 单行纯文本（空白折叠）。
String _plainText(String fragment) {
  var s = fragment.replaceAll(
      RegExp(r'<rt[^>]*>.*?</rt>', caseSensitive: false, dotAll: true), '');
  s = s.replaceAll(
      RegExp(r'<rp[^>]*>.*?</rp>', caseSensitive: false, dotAll: true), '');
  s = s.replaceAll(RegExp(r'<[^>]+>'), '');
  s = _decodeEntities(s);
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s;
}

/// 「像标题」的判定：短、不含句读、不以引号收尾。
bool _titleLike(String s) {
  if (s.isEmpty || s.length > 24) return false;
  if (RegExp(r'[。，；、]').hasMatch(s)) return false;
  if (s.endsWith('」') || s.endsWith('』')) return false;
  return true;
}

/// 抽章节标题。
///
/// 顺序：
///   1) 第一个块是 h1–h6：若紧跟的段落也「像标题」（`<h4>第一部…</h4><p>序章</p>`）
///      则用后者 —— 对读者更有信息量；
///   2) 第一个块本身像标题（`<p class="pius1">新生活</p>`）；
///   3) 退回 `<title>`（纯图页：彩页 / 地图 / Cover）。
String? _extractTitle(String html) {
  final body = _stripNonContent(html);
  final blocks = <({bool heading, String text})>[];
  for (final m in RegExp(r'<(h[1-6]|p)(?:\s[^>]*)?>(.*?)</\1>',
          caseSensitive: false, dotAll: true)
      .allMatches(body)) {
    final t = _plainText(m.group(2)!);
    if (t.isEmpty) continue;
    blocks.add((heading: m.group(1)!.toLowerCase().startsWith('h'), text: t));
    if (blocks.length >= 2) break;
  }
  if (blocks.isNotEmpty) {
    final first = blocks.first;
    if (first.heading) {
      if (blocks.length > 1 && _titleLike(blocks[1].text)) {
        return blocks[1].text;
      }
      return first.text;
    }
    if (_titleLike(first.text)) return first.text;
  }
  final titleTag =
      RegExp(r'<title[^>]*>(.*?)</title>', caseSensitive: false, dotAll: true)
          .firstMatch(html);
  if (titleTag != null) {
    final t = _plainText(titleTag.group(1)!);
    if (t.isNotEmpty) return t;
  }
  return null;
}

/// 从正文里去掉与标题相同的那一行（只去第一次出现）。
String _dropFirstLine(String text, String title) {
  final lines = text.split('\n');
  final i = lines.indexWhere((l) => l.trim() == title);
  if (i < 0) return text;
  lines.removeAt(i);
  return lines.join('\n');
}

/// XHTML → 纯文本：块级标签转换行，`<img>` 变成独占一行的占位符。
///
/// 输出约定（与 TXT 导入一致）：一行一段，行首行尾无空白，无空行。
String _htmlToText(
  String html, {
  required bool Function(String src) onImage,
}) {
  var s = _stripNonContent(html);
  // 注音：<ruby>漢字<rt>かんじ</rt></ruby> 只保留汉字
  s = s.replaceAll(
    RegExp(r'<rt[^>]*>.*?</rt>', caseSensitive: false, dotAll: true),
    '',
  );
  s = s.replaceAll(
    RegExp(r'<rp[^>]*>.*?</rp>', caseSensitive: false, dotAll: true),
    '',
  );
  s = s.replaceAllMapped(
    // 用三引号 raw 字符串：raw 串里不能转义引号，单引号/双引号都要能出现在模式中
    RegExp(r'''<img[^>]*src=["']([^"']+)["'][^>]*>''', caseSensitive: false),
    (m) => onImage(m.group(1)!) ? '\n$kImagePlaceholder\n' : '',
  );
  // SVG 包装的图片：<image xlink:href="..."/>
  s = s.replaceAllMapped(
    RegExp(r'''<image[^>]*href=["']([^"']+)["'][^>]*>''', caseSensitive: false),
    (m) => onImage(m.group(1)!) ? '\n$kImagePlaceholder\n' : '',
  );
  s = s.replaceAll(
    RegExp(r'</(p|div|h[1-6]|li|tr|blockquote|section)>', caseSensitive: false),
    '\n',
  );
  s = s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<[^>]+>'), '');
  s = _decodeEntities(s);
  s = s.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  s = s.replaceAll('\u00A0', ' ');
  // 逐行归一化：折叠行内空白、去空行
  final lines = <String>[];
  for (final line in s.split('\n')) {
    final t = line.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
    if (t.isEmpty) continue;
    lines.add(t);
  }
  return lines.join('\n');
}

String _decodeEntities(String input) {
  var s = input;
  s = s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'");
  s = s.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
    final code = int.tryParse(m.group(1)!);
    return code == null ? m.group(0)! : String.fromCharCode(code);
  });
  s = s.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
    final code = int.tryParse(m.group(1)!, radix: 16);
    return code == null ? m.group(0)! : String.fromCharCode(code);
  });
  return s;
}
