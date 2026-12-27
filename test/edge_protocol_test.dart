import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/tts/edge/edge_drm.dart';
import 'package:paper_book_reader/tts/edge/edge_ssml.dart';
import 'package:paper_book_reader/tts/edge/edge_voices.dart';
import 'package:paper_book_reader/tts/speech_engine.dart';

void main() {
  group('Sec-MS-GEC v2 token（对照 edge-tts 7.4.3 / Python）', () {
    const vectors = <int, String>{
      0: '52BC7A17B50DFEC9-28C4394775C8751CD2F6859C030C06DB1489ACAB3B3A7651831FC26895177ED6',
      1600000000:
          '1F5E89103EC98A08-E69D008C1241797258F0EE06F56044C11FAEC4B60F95C6AB0DB3C5E79BE2F010',
      1700000000:
          '2CD23A2CA0B2595A-F3C846C370E05F9CC83ACC5F995C5F5D87A4D0F14CE8936A0F902E64099E38A2',
      1735689600:
          '54404AFE67C9B44A-E72E51D8B4F5F75E9A96B7E20D7877227455BC310433BD30C817CD54A1D9313E',
      1766812800:
          '325838C62E3657C2-4A68284C2DA75B27297E896BFC50DDC726814E70DFF93A51566D859EB4DCBAF7',
      1766813100:
          '60D9FD76E8D25FB3-EC5A2AB9ACF8D18B525BA6816E560532DC734B17DD4B0E3D204A5861F3AAE2F7',
      1767225599:
          '51E6B697CEBD13D7-EA2508760AB3BFDB0BBD30F65D80CF299642FA4018B40FB8F58C2946C2B080E7',
      1800000000:
          '99E54519B490BE5C-E162DB0977FBDCB9B86DD8148BF1BCDC3C0303176CE39852A42B415935C20654',
    };
    vectors.forEach((ts, expected) {
      test('unix=$ts', () {
        final time =
            DateTime.fromMillisecondsSinceEpoch(ts * 1000, isUtc: true);
        expect(generateSecMsGecV2(time), expected);
        // 同一 5 分钟窗口内 token 不变；跨窗口变
        final bucketStart = DateTime.fromMillisecondsSinceEpoch(
            (ts - ts % 300) * 1000,
            isUtc: true);
        expect(generateSecMsGecV2(bucketStart), expected);
        expect(
            generateSecMsGecV2(bucketStart.add(const Duration(seconds: 120))),
            expected);
        expect(
            generateSecMsGecV2(bucketStart.add(const Duration(seconds: 300))),
            isNot(expected));
      });
    });

    test('版本串与 token 前缀格式', () {
      expect(edgeSecMsGecVersion, '2-143.0.3650.75');
      final token = generateSecMsGecV2(
          DateTime.fromMillisecondsSinceEpoch(1766812800000, isUtc: true));
      expect(token, matches(RegExp(r'^[0-9A-F]{16}-[0-9A-F]{64}$')));
    });
  });

  group('SSML / 协议文本', () {
    final t = DateTime.utc(2026, 12, 27, 4, 47, 19);

    test('语速与音高换算为带符号的 Edge 参数', () {
      expect(edgeRateString(1.0), '+0%');
      expect(edgeRateString(1.25), '+25%');
      expect(edgeRateString(0.8), '-20%');
      expect(edgeRateString(3.0), '+100%');
      expect(edgeRateString(0.1), '-50%');
      expect(edgePitchString(1.0), '+0Hz');
      expect(edgePitchString(0.8), '-8Hz');
      expect(edgePitchString(1.16), '+6Hz');
      expect(edgePitchString(0.5), '-20Hz');
      expect(edgePitchString(2.0), '+40Hz');
    });

    test('音色短名转 SSML 全名（含方言多段名）', () {
      expect(edgeVoiceFullName('zh-CN-XiaoxiaoNeural'),
          'Microsoft Server Speech Text to Speech Voice (zh-CN, XiaoxiaoNeural)');
      expect(edgeVoiceFullName('zh-CN-liaoning-XiaobeiNeural'),
          'Microsoft Server Speech Text to Speech Voice (zh-CN-liaoning, XiaobeiNeural)');
      expect(edgeVoiceFullName('zh-TW-YunJheNeural'),
          'Microsoft Server Speech Text to Speech Voice (zh-TW, YunJheNeural)');
    });

    test('speech.config 与参考实现逐字节一致', () {
      const expected =
          'X-Timestamp:Sun Dec 27 2026 04:47:19 GMT+0000 (Coordinated Universal Time)\r\n'
          'Content-Type:application/json; charset=utf-8\r\n'
          'Path:speech.config\r\n\r\n'
          '{"context":{"synthesis":{"audio":{"metadataoptions":'
          '{"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},'
          '"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}\r\n';
      expect(edgeConfigMessage(t), expected);
    });

    test('ssml 帧与参考实现一致，并转义特殊字符', () {
      final msg = edgeSsmlMessage(
        requestId: 'abcd' * 8,
        now: t,
        voiceShortName: 'zh-CN-XiaoxiaoNeural',
        text: '「今天一定要找到书。」',
        rate: '+25%',
        pitch: '-8Hz',
      );
      const expected =
          'X-RequestId:abcdabcdabcdabcdabcdabcdabcdabcd\r\n'
          'Content-Type:application/ssml+xml\r\n'
          'X-Timestamp:Sun Dec 27 2026 04:47:19 GMT+0000 (Coordinated Universal Time)Z\r\n'
          'Path:ssml\r\n\r\n'
          "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='en-US'>"
          "<voice name='Microsoft Server Speech Text to Speech Voice (zh-CN, XiaoxiaoNeural)'>"
          "<prosody pitch='-8Hz' rate='+25%' volume='+0%'>「今天一定要找到书。」</prosody>"
          '</voice></speak>';
      expect(msg, expected);

      final escaped = edgeBuildSsml(
        voiceShortName: 'zh-CN-XiaoyiNeural',
        text: ' A&B <C> \u0007 ',
        rate: '+0%',
        pitch: '+0Hz',
      );
      expect(escaped, contains('>A&amp;B &lt;C&gt;</prosody>'));
    });
  });

  group('帧解析与音色清单', () {
    test('文本帧 Path 解析', () {
      expect(edgeTextPath('Path:turn.end\r\n\r\n{}'), 'turn.end');
      expect(edgeTextPath('X-RequestId:1\r\nPath:audio.metadata\r\n\r\n{}'),
          'audio.metadata');
      expect(edgeTextPath('X-RequestId:1\r\n'), isNull);
    });

    test('二进制帧拆头与音频 payload', () {
      final header = utf8.encode(
          'X-RequestId:abc\r\nContent-Type:audio/mpeg\r\nPath:audio\r\n');
      final payload = Uint8List.fromList([1, 2, 3, 4, 5]);
      final frame = BytesBuilder()
        ..addByte((header.length >> 8) & 0xFF)
        ..addByte(header.length & 0xFF)
        ..add(header)
        ..add(payload);
      expect(edgeBinaryAudio(frame.toBytes()), payload);

      final otherHeader = utf8.encode('Path:turn.end\r\n');
      final other = BytesBuilder()
        ..addByte((otherHeader.length >> 8) & 0xFF)
        ..addByte(otherHeader.length & 0xFF)
        ..add(otherHeader);
      expect(edgeBinaryAudio(other.toBytes()), isNull);
    });

    test('云端中文音色 14 个，均为 edge: 前缀 + 云端来源 + 明确性别', () {
      final voices = buildEdgeVoices();
      expect(voices, hasLength(14));
      expect(voices.every((v) => v.isCloud), isTrue);
      expect(voices.every((v) => v.id.startsWith('edge:')), isTrue);
      expect(voices.every((v) => v.networkRequired), isTrue);
      expect(voices.where((v) => v.femaleHint == true).length, 8);
      expect(voices.where((v) => v.femaleHint == false).length, 6);
      expect(voices.any((v) => v.id == 'edge:zh-CN-XiaoxiaoNeural'), isTrue);
      expect(voices.any((v) => v.id == 'edge:zh-CN-YunyangNeural'), isTrue);
      final snap = TtsSnapshot(
          availability: TtsAvailability.ready, voices: voices);
      expect(snap.hasCloud, isTrue);
      expect(snap.cloudVoices, hasLength(14));
      expect(snap.systemVoices, isEmpty);
    });

    test('随机十六进制 id 为 32 位、可按需大写', () {
      final a = edgeRandomHex();
      expect(a, matches(RegExp(r'^[0-9a-f]{32}$')));
      final b = edgeRandomHex(null, true);
      expect(b, matches(RegExp(r'^[0-9A-F]{32}$')));
    });
  });
}
