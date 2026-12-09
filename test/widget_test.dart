import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jinggeyuedu/core/utils/chapter_splitter.dart';
import 'package:jinggeyuedu/core/utils/text_decoder.dart';

void main() {
  test('TXT 章节识别：标题行会切分为独立章节', () {
    const text = '''这是前言部分，用来验证前言也会成为一章。这里再补充一些文字，让前言超过四十个字符，从而被视为一个独立章节。

第一章 初见
这是第一章的正文。

第二章 重逢
这是第二章的正文。''';

    final chapters = splitTxtIntoChapters(text);
    expect(chapters.length, 3);
    expect(chapters[0].title, '前言');
    expect(chapters[1].title, '第一章 初见');
    expect(chapters[2].content, '这是第二章的正文。');
  });

  test('没有章节标题时按长度回退分节', () {
    final text = List.generate(300, (index) => '这是第 $index 段普通文字。').join('\n');
    final chapters = splitTxtIntoChapters(text);
    expect(chapters.length, greaterThan(1));
    expect(chapters.first.title, startsWith('第 1 节'));
  });

  test('UTF-8 文本可被正确解码', () {
    final bytes = Uint8List.fromList([0xE4, 0xBD, 0xA0, 0xE5, 0xA5, 0xBD]);
    expect(decodeTextBytes(bytes), '你好');
  });
}
