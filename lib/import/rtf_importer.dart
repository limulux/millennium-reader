import 'dart:convert';
import 'dart:typed_data';

import 'encoding_detector.dart';
import 'txt_importer.dart';

/// 解析 RTF（Word 97 风格的文本型 RTF）：提取正文纯文本与 `\info` 里的
/// 标题 / 作者，再按 TXT 的「第X章」正则 / 按字数规则切章。
///
/// 支持：`\'hh`（按 `\ansicpgN` 指定的代码页解码，中文 RTF 一般是 936=GBK）、
/// `\uN` Unicode 转义与 `\ucN` 回退字符跳过、常用符号控制字（— – “ ” ‘ ’ •）、
/// 表格 / 字体表 / 样式表 / 图片 / 页眉页脚等目标组跳过、`\*` 可忽略目标、
/// `\binN` 二进制跳过。
///
/// 纯函数、无 Flutter 依赖，可在 isolate 中运行。
ParsedBook parseRtf(
  Uint8List bytes, {
  required String fallbackTitle,
  int fallbackChapterChars = 4000,
}) {
  final reader = _RtfReader(bytes);
  final text = reader.read();
  return parsePlainText(
    text,
    fallbackTitle: fallbackTitle,
    title: reader.title,
    author: reader.author,
    encoding: reader.usedEncoding,
    fallbackChapterChars: fallbackChapterChars,
  );
}

/// 整组跳过（连同内容）的目标控制字。
const Set<String> _skipDestinations = <String>{
  'fonttbl',
  'colortbl',
  'stylesheet',
  'pict',
  'object',
  'objdata',
  'objclass',
  'result',
  'shp',
  'shpinst',
  'shprslt',
  'shptxt',
  'header',
  'headerl',
  'headerr',
  'headerf',
  'footer',
  'footerl',
  'footerr',
  'footerf',
  'footnote',
  'annotation',
  'atnid',
  'atnauthor',
  'atnref',
  'atndate',
  'atnparent',
  'atnicn',
  'listtable',
  'listoverridetable',
  'revtbl',
  'revisiontable',
  'rsidtbl',
  'generator',
  'xmlnstbl',
  'mmath',
  'mmathPr',
  'themedata',
  'colorschememapping',
  'latentstyles',
  'datastore',
  'filetbl',
  'pgdsctbl',
  'background',
  'fldinst',
  'listtext',
  'pntext',
  'pn',
  'xe',
  'tc',
  'bkmkstart',
  'bkmkend',
  'fldpriv',
  'private1',
  'nonshppict',
};

class _Group {
  _Group({this.skip = false});
  bool skip;
  bool info = false;

  /// 'title' | 'author' | null：本组文字写进哪本缓冲
  String? capture;
}

class _RtfReader {
  _RtfReader(this.bytes);

  final Uint8List bytes;
  int _i = 0;
  final StringBuffer _out = StringBuffer();
  final StringBuffer _title = StringBuffer();
  final StringBuffer _author = StringBuffer();
  final List<int> _hex = <int>[];
  final List<_Group> _stack = <_Group>[_Group()];
  int _codePage = 1252;
  int _ucSkip = 1;
  int _pendingSkip = 0;
  bool _justOpened = false;
  bool _afterStar = false;
  bool _sawNonAsciiDeclared = false;

  String? get title {
    final t = _title.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.isEmpty ? null : t;
  }

  String? get author {
    final t = _author.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.isEmpty ? null : t;
  }

  TextEncoding? get usedEncoding {
    if (_codePage == 936 || _codePage == 20936 || _codePage == 54936) {
      return TextEncoding.gbk;
    }
    if (_codePage == 65001) return TextEncoding.utf8;
    if (_codePage == 1251) return TextEncoding.cp1251;
    if (_codePage == 1252) return _sawNonAsciiDeclared ? TextEncoding.cp1252 : null;
    return null;
  }

  _Group get _cur => _stack.last;

  String read() {
    // 开头不是 {\rtf 的话也照常解析（有些文件前面带 BOM / 空白）
    while (_i < bytes.length) {
      final c = bytes[_i];
      if (c == 0x7B) {
        // {
        _flushHex();
        _i++;
        _stack.add(_Group(skip: _cur.skip));
        _justOpened = true;
        _afterStar = false;
        continue;
      }
      if (c == 0x7D) {
        // }
        _flushHex();
        if (_stack.length > 1) _stack.removeLast();
        _i++;
        _justOpened = false;
        continue;
      }
      if (c == 0x5C) {
        // backslash
        _readControl();
        continue;
      }
      if (c == 0x0D || c == 0x0A) {
        // RTF 源码里的换行不是正文
        _i++;
        continue;
      }
      _justOpened = false;
      _i++;
      if (_cur.skip) continue;
      if (_pendingSkip > 0) {
        _pendingSkip--;
        continue;
      }
      _flushHex();
      _emit(String.fromCharCode(c));
    }
    _flushHex();
    return _out.toString();
  }

  void _emit(String s) {
    if (s.isEmpty) return;
    final cur = _cur;
    if (cur.skip) return;
    if (cur.capture == 'title') {
      _title.write(s);
    } else if (cur.capture == 'author') {
      _author.write(s);
    } else {
      _out.write(s);
    }
  }

  void _flushHex() {
    if (_hex.isEmpty) return;
    final data = Uint8List.fromList(_hex);
    _hex.clear();
    if (_cur.skip) return;
    final decoded = decodeWithCodePage(data, _codePage);
    if (decoded.isNotEmpty) _emit(decoded);
  }

  void _readControl() {
    _i++; // 跳过反斜杠
    if (_i >= bytes.length) return;
    final c = bytes[_i];

    // \'hh —— 一个字节
    if (c == 0x27) {
      if (_i + 2 < bytes.length) {
        final hi = _hexVal(bytes[_i + 1]);
        final lo = _hexVal(bytes[_i + 2]);
        _i += 3;
        _justOpened = false;
        if (hi < 0 || lo < 0) return;
        if (_cur.skip) return;
        if (_pendingSkip > 0) {
          _pendingSkip--;
          return;
        }
        _hex.add((hi << 4) | lo);
        if ((hi << 4) | lo >= 0x80) _sawNonAsciiDeclared = true;
      } else {
        _i++;
      }
      return;
    }

    // \\ \{ \} 以及 \~ \- \_ 等符号控制符
    if (c == 0x5C || c == 0x7B || c == 0x7D) {
      _i++;
      _justOpened = false;
      if (_cur.skip) return;
      if (_pendingSkip > 0) {
        _pendingSkip--;
        return;
      }
      _flushHex();
      _emit(String.fromCharCode(c));
      return;
    }
    if (c == 0x7E) {
      // \~ 不换行空格
      _i++;
      _justOpened = false;
      if (_pendingSkip > 0) {
        _pendingSkip--;
        return;
      }
      _flushHex();
      _emit(' ');
      return;
    }
    if (c == 0x2D) {
      // \- 可选连字符：不显示
      _i++;
      _justOpened = false;
      return;
    }
    if (c == 0x5F) {
      // \_ 不换行连字符
      _i++;
      _justOpened = false;
      _flushHex();
      _emit('-');
      return;
    }
    if (c == 0x2A) {
      // \* 可忽略目标：紧跟的下一个控制字所在的组整组跳过
      _i++;
      _afterStar = true;
      return;
    }
    if (c == 0x0A || c == 0x0D) {
      // 反斜杠 + 换行等价于 \par
      _i++;
      _justOpened = false;
      if (_cur.skip) return;
      _flushHex();
      _emit('\n');
      return;
    }
    if (!_isLetter(c)) {
      // 其它符号控制符：忽略该字符
      _i++;
      _justOpened = false;
      return;
    }

    // 字母控制字
    final start = _i;
    while (_i < bytes.length && _isLetter(bytes[_i])) {
      _i++;
    }
    final word = latin1.decode(Uint8List.sublistView(bytes, start, _i));
    int? param;
    if (_i < bytes.length &&
        (bytes[_i] == 0x2D || (bytes[_i] >= 0x30 && bytes[_i] <= 0x39))) {
      final s = _i;
      if (bytes[_i] == 0x2D) _i++;
      while (_i < bytes.length && bytes[_i] >= 0x30 && bytes[_i] <= 0x39) {
        _i++;
      }
      param = int.tryParse(latin1.decode(Uint8List.sublistView(bytes, s, _i)));
    }
    // 参数后的一个空格是分隔符，不属于正文
    if (_i < bytes.length && bytes[_i] == 0x20) _i++;
    _handleWord(word, param);
  }

  void _handleWord(String word, int? param) {
    final cur = _cur;
    if (_justOpened) {
      _justOpened = false;
      if (_afterStar) {
        _afterStar = false;
        cur.skip = true;
        return;
      }
      if (_skipDestinations.contains(word)) {
        cur.skip = true;
        return;
      }
      if (word == 'info') {
        cur.info = true;
        return;
      }
      if (_stack.length >= 2 && _stack[_stack.length - 2].info) {
        // \info 的直接子组：只认 title / author，其它（subject、keywords…）整组跳过
        if (word == 'title') {
          cur.capture = 'title';
          return;
        }
        if (word == 'author') {
          cur.capture = 'author';
          return;
        }
        cur.skip = true;
        return;
      }
      // 组开头的普通控制字（如 \pard、\rtf1）：继续走下面的常规处理
    }

    if (cur.skip) return;

    switch (word) {
      case 'ansicpg':
        if (param != null && param > 0) _codePage = param;
        break;
      case 'uc':
        if (param != null && param >= 0) _ucSkip = param;
        break;
      case 'u':
        if (param != null) {
          _flushHex();
          final code = param < 0 ? param + 65536 : param;
          _emit(String.fromCharCode(code & 0xFFFF));
          _pendingSkip = _ucSkip;
        }
        break;
      case 'par':
      case 'line':
      case 'sect':
      case 'page':
      case 'row':
        _pendingSkip = 0;
        _flushHex();
        _emit('\n');
        break;
      case 'tab':
        _flushHex();
        _emit(' ');
        break;
      case 'emdash':
        _flushHex();
        _emit('—');
        break;
      case 'endash':
        _flushHex();
        _emit('–');
        break;
      case 'lquote':
        _flushHex();
        _emit('‘');
        break;
      case 'rquote':
        _flushHex();
        _emit('’');
        break;
      case 'ldblquote':
        _flushHex();
        _emit('“');
        break;
      case 'rdblquote':
        _flushHex();
        _emit('”');
        break;
      case 'bullet':
        _flushHex();
        _emit('•');
        break;
      case 'bin':
        // \binN 后跟 N 字节二进制数据，直接跳过
        if (param != null && param > 0) {
          _i = (_i + param).clamp(0, bytes.length);
        }
        break;
      default:
        break;
    }
  }

  static bool _isLetter(int c) =>
      (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

  static int _hexVal(int c) {
    if (c >= 0x30 && c <= 0x39) return c - 0x30;
    if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10;
    if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10;
    return -1;
  }
}