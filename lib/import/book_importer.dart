import 'dart:typed_data';

import 'docx_importer.dart';
import 'epub_importer.dart';
import 'fb2_importer.dart';
import 'html_importer.dart';
import 'markdown_importer.dart';
import 'rtf_importer.dart';
import 'txt_importer.dart';

/// 可以导入的文件扩展名（不含点，小写）。
const List<String> kBookImportExtensions = <String>[
  'epub',
  'txt',
  'html',
  'htm',
  'xhtml',
  'md',
  'markdown',
  'docx',
  'fb2',
  'rtf',
];

/// 给界面 / 报错文案用的格式清单。
const String kSupportedFormatsLabel =
    'EPUB / TXT / HTML / Markdown / DOCX / FB2 / RTF';

/// 文件名是否属于支持导入的格式（按扩展名判断，不区分大小写）。
bool isSupportedBookFile(String fileName) {
  final lower = fileName.toLowerCase();
  final dot = lower.lastIndexOf('.');
  if (dot < 0 || dot == lower.length - 1) return false;
  return kBookImportExtensions.contains(lower.substring(dot + 1));
}

/// 统一的导入解析入口：按扩展名分派到对应解析器，
/// 统一返回 [ParsedEpub]（正文章节 + 章节插图 + 出版方声明的封面）。
///
/// EPUB 之外的格式目前没有插图（chapterImages 为空、cover 为 null）。
Future<ParsedEpub> parseBookFile(
  Uint8List bytes, {
  required String fileName,
  required String fallbackTitle,
  required String imageDir,
  bool inMemory = false,
}) async {
  final lower = fileName.toLowerCase();
  final ext = lower.contains('.') ? lower.substring(lower.lastIndexOf('.') + 1) : '';
  if (ext == 'epub') {
    return parseEpub(
      bytes,
      fallbackTitle: fallbackTitle,
      imageDir: imageDir,
      inMemory: inMemory,
    );
  }

  final ParsedBook book;
  try {
    switch (ext) {
      case 'txt':
        book = parseTxt(bytes, fallbackTitle: fallbackTitle);
        break;
      case 'html':
      case 'htm':
      case 'xhtml':
        book = parseHtml(bytes, fallbackTitle: fallbackTitle);
        break;
      case 'md':
      case 'markdown':
        book = parseMarkdown(bytes, fallbackTitle: fallbackTitle);
        break;
      case 'docx':
        book = parseDocx(bytes, fallbackTitle: fallbackTitle);
        break;
      case 'fb2':
        book = parseFb2(bytes, fallbackTitle: fallbackTitle);
        break;
      case 'rtf':
        book = parseRtf(bytes, fallbackTitle: fallbackTitle);
        break;
      default:
        throw FormatException(
            '不支持的文件格式${ext.isEmpty ? '' : ' .$ext'}，请选择 $kSupportedFormatsLabel 文件');
    }
  } on FormatException {
    rethrow;
  } catch (e) {
    throw FormatException('文件解析失败：$e');
  }
  return ParsedEpub(
    book: book,
    images: const <EpubImage>[],
    chapterImages: const <int, List<EpubImage>>{},
  );
}