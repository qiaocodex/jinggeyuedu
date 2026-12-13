import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:jinggeyuedu/data/models/book_source.dart';
import 'package:jinggeyuedu/data/models/search_result.dart';
import 'package:jinggeyuedu/data/services/app_storage.dart';
import 'package:jinggeyuedu/data/services/book_source_service.dart';
import 'package:jinggeyuedu/state/app_state.dart';

BookSource _httpSource({
  required String id,
  required String name,
  required String url,
}) {
  return BookSource(
    id: id,
    name: name,
    url: url,
    type: BookSourceType.http,
    enabled: true,
    status: SourceStatus.unverified,
    rating: 4.0,
    updatedAt: DateTime(2026),
  );
}

void main() {
  test('默认书源只保留内置笔趣阁365', () {
    final sources = buildDefaultSources();
    expect(sources.length, 1);
    expect(sources.first.name, contains('笔趣阁365'));
  });

  group('内置示例源搜索（TR-4.1）', () {
    final service = BookSourceService();
    final builtin = buildSampleSource();

    test('匹配关键词返回非空且 hasContent=true', () async {
      final result = await service.search(builtin, '静阁');
      expect(result.ok, isTrue);
      expect(result.error, isNull);
      expect(result.items, isNotEmpty);
      expect(result.items.every((i) => i.hasContent), isTrue);
      expect(result.items.first.sourceNames, contains(builtin.name));
      expect(result.items.first.sampleKey, isNotNull);
    });

    test('任意无匹配关键词仍回退返回样章，保证有结果', () async {
      final result = await service.search(builtin, '完全不存在的关键词xyz');
      expect(result.ok, isTrue);
      expect(result.items, isNotEmpty);
    });
  });

  group('JSON 解析器', () {
    final source = _httpSource(
      id: 'test',
      name: '测试源',
      url: 'https://example.test/search?q={keyword}',
    );

    test('Open Library JSON 解析字段', () {
      const body =
          '{"docs":['
          '{"title":"三体","author_name":["刘慈欣"],"first_publish_year":2008,"cover_i":123},'
          '{"title":"无封面书","author_name":["佚名"]}'
          ']}';
      final items = parseOpenLibraryJson(body, source);
      expect(items.length, 2);
      expect(items[0].title, '三体');
      expect(items[0].author, '刘慈欣');
      expect(items[0].publishYear, 2008);
      expect(items[0].coverUrl, contains('covers.openlibrary.org'));
      expect(items[0].hasContent, isFalse);
      expect(items[1].coverUrl, isNull);
    });

    test('通用 JSON 按常见字段推断', () {
      const body = '{"data":[{"name":"沙丘","author":"弗兰克","intro":"科幻经典"}]}';
      final items = parseGenericJson(body, source);
      expect(items.length, 1);
      expect(items.first.title, '沙丘');
      expect(items.first.author, '弗兰克');
      expect(items.first.intro, '科幻经典');
    });

    test('过滤 JSON 字符串与模板占位符等无效标题', () {
      const body =
          '{"data":['
          '{"name":"{\\"code\\":200,\\"data\\":[]}","author":"x"},'
          '{"name":"{{book.book_name}}","author":"y"},'
          '{"name":"斗破苍穹","author":"天蚕土豆"}'
          ']}';
      final items = parseGenericJson(body, source);
      expect(items.length, 1);
      expect(items.single.title, '斗破苍穹');
      expect(items.single.author, '天蚕土豆');

      expect(isPlausibleBookTitle('{"code":200}'), isFalse);
      expect(isPlausibleBookTitle('{{book.book_name}}'), isFalse);
      expect(isPlausibleBookTitle('斗破苍穹'), isTrue);
    });

    test('畸形 JSON 降级返回空，不抛异常', () {
      expect(parseGenericJson('<<<not json', source), isEmpty);
      expect(parseOpenLibraryJson('{}', source), isEmpty);
      expect(parseOpenLibraryJson('{"docs":"not-a-list"}', source), isEmpty);
    });
  });

  group('去重合并（TR-4.3）', () {
    test('同书名+作者多源合并为一条，来源累加、保留更全信息', () {
      const a = SearchResultItem(
        title: '三体',
        author: '刘慈欣',
        sourceIds: ['s1'],
        sourceNames: ['源一'],
      );
      const b = SearchResultItem(
        title: '三体',
        author: '刘慈欣',
        sourceIds: ['s2'],
        sourceNames: ['源二'],
        intro: '科幻',
      );
      const c = SearchResultItem(
        title: '三体',
        author: '别的作者',
        sourceIds: ['s3'],
        sourceNames: ['源三'],
      );
      final merged = dedupAndMergeSearchResults([a, b, c]);
      expect(merged.length, 2);
      final same = merged.firstWhere((m) => m.author == '刘慈欣');
      expect(same.sourceIds, containsAll(['s1', 's2']));
      expect(same.sourceNames, containsAll(['源一', '源二']));
      expect(same.intro, '科幻');
    });

    test('归一化忽略大小写、空格与标点', () {
      const a = SearchResultItem(
        title: 'The Three-Body',
        author: 'Liu, Cixin',
        sourceIds: ['s1'],
        sourceNames: ['A'],
      );
      const b = SearchResultItem(
        title: 'the three body',
        author: 'liu cixin',
        sourceIds: ['s2'],
        sourceNames: ['B'],
      );
      final merged = dedupAndMergeSearchResults([a, b]);
      expect(merged.length, 1);
      expect(merged.first.sourceNames.length, 2);
    });
  });

  group('搜索结果相关性排序', () {
    test('书名完全匹配排在最前，其余按包含/作者/无关降序', () {
      const unrelated = SearchResultItem(
        title: '完全无关的书',
        author: '某作者',
        sourceIds: ['s0'],
        sourceNames: ['源零'],
        hasContent: true,
      );
      const contains = SearchResultItem(
        title: '读三体有感',
        author: '某作者',
        sourceIds: ['s1'],
        sourceNames: ['源一'],
      );
      const exact = SearchResultItem(
        title: '三体',
        author: '刘慈欣',
        sourceIds: ['s2'],
        sourceNames: ['源二'],
      );
      const prefix = SearchResultItem(
        title: '三体全集',
        author: '刘慈欣',
        sourceIds: ['s3'],
        sourceNames: ['源三'],
      );
      const byAuthor = SearchResultItem(
        title: '球状闪电',
        author: '三体',
        sourceIds: ['s4'],
        sourceNames: ['源四'],
      );
      final ordered = orderSearchResultsByRelevance([
        unrelated,
        contains,
        exact,
        prefix,
        byAuthor,
      ], '三体');
      expect(ordered.map((e) => e.title).toList(), [
        '三体',
        '三体全集',
        '读三体有感',
        '球状闪电',
        '完全无关的书',
      ]);
    });

    test('同档内可直接加入书架的条目优先，且保持稳定', () {
      const meta = SearchResultItem(
        title: '三体',
        author: '甲',
        sourceIds: ['s1'],
        sourceNames: ['源一'],
      );
      const withDetail = SearchResultItem(
        title: '三体',
        author: '乙',
        sourceIds: ['s2'],
        sourceNames: ['源二'],
        detailUrl: 'https://example.com/book/1',
      );
      final ordered = orderSearchResultsByRelevance([meta, withDetail], '三体');
      expect(ordered.first.author, '乙');
      expect(ordered.last.author, '甲');
    });
  });

  group('失败源降级（TR-4.2）', () {
    test('非法地址源返回 error 不抛异常', () async {
      final service = BookSourceService();
      final bad = _httpSource(id: 'bad', name: '坏源', url: 'ftp://invalid');
      final result = await service.search(bad, '三体');
      expect(result.ok, isFalse);
      expect(result.error, isNotNull);
    });
  });

  group('书源地址规范化与规则源提示', () {
    test('补全缺失协议与协议相对地址', () {
      expect(normalizeSourceUrl('www.example.com'), 'https://www.example.com');
      expect(
        normalizeSourceUrl('//cdn.example.com/search'),
        'https://cdn.example.com/search',
      );
      expect(
        normalizeSourceUrl('http://a.example.com/s?q=1'),
        'http://a.example.com/s?q=1',
      );
      expect(
        normalizeSourceUrl('local://jingge/sample?q={keyword}'),
        'local://jingge/sample?q={keyword}',
      );
    });

    test('相对路径按 bookSourceUrl 解析', () {
      expect(
        normalizeSourceUrl('/search?q=1', base: 'https://www.example.com'),
        'https://www.example.com/search?q=1',
      );
      expect(
        normalizeSourceUrl('search?q=1', base: 'https://www.example.com'),
        'https://www.example.com/search?q=1',
      );
    });

    test('JS 规则书源返回明确提示且不发请求', () async {
      final js = _httpSource(id: 'js', name: 'JS源', url: '@js:java.ajax(url)');
      final result = await BookSourceService().search(js, '三体');
      expect(result.ok, isFalse);
      expect(result.error, contains('暂不支持'));
    });

    test('未展开的模板变量给出模板提示', () async {
      final tpl = _httpSource(
        id: 'tpl',
        name: '模板源',
        url: 'https://a.example.com/?q={{page}}',
      );
      final result = await BookSourceService().search(tpl, '三体');
      expect(result.ok, isFalse);
      expect(result.error, contains('模板变量'));
    });
  });

  group('HTTP 书源搜索诊断', () {
    final service = BookSourceService();

    test('缺少关键词占位符时验证与搜索都给出明确提示', () async {
      final source = _httpSource(
        id: 'nokey',
        name: '无占位符源',
        url: 'https://example.test/api/v1/export/abc',
      );
      final validation = await service.validate(source);
      expect(validation.ok, isFalse);
      expect(validation.message, contains('占位符'));

      final result = await service.search(source, '斗破苍穹');
      expect(result.ok, isFalse);
      expect(result.error, contains('占位符'));
    });
  });

  group('AppState.aggregatedSearch 聚合', () {
    late AppState state;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final dir = await Directory.systemTemp.createTemp('jingge_search');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => dir.path);
      final storage = await AppStorage.open();
      state = await AppState.load(storage);
    });

    tearDownAll(() async {
      await Hive.close();
    });

    test('禁用全部书源时不发起搜索，返回空结果', () async {
      for (final s in List<BookSource>.from(state.sources)) {
        await state.toggleSource(s.id, false);
      }
      final result = await state.aggregatedSearch('静阁');
      expect(result.items, isEmpty);
      expect(result.sourceErrors, isEmpty);
    });

    test('失败源不阻塞，错误进入 sourceErrors，不抛异常', () async {
      for (final s in List<BookSource>.from(state.sources)) {
        await state.toggleSource(s.id, false);
      }
      await state.addManualSource(
        name: '坏掉的源',
        url: 'ftp://invalid.example',
        type: BookSourceType.http,
      );
      final result = await state.aggregatedSearch('三体');
      expect(result.sourceErrors, isNotEmpty);
      expect(result.items, isEmpty);
    });
  });
}
