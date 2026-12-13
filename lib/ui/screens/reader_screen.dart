import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../core/reader_palette.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/book.dart';
import '../../data/models/bookmark.dart';
import '../../data/models/highlight.dart';
import '../../data/models/reader_settings.dart';
import '../../data/services/book_import_service.dart';
import '../../data/services/offline_tts_service.dart';
import '../../data/services/tts_service.dart';
import '../../state/app_state.dart';
import '../widgets/common.dart';
import '../widgets/dictionary_panel.dart';
import '../widgets/reader_settings_sheet.dart';

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({super.key, required this.bookId});

  final String bookId;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen>
    with WidgetsBindingObserver {
  late final AppState _app;
  Book? _book;
  List<String> _titles = const <String>[];
  int _chapterIndex = 0;
  String _content = '';
  StreamSubscription<String>? _subscription;
  final ScrollController _scrollController = ScrollController();
  final PageController _pageController = PageController();
  final Stopwatch _stopwatch = Stopwatch();
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);
  Timer? _saveDebounce;
  Timer? _statsTimer;
  bool _streaming = true;
  bool _chromeVisible = false;
  bool _bookmarked = false;
  double _restoreFraction = 0;
  bool _didRestoreScroll = false;
  DateTime? _savedAt;
  TextSelection? _activeSelection;
  Highlight? _pendingHighlightJump;

  // 当前章节插图（key 为 EPUB 内图片 id）
  final Map<String, Uint8List> _chapterImages = <String, Uint8List>{};
  final Set<String> _imageLoading = <String>{};

  // 翻页模式
  List<_PageData> _pages = const <_PageData>[];
  int _pageIndex = 0;
  String? _paginateKey;
  int _chapterEpoch = 0;
  Offset? _tapDownPosition;
  DateTime? _tapDownAt;

  // 仿真翻页：当前滚动进度与方向（1 向前，-1 向后）
  final ValueNotifier<double> _pagePosition = ValueNotifier<double>(0);
  int _pageDirection = 1;

  // 目录面板：固定行高便于快速定位，滚动条支持拖拽。
  static const double _tocItemExtent = 48;
  final ScrollController _tocScrollController = ScrollController();
  final TextEditingController _tocQueryController = TextEditingController();
  bool _tocDescending = false;
  String _tocQuery = '';
  bool _tocInitialJumpDone = false;
  bool _ttsVoiceWarned = false;

  // TTS 语音朗读
  final TtsService _tts = TtsService();
  bool _ttsReady = false;
  List<TtsSentence> _ttsRuns = const <TtsSentence>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _app = context.read<AppState>();
    final book = _app.bookById(widget.bookId);
    _book = book;
    if (book == null) return;

    _chapterIndex = book.chapterIndex.clamp(0, book.totalChapters - 1);
    _restoreFraction = book.chapterFraction;
    _bookmarked = _app.isBookmarked(book.id, _chapterIndex);
    _scrollController.addListener(_onScroll);
    _pageController.addListener(_onPageScroll);
    _stopwatch.start();
    _statsTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      _flushReadingTime();
    });
    unawaited(_app.markBookOpened(book.id));
    unawaited(_loadAndStart());

    _tts.isAvailable.addListener(_onTtsStateChange);
    _tts.status.addListener(_onTtsStateChange);
    _tts.currentIndex.addListener(_onTtsIndexChange);
    _tts.error.addListener(_onTtsError);
    unawaited(_initTts());
  }

  Future<void> _initTts() async {
    await _tts.init();
    if (mounted) setState(() => _ttsReady = true);
  }

  void _onTtsStateChange() {
    if (mounted) setState(() {});
  }

  void _onTtsError() {
    final message = _tts.error.value;
    if (message == null || !mounted) return;
    _tts.error.value = null;
    _showMessage(message);
  }

  void _onTtsIndexChange() {
    if (!mounted) return;
    setState(() {});
    _autoScrollToCurrentSentence();
    _followTtsPage();
  }

  /// 翻页模式下跟随朗读句子自动翻页。
  void _followTtsPage() {
    if (_app.settings.layout != ReaderLayout.page) return;
    if (_pages.isEmpty || _tts.status.value != TtsStatus.speaking) return;
    final idx = _tts.currentIndex.value;
    if (idx < 0 || idx >= _ttsRuns.length) return;
    final target = _pageIndexForOffset(_ttsRuns[idx].start);
    if (target == null || target == _pageIndex) return;
    setState(() => _pageIndex = target);
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOut,
      );
    }
  }

  int? _pageIndexForOffset(int offset) {
    for (var i = 0; i < _pages.length; i++) {
      final segments = _pages[i].segments;
      if (segments.isEmpty) continue;
      if (offset >= segments.first.start && offset < segments.last.end) {
        return i;
      }
    }
    return null;
  }

  void _onPageScroll() {
    if (!_pageController.hasClients) return;
    if (!_pageController.position.haveDimensions) return;
    final page = _pageController.page ?? _pageIndex.toDouble();
    if (page > _pagePosition.value + 0.0001) {
      _pageDirection = 1;
    } else if (page < _pagePosition.value - 0.0001) {
      _pageDirection = -1;
    }
    _pagePosition.value = page;
  }

  void _autoScrollToCurrentSentence() {
    final idx = _tts.currentIndex.value;
    if (idx < 0 || idx >= _ttsRuns.length || _content.isEmpty) return;
    final fraction = _ttsRuns[idx].start / _content.length;
    // 仅在目标句子明显偏离当前视口时滚动，避免打断用户手动阅读。
    if ((fraction - _scrollFraction).abs() > 0.12) {
      _scrollToFraction(fraction);
    }
  }

  void _scrollToFraction(double fraction) {
    if (!_scrollController.hasClients) return;
    final max = _scrollController.position.maxScrollExtent;
    if (max <= 0) return;
    _scrollController.jumpTo(max * fraction.clamp(0.0, 1.0));
  }

  Future<void> _loadAndStart() async {
    final titles = await _app.chapterTitles(widget.bookId);
    if (!mounted) return;
    setState(() => _titles = titles);
    _startChapter(_chapterIndex, restoreFraction: _restoreFraction);
  }

  void _startChapter(
    int index, {
    double restoreFraction = 0,
    bool persist = false,
  }) {
    final book = _book;
    if (book == null || index < 0 || index >= book.totalChapters) return;
    unawaited(_tts.stop());
    _subscription?.cancel();
    final epoch = ++_chapterEpoch;
    setState(() {
      _chapterIndex = index;
      _content = '';
      _streaming = true;
      _restoreFraction = restoreFraction;
      _didRestoreScroll = false;
      _bookmarked = _app.isBookmarked(book.id, index);
      _ttsRuns = const <TtsSentence>[];
      _pageIndex = 0;
      _pages = const <_PageData>[];
      _paginateKey = null;
      _chapterImages.clear();
      _imageLoading.clear();
    });
    _progress.value = (index / math.max(book.totalChapters, 1)).clamp(0.0, 1.0);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    if (_pageController.hasClients) {
      _pageController.jumpToPage(0);
    }
    if (persist) {
      unawaited(_app.saveProgress(book.id, index, restoreFraction));
    }
    unawaited(_app.preloadChapter(book.id, index + 1));
    if (_app.settings.layout == ReaderLayout.page) {
      unawaited(_loadFullChapter(book.id, index, epoch));
      return;
    }
    _subscription = _app
        .streamChapter(book.id, index)
        .listen(
          (chunk) {
            if (!mounted) return;
            setState(() => _content += chunk);
            unawaited(_ensureImages());
          },
          onDone: () {
            if (!mounted) return;
            setState(() => _streaming = false);
            unawaited(_ensureImages());
            _afterStreamLoaded();
          },
          onError: (Object error) {
            if (!mounted) return;
            setState(() => _streaming = false);
            _showMessage('章节加载失败：$error');
          },
        );
  }

  /// 翻页模式需要整章全文先算好分页，因此跳过流式逐块渲染。
  Future<void> _loadFullChapter(String bookId, int index, int epoch) async {
    try {
      final content = await _app.loadChapterContent(bookId, index);
      if (!mounted || epoch != _chapterEpoch) return;
      setState(() {
        _content = content;
        _streaming = false;
      });
      unawaited(_ensureImages());
      _afterStreamLoaded();
    } catch (error) {
      if (!mounted || epoch != _chapterEpoch) return;
      setState(() => _streaming = false);
      _showMessage('章节加载失败：$error');
    }
  }

  void _afterStreamLoaded() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _didRestoreScroll) return;
      _didRestoreScroll = true;
      final fraction = _consumeRestoreFraction();
      if (_app.settings.layout == ReaderLayout.page) {
        if (fraction > 0) _jumpToFraction(fraction);
      } else if (fraction > 0 && _scrollController.hasClients) {
        final max = _scrollController.position.maxScrollExtent;
        if (max > 0) {
          _scrollController.jumpTo(max * fraction.clamp(0.0, 1.0));
        }
      }
      _updateProgress();
    });
  }

  /// 加载当前章节正文中出现的插图（已加载过的不重复读取）。
  Future<void> _ensureImages() async {
    final book = _book;
    if (book == null || !_content.contains('[[img:')) return;
    final pending = <String>[];
    for (final match in BookImportService.imageMarkerPattern.allMatches(
      _content,
    )) {
      final id = match.group(1)!;
      if (_chapterImages.containsKey(id) || _imageLoading.contains(id)) {
        continue;
      }
      _imageLoading.add(id);
      pending.add(id);
    }
    if (pending.isEmpty) return;
    final loaded = <String, Uint8List>{};
    for (final id in pending) {
      try {
        final bytes = await _app.loadImage(book.id, id);
        if (bytes != null) loaded[id] = bytes;
      } catch (_) {
        // 单张图片加载失败不影响正文阅读。
      }
      _imageLoading.remove(id);
    }
    if (!mounted || loaded.isEmpty) return;
    setState(() => _chapterImages.addAll(loaded));
  }

  static final RegExp _imageMarkerLine = RegExp(
    r'^\[\[img:([^:\]]+):(\d+):(\d+)\]\]$',
  );

  /// 整段恰好是一条插图标记时返回 (id, 宽, 高)，否则返回 null。
  static (String, int, int)? _markerOf(String text) {
    final match = _imageMarkerLine.firstMatch(text.trim());
    if (match == null) return null;
    return (
      match.group(1)!,
      int.tryParse(match.group(2)!) ?? 0,
      int.tryParse(match.group(3)!) ?? 0,
    );
  }

  double _imageBlockHeight(int imgWidth, int imgHeight, double pageWidth) {
    if (imgWidth <= 0 || imgHeight <= 0) return pageWidth * 0.8;
    final ratio = (imgWidth / imgHeight).clamp(0.25, 3.0).toDouble();
    return pageWidth / ratio;
  }

  Widget _buildImageBlock({
    required String id,
    required int imgWidth,
    required int imgHeight,
    required ReaderPalette palette,
    double? height,
  }) {
    final bytes = _chapterImages[id];
    if (bytes == null) {
      return Container(
        height: height ?? 180,
        margin: const EdgeInsets.symmetric(vertical: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: palette.divider.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(6),
        ),
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(
            strokeWidth: 1.6,
            color: palette.secondary,
          ),
        ),
      );
    }
    final image = Image.memory(
      bytes,
      fit: BoxFit.contain,
      gaplessPlayback: true,
    );
    if (height != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: SizedBox(height: height, width: double.infinity, child: image),
      );
    }
    final ratio = imgWidth > 0 && imgHeight > 0
        ? (imgWidth / imgHeight).clamp(0.25, 3.0).toDouble()
        : 0.75;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 460),
          child: AspectRatio(aspectRatio: ratio, child: image),
        ),
      ),
    );
  }

  double _consumeRestoreFraction() {
    var fraction = _restoreFraction;
    final pending = _pendingHighlightJump;
    if (pending != null) {
      _pendingHighlightJump = null;
      fraction = pending.fractionOf(_content.length);
    }
    return fraction;
  }

  void _onScroll() {
    _updateProgress();
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 750), () {
      unawaited(_saveProgressNow());
    });
  }

  double get _scrollFraction {
    if (_app.settings.layout == ReaderLayout.page) {
      if (_pages.length <= 1) return 0;
      return (_pageIndex / (_pages.length - 1)).clamp(0.0, 1.0);
    }
    if (!_scrollController.hasClients) return 0;
    final max = _scrollController.position.maxScrollExtent;
    if (max <= 0) return 0;
    return (_scrollController.offset / max).clamp(0.0, 1.0);
  }

  void _updateProgress() {
    final book = _book;
    if (book == null) return;
    final value =
        (_chapterIndex + _scrollFraction) / math.max(book.totalChapters, 1);
    _progress.value = value.clamp(0.0, 1.0);
  }

  Future<void> _saveProgressNow() async {
    final book = _book;
    if (book == null) return;
    await _app.saveProgress(book.id, _chapterIndex, _scrollFraction);
    if (mounted) {
      setState(() => _savedAt = DateTime.now());
    }
  }

  void _flushReadingTime() {
    final seconds = _stopwatch.elapsed.inSeconds;
    if (seconds <= 0) return;
    _stopwatch.reset();
    unawaited(_app.addReadingSeconds(seconds));
  }

  Future<void> _goToChapter(int index, {double fraction = 0}) async {
    final book = _book;
    if (book == null || index < 0 || index >= book.totalChapters) return;
    if (index == _chapterIndex) {
      _jumpToFraction(fraction);
      return;
    }
    _saveDebounce?.cancel();
    await _app.saveProgress(book.id, index, fraction);
    if (!mounted) return;
    setState(() => _savedAt = DateTime.now());
    _startChapter(index, restoreFraction: fraction);
  }

  void _jumpToFraction(double fraction) {
    if (_app.settings.layout == ReaderLayout.page) {
      if (_pages.isEmpty) return;
      final target = (fraction.clamp(0.0, 1.0) * (_pages.length - 1)).round();
      _pageIndex = target;
      if (_pageController.hasClients) {
        _pageController.jumpToPage(target);
      }
      _updateProgress();
      unawaited(_saveProgressNow());
      return;
    }
    if (!_scrollController.hasClients) return;
    final max = _scrollController.position.maxScrollExtent;
    if (max <= 0) return;
    _scrollController.jumpTo(max * fraction.clamp(0.0, 1.0));
    unawaited(_saveProgressNow());
  }

  Future<void> _toggleBookmark() async {
    final book = _book;
    if (book == null) return;
    final chapterTitle = _currentChapterTitle;
    final added = await _app.toggleBookmark(
      bookId: book.id,
      chapterIndex: _chapterIndex,
      chapterTitle: chapterTitle,
      fraction: _scrollFraction,
      excerpt: _content.replaceAll(BookImportService.imageMarkerPattern, ' '),
    );
    if (!mounted) return;
    setState(() => _bookmarked = added);
    _showMessage(added ? '已添加书签，可在目录中查看' : '已移除书签');
  }

  String get _currentChapterTitle {
    if (_chapterIndex >= 0 && _chapterIndex < _titles.length) {
      return _titles[_chapterIndex];
    }
    return '第 ${_chapterIndex + 1} 章';
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(milliseconds: 1500),
        ),
      );
  }

  void _openSettings() {
    showReaderSettingsSheet(
      context,
      settings: _app.settings,
      onChange: _app.updateSettings,
    );
  }

  void _openToc() {
    final palette = paletteFor(_app.settings.theme);
    final book = _book;
    if (book == null) return;
    _tocDescending = false;
    _tocQuery = '';
    _tocInitialJumpDone = false;
    _tocQueryController.clear();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: palette.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final keyword = _tocQuery.trim().toLowerCase();
            final indices = <int>[
              for (var i = 0; i < _titles.length; i++)
                if (keyword.isEmpty ||
                    _titles[i].toLowerCase().contains(keyword) ||
                    '${i + 1}' == keyword)
                  i,
            ];
            final ordered = _tocDescending
                ? indices.reversed.toList(growable: false)
                : indices;
            // 首次打开且未搜索时，自动定位到当前阅读章节。
            if (!_tocInitialJumpDone && keyword.isEmpty && _titles.isNotEmpty) {
              _tocInitialJumpDone = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!_tocScrollController.hasClients) return;
                final position = _tocDescending
                    ? _titles.length - 1 - _chapterIndex
                    : _chapterIndex;
                final target = (position * _tocItemExtent).clamp(
                  0.0,
                  _tocScrollController.position.maxScrollExtent,
                );
                _tocScrollController.jumpTo(target);
              });
            }
            return SizedBox(
              height: MediaQuery.of(sheetContext).size.height * 0.74,
              child: SafeArea(
                top: false,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                      child: Row(
                        children: [
                          Text(
                            '目录',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: palette.text,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              '共 ${book.totalChapters} 章',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: palette.secondary,
                              ),
                            ),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            onPressed: () => setSheetState(
                              () => _tocDescending = !_tocDescending,
                            ),
                            icon: Icon(
                              _tocDescending
                                  ? Icons.arrow_downward
                                  : Icons.arrow_upward,
                              size: 16,
                            ),
                            label: Text(
                              _tocDescending ? '倒序' : '正序',
                              style: const TextStyle(fontSize: 12),
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: palette.secondary,
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () {
                              Navigator.of(sheetContext).pop();
                              _openBookmarks();
                            },
                            icon: const Icon(
                              Icons.bookmarks_outlined,
                              size: 16,
                            ),
                            label: Text(
                              '书签 ${_app.bookmarksFor(book.id).length}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: palette.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: TextField(
                        controller: _tocQueryController,
                        onChanged: (value) =>
                            setSheetState(() => _tocQuery = value),
                        textInputAction: TextInputAction.search,
                        style: TextStyle(fontSize: 13, color: palette.text),
                        cursorColor: palette.accent,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '搜索章节标题，或输入章节序号',
                          hintStyle: TextStyle(
                            fontSize: 12.5,
                            color: palette.secondary,
                          ),
                          prefixIcon: Icon(
                            Icons.search,
                            size: 18,
                            color: palette.secondary,
                          ),
                          suffixIcon: keyword.isEmpty
                              ? null
                              : IconButton(
                                  icon: Icon(
                                    Icons.close,
                                    size: 16,
                                    color: palette.secondary,
                                  ),
                                  onPressed: () {
                                    _tocQueryController.clear();
                                    setSheetState(() => _tocQuery = '');
                                  },
                                ),
                          filled: true,
                          fillColor: palette.background,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 10,
                            horizontal: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: palette.divider),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: palette.divider),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: palette.accent),
                          ),
                        ),
                      ),
                    ),
                    Divider(height: 1, color: palette.divider),
                    Expanded(
                      child: _titles.isEmpty
                          ? Center(
                              child: Text(
                                '目录加载中…',
                                style: TextStyle(color: palette.secondary),
                              ),
                            )
                          : ordered.isEmpty
                          ? Center(
                              child: Text(
                                '没有匹配的章节',
                                style: TextStyle(color: palette.secondary),
                              ),
                            )
                          : LayoutBuilder(
                              builder: (context, constraints) {
                                void dragTo(double dy) {
                                  if (!_tocScrollController.hasClients) return;
                                  final max = _tocScrollController
                                      .position
                                      .maxScrollExtent;
                                  if (max <= 0) return;
                                  final ratio = (dy / constraints.maxHeight)
                                      .clamp(0.0, 1.0);
                                  _tocScrollController.jumpTo(max * ratio);
                                }

                                return Stack(
                                  children: [
                                    Scrollbar(
                                      controller: _tocScrollController,
                                      thumbVisibility: true,
                                      interactive: true,
                                      thickness: 8,
                                      radius: const Radius.circular(4),
                                      child: ListView.builder(
                                        controller: _tocScrollController,
                                        padding: const EdgeInsets.only(
                                          right: 28,
                                        ),
                                        itemExtent: _tocItemExtent,
                                        itemCount: ordered.length,
                                        itemBuilder: (context, position) {
                                          final chapterIndex =
                                              ordered[position];
                                          final selected =
                                              chapterIndex == _chapterIndex;
                                          return ListTile(
                                            dense: true,
                                            selected: selected,
                                            selectedTileColor: palette.accent
                                                .withValues(alpha: 0.1),
                                            leading: SizedBox(
                                              width: 32,
                                              child: Text(
                                                '${chapterIndex + 1}',
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: selected
                                                      ? palette.accent
                                                      : palette.secondary,
                                                ),
                                              ),
                                            ),
                                            title: Text(
                                              _titles[chapterIndex],
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                color: selected
                                                    ? palette.accent
                                                    : palette.text,
                                                fontWeight: selected
                                                    ? FontWeight.w600
                                                    : FontWeight.w400,
                                              ),
                                            ),
                                            trailing: selected
                                                ? Text(
                                                    '正在阅读',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      color: palette.accent,
                                                    ),
                                                  )
                                                : null,
                                            onTap: () {
                                              Navigator.of(sheetContext).pop();
                                              _goToChapter(chapterIndex);
                                            },
                                          );
                                        },
                                      ),
                                    ),
                                    // 右侧加宽滑动区：比滚动条更宽，便于手指拖动定位。
                                    Positioned(
                                      top: 0,
                                      right: 0,
                                      bottom: 0,
                                      width: 30,
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onVerticalDragStart: (details) =>
                                            dragTo(details.localPosition.dy),
                                        onVerticalDragUpdate: (details) =>
                                            dragTo(details.localPosition.dy),
                                        child: const SizedBox.expand(),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _openBookmarks() {
    final palette = paletteFor(_app.settings.theme);
    final book = _book;
    if (book == null) return;
    final marks = _app.bookmarksFor(book.id);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: palette.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SizedBox(
          height: MediaQuery.of(sheetContext).size.height * 0.62,
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Row(
                    children: [
                      Text(
                        '书签',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: palette.text,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${marks.length} 条',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: palette.secondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: palette.divider),
                Expanded(
                  child: marks.isEmpty
                      ? Center(
                          child: Text(
                            '还没有书签，阅读时点击右上角书签图标即可添加。',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: palette.secondary,
                              height: 1.6,
                            ),
                          ),
                        )
                      : ListView.separated(
                          itemCount: marks.length,
                          separatorBuilder: (_, _) =>
                              Divider(height: 1, color: palette.divider),
                          itemBuilder: (context, index) {
                            final Bookmark mark = marks[index];
                            return ListTile(
                              title: Text(
                                mark.chapterTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: palette.text,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                mark.excerpt,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: palette.secondary,
                                  height: 1.5,
                                ),
                              ),
                              trailing: IconButton(
                                icon: Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                  color: palette.secondary,
                                ),
                                tooltip: '删除书签',
                                onPressed: () async {
                                  await _app.removeBookmark(mark.id);
                                  if (!sheetContext.mounted) return;
                                  Navigator.of(sheetContext).pop();
                                },
                              ),
                              onTap: () {
                                Navigator.of(sheetContext).pop();
                                _goToChapter(
                                  mark.chapterIndex,
                                  fraction: mark.fraction,
                                );
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ==================== 高亮与笔记 ====================

  Widget _buildSelectionToolbar(ReaderPalette palette) {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        decoration: BoxDecoration(
          color: palette.panel,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final key in HighlightColors.all)
              IconButton(
                tooltip: '高亮',
                onPressed: () => _applyHighlight(key),
                icon: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: _highlightBaseColors[key],
                    shape: BoxShape.circle,
                    border: Border.all(color: palette.divider),
                  ),
                ),
              ),
            Container(width: 1, height: 20, color: palette.divider),
            IconButton(
              tooltip: '写笔记',
              onPressed: _openNoteForSelection,
              icon: Icon(
                Icons.sticky_note_2_outlined,
                size: 18,
                color: palette.text,
              ),
            ),
            IconButton(
              tooltip: '复制',
              onPressed: _copySelection,
              icon: Icon(Icons.copy, size: 18, color: palette.text),
            ),
            Container(width: 1, height: 20, color: palette.divider),
            IconButton(
              tooltip: '查词',
              onPressed: _lookupSelection,
              icon: Icon(
                Icons.menu_book_outlined,
                size: 18,
                color: palette.text,
              ),
            ),
            IconButton(
              tooltip: '翻译',
              onPressed: _translateSelection,
              icon: Icon(Icons.translate, size: 18, color: palette.text),
            ),
          ],
        ),
      ),
    );
  }

  String? _selectedText() {
    final sel = _activeSelection;
    if (sel == null) return null;
    final start = sel.start.clamp(0, _content.length).toInt();
    final end = sel.end.clamp(0, _content.length).toInt();
    if (end <= start) return null;
    return _content.substring(start, end);
  }

  Future<void> _applyHighlight(String color) async {
    final sel = _activeSelection;
    final book = _book;
    if (sel == null || book == null) return;
    final start = sel.start.clamp(0, _content.length).toInt();
    final end = sel.end.clamp(0, _content.length).toInt();
    if (end <= start) return;
    final text = _content.substring(start, end);
    await _app.addHighlight(
      bookId: book.id,
      chapterIndex: _chapterIndex,
      start: start,
      end: end,
      text: text,
      color: color,
    );
    _clearSelection();
    if (mounted) _showMessage('已高亮');
  }

  void _copySelection() {
    final text = _selectedText();
    if (text == null) return;
    Clipboard.setData(ClipboardData(text: text));
    _clearSelection();
    if (mounted) _showMessage('已复制');
  }

  void _lookupSelection() {
    final word = _selectedText();
    if (word == null) return;
    _clearSelection();
    _openDictionaryPanel(word: word, autoTranslate: false);
  }

  void _translateSelection() {
    final word = _selectedText();
    if (word == null) return;
    _clearSelection();
    _openDictionaryPanel(word: word, autoTranslate: true);
  }

  void _openDictionaryPanel({
    required String word,
    required bool autoTranslate,
  }) {
    final definition = _app.lookupLocal(word);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => DictionaryPanel(
        word: word,
        definition: definition,
        autoTranslate: autoTranslate,
      ),
    );
  }

  void _openNoteForSelection() {
    final sel = _activeSelection;
    final book = _book;
    if (sel == null || book == null) return;
    final start = sel.start.clamp(0, _content.length).toInt();
    final end = sel.end.clamp(0, _content.length).toInt();
    if (end <= start) return;
    final text = _content.substring(start, end);
    _showNoteEditor(
      initial: '',
      title: '写笔记',
      onSave: (note) async {
        await _app.addHighlight(
          bookId: book.id,
          chapterIndex: _chapterIndex,
          start: start,
          end: end,
          text: text,
          color: HighlightColors.yellow,
          note: note,
        );
        if (mounted) _showMessage('笔记已保存');
      },
    );
    _clearSelection();
  }

  void _clearSelection() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_activeSelection != null) {
      setState(() => _activeSelection = null);
    }
  }

  void _showNoteEditor({
    required String initial,
    required String title,
    required Future<void> Function(String) onSave,
  }) {
    final palette = paletteFor(_app.settings.theme);
    final controller = TextEditingController(text: initial);
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: palette.panel,
          title: Text(title, style: TextStyle(color: palette.text)),
          content: TextField(
            controller: controller,
            maxLines: 4,
            autofocus: true,
            style: TextStyle(color: palette.text, fontSize: 14),
            decoration: InputDecoration(
              hintText: '记录你的想法…',
              hintStyle: TextStyle(color: palette.secondary),
              border: OutlineInputBorder(
                borderSide: BorderSide(color: palette.divider),
              ),
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: palette.divider),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('取消', style: TextStyle(color: palette.secondary)),
            ),
            FilledButton(
              onPressed: () async {
                final note = controller.text.trim();
                Navigator.of(dialogContext).pop();
                await onSave(note);
              },
              style: FilledButton.styleFrom(backgroundColor: palette.accent),
              child: const Text('保存'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _goToHighlight(Highlight h) async {
    if (h.chapterIndex == _chapterIndex) {
      _jumpToFraction(h.fractionOf(_content.length));
      return;
    }
    _pendingHighlightJump = h;
    await _goToChapter(h.chapterIndex);
  }

  void _openNotes() {
    final palette = paletteFor(_app.settings.theme);
    final book = _book;
    if (book == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: palette.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SizedBox(
          height: MediaQuery.of(sheetContext).size.height * 0.74,
          child: SafeArea(
            top: false,
            child: StatefulBuilder(
              builder: (context, setSheetState) {
                final notes = _app.highlightsFor(book.id);
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                      child: Row(
                        children: [
                          Text(
                            '我的笔记',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: palette.text,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '${notes.length} 条',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: palette.secondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: palette.divider),
                    Expanded(
                      child: notes.isEmpty
                          ? Center(
                              child: Text(
                                '还没有笔记。在正文中选中文字，即可高亮或写笔记。',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: palette.secondary,
                                  height: 1.6,
                                ),
                              ),
                            )
                          : ListView.separated(
                              itemCount: notes.length,
                              separatorBuilder: (_, _) =>
                                  Divider(height: 1, color: palette.divider),
                              itemBuilder: (context, index) {
                                final h = notes[index];
                                return ListTile(
                                  leading: Container(
                                    width: 10,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: _highlightBaseColors[h.color],
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                  title: Text(
                                    h.text,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: palette.text,
                                    ),
                                  ),
                                  subtitle: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const SizedBox(height: 2),
                                      Text(
                                        _titles.length > h.chapterIndex
                                            ? _titles[h.chapterIndex]
                                            : '第 ${h.chapterIndex + 1} 章',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: palette.accent,
                                        ),
                                      ),
                                      if (h.note.isNotEmpty) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          h.note,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: palette.secondary,
                                            height: 1.4,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: Icon(
                                          Icons.edit_outlined,
                                          size: 17,
                                          color: palette.secondary,
                                        ),
                                        tooltip: '编辑笔记',
                                        onPressed: () {
                                          _showNoteEditor(
                                            initial: h.note,
                                            title: '编辑笔记',
                                            onSave: (note) async {
                                              await _app.updateHighlightNote(
                                                h.id,
                                                note,
                                              );
                                              setSheetState(() {});
                                            },
                                          );
                                        },
                                      ),
                                      IconButton(
                                        icon: Icon(
                                          Icons.delete_outline,
                                          size: 17,
                                          color: palette.secondary,
                                        ),
                                        tooltip: '删除',
                                        onPressed: () async {
                                          await _app.deleteHighlight(h.id);
                                          setSheetState(() {});
                                        },
                                      ),
                                    ],
                                  ),
                                  onTap: () {
                                    Navigator.of(sheetContext).pop();
                                    _goToHighlight(h);
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  // ==================== TTS 语音朗读 ====================

  /// 当前正在朗读句子在 `_content` 中的偏移区间；未朗读时为 null。
  (int, int)? get _activeTtsRange {
    if (_ttsRuns.isEmpty) return null;
    if (_tts.status.value == TtsStatus.idle) return null;
    final idx = _tts.currentIndex.value;
    if (idx < 0 || idx >= _ttsRuns.length) return null;
    final run = _ttsRuns[idx];
    return (run.start, run.end);
  }

  bool get _ttsActive => _tts.status.value != TtsStatus.idle;

  String get _ttsActiveTooltip {
    switch (_tts.status.value) {
      case TtsStatus.idle:
        return '朗读';
      case TtsStatus.speaking:
        return '暂停朗读';
      case TtsStatus.paused:
        return '继续朗读';
    }
  }

  Future<void> _toggleTts() async {
    if (kIsWeb) {
      _showMessage('当前平台暂不支持语音朗读');
      return;
    }
    if (!_ttsReady) {
      _showMessage('语音引擎正在初始化，请稍后再试');
      return;
    }
    if (_streaming) {
      _showMessage('请等待本章加载完成后再朗读');
      return;
    }
    switch (_tts.status.value) {
      case TtsStatus.idle:
        if (!await _ensureVoiceThenStart()) return;
      case TtsStatus.speaking:
        unawaited(_tts.pause());
      case TtsStatus.paused:
        unawaited(_tts.resume());
    }
  }

  /// 朗读前确认有可用声音：离线语音包 > 系统中文语音 > 引导下载。
  Future<bool> _ensureVoiceThenStart() async {
    if (_tts.offlineReady) {
      await _startTts();
      return true;
    }
    final systemUsable =
        _tts.isAvailable.value && !_tts.chineseVoiceMissing.value;
    if (!systemUsable) {
      if (_tts.offline.phase.value == OfflineTtsPhase.checking) {
        _showMessage('离线语音正在加载，请稍后再试');
        return false;
      }
      final ready = await _ensureOfflineVoice();
      if (!ready || !mounted) return false;
    }
    await _startTts();
    return true;
  }

  Future<void> _startTts() async {
    // 朗读时把插图标记替换成等长空白，保证句子偏移与正文一致。
    final speakable = _content.replaceAllMapped(
      BookImportService.imageMarkerPattern,
      (match) => ' ' * match.group(0)!.length,
    );
    final runs = splitIntoSentenceRuns(speakable);
    if (runs.isEmpty) {
      _showMessage('本章没有可朗读的内容');
      return;
    }
    setState(() => _ttsRuns = runs);
    // 中文语音包缺失只提示一次；已安装内置离线语音包时无需提示。
    if (!_tts.offlineReady &&
        !_ttsVoiceWarned &&
        _tts.chineseVoiceMissing.value) {
      _ttsVoiceWarned = true;
      _showMessage('未检测到中文语音包，朗读可能无声；可在系统设置 → 语音合成中安装中文语音');
    }
    await _tts.speakSentences(runs.map((r) => r.text).toList());
  }

  /// 系统没有中文语音时，引导下载内置离线语音包（下载后完全离线）。
  Future<bool> _ensureOfflineVoice() async {
    final voice = _tts.offline.voice;
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('安装离线语音包'),
        content: Text(
          '当前手机没有可用的中文语音。可下载内置离线语音包「${voice.name}」'
          '（${voice.sizeLabel}），下载完成后无需联网、也不再依赖系统语音即可朗读。\n\n'
          '优先使用国内镜像，建议在 Wi-Fi 环境下下载。'
          '安装后可在朗读控制栏点击「发音人」更换其他语音（含粤语方言）。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('cancel'),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('pick'),
            child: const Text('选择发音人'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop('ok'),
            child: const Text('下载并安装'),
          ),
        ],
      ),
    );
    if (!mounted) return false;
    if (choice == 'pick') {
      await _openVoicePicker();
      return _tts.offline.isReady;
    }
    if (choice != 'ok') return false;
    return _downloadOfflineVoice();
  }

  /// 打开发音人选择：未下载的发音人先下载再切换。
  Future<void> _openVoicePicker() async {
    final engine = _tts.offline;
    final selected = await showDialog<OfflineVoice>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('选择发音人'),
        content: SizedBox(
          width: 360,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final voice in OfflineTtsEngine.voices)
                  FutureBuilder<bool>(
                    future: engine.isVoiceInstalled(voice.id),
                    builder: (context, snapshot) {
                      final installed = snapshot.data ?? false;
                      final current = engine.voice.id == voice.id;
                      final subtitle = installed
                          ? '${voice.description} · 已下载'
                          : '${voice.description} · ${voice.sizeLabel}';
                      return ListTile(
                        dense: true,
                        leading: Icon(
                          installed
                              ? Icons.record_voice_over
                              : Icons.cloud_download_outlined,
                          size: 20,
                        ),
                        title: Text(
                          voice.name,
                          style: const TextStyle(fontSize: 14),
                        ),
                        subtitle: Text(
                          subtitle,
                          style: const TextStyle(fontSize: 11),
                        ),
                        trailing: current
                            ? const Icon(Icons.check, size: 18)
                            : null,
                        onTap: () => Navigator.of(dialogContext).pop(voice),
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    if (selected.id == engine.voice.id && engine.isReady) return;
    final installed = await engine.isVoiceInstalled(selected.id);
    if (!mounted) return;
    if (!installed) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('下载「${selected.name}」'),
          content: Text(
            '${selected.description}，约 ${selected.sizeLabel}。\n'
            '下载完成后可完全离线朗读。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('开始下载'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    final wasActive = _tts.status.value != TtsStatus.idle;
    final resumeIndex = _tts.currentIndex.value;
    final runs = _ttsRuns;
    await _tts.stop();
    await engine.selectVoice(selected.id);
    if (!engine.isReady) {
      final ok = await _downloadOfflineVoice();
      if (!ok || !mounted) return;
    }
    _showMessage('已切换发音人：${selected.name}');
    if (wasActive && runs.isNotEmpty) {
      await _tts.speakSentences(
        runs.map((run) => run.text).toList(),
        startIndex: resumeIndex.clamp(0, runs.length - 1),
      );
    }
  }

  Future<bool> _downloadOfflineVoice() async {
    final engine = _tts.offline;
    BuildContext? dialogContext;
    unawaited(
      showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) {
          dialogContext = context;
          return _OfflineVoiceDialog(engine: engine);
        },
      ),
    );
    var ok = false;
    try {
      await engine.downloadModel();
      ok = engine.isReady;
      if (!ok) _showMessage('离线语音包安装失败，请重试');
    } catch (e) {
      final detail = engine.error.value;
      _showMessage(detail == null || detail.isEmpty ? '离线语音包安装失败：$e' : detail);
    }
    final ctx = dialogContext;
    if (ctx != null && ctx.mounted) {
      Navigator.of(ctx).pop(ok);
    }
    if (ok && mounted) _showMessage('离线语音包安装完成');
    return ok;
  }

  Future<void> _stopTts() => _tts.stop();

  Future<void> _setTtsRate(double value) async {
    await _tts.setRate(value);
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      unawaited(_tts.pause());
      _flushReadingTime();
      unawaited(_saveProgressNow());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _statsTimer?.cancel();
    _saveDebounce?.cancel();
    _flushReadingTime();
    _tts.isAvailable.removeListener(_onTtsStateChange);
    _tts.status.removeListener(_onTtsStateChange);
    _tts.currentIndex.removeListener(_onTtsIndexChange);
    _tts.error.removeListener(_onTtsError);
    unawaited(_tts.stop());
    final book = _book;
    if (book != null) {
      unawaited(_app.saveProgress(book.id, _chapterIndex, _scrollFraction));
    }
    _scrollController.removeListener(_onScroll);
    _subscription?.cancel();
    _scrollController.dispose();
    _pageController.removeListener(_onPageScroll);
    _pageController.dispose();
    _pagePosition.dispose();
    _tocScrollController.dispose();
    _tocQueryController.dispose();
    _progress.dispose();
    _tts.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final book = _book;
    if (book == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('阅读')),
        body: const Center(child: Text('这本书已不在书架中。')),
      );
    }
    return Selector<AppState, ReaderSettings>(
      selector: (_, state) => state.settings,
      builder: (context, settings, _) {
        final palette = paletteFor(settings.theme);
        final fallback = fontFallbackFor(settings.font);
        return Scaffold(
          backgroundColor: palette.background,
          body: Stack(
            children: [
              Positioned.fill(
                child: settings.layout == ReaderLayout.page
                    ? _buildReadingArea(settings, palette, fallback)
                    : GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: () =>
                            setState(() => _chromeVisible = !_chromeVisible),
                        child: _buildReadingArea(settings, palette, fallback),
                      ),
              ),
              if (_streaming)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    color: palette.accent,
                    backgroundColor: Colors.transparent,
                  ),
                ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: AnimatedSlide(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  offset: _chromeVisible ? Offset.zero : const Offset(0, -1.2),
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 160),
                    opacity: _chromeVisible ? 1 : 0,
                    child: IgnorePointer(
                      ignoring: !_chromeVisible,
                      child: _buildTopBar(settings, palette),
                    ),
                  ),
                ),
              ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: AnimatedSlide(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  offset: _chromeVisible ? Offset.zero : const Offset(0, 1.2),
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 160),
                    opacity: _chromeVisible ? 1 : 0,
                    child: IgnorePointer(
                      ignoring: !_chromeVisible,
                      child: _buildBottomBar(settings, palette),
                    ),
                  ),
                ),
              ),
              if (_activeSelection != null)
                Positioned(
                  top: MediaQuery.of(context).padding.top + 58,
                  left: 16,
                  right: 16,
                  child: _buildSelectionToolbar(palette),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildReadingArea(
    ReaderSettings settings,
    ReaderPalette palette,
    List<String>? fallback,
  ) {
    final book = _book!;
    final allHighlights = context.select<AppState, List<Highlight>>(
      (s) => s.highlightsFor(book.id),
    );
    final chapterHighlights = allHighlights
        .where((h) => h.chapterIndex == _chapterIndex)
        .toList();
    final width = MediaQuery.of(context).size.width;
    final horizontal = width < 600 ? 22.0 : 48.0;
    if (settings.layout == ReaderLayout.page) {
      return _buildPagedArea(
        settings,
        palette,
        fallback,
        chapterHighlights,
        horizontal,
      );
    }
    return SingleChildScrollView(
      controller: _scrollController,
      padding: EdgeInsets.fromLTRB(
        horizontal,
        MediaQuery.of(context).padding.top + 56,
        horizontal,
        104,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _book!.title,
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 2,
                  color: palette.secondary,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _currentChapterTitle,
                style: TextStyle(
                  fontSize: 23,
                  height: 1.35,
                  fontWeight: FontWeight.w700,
                  color: palette.text,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '第 ${_chapterIndex + 1} / ${_book!.totalChapters} 章 · '
                '${formatCharCount(_book!.charCount)}',
                style: TextStyle(
                  fontSize: 10.5,
                  color: palette.secondary,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(height: 14),
              Divider(color: palette.divider, height: 1),
              const SizedBox(height: 16),
              if (_content.isEmpty)
                _buildLoadingPlaceholder(palette)
              else
                ..._buildParagraphs(
                  settings,
                  palette,
                  fallback,
                  chapterHighlights,
                ),
              const SizedBox(height: 20),
              if (_streaming)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: palette.secondary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '正在流式加载本章…',
                      style: TextStyle(fontSize: 11, color: palette.secondary),
                    ),
                  ],
                )
              else
                _buildChapterFooter(palette),
            ],
          ),
        ),
      ),
    );
  }

  // ==================== 翻页阅读 ====================

  Widget _buildPagedArea(
    ReaderSettings settings,
    ReaderPalette palette,
    List<String>? fallback,
    List<Highlight> chapterHighlights,
    double horizontal,
  ) {
    final topInset = MediaQuery.of(context).padding.top + 28;
    final bottomInset = MediaQuery.of(context).padding.bottom + 14;
    final textScale = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final pageWidth = math.min(
          constraints.maxWidth - horizontal * 2,
          740.0,
        );
        final contentHeight = math.max(
          120.0,
          constraints.maxHeight - topInset - bottomInset - 30,
        );
        final pages = _pagesFor(
          settings: settings,
          width: math.max(120.0, pageWidth),
          height: contentHeight,
          fallback: fallback,
          textScaler: textScale,
        );
        if (_pageIndex >= pages.length) _pageIndex = pages.length - 1;
        return PageView.builder(
          controller: _pageController,
          itemCount: pages.length,
          onPageChanged: _onPageChanged,
          itemBuilder: (context, index) {
            final pageWidget = Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _handlePointerDown,
              onPointerUp: _handlePointerUp,
              child: _buildPageFrame(
                pages[index],
                index,
                pages.length,
                settings,
                palette,
                fallback,
                chapterHighlights,
                horizontal,
                topInset,
                bottomInset,
              ),
            );
            if (settings.pageTurn != PageTurnEffect.simulation) {
              return pageWidget;
            }
            return _buildSimulatedPage(
              index: index,
              pageCount: pages.length,
              viewportWidth: constraints.maxWidth,
              backgroundColor: palette.background,
              child: pageWidget,
            );
          },
        );
      },
    );
  }

  /// 仿真翻页：书页绕书脊（页面右侧边缘）做 3D 翻转，并叠加折痕光影。
  ///
  /// 只翻转「更上层」的那一页（PageView 中索引较大者），另一页保持静止，
  /// 从而形成「书页掀起 → 露出下一页」的效果；平移量抵消 PageView 自身的
  /// 横向滚动，使翻转围绕视口边缘发生。
  Widget _buildSimulatedPage({
    required int index,
    required int pageCount,
    required double viewportWidth,
    required Color backgroundColor,
    required Widget child,
  }) {
    // 页面本身是透明文本层，翻转时必须铺底色，否则两页文字会叠在一起。
    final page = ColoredBox(color: backgroundColor, child: child);
    return AnimatedBuilder(
      animation: _pagePosition,
      child: page,
      builder: (context, child) {
        final pagePosition = _pagePosition.value;
        // 章节首尾的回弹不参与翻转，保留 PageView 自身的拖拽反馈。
        if (pagePosition < 0 || pagePosition > pageCount - 1) return child!;
        final rawDelta = index - pagePosition;
        // 仅处理视口内相邻的两页，其余页保持 PageView 原始位置。
        if (rawDelta <= -1 || rawDelta >= 1) return child!;
        final delta = rawDelta;
        // 向前翻：翻转正在进入的下一页（delta < 0）；
        // 向后翻：翻转正在退出的上一页（delta > 0）。
        final flipping = _pageDirection >= 0 ? delta < 0 : delta > 0;
        if (!flipping) {
          // 静止页：抵消 PageView 的滑动位移，使其固定在视口内。
          return Transform.translate(
            offset: Offset(-delta * viewportWidth, 0),
            child: child,
          );
        }
        final angle = delta * (math.pi / 2);
        final matrix = Matrix4.identity()
          ..setEntry(3, 2, 0.0016)
          ..multiply(Matrix4.translationValues(-delta * viewportWidth, 0, 0))
          ..multiply(Matrix4.translationValues(viewportWidth, 0, 0))
          ..rotateY(angle)
          ..multiply(Matrix4.translationValues(-viewportWidth, 0, 0));
        final shade = delta.abs().clamp(0.0, 1.0);
        return Transform(
          transform: matrix,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              child!,
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerRight,
                        end: Alignment.centerLeft,
                        colors: [
                          Colors.black.withValues(alpha: 0.26 * shade),
                          Colors.black.withValues(alpha: 0.02 * shade),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPageFrame(
    _PageData page,
    int pageIndex,
    int pageCount,
    ReaderSettings settings,
    ReaderPalette palette,
    List<String>? fallback,
    List<Highlight> chapterHighlights,
    double horizontal,
    double topInset,
    double bottomInset,
  ) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontal,
        topInset,
        horizontal,
        bottomInset,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _content.isEmpty
                    ? _buildLoadingPlaceholder(palette)
                    : ClipRect(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: page.segments
                              .map(
                                (segment) => _buildParagraphPiece(
                                  settings: settings,
                                  palette: palette,
                                  fallback: fallback,
                                  chapterHighlights: chapterHighlights,
                                  start: segment.start,
                                  end: segment.end,
                                  indentFirstLine:
                                      settings.indentFirstLine &&
                                      segment.paragraphStart,
                                  imageHeight: segment.imageHeight,
                                ),
                              )
                              .toList(),
                        ),
                      ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _currentChapterTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: palette.secondary.withValues(alpha: 0.85),
                      ),
                    ),
                  ),
                  Text(
                    '${pageIndex + 1} / $pageCount',
                    style: TextStyle(
                      fontSize: 10,
                      color: palette.secondary.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<_PageData> _pagesFor({
    required ReaderSettings settings,
    required double width,
    required double height,
    required List<String>? fallback,
    required TextScaler textScaler,
  }) {
    final key = [
      _chapterIndex,
      _content.length,
      _content.hashCode,
      settings.fontSize,
      settings.lineHeight,
      settings.font.name,
      settings.indentFirstLine,
      width.round(),
      height.round(),
      textScaler.scale(settings.fontSize).toStringAsFixed(2),
    ].join('|');
    if (key == _paginateKey) return _pages;
    _paginateKey = key;
    _pages = _paginate(
      settings: settings,
      width: width,
      height: height,
      fallback: fallback,
      textScaler: textScaler,
    );
    if (_pageIndex >= _pages.length) _pageIndex = 0;
    return _pages;
  }

  List<_PageData> _paginate({
    required ReaderSettings settings,
    required double width,
    required double height,
    required List<String>? fallback,
    required TextScaler textScaler,
  }) {
    final textStyle = TextStyle(
      fontSize: settings.fontSize,
      height: settings.lineHeight,
      color: const Color(0xFF000000),
      fontFamilyFallback: fallback,
      letterSpacing: 0.2,
    );
    final gap = settings.fontSize * 0.82;
    double measure(String text) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: textStyle),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.justify,
        textScaler: textScaler,
      )..layout(maxWidth: width);
      final value = painter.height;
      painter.dispose();
      // 向上取整：避免逐段亚像素误差累积，把最后一行挤出页面被裁掉。
      return value.ceilToDouble();
    }

    // 预留半行安全余量：测量与实际渲染的行高取整可能相差几像素，
    // 没有余量时页面最后一行会被 ClipRect 裁成半截。
    final lineHeightPx =
        settings.lineHeight * textScaler.scale(settings.fontSize);
    final pageHeight = math.max(120.0, height - lineHeightPx * 0.65);

    final pages = <_PageData>[];
    var current = <_PageSegment>[];
    var used = 0.0;
    for (final run in _paragraphRuns()) {
      final marker = _markerOf(run.text);
      if (marker != null) {
        // 插图按整块排版：占满一页时独占，否则接着当前页往下排。
        final blockHeight = math.min(
          _imageBlockHeight(marker.$2, marker.$3, width),
          math.max(80.0, height * 0.8),
        );
        if (current.isNotEmpty && used + blockHeight + gap > pageHeight) {
          pages.add(_PageData(segments: current));
          current = <_PageSegment>[];
          used = 0;
        }
        current.add(
          _PageSegment(
            start: run.start,
            end: run.end,
            paragraphStart: true,
            imageHeight: blockHeight,
          ),
        );
        used += blockHeight + gap;
        if (used >= pageHeight) {
          pages.add(_PageData(segments: current));
          current = <_PageSegment>[];
          used = 0;
        }
        continue;
      }
      var offset = run.start;
      var paragraphStart = true;
      while (offset < run.end) {
        final prefix = settings.indentFirstLine && paragraphStart ? '　　' : '';
        final remaining = _content.substring(offset, run.end);
        final available = pageHeight - used;
        if (available < settings.fontSize * 1.25) {
          if (current.isNotEmpty) {
            pages.add(_PageData(segments: current));
          }
          current = <_PageSegment>[];
          used = 0;
          continue;
        }
        final fitted = _fitText('$prefix$remaining', available - gap, measure);
        if (fitted.length <= prefix.length) {
          if (current.isNotEmpty) {
            pages.add(_PageData(segments: current));
            current = <_PageSegment>[];
            used = 0;
            continue;
          }
          // 极端窄高度下一个字也放不下：强制前进，避免死循环。
          final forcedEnd = math.min(offset + 1, run.end);
          current.add(
            _PageSegment(
              start: offset,
              end: forcedEnd,
              paragraphStart: paragraphStart,
            ),
          );
          used = pageHeight;
          offset = forcedEnd;
          paragraphStart = false;
          if (offset < run.end) {
            pages.add(_PageData(segments: current));
            current = <_PageSegment>[];
            used = 0;
          }
          continue;
        }
        final take = fitted.length - prefix.length;
        final end = math.min(offset + take, run.end);
        current.add(
          _PageSegment(start: offset, end: end, paragraphStart: paragraphStart),
        );
        used += measure('$prefix${_content.substring(offset, end)}') + gap;
        offset = end;
        paragraphStart = false;
        if (offset < run.end) {
          pages.add(_PageData(segments: current));
          current = <_PageSegment>[];
          used = 0;
        }
      }
    }
    if (current.isNotEmpty) {
      pages.add(_PageData(segments: current));
    }
    if (pages.isEmpty) {
      pages.add(const _PageData(segments: <_PageSegment>[]));
    }
    return pages;
  }

  String _fitText(
    String text,
    double available,
    double Function(String) measure,
  ) {
    if (available <= 0) return '';
    var low = 1;
    var high = text.length;
    var best = 0;
    while (low <= high) {
      final mid = (low + high) ~/ 2;
      var cut = mid;
      if (cut < text.length &&
          cut > 0 &&
          _isLowSurrogate(text.codeUnitAt(cut))) {
        cut -= 1;
      }
      if (cut <= 0) break;
      if (measure(text.substring(0, cut)) <= available) {
        best = cut;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return text.substring(0, best);
  }

  bool _isLowSurrogate(int codeUnit) =>
      codeUnit >= 0xDC00 && codeUnit <= 0xDFFF;

  void _onPageChanged(int index) {
    setState(() => _pageIndex = index);
    _updateProgress();
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 500), () {
      unawaited(_saveProgressNow());
    });
  }

  void _handlePointerDown(PointerDownEvent event) {
    _tapDownPosition = event.position;
    _tapDownAt = DateTime.now();
  }

  void _handlePointerUp(PointerUpEvent event) {
    final down = _tapDownPosition;
    final at = _tapDownAt;
    _tapDownPosition = null;
    _tapDownAt = null;
    if (down == null || at == null) return;
    if (DateTime.now().difference(at) > const Duration(milliseconds: 320)) {
      return;
    }
    if ((event.position - down).distance > 16) return;
    final width = MediaQuery.of(context).size.width;
    if (event.position.dx < width * 0.32) {
      _turnPage(-1);
    } else if (event.position.dx > width * 0.68) {
      _turnPage(1);
    } else {
      setState(() => _chromeVisible = !_chromeVisible);
    }
  }

  void _turnPage(int delta) {
    final target = _pageIndex + delta;
    if (target < 0) {
      if (_chapterIndex > 0) {
        _goToChapter(_chapterIndex - 1, fraction: 1);
      }
      return;
    }
    if (target >= _pages.length) {
      final book = _book;
      if (book != null && _chapterIndex < book.totalChapters - 1) {
        _goToChapter(_chapterIndex + 1);
      }
      return;
    }
    if (_pageController.hasClients) {
      final simulation = _app.settings.pageTurn == PageTurnEffect.simulation;
      _pageController.animateToPage(
        target,
        duration: Duration(milliseconds: simulation ? 320 : 220),
        curve: Curves.easeOut,
      );
    }
  }

  /// 将章节正文按段落切分，并记录每段在全章 `_content` 中的字符偏移，
  /// 供高亮定位与选区换算使用。
  List<_ParagraphRun> _paragraphRuns() {
    final runs = <_ParagraphRun>[];
    for (final m in RegExp(r'[^\n]+').allMatches(_content)) {
      final raw = m.group(0)!;
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final lead = raw.indexOf(trimmed);
      if (lead < 0) continue;
      runs.add(
        _ParagraphRun(
          text: trimmed,
          start: m.start + lead,
          end: m.start + lead + trimmed.length,
        ),
      );
    }
    return runs;
  }

  List<Widget> _buildParagraphs(
    ReaderSettings settings,
    ReaderPalette palette,
    List<String>? fallback,
    List<Highlight> chapterHighlights,
  ) {
    return _paragraphRuns()
        .map(
          (run) => _buildParagraphPiece(
            settings: settings,
            palette: palette,
            fallback: fallback,
            chapterHighlights: chapterHighlights,
            start: run.start,
            end: run.end,
            indentFirstLine: settings.indentFirstLine,
          ),
        )
        .toList();
  }

  Widget _buildParagraphPiece({
    required ReaderSettings settings,
    required ReaderPalette palette,
    required List<String>? fallback,
    required List<Highlight> chapterHighlights,
    required int start,
    required int end,
    required bool indentFirstLine,
    double? imageHeight,
  }) {
    final text = _content.substring(start, end);
    final marker = _markerOf(text);
    if (marker != null) {
      return _buildImageBlock(
        id: marker.$1,
        imgWidth: marker.$2,
        imgHeight: marker.$3,
        palette: palette,
        height: imageHeight,
      );
    }
    final prefix = indentFirstLine ? '　　' : '';
    final prefixLen = prefix.length;
    final baseStyle = TextStyle(
      fontSize: settings.fontSize,
      height: settings.lineHeight,
      color: palette.text,
      fontFamilyFallback: fallback,
      letterSpacing: 0.2,
    );
    final ttsRange = _activeTtsRange;
    final ttsPaint = Paint()..color = palette.accent.withValues(alpha: 0.4);
    // 合并持久化高亮与当前朗读句的临时高亮为统一标记，按偏移排序后切片，
    // 重叠区域以前者为准（避免文本重复）。
    final marks = <_TextMark>[];
    for (final h in chapterHighlights) {
      if (!(h.start < end && h.end > start)) continue;
      final os = (h.start - start).clamp(0, text.length).toInt();
      final oe = (h.end - start).clamp(0, text.length).toInt();
      if (oe <= os) continue;
      marks.add(_TextMark(os, oe, _highlightPaint(h.color)));
    }
    if (ttsRange != null) {
      final (ts, te) = ttsRange;
      if (ts < end && te > start) {
        final os = (ts - start).clamp(0, text.length).toInt();
        final oe = (te - start).clamp(0, text.length).toInt();
        if (oe > os) marks.add(_TextMark(os, oe, ttsPaint));
      }
    }
    marks.sort((a, b) => a.start.compareTo(b.start));
    final children = <TextSpan>[TextSpan(text: prefix)];
    var cursor = 0;
    for (final m in marks) {
      final markStart = math.max(m.start, cursor);
      final markEnd = m.end.clamp(0, text.length).toInt();
      if (markStart > cursor) {
        children.add(TextSpan(text: text.substring(cursor, markStart)));
      }
      if (markEnd > markStart) {
        children.add(
          TextSpan(
            text: text.substring(markStart, markEnd),
            style: TextStyle(background: m.paint),
          ),
        );
      }
      cursor = math.max(cursor, markEnd);
    }
    if (cursor < text.length) {
      children.add(TextSpan(text: text.substring(cursor)));
    }
    return Padding(
      padding: EdgeInsets.only(bottom: settings.fontSize * 0.82),
      child: SelectableText.rich(
        TextSpan(style: baseStyle, children: children),
        textAlign: TextAlign.justify,
        cursorColor: palette.accent,
        onSelectionChanged: (selection, cause) {
          if (selection.isCollapsed) {
            if (_activeSelection != null) {
              setState(() => _activeSelection = null);
            }
            return;
          }
          final selStart = (start + selection.start - prefixLen)
              .clamp(0, _content.length)
              .toInt();
          final selEnd = (start + selection.end - prefixLen)
              .clamp(0, _content.length)
              .toInt();
          if (selEnd <= selStart) return;
          setState(() {
            _activeSelection = TextSelection(
              baseOffset: selStart,
              extentOffset: selEnd,
            );
          });
        },
      ),
    );
  }

  Paint _highlightPaint(String colorKey) {
    final base =
        _highlightBaseColors[colorKey] ??
        _highlightBaseColors[HighlightColors.yellow]!;
    return Paint()..color = base.withValues(alpha: 0.5);
  }

  static const Map<String, Color> _highlightBaseColors = {
    HighlightColors.yellow: Color(0xFFFFF59D),
    HighlightColors.green: Color(0xFFB9F6CA),
    HighlightColors.blue: Color(0xFFBBDEFB),
    HighlightColors.pink: Color(0xFFF8BBD0),
  };

  Widget _buildLoadingPlaceholder(ReaderPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: List.generate(5, (index) {
        return Container(
          height: 13,
          width: index == 4 ? 180 : double.infinity,
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: palette.divider.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(4),
          ),
        );
      }),
    );
  }

  Widget _buildChapterFooter(ReaderPalette palette) {
    final book = _book!;
    final hasPrev = _chapterIndex > 0;
    final hasNext = _chapterIndex < book.totalChapters - 1;
    return Column(
      children: [
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.check_circle_outline,
              size: 14,
              color: palette.secondary,
            ),
            const SizedBox(width: 6),
            Text(
              '本章完',
              style: TextStyle(fontSize: 11.5, color: palette.secondary),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: hasPrev
                    ? () => _goToChapter(_chapterIndex - 1)
                    : null,
                style: OutlinedButton.styleFrom(
                  foregroundColor: palette.text,
                  side: BorderSide(color: palette.divider),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                child: const Text('上一章', style: TextStyle(fontSize: 12.5)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: hasNext
                    ? () => _goToChapter(_chapterIndex + 1)
                    : null,
                style: FilledButton.styleFrom(
                  backgroundColor: palette.accent.withValues(alpha: 0.16),
                  foregroundColor: palette.accent,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                child: Text(
                  hasNext ? '下一章' : '已是最后一章',
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTopBar(ReaderSettings settings, ReaderPalette palette) {
    return Container(
      color: palette.panel.withValues(alpha: 0.97),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(
            children: [
              IconButton(
                tooltip: '返回',
                onPressed: () => Navigator.of(context).maybePop(),
                icon: Icon(
                  Icons.arrow_back_ios_new,
                  size: 18,
                  color: palette.text,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _book!.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: palette.text,
                      ),
                    ),
                    Text(
                      _currentChapterTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10, color: palette.secondary),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: _bookmarked ? '移除书签' : '添加书签',
                onPressed: _toggleBookmark,
                icon: Icon(
                  _bookmarked ? Icons.bookmark : Icons.bookmark_border,
                  size: 20,
                  color: _bookmarked ? palette.accent : palette.text,
                ),
              ),
              IconButton(
                tooltip: '我的笔记',
                onPressed: _openNotes,
                icon: Icon(Icons.edit_note, size: 20, color: palette.text),
              ),
              IconButton(
                tooltip: _ttsActiveTooltip,
                onPressed: _toggleTts,
                icon: Icon(
                  _ttsActive ? Icons.headphones : Icons.headphones_outlined,
                  size: 20,
                  color: _ttsActive ? palette.accent : palette.text,
                ),
              ),
              IconButton(
                tooltip: '目录',
                onPressed: _openToc,
                icon: Icon(
                  Icons.format_list_bulleted,
                  size: 20,
                  color: palette.text,
                ),
              ),
              IconButton(
                tooltip: '阅读设置',
                onPressed: _openSettings,
                icon: Icon(Icons.text_fields, size: 20, color: palette.text),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(ReaderSettings settings, ReaderPalette palette) {
    final book = _book!;
    return Container(
      color: palette.panel.withValues(alpha: 0.97),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildTtsBar(palette),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _buildBarAction(
                    icon: Icons.format_list_bulleted,
                    label: '目录',
                    palette: palette,
                    onTap: _openToc,
                  ),
                  _buildBarAction(
                    icon: Icons.text_fields,
                    label: '设置',
                    palette: palette,
                    onTap: _openSettings,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Row(
                children: [
                  TextButton(
                    onPressed: _chapterIndex > 0
                        ? () => _goToChapter(_chapterIndex - 1)
                        : null,
                    style: TextButton.styleFrom(foregroundColor: palette.text),
                    child: const Text('上一章', style: TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: ValueListenableBuilder<double>(
                      valueListenable: _progress,
                      builder: (context, value, _) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Text(
                              '第 ${_chapterIndex + 1} / ${book.totalChapters} 章 · '
                              '${(value * 100).round()}%',
                              style: TextStyle(
                                fontSize: 11,
                                color: palette.text,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 6),
                            ProgressLine(
                              value: value,
                              height: 3,
                              color: palette.accent,
                            ),
                            const SizedBox(height: 5),
                            Text(
                              _savedAt == null
                                  ? '阅读进度自动保存'
                                  : '进度已保存 ${formatClock(_savedAt!)}',
                              style: TextStyle(
                                fontSize: 9.5,
                                color: palette.secondary,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 4),
                  TextButton(
                    onPressed: _chapterIndex < book.totalChapters - 1
                        ? () => _goToChapter(_chapterIndex + 1)
                        : null,
                    style: TextButton.styleFrom(foregroundColor: palette.text),
                    child: const Text('下一章', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBarAction({
    required IconData icon,
    required String label,
    required ReaderPalette palette,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 19, color: palette.text),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(fontSize: 10, color: palette.secondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTtsBar(ReaderPalette palette) {
    final active =
        _ttsReady &&
        (_tts.isAvailable.value || _tts.offlineReady) &&
        _tts.status.value != TtsStatus.idle;
    if (!active) return const SizedBox.shrink();
    final idx = _tts.currentIndex.value;
    final total = _tts.sentenceCount;
    final speaking = _tts.status.value == TtsStatus.speaking;
    final rateText = (_tts.rate / TtsService.normalRate).toStringAsFixed(1);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        color: palette.accent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.divider),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: '上一句',
            onPressed: idx > 0
                ? () => unawaited(_tts.previousSentence())
                : null,
            icon: Icon(Icons.skip_previous, size: 20, color: palette.text),
          ),
          IconButton(
            tooltip: speaking ? '暂停' : '继续',
            onPressed: speaking
                ? () => unawaited(_tts.pause())
                : () => unawaited(_tts.resume()),
            icon: Icon(
              speaking ? Icons.pause_circle : Icons.play_circle,
              size: 26,
              color: palette.accent,
            ),
          ),
          IconButton(
            tooltip: '停止',
            onPressed: _stopTts,
            icon: Icon(
              Icons.stop_circle_outlined,
              size: 22,
              color: palette.text,
            ),
          ),
          IconButton(
            tooltip: '下一句',
            onPressed: idx < total - 1
                ? () => unawaited(_tts.nextSentence())
                : null,
            icon: Icon(Icons.skip_next, size: 20, color: palette.text),
          ),
          IconButton(
            tooltip: '发音人',
            onPressed: () => unawaited(_openVoicePicker()),
            icon: Icon(Icons.record_voice_over, size: 20, color: palette.text),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  total > 0 ? '第 ${idx + 1} / $total 句' : '朗读中',
                  style: TextStyle(fontSize: 10.5, color: palette.secondary),
                ),
                Row(
                  children: [
                    Icon(Icons.speed, size: 12, color: palette.secondary),
                    Expanded(
                      child: Slider(
                        value: _tts.rate,
                        min: TtsService.minRate,
                        max: TtsService.maxRate,
                        divisions: 8,
                        onChanged: _setTtsRate,
                        activeColor: palette.accent,
                      ),
                    ),
                    Text(
                      '${rateText}x',
                      style: TextStyle(fontSize: 10, color: palette.secondary),
                    ),
                    const SizedBox(width: 6),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ParagraphRun {
  const _ParagraphRun({
    required this.text,
    required this.start,
    required this.end,
  });

  final String text;
  final int start;
  final int end;
}

/// 段落内需要着色的文本区间（持久化高亮或 TTS 当前句），偏移相对段落文本。
class _TextMark {
  const _TextMark(this.start, this.end, this.paint);

  final int start;
  final int end;
  final Paint paint;
}

/// 一页中的一段文字，偏移相对整章 `_content`，便于选区与高亮复用。
class _PageSegment {
  const _PageSegment({
    required this.start,
    required this.end,
    required this.paragraphStart,
    this.imageHeight,
  });

  final int start;
  final int end;
  final bool paragraphStart;

  /// 插图块在翻页模式下的显示高度；纯文字段为 null。
  final double? imageHeight;
}

class _PageData {
  const _PageData({required this.segments});

  final List<_PageSegment> segments;
}

/// 离线语音包下载 / 解压进度弹窗。
class _OfflineVoiceDialog extends StatelessWidget {
  const _OfflineVoiceDialog({required this.engine});

  final OfflineTtsEngine engine;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('正在安装「${engine.voice.name}」'),
      content: SizedBox(
        width: 300,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ValueListenableBuilder<OfflineTtsPhase>(
              valueListenable: engine.phase,
              builder: (context, phase, _) {
                final label = switch (phase) {
                  OfflineTtsPhase.downloading =>
                    '正在下载语音模型（${engine.voice.sizeLabel}）…',
                  OfflineTtsPhase.extracting => '正在解压语音模型…',
                  OfflineTtsPhase.ready => '安装完成',
                  OfflineTtsPhase.error => '安装失败',
                  _ => '准备中…',
                };
                return Text(label, style: const TextStyle(fontSize: 13));
              },
            ),
            const SizedBox(height: 12),
            ValueListenableBuilder<double>(
              valueListenable: engine.progress,
              builder: (context, value, _) {
                final progress = value.clamp(0.0, 1.0);
                return Column(
                  children: [
                    LinearProgressIndicator(
                      value: progress <= 0 ? null : progress,
                    ),
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        '${(progress * 100).round()}%',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                );
              },
            ),
            ValueListenableBuilder<String?>(
              valueListenable: engine.error,
              builder: (context, message, _) {
                if (message == null || message.isEmpty) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    message,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            engine.cancelDownload();
            Navigator.of(context).pop(false);
          },
          child: const Text('取消'),
        ),
      ],
    );
  }
}
