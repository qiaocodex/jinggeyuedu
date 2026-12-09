import 'dart:convert';

import '../models/book.dart';
import '../models/book_source.dart';
import '../models/bookmark.dart';
import '../models/reader_settings.dart';
import '../models/user_profile.dart';
import 'app_storage.dart';

class CloudBookProgress {
  const CloudBookProgress({
    required this.id,
    required this.chapterIndex,
    required this.chapterFraction,
    required this.updatedAt,
    this.lastReadAt,
  });

  final String id;
  final int chapterIndex;
  final double chapterFraction;
  final DateTime? lastReadAt;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'chapterIndex': chapterIndex,
      'chapterFraction': chapterFraction,
      'lastReadAt': lastReadAt?.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  factory CloudBookProgress.fromJson(Map<String, dynamic> json) {
    return CloudBookProgress(
      id: json['id'] as String? ?? '',
      chapterIndex: (json['chapterIndex'] as num?)?.toInt() ?? 0,
      chapterFraction: (json['chapterFraction'] as num?)?.toDouble() ?? 0,
      lastReadAt: _date(json['lastReadAt']),
      updatedAt: _date(json['updatedAt']) ?? DateTime.now(),
    );
  }

  static DateTime? _date(dynamic value) {
    if (value is String && value.isNotEmpty) return DateTime.tryParse(value);
    return null;
  }
}

class CloudSyncResult {
  const CloudSyncResult({
    required this.syncedAt,
    required this.cloudHadData,
    required this.restoredAll,
    required this.uploadedCount,
    required this.downloadedCount,
    required this.settings,
    required this.profile,
    required this.sources,
    required this.bookmarks,
    required this.books,
  });

  final DateTime syncedAt;
  final bool cloudHadData;
  final bool restoredAll;
  final int uploadedCount;
  final int downloadedCount;
  final ReaderSettings settings;
  final UserProfile profile;
  final List<BookSource> sources;
  final List<Bookmark> bookmarks;
  final Map<String, CloudBookProgress> books;
}

/// 初版云端同步的本地模拟实现：用一个独立的 Hive 快照扮演云端，
/// 根据 updatedAt 做「最后写入优先」的合并，从而演示跨设备同步逻辑。
class CloudSyncService {
  CloudSyncService(this._storage);

  final AppStorage _storage;

  Future<CloudSyncResult> sync({
    required List<Book> books,
    required List<Bookmark> bookmarks,
    required List<BookSource> sources,
    required ReaderSettings settings,
    required UserProfile profile,
  }) async {
    final previous = _readSnapshot();
    await Future<void>.delayed(const Duration(milliseconds: 560));
    final now = DateTime.now();
    var uploaded = 0;
    var downloaded = 0;

    // 阅读进度
    final mergedBooks = <String, CloudBookProgress>{};
    final cloudBooks = _readBookProgress(previous);
    mergedBooks.addAll(cloudBooks);
    for (final book in books) {
      final local = CloudBookProgress(
        id: book.id,
        chapterIndex: book.chapterIndex,
        chapterFraction: book.chapterFraction,
        lastReadAt: book.lastReadAt,
        updatedAt: book.progressUpdatedAt,
      );
      final cloud = mergedBooks[book.id];
      if (cloud != null && cloud.updatedAt.isAfter(local.updatedAt)) {
        downloaded++;
      } else {
        uploaded++;
        mergedBooks[book.id] = local;
      }
    }

    // 书签
    final mergedBookmarks = <String, Bookmark>{};
    for (final bookmark in _readBookmarks(previous)) {
      mergedBookmarks[bookmark.id] = bookmark;
    }
    for (final bookmark in bookmarks) {
      final cloud = mergedBookmarks[bookmark.id];
      if (cloud != null && cloud.updatedAt.isAfter(bookmark.updatedAt)) {
        downloaded++;
      } else {
        uploaded++;
        mergedBookmarks[bookmark.id] = bookmark;
      }
    }

    // 书源
    final mergedSources = <String, BookSource>{};
    for (final source in _readSources(previous)) {
      mergedSources[source.id] = source;
    }
    for (final source in sources) {
      final cloud = mergedSources[source.id];
      if (cloud != null && cloud.updatedAt.isAfter(source.updatedAt)) {
        downloaded++;
      } else {
        uploaded++;
        mergedSources[source.id] = source;
      }
    }

    // 阅读设置
    var mergedSettings = settings;
    final cloudSettings = _readSettings(previous);
    if (cloudSettings != null &&
        cloudSettings.updatedAt.isAfter(settings.updatedAt)) {
      mergedSettings = cloudSettings;
      downloaded++;
    } else {
      uploaded++;
    }

    // 用户资料
    var mergedProfile = profile;
    final cloudProfile = _readProfile(previous);
    if (cloudProfile != null &&
        cloudProfile.updatedAt.isAfter(profile.updatedAt)) {
      mergedProfile = cloudProfile;
      downloaded++;
    } else {
      uploaded++;
    }

    final snapshot = {
      'syncedAt': now.toIso8601String(),
      'books': mergedBooks.values.map((entry) => entry.toJson()).toList(),
      'bookmarks':
          mergedBookmarks.values.map((entry) => entry.toJson()).toList(),
      'sources': mergedSources.values.map((entry) => entry.toJson()).toList(),
      'settings': mergedSettings.toJson(),
      'profile': mergedProfile.toJson(),
    };
    await _storage.writeCloudSnapshot(jsonEncode(snapshot));

    return CloudSyncResult(
      syncedAt: now,
      cloudHadData: previous != null,
      restoredAll: false,
      uploadedCount: uploaded,
      downloadedCount: downloaded,
      settings: mergedSettings,
      profile: mergedProfile,
      sources: mergedSources.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)),
      bookmarks: mergedBookmarks.values.toList(),
      books: mergedBooks,
    );
  }

  /// 模拟「换设备从云端恢复」：忽略本地时间戳，直接用云端快照覆盖。
  Future<CloudSyncResult> restoreFromCloud() async {
    final previous = _readSnapshot();
    if (previous == null) {
      throw StateError('云端还没有备份，请先执行一次「立即同步」。');
    }
    await Future<void>.delayed(const Duration(milliseconds: 420));
    final syncedAt =
        CloudBookProgress._date(previous['syncedAt']) ?? DateTime.now();
    final books = _readBookProgress(previous);
    final bookmarks = _readBookmarks(previous);
    final sources = _readSources(previous);
    final settings = _readSettings(previous) ?? ReaderSettings.defaults();
    final profile = _readProfile(previous) ?? UserProfile.defaults();
    final total =
        books.length + bookmarks.length + sources.length + 2;
    return CloudSyncResult(
      syncedAt: syncedAt,
      cloudHadData: true,
      restoredAll: true,
      uploadedCount: 0,
      downloadedCount: total,
      settings: settings,
      profile: profile,
      sources: sources,
      bookmarks: bookmarks,
      books: books,
    );
  }

  Map<String, dynamic>? _readSnapshot() {
    final raw = _storage.readCloudSnapshot();
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // 快照损坏时视为空云端。
    }
    return null;
  }

  Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((key, item) => MapEntry(key.toString(), item));
    }
    return null;
  }

  Map<String, CloudBookProgress> _readBookProgress(
    Map<String, dynamic>? snapshot,
  ) {
    final result = <String, CloudBookProgress>{};
    final raw = snapshot?['books'];
    if (raw is List) {
      for (final item in raw) {
        final map = _asMap(item);
        if (map == null) continue;
        final progress = CloudBookProgress.fromJson(map);
        if (progress.id.isNotEmpty) result[progress.id] = progress;
      }
    }
    return result;
  }

  List<Bookmark> _readBookmarks(Map<String, dynamic>? snapshot) {
    final result = <Bookmark>[];
    final raw = snapshot?['bookmarks'];
    if (raw is List) {
      for (final item in raw) {
        final map = _asMap(item);
        if (map == null) continue;
        final bookmark = Bookmark.fromJson(map);
        if (bookmark.id.isNotEmpty) result.add(bookmark);
      }
    }
    return result;
  }

  List<BookSource> _readSources(Map<String, dynamic>? snapshot) {
    final result = <BookSource>[];
    final raw = snapshot?['sources'];
    if (raw is List) {
      for (final item in raw) {
        final map = _asMap(item);
        if (map == null) continue;
        final source = BookSource.fromJson(map);
        if (source.id.isNotEmpty) result.add(source);
      }
    }
    return result;
  }

  ReaderSettings? _readSettings(Map<String, dynamic>? snapshot) {
    final map = _asMap(snapshot?['settings']);
    return map == null ? null : ReaderSettings.fromJson(map);
  }

  UserProfile? _readProfile(Map<String, dynamic>? snapshot) {
    final map = _asMap(snapshot?['profile']);
    return map == null ? null : UserProfile.fromJson(map);
  }
}
