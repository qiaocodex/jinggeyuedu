import 'package:flutter_test/flutter_test.dart';
import 'package:jinggeyuedu/data/services/recommendation_service.dart';
import 'package:jinggeyuedu/data/services/sample_library.dart';

BookMeta _meta({
  required String title,
  String category = '科幻',
  List<String> tags = const <String>[],
  String author = '佚名',
  double rating = 4.0,
  int readersCount = 100,
}) {
  return BookMeta(
    title: title,
    author: author,
    intro: 'intro',
    category: category,
    tags: tags,
    rating: rating,
    readersCount: readersCount,
    coverSeed: 0,
  );
}

void main() {
  group('guessYouLike', () {
    test('无阅读历史时退化为热度排序（TR-5.1）', () {
      final meta = [
        _meta(title: '冷门', category: '科幻', readersCount: 10),
        _meta(title: '热门', category: '文学', readersCount: 9000),
        _meta(title: '中', category: '历史', readersCount: 500),
      ];
      final guess = guessYouLike(const ReadingProfile(), meta);
      expect(guess, isNotEmpty);
      expect(guess.first.title, '热门');
    });

    test('有阅读历史时，category 重合的书排前（TR-5.2）', () {
      final meta = [
        _meta(title: '科幻热门', category: '科幻', readersCount: 9000),
        _meta(title: '文学冷门', category: '文学', readersCount: 10),
      ];
      final profile = ReadingProfile(categories: {'文学'});
      final guess = guessYouLike(profile, meta);
      expect(guess.first.title, '文学冷门');
    });

    test('tags / author 重合也会提升排序', () {
      final meta = [
        _meta(title: 'A', category: '科幻', tags: ['宇宙'], author: '甲'),
        _meta(title: 'B', category: '文学', tags: ['成长'], author: '乙'),
      ];
      final profile = ReadingProfile(tags: {'成长'}, authors: {'乙'});
      final guess = guessYouLike(profile, meta);
      expect(guess.first.title, 'B');
    });

    test('排除已在书架的书', () {
      final meta = [
        _meta(title: '在架', category: '科幻', readersCount: 9000),
        _meta(title: '未读', category: '文学', readersCount: 100),
      ];
      final guess = guessYouLike(
        const ReadingProfile(),
        meta,
        excludeTitles: {'在架'},
      );
      expect(guess.map((m) => m.title), isNot(contains('在架')));
      expect(guess.first.title, '未读');
    });

    test('limit 限制返回数量', () {
      final meta = [for (var i = 0; i < 10; i++) _meta(title: '书$i', category: '科幻')];
      final guess = guessYouLike(const ReadingProfile(), meta, limit: 3);
      expect(guess.length, 3);
    });
  });

  group('分区数据', () {
    test('hotRanking 按读者数排序', () {
      final meta = [
        _meta(title: '少', readersCount: 10),
        _meta(title: '多', readersCount: 9999),
      ];
      expect(hotRanking(meta).first.title, '多');
    });

    test('editorsPick 按 curated 名单取书', () {
      final picks = editorsPick(recommendedMeta);
      expect(picks.map((m) => m.title), contains('三体'));
      expect(picks.map((m) => m.title), contains('活着'));
    });

    test('allCategories 去重', () {
      final cats = allCategories(recommendedMeta);
      expect(cats.toSet().length, cats.length);
      expect(cats, contains('科幻'));
    });
  });

  group('profileFromShelf', () {
    test('从书架标题匹配元数据构建画像', () {
      final profile = profileFromShelf(['三体'], recommendedMeta);
      expect(profile.categories, contains('科幻'));
      expect(profile.tags, contains('硬科幻'));
    });

    test('空书架画像为空', () {
      final profile = profileFromShelf([], recommendedMeta);
      expect(profile.isEmpty, isTrue);
    });
  });
}
