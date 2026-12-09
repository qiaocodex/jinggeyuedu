import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../models/webdav_account.dart';

/// WebDAV 客户端异常：message 已转换为可直接展示给用户的中文提示。
class WebDavException implements Exception {
  const WebDavException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class WebDavProbeResult {
  const WebDavProbeResult({
    required this.ok,
    required this.message,
    this.latencyMs,
    this.statusCode,
  });

  final bool ok;
  final String message;
  final int? latencyMs;
  final int? statusCode;
}

class WebDavEntry {
  const WebDavEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    this.size,
    this.lastModified,
  });

  final String name;

  /// 服务端绝对路径（已解码），如 `/dav/books/三体.txt`。
  final String path;
  final bool isDirectory;
  final int? size;
  final DateTime? lastModified;

  String get extension {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  bool get isReadableBook => extension == 'txt' || extension == 'epub';

  String get sizeLabel {
    final bytes = size;
    if (bytes == null || bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

/// 极简 WebDAV 客户端：PROPFIND 列目录 + Range GET 分块读取。
/// 仅依赖 `http` 与 `xml`，可通过注入 [http.Client] 做协议层单测。
class WebDavService {
  WebDavService({
    required this.account,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  final WebDavAccount account;
  final Duration timeout;
  final http.Client _client;
  final bool _ownsClient;

  static const String _propfindBody =
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:propfind xmlns:d="DAV:"><d:prop>'
      '<d:resourcetype/><d:getcontentlength/><d:getlastmodified/>'
      '<d:displayname/><d:getcontenttype/>'
      '</d:prop></d:propfind>';

  Map<String, String> get _authHeaders {
    final token = base64Encode(
      utf8.encode('${account.username}:${account.password}'),
    );
    return {
      'Authorization': 'Basic $token',
      'User-Agent': 'JinggeReader/2.0 (WebDAV)',
      'Accept': '*/*',
    };
  }

  /// 把服务端路径解析为完整 URI。`path` 可为空（账号根目录）。
  /// 绝对路径若未包含账号根前缀（如只填了 `/books`），会拼到根路径之后。
  Uri resolve(String path) {
    final base = Uri.parse(account.normalizedBaseUrl);
    final value = path.trim();
    if (value.isEmpty) return base;
    if (value.startsWith('/')) {
      final basePath = base.path.isEmpty ? '/' : base.path;
      final rootPrefix =
          basePath.endsWith('/') ? basePath : '$basePath/';
      final resolvedPath = rootPrefix == '/' ||
              value == rootPrefix ||
              value.startsWith(rootPrefix)
          ? value
          : '$rootPrefix${value.substring(1)}';
      return Uri(
        scheme: base.scheme,
        userInfo: base.userInfo.isEmpty ? null : base.userInfo,
        host: base.host,
        port: base.hasPort ? base.port : null,
        path: resolvedPath,
      );
    }
    return base.resolve(value);
  }

  Uri get rootUri {
    final root = account.rootPath.trim();
    if (root.isEmpty || root == '/') {
      return Uri.parse(account.normalizedBaseUrl);
    }
    return resolve(root);
  }

  /// 目录 PROPFIND 统一带结尾斜杠，避免部分服务器 301 重定向。
  Uri _asCollectionUri(Uri uri) {
    if (uri.path.endsWith('/')) return uri;
    return uri.replace(path: '${uri.path}/');
  }

  /// 探测账号是否可用（PROPFIND Depth: 0，请求服务根地址）。
  Future<WebDavProbeResult> probe() async {
    final stopwatch = Stopwatch()..start();
    try {
      final request = http.Request(
        'PROPFIND',
        Uri.parse(account.normalizedBaseUrl),
      )
        ..headers.addAll(_authHeaders)
        ..headers['Depth'] = '0'
        ..body = _propfindBody;
      final response = await _send(request);
      stopwatch.stop();
      if (response.statusCode == 207 || response.statusCode == 200) {
        return WebDavProbeResult(
          ok: true,
          latencyMs: stopwatch.elapsedMilliseconds,
          statusCode: response.statusCode,
          message: '连接成功（HTTP ${response.statusCode}）',
        );
      }
      return WebDavProbeResult(
        ok: false,
        latencyMs: stopwatch.elapsedMilliseconds,
        statusCode: response.statusCode,
        message: _statusMessage(response.statusCode),
      );
    } on WebDavException catch (error) {
      stopwatch.stop();
      return WebDavProbeResult(
        ok: false,
        latencyMs: stopwatch.elapsedMilliseconds,
        statusCode: error.statusCode,
        message: error.message,
      );
    }
  }

  /// 列出目录（Depth: 1），返回按「目录优先、名称升序」排序的条目。
  Future<List<WebDavEntry>> list(String path) async {
    final uri = _asCollectionUri(resolve(path));
    final request = http.Request('PROPFIND', uri)
      ..headers.addAll(_authHeaders)
      ..headers['Depth'] = '1'
      ..body = _propfindBody;
    final response = await _send(request);
    if (response.statusCode != 207 && response.statusCode != 200) {
      throw WebDavException(
        _statusMessage(response.statusCode),
        statusCode: response.statusCode,
      );
    }
    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    final folderPath = _decodeHref(uri.path);
    final entries = _parseMultiStatus(text)
        .where((entry) => !_samePath(entry.path, folderPath))
        .toList();
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  /// 读取文件全部内容，或指定闭区间 `[start, end]` 的字节。
  Future<Uint8List> getBytes(String path, {int? start, int? end}) async {
    final request = http.Request('GET', resolve(path))
      ..headers.addAll(_authHeaders);
    if (start != null) {
      request.headers['Range'] = end == null
          ? 'bytes=$start-'
          : 'bytes=$start-$end';
    }
    final response = await _send(request);
    if (response.statusCode == 200 && start != null) {
      // 部分服务器忽略 Range，返回整文件；这里本地切片保证语义一致。
      final bytes = response.bodyBytes;
      if (start >= bytes.length) return Uint8List(0);
      final endIndex =
          end == null ? bytes.length : (end + 1).clamp(0, bytes.length);
      return Uint8List.sublistView(bytes, start, endIndex);
    }
    if (response.statusCode != 200 && response.statusCode != 206) {
      throw WebDavException(
        _statusMessage(response.statusCode),
        statusCode: response.statusCode,
      );
    }
    return response.bodyBytes;
  }

  /// 单个文件的元信息（大小）。
  Future<WebDavEntry?> stat(String path) async {
    final request = http.Request('PROPFIND', resolve(path))
      ..headers.addAll(_authHeaders)
      ..headers['Depth'] = '0'
      ..body = _propfindBody;
    final response = await _send(request);
    if (response.statusCode != 207 && response.statusCode != 200) {
      return null;
    }
    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    final entries = _parseMultiStatus(text);
    return entries.isEmpty ? null : entries.first;
  }

  void close() {
    if (_ownsClient) _client.close();
  }

  Future<http.Response> _send(http.Request request) async {
    try {
      final streamed = await _client.send(request).timeout(timeout);
      return await http.Response.fromStream(streamed);
    } on TimeoutException {
      throw const WebDavException('连接超时，请检查网络或云盘地址');
    } on WebDavException {
      rethrow;
    } catch (error) {
      final text = error.toString();
      throw WebDavException(
        '无法连接云盘：${text.length > 120 ? '${text.substring(0, 120)}…' : text}',
      );
    }
  }

  List<WebDavEntry> _parseMultiStatus(String xmlText) {
    final XmlDocument document;
    try {
      document = XmlDocument.parse(xmlText);
    } catch (_) {
      throw const WebDavException('云盘返回的目录格式无法解析（不是有效的 WebDAV 响应）');
    }
    final result = <WebDavEntry>[];
    for (final response in document.descendants.whereType<XmlElement>()) {
      if (response.name.local != 'response') continue;
      final hrefElement = _first(response, 'href');
      if (hrefElement == null) continue;
      final href = hrefElement.innerText.trim();
      if (href.isEmpty) continue;

      final prop = _first(response, 'prop');
      final resourceType = prop == null ? null : _first(prop, 'resourcetype');
      final isDirectory = resourceType != null &&
          resourceType.descendants.whereType<XmlElement>().any(
                (element) => element.name.local == 'collection',
              );

      final lengthText = prop == null ? null : _first(prop, 'getcontentlength');
      final modifiedText = prop == null ? null : _first(prop, 'getlastmodified');
      final displayName = prop == null ? null : _first(prop, 'displayname');

      final decodedPath = isDirectory
          ? _stripTrailingSlash(_decodeHref(href))
          : _decodeHref(href);
      final segments =
          decodedPath.split('/').where((segment) => segment.isNotEmpty).toList();
      final fallbackName =
          segments.isEmpty ? decodedPath : segments.last;
      final name = (displayName?.innerText.trim().isNotEmpty ?? false)
          ? displayName!.innerText.trim()
          : fallbackName;

      result.add(
        WebDavEntry(
          name: name,
          path: decodedPath,
          isDirectory: isDirectory,
          size: lengthText == null ? null : int.tryParse(lengthText.innerText.trim()),
          lastModified: modifiedText == null
              ? null
              : DateTime.tryParse(modifiedText.innerText.trim()),
        ),
      );
    }
    return result;
  }

  XmlElement? _first(XmlElement parent, String localName) {
    for (final element in parent.descendants.whereType<XmlElement>()) {
      if (element.name.local == localName) return element;
    }
    return null;
  }

  String _decodeHref(String href) {
    try {
      return Uri.decodeFull(href);
    } catch (_) {
      return href;
    }
  }

  String _stripTrailingSlash(String path) {
    var value = path;
    while (value.length > 1 && value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  bool _samePath(String a, String b) {
    String norm(String value) {
      var result = value;
      while (result.length > 1 && result.endsWith('/')) {
        result = result.substring(0, result.length - 1);
      }
      return result;
    }

    return norm(a) == norm(b);
  }

  String _statusMessage(int status) {
    switch (status) {
      case 401:
        return '认证失败：请检查账号与「应用密码」（坚果云需使用应用密码）';
      case 403:
        return '没有访问权限（HTTP 403）';
      case 404:
        return '目录不存在（HTTP 404），请检查云盘地址或路径';
      case 405:
        return '该地址不支持 WebDAV（HTTP 405）';
      default:
        return '云盘返回 HTTP $status';
    }
  }
}
