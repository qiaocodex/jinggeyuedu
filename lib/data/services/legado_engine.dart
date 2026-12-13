import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:fast_gbk/fast_gbk.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../../core/utils/chapter_splitter.dart';
import '../../core/utils/net_error.dart';
import '../models/book.dart';
import '../models/book_source.dart';
import '../models/search_result.dart';
import 'book_import_service.dart';

/// 从已保存的书源构造规则解析器；非规则源返回 null。
LegadoRuleSource? legadoRuleSourceOf(BookSource source) {
  final rawJson = source.rulesJson;
  if (rawJson == null || rawJson.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) return null;
    return LegadoRuleSource(
      id: source.id,
      name: source.name,
      raw: decoded.map((key, value) => MapEntry(key.toString(), value)),
    );
  } catch (_) {
    return null;
  }
}

class LegadoSearchOutcome {
  const LegadoSearchOutcome({
    this.items = const <SearchResultItem>[],
    this.error,
  });

  final List<SearchResultItem> items;
  final String? error;

  bool get ok => error == null;
}

/// 书源目录中的一章：标题 + 正文地址。正文按需拉取，避免入架时整本下载。
class LegadoChapterRef {
  const LegadoChapterRef({required this.title, required this.url});

  final String title;
  final String url;

  Map<String, dynamic> toJson() => {'title': title, 'url': url};

  factory LegadoChapterRef.fromJson(Map<String, dynamic> json) {
    return LegadoChapterRef(
      title: json['title']?.toString() ?? '',
      url: json['url']?.toString() ?? '',
    );
  }
}

/// 书籍概要：详情页信息 + 目录。真正正文在阅读时按章获取。
class LegadoBookOutline {
  const LegadoBookOutline({
    required this.title,
    required this.author,
    required this.chapters,
  });

  final String title;
  final String author;
  final List<LegadoChapterRef> chapters;
}

/// 阅读（Legado）书源的纯 Dart 子集实现：
/// 支持搜索 / 详情 / 目录 / 正文规则中的选择器与轻量 JSONPath，
/// 不执行任何 JavaScript（`@js:` 规则会明确提示不支持）。
class LegadoRuleSource {
  LegadoRuleSource({required this.id, required this.name, required this.raw});

  final String id;
  final String name;
  final Map<String, dynamic> raw;

  String get baseUrl => _string(raw['bookSourceUrl']);

  String get charset => _string(raw['charset']).isEmpty
      ? 'utf-8'
      : _string(raw['charset']).toLowerCase();

  String? get searchUrl {
    final value = _string(raw['searchUrl']);
    return value.isEmpty ? null : value;
  }

  Map<String, dynamic> get _ruleSearch => _map(raw['ruleSearch']);
  Map<String, dynamic> get _ruleBookInfo => _map(raw['ruleBookInfo']);
  Map<String, dynamic> get _ruleToc => _map(raw['ruleToc']);
  Map<String, dynamic> get _ruleContent => _map(raw['ruleContent']);

  String? _rule(Map<String, dynamic> rules, String key) {
    final value = _string(rules[key]);
    return value.isEmpty ? null : value;
  }

  String? get searchBookList => _rule(_ruleSearch, 'bookList');
  String? get searchName => _rule(_ruleSearch, 'name');
  String? get searchAuthor => _rule(_ruleSearch, 'author');
  String? get searchIntro => _rule(_ruleSearch, 'intro');
  String? get searchBookUrl => _rule(_ruleSearch, 'bookUrl');
  String? get searchCoverUrl => _rule(_ruleSearch, 'coverUrl');

  String? get infoName => _rule(_ruleBookInfo, 'name');
  String? get infoAuthor => _rule(_ruleBookInfo, 'author');
  String? get infoIntro => _rule(_ruleBookInfo, 'intro');
  String? get infoTocUrl => _rule(_ruleBookInfo, 'tocUrl');

  String? get tocChapterList => _rule(_ruleToc, 'chapterList');
  String? get tocChapterName => _rule(_ruleToc, 'chapterName');
  String? get tocChapterUrl => _rule(_ruleToc, 'chapterUrl');

  String? get contentRule => _rule(_ruleContent, 'content');

  /// 书源自带的请求头（Legado 的 `header` 字段），支持 JSON 对象或多行
  /// `Key: Value` 文本；用于绕过部分站点的 Referer / UA 校验。
  Map<String, String> get headers {
    final rawHeader = raw['header'];
    final result = <String, String>{};
    if (rawHeader is Map) {
      rawHeader.forEach((key, value) {
        final k = key.toString().trim();
        final v = value.toString().trim();
        if (k.isNotEmpty && v.isNotEmpty) result[k] = v;
      });
      return result;
    }
    final text = _string(rawHeader);
    if (text.isEmpty) return result;
    if (text.startsWith('{')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map) {
          decoded.forEach((key, value) {
            final k = key.toString().trim();
            final v = value.toString().trim();
            if (k.isNotEmpty && v.isNotEmpty) result[k] = v;
          });
          return result;
        }
      } catch (_) {
        // 回落到多行文本解析。
      }
    }
    for (final line in text.split(RegExp(r'[\r\n]+'))) {
      final index = line.indexOf(':');
      if (index <= 0) continue;
      final k = line.substring(0, index).trim();
      final v = line.substring(index + 1).trim();
      if (k.isNotEmpty && v.isNotEmpty) result[k] = v;
    }
    return result;
  }

  Iterable<String> get _allRuleStrings sync* {
    final url = searchUrl;
    if (url != null) yield url;
    for (final group in [_ruleSearch, _ruleBookInfo, _ruleToc, _ruleContent]) {
      for (final value in group.values) {
        if (value is String) yield value;
      }
    }
  }

  bool get usesJs => _allRuleStrings.any(
    (value) => value.contains('@js:') || value.contains('<js>'),
  );

  bool _isJs(String? rule) =>
      rule != null && (rule.contains('@js:') || rule.contains('<js>'));

  static const String _jsMessage = '该书源包含 JavaScript 规则，当前版本仅支持非 JS 书源';

  static final RegExp _unsupportedTemplate = RegExp(
    r'\{\{(?!key\}\}|page\}\})',
  );

  /// 单条规则的兼容性检查：JS / XPath / 未支持的模板变量。
  String? _ruleIssue(String? rule) {
    if (rule == null || rule.trim().isEmpty) return null;
    if (_isJs(rule)) return _jsMessage;
    if (rule.contains('@XPath:') ||
        rule.contains('@xpath:') ||
        rule.trimLeft().startsWith('//')) {
      return '该书源使用 XPath 规则，当前版本暂不支持';
    }
    if (_unsupportedTemplate.hasMatch(rule)) {
      return '该书源使用了未支持的模板变量，当前版本暂不支持';
    }
    return null;
  }

  /// 搜索必需规则含 JS 时才判定不可用；简介/封面等非必需规则含 JS 直接忽略。
  String? get unsupportedReason {
    final url = searchUrl;
    if (url == null) return '该书源缺少 searchUrl，无法搜索';
    if (searchBookList == null) return '该书源缺少 ruleSearch.bookList 规则';
    for (final rule in [url, searchBookList, searchName, searchBookUrl]) {
      final issue = _ruleIssue(rule);
      if (issue != null) return issue;
    }
    return null;
  }

  /// 抓取整本所需规则（目录/正文）是否可用。
  String? get fetchUnsupportedReason {
    if (tocChapterList == null) return '该书源缺少目录规则，无法抓取正文';
    if (tocChapterUrl == null) return '该书源缺少章节地址规则，无法抓取正文';
    for (final rule in [
      infoName,
      infoTocUrl,
      tocChapterList,
      tocChapterName,
      tocChapterUrl,
      contentRule,
    ]) {
      final issue = _ruleIssue(rule);
      if (issue != null) return issue;
    }
    return null;
  }

  String get displayUrl {
    final url = searchUrl ?? '';
    final commaIndex = url.indexOf(',{');
    return commaIndex > 0 ? url.substring(0, commaIndex) : url;
  }

  String _string(dynamic value) => value == null ? '' : value.toString().trim();

  Map<String, dynamic> _map(dynamic value) {
    if (value is Map) {
      return value.map((key, item) => MapEntry(key.toString(), item));
    }
    return const <String, dynamic>{};
  }
}

class _LegadoRequest {
  const _LegadoRequest({
    required this.url,
    required this.method,
    required this.body,
    required this.charset,
    required this.headers,
  });

  final String url;
  final String method;
  final String body;
  final String charset;
  final Map<String, String> headers;
}

class LegadoEngine {
  LegadoEngine({
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;

  static const String _userAgent =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36';

  Future<LegadoSearchOutcome> search(
    LegadoRuleSource source,
    String keyword,
  ) async {
    final unsupported = source.unsupportedReason;
    if (unsupported != null) {
      return LegadoSearchOutcome(error: unsupported);
    }
    try {
      final request = _buildSearchRequest(source, keyword);
      final body = await _requestText(request);
      return _parseSearch(source, body, request.url);
    } catch (error) {
      return LegadoSearchOutcome(error: _friendly(error));
    }
  }

  /// 只抓取详情与目录（通常 1~2 个请求），用于快速把书加入书架；
  /// 正文在阅读时按章拉取，避免上千章的书入架时长时间转圈。
  Future<LegadoBookOutline> fetchOutline(
    LegadoRuleSource source,
    String detailUrl, {
    String? fallbackTitle,
  }) async {
    final unsupported =
        source.unsupportedReason ?? source.fetchUnsupportedReason;
    if (unsupported != null) {
      throw FormatException(unsupported);
    }
    final detailText = await _getText(
      detailUrl,
      source.charset,
      headers: source.headers,
    );
    final detailDoc = html_parser.parse(detailText);
    final detailRoot = _rootOf(detailDoc);

    final title =
        _evalString(source.infoName, detailRoot) ??
        (fallbackTitle?.trim().isNotEmpty == true ? fallbackTitle! : '网络书籍');
    final author = _evalString(source.infoAuthor, detailRoot) ?? '未知作者';

    var tocUrl = _evalString(source.infoTocUrl, detailRoot) ?? detailUrl;
    tocUrl = _absolute(tocUrl, base: source.baseUrl) ?? detailUrl;
    final tocText = tocUrl == detailUrl
        ? detailText
        : await _getText(tocUrl, source.charset, headers: source.headers);
    final tocDoc = html_parser.parse(tocText);
    final tocRoot = _rootOf(tocDoc);

    final chapterElements = _select(source.tocChapterList, tocRoot);
    if (chapterElements.isEmpty) {
      throw const FormatException('未解析到章节目录，该书源可能依赖 JS 规则');
    }

    final refs = <LegadoChapterRef>[];
    for (final element in chapterElements) {
      final chapterTitle =
          _evalString(source.tocChapterName, element) ??
          '第 ${refs.length + 1} 章';
      final chapterHref = _evalString(source.tocChapterUrl, element);
      if (chapterHref == null) continue;
      final url = _absolute(chapterHref, base: tocUrl);
      if (url == null) continue;
      refs.add(LegadoChapterRef(title: chapterTitle, url: url));
    }
    if (refs.isEmpty) {
      throw const FormatException('目录中的章节链接为空，无法抓取正文');
    }
    return LegadoBookOutline(title: title, author: author, chapters: refs);
  }

  /// 从详情页解析封面地址：优先 og:image，其次常见封面图片。
  Future<String?> fetchCoverUrl(
    LegadoRuleSource source,
    String detailUrl,
  ) async {
    try {
      final text = await _getText(
        detailUrl,
        source.charset,
        headers: source.headers,
      );
      final doc = html_parser.parse(text);
      for (final meta in doc.querySelectorAll('meta')) {
        final key =
            meta.attributes['property'] ?? meta.attributes['name'] ?? '';
        if (key.toLowerCase() != 'og:image') continue;
        final url = _absolute(
          meta.attributes['content'] ?? '',
          base: detailUrl,
        );
        if (url != null) return url;
      }
      for (final img in doc.querySelectorAll('img')) {
        final raw =
            img.attributes['src'] ??
            img.attributes['data-src'] ??
            img.attributes['data-original'] ??
            '';
        final url = _absolute(raw, base: detailUrl);
        if (url == null) continue;
        final lower = url.toLowerCase();
        if (lower.contains('logo') ||
            lower.contains('zanwu') ||
            lower.contains('noimage') ||
            lower.contains('default')) {
          continue;
        }
        if (!(lower.endsWith('.jpg') ||
            lower.endsWith('.jpeg') ||
            lower.endsWith('.png') ||
            lower.endsWith('.webp'))) {
          continue;
        }
        if (lower.contains('/image/') || lower.contains('cover')) {
          return url;
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 按章抓取正文，供阅读器懒加载使用。
  Future<String> fetchChapter(LegadoRuleSource source, String url) async {
    final content = await _fetchChapterContent(source, url);
    if (content.trim().isEmpty) {
      throw const FormatException('正文抓取失败，该书源可能需要 JS 或站点限制了访问');
    }
    return content;
  }

  /// 抓取一本书的全部正文（仅用于测试/导出等一次性场景）。
  Future<ParsedBook> fetchBook(
    LegadoRuleSource source,
    String detailUrl, {
    String? fallbackTitle,
    void Function(double progress)? onProgress,
  }) async {
    final outline = await fetchOutline(
      source,
      detailUrl,
      fallbackTitle: fallbackTitle,
    );
    final refs = outline.chapters;

    final chapters = <ChapterDraft>[];
    const concurrency = 4;
    for (var start = 0; start < refs.length; start += concurrency) {
      final end = math.min(start + concurrency, refs.length);
      final batch = refs.sublist(start, end);
      final contents = await Future.wait(
        batch.map((ref) => _fetchChapterContent(source, ref.url)),
      );
      for (var i = 0; i < batch.length; i++) {
        var content = contents[i];
        if (content.trim().isEmpty) {
          content = '（本章正文抓取失败，可稍后重试或更换书源）';
        }
        chapters.add(ChapterDraft(title: batch[i].title, content: content));
      }
      onProgress?.call(end / refs.length);
    }

    return ParsedBook(
      title: outline.title,
      author: outline.author,
      chapters: chapters,
      format: BookFormat.txt,
    );
  }

  Future<String> _fetchChapterContent(
    LegadoRuleSource source,
    String url,
  ) async {
    try {
      final text = await _getText(url, source.charset, headers: source.headers);
      final doc = html_parser.parse(text);
      final root = _rootOf(doc);
      final content = _evalContent(source.contentRule, root);
      if (content != null && content.trim().isNotEmpty) return content;
      return _htmlToText(root.innerHtml);
    } catch (_) {
      return '';
    }
  }

  // ==================== 请求 ====================

  _LegadoRequest _buildSearchRequest(LegadoRuleSource source, String keyword) {
    var rawUrl = source.searchUrl!;
    final options = <String, dynamic>{};
    final commaIndex = rawUrl.indexOf(',{');
    if (commaIndex > 0) {
      try {
        final decoded = jsonDecode(rawUrl.substring(commaIndex + 1));
        if (decoded is Map) {
          decoded.forEach((key, value) {
            options[key.toString()] = value;
          });
        }
        rawUrl = rawUrl.substring(0, commaIndex);
      } catch (_) {
        // 保留原始写法，后续会由 URL 解析报错。
      }
    }

    String substitute(String input) {
      return input
          .replaceAll('{{key}}', Uri.encodeComponent(keyword))
          .replaceAll('{{page}}', '1');
    }

    final url = substitute(rawUrl).trim();
    if (url.contains('{{')) {
      throw const FormatException('该书源使用了暂不支持的模板变量');
    }
    final absolute = _absolute(url, base: source.baseUrl);
    if (absolute == null) {
      throw const FormatException('书源搜索地址格式不正确');
    }
    final headerMap = <String, String>{...source.headers};
    final rawHeaders = options['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((key, value) {
        headerMap[key.toString()] = value.toString();
      });
    }
    return _LegadoRequest(
      url: absolute,
      method: (options['method'] ?? 'GET').toString().toUpperCase(),
      body: substitute((options['body'] ?? '').toString()),
      charset: (options['charset'] ?? source.charset).toString().toLowerCase(),
      headers: headerMap,
    );
  }

  Future<String> _requestText(_LegadoRequest request) async {
    if (request.method == 'POST') {
      final response = await _client
          .post(
            Uri.parse(request.url),
            headers: {
              'User-Agent': _userAgent,
              'Accept': 'text/html,application/json;q=0.9,*/*;q=0.8',
              'Content-Type': 'application/x-www-form-urlencoded',
              ...request.headers,
            },
            body: request.body,
          )
          .timeout(timeout);
      _ensureStatus(response);
      return _decodeBody(response.bodyBytes, request.charset);
    }
    return _getText(request.url, request.charset, headers: request.headers);
  }

  Future<String> _getText(
    String url,
    String charset, {
    Map<String, String>? headers,
  }) async {
    final response = await _client
        .get(
          Uri.parse(url),
          headers: {
            'User-Agent': _userAgent,
            'Accept': 'text/html,application/json;q=0.9,*/*;q=0.8',
            ...?headers,
          },
        )
        .timeout(timeout);
    _ensureStatus(response);
    return _decodeBody(response.bodyBytes, charset);
  }

  void _ensureStatus(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 400) {
      throw http.ClientException('服务器返回 HTTP ${response.statusCode}');
    }
  }

  String _decodeBody(List<int> bytes, String charset) {
    final normalized = charset.toLowerCase();
    if (normalized.contains('gbk') || normalized.contains('gb2312')) {
      return gbk.decode(bytes, allowMalformed: true);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  String _friendly(Object error) {
    if (error is FormatException) return error.message;
    return friendlyNetworkError(error);
  }

  // ==================== 搜索解析 ====================

  LegadoSearchOutcome _parseSearch(
    LegadoRuleSource source,
    String body,
    String responseUrl,
  ) {
    final bookListRule = source.searchBookList;
    if (bookListRule == null) {
      return const LegadoSearchOutcome(error: '书源缺少搜索结果规则');
    }
    final items = <SearchResultItem>[];
    try {
      if (bookListRule.trim().startsWith(r'$')) {
        final decoded = jsonDecode(body);
        for (final entry in _jsonPath(decoded, bookListRule)) {
          final title =
              _jsonString(source.searchName, entry) ??
              _jsonString(source.searchBookList, entry);
          if (title == null || !isPlausibleBookTitle(title)) continue;
          items.add(
            SearchResultItem(
              title: title.trim(),
              author: sanitizeSearchAuthor(
                _jsonString(source.searchAuthor, entry) ?? '未知作者',
              ),
              intro: _jsonString(source.searchIntro, entry),
              detailUrl: _absolute(
                _jsonString(source.searchBookUrl, entry) ?? '',
                base: responseUrl,
              ),
              coverUrl: _absolute(
                _jsonString(source.searchCoverUrl, entry) ?? '',
                base: responseUrl,
              ),
              sourceIds: [source.id],
              sourceNames: [source.name],
            ),
          );
        }
      } else {
        final doc = html_parser.parse(body);
        final root = _rootOf(doc);
        for (final element in _select(bookListRule, root)) {
          final title = _evalString(source.searchName, element);
          if (title == null || !isPlausibleBookTitle(title)) continue;
          items.add(
            SearchResultItem(
              title: title,
              author: sanitizeSearchAuthor(
                _evalString(source.searchAuthor, element) ?? '未知作者',
              ),
              intro: _evalString(source.searchIntro, element),
              detailUrl: _absolute(
                _evalString(source.searchBookUrl, element) ?? '',
                base: responseUrl,
              ),
              coverUrl: _absolute(
                _evalString(source.searchCoverUrl, element) ?? '',
                base: responseUrl,
              ),
              sourceIds: [source.id],
              sourceNames: [source.name],
            ),
          );
        }
      }
    } catch (error) {
      return LegadoSearchOutcome(error: '解析搜索结果失败：$error');
    }
    if (items.isEmpty) {
      return const LegadoSearchOutcome(error: '书源返回了页面，但没有解析到结果（规则可能不匹配）');
    }
    return LegadoSearchOutcome(items: items);
  }

  // ==================== 选择器 ====================

  dom.Element _rootOf(dom.Document document) {
    return document.body ?? document.documentElement!;
  }

  bool _isExtractor(String segment) {
    return const {
      'text',
      'ownText',
      'textNodes',
      'html',
      'innerHtml',
      'href',
      'src',
      'title',
      'content',
      'data',
      'value',
      'alt',
    }.contains(segment);
  }

  List<dom.Element> _select(String? rule, dom.Element root) {
    if (rule == null || rule.trim().isEmpty) return <dom.Element>[root];
    var value = rule.trim();
    final hashIndex = value.indexOf('##');
    if (hashIndex >= 0) value = value.substring(0, hashIndex);
    final segments = value
        .split('@')
        .map((segment) => segment.trim())
        .where((segment) => segment.isNotEmpty)
        .toList();
    var current = <dom.Element>[root];
    for (final segment in segments) {
      if (_isExtractor(segment)) break;
      current = _applySegment(segment, current);
      if (current.isEmpty) return current;
    }
    return current;
  }

  List<dom.Element> _applySegment(String segment, List<dom.Element> roots) {
    var value = segment;
    var index = -1;
    var hasIndex = false;
    final bang = value.lastIndexOf('!');
    if (bang > 0) {
      final parsed = int.tryParse(value.substring(bang + 1));
      if (parsed != null) {
        index = parsed;
        hasIndex = true;
        value = value.substring(0, bang);
      }
    }
    final List<dom.Element> result;
    if (value.startsWith('css:')) {
      result = _queryAll(roots, value.substring(4));
    } else if (value.startsWith('class.')) {
      result = _queryAll(roots, '.${value.substring(6)}');
    } else if (value.startsWith('id.')) {
      result = _queryAll(roots, '#${value.substring(3)}');
    } else if (value.startsWith('tag.')) {
      result = _queryAll(roots, value.substring(4));
    } else {
      result = _queryAll(roots, value);
    }
    if (!hasIndex || result.isEmpty) return result;
    final target = index < 0 ? result.length + index : index;
    if (target < 0 || target >= result.length) return const <dom.Element>[];
    return [result[target]];
  }

  List<dom.Element> _queryAll(List<dom.Element> roots, String selector) {
    final trimmed = selector.trim();
    if (trimmed.isEmpty) return roots;
    final result = <dom.Element>[];
    for (final root in roots) {
      try {
        result.addAll(root.querySelectorAll(trimmed));
      } catch (_) {
        // 不支持的选择器直接忽略，避免整源报错。
      }
    }
    return result;
  }

  String? _evalString(String? rule, dom.Element root) {
    final value = _eval(rule, root);
    return value?.trim();
  }

  String? _evalContent(String? rule, dom.Element root) {
    final value = _eval(rule, root, preferHtml: true);
    return value?.replaceAll('&nbsp;', ' ').trim();
  }

  String? _eval(String? rule, dom.Element root, {bool preferHtml = false}) {
    if (rule == null || rule.trim().isEmpty) return null;
    var value = rule.trim();
    String? regexPattern;
    var replacement = '';
    final hashIndex = value.indexOf('##');
    if (hashIndex >= 0) {
      final rest = value.substring(hashIndex + 2);
      final parts = rest.split('###');
      regexPattern = parts.isNotEmpty ? parts.first : '';
      replacement = parts.length > 1 ? parts[1] : '';
      value = value.substring(0, hashIndex);
    }

    final segments = value
        .split('@')
        .map((segment) => segment.trim())
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.isEmpty) return null;

    String? extractor;
    final selectors = <String>[];
    for (final segment in segments) {
      if (_isExtractor(segment)) {
        extractor = segment;
      } else {
        selectors.add(segment);
      }
    }

    var current = <dom.Element>[root];
    for (final selector in selectors) {
      current = _applySegment(selector, current);
      if (current.isEmpty) return null;
    }
    if (current.isEmpty) return null;
    final element = current.first;

    String text;
    if (extractor == null || extractor == 'html' || extractor == 'innerHtml') {
      text = preferHtml || extractor != null
          ? _htmlToText(element.innerHtml)
          : element.text;
    } else if (extractor == 'content') {
      text = _htmlToText(element.innerHtml);
    } else if (extractor == 'ownText' || extractor == 'textNodes') {
      text = element.nodes
          .whereType<dom.Text>()
          .map((node) => node.text)
          .join();
    } else if (extractor == 'href') {
      text = element.attributes['href'] ?? '';
    } else if (extractor == 'src') {
      text = element.attributes['src'] ?? '';
    } else if (extractor == 'title') {
      text = element.attributes['title'] ?? element.text;
    } else if (extractor == 'alt') {
      text = element.attributes['alt'] ?? '';
    } else if (extractor == 'data' || extractor == 'value') {
      text = element.attributes[extractor] ?? '';
    } else {
      text = element.text;
    }

    if (regexPattern != null && regexPattern.isNotEmpty) {
      try {
        text = text.replaceAll(RegExp(regexPattern), replacement);
      } catch (_) {
        // 忽略非法正则。
      }
    }
    return text;
  }

  String _htmlToText(String html) {
    var text = html;
    text = text.replaceAll(
      RegExp(r'<script[\s\S]*?</script>', caseSensitive: false),
      ' ',
    );
    text = text.replaceAll(
      RegExp(r'<style[\s\S]*?</style>', caseSensitive: false),
      ' ',
    );
    text = text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    text = text.replaceAll(
      RegExp(
        r'</(p|div|h[1-6]|li|tr|section|article|blockquote)>',
        caseSensitive: false,
      ),
      '\n',
    );
    text = text.replaceAll(RegExp(r'<[^>]+>'), ' ');
    text = _decodeEntities(text);
    // 部分站点把段落标记转义成正文文本（如 `</P>`），在这里还原为换行。
    text = text.replaceAll(RegExp(r'</P>', caseSensitive: false), '\n');
    text = text.replaceAll(RegExp(r'<P>', caseSensitive: false), '');
    text = text.replaceAll(RegExp(r'[ \t\u3000]+'), ' ');
    text = text.replaceAll(RegExp(r' *\n *'), '\n');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }

  String _decodeEntities(String input) {
    var text = input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&mdash;', '—')
        .replaceAll('&hellip;', '…')
        .replaceAll('&ldquo;', '“')
        .replaceAll('&rdquo;', '”');
    text = text.replaceAllMapped(
      RegExp(r'&#x([0-9a-fA-F]+);'),
      (match) => String.fromCharCode(int.parse(match.group(1)!, radix: 16)),
    );
    text = text.replaceAllMapped(
      RegExp(r'&#([0-9]+);'),
      (match) => String.fromCharCode(int.parse(match.group(1)!)),
    );
    return text;
  }

  // ==================== JSONPath 子集 ====================

  List<dynamic> _jsonPath(dynamic data, String path) {
    var value = path.trim();
    if (value.startsWith(r'$')) value = value.substring(1);
    if (value.startsWith('.')) value = value.substring(1);
    if (value.isEmpty) return [data];
    var current = <dynamic>[data];
    for (final rawToken in value.split('.')) {
      var token = rawToken;
      var spread = false;
      if (token.endsWith('[*]')) {
        spread = true;
        token = token.substring(0, token.length - 3);
      }
      int? fixedIndex;
      final indexMatch = RegExp(r'^(.+)\[(\d+)\]$').firstMatch(token);
      if (indexMatch != null) {
        token = indexMatch.group(1)!;
        fixedIndex = int.tryParse(indexMatch.group(2)!);
      }
      final next = <dynamic>[];
      for (final item in current) {
        dynamic child = item;
        if (token.isNotEmpty) {
          if (child is Map) {
            child = child[token];
          } else if (child is List) {
            final i = int.tryParse(token);
            child = (i != null && i >= 0 && i < child.length) ? child[i] : null;
          } else {
            child = null;
          }
        }
        if (fixedIndex != null) {
          if (child is List && fixedIndex >= 0 && fixedIndex < child.length) {
            next.add(child[fixedIndex]);
          }
          continue;
        }
        if (spread) {
          if (child is List) next.addAll(child);
          continue;
        }
        next.add(child);
      }
      current = next;
    }
    return current;
  }

  String? _jsonString(String? rule, dynamic item) {
    if (rule == null || rule.trim().isEmpty) return null;
    final trimmed = rule.trim();
    if (trimmed.startsWith(r'$')) {
      final values = _jsonPath(item, trimmed);
      if (values.isEmpty) return null;
      final value = values.first;
      if (value == null) return null;
      if (value is Map || value is List) return null;
      return value.toString().trim();
    }
    if (item is Map) {
      final value = item[trimmed];
      if (value == null || value is Map || value is List) return null;
      return value.toString().trim();
    }
    return null;
  }

  // ==================== URL ====================

  String? _absolute(String value, {String? base}) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null &&
        (parsed.scheme == 'http' || parsed.scheme == 'https')) {
      return trimmed;
    }
    final baseUri = Uri.tryParse(base?.trim() ?? '');
    if (baseUri == null || !baseUri.hasScheme || baseUri.host.isEmpty) {
      return null;
    }
    if (trimmed.startsWith('//')) {
      return '${baseUri.scheme}:$trimmed';
    }
    try {
      return baseUri.resolve(trimmed).toString();
    } catch (_) {
      return null;
    }
  }
}
