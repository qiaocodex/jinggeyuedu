import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jinggeyuedu/data/models/webdav_account.dart';
import 'package:jinggeyuedu/data/services/remote_book_service.dart';
import 'package:jinggeyuedu/data/services/webdav_service.dart';

const WebDavAccount _account = WebDavAccount(
  baseUrl: 'https://dav.example.com/dav/',
  username: 'u',
  password: 'p',
);

String _buildText(int chapters, {int paragraphs = 24}) {
  final buffer = StringBuffer();
  for (var i = 1; i <= chapters; i++) {
    buffer.writeln('第$i章 标题$i');
    for (var p = 0; p < paragraphs; p++) {
      buffer.writeln('这是第$i章的第$p段内容，用于验证远程分块索引与按章读取。');
    }
  }
  return buffer.toString();
}

WebDavService _serviceFor(List<int> bytes) {
  final client = MockClient((request) async {
    final range = request.headers['range'];
    if (range == null) {
      return http.Response.bytes(bytes, 200);
    }
    final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
    if (match == null) return http.Response('', 400);
    final start = int.parse(match.group(1)!);
    final endText = match.group(2)!;
    if (start >= bytes.length) return http.Response('', 416);
    final end =
        endText.isEmpty ? bytes.length - 1 : int.parse(endText);
    final sub = bytes.sublist(start, math.min(end + 1, bytes.length));
    return http.Response.bytes(Uint8List.fromList(sub), 206);
  });
  return WebDavService(account: _account, client: client);
}

void main() {
  group('远程 TXT 索引（UTF-8）', () {
    test('分块扫描得到全部章节，标题与正文正确', () async {
      final text = _buildText(4);
      final bytes = utf8.encode(text);
      final service = _serviceFor(bytes);

      final index = await RemoteTxtIndexer.build(
        service,
        '/dav/book.txt',
        bytes.length,
        chunkSize: 512,
      );

      expect(index.encoding, 'utf8');
      expect(index.chapters.length, 4);
      expect(index.chapters.map((c) => c.title), [
        '第1章 标题1',
        '第2章 标题2',
        '第3章 标题3',
        '第4章 标题4',
      ]);
      expect(index.charCount, text.length);

      final book = RemoteTxtBook(
        service: service,
        path: '/dav/book.txt',
        index: index,
      );
      final first = await book.readChapter(0);
      expect(first, startsWith('这是第1章的第0段内容'));
      expect(first, isNot(contains('第1章 标题1')));
      final last = await book.readChapter(3);
      expect(last, contains('这是第4章的第23段内容'));
      expect(last, isNot(contains('第3章')));
    });

    test('章节标题跨越分块边界时不丢失', () async {
      final text = _buildText(12, paragraphs: 6);
      final bytes = utf8.encode(text);
      // 目标：每块都可能在标题中间截断，依赖行边界 carry 拼接。
      final index = await RemoteTxtIndexer.build(
        _serviceFor(bytes),
        '/dav/book.txt',
        bytes.length,
        chunkSize: 97,
      );
      expect(index.chapters.length, 12);
      expect(index.chapters.last.title, '第12章 标题12');
    });
  });

  group('远程 TXT 索引（GBK）', () {
    test('识别 GBK 编码并按章解码', () async {
      final text = _buildText(3, paragraphs: 8);
      final bytes = gbk.encode(text);
      final service = _serviceFor(bytes);

      final index = await RemoteTxtIndexer.build(
        service,
        '/dav/book.txt',
        bytes.length,
        chunkSize: 256,
      );
      expect(index.encoding, 'gbk');
      expect(index.chapters.length, 3);

      final book = RemoteTxtBook(
        service: service,
        path: '/dav/book.txt',
        index: index,
      );
      final second = await book.readChapter(1);
      expect(second, contains('这是第2章的第0段内容'));
      expect(second, isNot(contains('第2章 标题2')));
    });
  });

  group('远程 TXT 无标题兜底', () {
    test('识别不到章节标题时按固定字节切分', () async {
      final text = '没有任何章节标题的纯文本。' * 400;
      final bytes = utf8.encode(text);
      final index = await RemoteTxtIndexer.build(
        _serviceFor(bytes),
        '/dav/plain.txt',
        bytes.length,
        chunkSize: 1024,
      );
      expect(index.chapters.length, greaterThan(1));
      expect(index.chapters.first.title, '第 1 节');
    });
  });
}
