import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jinggeyuedu/data/models/webdav_account.dart';
import 'package:jinggeyuedu/data/services/webdav_service.dart';

const WebDavAccount _account = WebDavAccount(
  baseUrl: 'https://dav.jianguoyun.com/dav/',
  username: 'reader@example.com',
  password: 'app-password',
  rootPath: '/books',
);

const String _multiStatus = '''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/books/</d:href>
    <d:propstat>
      <d:prop>
        <d:resourcetype><d:collection/></d:resourcetype>
        <d:displayname>books</d:displayname>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/books/%E5%8F%A4%E5%85%B8/</d:href>
    <d:propstat>
      <d:prop>
        <d:resourcetype><d:collection/></d:resourcetype>
        <d:displayname>古典</d:displayname>
      </d:prop>
    </d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/books/%E4%B8%89%E4%BD%93.txt</d:href>
    <d:propstat>
      <d:prop>
        <d:resourcetype/>
        <d:getcontentlength>123456</d:getcontentlength>
        <d:getlastmodified>Mon, 01 Dec 2025 10:00:00 GMT</d:getlastmodified>
      </d:prop>
    </d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/books/cover.jpg</d:href>
    <d:propstat>
      <d:prop>
        <d:resourcetype/>
        <d:getcontentlength>2048</d:getcontentlength>
      </d:prop>
    </d:propstat>
  </d:response>
</d:multistatus>''';

void main() {
  group('WebDavService PROPFIND', () {
    test('相对根路径会拼接到账号根路径之后', () {
      final service = WebDavService(account: _account);
      expect(
        service.resolve('/books').toString(),
        'https://dav.jianguoyun.com/dav/books',
      );
      expect(
        service.resolve('/dav/books').toString(),
        'https://dav.jianguoyun.com/dav/books',
      );
    });

    test('解析目录条目：解码中文、区分目录、读取大小并按目录优先排序', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return http.Response.bytes(
          utf8.encode(_multiStatus),
          207,
          headers: {'content-type': 'application/xml; charset=utf-8'},
        );
      });
      final service = WebDavService(account: _account, client: client);

      final entries = await service.list('/dav/books');

      expect(captured.method, 'PROPFIND');
      expect(captured.headers['depth'], '1');
      final auth = captured.headers['authorization'] ?? '';
      expect(auth, startsWith('Basic '));
      expect(
        utf8.decode(base64Decode(auth.substring(6))),
        'reader@example.com:app-password',
      );

      expect(entries.length, 3, reason: '应排除目录自身');
      expect(entries.first.isDirectory, isTrue);
      expect(entries.first.name, '古典');
      expect(entries.first.path, '/dav/books/古典');

      final txt = entries.firstWhere((entry) => entry.name == '三体.txt');
      expect(txt.isDirectory, isFalse);
      expect(txt.size, 123456);
      expect(txt.isReadableBook, isTrue);
      expect(txt.path, '/dav/books/三体.txt');

      final image = entries.firstWhere((entry) => entry.name == 'cover.jpg');
      expect(image.isReadableBook, isFalse);
    });

    test('认证失败返回可读提示', () async {
      final client = MockClient((request) async => http.Response('', 401));
      final service = WebDavService(account: _account, client: client);
      final probe = await service.probe();
      expect(probe.ok, isFalse);
      expect(probe.statusCode, 401);
      expect(probe.message, contains('应用密码'));
    });
  });

  group('WebDavService Range GET', () {
    test('发送 Range 头并返回 206 字节', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return http.Response.bytes(
          Uint8List.fromList(List<int>.generate(10, (i) => i)),
          206,
        );
      });
      final service = WebDavService(account: _account, client: client);
      final bytes = await service.getBytes(
        '/dav/books/三体.txt',
        start: 100,
        end: 109,
      );
      expect(captured.headers['range'], 'bytes=100-109');
      expect(captured.url.path, '/dav/books/%E4%B8%89%E4%BD%93.txt');
      expect(captured.url.pathSegments.last, '三体.txt');
      expect(bytes.length, 10);
    });

    test('非 200/206 抛出 WebDavException', () async {
      final client = MockClient((request) async => http.Response('', 404));
      final service = WebDavService(account: _account, client: client);
      expect(
        () => service.getBytes('/dav/books/missing.txt'),
        throwsA(
          isA<WebDavException>().having(
            (error) => error.statusCode,
            'statusCode',
            404,
          ),
        ),
      );
    });
  });
}
