import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fast_gbk/fast_gbk.dart';

import '../../core/utils/chapter_splitter.dart';
import 'webdav_service.dart';

/// 远程 TXT 中某一章的定位：标题 + 起始字节偏移。
class RemoteChapterRef {
  const RemoteChapterRef({required this.title, required this.start});

  final String title;
  final int start;

  Map<String, dynamic> toJson() => {'t': title, 's': start};

  factory RemoteChapterRef.fromJson(Map<String, dynamic> json) {
    return RemoteChapterRef(
      title: json['t'] as String? ?? '未命名章节',
      start: (json['s'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 远程 TXT 的章节索引：只记录每章起始字节，正文按需 Range 拉取。
class RemoteTxtIndex {
  const RemoteTxtIndex({
    required this.encoding,
    required this.size,
    required this.charCount,
    required this.chapters,
  });

  final String encoding;
  final int size;
  final int charCount;
  final List<RemoteChapterRef> chapters;

  Map<String, dynamic> toJson() {
    return {
      'encoding': encoding,
      'size': size,
      'charCount': charCount,
      'chapters': chapters.map((chapter) => chapter.toJson()).toList(),
    };
  }

  factory RemoteTxtIndex.fromJson(Map<String, dynamic> json) {
    final rawChapters = json['chapters'];
    return RemoteTxtIndex(
      encoding: json['encoding'] as String? ?? 'utf8',
      size: (json['size'] as num?)?.toInt() ?? 0,
      charCount: (json['charCount'] as num?)?.toInt() ?? 0,
      chapters: rawChapters is List
          ? rawChapters
              .whereType<Map>()
              .map(
                (item) => RemoteChapterRef.fromJson(
                  item.map((key, value) => MapEntry(key.toString(), value)),
                ),
              )
              .toList()
          : const <RemoteChapterRef>[],
    );
  }
}

/// 扫描远程 TXT 并增量构建章节索引。只按顺序 Range 下载分块，
/// 不把整本书读进内存。
class RemoteTxtIndexer {
  const RemoteTxtIndexer._();

  static const int defaultChunkSize = 256 * 1024;

  static Future<RemoteTxtIndex> build(
    WebDavService service,
    String path,
    int size, {
    int chunkSize = defaultChunkSize,
    void Function(double progress)? onProgress,
  }) async {
    if (size <= 0) {
      throw const FormatException('云端文件为空，无法导入。');
    }
    final headLength = math.min(size, 4096);
    final head = await service.getBytes(path, start: 0, end: headLength - 1);
    final encoding = _detectEncoding(head);

    final chapters = <RemoteChapterRef>[];
    var charCount = 0;
    var carry = Uint8List(0);
    var offset = 0;
    while (offset < size) {
      final end = math.min(offset + chunkSize, size);
      final chunk = await service.getBytes(path, start: offset, end: end - 1);
      final carryLength = carry.length;
      final combined = Uint8List(carryLength + chunk.length)
        ..setAll(0, carry)
        ..setAll(carryLength, chunk);
      // 只解码完整字符，截断的多字节尾巴保留为原始字节，避免偏移漂移。
      final completeLength = _completePrefixLength(combined, encoding);
      final completeBytes = completeLength == combined.length
          ? combined
          : Uint8List.sublistView(combined, 0, completeLength);
      final trailingRaw = completeLength == combined.length
          ? Uint8List(0)
          : Uint8List.fromList(combined.sublist(completeLength));
      final text = _decode(completeBytes, encoding);

      String stable;
      Uint8List nextCarry;
      if (end >= size) {
        stable = text;
        nextCarry = Uint8List(0);
      } else {
        final lastNewline = text.lastIndexOf('\n');
        if (lastNewline < 0) {
          // 整块没有换行：保留原始字节为 carry，等待下一块拼出完整行。
          if (combined.length < 1024 * 1024) {
            carry = combined;
            offset = end;
            continue;
          }
          stable = text;
          nextCarry = trailingRaw;
        } else {
          stable = text.substring(0, lastNewline + 1);
          final tail = text.substring(lastNewline + 1);
          final tailLength = _byteLength(tail, encoding);
          final rawTail = tailLength <= 0
              ? Uint8List(0)
              : Uint8List.fromList(
                  completeBytes.sublist(completeBytes.length - tailLength),
                );
          nextCarry = Uint8List(rawTail.length + trailingRaw.length)
            ..setAll(0, rawTail)
            ..setAll(rawTail.length, trailingRaw);
          if (nextCarry.length > 1024 * 1024) {
            stable = text;
            nextCarry = trailingRaw;
          }
        }
      }

      charCount += stable.length;
      final baseByte = offset - carryLength;
      var charCursor = 0;
      var byteCursor = baseByte;
      for (final match in txtChapterHeadingPattern.allMatches(stable)) {
        byteCursor += _byteLength(
          stable.substring(charCursor, match.start),
          encoding,
        );
        charCursor = match.start;
        final title = match.group(0)?.trim() ?? '';
        if (title.isEmpty) continue;
        chapters.add(RemoteChapterRef(title: title, start: byteCursor));
      }

      carry = nextCarry;
      offset = end;
      onProgress?.call(offset / size);
    }

    if (chapters.length < 2) {
      return RemoteTxtIndex(
        encoding: encoding,
        size: size,
        charCount: charCount,
        chapters: _fallbackChapters(size),
      );
    }
    if (chapters.first.start > 300) {
      chapters.insert(0, const RemoteChapterRef(title: '前言', start: 0));
    }
    return RemoteTxtIndex(
      encoding: encoding,
      size: size,
      charCount: charCount,
      chapters: chapters,
    );
  }

  static List<RemoteChapterRef> _fallbackChapters(int size) {
    final result = <RemoteChapterRef>[];
    const step = 9600;
    var index = 1;
    for (var start = 0; start < size; start += step) {
      result.add(RemoteChapterRef(title: '第 $index 节', start: start));
      index++;
    }
    return result;
  }

  static String _detectEncoding(Uint8List head) {
    if (head.length >= 3 &&
        head[0] == 0xEF &&
        head[1] == 0xBB &&
        head[2] == 0xBF) {
      return 'utf8';
    }
    return _looksUtf8(head) ? 'utf8' : 'gbk';
  }

  /// 允许末尾存在不完整的多字节序列（分块截断），其余必须符合 UTF-8。
  static bool _looksUtf8(Uint8List bytes) {
    var i = 0;
    while (i < bytes.length) {
      final b = bytes[i];
      if (b < 0x80) {
        i++;
        continue;
      }
      int extra;
      if (b >= 0xC2 && b <= 0xDF) {
        extra = 1;
      } else if (b >= 0xE0 && b <= 0xEF) {
        extra = 2;
      } else if (b >= 0xF0 && b <= 0xF4) {
        extra = 3;
      } else {
        return false;
      }
      if (i + extra >= bytes.length) return true;
      for (var k = 1; k <= extra; k++) {
        final next = bytes[i + k];
        if (next < 0x80 || next > 0xBF) return false;
      }
      i += extra + 1;
    }
    return true;
  }

  static String _decode(Uint8List bytes, String encoding) {
    if (bytes.isEmpty) return '';
    if (encoding == 'gbk') {
      return gbk.decode(bytes, allowMalformed: true);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// 返回按指定编码可完整解码的前缀字节长度，尾部截断的多字节序列会被排除。
  static int _completePrefixLength(Uint8List bytes, String encoding) {
    return encoding == 'gbk'
        ? _gbkCompleteLength(bytes)
        : _utf8CompleteLength(bytes);
  }

  static int _utf8CompleteLength(Uint8List bytes) {
    var i = 0;
    while (i < bytes.length) {
      final b = bytes[i];
      if (b < 0x80) {
        i++;
        continue;
      }
      int extra;
      if (b >= 0xC2 && b <= 0xDF) {
        extra = 1;
      } else if (b >= 0xE0 && b <= 0xEF) {
        extra = 2;
      } else if (b >= 0xF0 && b <= 0xF4) {
        extra = 3;
      } else {
        i++;
        continue;
      }
      if (i + extra >= bytes.length) return i;
      var valid = true;
      for (var k = 1; k <= extra; k++) {
        final next = bytes[i + k];
        if (next < 0x80 || next > 0xBF) {
          valid = false;
          break;
        }
      }
      if (!valid) {
        i++;
        continue;
      }
      i += extra + 1;
    }
    return i;
  }

  static int _gbkCompleteLength(Uint8List bytes) {
    var i = 0;
    while (i < bytes.length) {
      final b = bytes[i];
      if (b < 0x80) {
        i++;
        continue;
      }
      if (b >= 0x81 && b <= 0xFE) {
        if (i + 1 >= bytes.length) return i;
        final next = bytes[i + 1];
        if (next >= 0x40 && next <= 0xFE && next != 0x7F) {
          i += 2;
          continue;
        }
      }
      i++;
    }
    return i;
  }

  static int _byteLength(String text, String encoding) {
    if (text.isEmpty) return 0;
    if (encoding == 'gbk') {
      try {
        return gbk.encode(text).length;
      } catch (_) {
        var total = 0;
        for (final code in text.codeUnits) {
          total += code < 0x80 ? 1 : 2;
        }
        return total;
      }
    }
    return utf8.encode(text).length;
  }
}

/// 已建好索引的远程 TXT：按章 Range 拉取并解码。
class RemoteTxtBook {
  const RemoteTxtBook({
    required this.service,
    required this.path,
    required this.index,
  });

  final WebDavService service;
  final String path;
  final RemoteTxtIndex index;

  int get chapterCount => index.chapters.length;

  String chapterTitle(int chapterIndex) {
    if (chapterIndex < 0 || chapterIndex >= index.chapters.length) {
      return '第 ${chapterIndex + 1} 章';
    }
    return index.chapters[chapterIndex].title;
  }

  Future<String> readChapter(int chapterIndex) async {
    if (chapterIndex < 0 || chapterIndex >= index.chapters.length) return '';
    final ref = index.chapters[chapterIndex];
    final nextStart = chapterIndex + 1 < index.chapters.length
        ? index.chapters[chapterIndex + 1].start
        : index.size;
    final end = math.min(nextStart, index.size) - 1;
    if (end < ref.start) return '';
    final bytes = await service.getBytes(path, start: ref.start, end: end);
    var text = RemoteTxtIndexer._decode(bytes, index.encoding);
    final firstNewline = text.indexOf('\n');
    if (firstNewline >= 0) {
      final firstLine = text.substring(0, firstNewline).trim();
      if (_sameLine(firstLine, ref.title)) {
        text = text.substring(firstNewline + 1);
      }
    } else if (_sameLine(text.trim(), ref.title)) {
      text = '';
    }
    return text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  }

  bool _sameLine(String a, String b) {
    String norm(String value) =>
        value.replaceAll(RegExp(r'\s+'), '').trim();
    return norm(a) == norm(b);
  }
}
