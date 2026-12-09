import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// 一个句子及其在章节源文本中的字符偏移区间（[start, end)）。
///
/// 偏移用于在阅读器正文中高亮当前正在朗读的句子；text 为去空白后的朗读文本。
class TtsSentence {
  const TtsSentence({
    required this.text,
    required this.start,
    required this.end,
  });

  final String text;
  final int start;
  final int end;
}

/// 将章节正文按句切分（中文友好），保留每句在源文本中的偏移。
///
/// 纯函数，不依赖平台插件，可直接单测。句子结束符：。！？!?;；与换行。
List<TtsSentence> splitIntoSentenceRuns(String content) {
  final runs = <TtsSentence>[];
  // 匹配「非结束符/非换行」的一段，后面可跟若干结束符；换行天然分隔。
  final pattern = RegExp(r'[^\n。！？!?;；]+[。！？!?;；]*');
  for (final m in pattern.allMatches(content)) {
    final raw = m.group(0)!;
    final text = raw.trim();
    if (text.isEmpty) continue;
    final lead = raw.indexOf(text);
    final start = m.start + (lead >= 0 ? lead : 0);
    runs.add(TtsSentence(text: text, start: start, end: m.end));
  }
  // 兜底：没有命中任何结束符时，把非空内容整体作为一句。
  if (runs.isEmpty) {
    final trimmed = content.trim();
    if (trimmed.isNotEmpty) {
      final lead = content.indexOf(trimmed);
      final start = lead >= 0 ? lead : 0;
      runs.add(TtsSentence(
        text: trimmed,
        start: start,
        end: start + trimmed.length,
      ));
    }
  }
  return runs;
}

enum TtsStatus { idle, speaking, paused }

/// 封装 flutter_tts 的按句朗读服务。
///
/// - Web 端（kIsWeb）直接判定不可用，不调用任何平台方法，避免 MissingPluginException。
/// - 桌面端按句顺序朗读，当前句索引通过 [currentIndex] 暴露给 UI 做视觉跟随高亮。
/// - 所有平台调用均包裹 try/catch，异常不抛出，转为不可用或静默结束。
class TtsService {
  TtsService();

  final FlutterTts _tts = FlutterTts();

  /// 朗读是否可用（桌面端引擎初始化成功；Web 端恒为 false）。
  final ValueNotifier<bool> isAvailable = ValueNotifier<bool>(false);

  /// 当前朗读状态。
  final ValueNotifier<TtsStatus> status =
      ValueNotifier<TtsStatus>(TtsStatus.idle);

  /// 当前正在朗读的句子索引，-1 表示未在朗读。
  final ValueNotifier<int> currentIndex = ValueNotifier<int>(-1);

  List<String> _sentences = const <String>[];
  int _index = 0;
  bool _stopped = true;
  bool _disposed = false;
  bool _initialized = false;

  /// 当前章节的句子总数。
  int get sentenceCount => _sentences.length;

  /// 正常语速（Windows SAPI/UWP 下 0.5 为正常）。
  static const double normalRate = 0.5;
  static const double minRate = 0.2;
  static const double maxRate = 1.0;

  double _rate = normalRate;

  /// 当前语速（0.2 ~ 1.0）。
  double get rate => _rate;

  /// 初始化引擎。Web 端直接标记不可用；桌面端失败则不可用。
  Future<void> init() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    if (kIsWeb) {
      isAvailable.value = false;
      return;
    }
    try {
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
      // 注意：Windows 端 isLanguageAvailable 未实现（会抛 MissingPluginException），
      // 因此不探测可用性，只要 setLanguage 不抛异常即视为引擎可用。
      await _tts.setLanguage('zh-CN');
      await _tts.setSpeechRate(_rate);
      _tts.setCompletionHandler(() {
        // 顺序推进依赖 awaitSpeakCompletion 的 Future；这里仅作防御性重置。
      });
      _tts.setCancelHandler(() {
        if (!_stopped) _finish();
      });
      _tts.setErrorHandler((_) {
        if (!_stopped) _finish();
      });
      _tts.setPauseHandler(() {
        if (!_stopped && !_disposed) status.value = TtsStatus.paused;
      });
      _tts.setContinueHandler(() {
        if (!_stopped && !_disposed) status.value = TtsStatus.speaking;
      });
      isAvailable.value = true;
    } catch (_) {
      isAvailable.value = false;
    }
  }

  /// 从第 [startIndex] 句开始顺序朗读 [sentences]。
  Future<void> speakSentences(
    List<String> sentences, {
    int startIndex = 0,
  }) async {
    if (_disposed) return;
    if (!isAvailable.value || sentences.isEmpty) return;
    await stop();
    _sentences = sentences;
    _index = startIndex.clamp(0, sentences.length - 1);
    _stopped = false;
    unawaited(_speakCurrent());
  }

  Future<void> _speakCurrent() async {
    if (_stopped || _disposed) return;
    if (_index < 0 || _index >= _sentences.length) {
      _finish();
      return;
    }
    currentIndex.value = _index;
    status.value = TtsStatus.speaking;
    try {
      await _tts.awaitSpeakCompletion(true);
      await _tts.speak(_sentences[_index]);
    } catch (_) {
      // 平台异常：结束当前朗读，不向上抛出。
      if (!_stopped) _finish();
      return;
    }
    if (_stopped || _disposed) return;
    _index++;
    if (_index < _sentences.length) {
      unawaited(_speakCurrent());
    } else {
      _finish();
    }
  }

  /// 暂停。仅在朗读中生效。
  Future<void> pause() async {
    if (_disposed || status.value != TtsStatus.speaking) return;
    try {
      await _tts.pause();
      if (!_disposed && !_stopped) status.value = TtsStatus.paused;
    } catch (_) {}
  }

  /// 恢复。暂停后通过 speak 触发平台 continuePlay。
  Future<void> resume() async {
    if (_disposed || status.value != TtsStatus.paused) return;
    if (_index < 0 || _index >= _sentences.length) return;
    try {
      // Windows 端：isPaused 时调用 speak 会走 continuePlay 分支并立即返回。
      await _tts.speak(_sentences[_index]);
      if (!_disposed && !_stopped) status.value = TtsStatus.speaking;
    } catch (_) {
      // 恢复失败则从头重说当前句。
      unawaited(_speakCurrent());
    }
  }

  /// 跳到上一句并朗读。
  Future<void> previousSentence() async {
    if (_disposed || _sentences.isEmpty) return;
    final target = (_index - 1).clamp(0, _sentences.length - 1);
    await _jumpTo(target);
  }

  /// 跳到下一句并朗读。
  Future<void> nextSentence() async {
    if (_disposed || _sentences.isEmpty) return;
    final target = (_index + 1).clamp(0, _sentences.length - 1);
    await _jumpTo(target);
  }

  Future<void> _jumpTo(int target) async {
    await stop();
    if (_disposed) return;
    _index = target;
    _stopped = false;
    unawaited(_speakCurrent());
  }

  /// 停止朗读并重置状态。退出阅读器 / 切章 / dispose 均调用。
  Future<void> stop() async {
    if (_disposed) return;
    _stopped = true;
    try {
      await _tts.stop();
    } catch (_) {}
    if (!_disposed) {
      status.value = TtsStatus.idle;
      currentIndex.value = -1;
    }
  }

  /// 调节语速（0.2 ~ 1.0），立即对引擎生效。
  Future<void> setRate(double value) async {
    final clamped = value.clamp(minRate, maxRate).toDouble();
    _rate = clamped;
    if (_disposed) return;
    try {
      await _tts.setSpeechRate(clamped);
    } catch (_) {}
  }

  void _finish() {
    _stopped = true;
    if (_disposed) return;
    status.value = TtsStatus.idle;
    currentIndex.value = -1;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _stopped = true;
    try {
      _tts.stop();
    } catch (_) {}
    isAvailable.dispose();
    status.dispose();
    currentIndex.dispose();
  }
}
