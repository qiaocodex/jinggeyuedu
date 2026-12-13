import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/utils/net_error.dart';
import '../models/book_source.dart';
import '../models/search_result.dart';
import 'legado_engine.dart';
import 'sample_library.dart';

class SourceValidationResult {
  const SourceValidationResult({
    required this.ok,
    required this.message,
    this.latencyMs,
  });

  final bool ok;
  final String message;
  final int? latencyMs;
}

/// 单源搜索结果：成功时带 items，失败时带 error。永不抛异常给调用方。
class SourceSearchResult {
  const SourceSearchResult({
    required this.source,
    this.items = const <SearchResultItem>[],
    this.error,
  });

  final BookSource source;
  final List<SearchResultItem> items;
  final String? error;

  bool get ok => error == null;
}

/// 书源服务：连通性验证 + 全网聚合搜索（内置示例源 / Open Library / 通用 JSON / Legado 规则源）。
class BookSourceService {
  final LegadoEngine _legadoEngine = LegadoEngine();

  /// 从书籍详情页解析封面地址（仅规则书源支持）。
  Future<String?> fetchCoverUrl(BookSource source, String detailUrl) async {
    if (!source.isLegado) return null;
    final rule = legadoRuleSourceOf(source);
    if (rule == null) return null;
    return _legadoEngine.fetchCoverUrl(rule, detailUrl);
  }

  /// 下载封面图片（部分站点校验 Referer）。
  Future<Uint8List?> downloadCover(String url, {String? referer}) async {
    try {
      final headers = <String, String>{
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/124.0 Safari/537.36',
        if (referer != null && referer.isNotEmpty) 'Referer': referer,
      };
      final response = await http
          .get(Uri.parse(url), headers: headers)
          .timeout(const Duration(seconds: 25));
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        return null;
      }
      return response.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  Future<SourceValidationResult> validate(BookSource source) async {
    final stopwatch = Stopwatch()..start();

    if (source.type == BookSourceType.local) {
      await Future<void>.delayed(const Duration(milliseconds: 420));
      stopwatch.stop();
      final latency = 18 + source.url.length % 42;
      return SourceValidationResult(
        ok: true,
        latencyMs: latency,
        message: '内置示例书源可用（无需网络）',
      );
    }

    if (source.isLegado) {
      final ruleSource = legadoRuleSourceOf(source);
      if (ruleSource == null) {
        return const SourceValidationResult(
          ok: false,
          message: '书源规则解析失败，请重新导入',
        );
      }
      final outcome = await _legadoEngine.search(ruleSource, '三体');
      stopwatch.stop();
      if (outcome.error != null) {
        return SourceValidationResult(
          ok: false,
          latencyMs: stopwatch.elapsedMilliseconds,
          message: outcome.error!,
        );
      }
      return SourceValidationResult(
        ok: true,
        latencyMs: stopwatch.elapsedMilliseconds,
        message: '规则书源可用，搜索返回 ${outcome.items.length} 条结果',
      );
    }

    final rawUrl = _applyKeyword(source.url, Uri.encodeComponent('三体'));
    final unsupported = _unsupportedReason(rawUrl);
    if (unsupported != null) {
      return SourceValidationResult(ok: false, message: unsupported);
    }
    if (!_hasKeywordPlaceholder(source.url)) {
      return const SourceValidationResult(
        ok: false,
        message: '书源地址缺少 {keyword} 占位符，无法按关键词搜索',
      );
    }
    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return const SourceValidationResult(
        ok: false,
        message: '书源地址格式不正确，需要以 http(s):// 开头',
      );
    }

    try {
      final response = await http
          .get(
            uri,
            headers: const {
              'User-Agent': 'Mozilla/5.0 (compatible; JinggeReader/1.0)',
              'Accept': 'text/html,application/json;q=0.9,*/*;q=0.8',
            },
          )
          .timeout(const Duration(seconds: 8));
      stopwatch.stop();
      if (response.statusCode >= 200 && response.statusCode < 400) {
        return SourceValidationResult(
          ok: true,
          latencyMs: stopwatch.elapsedMilliseconds,
          message: '连接成功（HTTP ${response.statusCode}）',
        );
      }
      return SourceValidationResult(
        ok: false,
        latencyMs: stopwatch.elapsedMilliseconds,
        message: '服务器返回 HTTP ${response.statusCode}',
      );
    } on TimeoutException {
      stopwatch.stop();
      return const SourceValidationResult(
        ok: false,
        message: '请求超时，请检查网络或更换书源地址',
      );
    } catch (error) {
      stopwatch.stop();
      var message = error.toString();
      if (message.length > 110) {
        message = '${message.substring(0, 110)}…';
      }
      if (kIsWeb) {
        message = '$message（Web 端可能受浏览器跨域限制）';
      }
      return SourceValidationResult(
        ok: false,
        latencyMs: stopwatch.elapsedMilliseconds,
        message: message,
      );
    }
  }

  /// 搜索单源。内置源走本地匹配，网络源走 HTTP 解析；任何异常都转为 error。
  Future<SourceSearchResult> search(BookSource source, String keyword) async {
    final trimmed = keyword.trim();
    try {
      if (source.type == BookSourceType.local) {
        return SourceSearchResult(
          source: source,
          items: _searchLocal(trimmed, source),
        );
      }
      if (source.isLegado) {
        final ruleSource = legadoRuleSourceOf(source);
        if (ruleSource == null) {
          return SourceSearchResult(source: source, error: '书源规则解析失败，请重新导入');
        }
        final outcome = await _legadoEngine.search(ruleSource, trimmed);
        return SourceSearchResult(
          source: source,
          items: outcome.items,
          error: outcome.error,
        );
      }
      return await _searchHttp(source, trimmed);
    } catch (error) {
      return SourceSearchResult(
        source: source,
        error: _friendlySearchError(error),
      );
    }
  }

  List<SearchResultItem> _searchLocal(String keyword, BookSource source) {
    final query = keyword.toLowerCase();
    final matched = sampleBooks.where((book) {
      return book.title.toLowerCase().contains(query) ||
          book.author.toLowerCase().contains(query) ||
          book.intro.toLowerCase().contains(query);
    }).toList();
    // 保证任意关键词下内置源都有结果：无匹配时回退到全部样章。
    final list = matched.isNotEmpty ? matched : sampleBooks;
    return list
        .map(
          (book) => SearchResultItem(
            title: book.title,
            author: book.author,
            intro: book.intro,
            sourceIds: [source.id],
            sourceNames: [source.name],
            hasContent: true,
            sampleKey: book.key,
          ),
        )
        .toList();
  }

  Future<SourceSearchResult> _searchHttp(
    BookSource source,
    String keyword,
  ) async {
    final rawUrl = _applyKeyword(source.url, Uri.encodeComponent(keyword));
    final unsupported = _unsupportedReason(rawUrl);
    if (unsupported != null) {
      return SourceSearchResult(source: source, error: unsupported);
    }
    if (!_hasKeywordPlaceholder(source.url)) {
      return SourceSearchResult(
        source: source,
        error: '书源地址缺少 {keyword} 占位符，无法按关键词搜索',
      );
    }
    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return SourceSearchResult(
        source: source,
        error: '书源地址格式不正确，需要以 http(s):// 开头',
      );
    }
    try {
      final response = await http
          .get(
            uri,
            headers: const {
              'User-Agent': 'Mozilla/5.0 (compatible; JinggeReader/1.0)',
              'Accept': 'application/json,text/html;q=0.9,*/*;q=0.8',
            },
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode < 200 || response.statusCode >= 400) {
        return SourceSearchResult(
          source: source,
          error: '服务器返回 HTTP ${response.statusCode}',
        );
      }
      final body = response.body;
      final head = body.trimLeft();
      final looksJson = head.startsWith('{') || head.startsWith('[');
      if (looksJson &&
          (head.contains('"bookSourceName"') ||
              head.contains('"ruleSearch"'))) {
        return SourceSearchResult(
          source: source,
          error: '该地址返回的是书源配置 JSON，不是搜索接口，请整体导入书源而不是当作搜索地址',
        );
      }
      List<SearchResultItem> items;
      if (source.url.contains('openlibrary.org')) {
        items = parseOpenLibraryJson(body, source);
      } else if (looksJson) {
        items = parseGenericJson(body, source);
        if (items.isEmpty) {
          return SourceSearchResult(
            source: source,
            error: '返回的 JSON 中没有识别到书籍列表（该地址可能不是搜索接口）',
          );
        }
      } else {
        return SourceSearchResult(
          source: source,
          error: '返回 HTML 页面，当前版本暂不支持解析 HTML 书源',
        );
      }
      return SourceSearchResult(source: source, items: items);
    } on TimeoutException {
      return SourceSearchResult(source: source, error: '请求超时，请检查网络或更换书源');
    } catch (error) {
      return SourceSearchResult(
        source: source,
        error: _friendlySearchError(error),
      );
    }
  }

  String _friendlySearchError(Object error) {
    var message = friendlyNetworkError(error);
    if (kIsWeb) {
      message = '$message（Web 端可能受浏览器跨域限制）';
    }
    return message;
  }

  /// 普通 HTTP 源必须带关键词占位符，否则每次搜索都只会请求同一个地址。
  bool _hasKeywordPlaceholder(String url) =>
      url.contains('{keyword}') || url.contains('{{key}}');

  /// 同时兼容 `{keyword}` 与阅读（Legado）书源的 `{{key}}` 占位符。
  String _applyKeyword(String url, String encoded) {
    var result = url;
    if (result.contains('{{key}}')) {
      result = result.replaceAll('{{key}}', encoded);
    }
    if (result.contains('{keyword}')) {
      result = result.replaceAll('{keyword}', encoded);
    }
    return result;
  }

  /// 规则类书源（JS、复杂请求、未展开的模板变量）当前无法解析，给出明确原因。
  String? _unsupportedReason(String url) {
    if (url.startsWith('@js:')) {
      return '规则书源（JS 表达式）当前版本暂不支持，请改用 JSON 接口书源';
    }
    if (url.startsWith(',')) {
      return '规则书源（复杂请求）当前版本暂不支持，请改用 JSON 接口书源';
    }
    if (url.contains('{{')) {
      return '该书源使用了未支持的模板变量，当前版本暂不支持';
    }
    return null;
  }
}

List<SearchResultItem> parseOpenLibraryJson(String body, BookSource source) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return const [];
    final docs = decoded['docs'];
    if (docs is! List) return const [];
    final result = <SearchResultItem>[];
    for (final doc in docs) {
      if (doc is! Map) continue;
      final title = (doc['title'] ?? doc['name'])?.toString();
      if (title == null || !isPlausibleBookTitle(title)) continue;
      final coverId = doc['cover_i'];
      result.add(
        SearchResultItem(
          title: title.trim(),
          author: sanitizeSearchAuthor(pickSearchAuthor(doc)),
          sourceIds: [source.id],
          sourceNames: [source.name],
          hasContent: false,
          publishYear: doc['first_publish_year'] is int
              ? doc['first_publish_year'] as int
              : null,
          coverUrl: coverId is int
              ? 'https://covers.openlibrary.org/b/id/$coverId-M.jpg'
              : null,
        ),
      );
    }
    return result;
  } catch (_) {
    return const [];
  }
}

List<SearchResultItem> parseGenericJson(String body, BookSource source) {
  try {
    final decoded = jsonDecode(body);
    List? list;
    if (decoded is List) {
      list = decoded;
    } else if (decoded is Map) {
      for (final key in const [
        'docs',
        'books',
        'data',
        'results',
        'items',
        'list',
      ]) {
        final value = decoded[key];
        if (value is List) {
          list = value;
          break;
        }
      }
    }
    if (list == null) return const [];
    final result = <SearchResultItem>[];
    for (final entry in list) {
      if (entry is! Map) continue;
      final title =
          (entry['title'] ??
                  entry['name'] ??
                  entry['bookname'] ??
                  entry['book_name'])
              ?.toString();
      if (title == null || !isPlausibleBookTitle(title)) continue;
      result.add(
        SearchResultItem(
          title: title.trim(),
          author: sanitizeSearchAuthor(pickSearchAuthor(entry)),
          intro: (entry['intro'] ?? entry['description'] ?? entry['summary'])
              ?.toString(),
          sourceIds: [source.id],
          sourceNames: [source.name],
          hasContent: false,
        ),
      );
    }
    return result;
  } catch (_) {
    return const [];
  }
}

String pickSearchAuthor(Map<dynamic, dynamic> map) {
  final authorName = map['author_name'];
  if (authorName is List && authorName.isNotEmpty) {
    return authorName.map((e) => e.toString()).join('、');
  }
  if (authorName is String && authorName.isNotEmpty) return authorName;
  final author = map['author'];
  if (author is List && author.isNotEmpty) {
    return author.map((e) => e.toString()).join('、');
  }
  if (author is String && author.isNotEmpty) return author;
  return '未知作者';
}

/// 内置示例源（本地样章，不参与默认书源列表，供测试与示例库使用）。
BookSource buildSampleSource() {
  final now = DateTime.now();
  return BookSource(
    id: 'source-builtin-sample',
    name: '静阁内置示例书源',
    url: 'local://jingge/sample?q={keyword}',
    type: BookSourceType.local,
    enabled: true,
    status: SourceStatus.available,
    rating: 4.9,
    latencyMs: 26,
    checkedAt: now,
    message: '内置样章，无需网络',
    updatedAt: now,
  );
}

List<BookSource> buildDefaultSources() {
  return buildCuratedSources();
}

/// 内置的非 JS 规则书源：规则已按站点实际 HTML 校验，可直接搜索并抓取整本。
/// 站点改版后需要同步更新规则，因此仅在首次安装或升级后自动补种一次。
List<BookSource> buildCuratedSources() {
  final now = DateTime.now();
  final rules = <String, dynamic>{
    'bookSourceName': '笔趣阁365',
    'bookSourceUrl': 'https://www.biquge365.net',
    'bookSourceGroup': '内置可读',
    'bookSourceType': 0,
    'enabled': true,
    'searchUrl': '/s.php,{"method":"POST","body":"s={{key}}&type=articlename"}',
    'header': '{"User-Agent":"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36","Referer":"https://www.biquge365.net/"}',
    'ruleSearch': {
      'bookList': 'class.search@tag.li',
      'name': 'class.name@tag.a@text',
      'author': 'class.zuo@tag.a@text',
      'bookUrl': 'class.name@tag.a@href',
    },
    'ruleBookInfo': {
      'name': 'class.right_border@tag.h1@text',
      'author': 'class.x1!0@tag.a@text',
      'intro': 'class.x3@text',
      'tocUrl': 'class.gongneng@tag.a!0@href',
    },
    'ruleToc': {
      'chapterList': 'class.info@tag.li',
      'chapterName': 'tag.a@text',
      'chapterUrl': 'tag.a@href',
    },
    'ruleContent': {'content': 'id.txt@html'},
  };
  return [
    BookSource(
      id: builtinCuratedSourceId,
      name: '笔趣阁365（内置）',
      url: 'https://www.biquge365.net/s.php',
      type: BookSourceType.legado,
      enabled: true,
      status: SourceStatus.unverified,
      rating: 4.3,
      checkedAt: now,
      message: '内置非 JS 规则书源，可直接搜索并抓取正文',
      updatedAt: now,
      rulesJson: jsonEncode(rules),
    ),
  ];
}
