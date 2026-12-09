import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jinggeyuedu/data/services/book_import_service.dart';

/// 构造一个只带 PNG 头（含宽高）的假图片，供解析器读取尺寸。
Uint8List fakePng(int width, int height) {
  final bytes = Uint8List(33);
  bytes.setAll(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  bytes.setAll(8, [0, 0, 0, 13]);
  bytes.setAll(12, ascii.encode('IHDR'));
  bytes[16] = (width >> 24) & 0xFF;
  bytes[17] = (width >> 16) & 0xFF;
  bytes[18] = (width >> 8) & 0xFF;
  bytes[19] = width & 0xFF;
  bytes[20] = (height >> 24) & 0xFF;
  bytes[21] = (height >> 16) & 0xFF;
  bytes[22] = (height >> 8) & 0xFF;
  bytes[23] = height & 0xFF;
  return bytes;
}

void main() {
  test('EPUB3: 按 nav 目录识别章节，并保留插图与尺寸', () {
    final archive = Archive();
    void addText(String name, String text) {
      final bytes = utf8.encode(text);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    addText(
      'META-INF/container.xml',
      '<?xml version="1.0"?><container version="1.0" '
          'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
          '<rootfiles><rootfile full-path="OEBPS/content.opf" '
          'media-type="application/oebps-package+xml"/></rootfiles>'
          '</container>',
    );
    addText(
      'OEBPS/content.opf',
      '<?xml version="1.0" encoding="utf-8"?>'
          '<package xmlns="http://www.idpf.org/2007/opf" version="3.0">'
          '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '<dc:title>插图测试</dc:title><dc:creator>某人</dc:creator>'
          '</metadata>'
          '<manifest>'
          '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" '
          'properties="nav"/>'
          '<item id="c1" href="text/c1.xhtml" '
          'media-type="application/xhtml+xml"/>'
          '<item id="c2" href="text/c2.xhtml" '
          'media-type="application/xhtml+xml"/>'
          '<item id="pic" href="images/pic.png" media-type="image/png"/>'
          '</manifest>'
          '<spine><itemref idref="c1"/><itemref idref="c2"/></spine>'
          '</package>',
    );
    addText(
      'OEBPS/nav.xhtml',
      '<?xml version="1.0" encoding="utf-8"?>'
          '<html xmlns="http://www.w3.org/1999/xhtml" '
          'xmlns:epub="http://www.idpf.org/2007/ops"><body>'
          '<nav epub:type="toc"><ol>'
          '<li><a href="text/c1.xhtml#top">第一章 起风</a></li>'
          '<li><a href="text/c2.xhtml">第二章 落雨</a></li>'
          '</ol></nav></body></html>',
    );
    addText(
      'OEBPS/text/c1.xhtml',
      '<?xml version="1.0" encoding="utf-8"?>'
          '<html xmlns="http://www.w3.org/1999/xhtml"><body>'
          '<h1>第一章 起风</h1>'
          '<p>这是第一章的正文，风从山谷里吹过来。</p>'
          '<div><img src="../images/pic.png" alt="插图"/></div>'
          '<p>插图之后的正文。</p>'
          '</body></html>',
    );
    addText(
      'OEBPS/text/c2.xhtml',
      '<?xml version="1.0" encoding="utf-8"?>'
          '<html xmlns="http://www.w3.org/1999/xhtml"><body>'
          '<h1>第二章 落雨</h1><p>这是第二章的正文内容。</p>'
          '</body></html>',
    );
    final png = fakePng(300, 400);
    archive.addFile(ArchiveFile('OEBPS/images/pic.png', png.length, png));

    final parsed = BookImportService.parseFile(
      bytes: Uint8List.fromList(ZipEncoder().encode(archive)),
      fileName: '插图测试.epub',
    );

    expect(parsed.chapters, hasLength(2));
    expect(parsed.chapters[0].title, '第一章 起风');
    expect(parsed.chapters[1].title, '第二章 落雨');
    expect(
      parsed.chapters[0].content,
      contains('[[img:img0:300:400]]'),
    );
    expect(parsed.images, hasLength(1));
    expect(parsed.images.first.bytes, hasLength(png.length));
    expect(parsed.images.first.width, 300);
    expect(parsed.images.first.height, 400);
  });

  test('EPUB2: 无 nav 时改用 ncx 目录还原章节标题', () {
    final archive = Archive();
    void addText(String name, String text) {
      final bytes = utf8.encode(text);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    addText(
      'META-INF/container.xml',
      '<?xml version="1.0"?><container version="1.0" '
          'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
          '<rootfiles><rootfile full-path="content.opf" '
          'media-type="application/oebps-package+xml"/></rootfiles>'
          '</container>',
    );
    addText(
      'content.opf',
      '<?xml version="1.0" encoding="utf-8"?>'
          '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">'
          '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '<dc:title>旧格式书</dc:title></metadata>'
          '<manifest>'
          '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>'
          '<item id="c1" href="c1.html" media-type="application/xhtml+xml"/>'
          '</manifest>'
          '<spine toc="ncx"><itemref idref="c1"/></spine>'
          '</package>',
    );
    addText(
      'toc.ncx',
      '<?xml version="1.0" encoding="utf-8"?>'
          '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>'
          '<navPoint id="n1" playOrder="1">'
          '<navLabel><text>楔子</text></navLabel>'
          '<content src="c1.html"/>'
          '</navPoint></navMap></ncx>',
    );
    addText(
      'c1.html',
      '<html><body><p>很久以前，这里还是一片荒野。</p></body></html>',
    );

    final parsed = BookImportService.parseFile(
      bytes: Uint8List.fromList(ZipEncoder().encode(archive)),
      fileName: '旧格式书.epub',
    );

    expect(parsed.chapters, hasLength(1));
    expect(parsed.chapters.first.title, '楔子');
  });
}
