import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:jinggeyuedu/data/services/app_storage.dart';
import 'package:jinggeyuedu/state/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppState 生词本（TR-7.3）', () {
    late AppState state;

    setUpAll(() async {
      final dir = await Directory.systemTemp.createTemp('jingge_vocab_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => dir.path,
      );
      final storage = await AppStorage.open();
      state = await AppState.load(storage);
    });

    tearDownAll(() async {
      await Hive.close();
    });

    test('初始为生词空，isWordInVocab 返回 false', () {
      expect(state.vocab, isEmpty);
      expect(state.vocabCount, 0);
      expect(state.isWordInVocab('时间'), isFalse);
    });

    test('addVocab 写入并出现在列表，isWordInVocab 变 true', () async {
      final entry = await state.addVocab(
        word: '时间',
        translation: '物质运动的度量',
        source: 'dict',
      );
      expect(state.vocab, hasLength(1));
      expect(state.vocabCount, 1);
      expect(entry.word, '时间');
      expect(entry.translation, '物质运动的度量');
      expect(entry.mastered, isFalse);
      expect(state.isWordInVocab('时间'), isTrue);
    });

    test('生词持久化：重新加载后仍保留', () async {
      final storage2 = await AppStorage.open();
      final state2 = await AppState.load(storage2);
      expect(state2.vocab, hasLength(1));
      expect(state2.vocab.first.word, '时间');
      expect(state2.isWordInVocab('时间'), isTrue);
    });

    test('toggleVocabMastered 翻转掌握状态并持久化', () async {
      final id = state.vocab.first.id;
      await state.toggleVocabMastered(id);
      expect(state.vocab.first.mastered, isTrue);

      // 重新加载确认持久化
      final storage3 = await AppStorage.open();
      final state3 = await AppState.load(storage3);
      expect(state3.vocab.first.mastered, isTrue);

      // 再翻回 false
      await state3.toggleVocabMastered(state3.vocab.first.id);
      expect(state3.vocab.first.mastered, isFalse);
    });

    test('removeVocab 删除且持久化，列表回归为空', () async {
      final id = state.vocab.first.id;
      await state.removeVocab(id);
      expect(state.vocab, isEmpty);
      expect(state.isWordInVocab('时间'), isFalse);

      final storage4 = await AppStorage.open();
      final state4 = await AppState.load(storage4);
      expect(state4.vocab, isEmpty);
    });

    test('addVocab 按 trim 归一化，首尾空格不产生重复词条', () async {
      expect(state.vocab, isEmpty);
      await state.addVocab(
        word: '  苹果  ',
        translation: 'apple',
        source: 'dict',
      );
      expect(state.vocab, hasLength(1));
      expect(state.vocab.first.word, '苹果'); // 存储已 trim
      expect(state.isWordInVocab('苹果'), isTrue);
      expect(state.isWordInVocab(' 苹果 '), isTrue); // 展示态匹配同样 trim
      // 等价词再次加入不应产生重复词条
      await state.addVocab(word: '苹果', translation: 'apple', source: 'dict');
      expect(state.vocab, hasLength(1));
      await state.removeVocab(state.vocab.first.id);
      expect(state.vocab, isEmpty);
    });
  });
}
