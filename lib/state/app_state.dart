import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/utils/formatters.dart';
import '../data/models/achievement.dart';
import '../data/models/book.dart';
import '../data/models/book_source.dart';
import '../data/models/bookmark.dart';
import '../data/models/highlight.dart';
import '../data/models/reader_settings.dart';
import '../data/models/reading_stats.dart';
import '../data/models/search_result.dart';
import '../data/models/user_profile.dart';
import '../data/models/vocab_entry.dart';
import '../data/models/webdav_account.dart';
import '../data/services/app_storage.dart';
import '../data/services/book_import_service.dart';
import '../data/services/book_source_service.dart';
import '../data/services/cloud_sync_service.dart';
import '../data/services/dictionary_service.dart';
import '../data/services/legado_engine.dart';
import '../data/services/remote_book_service.dart';
import '../data/services/sample_library.dart';
import '../data/services/webdav_service.dart';

class SourceImportSummary {
  const SourceImportSummary({
    required this.added,
    required this.skipped,
    required this.errors,
  });

  final int added;
  final int skipped;
  final List<String> errors;
}

class AppState extends ChangeNotifier {
  AppState._(this._storage)
    : _sourceService = BookSourceService(),
      _cloudService = CloudSyncService(_storage);

  final AppStorage _storage;
  final BookSourceService _sourceService;
  final CloudSyncService _cloudService;
  final DictionaryService _dictionary = DictionaryService();
  final LegadoEngine _legadoEngine = LegadoEngine();
  final math.Random _random = math.Random();
  final Map<String, String> _chapterCache = <String, String>{};
  final Map<String, RemoteTxtBook> _remoteBooks = <String, RemoteTxtBook>{};
  final Map<String, _SourceBookRef> _sourceBookRefs =
      <String, _SourceBookRef>{};
  final Map<String, Uint8List> _covers = <String, Uint8List>{};
  final Map<String, Uint8List> _images = <String, Uint8List>{};
  final Set<String> _validatingSources = <String>{};

  WebDavAccount _webDav = WebDavAccount.empty;
  WebDavService? _webDavService;

  List<Book> _books = <Book>[];
  List<BookSource> _sources = <BookSource>[];
  List<Bookmark> _bookmarks = <Bookmark>[];
  List<Highlight> _highlights = <Highlight>[];
  List<VocabEntry> _vocab = <VocabEntry>[];
  List<AchievementUnlock> _unlockedAchievements = <AchievementUnlock>[];

  /// 待展示的成就解锁提示队列。UI 层（AchievementToastListener）监听并消费，
  /// 消费后调用 [consumeAchievementToasts] 清空。
  final ValueNotifier<List<AchievementDef>> achievementToasts =
      ValueNotifier<List<AchievementDef>>(const <AchievementDef>[]);

  /// 成就评估重入守卫，避免并发触发导致冗余评估与写盘。
  bool _checkingAchievements = false;

  List<String> _searchHistory = <String>[];
  ReaderSettings _settings = ReaderSettings.defaults();
  UserProfile _profile = UserProfile.defaults();
  ReadingStats _stats = ReadingStats.empty();
  DateTime? _lastSyncedAt;
  bool _syncing = false;
  Timer? _settingsPersistTimer;

  static Future<AppState> load(AppStorage storage) async {
    final state = AppState._(storage);
    state._books = storage.readBooks();
    state._settings = storage.readSettings();
    state._profile = storage.readProfile();
    state._stats = storage.readStats();
    state._bookmarks = storage.readBookmarks();
    state._highlights = storage.readHighlights();
    state._vocab = storage.readVocab();
    state._unlockedAchievements = storage.readAchievementUnlocks();
    state._searchHistory = storage.readSearchHistory();
    state._sources = storage.readSources();
    state._webDav = storage.readWebDavAccount();
    if (state._sources.isEmpty) {
      state._sources = buildDefaultSources();
      await storage.writeSources(state._sources);
    }
    await state._migrateSourceCompatibility();
    await state._ensureCuratedSources();
    await state._repairCuratedSources();
    await state._pruneLegacyDefaultSources();
    state._lastSyncedAt = storage.readLastSyncedAt();
    state._covers.addAll(storage.readAllCovers());
    await state._seedFirstRun();
    unawaited(state.checkAchievements());
    return state;
  }

  /// 一次性清理：把当前引擎确定无法解析的规则源停用，避免每次搜索都产生
  /// 大量超时与「暂不可用」提示。用户仍可在书源管理里手动重新启用。
  Future<void> _migrateSourceCompatibility() async {
    if (_storage.readMeta('source_compat_v1') == '1') return;
    var changed = false;
    for (var i = 0; i < _sources.length; i++) {
      final source = _sources[i];
      if (!source.isLegado) continue;
      final rule = legadoRuleSourceOf(source);
      final reason = rule?.unsupportedReason;
      if (reason != null && source.enabled) {
        _sources[i] = source.copyWith(
          enabled: false,
          status: SourceStatus.failed,
          message: reason,
        );
        changed = true;
      }
    }
    if (changed) await _storage.writeSources(_sources);
    await _storage.writeMeta('source_compat_v1', '1');
  }

  /// 为老版本升级用户补种内置可读书源（只补一次，不覆盖用户已有书源）。
  Future<void> _ensureCuratedSources() async {
    if (_storage.readMeta('curated_sources_v2') == '1') return;
    var changed = false;
    for (final source in buildCuratedSources()) {
      if (_sources.any((item) => item.id == source.id)) continue;
      // 同站点存在兼容的规则源时不重复添加；不兼容的同站源不阻挡内置源。
      final hasCompatible = _sources.any((item) {
        if (!_sameSourceHost(item.url, source.url)) return false;
        final rule = legadoRuleSourceOf(item);
        return rule != null && rule.unsupportedReason == null;
      });
      if (!hasCompatible) {
        _sources.add(source);
        changed = true;
      }
    }
    if (changed) await _storage.writeSources(_sources);
    await _storage.writeMeta('curated_sources_v2', '1');
  }

  /// 旧版本可能残留同站点的普通 HTTP 书源（没有规则），会导致「缺少
  /// {keyword} 占位符」而无法搜索。这里统一切换成内置规则源。
  Future<void> _repairCuratedSources() async {
    var changed = false;
    for (final curated in buildCuratedSources()) {
      final host = Uri.tryParse(curated.url)?.host;
      final matches = <BookSource>[];
      _sources.removeWhere((source) {
        final sameId = source.id == curated.id;
        final sameHost =
            host != null &&
            host.isNotEmpty &&
            Uri.tryParse(source.url)?.host == host;
        if (sameId || sameHost) {
          matches.add(source);
          return true;
        }
        return false;
      });
      if (matches.isEmpty) continue;
      final enabled = matches.any((source) => source.enabled);
      BookSource? valid;
      for (final source in matches) {
        if (legadoRuleSourceOf(source) != null) {
          valid = source;
          break;
        }
      }
      // 同站的普通 HTTP 源没有规则，直接替换为内置规则源。
      _sources.add((valid ?? curated).copyWith(enabled: enabled));
      changed = true;
    }
    if (changed) await _storage.writeSources(_sources);
  }

  /// 只保留内置笔趣阁365：清理旧版本自动补种的公共书源与示例源。
  Future<void> _pruneLegacyDefaultSources() async {
    if (_storage.readMeta('default_sources_v3') == '1') return;
    const legacyIds = <String>{
      'source-builtin-sample',
      'source-open-library',
      'source-gutenberg',
    };
    final before = _sources.length;
    _sources.removeWhere((source) => legacyIds.contains(source.id));
    if (_sources.length != before) await _storage.writeSources(_sources);
    await _storage.writeMeta('default_sources_v3', '1');
  }

  /// 重新添加被删除的内置可读书源（不影响其它书源），返回新增数量。
  Future<int> restoreBuiltinSources() async {
    var added = 0;
    for (final source in buildCuratedSources()) {
      final exists = _sources.any(
        (item) => item.id == source.id || _sameSourceHost(item.url, source.url),
      );
      if (!exists) {
        _sources.add(source);
        added++;
      }
    }
    if (added > 0) {
      await _storage.writeSources(_sources);
      notifyListeners();
    }
    return added;
  }

  bool _sameSourceHost(String a, String b) {
    final first = Uri.tryParse(a);
    final second = Uri.tryParse(b);
    return first != null &&
        second != null &&
        first.host.isNotEmpty &&
        first.host == second.host;
  }

  Future<void> _seedFirstRun() async {
    if (_storage.hasSeededSample) return;
    try {
      final sample = sampleBooks.first;
      await _addParsedBook(
        ParsedBook(
          title: sample.title,
          author: sample.author,
          chapters: sample.chapters,
          format: BookFormat.txt,
        ),
        origin: 'sample',
        notify: false,
      );
    } catch (_) {
      // 示例书籍写入失败不影响首次启动。
    }
    await _storage.markSampleSeeded();
  }

  // ==================== 只读数据 ====================

  List<Book> get books => List.unmodifiable(_books);

  /// 书籍封面原始字节；没有内嵌封面时返回 null。
  Uint8List? coverFor(String bookId) => _covers[bookId];

  /// 已缓存的插图字节（同步读取，供阅读器 build 期间直接使用）。
  Uint8List? imageFor(String bookId, String imageId) =>
      _images['$bookId::$imageId'];

  /// 按需从本地存储加载插图，命中缓存直接返回。
  Future<Uint8List?> loadImage(String bookId, String imageId) async {
    final key = '$bookId::$imageId';
    final cached = _images[key];
    if (cached != null) return cached;
    final bytes = _storage.readImage(bookId, imageId);
    if (bytes == null || bytes.isEmpty) return null;
    _images[key] = bytes;
    while (_images.length > 24) {
      _images.remove(_images.keys.first);
    }
    return bytes;
  }

  List<BookSource> get sources => List.unmodifiable(_sources);

  List<Bookmark> get bookmarks => List.unmodifiable(_bookmarks);

  ReaderSettings get settings => _settings;

  UserProfile get profile => _profile;

  ReadingStats get stats => _stats;

  List<String> get searchHistory => List.unmodifiable(_searchHistory);

  DateTime? get lastSyncedAt => _lastSyncedAt;

  bool get syncing => _syncing;

  int get enabledSourceCount =>
      _sources.where((source) => source.enabled).length;

  int get availableSourceCount => _sources
      .where((source) => source.status == SourceStatus.available)
      .length;

  int get startedBookCount => _books.where((book) => book.progress > 0).length;

  int get bookmarkCount => _bookmarks.length;

  List<Highlight> get highlights => List.unmodifiable(_highlights);

  List<VocabEntry> get vocab => List.unmodifiable(_vocab);

  List<AchievementUnlock> get unlockedAchievements =>
      List.unmodifiable(_unlockedAchievements);

  Set<String> get unlockedAchievementIds =>
      _unlockedAchievements.map((u) => u.id).toSet();

  int get highlightCount => _highlights.length;

  int get vocabCount => _vocab.length;

  int get finishedBookCount => _books.where((book) => book.finished).length;

  int get totalAchievementCount => kAchievements.length;

  AchievementContext get achievementContext => AchievementContext(
    stats: _stats,
    bookCount: _books.length,
    finishedBookCount: finishedBookCount,
    bookmarkCount: _bookmarks.length,
    highlightCount: _highlights.length,
    sourceCount: _sources.length,
    searchCount: _searchHistory.length,
    vocabCount: _vocab.length,
  );

  bool isValidatingSource(String id) => _validatingSources.contains(id);

  Book? bookById(String bookId) {
    for (final book in _books) {
      if (book.id == bookId) return book;
    }
    return null;
  }

  Book? bookByTitle(String title) {
    for (final book in _books) {
      if (book.title == title) return book;
    }
    return null;
  }

  List<Book> get recentBooks {
    final list = [..._books];
    list.sort((a, b) {
      final aTime = a.lastReadAt ?? a.addedAt;
      final bTime = b.lastReadAt ?? b.addedAt;
      return bTime.compareTo(aTime);
    });
    return list;
  }

  Book? get continueReading {
    Book? latest;
    for (final book in _books) {
      final readAt = book.lastReadAt;
      if (readAt == null) continue;
      if (latest == null || readAt.isAfter(latest.lastReadAt!)) {
        latest = book;
      }
    }
    if (latest != null) return latest;
    return _books.isEmpty ? null : recentBooks.first;
  }

  List<Bookmark> bookmarksFor(String bookId) {
    final list = _bookmarks.where((mark) => mark.bookId == bookId).toList();
    list.sort((a, b) {
      if (a.chapterIndex != b.chapterIndex) {
        return a.chapterIndex.compareTo(b.chapterIndex);
      }
      return a.fraction.compareTo(b.fraction);
    });
    return list;
  }

  bool isBookmarked(String bookId, int chapterIndex) {
    return _bookmarks.any(
      (mark) => mark.bookId == bookId && mark.chapterIndex == chapterIndex,
    );
  }

  // ==================== 导入与删除 ====================

  Future<Book> importBook({
    required Uint8List bytes,
    required String fileName,
  }) async {
    final parsed = BookImportService.parseFile(
      bytes: bytes,
      fileName: fileName,
    );
    return _addParsedBook(parsed, origin: 'local');
  }

  Future<Book> addSampleBook(SampleBook sample) async {
    final existing = bookByTitle(sample.title);
    if (existing != null) return existing;
    return _addParsedBook(
      ParsedBook(
        title: sample.title,
        author: sample.author,
        chapters: sample.chapters,
        format: BookFormat.txt,
      ),
      origin: 'sample',
    );
  }

  Future<Book> _addParsedBook(
    ParsedBook parsed, {
    required String origin,
    bool notify = true,
    String? remotePath,
    int? remoteSize,
    String? remoteEncoding,
  }) async {
    if (parsed.chapters.isEmpty) {
      throw const FormatException('没有解析到可阅读的章节。');
    }
    final id = _newId('book');
    await _storage.saveBookContent(id, parsed.chapters);
    final cover = parsed.cover;
    if (cover != null && cover.isNotEmpty) {
      await _storage.writeCover(id, cover);
      _covers[id] = cover;
    }
    if (parsed.images.isNotEmpty) {
      await _storage.writeImages(id, {
        for (final image in parsed.images) image.id: image.bytes,
      });
    }
    final now = DateTime.now();
    final book = Book(
      id: id,
      title: parsed.title.trim().isEmpty ? '未命名书籍' : parsed.title.trim(),
      author: parsed.author.trim().isEmpty ? '未知作者' : parsed.author.trim(),
      format: parsed.format,
      totalChapters: parsed.chapters.length,
      charCount: parsed.chapters.fold<int>(
        0,
        (sum, chapter) =>
            sum +
            chapter.content
                .replaceAll(BookImportService.imageMarkerPattern, '')
                .length,
      ),
      addedAt: now,
      origin: origin,
      coverSeed: _books.length % 6,
      progressUpdatedAt: now,
      remotePath: remotePath,
      remoteSize: remoteSize,
      remoteEncoding: remoteEncoding,
      hasCover: cover != null && cover.isNotEmpty,
    );
    _books.add(book);
    await _storage.writeBooks(_books);
    if (notify) notifyListeners();
    unawaited(checkAchievements());
    return book;
  }

  Future<void> deleteBook(String bookId) async {
    final index = _books.indexWhere((book) => book.id == bookId);
    if (index < 0) return;
    final book = _books.removeAt(index);
    _remoteBooks.remove(bookId);
    _sourceBookRefs.remove(bookId);
    _covers.remove(bookId);
    _images.removeWhere((key, _) => key.startsWith('$bookId::'));
    _chapterCache.removeWhere((key, _) => key.startsWith('$bookId::'));
    final before = _bookmarks.length;
    _bookmarks.removeWhere((mark) => mark.bookId == bookId);
    _highlights.removeWhere((h) => h.bookId == bookId);
    await _storage.deleteBook(book);
    if (_bookmarks.length != before) {
      await _storage.writeBookmarks(_bookmarks);
    }
    await _storage.writeBooks(_books);
    notifyListeners();
  }

  // ==================== 阅读与进度 ====================

  Future<List<String>> chapterTitles(String bookId) {
    return _storage.readChapterTitles(bookId);
  }

  Future<String> _readChapterCached(String bookId, int index) async {
    final key = '$bookId::$index';
    final cached = _chapterCache[key];
    if (cached != null) return cached;
    final book = bookById(bookId);
    final String content;
    if (book != null && book.isSourceBook) {
      content = await _readSourceChapter(book, index);
    } else if (book != null && book.isCloudTxt) {
      content = await _readCloudChapter(book, index);
    } else {
      content = await _storage.readChapter(bookId, index);
    }
    _chapterCache[key] = content;
    while (_chapterCache.length > 8) {
      _chapterCache.remove(_chapterCache.keys.first);
    }
    return content;
  }

  Future<String> _readCloudChapter(Book book, int index) async {
    final remote = _remoteBooks[book.id] ?? _restoreRemoteBook(book);
    return remote.readChapter(index);
  }

  RemoteTxtBook _restoreRemoteBook(Book book) {
    final rawIndex = _storage.readRemoteIndex(book.id);
    if (rawIndex == null) {
      throw StateError('云端章节索引缺失，请重新从云盘导入本书');
    }
    final decoded = jsonDecode(rawIndex);
    if (decoded is! Map) {
      throw StateError('云端章节索引已损坏，请重新导入本书');
    }
    final index = RemoteTxtIndex.fromJson(
      decoded.map((key, value) => MapEntry(key.toString(), value)),
    );
    final remote = RemoteTxtBook(
      service: _requireWebDavService(),
      path: book.remotePath!,
      index: index,
    );
    _remoteBooks[book.id] = remote;
    return remote;
  }

  /// 网络书源按章懒加载：首次阅读某章时才联网抓取，并落盘缓存。
  Future<String> _readSourceChapter(Book book, int index) async {
    final cached = await _storage.readChapter(book.id, index);
    if (cached.trim().isNotEmpty) return cached;
    final ref = await _sourceRefsFor(book);
    if (index < 0 || index >= ref.chapters.length) return '';
    BookSource? source;
    for (final item in _sources) {
      if (item.id == ref.sourceId) {
        source = item;
        break;
      }
    }
    final ruleSource = source == null ? null : legadoRuleSourceOf(source);
    if (ruleSource == null) {
      throw StateError('该书依赖的书源已被删除，无法加载本章');
    }
    final content = await _legadoEngine.fetchChapter(
      ruleSource,
      ref.chapters[index].url,
    );
    await _storage.writeChapter(book.id, index, content);
    return content;
  }

  Future<_SourceBookRef> _sourceRefsFor(Book book) async {
    final cached = _sourceBookRefs[book.id];
    if (cached != null) return cached;
    final raw = _storage.readSourceToc(book.id);
    if (raw == null) {
      throw StateError('该书的目录缓存缺失，请删除后重新加入书架');
    }
    Map<String, dynamic>? decoded;
    try {
      final value = jsonDecode(raw);
      if (value is Map) {
        decoded = value.map((key, item) => MapEntry(key.toString(), item));
      }
    } catch (_) {
      decoded = null;
    }
    if (decoded == null) {
      throw StateError('该书的目录缓存已损坏，请删除后重新加入书架');
    }
    final chapters = <LegadoChapterRef>[];
    final rawChapters = decoded['chapters'];
    if (rawChapters is List) {
      for (final item in rawChapters) {
        if (item is Map) {
          chapters.add(
            LegadoChapterRef.fromJson(
              item.map((key, value) => MapEntry(key.toString(), value)),
            ),
          );
        }
      }
    }
    final ref = _SourceBookRef(
      sourceId: decoded['sourceId']?.toString() ?? '',
      chapters: chapters,
    );
    _sourceBookRefs[book.id] = ref;
    return ref;
  }

  Future<void> preloadChapter(String bookId, int index) async {
    final book = bookById(bookId);
    if (book == null || index < 0 || index >= book.totalChapters) return;
    await _readChapterCached(bookId, index);
  }

  /// 一次性读取整章（翻页模式需要先拿到全文才能精确分页）。
  Future<String> loadChapterContent(String bookId, int index) {
    return _readChapterCached(bookId, index);
  }

  /// 模拟真正的流式读取：按块从本地章节内容中逐步吐出文本，
  /// 阅读器可以边接收边渲染，而不是等整章读完。
  Stream<String> streamChapter(String bookId, int index) async* {
    final content = await _readChapterCached(bookId, index);
    const chunkSize = 640;
    for (var start = 0; start < content.length; start += chunkSize) {
      await Future<void>.delayed(const Duration(milliseconds: 18));
      final end = math.min(start + chunkSize, content.length);
      yield content.substring(start, end);
    }
  }

  Future<void> markBookOpened(String bookId) async {
    final index = _books.indexWhere((book) => book.id == bookId);
    if (index < 0) return;
    final now = DateTime.now();
    _books[index] = _books[index].copyWith(lastReadAt: now);
    _stats = _stats.markDay(formatDayKey(now));
    await _storage.saveBook(_books[index]);
    await _storage.writeStats(_stats);
    notifyListeners();
  }

  Future<void> saveProgress(
    String bookId,
    int chapterIndex,
    double chapterFraction,
  ) async {
    final index = _books.indexWhere((book) => book.id == bookId);
    if (index < 0) return;
    final book = _books[index];
    final fraction = chapterFraction.clamp(0.0, 1.0).toDouble();
    if (book.chapterIndex == chapterIndex &&
        (book.chapterFraction - fraction).abs() < 0.004) {
      return;
    }
    final now = DateTime.now();
    _books[index] = book.copyWith(
      chapterIndex: chapterIndex,
      chapterFraction: fraction,
      lastReadAt: now,
      progressUpdatedAt: now,
    );
    _stats = _stats.markDay(formatDayKey(now));
    await _storage.saveBook(_books[index]);
    await _storage.writeStats(_stats);
    notifyListeners();
    unawaited(checkAchievements());
  }

  Future<void> addReadingSeconds(int seconds) async {
    if (seconds <= 0) return;
    _stats = _stats.addSeconds(seconds);
    await _storage.writeStats(_stats);
    notifyListeners();
    unawaited(checkAchievements());
  }

  // ==================== 书签 ====================

  Future<bool> toggleBookmark({
    required String bookId,
    required int chapterIndex,
    required String chapterTitle,
    required double fraction,
    required String excerpt,
  }) async {
    final existing = _bookmarks.indexWhere(
      (mark) => mark.bookId == bookId && mark.chapterIndex == chapterIndex,
    );
    if (existing >= 0) {
      _bookmarks.removeAt(existing);
      await _storage.writeBookmarks(_bookmarks);
      notifyListeners();
      return false;
    }
    final now = DateTime.now();
    final trimmed = excerpt.replaceAll(RegExp(r'\s+'), ' ').trim();
    _bookmarks.add(
      Bookmark(
        id: _newId('mark'),
        bookId: bookId,
        chapterIndex: chapterIndex,
        chapterTitle: chapterTitle,
        fraction: fraction.clamp(0.0, 1.0).toDouble(),
        excerpt: trimmed.length > 80 ? '${trimmed.substring(0, 80)}…' : trimmed,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await _storage.writeBookmarks(_bookmarks);
    notifyListeners();
    unawaited(checkAchievements());
    return true;
  }

  Future<void> removeBookmark(String bookmarkId) async {
    _bookmarks.removeWhere((mark) => mark.id == bookmarkId);
    await _storage.writeBookmarks(_bookmarks);
    notifyListeners();
  }

  // ==================== 高亮与笔记 ====================

  List<Highlight> highlightsFor(String bookId) {
    final list = _highlights.where((h) => h.bookId == bookId).toList()
      ..sort((a, b) {
        if (a.chapterIndex != b.chapterIndex) {
          return a.chapterIndex.compareTo(b.chapterIndex);
        }
        return a.start.compareTo(b.start);
      });
    return list;
  }

  Future<Highlight> addHighlight({
    required String bookId,
    required int chapterIndex,
    required int start,
    required int end,
    required String text,
    String color = HighlightColors.yellow,
    String note = '',
  }) async {
    final now = DateTime.now();
    final highlight = Highlight(
      id: _newId('hl'),
      bookId: bookId,
      chapterIndex: chapterIndex,
      start: start,
      end: end,
      text: text,
      note: note,
      color: color,
      createdAt: now,
      updatedAt: now,
    );
    _highlights.add(highlight);
    await _storage.writeHighlights(_highlights);
    notifyListeners();
    unawaited(checkAchievements());
    return highlight;
  }

  Future<void> updateHighlightNote(String highlightId, String note) async {
    final index = _highlights.indexWhere((h) => h.id == highlightId);
    if (index < 0) return;
    _highlights[index] = _highlights[index].copyWith(
      note: note,
      updatedAt: DateTime.now(),
    );
    await _storage.writeHighlights(_highlights);
    notifyListeners();
  }

  Future<void> updateHighlightColor(String highlightId, String color) async {
    final index = _highlights.indexWhere((h) => h.id == highlightId);
    if (index < 0) return;
    _highlights[index] = _highlights[index].copyWith(
      color: color,
      updatedAt: DateTime.now(),
    );
    await _storage.writeHighlights(_highlights);
    notifyListeners();
  }

  Future<void> deleteHighlight(String highlightId) async {
    _highlights.removeWhere((h) => h.id == highlightId);
    await _storage.writeHighlights(_highlights);
    notifyListeners();
  }

  // ==================== 词典 / 翻译 ====================

  /// 本地词典查词（离线必可用）。未收录返回 null。
  String? lookupLocal(String word) => _dictionary.lookup(word);

  /// 在线翻译，失败 / 超时返回 null 以降级。
  Future<String?> translate(String text) => _dictionary.translate(text);

  /// 某词是否已在生词本中（用于「已加入」状态展示）。
  bool isWordInVocab(String word) => _vocab.any((v) => v.word == word.trim());

  // ==================== 生词本 ====================

  Future<VocabEntry> addVocab({
    required String word,
    required String translation,
    String note = '',
    String source = 'dict',
  }) async {
    // 统一按 trim 后的词匹配与存储，与 [isWordInVocab] 一致，避免首尾空格造成重复加入。
    final normalized = word.trim();
    final existing = _vocab.indexWhere((v) => v.word == normalized);
    if (existing >= 0) {
      _vocab[existing] = _vocab[existing].copyWith(
        translation: translation,
        note: note,
      );
      await _storage.writeVocab(_vocab);
      notifyListeners();
      unawaited(checkAchievements());
      return _vocab[existing];
    }
    final entry = VocabEntry(
      id: _newId('vocab'),
      word: normalized,
      translation: translation,
      note: note,
      source: source,
      mastered: false,
      createdAt: DateTime.now(),
    );
    _vocab.add(entry);
    await _storage.writeVocab(_vocab);
    notifyListeners();
    unawaited(checkAchievements());
    return entry;
  }

  Future<void> toggleVocabMastered(String vocabId) async {
    final index = _vocab.indexWhere((v) => v.id == vocabId);
    if (index < 0) return;
    _vocab[index] = _vocab[index].copyWith(mastered: !_vocab[index].mastered);
    await _storage.writeVocab(_vocab);
    notifyListeners();
  }

  Future<void> removeVocab(String vocabId) async {
    _vocab.removeWhere((v) => v.id == vocabId);
    await _storage.writeVocab(_vocab);
    notifyListeners();
  }

  // ==================== 成就 ====================

  /// 评估并解锁新成就，返回本次新解锁的成就定义。幂等，可安全重复调用。
  Future<List<AchievementDef>> checkAchievements() async {
    // 重入守卫：并发触发时跳过，避免冗余评估与重复写盘。
    if (_checkingAchievements) return const <AchievementDef>[];
    _checkingAchievements = true;
    try {
      final newly = evaluateAchievements(
        achievementContext,
        unlockedAchievementIds,
      );
      if (newly.isEmpty) return const <AchievementDef>[];
      final now = DateTime.now();
      for (final def in newly) {
        _unlockedAchievements.add(
          AchievementUnlock(id: def.id, unlockedAt: now),
        );
      }
      await _storage.writeAchievementUnlocks(_unlockedAchievements);
      notifyListeners();
      _enqueueAchievementToasts(newly);
      return newly;
    } finally {
      _checkingAchievements = false;
    }
  }

  void _enqueueAchievementToasts(List<AchievementDef> defs) {
    if (defs.isEmpty) return;
    achievementToasts.value = <AchievementDef>[
      ...achievementToasts.value,
      ...defs,
    ];
  }

  /// 取走并清空待展示的成就解锁提示，供 UI 层消费。
  List<AchievementDef> consumeAchievementToasts() {
    final pending = achievementToasts.value;
    if (pending.isEmpty) return const <AchievementDef>[];
    achievementToasts.value = const <AchievementDef>[];
    return pending;
  }

  // ==================== 阅读设置 / 资料 ====================

  void updateSettings(ReaderSettings next) {
    _settings = next.copyWith(updatedAt: DateTime.now());
    notifyListeners();
    _settingsPersistTimer?.cancel();
    _settingsPersistTimer = Timer(const Duration(milliseconds: 320), () {
      unawaited(_storage.writeSettings(_settings));
    });
  }

  Future<void> updateProfile({required String nickname}) async {
    final trimmed = nickname.trim();
    _profile = _profile.copyWith(
      nickname: trimmed.isEmpty ? '静阁书友' : trimmed,
      updatedAt: DateTime.now(),
    );
    await _storage.writeProfile(_profile);
    notifyListeners();
  }

  // ==================== 书源 ====================

  Future<BookSource> addManualSource({
    required String name,
    required String url,
    required BookSourceType type,
    double rating = 4.0,
  }) async {
    final now = DateTime.now();
    final source = BookSource(
      id: _newId('source'),
      name: name.trim(),
      url: url.trim(),
      type: type,
      enabled: true,
      status: SourceStatus.unverified,
      rating: rating.clamp(0.0, 5.0).toDouble(),
      updatedAt: now,
    );
    _sources.add(source);
    await _storage.writeSources(_sources);
    notifyListeners();
    return source;
  }

  Future<void> toggleSource(String sourceId, bool enabled) async {
    final index = _sources.indexWhere((source) => source.id == sourceId);
    if (index < 0) return;
    _sources[index] = _sources[index].copyWith(
      enabled: enabled,
      updatedAt: DateTime.now(),
    );
    await _storage.writeSources(_sources);
    notifyListeners();
  }

  Future<void> deleteSource(String sourceId) async {
    _sources.removeWhere((source) => source.id == sourceId);
    await _storage.writeSources(_sources);
    notifyListeners();
  }

  /// 批量删除书源，返回实际删除的数量。
  Future<int> deleteSources(Iterable<String> sourceIds) async {
    final ids = sourceIds.toSet();
    if (ids.isEmpty) return 0;
    final before = _sources.length;
    _sources.removeWhere((source) => ids.contains(source.id));
    final removed = before - _sources.length;
    if (removed > 0) {
      await _storage.writeSources(_sources);
      notifyListeners();
    }
    return removed;
  }

  Future<SourceValidationResult> validateSource(String sourceId) async {
    final index = _sources.indexWhere((source) => source.id == sourceId);
    if (index < 0) {
      return const SourceValidationResult(ok: false, message: '书源不存在');
    }
    if (_validatingSources.contains(sourceId)) {
      return const SourceValidationResult(ok: false, message: '正在验证中');
    }
    _validatingSources.add(sourceId);
    notifyListeners();
    try {
      final source = _sources[index];
      final result = await _sourceService.validate(source);
      final now = DateTime.now();
      _sources[index] = BookSource(
        id: source.id,
        name: source.name,
        url: source.url,
        type: source.type,
        enabled: source.enabled,
        status: result.ok ? SourceStatus.available : SourceStatus.failed,
        rating: source.rating,
        latencyMs: result.latencyMs,
        checkedAt: now,
        message: result.message,
        updatedAt: now,
      );
      await _storage.writeSources(_sources);
      return result;
    } finally {
      _validatingSources.remove(sourceId);
      notifyListeners();
    }
  }

  Future<List<SourceValidationResult>> validateAllSources() async {
    final ids = _sources.map((source) => source.id).toList();
    final results = <SourceValidationResult>[];
    for (final id in ids) {
      results.add(await validateSource(id));
    }
    return results;
  }

  Future<SourceImportSummary> importSources(String raw) async {
    var text = raw.trim();
    if (text.startsWith('\uFEFF')) {
      text = text.substring(1);
    }
    if (text.isEmpty) {
      throw const FormatException('请粘贴书源 JSON 内容。');
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } catch (error) {
      throw FormatException('JSON 格式不正确：$error');
    }
    final items = decoded is List ? decoded : [decoded];
    var added = 0;
    var skipped = 0;
    final errors = <String>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item is! Map) {
        errors.add('第 ${i + 1} 项不是有效的书源对象');
        continue;
      }
      final map = item.map((key, value) => MapEntry(key.toString(), value));
      final name = (map['name'] ?? map['bookSourceName'] ?? map['title'] ?? '')
          .toString()
          .trim();
      final baseUrl = (map['bookSourceUrl'] ?? '').toString().trim();
      final searchUrlRaw = (map['searchUrl'] ?? '').toString().trim();
      // Legado 书源：searchUrl 可能带 `,{...}` 请求选项，展示与去重时截断。
      final searchDisplay = searchUrlRaw.contains(',{')
          ? searchUrlRaw.substring(0, searchUrlRaw.indexOf(',{'))
          : searchUrlRaw;
      final urlSource = map['url']?.toString().trim() ?? '';
      final isLegado =
          map['ruleSearch'] is Map ||
          map['ruleToc'] is Map ||
          map['ruleContent'] is Map ||
          (searchUrlRaw.isNotEmpty && !searchUrlRaw.startsWith('http'));
      final rawUrl = urlSource.isNotEmpty
          ? urlSource
          : searchDisplay.isNotEmpty
          ? searchDisplay
          : baseUrl;
      // 规则源的展示地址保留 {{key}} 等模板，避免被 URI 规范化转义。
      final url = isLegado
          ? _legadoDisplayUrl(rawUrl, baseUrl)
          : normalizeSourceUrl(rawUrl, base: baseUrl);
      if (name.isEmpty || url.isEmpty) {
        errors.add('第 ${i + 1} 项缺少 name 或 url');
        continue;
      }
      if (_sources.any((source) => source.name == name && source.url == url)) {
        skipped++;
        continue;
      }
      final typeName = map['type']?.toString();
      final type = isLegado
          ? BookSourceType.legado
          : typeName == 'local' || url.startsWith('local://')
          ? BookSourceType.local
          : BookSourceType.http;
      final ratingValue = map['rating'];
      final rating = ratingValue is num
          ? ratingValue.toDouble().clamp(0.0, 5.0).toDouble()
          : 4.0;
      var enabled = map['enabled'] is bool ? map['enabled'] as bool : true;
      String? rulesJson;
      String? message;
      var status = SourceStatus.unverified;
      if (isLegado) {
        rulesJson = jsonEncode(map);
        final rule = legadoRuleSourceOf(
          BookSource(
            id: 'preview',
            name: name,
            url: url,
            type: BookSourceType.legado,
            enabled: true,
            status: SourceStatus.unverified,
            rating: rating,
            updatedAt: DateTime.now(),
            rulesJson: rulesJson,
          ),
        );
        final reason = rule?.unsupportedReason;
        if (reason != null) {
          // 当前引擎确定无法解析的书源直接停用，避免每次搜索都发起无效请求。
          enabled = false;
          status = SourceStatus.failed;
          message = reason;
        }
      }
      _sources.add(
        BookSource(
          id: _newId('source'),
          name: name,
          url: url,
          type: type,
          enabled: enabled,
          status: status,
          rating: rating,
          updatedAt: DateTime.now(),
          message: message,
          rulesJson: rulesJson,
        ),
      );
      added++;
    }
    if (added > 0) {
      await _storage.writeSources(_sources);
      notifyListeners();
    }
    return SourceImportSummary(added: added, skipped: skipped, errors: errors);
  }

  // ==================== 搜索历史 ====================

  Future<void> addSearchHistory(String keyword) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return;
    _searchHistory.remove(trimmed);
    _searchHistory.insert(0, trimmed);
    if (_searchHistory.length > 10) {
      _searchHistory = _searchHistory.sublist(0, 10);
    }
    await _storage.writeSearchHistory(_searchHistory);
    notifyListeners();
    unawaited(checkAchievements());
  }

  Future<void> clearSearchHistory() async {
    _searchHistory = <String>[];
    await _storage.writeSearchHistory(_searchHistory);
    notifyListeners();
  }

  List<Book> searchBooks(String keyword) {
    final query = keyword.trim().toLowerCase();
    if (query.isEmpty) return const <Book>[];
    return _books
        .where(
          (book) =>
              book.title.toLowerCase().contains(query) ||
              book.author.toLowerCase().contains(query),
        )
        .toList();
  }

  // ==================== 全网聚合搜索 ====================

  /// 并发查询所有已启用书源，按（归一化书名 + 作者）去重合并，返回条目与失败源提示。
  /// 单源失败不会中断其它源，也不会抛未捕获异常。
  Future<AggregatedSearchResult> aggregatedSearch(String keyword) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) {
      return const AggregatedSearchResult(items: [], sourceErrors: []);
    }
    final enabled = _sources.where((source) => source.enabled).toList();
    if (enabled.isEmpty) {
      return const AggregatedSearchResult(items: []);
    }
    final sources = enabled;
    final results = await Future.wait(
      sources.map((source) => _sourceService.search(source, trimmed)),
    );
    final allItems = <SearchResultItem>[];
    final errors = <String>[];
    for (final result in results) {
      if (result.error != null) {
        errors.add('《${result.source.name}》${result.error}');
      } else {
        allItems.addAll(result.items);
      }
    }
    final merged = dedupAndMergeSearchResults(allItems);
    return AggregatedSearchResult(
      items: orderSearchResultsByRelevance(merged, trimmed),
      sourceErrors: errors,
    );
  }

  final Map<String, String> _coverUrlCache = <String, String>{};

  /// 搜索结果封面：书源搜索页通常没有图片，按需从书籍详情页解析一次。
  Future<String?> fetchCoverUrlFor(SearchResultItem item) async {
    final detailUrl = item.detailUrl;
    if (detailUrl == null || detailUrl.isEmpty) return item.coverUrl;
    final cached = _coverUrlCache[detailUrl];
    if (cached != null) return cached;
    for (final sourceId in item.sourceIds) {
      BookSource? matched;
      for (final source in _sources) {
        if (source.id == sourceId) {
          matched = source;
          break;
        }
      }
      if (matched == null || !matched.isLegado) continue;
      final url = await _sourceService.fetchCoverUrl(matched, detailUrl);
      if (url != null && url.isNotEmpty) {
        _coverUrlCache[detailUrl] = url;
        return url;
      }
    }
    return item.coverUrl;
  }

  /// 把聚合搜索结果加入书架：内置示例源直接取回样章，
  /// 规则书源则实时抓取详情、目录与正文；仅元数据时返回 null。
  Future<Book?> addSearchResultToShelf(SearchResultItem item) async {
    final existing = bookByTitle(item.title);
    if (existing != null) return existing;
    if (!item.hasContent) {
      return _importFromRuleSource(item);
    }
    SampleBook? sample;
    if (item.sampleKey != null) {
      for (final book in sampleBooks) {
        if (book.key == item.sampleKey) {
          sample = book;
          break;
        }
      }
    }
    sample ??= sampleByTitle(item.title);
    if (sample == null) return null;
    return addSampleBook(sample);
  }

  Future<Book?> _importFromRuleSource(SearchResultItem item) async {
    final detailUrl = item.detailUrl;
    if (detailUrl == null || detailUrl.isEmpty) return null;
    BookSource? matched;
    for (final source in _sources) {
      if (source.isLegado && item.sourceIds.contains(source.id)) {
        matched = source;
        break;
      }
    }
    if (matched == null) return null;
    final ruleSource = legadoRuleSourceOf(matched);
    if (ruleSource == null) return null;
    // 只取详情与目录，正文按章懒加载，避免上千章的书入架时长时间等待。
    final outline = await _legadoEngine.fetchOutline(
      ruleSource,
      detailUrl,
      fallbackTitle: item.title,
    );
    final id = _newId('book');
    await _storage.saveToc(
      id,
      outline.chapters.map((chapter) => chapter.title).toList(),
    );
    await _storage.writeSourceToc(
      id,
      jsonEncode({
        'sourceId': matched.id,
        'chapters': outline.chapters.map((c) => c.toJson()).toList(),
      }),
    );
    final now = DateTime.now();
    final coverUrl =
        item.coverUrl ?? await _sourceService.fetchCoverUrl(matched, detailUrl);
    Uint8List? coverBytes;
    if (coverUrl != null && coverUrl.isNotEmpty) {
      coverBytes = await _sourceService.downloadCover(
        coverUrl,
        referer: matched.url,
      );
    }
    final book = Book(
      id: id,
      title: outline.title.trim().isEmpty
          ? (item.title.trim().isEmpty ? '未命名书籍' : item.title.trim())
          : outline.title.trim(),
      author: outline.author.trim().isEmpty ? '未知作者' : outline.author.trim(),
      format: BookFormat.txt,
      totalChapters: outline.chapters.length,
      charCount: outline.chapters.length * 2500,
      addedAt: now,
      origin: 'source',
      coverSeed: _books.length % 6,
      progressUpdatedAt: now,
    );
    _books.add(book);
    await _storage.writeBooks(_books);
    if (coverBytes != null) {
      await _storage.writeCover(id, coverBytes);
      _covers[id] = coverBytes;
    }
    notifyListeners();
    unawaited(checkAchievements());
    return book;
  }

  // ==================== 云盘书库（WebDAV） ====================

  WebDavAccount get webDavAccount => _webDav;

  bool get hasWebDavAccount => _webDav.configured;

  Future<void> saveWebDavAccount(WebDavAccount account) async {
    _webDav = account;
    _webDavService?.close();
    _webDavService = null;
    _remoteBooks.clear();
    _chapterCache.clear();
    await _storage.writeWebDavAccount(account);
    notifyListeners();
  }

  WebDavService _requireWebDavService() {
    if (!_webDav.configured) {
      throw const WebDavException('尚未配置云盘账号，请先在「云盘书库」中填写');
    }
    final existing = _webDavService;
    if (existing != null) return existing;
    final service = WebDavService(account: _webDav);
    _webDavService = service;
    return service;
  }

  /// 用候选配置测试连接（不落盘），供配置页在保存前验证。
  Future<WebDavProbeResult> probeWebDav(WebDavAccount account) async {
    final service = WebDavService(account: account);
    try {
      return await service.probe();
    } finally {
      service.close();
    }
  }

  Future<List<WebDavEntry>> listCloudDirectory(String path) {
    return _requireWebDavService().list(path);
  }

  /// 从云盘导入书籍。TXT 仅建立字节级章节目录，正文按章 Range 拉取；
  /// EPUB 需完整下载后在本地解析分章。
  Future<Book> importCloudBook({
    required String path,
    required String name,
    required int size,
    void Function(double progress)? onProgress,
  }) async {
    final service = _requireWebDavService();
    for (final book in _books) {
      if (book.remotePath == path) return book;
    }
    var effectiveSize = size;
    if (effectiveSize <= 0) {
      final stat = await service.stat(path);
      effectiveSize = stat?.size ?? 0;
    }
    final title = _baseName(name);
    final dot = name.lastIndexOf('.');
    final extension = dot >= 0 ? name.substring(dot + 1).toLowerCase() : '';

    if (extension == 'epub') {
      onProgress?.call(0.02);
      final bytes = await service.getBytes(path);
      onProgress?.call(0.4);
      final parsed = BookImportService.parseEpub(bytes, fallbackTitle: title);
      onProgress?.call(0.85);
      final book = await _addParsedBook(
        parsed,
        origin: 'cloud',
        remotePath: path,
        remoteSize: effectiveSize,
      );
      onProgress?.call(1);
      return book;
    }
    if (extension != 'txt') {
      throw const FormatException('云盘书库目前仅支持 TXT / EPUB 文件。');
    }
    if (effectiveSize <= 0) {
      throw const FormatException('无法读取云端文件大小，请刷新后重试。');
    }

    final index = await RemoteTxtIndexer.build(
      service,
      path,
      effectiveSize,
      onProgress: (progress) => onProgress?.call(progress * 0.95),
    );
    final now = DateTime.now();
    final book = Book(
      id: _newId('book'),
      title: title,
      author: '云盘导入',
      format: BookFormat.txt,
      totalChapters: index.chapters.length,
      charCount: index.charCount,
      addedAt: now,
      origin: 'cloud',
      coverSeed: _books.length % 6,
      progressUpdatedAt: now,
      remotePath: path,
      remoteSize: effectiveSize,
      remoteEncoding: index.encoding,
    );
    await _storage.saveRemoteToc(
      book.id,
      index.chapters.map((chapter) => chapter.title).toList(),
      jsonEncode(index.toJson()),
    );
    _books.add(book);
    await _storage.writeBooks(_books);
    onProgress?.call(1);
    notifyListeners();
    unawaited(checkAchievements());
    return book;
  }

  String _baseName(String fileName) {
    final dot = fileName.lastIndexOf('.');
    final base = dot > 0 ? fileName.substring(0, dot) : fileName;
    return base.trim().isEmpty ? '未命名书籍' : base.trim();
  }

  /// 规则书源的展示地址：保留 `{{key}}` 模板，只补全缺失的域名。
  String _legadoDisplayUrl(String raw, String base) {
    final value = raw.trim();
    if (value.isEmpty) return '';
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return value;
    }
    if (value.startsWith('//')) return 'https:$value';
    final baseUri = Uri.tryParse(base);
    if (baseUri == null || baseUri.host.isEmpty) return value;
    final port = baseUri.hasPort ? ':${baseUri.port}' : '';
    final origin = '${baseUri.scheme}://${baseUri.host}$port';
    if (value.startsWith('/')) return '$origin$value';
    final path = baseUri.path;
    final dir = path.endsWith('/')
        ? path
        : path.contains('/')
        ? path.substring(0, path.lastIndexOf('/') + 1)
        : '/';
    return '$origin$dir$value';
  }

  // ==================== 云端同步（本地模拟） ====================

  Future<CloudSyncResult> syncNow() async {
    if (_syncing) {
      throw StateError('正在同步，请稍候。');
    }
    _syncing = true;
    notifyListeners();
    try {
      final result = await _cloudService.sync(
        books: _books,
        bookmarks: _bookmarks,
        sources: _sources,
        settings: _settings,
        profile: _profile,
      );
      await _applyCloudResult(result);
      _lastSyncedAt = result.syncedAt;
      await _storage.writeLastSyncedAt(result.syncedAt);
      notifyListeners();
      return result;
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  Future<CloudSyncResult> restoreFromCloud() async {
    if (_syncing) {
      throw StateError('正在同步，请稍候。');
    }
    _syncing = true;
    notifyListeners();
    try {
      final result = await _cloudService.restoreFromCloud();
      await _applyCloudResult(result, force: true);
      _lastSyncedAt = result.syncedAt;
      await _storage.writeLastSyncedAt(result.syncedAt);
      notifyListeners();
      return result;
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  Future<void> _applyCloudResult(
    CloudSyncResult result, {
    bool force = false,
  }) async {
    var booksChanged = false;
    for (var i = 0; i < _books.length; i++) {
      final progress = result.books[_books[i].id];
      if (progress == null) continue;
      if (force || progress.updatedAt.isAfter(_books[i].progressUpdatedAt)) {
        _books[i] = _books[i].copyWith(
          chapterIndex: progress.chapterIndex,
          chapterFraction: progress.chapterFraction,
          lastReadAt: progress.lastReadAt,
          progressUpdatedAt: progress.updatedAt,
        );
        booksChanged = true;
      }
    }
    _settings = result.settings;
    _profile = result.profile;
    _sources = List<BookSource>.from(result.sources);
    _bookmarks = List<Bookmark>.from(result.bookmarks);
    if (booksChanged) {
      await _storage.writeBooks(_books);
    }
    await _storage.writeSettings(_settings);
    await _storage.writeProfile(_profile);
    await _storage.writeSources(_sources);
    await _storage.writeBookmarks(_bookmarks);
  }

  // ==================== 工具 ====================

  String _newId(String prefix) {
    final stamp = DateTime.now().microsecondsSinceEpoch;
    return '$prefix-$stamp-${_random.nextInt(9999)}';
  }

  @override
  void dispose() {
    _settingsPersistTimer?.cancel();
    _webDavService?.close();
    achievementToasts.dispose();
    _dictionary.dispose();
    super.dispose();
  }
}

/// 网络书源书籍的目录：每章只保存标题与正文地址，正文按需拉取。
class _SourceBookRef {
  const _SourceBookRef({required this.sourceId, required this.chapters});

  final String sourceId;
  final List<LegadoChapterRef> chapters;
}
