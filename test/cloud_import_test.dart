import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:jinggeyuedu/data/models/webdav_account.dart';
import 'package:jinggeyuedu/data/services/app_storage.dart';
import 'package:jinggeyuedu/state/app_state.dart';

late HttpServer _server;
late List<int> _bookBytes;

String _listingXml() {
  return '''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop>
    <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/%E4%BA%91%E6%B5%B7.txt</d:href>
    <d:propstat><d:prop><d:resourcetype/>
    <d:getcontentlength>${_bookBytes.length}</d:getcontentlength></d:prop>
    <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
</d:multistatus>''';
}

String _fileXml() {
  return '''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/%E4%BA%91%E6%B5%B7.txt</d:href>
    <d:propstat><d:prop><d:resourcetype/>
    <d:getcontentlength>${_bookBytes.length}</d:getcontentlength></d:prop>
    <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
</d:multistatus>''';
}

Future<void> _handle(HttpRequest request) async {
  final response = request.response;
  if (request.method == 'PROPFIND') {
    response.statusCode = 207;
    response.headers.contentType =
        ContentType('application', 'xml', charset: 'utf-8');
    final depth = request.headers.value('depth') ?? '1';
    response.write(depth == '0' ? _fileXml() : _listingXml());
    await response.close();
    return;
  }
  if (request.method == 'GET') {
    var bytes = _bookBytes;
    final range = request.headers.value('range');
    if (range != null) {
      final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
      if (match != null) {
        final start = int.parse(match.group(1)!);
        final end = match.group(2)!.isEmpty
            ? _bookBytes.length - 1
            : int.parse(match.group(2)!);
        if (start < _bookBytes.length) {
          bytes = _bookBytes.sublist(
            start,
            math.min(end + 1, _bookBytes.length),
          );
        } else {
          bytes = const <int>[];
        }
        response.statusCode = 206;
      }
    }
    response.contentLength = bytes.length;
    response.add(bytes);
    await response.close();
    return;
  }
  response.statusCode = 405;
  await response.close();
}

void main() {
  late AppStorage storage;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // 关闭测试框架的 HttpClient 拦截，连接本机 WebDAV 测试服务器。
    HttpOverrides.global = null;
    final dir = await Directory.systemTemp.createTemp('jingge_cloud');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => dir.path);

    final text = StringBuffer()
      ..writeln('第一章 云起')
      ..writeln('云海翻涌，山风自北而来。' * 20)
      ..writeln('第二章 归途')
      ..writeln('归途漫长，灯火在远处。' * 20)
      ..writeln('第三章 月落')
      ..writeln('月落之后，故事仍在继续。' * 20);
    _bookBytes = utf8.encode(text.toString());

    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    unawaited(
      () async {
        await for (final request in _server) {
          await _handle(request);
        }
      }(),
    );

    storage = await AppStorage.open();
  });

  tearDownAll(() async {
    await _server.close(force: true);
    await Hive.close();
  });

  test('云盘 TXT：列目录 → 导入 → 按章 Range 读取 → 重建实例后仍可读', () async {
    final state = await AppState.load(storage);
    final account = WebDavAccount(
      baseUrl: 'http://127.0.0.1:${_server.port}/dav/',
      username: 'reader',
      password: 'secret',
    );
    await state.saveWebDavAccount(account);
    expect(state.hasWebDavAccount, isTrue);

    final entries = await state.listCloudDirectory('');
    final file = entries.firstWhere((entry) => entry.name == '云海.txt');
    expect(file.isReadableBook, isTrue);
    expect(file.size, _bookBytes.length);

    final book = await state.importCloudBook(
      path: file.path,
      name: file.name,
      size: file.size!,
    );
    expect(book.origin, 'cloud');
    expect(book.isCloudTxt, isTrue);
    expect(book.totalChapters, 3);
    expect(book.remotePath, file.path);

    final titles = await state.chapterTitles(book.id);
    expect(titles, ['第一章 云起', '第二章 归途', '第三章 月落']);

    final secondChapter = await state.streamChapter(book.id, 1).join();
    expect(secondChapter, contains('归途漫长'));
    expect(secondChapter, isNot(contains('第二章 归途')));
    expect(secondChapter, isNot(contains('第一章')));

    // 重建 AppState，验证章节索引已持久化且仍能从云端按章读取。
    final storage2 = await AppStorage.open();
    final restored = await AppState.load(storage2);
    final pending = await restored.chapterTitles(book.id);
    expect(pending.length, 3);
    final third = await restored.streamChapter(book.id, 2).join();
    expect(third, contains('故事仍在继续'));
  });
}
