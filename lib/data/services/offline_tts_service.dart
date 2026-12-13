import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'onnx_runtime_preload.dart';

/// 离线语音包状态。
enum OfflineTtsPhase {
  checking,
  notInstalled,
  downloading,
  extracting,
  ready,
  error,
}

/// 一个可选的离线发音人。
class OfflineVoice {
  const OfflineVoice({
    required this.id,
    required this.name,
    required this.description,
    required this.hfRepo,
    required this.files,
    this.archiveName,
    this.archiveBytes = 0,
  });

  final String id;
  final String name;
  final String description;

  /// HuggingFace 仓库（逐文件下载，国内走 hf-mirror 镜像）。
  final String hfRepo;

  /// 需要下载的文件（文件名 -> 字节数）。
  final Map<String, int> files;

  /// GitHub 压缩包文件名（仅用于兜底，可为空）。
  final String? archiveName;
  final int archiveBytes;

  int get totalBytes => files.values.fold<int>(0, (sum, size) => sum + size);

  String get sizeLabel {
    final mb = totalBytes / (1024 * 1024);
    return mb >= 100 ? '${mb.round()}MB' : '${mb.toStringAsFixed(0)}MB';
  }
}

/// 离线语音引擎（sherpa-onnx + VITS 中文模型）。
///
/// - 内置多个发音人，用户选择后再下载，下载完成完全离线；
/// - 模型加载与语音合成在独立 isolate 中执行，不阻塞 UI；
/// - 支持下一句预合成，避免逐句朗读之间出现明显停顿。
class OfflineTtsEngine {
  OfflineTtsEngine();

  /// 内置发音人列表。
  static const List<OfflineVoice> voices = <OfflineVoice>[
    OfflineVoice(
      id: 'aishell3',
      name: '小艾',
      description: '女声 · 轻快清晰（8kHz）',
      hfRepo: 'csukuangfj/vits-zh-aishell3',
      files: <String, int>{
        'vits-aishell3.int8.onnx': 39870124,
        'tokens.txt': 1671,
        'lexicon.txt': 2042943,
        'date.fst': 59154,
        'number.fst': 64482,
        'phone.fst': 88630,
        'new_heteronym.fst': 21974,
      },
      archiveName: 'vits-icefall-zh-aishell3.tar.bz2',
      archiveBytes: 31559701,
    ),
    OfflineVoice(
      id: 'fanchen',
      name: '繁花',
      description: '女声 · 自然（22kHz）',
      hfRepo: 'csukuangfj/vits-zh-hf-fanchen-C',
      files: <String, int>{
        'vits-zh-hf-fanchen-C.onnx': 121266652,
        'tokens.txt': 331,
        'lexicon.txt': 2457843,
        'date.fst': 59154,
        'number.fst': 64482,
        'phone.fst': 88630,
        'new_heteronym.fst': 21974,
      },
    ),
    OfflineVoice(
      id: 'theresa',
      name: '特蕾莎',
      description: '女声 · 温柔（22kHz）',
      hfRepo: 'csukuangfj/vits-zh-hf-theresa',
      files: <String, int>{
        'theresa.onnx': 121913906,
        'tokens.txt': 268,
        'lexicon.txt': 2764076,
        'date.fst': 59154,
        'number.fst': 64482,
        'phone.fst': 88630,
        'new_heteronym.fst': 21974,
      },
    ),
    OfflineVoice(
      id: 'xiaomaiiwn',
      name: '小美',
      description: '粤语 · 方言（22kHz）',
      hfRepo: 'csukuangfj/vits-cantonese-hf-xiaomaiiwn',
      files: <String, int>{
        'vits-cantonese-hf-xiaomaiiwn.onnx': 114059955,
        'tokens.txt': 529,
        'lexicon.txt': 294061,
        'rule.fst': 64482,
      },
    ),
    OfflineVoice(
      id: 'zh-ll',
      name: '云朗',
      description: '男声 · 沉稳（22kHz）',
      hfRepo: 'csukuangfj/sherpa-onnx-vits-zh-ll',
      files: <String, int>{
        'model.onnx': 121100803,
        'tokens.txt': 331,
        'lexicon.txt': 376868,
        'date.fst': 59154,
        'number.fst': 64482,
        'phone.fst': 88630,
        'new_heteronym.fst': 21974,
      },
    ),
  ];

  static OfflineVoice voiceById(String id) =>
      voices.firstWhere((voice) => voice.id == id, orElse: () => voices.first);

  final ValueNotifier<OfflineTtsPhase> phase = ValueNotifier<OfflineTtsPhase>(
    OfflineTtsPhase.checking,
  );

  /// 下载 / 解压进度，0~1。
  final ValueNotifier<double> progress = ValueNotifier<double>(0);

  /// 最近一次错误信息。
  final ValueNotifier<String?> error = ValueNotifier<String?>(null);

  OfflineVoice _voice = voices.first;
  String? _rootDir;
  SendPort? _worker;
  ReceivePort? _receive;
  final Map<int, Completer<_SynthAudio>> _pending =
      <int, Completer<_SynthAudio>>{};
  int _nextId = 1;
  int _sampleRate = 22050;
  double _speed = 1.0;
  bool _disposed = false;
  bool _cancelDownload = false;

  AudioPlayer? _player;
  StreamSubscription<PlayerState>? _playerSub;
  Completer<void>? _playbackDone;
  bool _playing = false;
  String? _tempWav;

  String? _prefetchText;
  Future<_SynthAudio>? _prefetchFuture;

  OfflineVoice get voice => _voice;

  bool get isReady => phase.value == OfflineTtsPhase.ready;

  Future<String> _ttsRoot() async {
    if (_rootDir != null) return _rootDir!;
    final support = await getApplicationSupportDirectory();
    final dir = p.join(support.path, 'tts');
    await Directory(dir).create(recursive: true);
    _rootDir = dir;
    return dir;
  }

  Future<String> _voiceRoot([String? id]) async {
    final dir = p.join(await _ttsRoot(), id ?? _voice.id);
    await Directory(dir).create(recursive: true);
    return dir;
  }

  /// 检查本地是否已安装，已安装则加载引擎。
  Future<void> init() async {
    if (_disposed) return;
    try {
      await _readSelectedVoice();
      final dir = await _voiceRoot();
      final installed = await _isInstalled(dir);
      if (!installed) {
        phase.value = OfflineTtsPhase.notInstalled;
        return;
      }
      await _loadEngine(dir);
      phase.value = OfflineTtsPhase.ready;
    } catch (e) {
      phase.value = OfflineTtsPhase.error;
      error.value = '离线语音引擎加载失败：$e';
    }
  }

  Future<void> _readSelectedVoice() async {
    try {
      final file = File(p.join(await _ttsRoot(), 'selected_voice.txt'));
      if (!file.existsSync()) return;
      final id = file.readAsStringSync().trim();
      if (id.isEmpty) return;
      _voice = voiceById(id);
    } catch (_) {}
  }

  Future<void> _writeSelectedVoice(String id) async {
    try {
      final file = File(p.join(await _ttsRoot(), 'selected_voice.txt'));
      await file.writeAsString(id, flush: true);
    } catch (_) {}
  }

  /// 判断某个发音人是否已下载完整。
  Future<bool> isVoiceInstalled(String id) async {
    final dir = p.join(await _ttsRoot(), id);
    return _isInstalled(dir);
  }

  /// 切换发音人：未下载时只记录选择，等待下载。
  Future<void> selectVoice(String id) async {
    final next = voiceById(id);
    if (next.id == _voice.id && isReady) return;
    _voice = next;
    await _writeSelectedVoice(next.id);
    await stop();
    await _resetEngine();
    _prefetchText = null;
    _prefetchFuture = null;
    final dir = await _voiceRoot();
    if (await _isInstalled(dir)) {
      phase.value = OfflineTtsPhase.checking;
      try {
        await _loadEngine(dir);
        phase.value = OfflineTtsPhase.ready;
      } catch (e) {
        phase.value = OfflineTtsPhase.error;
        error.value = '离线语音引擎加载失败：$e';
      }
    } else {
      phase.value = OfflineTtsPhase.notInstalled;
    }
  }

  Future<bool> _isInstalled(String dir) async {
    final model = await _findModelFile(dir);
    if (model == null) return false;
    final tokens = File(p.join(dir, 'tokens.txt'));
    final lexicon = File(p.join(dir, 'lexicon.txt'));
    return tokens.existsSync() && lexicon.existsSync();
  }

  Future<String?> _findModelFile(String dir) async {
    final directory = Directory(dir);
    if (!directory.existsSync()) return null;
    final files = directory
        .listSync()
        .whereType<File>()
        .map((f) => f.path)
        .where((path) => path.toLowerCase().endsWith('.onnx'))
        .toList();
    if (files.isEmpty) return null;
    // 优先 int8（体积小、速度快），其次 float32。
    files.sort((a, b) {
      final ai = a.toLowerCase().contains('int8') ? 0 : 1;
      final bi = b.toLowerCase().contains('int8') ? 0 : 1;
      return ai.compareTo(bi);
    });
    return files.first;
  }

  /// 下载并安装当前发音人，完成后自动加载。
  ///
  /// 优先从 HuggingFace 镜像逐文件下载（速度快、无需解压）；
  /// 失败后再退回 GitHub Release 的 tar.bz2 压缩包。
  Future<void> downloadModel({void Function(double value)? onProgress}) async {
    if (_disposed) return;
    _cancelDownload = false;
    error.value = null;
    await stop();
    await _resetEngine();
    _prefetchText = null;
    _prefetchFuture = null;
    final dir = await _voiceRoot();
    phase.value = OfflineTtsPhase.downloading;
    progress.value = 0;
    final voice = _voice;
    try {
      Object? hfError;
      try {
        await _downloadFromHf(dir);
        // 先确认模型能真正加载，失败则自动改走压缩包回退。
        await _loadEngine(dir);
      } catch (e) {
        hfError = e;
        if (_cancelDownload || _disposed) return;
        await _resetEngine();
        for (final name in voice.files.keys) {
          try {
            final file = File(p.join(dir, name));
            if (file.existsSync()) file.deleteSync();
          } catch (_) {}
        }
        if (voice.archiveName == null) rethrow;
        await _downloadFromArchive(dir, hfError);
        await _loadEngine(dir);
      }
      if (_cancelDownload || _disposed) return;
      if (onProgress != null) onProgress(progress.value);
      phase.value = OfflineTtsPhase.ready;
      progress.value = 1;
    } catch (e) {
      phase.value = OfflineTtsPhase.error;
      error.value = '离线语音包安装失败：$e';
      rethrow;
    }
  }

  /// 释放当前合成 isolate，便于换模型重试。
  Future<void> _resetEngine() async {
    _worker?.send(<String, Object>{'type': 'dispose'});
    _receive?.close();
    _receive = null;
    _worker = null;
    _initCompleter = null;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('离线语音引擎已重置'));
      }
    }
    _pending.clear();
  }

  /// 从本地文件安装离线语音包（用于网络下载失败时手动导入）。
  Future<void> installFromArchive(File archiveFile) async {
    if (_disposed) return;
    error.value = null;
    final dir = await _voiceRoot();
    phase.value = OfflineTtsPhase.extracting;
    progress.value = 0;
    try {
      await _extract(archiveFile, dir);
      await _loadEngine(dir);
      phase.value = OfflineTtsPhase.ready;
      progress.value = 1;
    } catch (e) {
      phase.value = OfflineTtsPhase.error;
      error.value = '离线语音包安装失败：$e';
      rethrow;
    }
  }

  List<String> get _hfBases => <String>[
    'https://hf-mirror.com/${_voice.hfRepo}/resolve/main/',
    'https://huggingface.co/${_voice.hfRepo}/resolve/main/',
  ];

  List<String> get _mirrors {
    final archive = _voice.archiveName;
    if (archive == null) return const <String>[];
    final url =
        'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/'
        '$archive';
    return <String>[
      'https://gh-proxy.com/$url',
      'https://ghproxy.net/$url',
      'https://ghfast.top/$url',
      url,
    ];
  }

  Future<void> _downloadFromHf(String dir) async {
    final voice = _voice;
    final total = voice.totalBytes;
    var completed = 0;
    for (final entry in voice.files.entries) {
      if (_disposed || _cancelDownload) return;
      final target = File(p.join(dir, entry.key));
      if (target.existsSync() && target.lengthSync() == entry.value) {
        completed += entry.value;
        progress.value = completed / total;
        continue;
      }
      final part = File('${target.path}.part');
      Object? lastError;
      for (final base in _hfBases) {
        try {
          await _downloadFile(
            '$base${entry.key}',
            part,
            expectedBytes: entry.value,
            completedBase: completed,
            totalBytes: total,
          );
          if (part.existsSync()) part.renameSync(target.path);
          lastError = null;
          break;
        } catch (e) {
          lastError = e;
          try {
            if (part.existsSync()) part.deleteSync();
          } catch (_) {}
          if (_cancelDownload || _disposed) return;
        }
      }
      if (lastError != null) {
        throw Exception('${entry.key} 下载失败：$lastError');
      }
      completed += entry.value;
      progress.value = completed / total;
    }
  }

  Future<void> _downloadFromArchive(String dir, Object? hfError) async {
    final archive = File(await _archivePath());
    Object? lastError;
    for (final url in _mirrors) {
      if (_disposed || _cancelDownload) return;
      try {
        await _downloadFile(url, archive, expectedBytes: _voice.archiveBytes);
        lastError = null;
        break;
      } catch (e) {
        lastError = e;
        try {
          if (archive.existsSync()) archive.deleteSync();
        } catch (_) {}
        if (_cancelDownload || _disposed) return;
      }
    }
    if (lastError != null) {
      throw Exception('镜像下载失败（HF：$hfError；GitHub：$lastError）');
    }
    if (_cancelDownload || _disposed) return;
    phase.value = OfflineTtsPhase.extracting;
    progress.value = 0;
    await _extract(archive, dir);
    if (archive.existsSync()) {
      try {
        archive.deleteSync();
      } catch (_) {}
    }
  }

  Future<String> _archivePath() async {
    final dir = await _ttsRoot();
    return p.join(dir, _voice.archiveName ?? '${_voice.id}.tar.bz2');
  }

  void cancelDownload() {
    _cancelDownload = true;
  }

  Future<void> _downloadFile(
    String url,
    File target, {
    int expectedBytes = 0,
    int completedBase = 0,
    int totalBytes = 0,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set('User-Agent', 'jinggeyuedu');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final total = totalBytes > 0
          ? totalBytes
          : expectedBytes > 0
          ? expectedBytes
          : response.contentLength;
      final sink = target.openWrite();
      var received = 0;
      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 20),
        )) {
          if (_disposed || _cancelDownload) {
            throw const HttpException('已取消');
          }
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            progress.value = ((completedBase + received) / total).clamp(
              0.0,
              1.0,
            );
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (received < 1024) {
        throw const HttpException('下载内容为空');
      }
      if (expectedBytes > 0 && received != expectedBytes) {
        throw HttpException('文件不完整（$received/$expectedBytes 字节）');
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _extract(File archiveFile, String targetDir) async {
    await extractArchive(
      archiveFile,
      targetDir,
      isCancelled: () => _disposed || _cancelDownload,
      onProgress: (value) => progress.value = value,
    );
    if (await _findModelFile(targetDir) == null) {
      throw Exception('语音包解压后缺少模型文件');
    }
  }

  /// 流式解压 tar.bz2（避免把 200MB 内容读进内存），跳过可选的大文件。
  static Future<void> extractArchive(
    File archiveFile,
    String targetDir, {
    bool Function()? isCancelled,
    void Function(double value)? onProgress,
  }) async {
    final input = InputFileStream(archiveFile.path);
    try {
      final stream = BZip2Decoder().decodeLazy(input);
      final archive = TarDecoder().decodeStream(stream);
      final files = archive.files;
      for (var i = 0; i < files.length; i++) {
        if (isCancelled?.call() ?? false) return;
        final file = files[i];
        if (!file.isFile) continue;
        // rule.far 解压后有 170MB+，且属于可选规则集合，跳过以节省空间与时间。
        if (file.name.toLowerCase().endsWith('.far')) continue;
        final outPath = p.join(targetDir, p.basename(file.name));
        final out = OutputFileStream(outPath);
        try {
          file.writeContent(out);
        } finally {
          out.closeSync();
        }
        onProgress?.call((i + 1) / math.max(1, files.length));
      }
    } finally {
      input.closeSync();
    }
  }

  Future<void> _loadEngine(String dir) async {
    final model = await _findModelFile(dir);
    if (model == null) {
      throw Exception('未找到模型文件');
    }
    final tokens = p.join(dir, 'tokens.txt');
    final lexiconFile = File(p.join(dir, 'lexicon.txt'));
    final lexicon = lexiconFile.existsSync() ? lexiconFile.path : '';
    final allFiles = Directory(dir)
        .listSync()
        .whereType<File>()
        .map((f) => f.path)
        .toList();
    final fsts =
        allFiles.where((f) => f.toLowerCase().endsWith('.fst')).toList()
          ..sort();
    final fars =
        allFiles.where((f) => f.toLowerCase().endsWith('.far')).toList()
          ..sort();
    final receive = ReceivePort();
    _receive = receive;
    final ready = Completer<SendPort>();
    receive.listen((message) {
      if (_worker == null) {
        _worker = message as SendPort;
        if (!ready.isCompleted) ready.complete(message);
        return;
      }
      if (message is Map) _handleMessage(message);
    });
    await Isolate.spawn(_ttsWorkerMain, receive.sendPort);
    final port = await ready.future.timeout(const Duration(seconds: 15));
    final initDone = Completer<void>();
    _initCompleter = initDone;
    port.send(<String, Object>{
      'type': 'init',
      'model': model,
      'tokens': tokens,
      'lexicon': lexicon,
      'ruleFsts': fsts.join(','),
      'ruleFars': fars.join(','),
      'threads': 2,
    });
    await initDone.future.timeout(const Duration(seconds: 60));
  }

  Completer<void>? _initCompleter;

  void _handleMessage(Map message) {
    final type = message['type'];
    if (type == 'ready') {
      _sampleRate = (message['sampleRate'] as num?)?.toInt() ?? 22050;
      if (_initCompleter != null && !_initCompleter!.isCompleted) {
        _initCompleter!.complete();
      }
      return;
    }
    if (type == 'initError') {
      final done = _initCompleter;
      if (done != null && !done.isCompleted) {
        done.completeError(Exception('${message['error']}'));
      }
      return;
    }
    final id = (message['id'] as num?)?.toInt();
    if (id == null) return;
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return;
    if (type == 'audio') {
      final data = message['samples'] as TransferableTypedData;
      final samples = data.materialize().asFloat32List();
      completer.complete(
        _SynthAudio(
          samples: samples,
          sampleRate: (message['sampleRate'] as num?)?.toInt() ?? _sampleRate,
        ),
      );
    } else {
      completer.completeError(Exception('${message['error']}'));
    }
  }

  /// 语速映射：系统朗读 0.5 为正常，离线引擎 1.0 为正常。
  void setRate(double rate) {
    _speed = (0.5 + rate).clamp(0.6, 1.6).toDouble();
  }

  /// 合成并播放一句，Future 在播放完成（或被打断）后结束。
  ///
  /// [nextText] 会在当前句播放期间预合成，下一句可直接播放，
  /// 避免逐句朗读之间出现明显停顿。
  Future<void> speak(String text, {String? nextText}) async {
    if (_worker == null) throw StateError('离线语音引擎未就绪');
    _SynthAudio audio;
    final prefetched = _prefetchFuture;
    if (_prefetchText == text && prefetched != null) {
      audio = await prefetched;
    } else {
      audio = await _synthesize(text);
    }
    _prefetchText = null;
    _prefetchFuture = null;
    if (_disposed || audio.samples.isEmpty) return;
    final done = Completer<void>();
    _playbackDone = done;
    _playing = true;
    final player = _player ??= _createPlayer();
    final path = await _writeWav(audio);
    try {
      await player.stop();
      await player.play(DeviceFileSource(path));
    } catch (e) {
      _playing = false;
      _playbackDone = null;
      rethrow;
    }
    if (nextText != null && nextText.trim().isNotEmpty) {
      _prefetchText = nextText;
      _prefetchFuture = _synthesize(nextText);
      // 预取失败不能影响当前句播放；用空音频占位。
      _prefetchFuture = _prefetchFuture!.catchError(
        (_) => _SynthAudio(samples: Float32List(0), sampleRate: _sampleRate),
      );
    }
    await done.future;
    final pending = _prefetchFuture;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
    }
  }

  Future<_SynthAudio> _synthesize(String text) {
    final worker = _worker;
    if (worker == null) {
      throw StateError('离线语音引擎未就绪');
    }
    final id = _nextId++;
    final completer = Completer<_SynthAudio>();
    _pending[id] = completer;
    worker.send(<String, Object>{
      'type': 'synth',
      'id': id,
      'text': text,
      'speed': _speed,
    });
    return completer.future;
  }

  Future<String> _writeWav(_SynthAudio audio) async {
    final wav = buildWavBytes(audio.samples, audio.sampleRate);
    final tempDir = await getTemporaryDirectory();
    final path = p.join(
      tempDir.path,
      'jingge_tts_${DateTime.now().microsecondsSinceEpoch}.wav',
    );
    final file = File(path);
    await file.writeAsBytes(wav, flush: true);
    final previous = _tempWav;
    _tempWav = path;
    if (previous != null) {
      try {
        await File(previous).delete();
      } catch (_) {}
    }
    return path;
  }

  AudioPlayer _createPlayer() {
    final player = AudioPlayer();
    _playerSub = player.onPlayerStateChanged.listen((state) {
      if (state == PlayerState.completed) {
        _playing = false;
        final done = _playbackDone;
        if (done != null && !done.isCompleted) done.complete();
      }
    });
    return player;
  }

  Future<void> pause() async {
    if (!_playing) return;
    await _player?.pause();
  }

  Future<void> resume() async {
    if (_playing) {
      await _player?.resume();
    }
  }

  Future<void> stop() async {
    final done = _playbackDone;
    if (done != null && !done.isCompleted) done.complete();
    _playbackDone = null;
    _playing = false;
    try {
      await _player?.stop();
    } catch (_) {}
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    cancelDownload();
    await stop();
    await _playerSub?.cancel();
    _playerSub = null;
    try {
      await _player?.dispose();
    } catch (_) {}
    _player = null;
    _worker?.send(<String, Object>{'type': 'dispose'});
    _receive?.close();
    _receive = null;
    _worker = null;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('离线语音引擎已释放'));
      }
    }
    _pending.clear();
    final temp = _tempWav;
    if (temp != null) {
      try {
        File(temp).deleteSync();
      } catch (_) {}
    }
    phase.dispose();
    progress.dispose();
    error.dispose();
  }

  /// 把 [-1,1] 的采样转成 16bit 单声道 WAV。
  static Uint8List buildWavBytes(Float32List samples, int sampleRate) {
    final dataLength = samples.length * 2;
    final bytes = Uint8List(44 + dataLength);
    final view = ByteData.view(bytes.buffer);
    void writeString(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        bytes[offset + i] = value.codeUnitAt(i);
      }
    }

    writeString(0, 'RIFF');
    view.setUint32(4, 36 + dataLength, Endian.little);
    writeString(8, 'WAVE');
    writeString(12, 'fmt ');
    view.setUint32(16, 16, Endian.little);
    view.setUint16(20, 1, Endian.little);
    view.setUint16(22, 1, Endian.little);
    view.setUint32(24, sampleRate, Endian.little);
    view.setUint32(28, sampleRate * 2, Endian.little);
    view.setUint16(32, 2, Endian.little);
    view.setUint16(34, 16, Endian.little);
    writeString(36, 'data');
    view.setUint32(40, dataLength, Endian.little);
    var offset = 44;
    for (final sample in samples) {
      final clamped = sample.clamp(-1.0, 1.0);
      view.setInt16(offset, (clamped * 32767).round(), Endian.little);
      offset += 2;
    }
    return bytes;
  }
}

class _SynthAudio {
  _SynthAudio({required this.samples, required this.sampleRate});

  final Float32List samples;
  final int sampleRate;
}

/// 合成 isolate：独立加载 sherpa-onnx，避免阻塞主 isolate。
@pragma('vm:entry-point')
void _ttsWorkerMain(SendPort mainPort) {
  final receive = ReceivePort();
  mainPort.send(receive.sendPort);
  sherpa.OfflineTts? engine;
  receive.listen((message) {
    if (message is! Map) return;
    switch (message['type']) {
      case 'init':
        try {
          preloadOnnxRuntime();
          sherpa.initBindings();
          final config = sherpa.OfflineTtsConfig(
            model: sherpa.OfflineTtsModelConfig(
              vits: sherpa.OfflineTtsVitsModelConfig(
                model: message['model'] as String,
                tokens: message['tokens'] as String,
                lexicon: (message['lexicon'] as String?) ?? '',
              ),
              numThreads: (message['threads'] as num?)?.toInt() ?? 2,
              debug: false,
              provider: 'cpu',
            ),
            ruleFsts: (message['ruleFsts'] as String?) ?? '',
            ruleFars: (message['ruleFars'] as String?) ?? '',
            maxNumSentences: 1,
          );
          engine = sherpa.OfflineTts(config);
          mainPort.send(<String, Object>{
            'type': 'ready',
            'sampleRate': engine!.sampleRate,
            'speakers': engine!.numSpeakers,
          });
        } catch (e) {
          mainPort.send(<String, Object>{'type': 'initError', 'error': '$e'});
        }
        break;
      case 'synth':
        try {
          final audio = engine!.generate(
            text: message['text'] as String,
            speed: (message['speed'] as num?)?.toDouble() ?? 1.0,
          );
          mainPort.send(<String, Object>{
            'type': 'audio',
            'id': message['id'] as int,
            'samples': TransferableTypedData.fromList(<Float32List>[
              audio.samples,
            ]),
            'sampleRate': audio.sampleRate,
          });
        } catch (e) {
          mainPort.send(<String, Object>{
            'type': 'audioError',
            'id': message['id'] as int,
            'error': '$e',
          });
        }
        break;
      case 'dispose':
        try {
          engine?.free();
        } catch (_) {}
        engine = null;
        receive.close();
        break;
    }
  });
}
