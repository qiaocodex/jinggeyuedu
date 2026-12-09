import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jinggeyuedu/data/models/book_source.dart';
import 'package:jinggeyuedu/data/services/app_storage.dart';
import 'package:jinggeyuedu/data/services/book_source_service.dart';
import 'package:jinggeyuedu/data/services/legado_engine.dart';
import 'package:jinggeyuedu/state/app_state.dart';

const String _searchHtml = '''
<html><body>
<div class="book-list">
  <li class="book-item">
    <h3><a href="/book/1">三体</a></h3>
    <span class="author">刘慈欣</span>
    <p class="intro">科幻经典</p>
    <img class="cover" src="/img/1.jpg"/>
  </li>
  <li class="book-item">
    <h3><a href="/book/2">沙丘</a></h3>
    <span class="author">弗兰克</span>
    <p class="intro">太空史诗</p>
  </li>
</div>
</body></html>''';

const String _detailHtml = '''
<html><body>
<h1 class="detail-title">三体</h1>
<span class="detail-author">刘慈欣</span>
<a class="toc-link" href="/toc/1">目录</a>
</body></html>''';

const String _tocHtml = '''
<html><body>
<ul class="chapter-list">
  <li><a href="/chapter/1">第一章 科学边界</a></li>
  <li><a href="/chapter/2">第二章 台球</a></li>
</ul>
</body></html>''';

const String _chapter1 = '''
<html><body><div id="content">第一段<br>第二段<br>第三段</div></body></html>''';

const String _chapter2 = '''
<html><body><div id="content">台球桌旁<br>汪淼抬头</div></body></html>''';

/// 以下四段 HTML 按笔趣阁365（www.biquge365.net）的真实结构裁剪而来，
/// 用于验证内置非 JS 书源的规则是否匹配。
const String _biqugeSearchHtml = '''
<html><body>
<ul class="search">
  <li class="fen"><span class="lei">类别</span><span class="name">书名</span></li>
  <li><span class="lei">[玄幻魔法]</span><span class="name"><a href="/book/1/" title="斗破苍穹">斗破苍穹</a></span><span class="zuo"><a href="/author/a">天蚕土豆</a></span></li>
  <li><span class="lei">[其他类型]</span><span class="name"><a href="/book/2/">斗破苍穹外传</a></span><span class="zuo"><a href="/author/b">某作者</a></span></li>
</ul>
</body></html>''';

const String _biqugeDetailHtml = '''
<html><body>
<div class="right_border">
  <h1>斗破苍穹</h1>
  <div class="xiangqing">
    <div class="xinxi">
      <span class="x1">作者：<a href="/author/a">天蚕土豆</a></span>
      <span class="x1">类型：玄幻魔法</span>
      <div class="x3">简介：这里是简介。</div>
    </div>
    <div class="gongneng">
      <span><a href="/newbook/1/">全部章节目录</a></span>
      <span><a href="javascript:void(0)">加入书架</a></span>
    </div>
  </div>
</div>
<div class="right_border">
  <h2>最新章节</h2>
  <ul class="newchapter"><li><a href="/chapter/1/1.html">第一章</a></li></ul>
</div>
</body></html>''';

const String _biqugeTocHtml = '''
<html><body>
<div class="border">
  <h2>全部章节</h2>
  <ul class="info">
    <li><a href="/chapter/1/1.html" title="第一章 陨落的天才">第一章 陨落的天才</a></li>
    <li><a href="/chapter/1/2.html" title="第二章 斗气大陆">第二章 斗气大陆</a></li>
  </ul>
</div>
</body></html>''';

const String _biqugeChapterHtml = '''
<html><body>
<div id="txt" class="txt">“斗之力，三段！”&lt;/P&gt;<br/>&nbsp;&nbsp;&nbsp;&nbsp;望着测验魔石碑，少年面无表情。&lt;/P&gt;<br/></div>
</body></html>''';

Map<String, dynamic> _legadoJson({String searchUrl = '/search?q={{key}}'}) {
  return {
    'bookSourceName': '测试规则源',
    'bookSourceUrl': 'https://src.example.com',
    'bookSourceGroup': '测试',
    'searchUrl': searchUrl,
    'ruleSearch': {
      'bookList': 'class.book-list@tag.li',
      'name': 'tag.h3@tag.a@text',
      'author': 'class.author@text',
      'intro': 'class.intro@text',
      'bookUrl': 'tag.h3@tag.a@href',
      'coverUrl': 'class.cover@src',
    },
    'ruleBookInfo': {
      'name': 'class.detail-title@text',
      'author': 'class.detail-author@text',
      'tocUrl': 'class.toc-link@href',
    },
    'ruleToc': {
      'chapterList': 'class.chapter-list@tag.li',
      'chapterName': 'tag.a@text',
      'chapterUrl': 'tag.a@href',
    },
    'ruleContent': {'content': 'id.content@html'},
  };
}

LegadoRuleSource _sourceFrom(Map<String, dynamic> json) {
  return LegadoRuleSource(
    id: 'src-1',
    name: '测试规则源',
    raw: json,
  );
}

http.Response? _siteResponse(http.Request request) {
  http.Response html(String body) =>
      http.Response.bytes(utf8.encode(body), 200);
  final path = request.url.path;
  if (path == '/search') return html(_searchHtml);
  if (path == '/book/1') return html(_detailHtml);
  if (path == '/toc/1') return html(_tocHtml);
  if (path == '/chapter/1') return html(_chapter1);
  if (path == '/chapter/2') return html(_chapter2);
  return null;
}

MockClient _siteClient() {
  return MockClient((request) async {
    return _siteResponse(request) ?? http.Response('not found', 404);
  });
}

void main() {
  group('Legado 非 JS 书源搜索', () {
    test('解析 HTML 搜索结果并补全详情/封面地址', () async {
      final engine = LegadoEngine(client: _siteClient());
      final outcome = await engine.search(_sourceFrom(_legadoJson()), '三体');
      expect(outcome.ok, isTrue);
      expect(outcome.items.length, 2);
      final first = outcome.items.first;
      expect(first.title, '三体');
      expect(first.author, '刘慈欣');
      expect(first.intro, '科幻经典');
      expect(first.detailUrl, 'https://src.example.com/book/1');
      expect(first.coverUrl, 'https://src.example.com/img/1.jpg');
      expect(outcome.items[1].coverUrl, isNull);
    });

    test('JSONPath 搜索结果', () async {
      final client = MockClient((request) async {
        return http.Response.bytes(
          utf8.encode(
            '{"data":[{"title":"三体","author":"刘慈欣","url":"/book/1"}]}',
          ),
          200,
        );
      });
      final json = _legadoJson(searchUrl: 'https://api.example.com/search?q={{key}}');
      (json['ruleSearch'] as Map)['bookList'] = r'$.data[*]';
      (json['ruleSearch'] as Map)['name'] = r'$.title';
      (json['ruleSearch'] as Map)['author'] = r'$.author';
      (json['ruleSearch'] as Map)['bookUrl'] = r'$.url';
      final outcome =
          await LegadoEngine(client: client).search(_sourceFrom(json), '三体');
      expect(outcome.ok, isTrue);
      expect(outcome.items.single.title, '三体');
      expect(outcome.items.single.detailUrl, 'https://api.example.com/book/1');
    });

    test('JS 规则明确提示不支持', () async {
      final json = _legadoJson(searchUrl: '@js:java.ajax(url)');
      final outcome =
          await LegadoEngine(client: _siteClient()).search(_sourceFrom(json), '三体');
      expect(outcome.ok, isFalse);
      expect(outcome.error, contains('JavaScript'));
    });
  });

  group('Legado 抓取整本书', () {
    test('详情 → 目录 → 逐章正文', () async {
      final engine = LegadoEngine(client: _siteClient());
      final parsed = await engine.fetchBook(
        _sourceFrom(_legadoJson()),
        'https://src.example.com/book/1',
      );
      expect(parsed.title, '三体');
      expect(parsed.author, '刘慈欣');
      expect(parsed.chapters.length, 2);
      expect(parsed.chapters[0].title, '第一章 科学边界');
      expect(parsed.chapters[0].content, '第一段\n第二段\n第三段');
      expect(parsed.chapters[1].content, contains('台球桌旁'));
    });

    test('按需模式：只抓目录，正文在 fetchChapter 时才请求', () async {
      final requested = <String>[];
      final client = MockClient((request) async {
        requested.add(request.url.toString());
        return _siteResponse(request) ?? http.Response('', 404);
      });
      final engine = LegadoEngine(client: client);
      final source = _sourceFrom(_legadoJson());
      final outline = await engine.fetchOutline(
        source,
        'https://src.example.com/book/1',
      );
      expect(outline.chapters.length, 2);
      expect(outline.chapters[0].title, '第一章 科学边界');
      // 入架阶段只请求详情 + 目录，不请求任何正文。
      expect(requested.length, 2);
      expect(requested.any((url) => url.contains('/chapter/')), isFalse);

      final content = await engine.fetchChapter(
        source,
        outline.chapters[0].url,
      );
      expect(content, '第一段\n第二段\n第三段');
      expect(requested.any((url) => url.contains('/chapter/1')), isTrue);
    });
  });

  group('Legado 兼容性增强', () {
    test('解析 header 字段（JSON 对象与多行文本）', () {
      final json = _legadoJson();
      json['header'] =
          '{"Referer":"https://src.example.com/","User-Agent":"UA-json"}';
      expect(_sourceFrom(json).headers['Referer'], 'https://src.example.com/');
      expect(_sourceFrom(json).headers['User-Agent'], 'UA-json');

      final multiline = _legadoJson();
      multiline['header'] = 'Referer: https://src.example.com/\nUser-Agent: UA-text';
      expect(_sourceFrom(multiline).headers['User-Agent'], 'UA-text');
      expect(
        _sourceFrom(multiline).headers['Referer'],
        'https://src.example.com/',
      );
    });

    test('只有非必需规则含 JS 时不再误判整源不可用', () {
      final json = _legadoJson();
      (json['ruleSearch'] as Map)['intro'] = '@js:java.ajax(url)';
      final rule = _sourceFrom(json);
      expect(rule.unsupportedReason, isNull);

      final tocJs = _legadoJson();
      (tocJs['ruleToc'] as Map)['chapterList'] = '@js:java.ajax(url)';
      expect(_sourceFrom(tocJs).unsupportedReason, isNull);
      expect(_sourceFrom(tocJs).fetchUnsupportedReason, isNotNull);
    });

    test('支持 css: 选择器写法', () async {
      final json = _legadoJson();
      (json['ruleSearch'] as Map)['bookList'] = 'css:.book-list li.book-item';
      final outcome =
          await LegadoEngine(client: _siteClient()).search(_sourceFrom(json), '三体');
      expect(outcome.ok, isTrue);
      expect(outcome.items.length, 2);
    });

    test('内置非 JS 书源可完成搜索与正文抓取', () async {
      final source = buildCuratedSources().first;
      final rules = legadoRuleSourceOf(source)!;
      expect(rules.unsupportedReason, isNull);
      expect(rules.fetchUnsupportedReason, isNull);

      http.Request? lastRequest;
      final client = MockClient((request) async {
        lastRequest = request;
        final path = request.url.path;
        if (path == '/s.php') {
          return http.Response.bytes(utf8.encode(_biqugeSearchHtml), 200);
        }
        if (path == '/book/1/') {
          return http.Response.bytes(utf8.encode(_biqugeDetailHtml), 200);
        }
        if (path == '/newbook/1/') {
          return http.Response.bytes(utf8.encode(_biqugeTocHtml), 200);
        }
        if (path == '/chapter/1/1.html') {
          return http.Response.bytes(utf8.encode(_biqugeChapterHtml), 200);
        }
        return http.Response('not found', 404);
      });

      final engine = LegadoEngine(client: client);
      final outcome = await engine.search(rules, '斗破苍穹');
      expect(outcome.ok, isTrue);
      expect(outcome.items.length, 2);
      expect(outcome.items.first.title, '斗破苍穹');
      expect(outcome.items.first.author, '天蚕土豆');
      expect(
        outcome.items.first.detailUrl,
        'https://www.biquge365.net/book/1/',
      );
      expect(lastRequest!.method, 'POST');
      expect(lastRequest!.body, contains('s=%E6%96%97%E7%A0%B4'));
      expect(lastRequest!.headers['User-Agent'], contains('Chrome'));

      final book = await engine.fetchBook(
        rules,
        outcome.items.first.detailUrl!,
      );
      expect(book.title, '斗破苍穹');
      expect(book.author, '天蚕土豆');
      expect(book.chapters.length, 2);
      expect(book.chapters.first.title, '第一章 陨落的天才');
      expect(book.chapters.first.content, contains('斗之力，三段！'));
      expect(book.chapters.first.content, contains('\n'));
      expect(book.chapters.first.content, isNot(contains('</P>')));
    });
  });

  group('Legado 书源导入（3C）', () {
    late AppState state;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final dir = await Directory.systemTemp.createTemp('jingge_legado');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => dir.path);
      final storage = await AppStorage.open();
      state = await AppState.load(storage);
    });

    tearDownAll(() async {
      await Hive.close();
    });

    test('原样保存 Legado JSON 并标记为规则源', () async {
      final summary = await state.importSources(jsonEncode(_legadoJson()));
      expect(summary.added, 1);

      final source = state.sources.firstWhere((s) => s.name == '测试规则源');
      expect(source.type, BookSourceType.legado);
      expect(source.isLegado, isTrue);
      expect(source.url, 'https://src.example.com/search?q={{key}}');
      expect(source.rulesJson, isNotNull);

      final rule = legadoRuleSourceOf(source);
      expect(rule, isNotNull);
      expect(rule!.searchBookList, 'class.book-list@tag.li');
    });

    test('重复导入会跳过', () async {
      final summary = await state.importSources(jsonEncode(_legadoJson()));
      expect(summary.added, 0);
      expect(summary.skipped, 1);
    });

    test('JS 规则源导入后自动停用，避免每次搜索重复报错', () async {
      final json = _legadoJson(searchUrl: '@js:java.ajax(url)');
      json['bookSourceName'] = 'JS 规则源';
      final summary = await state.importSources(jsonEncode(json));
      expect(summary.added, 1);
      final source = state.sources.firstWhere((s) => s.name == 'JS 规则源');
      expect(source.enabled, isFalse);
      expect(source.status, SourceStatus.failed);
      expect(source.message, contains('JavaScript'));
    });

    test('批量删除书源返回实际删除数量', () async {
      final before = state.sources.length;
      final ids = state.sources.take(2).map((s) => s.id).toList();
      final removed = await state.deleteSources(ids);
      expect(removed, 2);
      expect(state.sources.length, before - 2);
      expect(await state.deleteSources(const []), 0);
    });

    test('全部删除后可以恢复内置书源', () async {
      await state.deleteSources(state.sources.map((s) => s.id));
      expect(state.sources, isEmpty);
      final added = await state.restoreBuiltinSources();
      expect(added, 1);
      expect(state.sources.single.id, builtinCuratedSourceId);
    });
  });
}
