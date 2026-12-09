enum BookFormat {
  txt,
  epub;

  String get label => this == BookFormat.txt ? 'TXT' : 'EPUB';

  static BookFormat fromName(String? name) {
    return BookFormat.values.firstWhere(
      (value) => value.name == name,
      orElse: () => BookFormat.txt,
    );
  }
}

class Book {
  const Book({
    required this.id,
    required this.title,
    required this.author,
    required this.format,
    required this.totalChapters,
    required this.charCount,
    required this.addedAt,
    required this.origin,
    required this.coverSeed,
    this.chapterIndex = 0,
    this.chapterFraction = 0,
    this.lastReadAt,
    required this.progressUpdatedAt,
    this.remotePath,
    this.remoteSize,
    this.remoteEncoding,
    this.hasCover = false,
  });

  final String id;
  final String title;
  final String author;
  final BookFormat format;
  final int totalChapters;
  final int charCount;
  final DateTime addedAt;
  final String origin; // local / sample / cloud / source
  final int coverSeed;
  final int chapterIndex;
  final double chapterFraction;
  final DateTime? lastReadAt;
  final DateTime progressUpdatedAt;

  /// 是否存有真实封面图片（EPUB 内嵌封面）。
  final bool hasCover;

  /// 云盘书籍的 WebDAV 绝对路径；本地/样章为 null。
  final String? remotePath;

  /// 云盘文件字节数（用于 Range 分块读取）。
  final int? remoteSize;

  /// 云盘 TXT 的文本编码（utf8 / gbk）。
  final String? remoteEncoding;

  double get progress {
    if (totalChapters <= 0) return 0;
    final value = (chapterIndex + chapterFraction) / totalChapters;
    return value.clamp(0.0, 1.0).toDouble();
  }

  bool get finished => progress >= 0.999;

  int get readPercent => (progress * 100).round();

  bool get isSample => origin == 'sample';

  /// 来自网络书源的书籍：正文按章懒加载，不入库整本内容。
  bool get isSourceBook => origin == 'source';

  bool get isCloud => origin == 'cloud';

  /// 云盘 TXT：正文不落本地，按章 Range 拉取。
  bool get isCloudTxt =>
      isCloud && remotePath != null && format == BookFormat.txt;

  /// 网络书源导入：正文已抓取到本地。
  bool get isFromSource => origin == 'source';

  String get originLabel {
    switch (origin) {
      case 'sample':
        return '内置示例';
      case 'cloud':
        return '云盘导入';
      case 'source':
        return '网络书源';
      default:
        return '本地导入';
    }
  }

  Book copyWith({
    String? title,
    String? author,
    int? chapterIndex,
    double? chapterFraction,
    DateTime? lastReadAt,
    DateTime? progressUpdatedAt,
    String? remotePath,
    int? remoteSize,
    String? remoteEncoding,
  }) {
    return Book(
      id: id,
      title: title ?? this.title,
      author: author ?? this.author,
      format: format,
      totalChapters: totalChapters,
      charCount: charCount,
      addedAt: addedAt,
      origin: origin,
      coverSeed: coverSeed,
      chapterIndex: chapterIndex ?? this.chapterIndex,
      chapterFraction: chapterFraction ?? this.chapterFraction,
      lastReadAt: lastReadAt ?? this.lastReadAt,
      progressUpdatedAt: progressUpdatedAt ?? this.progressUpdatedAt,
      remotePath: remotePath ?? this.remotePath,
      remoteSize: remoteSize ?? this.remoteSize,
      remoteEncoding: remoteEncoding ?? this.remoteEncoding,
      hasCover: hasCover,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'author': author,
      'format': format.name,
      'totalChapters': totalChapters,
      'charCount': charCount,
      'addedAt': addedAt.toIso8601String(),
      'origin': origin,
      'coverSeed': coverSeed,
      'chapterIndex': chapterIndex,
      'chapterFraction': chapterFraction,
      'lastReadAt': lastReadAt?.toIso8601String(),
      'progressUpdatedAt': progressUpdatedAt.toIso8601String(),
      'remotePath': remotePath,
      'remoteSize': remoteSize,
      'remoteEncoding': remoteEncoding,
      'hasCover': hasCover,
    };
  }

  Map<String, dynamic> progressToJson() {
    return {
      'id': id,
      'chapterIndex': chapterIndex,
      'chapterFraction': chapterFraction,
      'lastReadAt': lastReadAt?.toIso8601String(),
      'updatedAt': progressUpdatedAt.toIso8601String(),
    };
  }

  factory Book.fromJson(Map<String, dynamic> json) {
    return Book(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '未命名书籍',
      author: json['author'] as String? ?? '未知作者',
      format: BookFormat.fromName(json['format'] as String?),
      totalChapters: (json['totalChapters'] as num?)?.toInt() ?? 1,
      charCount: (json['charCount'] as num?)?.toInt() ?? 0,
      addedAt: _parseDate(json['addedAt']) ?? DateTime.now(),
      origin: json['origin'] as String? ?? 'local',
      coverSeed: (json['coverSeed'] as num?)?.toInt() ?? 0,
      chapterIndex: (json['chapterIndex'] as num?)?.toInt() ?? 0,
      chapterFraction: (json['chapterFraction'] as num?)?.toDouble() ?? 0,
      lastReadAt: _parseDate(json['lastReadAt']),
      progressUpdatedAt: _parseDate(json['progressUpdatedAt']) ??
          _parseDate(json['addedAt']) ??
          DateTime.now(),
      remotePath: json['remotePath'] as String?,
      remoteSize: (json['remoteSize'] as num?)?.toInt(),
      remoteEncoding: json['remoteEncoding'] as String?,
      hasCover: json['hasCover'] as bool? ?? false,
    );
  }

  static DateTime? _parseDate(dynamic value) {
    if (value is String && value.isNotEmpty) {
      return DateTime.tryParse(value);
    }
    return null;
  }
}
