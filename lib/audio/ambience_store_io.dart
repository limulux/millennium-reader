import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'custom_ambience.dart';

const _nameKey = 'reader.ambience.custom.v1';
const _fileKey = 'reader.ambience.custom.file.v1';

Future<Directory> _dir() async {
  final dir = await getApplicationSupportDirectory();
  await dir.create(recursive: true);
  return dir;
}

String _extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '.mp3';
  final ext = name.substring(dot + 1).toLowerCase();
  return RegExp(r'^[a-z0-9]{1,5}$').hasMatch(ext) ? '.$ext' : '.mp3';
}

Future<void> saveCustomAmbience(Uint8List bytes, String name) async {
  final dir = await _dir();
  final prefs = await SharedPreferences.getInstance();
  final old = prefs.getString(_fileKey);
  final file = File('${dir.path}/custom_ambience${_extensionOf(name)}');
  await file.writeAsBytes(bytes, flush: true);
  if (old != null && old != 'custom_ambience${_extensionOf(name)}') {
    final oldFile = File('${dir.path}/$old');
    if (await oldFile.exists()) {
      try {
        await oldFile.delete();
      } catch (_) {/* 旧文件清理失败不影响新文件 */}
    }
  }
  await prefs.setString(_nameKey, ambienceDisplayName(name));
  await prefs.setString(_fileKey, 'custom_ambience${_extensionOf(name)}');
}

Future<String?> customAmbienceName() async =>
    (await SharedPreferences.getInstance()).getString(_nameKey);

Future<CustomAmbience?> readCustomAmbience() async {
  final prefs = await SharedPreferences.getInstance();
  final name = prefs.getString(_nameKey);
  final fileName = prefs.getString(_fileKey);
  if (name == null || fileName == null) return null;
  final file = File('${(await _dir()).path}/$fileName');
  if (!await file.exists()) return null;
  return CustomAmbience(name: name, path: file.path);
}

Future<void> clearCustomAmbience() async {
  final prefs = await SharedPreferences.getInstance();
  final fileName = prefs.getString(_fileKey);
  if (fileName != null) {
    final file = File('${(await _dir()).path}/$fileName');
    if (await file.exists()) {
      try {
        await file.delete();
      } catch (_) {/* 删除失败时下次仍以「无自定义」为准 */}
    }
  }
  await prefs.remove(_nameKey);
  await prefs.remove(_fileKey);
}
