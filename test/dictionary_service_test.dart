import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jinggeyuedu/data/services/dictionary_service.dart';

void main() {
  group('本地词典 lookup（TR-7.1）', () {
    final service = DictionaryService();

    test('收录词返回非空释义', () {
      expect(service.lookup('时间'), isNotNull);
      expect(service.lookup('时间'), contains('度量'));
      expect(service.lookup('apple'), '苹果');
      expect(service.lookup('三体'), isNotNull);
    });

    test('未收录词返回 null，走在线分支', () {
      expect(service.lookup('完全不存在的词xyz123'), isNull);
      expect(service.has('完全不存在的词xyz123'), isFalse);
    });

    test('自动 trim 空白，但不做模糊匹配', () {
      expect(service.lookup('  时间  '), isNotNull);
      expect(service.lookup('时间'), service.lookup(' 时间 '));
    });

    test('空字符串返回 null', () {
      expect(service.lookup(''), isNull);
      expect(service.lookup('   '), isNull);
    });
  });

  group('在线翻译 translate（TR-7.2）', () {
    test('成功响应返回 translatedText', () async {
      final client = MockClient((request) async => http.Response(
            '{"responseData":{"translatedText":"hello world"}}',
            200,
          ));
      final service = DictionaryService(client: client);
      expect(await service.translate('你好世界'), 'hello world');
    });

    test('非 200 响应降级返回 null', () async {
      final client = MockClient((request) async => http.Response(
            '{"responseData":{"translatedText":"x"}}',
            500,
          ));
      final service = DictionaryService(client: client);
      expect(await service.translate('你好'), isNull);
    });

    test('畸形 JSON 降级返回 null，不抛异常', () async {
      final client = MockClient((request) async => http.Response(
            'this is not json <<<',
            200,
          ));
      final service = DictionaryService(client: client);
      expect(await service.translate('你好'), isNull);
    });

    test('responseData 缺失或为空降级返回 null', () async {
      final client = MockClient((request) async => http.Response(
            '{"responseData":{}}',
            200,
          ));
      final service = DictionaryService(client: client);
      expect(await service.translate('你好'), isNull);
    });

    test('客户端抛异常降级返回 null，不抛异常', () async {
      final client = MockClient((request) async {
        throw Exception('network down');
      });
      final service = DictionaryService(client: client);
      expect(await service.translate('你好'), isNull);
    });

    test('空文本直接返回 null，不发起请求', () async {
      var called = false;
      final client = MockClient((request) async {
        called = true;
        return http.Response('{}', 200);
      });
      final service = DictionaryService(client: client);
      expect(await service.translate('   '), isNull);
      expect(called, isFalse);
    });

    test('中文输入方向为 zh-CN|en-US，英文输入为 en|zh-CN', () async {
      Uri? captured;
      final client = MockClient((request) async {
        captured = request.url;
        return http.Response(
          '{"responseData":{"translatedText":"x"}}',
          200,
        );
      });
      final service = DictionaryService(client: client);

      await service.translate('你好');
      expect(captured.toString(), contains('langpair=zh-CN%7Cen-US'));

      await service.translate('hello');
      expect(captured.toString(), contains('langpair=en%7Czh-CN'));
    });
  });
}
