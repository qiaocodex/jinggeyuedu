import 'dart:convert';
import 'dart:typed_data';

import 'package:hive_ce_flutter/hive_flutter.dart';

import '../../core/utils/chapter_splitter.dart';
import '../models/achievement.dart';
import '../models/book.dart';
import '../models/book_source.dart';
import '../models/bookmark.dart';
import '../models/highlight.dart';
import '../models/reader_settings.dart';
import '../models/reading_stats.dart';
import '../models/user_profile.dart';
import '../models/vocab_entry.dart';
import '../models/webdav_account.dart';

/// 本地持久化层：全部数据（含章节正文）保存在 Hive 中。
/// Web 端落在 IndexedDB，桌面端落在本地应用数据目录。
class AppStorage {
  AppStorage._(
    this._books,
    this._chapters,
    this._toc,
    this._settings,
    this._sources,
    this._bookmarks,
    this._highlights,
    this._vocab,
    this._user,
    this._stats,
    this._history,
    this._cloud,
    this._meta,
    this._covers,
    this._images,
  );

  final Box<String> _books;
  final Box<String> _chapters;
  final Box<String> _toc;
  final Box<String> _settings;
  final Box<String> _sources;
  final Box<String> _bookmarks;
  final Box<String> _highlights;
  final Box<String> _vocab;
  final Box<String> _user;
  final Box<String> _stats;
  final Box<String> _history;
  final Box<String> _cloud;
  final Box<String> _meta;
  final Box<Uint8List> _covers;
  final Box<Uint8List> _images;

  static Future<AppStorage> open() async {
    await Hive.initFlutter();
    return AppStorage._(
      await Hive.openBox<String>('jingge_books_v1'),
      await Hive.openBox<String>('jingge_chapters_v1'),
      await Hive.openBox<String>('jingge_toc_v1'),
      await Hive.openBox<String>('jingge_settings_v1'),
      await Hive.openBox<String>('jingge_sources_v1'),
      await Hive.openBox<String>('jingge_bookmarks_v1'),
      await Hive.openBox<String>('jingge_user_v1'),
      await Hive.openBox<String>('jingge_stats_v1'),
      await Hive.openBox<String>('jingge_history_v1'),
      await Hive.openBox<String>('jingge_highlights_v1'),
      await Hive.openBox<String>('jingge_vocab_v1'),
      await Hive.openBox<String>('jingge_cloud_v1'),
      await Hive.openBox<String>('jingge_meta_v1'),
      await Hive.openBox<Uint8List>('jingge_covers_v1'),
      await Hive.openBox<Uint8List>('jingge_images_v1'),
    );
  }

  // ---------------- 正文插图 ----------------

  Future<void> writeImages(
    String bookId,
    Map<String, Uint8List> images,
  ) async {
    if (images.isEmpty) return;
    await _images.putAll({
      for (final entry in images.entries) '$bookId::${entry.key}': entry.value,
    });
  }

  Uint8List? readImage(String bookId, String imageId) {
    return _images.get('$bookId::$imageId');
  }

  Future<void> deleteImagesForBook(String bookId) async {
    final keys = _images.keys
        .where((key) => key.toString().startsWith('$bookId::'))
        .toList();
    if (keys.isNotEmpty) await _images.deleteAll(keys);
  }

  // ---------------- 封面 ----------------

  Uint8List? readCover(String bookId) => _covers.get(bookId);

  Future<void> writeCover(String bookId, Uint8List bytes) async {
    await _covers.put(bookId, bytes);
  }

  Future<void> deleteCover(String bookId) async {
    await _covers.delete(bookId);
  }

  Map<String, Uint8List> readAllCovers() {
    final result = <String, Uint8List>{};
    for (final key in _covers.keys) {
      final value = _covers.get(key);
      if (value != null && value.isNotEmpty) {
        result[key.toString()] = value;
      }
    }
    return result;
  }

  // ---------------- 书籍 ----------------

  List<Book> readBooks() {
    return _decodeAll(_books.values, Book.fromJson);
  }

  Future<void> writeBooks(List<Book> books) async {
    await _books.clear();
    await _books.putAll({
      for (final book in books) book.id: jsonEncode(book.toJson()),
    });
  }

  Future<void> saveBook(Book book) async {
    await _books.put(book.id, jsonEncode(book.toJson()));
  }

  Future<void> saveBookContent(
    String bookId,
    List<ChapterDraft> chapters,
  ) async {
    await _toc.put(
      bookId,
      jsonEncode(chapters.map((chapter) => chapter.title).toList()),
    );
    final entries = <String, String>{};
    for (var i = 0; i < chapters.length; i++) {
      entries['$bookId::$i'] = chapters[i].content;
    }
    await _chapters.putAll(entries);
  }

  Future<List<String>> readChapterTitles(String bookId) async {
    final raw = _toc.get(bookId);
    if (raw == null) return const <String>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<String>().toList();
      }
    } catch (_) {
      // 忽略损坏的目录缓存。
    }
    return const <String>[];
  }

  Future<String> readChapter(String bookId, int index) async {
    return _chapters.get('$bookId::$index') ?? '';
  }

  /// 只写入目录标题（网络书源按需拉取正文时使用）。
  Future<void> saveToc(String bookId, List<String> titles) async {
    await _toc.put(bookId, jsonEncode(titles));
  }

  /// 缓存单章正文，下次阅读同一章无需再次联网。
  Future<void> writeChapter(
    String bookId,
    int index,
    String content,
  ) async {
    await _chapters.put('$bookId::$index', content);
  }

  /// 网络书源的目录结构（书源 id + 每章正文地址）。
  String? readSourceToc(String bookId) => _meta.get('source_toc::$bookId');

  Future<void> writeSourceToc(String bookId, String json) async {
    await _meta.put('source_toc::$bookId', json);
  }

  Future<void> deleteSourceToc(String bookId) async {
    await _meta.delete('source_toc::$bookId');
  }

  Future<void> deleteBookContent(String bookId, int chapterCount) async {
    await _toc.delete(bookId);
    await _meta.delete('remote_index::$bookId');
    await deleteSourceToc(bookId);
    await _chapters.deleteAll([
      for (var i = 0; i < chapterCount; i++) '$bookId::$i',
    ]);
  }

  Future<void> deleteBook(Book book) async {
    await deleteBookContent(book.id, book.totalChapters);
    await deleteHighlightsForBook(book.id);
    await deleteCover(book.id);
    await deleteImagesForBook(book.id);
    await _books.delete(book.id);
  }

  // ---------------- 设置 / 用户 / 统计 ----------------

  ReaderSettings readSettings() {
    final raw = _settings.get('reader');
    if (raw == null) return ReaderSettings.defaults();
    try {
      return ReaderSettings.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return ReaderSettings.defaults();
    }
  }

  Future<void> writeSettings(ReaderSettings settings) async {
    await _settings.put('reader', jsonEncode(settings.toJson()));
  }

  UserProfile readProfile() {
    final raw = _user.get('me');
    if (raw == null) return UserProfile.defaults();
    try {
      return UserProfile.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return UserProfile.defaults();
    }
  }

  Future<void> writeProfile(UserProfile profile) async {
    await _user.put('me', jsonEncode(profile.toJson()));
  }

  ReadingStats readStats() {
    final raw = _stats.get('stats');
    if (raw == null) return ReadingStats.empty();
    try {
      return ReadingStats.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return ReadingStats.empty();
    }
  }

  Future<void> writeStats(ReadingStats stats) async {
    await _stats.put('stats', jsonEncode(stats.toJson()));
  }

  // ---------------- 书源 ----------------

  List<BookSource> readSources() {
    return _decodeAll(_sources.values, BookSource.fromJson);
  }

  Future<void> writeSources(List<BookSource> sources) async {
    await _sources.clear();
    await _sources.putAll({
      for (final source in sources) source.id: jsonEncode(source.toJson()),
    });
  }

  // ---------------- 书签 ----------------

  List<Bookmark> readBookmarks() {
    return _decodeAll(_bookmarks.values, Bookmark.fromJson);
  }

  Future<void> writeBookmarks(List<Bookmark> bookmarks) async {
    await _bookmarks.clear();
    await _bookmarks.putAll({
      for (final bookmark in bookmarks)
        bookmark.id: jsonEncode(bookmark.toJson()),
    });
  }

  // ---------------- 高亮与笔记 ----------------

  List<Highlight> readHighlights() {
    return _decodeAll(_highlights.values, Highlight.fromJson);
  }

  Future<void> writeHighlights(List<Highlight> highlights) async {
    await _highlights.clear();
    await _highlights.putAll({
      for (final h in highlights) h.id: jsonEncode(h.toJson()),
    });
  }

  Future<void> deleteHighlightsForBook(String bookId) async {
    final ids = <dynamic>[];
    for (final key in _highlights.keys) {
      final raw = _highlights.get(key);
      if (raw == null) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map && decoded['bookId'] == bookId) {
          ids.add(key);
        }
      } catch (_) {
        // 跳过损坏记录。
      }
    }
    if (ids.isNotEmpty) await _highlights.deleteAll(ids);
  }

  // ---------------- 生词本 ----------------

  List<VocabEntry> readVocab() {
    return _decodeAll(_vocab.values, VocabEntry.fromJson);
  }

  Future<void> writeVocab(List<VocabEntry> vocab) async {
    await _vocab.clear();
    await _vocab.putAll({
      for (final v in vocab) v.id: jsonEncode(v.toJson()),
    });
  }

  // ---------------- 成就解锁 ----------------

  List<AchievementUnlock> readAchievementUnlocks() {
    final raw = _meta.get('achievements_unlocked');
    if (raw == null) return <AchievementUnlock>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map(
              (m) => AchievementUnlock.fromJson(
                m.map((k, v) => MapEntry(k.toString(), v)),
              ),
            )
            .toList();
      }
    } catch (_) {
      // 忽略损坏数据。
    }
    return <AchievementUnlock>[];
  }

  Future<void> writeAchievementUnlocks(
    List<AchievementUnlock> unlocks,
  ) async {
    await _meta.put(
      'achievements_unlocked',
      jsonEncode(unlocks.map((u) => u.toJson()).toList()),
    );
  }

  // ---------------- 搜索历史 ----------------

  List<String> readSearchHistory() {
    final raw = _history.get('search');
    if (raw == null) return <String>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.whereType<String>().toList();
    } catch (_) {
      // 忽略损坏数据。
    }
    return <String>[];
  }

  Future<void> writeSearchHistory(List<String> history) async {
    await _history.put('search', jsonEncode(history));
  }

  // ---------------- 模拟云端 ----------------

  String? readCloudSnapshot() => _cloud.get('snapshot');

  Future<void> writeCloudSnapshot(String snapshot) async {
    await _cloud.put('snapshot', snapshot);
  }

  DateTime? readLastSyncedAt() {
    final raw = _meta.get('last_synced_at');
    if (raw == null) return null;
    return DateTime.tryParse(raw);
  }

  Future<void> writeLastSyncedAt(DateTime time) async {
    await _meta.put('last_synced_at', time.toIso8601String());
  }

  // ---------------- 云盘（WebDAV） ----------------

  WebDavAccount readWebDavAccount() {
    final raw = _meta.get('webdav_account');
    if (raw == null) return WebDavAccount.empty;
    try {
      return WebDavAccount.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return WebDavAccount.empty;
    }
  }

  Future<void> writeWebDavAccount(WebDavAccount account) async {
    await _meta.put('webdav_account', jsonEncode(account.toJson()));
  }

  /// 保存云盘 TXT 的章节目录与字节偏移索引，正文仍留在云端。
  Future<void> saveRemoteToc(
    String bookId,
    List<String> titles,
    String indexJson,
  ) async {
    await _toc.put(bookId, jsonEncode(titles));
    await _meta.put('remote_index::$bookId', indexJson);
  }

  String? readRemoteIndex(String bookId) => _meta.get('remote_index::$bookId');

  // ---------------- 初始化标记 ----------------

  bool get hasSeededSample => _meta.get('sample_seeded') == '1';

  Future<void> markSampleSeeded() async {
    await _meta.put('sample_seeded', '1');
  }

  String? readMeta(String key) => _meta.get(key);

  Future<void> writeMeta(String key, String value) async {
    await _meta.put(key, value);
  }

  List<T> _decodeAll<T>(
    Iterable<String> values,
    T Function(Map<String, dynamic>) decoder,
  ) {
    final result = <T>[];
    for (final raw in values) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          result.add(decoder(decoded));
        }
      } catch (_) {
        // 跳过损坏的记录，不影响其余数据。
      }
    }
    return result;
  }
}
