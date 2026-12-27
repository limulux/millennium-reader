/// Edge TTS（微软 Edge 大声朗读）的 `Sec-MS-GEC` v2 校验 token。
///
/// 逻辑逐行移植自 edge-tts 7.4.3 的 `drm.py`：微软 2026 年起要求
/// `Sec-MS-GEC-Version=2-<Chromium版本>`，旧版直接 SHA-256 会被 403。
/// 新 token 由「5 分钟对齐的 Windows 时间片 + TrustedClientToken」经一套
/// 自定义的 SHA-256 变体（CS64 + 修正初值）得到，格式 `<16 hex>-<64 hex>`。
///
/// 纯 Dart、无平台依赖，可单独跑单测（对照 Python edge-tts 输出）。
library;

import 'dart:convert';
import 'dart:typed_data';

const int _u32 = 0xFFFFFFFF;
const String _trustedClientToken = '6A5AA1D4EAFF4E9FB37E23D68491D6F4';

/// 2026-01-01T00:00:00Z（Windows FILETIME 纪元差值）。
const int _winEpoch = 11644473600;
const int _sToNs = 1000000000;

const List<int> _sha256Initial = [
  0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
  0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
];

const List<int> _sha256State = [
  0xFD9FBEA2, 0x91243CE7, 0xBE499094, 0xCD2E1E0A,
  0x6C006F49, 0x04BD35AB, 0xFEB0A7E4, 0x03EFFBD2,
];

const List<int> _sha256Schedule = [
  0xEB24BF9E, 0x1558691F, 0xA0C09EE2, 0x0CFA32BA,
  0xA622EE8C, 0xD1DD9491, 0xC0DD25A0, 0xF9E70AB6,
  0xF0C31573, 0x7058CE4E, 0x7188E606, 0x00E5AB33,
  0xD258B060, 0x72766564,
];

const List<int> _sha256RoundConstants = [
  0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5,
  0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
  0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3,
  0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
  0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC,
  0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
  0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7,
  0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
  0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13,
  0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
  0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3,
  0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
  0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5,
  0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
  0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208,
  0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2,
];

const int _sha256Adjustment = 0xC9DC06A7;
const List<int> _sha256BlockConstants = [
  0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5,
  0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
  0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3,
  0x72BE5D74, 0x80DEB1FE,
  _sha256Adjustment,
  0xC19BF174, 0xE49B69C1, 0xEFBE4786, 0x0FC19DC6,
  0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC,
  0x76F988DA, 0x983E5152, 0xA831C66D, 0xB00327C8,
  0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351,
  0x14292967, 0x27B70A85, 0x2E1B2138, 0x4D2C6DFC,
  0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E,
  0x92722C85, 0xA2BFE8A1, 0xA81A664B, 0xC24B8B70,
  0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585,
  0x106AA070, 0x19A4C116, 0x1E376C08, 0x2748774C,
  0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F,
  0x682E6FF3, 0x748F82EE, 0x78A5636F, 0x84C87814,
  0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7,
  0xC67178F2,
];
const int _sha256Sigma0Adjustment = 0x059C0B80;
const int _sha256Sigma1Adjustment = 0x000B92C0;

const List<List<int>> _cs64Coefficients = [
  [0xE82E91B1, 0xB32700D0],
  [0x44DE24C6, 0x88DFF51D],
  [0x3BEB65BC, 0x29514038],
  [0xC89C5933, 0xB328CBDF],
  [0x8D1EC211, 0xD405B4D5],
  [0x314EF5D5, 0x26E55F3C],
  [0xE92491B1, 0x607801C6],
  [0xF0A5B9D5, 0x82B2C1FB],
  [0x06064CF3, 0xFA51A3DA],
  [0xDA79FA60, 0x207CC464],
  [0xBED20560, 0x3C3C74F3],
  [0x89F9C9F8, 0xD2D14B61],
  [0x35FA38C6, 0xBB04A2C1],
  [0xCB49E3C6, 0xC5626167],
];
const int _cs64Factor = 0x82893933;
const int _cs64Adjustment0 = 0xF2F90B1A;
const int _cs64Adjustment1 = 0x0B1A0000;

int _rol16(int value) {
  value &= _u32;
  return ((value << 16) | (value >> 16)) & _u32;
}

int _sigma0(int value) =>
    ((value >> 7) ^
        (value << 25) ^
        (value >> 18) ^
        (value << 14) ^
        (value >> 3)) &
    _u32;

int _sigma1(int value) =>
    ((value >> 17) ^
        (value << 15) ^
        (value >> 19) ^
        (value << 13) ^
        (value >> 10)) &
    _u32;

List<int> _wordsLe4Even(List<int> data) {
  final padded = <int>[0, ...data];
  while (padded.length % 4 != 0) {
    padded.add(0);
  }
  final words = <int>[];
  for (var i = 0; i < padded.length; i += 4) {
    words.add(padded[i] |
        (padded[i + 1] << 8) |
        (padded[i + 2] << 16) |
        (padded[i + 3] << 24));
  }
  if (words.length.isOdd) words.add(0);
  return words;
}

List<int> _sha256Rounds(List<int> state, List<int> words,
    [int firstRound = 0]) {
  const mask = _u32;
  var a = state[0], b = state[1], c = state[2], d = state[3];
  var e = state[4], f = state[5], g = state[6], h = state[7];
  final constants =
      firstRound == 14 ? _sha256BlockConstants : _sha256RoundConstants;
  final aligned = ((firstRound + 7) ~/ 8) * 8;
  var index = firstRound;
  for (; index < aligned; index++) {
    final rotE = e * 0x100000001;
    final rotA = a * 0x100000001;
    final t1 = (h +
            ((rotE >> 6) ^ (rotE >> 11) ^ (rotE >> 25)) +
            (g ^ (e & (f ^ g))) +
            constants[index] +
            words[index]) &
        mask;
    final t2 = (((rotA >> 2) ^ (rotA >> 13) ^ (rotA >> 22)) +
            ((a & b) | (c & (a | b)))) &
        mask;
    final na = (t1 + t2) & mask;
    final ne = (d + t1) & mask;
    h = g;
    g = f;
    f = e;
    e = ne;
    d = c;
    c = b;
    b = a;
    a = na;
  }
  for (; index < 64; index += 8) {
    var rotE = e * 0x100000001;
    var rotA = a * 0x100000001;
    var t1 = (h +
        ((rotE >> 6) ^ (rotE >> 11) ^ (rotE >> 25)) +
        (g ^ (e & (f ^ g))) +
        constants[index] +
        words[index]);
    d = (d + t1) & mask;
    h = (t1 +
            ((rotA >> 2) ^ (rotA >> 13) ^ (rotA >> 22)) +
            ((a & b) | (c & (a | b)))) &
        mask;

    rotE = d * 0x100000001;
    rotA = h * 0x100000001;
    t1 = (g +
        ((rotE >> 6) ^ (rotE >> 11) ^ (rotE >> 25)) +
        (f ^ (d & (e ^ f))) +
        constants[index + 1] +
        words[index + 1]);
    c = (c + t1) & mask;
    g = (t1 +
            ((rotA >> 2) ^ (rotA >> 13) ^ (rotA >> 22)) +
            ((h & a) | (b & (h | a)))) &
        mask;

    rotE = c * 0x100000001;
    rotA = g * 0x100000001;
    t1 = (f +
        ((rotE >> 6) ^ (rotE >> 11) ^ (rotE >> 25)) +
        (e ^ (c & (d ^ e))) +
        constants[index + 2] +
        words[index + 2]);
    b = (b + t1) & mask;
    f = (t1 +
            ((rotA >> 2) ^ (rotA >> 13) ^ (rotA >> 22)) +
            ((g & h) | (a & (g | h)))) &
        mask;

    rotE = b * 0x100000001;
    rotA = f * 0x100000001;
    t1 = (e +
        ((rotE >> 6) ^ (rotE >> 11) ^ (rotE >> 25)) +
        (d ^ (b & (c ^ d))) +
        constants[index + 3] +
        words[index + 3]);
    a = (a + t1) & mask;
    e = (t1 +
            ((rotA >> 2) ^ (rotA >> 13) ^ (rotA >> 22)) +
            ((f & g) | (h & (f | g)))) &
        mask;

    rotE = a * 0x100000001;
    rotA = e * 0x100000001;
    t1 = (d +
        ((rotE >> 6) ^ (rotE >> 11) ^ (rotE >> 25)) +
        (c ^ (a & (b ^ c))) +
        constants[index + 4] +
        words[index + 4]);
    h = (h + t1) & mask;
    d = (t1 +
            ((rotA >> 2) ^ (rotA >> 13) ^ (rotA >> 22)) +
            ((e & f) | (g & (e | f)))) &
        mask;

    rotE = h * 0x100000001;
    rotA = d * 0x100000001;
    t1 = (c +
        ((rotE >> 6) ^ (rotE >> 11) ^ (rotE >> 25)) +
        (b ^ (h & (a ^ b))) +
        constants[index + 5] +
        words[index + 5]);
    g = (g + t1) & mask;
    c = (t1 +
            ((rotA >> 2) ^ (rotA >> 13) ^ (rotA >> 22)) +
            ((d & e) | (f & (d | e)))) &
        mask;

    rotE = g * 0x100000001;
    rotA = c * 0x100000001;
    t1 = (b +
        ((rotE >> 6) ^ (rotE >> 11) ^ (rotE >> 25)) +
        (a ^ (g & (h ^ a))) +
        constants[index + 6] +
        words[index + 6]);
    f = (f + t1) & mask;
    b = (t1 +
            ((rotA >> 2) ^ (rotA >> 13) ^ (rotA >> 22)) +
            ((c & d) | (e & (c | d)))) &
        mask;

    rotE = f * 0x100000001;
    rotA = b * 0x100000001;
    t1 = (a +
        ((rotE >> 6) ^ (rotE >> 11) ^ (rotE >> 25)) +
        (h ^ (f & (g ^ h))) +
        constants[index + 7] +
        words[index + 7]);
    e = (e + t1) & mask;
    a = (t1 +
            ((rotA >> 2) ^ (rotA >> 13) ^ (rotA >> 22)) +
            ((b & c) | (d & (b | c)))) &
        mask;
  }
  return [a & mask, b & mask, c & mask, d & mask, e & mask, f & mask, g & mask, h & mask];
}

void _expandSha256Schedule(List<int> words, [int firstWord = 16]) {
  const mask = _u32;
  for (var index = firstWord; index < 64; index++) {
    final x = words[index - 2];
    final y = words[index - 15];
    final sigma1 =
        (x >> 17) ^ (x << 15) ^ (x >> 19) ^ (x << 13) ^ (x >> 10);
    final sigma0 =
        (y >> 7) ^ (y << 25) ^ (y >> 18) ^ (y << 14) ^ (y >> 3);
    words.add(
        (sigma1 + words[index - 7] + sigma0 + words[index - 16]) & mask);
  }
}

List<int> _sha256Init(List<int> data) {
  const mask = _u32;
  final words = List<int>.filled(14, 0, growable: true);
  words.add((data[0] << 16) | (data[1] << 8) | data[2]);
  words.add((data[3] << 24) | (data[4] << 16) | (data[5] << 8) | data[6]);
  for (var index = 16; index < 30; index++) {
    var value = _sha256Schedule[index - 16];
    if (index - 2 >= 14) {
      value += index == 16
          ? (_sigma1(words[index - 2]) ^ _sha256Sigma1Adjustment)
          : _sigma1(words[index - 2]);
    }
    if (index - 7 >= 14) {
      value += words[index - 7];
    }
    if (index - 15 >= 14) {
      value += index == 29
          ? (_sigma0(words[index - 15]) ^ _sha256Sigma0Adjustment)
          : _sigma0(words[index - 15]);
    }
    words.add(value & mask);
  }
  words.add((_sigma1(words[28]) +
          words[23] +
          _sigma0(words[15]) +
          words[14] +
          _sha256Adjustment -
          _sha256RoundConstants[14]) &
      mask);
  _expandSha256Schedule(words, 31);
  final working = _sha256Rounds(_sha256State, words, 14);
  return [
    for (var i = 0; i < 8; i++) (_sha256Initial[i] + working[i]) & mask,
  ];
}

List<int> _sha256Digest(List<int> data) {
  if (data.length < 7) {
    throw ArgumentError('Token salt must contain at least seven bytes');
  }
  const mask = _u32;
  final length = 57 + data.length;
  final padded = <int>[
    ...data.sublist(7),
    0x80,
  ];
  final zeroCount = (55 - length) % 64;
  padded.addAll(List<int>.filled(zeroCount, 0));
  final bits = length * 8;
  for (var i = 7; i >= 0; i--) {
    padded.add((bits >> (i * 8)) & 0xFF);
  }
  var state = _sha256Init(data.sublist(0, 7));
  for (var offset = 0; offset < padded.length; offset += 64) {
    final words = <int>[];
    for (var i = 0; i < 16; i++) {
      final o = offset + i * 4;
      words.add((padded[o] << 24) |
          (padded[o + 1] << 16) |
          (padded[o + 2] << 8) |
          padded[o + 3]);
    }
    _expandSha256Schedule(words);
    final working = _sha256Rounds(state, words);
    state = [
      for (var i = 0; i < 8; i++) (state[i] + working[i]) & mask,
    ];
  }
  final out = Uint8List(32);
  for (var i = 0; i < 8; i++) {
    final v = state[i];
    out[i * 4] = (v >> 24) & 0xFF;
    out[i * 4 + 1] = (v >> 16) & 0xFF;
    out[i * 4 + 2] = (v >> 8) & 0xFF;
    out[i * 4 + 3] = v & 0xFF;
  }
  return out;
}

List<int> _cs64Digest(List<int> data, List<int> digest) {
  const mask = _u32;
  final keyA = (digest[0] | (digest[1] << 8) | (digest[2] << 16) | (digest[3] << 24)) | 1;
  final keyB = (digest[4] | (digest[5] << 8) | (digest[6] << 16) | (digest[7] << 24)) | 1;
  final factors = [
    (keyA * _cs64Factor) & mask,
    (keyB * _cs64Factor) & mask,
  ];
  final terms = <int>[];
  final offsets = <int>[];
  for (var index = 0; index < _cs64Coefficients.length; index++) {
    final c = _cs64Coefficients[index];
    terms.add((c[0] * factors[index % 2]) & mask);
    offsets.add(c[1]);
  }
  final words = _wordsLe4Even(data);
  for (var index = 0; index < words.length; index++) {
    final word = words[index];
    var term = word * (index.isEven ? keyA : keyB);
    var offset =
        _rol16(word) * (index.isEven ? 0xEF0569FB : 0xC31713DB);
    if (index == 0) {
      term += _cs64Adjustment0 * factors[0];
      offset += _cs64Adjustment1;
    }
    terms.add(term & mask);
    offsets.add(offset & mask);
  }
  var swapAcc = 0;
  var swapLast = 0;
  var state = 0;
  var acc = 0;
  for (var index = 0; index < terms.length; index += 2) {
    final x = terms[index];
    final y = terms[index + 1];
    var t = _rol16((offsets[index] + x) & mask);
    var q = (t * 0x76F50F34) & mask;
    swapAcc += (_rol16(q) * 0xC3EFEA97 + q) & mask;
    t = _rol16((offsets[index + 1] + y) & mask);
    q = (t * 0x1881CE3C) & mask;
    swapLast = (_rol16(q) * 0x35BD1EC9 + q) & mask;
    swapAcc = (swapAcc + swapLast) & mask;

    state = (state * keyA + x) & mask;
    state = (_rol16(state) * 0xCF98B111) & mask;
    state = (_rol16(state) * 0x87085B9F) & mask;
    state = (_rol16(state) * 0x12CEB96D) & mask;
    state = (_rol16(state) * 0x257E1D83) & mask;
    acc += state;
    t = (state * keyB + y) & mask;
    t = (_rol16(t) * 0xA27416F5) & mask;
    t = (_rol16(t) * 0xD38396FF) & mask;
    state = (_rol16((_rol16(t) * 0x7C932B89) & mask) * 0xBFA49F69) & mask;
    acc = (acc + state) & mask;
  }
  return [(swapLast ^ state) & mask, (swapAcc ^ acc) & mask];
}

String _le32Hex(int value) {
  final b = <int>[
    value & 0xFF,
    (value >> 8) & 0xFF,
    (value >> 16) & 0xFF,
    (value >> 24) & 0xFF,
  ];
  return b.map((x) => x.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
}

String _tokenHash(List<int> data) {
  final digest = _sha256Digest(data);
  final cs64 = _cs64Digest(data, digest);
  final cs64Hex = _le32Hex(cs64[0]) + _le32Hex(cs64[1]);
  final shaHex =
      digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
  return '$cs64Hex-$shaHex';
}

/// 生成 `Sec-MS-GEC` v2 token；[time] 仅测试用，默认当前 UTC 时间。
String generateSecMsGecV2([DateTime? time]) {
  final utc = (time ?? DateTime.now()).toUtc();
  var ticks = (utc.millisecondsSinceEpoch ~/ 1000) + _winEpoch;
  ticks -= ticks % 300;
  final stamp = ticks * (_sToNs ~/ 100);
  final data = ascii.encode('$stamp$_trustedClientToken');
  return _tokenHash(data);
}

/// Edge TTS 校验要求的 Chromium 版本串（与 edge-tts 7.4.3 一致）。
const String edgeSecMsGecVersion = '2-143.0.3650.75';
