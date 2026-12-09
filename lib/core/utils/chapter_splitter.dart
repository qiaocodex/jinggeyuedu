import 'dart:math' as math;

class ChapterDraft {
  const ChapterDraft({required this.title, required this.content});

  final String title;
  final String content;
}

final RegExp _chapterHeading = RegExp(
  r'^[ \t\u3000]*(第[0-9〇零一二三四五六七八九十百千万两]{1,12}[章回节卷集部篇][^\n]{0,40}|Chapter[ \t]+[0-9IVXLC]+[^\n]{0,40}|序章[^\n]{0,30}|楔子[^\n]{0,30}|尾声[^\n]{0,30}|后记[^\n]{0,30}|前言[^\n]{0,30})[ \t\u3000]*$',
  multiLine: true,
  caseSensitive: false,
);

/// 远程 TXT 流式分章复用同一套标题识别规则。
RegExp get txtChapterHeadingPattern => _chapterHeading;

/// 将整本 TXT 切分为章节。识别「第 x 章 / 回 / 节…」等常见标题，
/// 若识别不到足够标题，则按约 3200 字在段落边界切分。
List<ChapterDraft> splitTxtIntoChapters(String text) {  final content = text.trim();
  if (content.isEmpty) return const <ChapterDraft>[];

  final matches = _chapterHeading.allMatches(content).toList();
  if (matches.length < 2) {
    return _chunkByLength(content);
  }

  final chapters = <ChapterDraft>[];
  final preface = content.substring(0, matches.first.start).trim();
  if (preface.length > 40) {
    chapters.add(ChapterDraft(title: '前言', content: preface));
  }

  for (var i = 0; i < matches.length; i++) {
    final start = matches[i].start;
    final end = i + 1 < matches.length ? matches[i + 1].start : content.length;
    final title = matches[i].group(0)!.trim();
    var body = content.substring(start, end).trim();
    if (body.startsWith(title)) {
      body = body.substring(title.length).trim();
    }
    if (body.isEmpty) continue;
    chapters.add(ChapterDraft(title: title, content: body));
  }

  return chapters.isEmpty ? _chunkByLength(content) : chapters;
}

List<ChapterDraft> _chunkByLength(String text, {int size = 3200}) {
  final chapters = <ChapterDraft>[];
  var start = 0;
  var index = 1;
  while (start < text.length) {
    var end = math.min(start + size, text.length);
    if (end < text.length) {
      final newline = text.lastIndexOf('\n', end);
      if (newline > start + size ~/ 2) {
        end = newline;
      }
    }
    final part = text.substring(start, end).trim();
    if (part.isNotEmpty) {
      chapters.add(ChapterDraft(title: '第 $index 节', content: part));
      index++;
    }
    start = end;
  }
  return chapters;
}
