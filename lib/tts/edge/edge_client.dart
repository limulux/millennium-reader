import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'edge_drm.dart';
import 'edge_ssml.dart';

/// 云端合成失败（网络、限流、接口变化等）。[message] 面向用户、可直接显示。
class EdgeTtsException implements Exception {
  EdgeTtsException(this.message, {this.detail});
  final String message;
  final String? detail;

  @override
  String toString() => detail == null ? message : '$message（$detail）';
}

/// 一次云端合成请求的纯参数（短音色名 + 已换算好的 SSML 参数）。
class EdgeSpeechSpec {
  const EdgeSpeechSpec({
    required this.voice,
    required this.text,
    required this.rate,
    required this.pitch,
  });

  /// 短音色名，如 `zh-CN-XiaoxiaoNeural`。
  final String voice;
  final String text;

  /// `+25%` / `-10%`。
  final String rate;

  /// `-8Hz` / `+6Hz`。
  final String pitch;
}

/// 微软 Edge「大声朗读」的 WebSocket 合成客户端（协议对应 edge-tts 7.4.3）。
///
/// 只做一件事：一句文本 → 一帧 24kHz/48kbps mp3 字节。缓存、播放、重试由上层
/// `EdgeTtsEngine` / `FallbackSpeechEngine` 处理。
class EdgeTtsClient {
  EdgeTtsClient({
    this.connectTimeout = const Duration(seconds: 4),
    this.receiveTimeout = const Duration(seconds: 9),
    Random? random,
    DateTime Function()? now,
  })  : _random = random ?? Random.secure(),
        _now = now ?? DateTime.now;

  final Duration connectTimeout;
  final Duration receiveTimeout;
  final Random _random;
  final DateTime Function() _now;

  static const String _host =
      'speech.platform.bing.com/consumer/speech/synthesize/readaloud';

  HttpClient? _httpClient;

  /// 复用同一个 HttpClient（保持 UA / 代理配置一致，省去每句重建连接池与配置开销）。
  /// WebSocket 仍每次开关，但底层 TLS 会话可复用，多个并发连接也互不干扰。
  HttpClient _ensureClient() {
    return _httpClient ??= HttpClient()
      ..connectionTimeout = connectTimeout
      // Edge 只放行真正的浏览器 UA；HttpClient 默认会把自己的 UA 拼在前面
      // （"Dart/3.x (dart:io), Mozilla/..."），直接导致 403，所以整串由这里给。
      ..userAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
          'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 '
          'Safari/537.36 Edg/143.0.0.0'
      ..findProxy = HttpClient.findProxyFromEnvironment;
  }

  void dispose() {
    _httpClient?.close(force: true);
    _httpClient = null;
  }

  String _buildUrl(String connectionId, DateTime now) =>
      'wss://$_host/edge/v1'
      '?TrustedClientToken=$edgeTrustedClientToken'
      '&ConnectionId=$connectionId'
      '&Sec-MS-GEC=${generateSecMsGecV2(now)}'
      '&Sec-MS-GEC-Version=$edgeSecMsGecVersion';

  Future<Uint8List> synthesize(EdgeSpeechSpec spec) async {
    final text = edgeSanitizeText(spec.text);
    if (text.isEmpty) {
      throw EdgeTtsException('这一句没有可朗读的文字');
    }
    final now = _now();
    final connectionId = edgeRandomHex(_random);
    final url = _buildUrl(connectionId, now);
    final headers = <String, String>{
      'Pragma': 'no-cache',
      'Cache-Control': 'no-cache',
      'Origin': 'chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold',
      'Accept-Language': 'en-US,en;q=0.9',
      'Cookie': 'muid=${edgeRandomHex(_random, true)};',
    };
    WebSocket? socket;
    StreamSubscription<dynamic>? sub;
    final httpClient = _ensureClient();
    try {
      socket = await WebSocket.connect(url,
              headers: headers, customClient: httpClient)
          .timeout(connectTimeout);
      socket.add(edgeConfigMessage(now));
      socket.add(edgeSsmlMessage(
        requestId: edgeRandomHex(_random),
        now: now,
        voiceShortName: spec.voice,
        text: text,
        rate: spec.rate,
        pitch: spec.pitch,
      ));
      final audio = BytesBuilder(copy: false);
      final done = Completer<void>();
      sub = socket.listen(
        (dynamic frame) {
          if (done.isCompleted) return;
          try {
            if (frame is String) {
              final path = edgeTextPath(frame);
              if (path == 'turn.end') done.complete();
            } else if (frame is List<int>) {
              final chunk = edgeBinaryAudio(
                  frame is Uint8List ? frame : Uint8List.fromList(frame));
              if (chunk != null && chunk.isNotEmpty) audio.add(chunk);
            }
          } catch (e) {
            done.completeError(
                EdgeTtsException('云端返回了无法解析的音频', detail: '$e'));
          }
        },
        onError: (Object e) {
          if (!done.isCompleted) {
            done.completeError(EdgeTtsException('云端语音连接中断',
                detail: e is WebSocketException ? e.message : '$e'));
          }
        },
        onDone: () {
          if (!done.isCompleted) {
            done.completeError(EdgeTtsException('云端连接提前断开，没等到朗读结束'));
          }
        },
        cancelOnError: true,
      );
      await done.future.timeout(receiveTimeout);
      final bytes = audio.toBytes();
      if (bytes.isEmpty) {
        throw EdgeTtsException('云端没有返回语音（可能被限流或音色暂不可用）');
      }
      return bytes;
    } on EdgeTtsException {
      rethrow;
    } on TimeoutException {
      throw EdgeTtsException('连不上云端语音（等待超时），已准备改用本机语音');
    } on WebSocketException catch (e) {
      final status = e.httpStatusCode;
      final msg = e.message;
      if (status == 403 || msg.contains('403')) {
        throw EdgeTtsException('云端语音服务拒绝了连接（可能被限流，请稍后重试）',
            detail: msg);
      }
      if (status == 429 || msg.contains('429')) {
        throw EdgeTtsException('云端语音请求太频繁，请稍后再试', detail: msg);
      }
      throw EdgeTtsException('连不上云端语音，请检查网络', detail: msg);
    } on SocketException catch (e) {
      throw EdgeTtsException('连不上云端语音，请检查网络', detail: e.message);
    } on HandshakeException catch (e) {
      throw EdgeTtsException('云端语音安全连接失败（请检查手机时间与网络）',
          detail: e.message);
    } catch (e) {
      throw EdgeTtsException('云端语音合成失败', detail: '$e');
    } finally {
      try {
        await sub?.cancel();
      } catch (_) {
        // 订阅已结束：忽略。
      }
      try {
        await socket?.close();
      } catch (_) {
        // 连接已断：忽略关闭异常。
      }
    }
  }
}
