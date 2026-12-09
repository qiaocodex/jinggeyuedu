import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../../core/utils/chapter_splitter.dart';
import '../../core/utils/text_decoder.dart';
import '../models/book.dart';

class ParsedImage {
  const ParsedImage({
    required this.id,
    required this.bytes,
    required this.width,
    required this.height,
  });

  final String id;
  final Uint8List bytes;

  /// 图片固有像素尺寸；无法识别时为 0。
  final int width;
  final int height;
}

class ParsedBook {
  const ParsedBook({
    required this.title,
    required this.author,
    required this.chapters,
    required this.format,
    this.cover,
    this.images = const <ParsedImage>[],
  });

  final String title;
  final String author;
  final List<ChapterDraft> chapters;
  final BookFormat format;

  /// EPUB 内嵌封面（原始图片字节）；TXT 等无封面格式为 null。
  final Uint8List? cover;

  /// EPUB 正文插图，章节文本中以 `[[img:id:宽:高]]` 标记位置。
  final List<ParsedImage> images;
}

class BookImportService {
  static const List<String> supportedExtensions = ['txt', 'epub'];

  static ParsedBook parseFile({
    required Uint8List bytes,
    required String fileName,
  }) {
    final dotIndex = fileName.lastIndexOf('.');
    final extension = dotIndex >= 0
        ? fileName.substring(dotIndex + 1).toLowerCase()
        : '';
    final baseName = dotIndex > 0
        ? fileName.substring(0, dotIndex).trim()
        : fileName.trim();

    if (bytes.isEmpty) {
      throw const FormatException('文件内容为空。');
    }

    switch (extension) {
      case 'txt':
        final text = decodeTextBytes(bytes);
        final chapters = splitTxtIntoChapters(text);
        if (chapters.isEmpty) {
          throw const FormatException('没有从 TXT 中读取到正文内容。');
        }
        return ParsedBook(
          title: _guessTitle(text, baseName),
          author: '本地导入',
          chapters: chapters,
          format: BookFormat.txt,
        );
      case 'epub':
        return parseEpub(bytes, fallbackTitle: baseName);
      default:
        throw FormatException(
          extension.isEmpty
              ? '无法识别文件格式，请选择 TXT 或 EPUB 文件。'
              : '暂不支持 .$extension 格式，目前支持 TXT / EPUB。',
        );
    }
  }

  static String _guessTitle(String text, String fallback) {
    for (final line in const LineSplitter().convert(text).take(8)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.length <= 40 &&
          !RegExp(r'^第[0-9〇零一二三四五六七八九十百千万两]+[章回节卷]')
              .hasMatch(trimmed)) {
        return trimmed;
      }
      break;
    }
    return fallback.isEmpty ? '未命名书籍' : fallback;
  }

  /// 解析 EPUB：读取 container.xml → OPF 清单 → spine 顺序，
  /// 将每个 XHTML 文档作为一章。
  static ParsedBook parseEpub(Uint8List bytes, {required String fallbackTitle}) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw const FormatException('EPUB 解压失败，文件可能已损坏。');
    }

    final files = <String, ArchiveFile>{};
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final name = _normalizePath(file.name);
      files[name] = file;
      files[name.toLowerCase()] = file;
    }

    String? opfPath;
    final container = _find(files, 'META-INF/container.xml');
    if (container != null) {
      try {
        final doc = XmlDocument.parse(
          utf8.decode(container.content, allowMalformed: true),
        );
        for (final element in doc.descendants.whereType<XmlElement>()) {
          if (element.name.local == 'rootfile') {
            final path = element.getAttribute('full-path');
            if (path != null && path.trim().isNotEmpty) {
              opfPath = _normalizePath(path.trim());
              break;
            }
          }
        }
      } catch (_) {
        // 继续尝试按文件名寻找 OPF。
      }
    }

    opfPath ??= files.keys
        .firstWhere((name) => name.toLowerCase().endsWith('.opf'),
            orElse: () => '')
        .trim();
    final opfFile = opfPath.isEmpty ? null : _find(files, opfPath);

    var title = fallbackTitle;
    var author = '未知作者';
    final hrefs = <String>[];
    String? coverHref;
    final manifestProperties = <String, String>{};
    final manifestTypes = <String, String>{};
    final manifestHrefs = <String, String>{};

    if (opfFile != null) {
      try {
        final doc = XmlDocument.parse(
          utf8.decode(opfFile.content, allowMalformed: true),
        );
        final elements = doc.descendants.whereType<XmlElement>().toList();
        String? coverId;
        for (final element in elements) {
          if (element.name.local.toLowerCase() == 'meta' &&
              (element.getAttribute('name') ?? '').toLowerCase() == 'cover') {
            coverId = element.getAttribute('content');
          }
          final local = element.name.local.toLowerCase();
          if (local == 'title' && element.innerText.trim().isNotEmpty) {
            if (title == fallbackTitle || title.isEmpty) {
              title = element.innerText.trim();
            }
          } else if (local == 'creator' &&
              element.innerText.trim().isNotEmpty) {
            author = element.innerText.trim();
          }
        }

        final manifest = <String, String>{};
        final manifestHtml = <String>[];
        String? coverImageHref;
        String? coverHintHref;
        for (final element in elements) {
          if (element.name.local != 'item') continue;
          final id = element.getAttribute('id');
          final href = element.getAttribute('href');
          if (id == null || href == null) continue;
          manifest[id] = href;
          manifestHrefs[id] = href;
          final mediaType = element.getAttribute('media-type') ?? '';
          final properties = element.getAttribute('properties') ?? '';
          manifestTypes[id] = mediaType;
          manifestProperties[id] = properties;
          final lower = href.toLowerCase();
          if (mediaType.startsWith('image/')) {
            if (properties.contains('cover-image')) {
              coverImageHref ??= href;
            }
            if (lower.contains('cover') || id.toLowerCase().contains('cover')) {
              coverHintHref ??= href;
            }
          }
          if (mediaType.contains('html') ||
              lower.endsWith('.xhtml') ||
              lower.endsWith('.html') ||
              lower.endsWith('.htm')) {
            manifestHtml.add(href);
          }
        }
        if (coverId != null && manifest.containsKey(coverId)) {
          coverHref = manifest[coverId];
        }
        coverHref ??= coverImageHref ?? coverHintHref;

        final spine = <String>[];
        final linearSpine = <String>[];
        for (final element in elements) {
          if (element.name.local != 'itemref') continue;
          final idref = element.getAttribute('idref');
          if (idref == null || !manifest.containsKey(idref)) continue;
          final href = manifest[idref]!;
          spine.add(href);
          if ((element.getAttribute('linear') ?? '').toLowerCase() != 'no') {
            linearSpine.add(href);
          }
        }
        if (spine.isEmpty) {
          hrefs.addAll(manifestHtml);
        } else if (linearSpine.isEmpty) {
          hrefs.addAll(spine);
        } else {
          hrefs.addAll(linearSpine);
        }
      } catch (_) {
        // OPF 解析失败时走按文件遍历的兜底逻辑。
      }
    }

    if (hrefs.isEmpty) {
      hrefs.addAll(files.values
          .map((file) => _normalizePath(file.name))
          .where((name) {
            final lower = name.toLowerCase();
            return lower.endsWith('.xhtml') ||
                lower.endsWith('.html') ||
                lower.endsWith('.htm');
          })
          .toSet()
          .toList()
        ..sort());
    }

    final baseDir = opfPath.contains('/')
        ? opfPath.substring(0, opfPath.lastIndexOf('/'))
        : '';

    // 解析 EPUB 目录（EPUB3 nav 或 EPUB2 ncx），插图类 EPUB 常见
    // “每页一个 XHTML”，只有目录才能还原真实章节标题与顺序。
    final tocEntries = <_TocEntry>[];
    String? navHref;
    String? ncxHref;
    for (final entry in manifestHrefs.entries) {
      final props = manifestProperties[entry.key] ?? '';
      final type = manifestTypes[entry.key] ?? '';
      final lower = entry.value.toLowerCase();
      if (props.split(RegExp(r'\s+')).contains('nav')) {
        navHref ??= entry.value;
      }
      if (type.contains('dtbncx') || lower.endsWith('.ncx')) {
        ncxHref ??= entry.value;
      }
    }
    // 个别 EPUB 的 ncx 没写进 manifest，直接按扩展名兜底查找。
    if (ncxHref == null) {
      for (final name in files.keys) {
        if (name.toLowerCase().endsWith('.ncx')) {
          ncxHref = name;
          break;
        }
      }
    }

    void collectToc(String tocHref, bool isNav) {
      final relativePath = _resolvePath(baseDir, tocHref);
      final normalizedPath = _normalizePath(tocHref);
      final tocPath = _find(files, relativePath) != null
          ? relativePath
          : normalizedPath;
      final tocFile = _find(files, tocPath);
      if (tocFile == null) return;
      try {
        final doc = XmlDocument.parse(
          utf8.decode(tocFile.content, allowMalformed: true),
        );
        final tocDir = _dirname(tocPath);
        void add(String? href, String? label) {
          if (href == null || label == null) return;
          final clean = label.replaceAll(RegExp(r'\s+'), ' ').trim();
          final path = href.split('#').first.trim();
          if (clean.isEmpty || path.isEmpty) return;
          tocEntries.add(
            _TocEntry(title: clean, path: _resolvePath(tocDir, path)),
          );
        }

        if (isNav) {
          final navs = doc.descendants
              .whereType<XmlElement>()
              .where((e) => e.name.local == 'nav')
              .toList();
          final tocNavs = navs.where((e) {
            for (final attr in e.attributes) {
              if (attr.name.local == 'type' &&
                  attr.value.toLowerCase().contains('toc')) {
                return true;
              }
            }
            return false;
          }).toList();
          if (navs.isEmpty) return;
          final target = tocNavs.isNotEmpty ? tocNavs.first : navs.first;
          for (final a in target.descendants
              .whereType<XmlElement>()
              .where((e) => e.name.local == 'a')) {
            add(a.getAttribute('href'), a.innerText);
          }
        } else {
          for (final point in doc.descendants
              .whereType<XmlElement>()
              .where((e) => e.name.local == 'navPoint')) {
            String? href;
            String? label;
            for (final child in point.descendants.whereType<XmlElement>()) {
              if (child.name.local == 'content') {
                href ??= child.getAttribute('src');
              } else if (child.name.local == 'text') {
                label ??= child.innerText;
              }
            }
            add(href, label);
          }
        }
      } catch (_) {
        // 目录解析失败时退化为按 spine 顺序。
      }
    }

    // 记录目录文档自身路径，避免它被当成正文章节。
    final tocDocPaths = <String>{};
    void rememberTocDoc(String href) {
      final relative = _resolvePath(baseDir, href);
      tocDocPaths.add(relative.toLowerCase());
      if (_find(files, relative) == null) {
        tocDocPaths.add(_normalizePath(href).toLowerCase());
      }
    }

    if (navHref != null) {
      rememberTocDoc(navHref);
      collectToc(navHref, true);
    }
    if (tocEntries.isEmpty && ncxHref != null) {
      rememberTocDoc(ncxHref);
      collectToc(ncxHref, false);
    }
    if (tocEntries.isEmpty) {
      final guessNav = files.keys.firstWhere(
        (name) {
          final lower = name.toLowerCase();
          return lower.endsWith('/nav.xhtml') || lower == 'nav.xhtml';
        },
        orElse: () => '',
      );
      if (guessNav.isNotEmpty) {
        rememberTocDoc(guessNav);
        collectToc(guessNav, true);
      }
    }

    Uint8List? coverBytes;
    var resolvedCover = coverHref;
    if (resolvedCover == null) {
      for (final name in files.keys) {
        final lower = name.toLowerCase();
        if (lower.contains('cover') &&
            (lower.endsWith('.jpg') ||
                lower.endsWith('.jpeg') ||
                lower.endsWith('.png') ||
                lower.endsWith('.webp') ||
                lower.endsWith('.gif'))) {
          resolvedCover = name;
          break;
        }
      }
    }
    if (resolvedCover != null) {
      final coverPath = resolvedCover.startsWith('/')
          ? _normalizePath(resolvedCover.substring(1))
          : _resolvePath(baseDir, resolvedCover);
      final coverFile =
          _find(files, coverPath) ?? _find(files, resolvedCover);
      if (coverFile != null && coverFile.content.isNotEmpty) {
        coverBytes = Uint8List.fromList(coverFile.content);
      }
    }

    final imagesById = <String, ParsedImage>{};
    final imageIdsByPath = <String, String>{};
    String? registerImage(String? rawSrc, String docPath) {
      final src = rawSrc?.trim() ?? '';
      if (src.isEmpty || src.startsWith('data:')) return null;
      final path = _resolvePath(_dirname(docPath), src.split('#').first);
      final file = _find(files, path);
      if (file == null || file.content.isEmpty) return null;
      final key = path.toLowerCase();
      var id = imageIdsByPath[key];
      if (id == null) {
        id = 'img${imageIdsByPath.length}';
        imageIdsByPath[key] = id;
        final bytes = Uint8List.fromList(file.content);
        final size = _imageSize(bytes);
        imagesById[id] = ParsedImage(
          id: id,
          bytes: bytes,
          width: size.width,
          height: size.height,
        );
      }
      final image = imagesById[id]!;
      return '[[img:${image.id}:${image.width}:${image.height}]]';
    }

    // 以目录顺序为主，再补齐目录里没列出的 spine 页面（插图页常见），
    // 这样既不丢章节，也不会把目录文档本身当章节。
    final sources = <_ChapterSource>[];
    final sourceSeen = <String>{};
    for (final entry in tocEntries) {
      if (!sourceSeen.add(entry.path.toLowerCase())) continue;
      sources.add(_ChapterSource(path: entry.path, title: entry.title));
    }
    for (final href in hrefs) {
      final path = _resolvePath(baseDir, href);
      final key = path.toLowerCase();
      if (tocDocPaths.contains(key) || !sourceSeen.add(key)) continue;
      sources.add(_ChapterSource(path: path, title: null));
    }

    final chapters = <ChapterDraft>[];
    final usedHrefs = <String>{};
    for (final source in sources) {
      final resolved = source.path;
      if (!usedHrefs.add(resolved.toLowerCase())) continue;
      final file = _find(files, resolved);
      if (file == null) continue;
      final html = utf8.decode(file.content, allowMalformed: true);
      var content = _htmlToText(
        html,
        imageMarker: (src) => registerImage(src, resolved),
      );
      final hasImage = content.contains('[[img:');
      final plainLength =
          content.replaceAll(imageMarkerPattern, '').trim().length;
      if (plainLength < 12 && !hasImage) continue; // 跳过目录、版权等短文件

      var chapterTitle = (source.title ?? '').trim();
      if (chapterTitle.isEmpty || chapterTitle.length > 60) {
        chapterTitle = _extractHtmlTitle(html);
      }
      if (chapterTitle.isEmpty || chapterTitle.length > 60) {
        chapterTitle = '第 ${chapters.length + 1} 章';
      }
      // 封面/扉页等纯图片页不作为正文章节。
      if (plainLength == 0 &&
          RegExp(r'封面|扉页|版权|目录|cover|copyright|contents',
                  caseSensitive: false)
              .hasMatch(chapterTitle)) {
        continue;
      }
      if (content.startsWith(chapterTitle)) {
        content = content.substring(chapterTitle.length).trim();
      }
      if (content.isEmpty) continue;
      chapters.add(ChapterDraft(title: chapterTitle, content: content));
    }

    if (chapters.isEmpty) {
      throw const FormatException('EPUB 中没有找到可阅读的正文内容。');
    }

    return ParsedBook(
      title: title.isEmpty ? fallbackTitle : title,
      author: author.isEmpty ? '未知作者' : author,
      chapters: chapters,
      format: BookFormat.epub,
      cover: coverBytes,
      images: imagesById.values.toList(),
    );
  }

  /// 正文中的插图标记：`[[img:id:宽:高]]`，阅读器据此渲染图片。
  static final RegExp imageMarkerPattern =
      RegExp(r'\[\[img:([^:\]]+):(\d+):(\d+)\]\]');

  static String _dirname(String path) {
    final index = path.lastIndexOf('/');
    return index <= 0 ? '' : path.substring(0, index);
  }

  static String? _attrValue(String tag, String name) {
    final doubleQuoted = RegExp(
      '$name\\s*=\\s*"([^"]*)"',
      caseSensitive: false,
    ).firstMatch(tag);
    if (doubleQuoted != null) return doubleQuoted.group(1);
    final singleQuoted = RegExp(
      "$name\\s*=\\s*'([^']*)'",
      caseSensitive: false,
    ).firstMatch(tag);
    return singleQuoted?.group(1);
  }

  static _ImageSize _imageSize(Uint8List bytes) {
    // PNG
    if (bytes.length > 24 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return _ImageSize(
        _be32(bytes, 16),
        _be32(bytes, 20),
      );
    }
    // GIF
    if (bytes.length > 10 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return _ImageSize(
        bytes[6] | (bytes[7] << 8),
        bytes[8] | (bytes[9] << 8),
      );
    }
    // JPEG
    if (bytes.length > 4 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
      var i = 2;
      while (i + 9 < bytes.length) {
        if (bytes[i] != 0xFF) {
          i++;
          continue;
        }
        final marker = bytes[i + 1];
        if (marker == 0xD8 ||
            marker == 0x01 ||
            (marker >= 0xD0 && marker <= 0xD7)) {
          i += 2;
          continue;
        }
        final length = (bytes[i + 2] << 8) | bytes[i + 3];
        if (length <= 0) break;
        if (marker >= 0xC0 &&
            marker <= 0xCF &&
            marker != 0xC4 &&
            marker != 0xC8 &&
            marker != 0xCC) {
          return _ImageSize(
            (bytes[i + 7] << 8) | bytes[i + 8],
            (bytes[i + 5] << 8) | bytes[i + 6],
          );
        }
        i += 2 + length;
      }
    }
    return const _ImageSize(0, 0);
  }

  static int _be32(Uint8List bytes, int offset) {
    return (bytes[offset] << 24) |
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
  }

  static ArchiveFile? _find(Map<String, ArchiveFile> files, String path) {
    final normalized = _normalizePath(path);
    return files[normalized] ?? files[normalized.toLowerCase()];
  }

  static String _normalizePath(String path) {
    var value = path.replaceAll('\\', '/');
    try {
      value = Uri.decodeFull(value);
    } catch (_) {
      // 保留原路径。
    }
    while (value.startsWith('./')) {
      value = value.substring(2);
    }
    return value;
  }

  static String _resolvePath(String baseDir, String href) {
    var path = href;
    if (path.startsWith('/')) {
      path = path.substring(1);
    }
    final combined = baseDir.isEmpty ? path : '$baseDir/$path';
    final segments = <String>[];
    for (final part in combined.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (segments.isNotEmpty) segments.removeLast();
      } else {
        segments.add(part);
      }
    }
    return segments.join('/');
  }

  static String _extractHtmlTitle(String html) {
    final titleMatch = RegExp(r'<title[^>]*>([\s\S]*?)</title>',
            caseSensitive: false)
        .firstMatch(html);
    var title = titleMatch == null ? '' : _stripTags(titleMatch.group(1)!);
    if (title.isEmpty) {
      final headingMatch = RegExp(r'<h[1-3][^>]*>([\s\S]*?)</h[1-3]>',
              caseSensitive: false)
          .firstMatch(html);
      if (headingMatch != null) {
        title = _stripTags(headingMatch.group(1)!);
      }
    }
    return title.trim();
  }

  static String _stripTags(String input) {
    final text = input
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'[ \t\u3000]+'), ' ');
    return _decodeEntities(text).trim();
  }

  static String _htmlToText(
    String html, {
    String? Function(String src)? imageMarker,
  }) {
    var text = html;
    text = text.replaceAll(
        RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), ' ');
    text = text.replaceAll(
        RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), ' ');
    text = text.replaceAll(
        RegExp(r'<head[\s\S]*?</head>', caseSensitive: false), ' ');
    if (imageMarker != null) {
      text = text.replaceAllMapped(
        RegExp(r'<img\b[^>]*>', caseSensitive: false),
        (match) {
          final tag = match.group(0)!;
          final src = _attrValue(tag, 'src') ?? _attrValue(tag, 'data-src');
          final marker = src == null ? null : imageMarker(src);
          return marker == null ? ' ' : '\n$marker\n';
        },
      );
      text = text.replaceAllMapped(
        RegExp(r'<image\b[^>]*>', caseSensitive: false),
        (match) {
          final tag = match.group(0)!;
          final src =
              _attrValue(tag, 'xlink:href') ?? _attrValue(tag, 'href');
          final marker = src == null ? null : imageMarker(src);
          return marker == null ? ' ' : '\n$marker\n';
        },
      );
      text = text.replaceAll(
          RegExp(r'</?svg\b[^>]*>', caseSensitive: false), ' ');
    } else {
      text = text.replaceAll(
          RegExp(r'<svg[\s\S]*?</svg>', caseSensitive: false), ' ');
    }
    text = text.replaceAll(
        RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    text = text.replaceAll(
        RegExp(r'</(p|div|h[1-6]|li|tr|section|article|blockquote)>',
            caseSensitive: false),
        '\n');
    text = text.replaceAll(RegExp(r'<[^>]+>'), ' ');
    text = _decodeEntities(text);
    text = text.replaceAll(RegExp(r'[ \t\u3000]+'), ' ');
    text = text.replaceAll(RegExp(r' *\n *'), '\n');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }

  static String _decodeEntities(String input) {
    var text = input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&mdash;', '—')
        .replaceAll('&ndash;', '–')
        .replaceAll('&hellip;', '…')
        .replaceAll('&ldquo;', '“')
        .replaceAll('&rdquo;', '”')
        .replaceAll('&lsquo;', '‘')
        .replaceAll('&rsquo;', '’');
    text = text.replaceAllMapped(
      RegExp(r'&#x([0-9a-fA-F]+);'),
      (match) => String.fromCharCode(int.parse(match.group(1)!, radix: 16)),
    );
    text = text.replaceAllMapped(
      RegExp(r'&#([0-9]+);'),
      (match) => String.fromCharCode(int.parse(match.group(1)!)),
    );
    return text;
  }
}

class _TocEntry {
  const _TocEntry({required this.title, required this.path});

  final String title;
  final String path;
}

class _ChapterSource {
  const _ChapterSource({required this.path, required this.title});

  final String path;
  final String? title;
}

class _ImageSize {
  const _ImageSize(this.width, this.height);

  final int width;
  final int height;
}
