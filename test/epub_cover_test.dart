import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jinggeyuedu/data/services/book_import_service.dart';

void main() {
  test('EPUB 内嵌封面被解析并随书籍一起返回', () {
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
      'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    );
    final archive = Archive();

    void addText(String name, String text) {
      final bytes = utf8.encode(text);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    addText(
      'META-INF/container.xml',
      '<?xml version="1.0"?>'
          '<container version="1.0" '
          'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
          '<rootfiles><rootfile full-path="OEBPS/content.opf" '
          'media-type="application/oebps-package+xml"/></rootfiles>'
          '</container>',
    );
    addText(
      'OEBPS/content.opf',
      '<?xml version="1.0" encoding="utf-8"?>'
          '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">'
          '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '<dc:title>测试封面书</dc:title><dc:creator>测试作者</dc:creator>'
          '<meta name="cover" content="cover-img"/>'
          '</metadata>'
          '<manifest>'
          '<item id="cover-img" href="cover.jpg" media-type="image/jpeg"/>'
          '<item id="c1" href="c1.xhtml" '
          'media-type="application/xhtml+xml"/>'
          '</manifest>'
          '<spine><itemref idref="c1"/></spine>'
          '</package>',
    );
    archive.addFile(
      ArchiveFile('OEBPS/cover.jpg', png.length, png.toList()),
    );
    addText(
      'OEBPS/c1.xhtml',
      '<?xml version="1.0" encoding="utf-8"?>'
          '<html xmlns="http://www.w3.org/1999/xhtml"><body>'
          '<h2>第一章 开端</h2><p>这是第一章的正文内容。</p>'
          '<p>第二段正文，用于验证章节解析。</p>'
          '</body></html>',
    );

    final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
    final parsed = BookImportService.parseFile(
      bytes: bytes,
      fileName: '测试封面书.epub',
    );

    expect(parsed.title, '测试封面书');
    expect(parsed.author, '测试作者');
    expect(parsed.chapters, isNotEmpty);
    expect(parsed.cover, isNotNull);
    expect(parsed.cover, hasLength(png.length));
  });
}
