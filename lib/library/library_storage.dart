import 'library_storage_web.dart' if (dart.library.io) 'library_storage_io.dart'
    as platform;

/// 保存用户导入的书籍。原始样书由应用资源提供。
Future<String?> readLibrary() => platform.readLibrary();
Future<void> writeLibrary(String value) => platform.writeLibrary(value);
const separateBookRecords = platform.separateBookRecords;
Future<List<String>> readBookRecords() => platform.readBookRecords();
Future<void> writeBookRecord(int id, String value) =>
    platform.writeBookRecord(id, value);
Future<void> deleteBookRecord(int id) => platform.deleteBookRecord(id);
Future<void> markLibraryMigrated() => platform.markLibraryMigrated();
