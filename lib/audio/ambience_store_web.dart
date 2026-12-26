import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:web/web.dart' as web;

import 'custom_ambience.dart';

const _nameKey = 'reader.ambience.custom.v1';
const _dbName = 'paper-book-reader-ambience';
const _store = 'custom';
const _recordKey = 'current';

Future<web.IDBDatabase> _open() {
  final result = Completer<web.IDBDatabase>();
  final request = web.window.indexedDB.open(_dbName, 1);
  request.onupgradeneeded = ((web.Event _) {
    final db = request.result as web.IDBDatabase;
    if (!db.objectStoreNames.contains(_store)) db.createObjectStore(_store);
  }).toJS;
  request.onsuccess = ((web.Event _) {
    if (!result.isCompleted) result.complete(request.result as web.IDBDatabase);
  }).toJS;
  request.onerror = ((web.Event _) {
    if (!result.isCompleted) {
      result.completeError(StateError('无法打开环境音存储'));
    }
  }).toJS;
  return result.future;
}

Future<void> saveCustomAmbience(Uint8List bytes, String name) async {
  final db = await _open();
  try {
    final tx = db.transaction(_store.toJS, 'readwrite');
    final done = Completer<void>();
    tx.oncomplete = ((web.Event _) {
      done.complete();
    }).toJS;
    tx.onabort = ((web.Event _) {
      if (!done.isCompleted) {
        done.completeError(StateError('环境音保存失败，可能是浏览器存储空间不足'));
      }
    }).toJS;
    tx.objectStore(_store).put(bytes.toJS, _recordKey.toJS);
    await done.future;
  } finally {
    db.close();
  }
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_nameKey, ambienceDisplayName(name));
}

Future<String?> customAmbienceName() async =>
    (await SharedPreferences.getInstance()).getString(_nameKey);

Future<CustomAmbience?> readCustomAmbience() async {
  final name = await customAmbienceName();
  if (name == null) return null;
  final db = await _open();
  try {
    final tx = db.transaction(_store.toJS, 'readonly');
    final request = tx.objectStore(_store).get(_recordKey.toJS);
    final result = Completer<JSUint8Array?>();
    request.onsuccess = ((web.Event _) {
      result.complete(request.result as JSUint8Array?);
    }).toJS;
    request.onerror = ((web.Event _) {
      result.completeError(StateError('读取自定义环境音失败'));
    }).toJS;
    final data = await result.future;
    if (data == null) return null;
    return CustomAmbience(name: name, bytes: data.toDart);
  } catch (_) {
    return null;
  } finally {
    db.close();
  }
}

Future<void> clearCustomAmbience() async {
  final db = await _open();
  try {
    final tx = db.transaction(_store.toJS, 'readwrite');
    final done = Completer<void>();
    tx.oncomplete = ((web.Event _) {
      done.complete();
    }).toJS;
    tx.onabort = ((web.Event _) {
      if (!done.isCompleted) done.complete();
    }).toJS;
    tx.objectStore(_store).delete(_recordKey.toJS);
    await done.future;
  } catch (_) {
    // 数据清理失败时仍清掉名称，避免界面显示一个打不开的自定义音源
  } finally {
    db.close();
  }
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove(_nameKey);
}
