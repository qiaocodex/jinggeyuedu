import 'dart:convert';

/// 内置可读规则书源的固定 id：批量删除网络书源时保留，避免误删后无法恢复。
const String builtinCuratedSourceId = 'source-builtin-biquge365';

enum BookSourceType {
  local,
  http,
  legado;

  String get label {
    switch (this) {
      case BookSourceType.local:
        return '内置';
      case BookSourceType.http:
        return '网络';
      case BookSourceType.legado:
        return '规则';
    }
  }

  static BookSourceType fromName(String? name) {
    return BookSourceType.values.firstWhere(
      (value) => value.name == name,
      orElse: () => BookSourceType.http,
    );
  }
}

enum SourceStatus {
  unverified,
  available,
  failed;

  String get label {
    switch (this) {
      case SourceStatus.unverified:
        return '未验证';
      case SourceStatus.available:
        return '可用';
      case SourceStatus.failed:
        return '不可用';
    }
  }

  static SourceStatus fromName(String? name) {
    return SourceStatus.values.firstWhere(
      (value) => value.name == name,
      orElse: () => SourceStatus.unverified,
    );
  }
}

class BookSource {
  const BookSource({
    required this.id,
    required this.name,
    required this.url,
    required this.type,
    required this.enabled,
    required this.status,
    required this.rating,
    required this.updatedAt,
    this.latencyMs,
    this.checkedAt,
    this.message,
    this.rulesJson,
  });

  final String id;
  final String name;
  final String url;
  final BookSourceType type;
  final bool enabled;
  final SourceStatus status;
  final double rating;
  final DateTime updatedAt;
  final int? latencyMs;
  final DateTime? checkedAt;
  final String? message;

  /// 阅读（Legado）规则书源的原始 JSON，原样保存以便解析搜索/目录/正文规则。
  final String? rulesJson;

  bool get isLegado => type == BookSourceType.legado && rulesJson != null;

  BookSource copyWith({
    String? name,
    String? url,
    BookSourceType? type,
    bool? enabled,
    SourceStatus? status,
    double? rating,
    int? latencyMs,
    DateTime? checkedAt,
    String? message,
    DateTime? updatedAt,
  }) {
    return BookSource(
      id: id,
      name: name ?? this.name,
      url: url ?? this.url,
      type: type ?? this.type,
      enabled: enabled ?? this.enabled,
      status: status ?? this.status,
      rating: rating ?? this.rating,
      latencyMs: latencyMs ?? this.latencyMs,
      checkedAt: checkedAt ?? this.checkedAt,
      message: message ?? this.message,
      updatedAt: updatedAt ?? this.updatedAt,
      rulesJson: rulesJson,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'url': url,
      'type': type.name,
      'enabled': enabled,
      'status': status.name,
      'rating': rating,
      'latencyMs': latencyMs,
      'checkedAt': checkedAt?.toIso8601String(),
      'message': message,
      'updatedAt': updatedAt.toIso8601String(),
      'rulesJson': rulesJson,
    };
  }

  Map<String, dynamic> toShareJson() {
    final raw = rulesJson;
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {
        // 回落到简化格式。
      }
    }
    return {
      'name': name,
      'url': url,
      'type': type.name,
      'rating': rating,
    };
  }

  factory BookSource.fromJson(Map<String, dynamic> json) {
    return BookSource(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '未命名书源',
      url: json['url'] as String? ?? '',
      type: BookSourceType.fromName(json['type'] as String?),
      enabled: json['enabled'] as bool? ?? true,
      status: SourceStatus.fromName(json['status'] as String?),
      rating: (json['rating'] as num?)?.toDouble() ?? 4.0,
      latencyMs: (json['latencyMs'] as num?)?.toInt(),
      checkedAt: _date(json['checkedAt']),
      message: json['message'] as String?,
      updatedAt: _date(json['updatedAt']) ?? DateTime.now(),
      rulesJson: json['rulesJson'] as String?,
    );
  }

  static DateTime? _date(dynamic value) {
    if (value is String && value.isNotEmpty) {
      return DateTime.tryParse(value);
    }
    return null;
  }
}

/// 规范化导入书源地址：补全协议、按 base 解析相对路径。
/// 用于兼容 `www.example.com`、`//example.com`、`/search?q=` 这类常见写法。
String normalizeSourceUrl(String raw, {String base = ''}) {
  final url = raw.trim();
  if (url.isEmpty || url.startsWith('local://')) return url;
  if (url.startsWith('//')) return 'https:$url';
  final parsed = Uri.tryParse(url);
  if (parsed != null && (parsed.scheme == 'http' || parsed.scheme == 'https')) {
    return url;
  }
  final baseUri = Uri.tryParse(normalizeSourceUrl(base));
  if (baseUri != null && baseUri.hasScheme && baseUri.host.isNotEmpty) {
    if (url.startsWith('/')) {
      return '${baseUri.scheme}://${baseUri.host}$url';
    }
    if (!url.startsWith('{{') &&
        !url.startsWith('@js:') &&
        !url.startsWith(',')) {
      return baseUri.resolve(url).toString();
    }
    return url;
  }
  if (RegExp(r'^[A-Za-z0-9.-]+\.[A-Za-z]{2,}(/|$)').hasMatch(url)) {
    return 'https://$url';
  }
  return url;
}
