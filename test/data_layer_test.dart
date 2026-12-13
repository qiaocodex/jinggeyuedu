import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:jinggeyuedu/data/models/achievement.dart';
import 'package:jinggeyuedu/data/models/highlight.dart';
import 'package:jinggeyuedu/data/models/reader_settings.dart';
import 'package:jinggeyuedu/data/models/reading_stats.dart';
import 'package:jinggeyuedu/data/models/vocab_entry.dart';
import 'package:jinggeyuedu/data/services/app_storage.dart';

void main() {
  group('Highlight 模型', () {
    test('toJson/fromJson 往返不丢字段', () {
      final now = DateTime(2026, 1, 2, 3, 4, 5);
      final h = Highlight(
        id: 'hl-1',
        bookId: 'book-1',
        chapterIndex: 2,
        start: 10,
        end: 24,
        text: '选中的一段文字',
        note: '我的笔记',
        color: HighlightColors.green,
        createdAt: now,
        updatedAt: now,
      );
      final back = Highlight.fromJson(h.toJson());
      expect(back.id, 'hl-1');
      expect(back.bookId, 'book-1');
      expect(back.chapterIndex, 2);
      expect(back.start, 10);
      expect(back.end, 24);
      expect(back.text, '选中的一段文字');
      expect(back.note, '我的笔记');
      expect(back.color, HighlightColors.green);
    });

    test('fractionOf 按章节长度估算位置', () {
      final h = Highlight(
        id: 'hl',
        bookId: 'b',
        chapterIndex: 0,
        start: 25,
        end: 30,
        text: 'x',
        note: '',
        color: HighlightColors.yellow,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      expect(h.fractionOf(100), closeTo(0.25, 0.0001));
      expect(h.fractionOf(0), 0);
    });
  });

  group('阅读设置模型', () {
    test('翻页效果可持久化并正确还原', () {
      final settings = ReaderSettings.defaults().copyWith(
        layout: ReaderLayout.page,
        pageTurn: PageTurnEffect.simulation,
      );
      final back = ReaderSettings.fromJson(settings.toJson());
      expect(back.layout, ReaderLayout.page);
      expect(back.pageTurn, PageTurnEffect.simulation);
      expect(back.fontSize, settings.fontSize);
      expect(back.lineHeight, settings.lineHeight);
    });

    test('旧数据缺少 pageTurn 时回退到平移', () {
      final json = ReaderSettings.defaults().toJson()..remove('pageTurn');
      expect(ReaderSettings.fromJson(json).pageTurn, PageTurnEffect.slide);
    });
  });

  group('VocabEntry 模型', () {
    test('toJson/fromJson 往返', () {
      final v = VocabEntry(
        id: 'v-1',
        word: 'book',
        translation: '书',
        note: 'n.',
        source: 'dict',
        mastered: true,
        createdAt: DateTime(2026),
      );
      final back = VocabEntry.fromJson(v.toJson());
      expect(back.word, 'book');
      expect(back.translation, '书');
      expect(back.mastered, isTrue);
      expect(back.source, 'dict');
    });
  });

  group('成就评估（纯函数）', () {
    AchievementContext ctx({
      int seconds = 0,
      int days = 0,
      int books = 0,
      int finished = 0,
      int marks = 0,
      int hl = 0,
      int sources = 0,
      int searches = 0,
      int vocab = 0,
    }) {
      return AchievementContext(
        stats: ReadingStats(
          totalSeconds: seconds,
          days: List.generate(days, (i) => '2026-01-0${i + 1}'),
        ),
        bookCount: books,
        finishedBookCount: finished,
        bookmarkCount: marks,
        highlightCount: hl,
        sourceCount: sources,
        searchCount: searches,
        vocabCount: vocab,
      );
    }

    test('空上下文不解锁任何成就', () {
      expect(evaluateAchievements(ctx(), const {}), isEmpty);
    });

    test('满足阈值时解锁对应成就', () {
      final result = evaluateAchievements(
        ctx(
          seconds: 2 * 3600,
          days: 3,
          books: 1,
          finished: 1,
          marks: 5,
          hl: 5,
          sources: 3,
          searches: 3,
          vocab: 10,
        ),
        const {},
      );
      final ids = result.map((e) => e.id).toSet();
      expect(ids, contains('first-step'));
      expect(ids, contains('reader-2h'));
      expect(ids, contains('streak-3days'));
      expect(ids, contains('first-finish'));
      expect(ids, contains('bookmark-5'));
      expect(ids, contains('highlight-5'));
      expect(ids, contains('source-collector'));
      expect(ids, contains('search-explorer'));
      expect(ids, contains('vocab-10'));
      expect(result.length, kAchievements.length);
    });

    test('已解锁成就不重复返回', () {
      final result = evaluateAchievements(
        ctx(books: 5),
        const {'first-step'},
      );
      expect(result.map((e) => e.id), isNot(contains('first-step')));
    });

    test('AchievementUnlock 编解码不丢字段', () {
      final u = AchievementUnlock(
        id: 'reader-2h',
        unlockedAt: DateTime(2026, 5, 1, 12),
      );
      final back = AchievementUnlock.fromJson(u.toJson());
      expect(back.id, 'reader-2h');
      expect(back.unlockedAt, u.unlockedAt);
    });
  });

  group('AppStorage 持久化', () {
    late AppStorage storage;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final dir = await Directory.systemTemp.createTemp('jingge_test');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => dir.path);
      storage = await AppStorage.open();
    });

    tearDownAll(() async {
      await Hive.close();
    });

    test('高亮写入后读回一致', () async {
      final h = Highlight(
        id: 'hl-persist-1',
        bookId: 'b-persist',
        chapterIndex: 0,
        start: 0,
        end: 5,
        text: '持久化',
        note: '',
        color: HighlightColors.yellow,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await storage.writeHighlights([h]);
      final read = storage.readHighlights();
      expect(read.any((e) => e.id == 'hl-persist-1'), isTrue);
      expect(read.firstWhere((e) => e.id == 'hl-persist-1').text, '持久化');
    });

    test('删书级联清理高亮，其余书保留', () async {
      final a1 = Highlight(
        id: 'cascade-a1',
        bookId: 'cascade-bookA',
        chapterIndex: 0,
        start: 0,
        end: 1,
        text: 'A',
        note: '',
        color: HighlightColors.yellow,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      final b1 = Highlight(
        id: 'cascade-b1',
        bookId: 'cascade-bookB',
        chapterIndex: 0,
        start: 0,
        end: 1,
        text: 'B',
        note: '',
        color: HighlightColors.blue,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await storage.writeHighlights([a1, b1]);
      await storage.deleteHighlightsForBook('cascade-bookA');
      final remain = storage.readHighlights();
      expect(remain.any((e) => e.bookId == 'cascade-bookA'), isFalse);
      expect(remain.any((e) => e.bookId == 'cascade-bookB'), isTrue);
    });

    test('生词本写入后读回一致', () async {
      final v = VocabEntry(
        id: 'vocab-persist-1',
        word: '阅读',
        translation: 'reading',
        note: '',
        source: 'translate',
        mastered: false,
        createdAt: DateTime.now(),
      );
      await storage.writeVocab([v]);
      final read = storage.readVocab();
      expect(read.any((e) => e.id == 'vocab-persist-1'), isTrue);
    });

    test('成就解锁状态写入后读回', () async {
      final unlocks = [
        AchievementUnlock(id: 'first-step', unlockedAt: DateTime(2026)),
        AchievementUnlock(id: 'reader-30min', unlockedAt: DateTime(2026, 2)),
      ];
      await storage.writeAchievementUnlocks(unlocks);
      final read = storage.readAchievementUnlocks();
      expect(read.length, 2);
      expect(read.map((e) => e.id).toSet(),
          containsAll(['first-step', 'reader-30min']));
    });
  });
}
