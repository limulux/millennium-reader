import 'dart:io';
import 'dart:convert';

import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';

bool _isLibrary(String raw) => jsonDecode(raw) is List;

Future<File> _libraryFile() async {
  final dir = await getApplicationSupportDirectory();
  await dir.create(recursive: true);
  return File('${dir.path}/reader_library.json');
}

Future<String?> readLibrary() async {
  final file = await _libraryFile();
  if (await File('${file.path}.migrated').exists()) return null;
  final backup = File('${file.path}.bak');
  Object? failure;
  for (final candidate in [file, backup]) {
    if (!await candidate.exists()) continue;
    try {
      final raw = await candidate.readAsString();
      if (!await compute(_isLibrary, raw)) {
        throw const FormatException('书库格式无效');
      }
      return raw;
    } catch (e) {
      failure = e;
    }
  }
  if (failure != null) throw FormatException('书库及备份无法读取：$failure');
  return null;
}

const separateBookRecords = true;

Future<Directory> _recordsDirectory() async {
  final file = await _libraryFile();
  return Directory('${file.path}.books')..createSync(recursive: true);
}

Future<List<String>> readBookRecords() async {
  final dir = await _recordsDirectory();
  final files = await dir
      .list()
      .where((f) => f is File && f.path.endsWith('.json'))
      .cast<File>()
      .toList();
  return Future.wait(files.map((f) => f.readAsString()));
}

Future<void> writeBookRecord(int id, String value) async {
  final dir = await _recordsDirectory();
  final file = File('${dir.path}/$id.json');
  final pending = File('${file.path}.pending');
  await pending.writeAsString(value, flush: true);
  await pending.rename(file.path);
}

Future<void> deleteBookRecord(int id) async {
  final dir = await _recordsDirectory();
  final paths = <String>[
    '${dir.path}/$id.json',
    '${dir.path}/$id.json.pending',
  ];
  for (final path in paths) {
    final file = File(path);
    if (await file.exists()) await file.delete();
  }
}

Future<void> markLibraryMigrated() async {
  final file = await _libraryFile();
  await File('${file.path}.migrated').writeAsString('1', flush: true);
}

Future<void> writeLibrary(String value) async {
  final file = await _libraryFile();
  final pending = File('${file.path}.pending');
  final backup = File('${file.path}.bak');
  await pending.writeAsString(value, flush: true);
  // Preserve the last readable copy until the new file is in place.
  if (await file.exists()) {
    try {
      final old = await file.readAsString();
      if (jsonDecode(old) is List) await file.copy(backup.path);
    } on FormatException {
      // Keep the existing backup if the primary was damaged.
    }
  }
  try {
    await pending.rename(file.path);
  } catch (_) {
    if (await backup.exists()) await backup.copy(file.path);
    rethrow;
  }
}
