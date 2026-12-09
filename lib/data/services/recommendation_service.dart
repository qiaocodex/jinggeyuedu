import 'dart:math' as math;

import 'sample_library.dart';

/// 由已读书籍提炼出的阅读偏好，用于推荐打分。
class ReadingProfile {
  const ReadingProfile({
    this.categories = const <String>{},
    this.tags = const <String>{},
    this.authors = const <String>{},
  });

  final Set<String> categories;
  final Set<String> tags;
  final Set<String> authors;

  bool get isEmpty =>
      categories.isEmpty && tags.isEmpty && authors.isEmpty;
}

/// 从书架中已有的书籍（在元数据池中能匹配到的）构建阅读画像。
ReadingProfile profileFromShelf(
  List<String> shelfTitles,
  List<BookMeta> allMeta,
) {
  final categories = <String>{};
  final tags = <String>{};
  final authors = <String>{};
  for (final title in shelfTitles) {
    for (final meta in allMeta) {
      if (meta.title == title) {
        categories.add(meta.category);
        tags.addAll(meta.tags);
        authors.add(meta.author);
      }
    }
  }
  return ReadingProfile(categories: categories, tags: tags, authors: authors);
}

/// 猜你喜欢：按偏好重合度 + 热度打分排序；排除已在书架的书。
/// 偏好为空时退化为按热度（评分 + 读者数）排序，保证有结果。
List<BookMeta> guessYouLike(
  ReadingProfile profile,
  List<BookMeta> allMeta, {
  Set<String> excludeTitles = const <String>{},
  int limit = 6,
}) {
  final candidates = allMeta
      .where((meta) => !excludeTitles.contains(meta.title))
      .toList();
  candidates.sort((a, b) => _score(b, profile).compareTo(_score(a, profile)));
  return candidates.take(limit).toList();
}

double _score(BookMeta meta, ReadingProfile profile) {
  var score = 0.0;
  if (profile.categories.contains(meta.category)) score += 5;
  for (final tag in meta.tags) {
    if (profile.tags.contains(tag)) score += 2;
  }
  if (profile.authors.contains(meta.author)) score += 4;
  // 热度项：保证偏好为空时也有稳定的热门排序。
  score += meta.rating * 0.6;
  score += math.log(meta.readersCount + 1) * 0.4;
  return score;
}

/// 热门榜单：按读者数排序。
List<BookMeta> hotRanking(List<BookMeta> allMeta, {int limit = 5}) {
  final list = [...allMeta]
    ..sort((a, b) => b.readersCount.compareTo(a.readersCount));
  return list.take(limit).toList();
}

/// 新书速递：按评分排序（元数据池无出版日期，用评分近似）。
List<BookMeta> newArrivals(List<BookMeta> allMeta, {int limit = 5}) {
  final list = [...allMeta]..sort((a, b) => b.rating.compareTo(a.rating));
  return list.take(limit).toList();
}

const _editorPickTitles = ['三体', '活着', '人类简史'];

/// 编辑精选：按固定 curated 名单从元数据池中取书。
List<BookMeta> editorsPick(List<BookMeta> allMeta) {
  final result = <BookMeta>[];
  for (final title in _editorPickTitles) {
    for (final meta in allMeta) {
      if (meta.title == title) {
        result.add(meta);
        break;
      }
    }
  }
  return result;
}

/// 元数据池中的全部分类（去重、保持出现顺序），供发现页分类导航。
List<String> allCategories(List<BookMeta> allMeta) {
  final seen = <String>{};
  final result = <String>[];
  for (final meta in allMeta) {
    if (seen.add(meta.category)) result.add(meta.category);
  }
  return result;
}
