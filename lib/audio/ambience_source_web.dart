import 'dart:js_interop';

import 'package:audioplayers/audioplayers.dart';
import 'package:web/web.dart' as web;

import 'custom_ambience.dart';

String _mimeFor(String name) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.wav')) return 'audio/wav';
  if (lower.endsWith('.ogg') || lower.endsWith('.oga') || lower.endsWith('.opus')) {
    return 'audio/ogg';
  }
  if (lower.endsWith('.m4a') || lower.endsWith('.aac')) return 'audio/mp4';
  if (lower.endsWith('.flac')) return 'audio/flac';
  if (lower.endsWith('.webm')) return 'audio/webm';
  return 'audio/mpeg';
}

Source ambienceSourceFor(CustomAmbience ambience) {
  final bytes = ambience.bytes;
  if (bytes == null) throw StateError('自定义环境音数据缺失');
  final blob = web.Blob(
      [bytes.toJS].toJS, web.BlobPropertyBag(type: _mimeFor(ambience.name)));
  return UrlSource(web.URL.createObjectURL(blob));
}
