import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// 云端音色 id 前缀：`edge:<ShortName>`（与系统语音 id 区分，路由到云端引擎）。
const String edgeVoicePrefix = 'edge:';

/// 微软 Edge 大声朗读的公开客户端 token（与 edge-tts 一致）。
const String edgeTrustedClientToken = '6A5AA1D4EAFF4E9FB37E23D68491D6F4';

/// 中文音色清单（2026-12 取自 Edge 音色接口，共 14 个；顺序固定便于自动分配）。
const List<EdgeVoiceSpec> edgeChineseVoiceSpecs = [
  EdgeVoiceSpec('zh-CN-XiaoxiaoNeural', '晓晓 · 温暖女声', 'zh-CN', true),
  EdgeVoiceSpec('zh-CN-XiaoyiNeural', '晓伊 · 活泼女声', 'zh-CN', true),
  EdgeVoiceSpec('zh-CN-YunxiNeural', '云希 · 阳光男声', 'zh-CN', false),
  EdgeVoiceSpec('zh-CN-YunyangNeural', '云扬 · 新闻男声', 'zh-CN', false),
  EdgeVoiceSpec('zh-CN-YunjianNeural', '云健 · 激昂男声', 'zh-CN', false),
  EdgeVoiceSpec('zh-CN-YunxiaNeural', '云夏 · 少年音', 'zh-CN', false),
  EdgeVoiceSpec(
      'zh-CN-liaoning-XiaobeiNeural', '晓北 · 东北女声', 'zh-CN-liaoning', true),
  EdgeVoiceSpec(
      'zh-CN-shaanxi-XiaoniNeural', '晓妮 · 陕西女声', 'zh-CN-shaanxi', true),
  EdgeVoiceSpec('zh-HK-HiuGaaiNeural', '曉佳 · 粤语女声', 'zh-HK', true),
  EdgeVoiceSpec('zh-HK-HiuMaanNeural', '曉曼 · 粤语女声', 'zh-HK', true),
  EdgeVoiceSpec('zh-HK-WanLungNeural', '雲龍 · 粤语男声', 'zh-HK', false),
  EdgeVoiceSpec('zh-TW-HsiaoChenNeural', '曉臻 · 台湾女声', 'zh-TW', true),
  EdgeVoiceSpec('zh-TW-HsiaoYuNeural', '曉雨 · 台湾女声', 'zh-TW', true),
  EdgeVoiceSpec('zh-TW-YunJheNeural', '雲哲 · 台湾男声', 'zh-TW', false),
];

class EdgeVoiceSpec {
  const EdgeVoiceSpec(this.shortName, this.label, this.locale, this.female);
  final String shortName;
  final String label;
  final String locale;
  final bool female;
}

/// 是否为云端音色 id。
bool isEdgeVoiceId(String? id) =>
    id != null && id.startsWith(edgeVoicePrefix);

/// `edge:zh-CN-XiaoxiaoNeural` → `zh-CN-XiaoxiaoNeural`。
String edgeShortName(String voiceId) => voiceId.startsWith(edgeVoicePrefix)
    ? voiceId.substring(edgeVoicePrefix.length)
    : voiceId;

/// 短名转微软 SSML 要求的全名：
/// `zh-CN-XiaoxiaoNeural` → `Microsoft Server Speech Text to Speech Voice (zh-CN, XiaoxiaoNeural)`；
/// 方言音色（多一段）→ `(zh-CN-liaoning, XiaobeiNeural)`。
String edgeVoiceFullName(String shortName) {
  final parts = shortName.split('-');
  if (parts.length < 3) {
    throw FormatException('无法识别的云端音色：$shortName');
  }
  final lang = parts[0];
  final region = parts[1];
  final rest = parts.sublist(2);
  final name = rest.last;
  final extra = rest.sublist(0, rest.length - 1);
  final fullRegion = extra.isEmpty ? '$lang-$region' : '$lang-$region-${extra.join('-')}';
  return 'Microsoft Server Speech Text to Speech Voice ($fullRegion, $name)';
}

/// 倍数语速 → Edge SSML 的 `rate` 百分比串（如 `1.25` → `+25%`）。
String edgeRateString(double rate) {
  final pct = ((rate - 1.0) * 100).round().clamp(-50, 100);
  return pct >= 0 ? '+$pct%' : '$pct%';
}

/// 倍数音高 → Edge SSML 的 `pitch` Hz 串（如 `0.8` → `-8Hz`）。
String edgePitchString(double pitch) {
  final hz = ((pitch - 1.0) * 40).round().clamp(-40, 40);
  return hz >= 0 ? '+${hz}Hz' : '${hz}Hz';
}

/// 去掉 XML/TTS 不接受的控字符与首尾空白。
String edgeSanitizeText(String text) => text
    .replaceAll(RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF]'), ' ')
    .trim();

String edgeEscapeXml(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

const List<String> _weekdays = [
  'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun', //
];
const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _two(int v) => v.toString().padLeft(2, '0');

/// `X-Timestamp` 头要求的时间格式（UTC）。
String edgeDateString(DateTime time) {
  final t = time.toUtc();
  return '${_weekdays[t.weekday - 1]} ${_months[t.month - 1]} '
      '${_two(t.day)} ${t.year.toString().padLeft(4, '0')} '
      '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)} '
      'GMT+0000 (Coordinated Universal Time)';
}

/// `Path:speech.config` 文本帧（关闭逐词元数据，只要 24k/48k mp3）。
String edgeConfigMessage(DateTime now) =>
    'X-Timestamp:${edgeDateString(now)}\r\n'
    'Content-Type:application/json; charset=utf-8\r\n'
    'Path:speech.config\r\n\r\n'
    '{"context":{"synthesis":{"audio":{"metadataoptions":'
    '{"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},'
    '"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}\r\n';

/// 组装 SSML（Edge 要求 voice 为全名，prosody 同时带 pitch/rate/volume）。
String edgeBuildSsml({
  required String voiceShortName,
  required String text,
  required String rate,
  required String pitch,
  String volume = '+0%',
}) {
  final voice = edgeVoiceFullName(voiceShortName);
  final body = edgeEscapeXml(edgeSanitizeText(text));
  return "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='en-US'>"
      "<voice name='$voice'>"
      "<prosody pitch='$pitch' rate='$rate' volume='$volume'>$body</prosody>"
      "</voice></speak>";
}

/// `Path:ssml` 文本帧（含请求头）。
String edgeSsmlMessage({
  required String requestId,
  required DateTime now,
  required String voiceShortName,
  required String text,
  required String rate,
  required String pitch,
}) {
  final ssml = edgeBuildSsml(
    voiceShortName: voiceShortName,
    text: text,
    rate: rate,
    pitch: pitch,
  );
  return 'X-RequestId:$requestId\r\n'
      'Content-Type:application/ssml+xml\r\n'
      'X-Timestamp:${edgeDateString(now)}Z\r\n'
      'Path:ssml\r\n\r\n'
      '$ssml';
}

/// 随机 32 位十六进制（ConnectionId / X-RequestId）；[upper] 为 true 时大写（MUID）。
String edgeRandomHex([Random? random, bool upper = false]) {
  final rng = random ?? Random.secure();
  final buf = StringBuffer();
  for (var i = 0; i < 16; i++) {
    buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  final s = buf.toString();
  return upper ? s.toUpperCase() : s;
}

/// 解析文本帧的 `Path`（无 `\r\n\r\n` 分隔时返回 null）。
String? edgeTextPath(String message) {
  final sep = message.indexOf('\r\n\r\n');
  if (sep < 0) return null;
  final headers = message.substring(0, sep);
  for (final line in headers.split('\r\n')) {
    if (line.startsWith('Path:')) return line.substring(5).trim();
  }
  return null;
}

/// 解析二进制音频帧：前 2 字节大端头长度 + 头文本 + payload；非音频路径返回 null。
Uint8List? edgeBinaryAudio(Uint8List data) {
  if (data.length < 2) {
    throw const FormatException('云端音频帧缺少头长度');
  }
  final headerLength = (data[0] << 8) | data[1];
  if (headerLength + 2 > data.length) {
    throw const FormatException('云端音频帧头长度越界');
  }
  final headers = utf8.decode(
      Uint8List.sublistView(data, 2, 2 + headerLength),
      allowMalformed: true);
  String? path;
  for (final line in headers.split('\r\n')) {
    if (line.startsWith('Path:')) {
      path = line.substring(5).trim();
      break;
    }
  }
  if (path != 'audio') return null;
  return Uint8List.sublistView(data, 2 + headerLength);
}
