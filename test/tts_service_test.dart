import 'package:flutter_test/flutter_test.dart';
import 'package:jinggeyuedu/data/services/tts_service.dart';

void main() {
  group('splitIntoSentenceRuns', () {
    test('空字符串返回空列表', () {
      expect(splitIntoSentenceRuns(''), isEmpty);
      expect(splitIntoSentenceRuns('   \n  '), isEmpty);
    });

    test('按中文句号切分，保留偏移', () {
      const text = '你好。世界。';
      final runs = splitIntoSentenceRuns(text);
      expect(runs, hasLength(2));
      expect(runs[0].text, '你好。');
      expect(runs[1].text, '世界。');
      // 偏移对应源文本：「你好。」起 0 止 3，「世界。」起 3 止 6
      expect(runs[0].start, 0);
      expect(runs[0].end, 3);
      expect(runs[1].start, 3);
      expect(runs[1].end, 6);
    });

    test('支持多种结束符（！？;；）与换行', () {
      const text = '第一句！第二句？第三句；\n第四句。';
      final runs = splitIntoSentenceRuns(text);
      expect(runs.map((r) => r.text), [
        '第一句！',
        '第二句？',
        '第三句；',
        '第四句。',
      ]);
    });

    test('连续结束符合并到同一句', () {
      const text = '什么？！好吧。';
      final runs = splitIntoSentenceRuns(text);
      expect(runs.map((r) => r.text), ['什么？！', '好吧。']);
    });

    test('无结束符时整体作为一句（兜底）', () {
      const text = '一段没有标点的长文本';
      final runs = splitIntoSentenceRuns(text);
      expect(runs, hasLength(1));
      expect(runs.single.text, text);
      expect(runs.single.start, 0);
      expect(runs.single.end, text.length);
    });

    test('句首空白被裁剪，但偏移指向源文本真实起点', () {
      const text = '　　缩进开头。第二句。';
      final runs = splitIntoSentenceRuns(text);
      // 第一句文本已去首空白
      expect(runs[0].text, '缩进开头。');
      // 偏移仍指向源文本中「缩」的位置（跳过两个全角空格）
      expect(text.substring(runs[0].start, runs[0].end), '缩进开头。');
    });

    test('偏移可用于在源文本中回取子串', () {
      const text = '窗前明月光，疑是地上霜。举头望明月，低头思故乡。';
      final runs = splitIntoSentenceRuns(text);
      for (final r in runs) {
        expect(text.substring(r.start, r.end).trim(), r.text);
      }
    });

    test('句子总数与阅读器后续高亮索引一致', () {
      const text = 'a。b。c。d。';
      final runs = splitIntoSentenceRuns(text);
      expect(runs, hasLength(4));
      // 最后一句 end 应覆盖到文本末尾
      expect(runs.last.end, text.length);
    });
  });
}
