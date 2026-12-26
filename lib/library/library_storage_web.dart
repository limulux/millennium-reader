import 'dart:async';
import 'dart:js_interop';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:web/web.dart' as web;

const _legacyKey = 'reader.importedLibrary.v1';
const _store = 'library';
const separateBookRecords = false;
Future<List<String>> readBookRecords() async => [];
Future<void> writeBookRecord(int id, String value) =>
    Future.error(UnsupportedError('浏览器使用 IndexedDB 书库'));
Future<void> markLibraryMigrated() async {}

/// 浏览器端整库一条记录，删除后由 writeLibrary 覆盖。
Future<void> deleteBookRecord(int id) async {}

Future<web.IDBDatabase> _open() {
  final result = Completer<web.IDBDatabase>();
  final request = web.window.indexedDB.open('paper-book-reader', 1);
  request.onupgradeneeded = ((web.Event _) {
    (request.result as web.IDBDatabase).createObjectStore(_store);
  }).toJS;
  request.onsuccess = ((web.Event _) {
    if (!result.isCompleted) result.complete(request.result as web.IDBDatabase);
  }).toJS;
  request.onerror = ((web.Event _) {
    if (!result.isCompleted) result.completeError(StateError('无法打开浏览器书库'));
  }).toJS;
  return result.future;
}

Future<String?> readLibrary() async {
  final db = await _open();
  try {
    final tx = db.transaction(_store.toJS, 'readonly');
    final request = tx.objectStore(_store).get('current'.toJS);
    final result = Completer<String?>();
    request.onsuccess = ((web.Event _) {
      result.complete(request.result?.dartify() as String?);
    }).toJS;
    request.onerror = ((web.Event _) {
      result.completeError(StateError('无法读取浏览器书库'));
    }).toJS;
    final value = await result.future;
    // Read existing installations without discarding their previous copy.
    return value ??
        (await SharedPreferences.getInstance()).getString(_legacyKey);
  } finally {
    db.close();
  }
}

Future<void> writeLibrary(String value) async {
  final db = await _open();
  try {
    final tx = db.transaction(_store.toJS, 'readwrite');
    final result = Completer<void>();
    tx.oncomplete = ((web.Event _) {
      result.complete();
    }).toJS;
    tx.onabort = ((web.Event _) {
      if (!result.isCompleted) {
        result.completeError(StateError('浏览器书库写入失败，可能是存储空间不足'));
      }
    }).toJS;
    tx.objectStore(_store).put(value.toJS, 'current'.toJS);
    await result.future;
  } finally {
    db.close();
  }
}
