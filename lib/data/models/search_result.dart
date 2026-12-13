/// 判断解析出的标题是否像真实书名。
///
/// 部分书源会返回 JSON 字符串、模板占位符或超长错误文本，
/// 这些内容不应作为搜索结果展示，否则会出现「{"code":200,...}」这类条目。
bool isPlausibleBookTitle(String title) {
  final value = title.trim();
  if (value.isEmpty || value.length > 60) return false;
  if (value.startsWith('{') || value.startsWith('[') || value.startsWith('"')) {
    return false;
  }
  if (value.contains('{{') || value.contains('}}')) return false;
  if (value.contains('"code"') || value.contains('"data"')) return false;
  if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(value)) return false;
  return true;
}

/// 归一化作者名：模板占位符或异常内容统一回退为「未知作者」。
String sanitizeSearchAuthor(String value) {
  final author = value.trim();
  if (!isPlausibleBookTitle(author)) return '未知作者';
  return author;
}

/// 全网聚合搜索的单条结果。
///
/// 多源可能返回同一本书，使用 [dedupKey] 归一化（书名 + 作者）去重，
/// 合并时用 [merge] 累加来源。
class SearchResultItem {
  const SearchResultItem({
    required this.title,
    required this.author,
    this.intro,
    required this.sourceIds,
    required this.sourceNames,
    this.detailUrl,
    this.coverUrl,
    this.hasContent = false,
    this.publishYear,
    this.sampleKey,
    this.raw,
  });

  final String title;
  final String author;
  final String? intro;

  /// 返回过该条目的书源 id 列表（去重合并后可能含多个）。
  final List<String> sourceIds;

  /// 返回过该条目的书源名称列表，与 [sourceIds] 对应。
  final List<String> sourceNames;

  final String? detailUrl;
  final String? coverUrl;

  /// 是否拥有可阅读的完整正文（仅内置示例源为 true）。
  final bool hasContent;

  final int? publishYear;

  /// 命中内置示例库时对应的 sample key，便于「加入书架」时取回样章。
  final String? sampleKey;

  final Map<String, dynamic>? raw;

  String get sourcesLabel => sourceNames.join('、');

  /// 归一化后的去重键：忽略大小写、空白与标点。
  String get dedupKey => '${_norm(title)}||${_norm(author)}';

  SearchResultItem merge(SearchResultItem other) {
    final ids = <String>[];
    for (final id in [...sourceIds, ...other.sourceIds]) {
      if (!ids.contains(id)) ids.add(id);
    }
    final names = <String>[];
    for (final name in [...sourceNames, ...other.sourceNames]) {
      if (!names.contains(name)) names.add(name);
    }
    return SearchResultItem(
      title: title,
      author: author,
      intro: (intro?.isNotEmpty ?? false) ? intro : other.intro,
      sourceIds: ids,
      sourceNames: names,
      detailUrl: detailUrl ?? other.detailUrl,
      coverUrl: coverUrl ?? other.coverUrl,
      hasContent: hasContent || other.hasContent,
      publishYear: publishYear ?? other.publishYear,
      sampleKey: sampleKey ?? other.sampleKey,
      raw: raw ?? other.raw,
    );
  }

  static String _norm(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
  }
}

/// 聚合搜索的完整结果：合并后的条目 + 各失败源的提示。
class AggregatedSearchResult {
  const AggregatedSearchResult({
    required this.items,
    this.sourceErrors = const <String>[],
  });

  final List<SearchResultItem> items;
  final List<String> sourceErrors;
}

/// 按归一化（书名 + 作者）去重并合并多源结果，纯函数，便于单元测试。
List<SearchResultItem> dedupAndMergeSearchResults(
  List<SearchResultItem> items,
) {
  final map = <String, SearchResultItem>{};
  for (final item in items) {
    final key = item.dedupKey;
    final existing = map[key];
    map[key] = existing == null ? item : existing.merge(item);
  }
  return map.values.toList();
}

/// 按与搜索关键词的匹配程度排序，纯函数，便于单元测试。
///
/// 排序优先级：
/// 1. 书名与关键词完全一致；
/// 2. 书名以关键词开头；
/// 3. 书名包含关键词；
/// 4. 作者匹配关键词；
/// 5. 其余结果。
///
/// 同一档内优先展示可直接加入书架的条目（有正文 > 有详情地址 > 仅元数据），
/// 最后按原始顺序稳定排列。
List<SearchResultItem> orderSearchResultsByRelevance(
  List<SearchResultItem> items,
  String keyword,
) {
  final normalizedKeyword = SearchResultItem._norm(keyword);
  int matchRank(SearchResultItem item) {
    if (normalizedKeyword.isEmpty) return 4;
    final title = SearchResultItem._norm(item.title);
    if (title == normalizedKeyword) return 0;
    if (title.startsWith(normalizedKeyword)) return 1;
    if (title.contains(normalizedKeyword)) return 2;
    final author = SearchResultItem._norm(item.author);
    if (author.isNotEmpty && author.contains(normalizedKeyword)) return 3;
    return 4;
  }

  int usabilityRank(SearchResultItem item) {
    if (item.hasContent) return 0;
    if (item.detailUrl != null && item.detailUrl!.isNotEmpty) return 1;
    return 2;
  }

  final indexed = items.asMap().entries.toList()
    ..sort((a, b) {
      final byMatch = matchRank(a.value).compareTo(matchRank(b.value));
      if (byMatch != 0) return byMatch;
      final byUsability = usabilityRank(a.value)
          .compareTo(usabilityRank(b.value));
      if (byUsability != 0) return byUsability;
      return a.key.compareTo(b.key);
    });
  return indexed.map((entry) => entry.value).toList();
}
