import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'offline_tts_service.dart';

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
      runs.add(
        TtsSentence(text: trimmed, start: start, end: start + trimmed.length),
      );
    }
  }
  return runs;
}

enum TtsStatus { idle, speaking, paused }

/// 封装 flutter_tts 的按句朗读服务。
///
/// 设计要点（针对各平台插件不回调 / 不返回结果的常见问题）：
/// - 不使用 awaitSpeakCompletion（Windows 端在重复 stop 时会重复提交结果，
///   且部分引擎失败时 Future 永远不返回），改为完成/取消/错误回调驱动，
///   并叠加逐句看门狗兜底，保证任何情况下都不会「卡在第一句没声音」。
/// - Web 端直接判定不可用，不调用任何平台方法，避免 MissingPluginException。
/// - 所有平台调用均带超时与 try/catch，异常转为不可用或静默跳过。
class TtsService {
  TtsService();

  final FlutterTts _tts = FlutterTts();

  /// 内置离线语音引擎（不依赖系统中文语音包）。
  final OfflineTtsEngine offline = OfflineTtsEngine();

  bool get offlineReady => offline.isReady;

  /// 朗读是否可用（引擎初始化成功；Web 端恒为 false）。
  final ValueNotifier<bool> isAvailable = ValueNotifier<bool>(false);

  /// 当前朗读状态。
  final ValueNotifier<TtsStatus> status = ValueNotifier<TtsStatus>(
    TtsStatus.idle,
  );

  /// 当前正在朗读的句子索引，-1 表示未在朗读。
  final ValueNotifier<int> currentIndex = ValueNotifier<int>(-1);

  /// 最近一次朗读失败原因。UI 读取后应把它重置为 null。
  final ValueNotifier<String?> error = ValueNotifier<String?>(null);

  /// 是否未检测到中文语音包。仅作为提示，不阻塞朗读，也不会自动弹窗。
  final ValueNotifier<bool> chineseVoiceMissing = ValueNotifier<bool>(false);

  List<String> _sentences = const <String>[];
  int _index = 0;
  bool _stopped = true;
  bool _paused = false;
  bool _disposed = false;
  bool _initialized = false;

  /// 是否已经向引擎提交了当前句、正在等待完成回调。
  bool _utteranceActive = false;

  /// 当前句提交时间，用于忽略 stop / 跳转后迟到的旧回调。
  DateTime? _utteranceStartedAt;

  /// 当前句连续未收到完成回调 / 提交失败的次数。
  int _failureStreak = 0;

  /// speak 返回 0 时的重试次数。
  int _speakRetry = 0;

  Timer? _watchdog;

  /// 正常语速（Android / iOS / Windows 下 0.5 为正常）。
  static const double normalRate = 0.5;
  static const double minRate = 0.2;
  static const double maxRate = 1.0;

  double _rate = normalRate;

  /// 当前语速（0.2 ~ 1.0）。
  double get rate => _rate;

  /// 当前章节的句子总数。
  int get sentenceCount => _sentences.length;

  /// 初始化引擎。失败或超时都只标记不可用，不会让调用方长时间等待。
  Future<void> init() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    // 离线引擎独立初始化：已安装则后台加载模型，不影响系统语音初始化。
    unawaited(offline.init());
    if (kIsWeb) {
      isAvailable.value = false;
      return;
    }
    try {
      await _call(_tts.setVolume(1.0));
      await _call(_tts.setPitch(1.0));
      await _call(_tts.setSpeechRate(_rate));
      _bindHandlers();
      final chineseReady = await _selectChineseVoice();
      if (_disposed) return;
      isAvailable.value = true;
      // 初始化阶段引擎可能还没就绪，检测失败先只记录，不弹提示；
      // 真正开始朗读时会再确认一次，避免误报打扰阅读。
      chineseVoiceMissing.value = !chineseReady;
    } catch (_) {
      if (_disposed) return;
      // 初始化失败同样不在打开书籍时弹窗，等用户点朗读时再提示。
      isAvailable.value = false;
    }
  }

  /// 再次确认中文语音是否可用（朗读开始时调用）。
  ///
  /// 返回 true 表示中文语音可用；部分设备初始化瞬间 `setLanguage` 会返回 0，
  /// 这里重试可以避免启动时误判。
  Future<bool> ensureChineseVoice() async {
    if (_disposed) return false;
    final ready = await _selectChineseVoice();
    if (_disposed) return ready;
    chineseVoiceMissing.value = !ready;
    return ready;
  }

  /// 优先选择中文语音；返回是否成功选中 zh 语音。
  Future<bool> _selectChineseVoice() async {
    // 依次尝试 zh-CN / zh：部分 Android 引擎对 zh-CN 返回
    // LANG_COUNTRY_AVAILABLE，flutter_tts 会误判为 0，退到基础语言可正常切换。
    for (final tag in const ['zh-CN', 'zh']) {
      try {
        final result = await _call(_tts.setLanguage(tag));
        if (result == 1) return true;
      } catch (_) {
        // 某些平台/引擎该调用会抛错，继续尝试。
      }
    }
    // 部分引擎 setLanguage 返回 0，但语言本身可用（如 zh-CN 仅国家级可用）。
    for (final tag in const ['zh-CN', 'zh']) {
      try {
        final ok = await _call(_tts.isLanguageAvailable(tag));
        if (ok == true) return true;
      } catch (_) {
        // Windows / Web 等平台未实现该接口，忽略。
      }
    }
    // 按语音列表精准选择中文语音。
    try {
      final voices = await _call(_tts.getVoices);
      if (voices is List) {
        for (final voice in voices) {
          if (voice is! Map) continue;
          final locale = voice['locale']?.toString() ?? '';
          final name = voice['name']?.toString() ?? '';
          if (!locale.toLowerCase().startsWith('zh') || name.isEmpty) {
            continue;
          }
          final picked = await _call(
            _tts.setVoice(<String, String>{'name': name, 'locale': locale}),
          );
          if (picked == 1) return true;
        }
      }
    } catch (_) {
      // getVoices 在部分平台不可用，忽略。
    }
    // 最后以语言列表兜底：只要系统声明支持中文，就不提示缺少语音包。
    try {
      final languages = await _call(_tts.getLanguages);
      if (languages is List &&
          languages.whereType<String>().any(
            (lang) => lang.toLowerCase().startsWith('zh'),
          )) {
        return true;
      }
    } catch (_) {
      // 语言列表在部分平台不可用，忽略。
    }
    return false;
  }

  void _bindHandlers() {
    _tts.setStartHandler(() {
      if (_disposed || _stopped || _paused) return;
      status.value = TtsStatus.speaking;
      _armWatchdog();
    });
    _tts.setCompletionHandler(_onUtteranceFinished);
    _tts.setCancelHandler(_onUtteranceCancelled);
    _tts.setErrorHandler((_) => _onSpeakFailure('语音引擎朗读出错'));
    _tts.setPauseHandler(() {
      if (!_disposed && !_stopped) status.value = TtsStatus.paused;
    });
    _tts.setContinueHandler(() {
      if (!_disposed && !_stopped && !_paused) {
        status.value = TtsStatus.speaking;
      }
    });
    // Android / iOS 会持续上报进度，用进度重置看门狗，避免长句被误判超时。
    _tts.setProgressHandler((_, _, _, _) {
      if (!_disposed && !_stopped && !_paused) {
        _failureStreak = 0;
        _armWatchdog();
      }
    });
  }

  /// 从第 [startIndex] 句开始顺序朗读 [sentences]。
  Future<void> speakSentences(
    List<String> sentences, {
    int startIndex = 0,
  }) async {
    if (_disposed || sentences.isEmpty) return;
    if (!isAvailable.value && !offlineReady) return;
    if (chineseVoiceMissing.value) {
      // 后台再确认一次中文语音，避免初始化瞬间误判；不阻塞朗读。
      unawaited(ensureChineseVoice());
    }
    await stop();
    if (_disposed) return;
    _sentences = List<String>.of(sentences);
    _index = startIndex.clamp(0, _sentences.length - 1);
    _stopped = false;
    _paused = false;
    _utteranceActive = false;
    _utteranceStartedAt = null;
    _failureStreak = 0;
    _speakRetry = 0;
    error.value = null;
    unawaited(_speakCurrent());
  }

  Future<void> _speakCurrent() async {
    if (_disposed || _stopped) return;
    if (_index < 0 || _index >= _sentences.length) {
      _finish();
      return;
    }
    if (offlineReady) {
      await _speakOffline();
      return;
    }
    _paused = false;
    _utteranceActive = true;
    _utteranceStartedAt = DateTime.now();
    currentIndex.value = _index;
    status.value = TtsStatus.speaking;
    _armWatchdog();
    try {
      final result = await _call(_tts.speak(_sentences[_index]));
      if (_disposed || _stopped || _paused) return;
      if (result == 0) {
        // 引擎拒绝（常见于引擎未就绪或上一句尚未真正结束）。
        _utteranceActive = false;
        if (_speakRetry < 2) {
          _speakRetry++;
          await Future<void>.delayed(const Duration(milliseconds: 350));
          if (_disposed || _stopped || _paused) return;
          unawaited(_speakCurrent());
        } else {
          _speakRetry = 0;
          _onSpeakFailure('语音引擎未接受朗读请求');
        }
      }
    } catch (_) {
      _onSpeakFailure('语音引擎调用失败');
    }
  }

  /// 用内置离线引擎朗读当前句：播放结束即视为本句完成。
  Future<void> _speakOffline() async {
    _paused = false;
    _utteranceActive = true;
    // 播放完成事件可靠，置空提交时间以跳过 250ms 迟到回调过滤。
    _utteranceStartedAt = null;
    currentIndex.value = _index;
    status.value = TtsStatus.speaking;
    _armWatchdog();
    try {
      final next = _index + 1 < _sentences.length
          ? _sentences[_index + 1]
          : null;
      await offline.speak(_sentences[_index], nextText: next);
    } catch (_) {
      _onSpeakFailure('离线朗读失败');
      return;
    }
    if (_disposed || _stopped || _paused || !_utteranceActive) return;
    _watchdog?.cancel();
    _onUtteranceFinished();
  }

  /// 完成回调：推进到下一句。
  void _onUtteranceFinished() {
    if (_disposed || _stopped || _paused) return;
    if (!_utteranceActive) return; // 忽略停止/跳转后的迟到回调
    final startedAt = _utteranceStartedAt;
    if (startedAt != null &&
        DateTime.now().difference(startedAt).inMilliseconds < 250) {
      // 刚提交就收到完成：多为上一句停止时迟到的回调，忽略。
      return;
    }
    _utteranceActive = false;
    _failureStreak = 0;
    _speakRetry = 0;
    _watchdog?.cancel();
    _index++;
    if (_index >= _sentences.length) {
      _finish();
      return;
    }
    unawaited(_speakCurrent());
  }

  /// 取消回调：可能是主动 stop、跳转，也可能是系统抢占音频焦点。
  ///
  /// 这里不改变状态：主动 stop 会被 [_stopped] 忽略，系统中断则交给
  /// 看门狗在超时后推进，避免旧回调把刚开始的新句子误判为失败。
  void _onUtteranceCancelled() {}

  /// 单句失败：连续失败过多则停止并提示，否则跳到下一句继续。
  void _onSpeakFailure(String message) {
    if (_disposed || _stopped || _paused) return;
    _utteranceActive = false;
    _watchdog?.cancel();
    _failureStreak++;
    if (_failureStreak >= 3) {
      _failureStreak = 0;
      error.value = '$message，已停止朗读';
      _finish();
      return;
    }
    _index++;
    if (_index >= _sentences.length) {
      _finish();
      return;
    }
    unawaited(_speakCurrent());
  }

  /// 看门狗：按句子长度与语速估算最长朗读时间，超时视为本句结束。
  void _armWatchdog() {
    _watchdog?.cancel();
    if (_disposed || _stopped || _paused) return;
    final text = (_index >= 0 && _index < _sentences.length)
        ? _sentences[_index]
        : '';
    final rate = _rate <= 0 ? normalRate : _rate;
    // 中文约 3~6 字/秒；按偏慢的速度估算并留 10 秒缓冲。
    final charsPerSecond = 3.0 * (rate / normalRate);
    final millis = (text.length / charsPerSecond * 1000).round() + 10000;
    _watchdog = Timer(Duration(milliseconds: millis.clamp(10000, 300000)), () {
      if (_disposed || _stopped || _paused) return;
      if (!_utteranceActive) return;
      _utteranceActive = false;
      _onSpeakFailure('语音引擎无响应');
    });
  }

  /// 暂停。仅在朗读中生效。
  Future<void> pause() async {
    if (_disposed || status.value != TtsStatus.speaking) return;
    _paused = true;
    _watchdog?.cancel();
    if (offlineReady) {
      try {
        await offline.pause();
      } catch (_) {}
    } else {
      try {
        await _call(_tts.pause());
      } catch (_) {}
    }
    if (!_disposed && !_stopped) status.value = TtsStatus.paused;
  }

  /// 恢复。暂停后重读当前句（各平台 resume 行为不一致，重读最稳）。
  Future<void> resume() async {
    if (_disposed || status.value != TtsStatus.paused) return;
    if (_index < 0 || _index >= _sentences.length) return;
    _paused = false;
    _utteranceActive = true;
    _utteranceStartedAt = DateTime.now();
    status.value = TtsStatus.speaking;
    if (offlineReady) {
      _armWatchdog();
      try {
        await offline.resume();
      } catch (_) {
        unawaited(_speakCurrent());
      }
      return;
    }
    _armWatchdog();
    try {
      // Android：同文本会从暂停位置继续；Windows：走 continuePlay。
      final result = await _call(_tts.speak(_sentences[_index]));
      if (result == 0) {
        // 继续失败则从头重读当前句。
        unawaited(_speakCurrent());
      }
    } catch (_) {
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
    if (_disposed) return;
    _stopped = true;
    _utteranceActive = false;
    _watchdog?.cancel();
    try {
      if (offlineReady) {
        await offline.stop();
      } else {
        await _call(_tts.stop());
      }
    } catch (_) {}
    if (_disposed) return;
    _index = target;
    _stopped = false;
    _paused = false;
    _failureStreak = 0;
    _speakRetry = 0;
    status.value = TtsStatus.speaking;
    currentIndex.value = _index;
    unawaited(_speakCurrent());
  }

  /// 停止朗读并重置状态。退出阅读器 / 切章 / dispose 均调用。
  Future<void> stop() async {
    if (_disposed) return;
    _stopped = true;
    _paused = false;
    _utteranceActive = false;
    _utteranceStartedAt = null;
    _watchdog?.cancel();
    try {
      if (offlineReady) {
        await offline.stop();
      } else {
        await _call(_tts.stop());
      }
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
    offline.setRate(clamped);
    try {
      await _call(_tts.setSpeechRate(clamped));
    } catch (_) {}
    if (!_disposed && !_stopped && !_paused && _utteranceActive) {
      _armWatchdog();
    }
  }

  void _finish() {
    _stopped = true;
    _paused = false;
    _utteranceActive = false;
    _utteranceStartedAt = null;
    _watchdog?.cancel();
    if (_disposed) return;
    status.value = TtsStatus.idle;
    currentIndex.value = -1;
  }

  /// 给平台调用加超时，避免引擎未初始化时 Future 永远不返回。
  Future<T> _call<T>(Future<T> future) {
    return future.timeout(const Duration(seconds: 6));
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _stopped = true;
    _watchdog?.cancel();
    try {
      _tts.stop();
    } catch (_) {}
    unawaited(offline.dispose());
    isAvailable.dispose();
    status.dispose();
    currentIndex.dispose();
    error.dispose();
    chineseVoiceMissing.dispose();
  }
}
