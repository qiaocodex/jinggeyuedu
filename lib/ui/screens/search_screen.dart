import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../data/models/book.dart';
import '../../data/models/search_result.dart';
import '../../state/app_state.dart';
import '../actions/book_actions.dart';
import '../widgets/book_list_tile.dart';
import '../widgets/common.dart';
import 'source_management_screen.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.initialQuery});

  /// 从发现页等入口跳转时预填的关键词，首帧后自动提交一次。
  final String? initialQuery;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  String _query = '';
  bool _aggregate = false;
  AggregatedSearchResult? _aggResult;
  bool _aggLoading = false;
  int _searchGen = 0;

  /// 详情页补抓到的封面（key 为去重键），用于搜索结果即时显示。
  final Map<String, String> _coverUrls = <String, String>{};

  static const _suggestions = ['静阁夜读', '山海拾遗', '随笔', '志怪', '阅读'];

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuery;
    if (initial != null && initial.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _submit(initial);
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return;
    _controller.text = trimmed;
    _controller.selection = TextSelection.collapsed(offset: trimmed.length);
    setState(() => _query = trimmed);
    final state = context.read<AppState>();
    unawaited(state.addSearchHistory(trimmed));
    if (_aggregate) {
      _runAggregatedSearch();
    }
  }

  void _switchMode(bool aggregate) {
    if (_aggregate == aggregate) return;
    setState(() {
      _aggregate = aggregate;
      _aggResult = null;
    });
    if (aggregate && _query.trim().isNotEmpty) {
      _runAggregatedSearch();
    }
  }

  Future<void> _runAggregatedSearch() async {
    // 代际号：快速连搜时丢弃过期结果，避免慢请求覆盖新查询的展示。
    final gen = ++_searchGen;
    _coverUrls.clear();
    setState(() {
      _aggLoading = true;
      _aggResult = null;
    });
    try {
      final result = await context.read<AppState>().aggregatedSearch(_query);
      if (gen != _searchGen || !mounted) return;
      setState(() {
        _aggResult = result;
        _aggLoading = false;
      });
      unawaited(_loadResultCovers(result, gen));
    } catch (error) {
      if (gen != _searchGen || !mounted) return;
      setState(() {
        _aggLoading = false;
        _aggResult = AggregatedSearchResult(
          items: const <SearchResultItem>[],
          sourceErrors: ['搜索出错：$error'],
        );
      });
    }
  }

  /// 搜索结果页通常没有封面图，逐批从详情页补抓，边抓边刷新。
  Future<void> _loadResultCovers(AggregatedSearchResult result, int gen) async {
    final state = context.read<AppState>();
    final targets = result.items
        .where((item) => item.coverUrl == null || item.coverUrl!.isEmpty)
        .where((item) => (item.detailUrl ?? '').isNotEmpty)
        .take(12)
        .toList();
    for (var start = 0; start < targets.length; start += 3) {
      if (!mounted || gen != _searchGen) return;
      final batch = targets.skip(start).take(3).toList();
      final urls = await Future.wait(
        batch.map((item) => state.fetchCoverUrlFor(item)),
      );
      var updated = false;
      for (var i = 0; i < batch.length; i++) {
        final url = urls[i];
        if (url == null || url.isEmpty) continue;
        if (_coverUrls[batch[i].dedupKey] != url) {
          _coverUrls[batch[i].dedupKey] = url;
          updated = true;
        }
      }
      if (updated && mounted) setState(() {});
    }
  }

  Future<void> _addAndRead(SearchResultItem item) async {
    final state = context.read<AppState>();
    final needFetch = !item.hasContent;
    if (needFetch) {
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => const AlertDialog(
            content: Row(
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.4),
                ),
                SizedBox(width: 16),
                Expanded(child: Text('正在获取书籍目录，正文会在阅读时按章加载…')),
              ],
            ),
          ),
        ),
      );
    }
    try {
      final book = await state.addSearchResultToShelf(item);
      if (!mounted) return;
      if (needFetch) Navigator.of(context, rootNavigator: true).pop();
      if (book != null) {
        showAppSnack(context, '已加入书架：《${item.title}》');
        openReader(context, book.id);
      } else {
        showAppSnack(context, '《${item.title}》暂无可加入的正文');
      }
    } catch (error) {
      if (!mounted) return;
      if (needFetch) Navigator.of(context, rootNavigator: true).pop();
      showAppSnack(
        context,
        '抓取正文失败：${error is FormatException ? error.message : error}',
      );
    }
  }

  void _findFullText(SearchResultItem item) {
    showAppSnack(context, '已用「${item.title}」重新搜索全网，寻找可加入的正文');
    _submit(item.title);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final results = state.searchBooks(_query);
    final queryEmpty = _query.trim().isEmpty;

    return SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '搜索',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                              letterSpacing: 0.5,
                            ),
                          ),
                          SizedBox(height: 5),
                          Text(
                            '本地书库即时搜索 · 全网书源聚合搜索',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _buildModeToggle(),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _controller,
                  autofocus: false,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _submit,
                  onChanged: (value) => setState(() => _query = value),
                  style: const TextStyle(fontSize: 13.5, color: AppColors.ink),
                  decoration: InputDecoration(
                    hintText: '输入书名、作者或关键词…',
                    hintStyle: const TextStyle(
                      fontSize: 13,
                      color: AppColors.muted,
                    ),
                    prefixIcon: const Icon(
                      Icons.search,
                      size: 20,
                      color: AppColors.muted,
                    ),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清空',
                            icon: const Icon(
                              Icons.close,
                              size: 17,
                              color: AppColors.muted,
                            ),
                            onPressed: () {
                              _controller.clear();
                              setState(() {
                                _query = '';
                                _aggResult = null;
                              });
                            },
                          ),
                    filled: true,
                    fillColor: AppColors.card,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 14,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(13),
                      borderSide: const BorderSide(color: AppColors.line),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(13),
                      borderSide: const BorderSide(color: AppColors.line),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(13),
                      borderSide: const BorderSide(color: AppColors.moss),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: queryEmpty
                      ? _buildIdle(context, state)
                      : _aggregate
                      ? _buildAggregateResults(context, state)
                      : _buildLocalResults(context, results),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildModeToggle() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _modeChip(
            label: '本地',
            selected: !_aggregate,
            onTap: () => _switchMode(false),
          ),
          _modeChip(
            label: '全网',
            selected: _aggregate,
            onTap: () => _switchMode(true),
          ),
        ],
      ),
    );
  }

  Widget _modeChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(11),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.moss : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : AppColors.muted,
          ),
        ),
      ),
    );
  }

  Widget _buildIdle(BuildContext context, AppState state) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        if (state.searchHistory.isNotEmpty) ...[
          SectionHeader(
            title: '搜索历史',
            action: TextButton.icon(
              onPressed: () => state.clearSearchHistory(),
              icon: const Icon(Icons.delete_sweep_outlined, size: 15),
              label: const Text('清空', style: TextStyle(fontSize: 11.5)),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: state.searchHistory
                .map(
                  (keyword) => InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => _submit(keyword),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: Text(
                        keyword,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 28),
        ],
        const SectionHeader(title: '热门推荐'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _suggestions
              .map(
                (keyword) => ActionChip(
                  label: Text(keyword),
                  onPressed: () => _submit(keyword),
                  backgroundColor: AppColors.moss.withValues(alpha: 0.07),
                  side: BorderSide(
                    color: AppColors.moss.withValues(alpha: 0.18),
                  ),
                  labelStyle: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.moss,
                  ),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 30),
        SurfaceCard(
          padding: const EdgeInsets.all(16),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const SourceManagementScreen(),
              ),
            );
          },
          child: Row(
            children: [
              const Icon(Icons.hub_outlined, color: AppColors.accent, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '书源状态',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '已启用 ${state.enabledSourceCount} 个 · '
                      '验证可用 ${state.availableSourceCount} 个。'
                      '支持本地即时搜索与全网多源聚合搜索。',
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: AppColors.muted,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 20, color: AppColors.muted),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLocalResults(BuildContext context, List<Book> results) {
    if (results.isEmpty) {
      return EmptyState(
        icon: Icons.search_off,
        title: '没有找到相关书籍',
        description:
            '本地书库暂无「$_query」的匹配结果。\n'
            '可以切换到「全网」聚合搜索，或导入一本本地书籍。',
        actions: [
          OutlinedButton.icon(
            onPressed: () => _switchMode(true),
            icon: const Icon(Icons.travel_explore, size: 17),
            label: const Text('全网搜索'),
          ),
          OutlinedButton.icon(
            onPressed: () => pickAndImportBook(context),
            icon: const Icon(Icons.upload_file_outlined, size: 17),
            label: const Text('导入本地书籍'),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            '找到 ${results.length} 本与「$_query」相关的书',
            style: const TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.only(bottom: 32),
            itemCount: results.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final book = results[index];
              return BookListTile(
                book: book,
                onTap: () {
                  _submit(_query);
                  openReader(context, book.id);
                },
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppColors.muted,
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildAggregateResults(BuildContext context, AppState state) {
    if (_aggLoading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text(
              '正在并发搜索各书源…',
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ],
        ),
      );
    }
    final result = _aggResult;
    if (result == null) {
      return EmptyState(
        icon: Icons.travel_explore,
        title: '全网搜索就绪',
        description: '输入关键词后回车，或切换到「全网」后自动开始搜索。',
      );
    }
    final items = result.items;
    final errors = result.sourceErrors;
    // 失败源较多时合并展示，避免整屏都是警示条；JS 规则源单独汇总。
    final jsCount = errors.where((e) => e.contains('JavaScript')).length;
    final otherErrors = errors.where((e) => !e.contains('JavaScript')).toList();
    final shownErrors = <String>[
      ...otherErrors.take(3),
      if (jsCount > 0) '$jsCount 个书源因包含 JavaScript 规则暂不可用',
      if (otherErrors.length > 3) '另有 ${otherErrors.length - 3} 个书源暂不可用',
    ];
    if (items.isEmpty && errors.isEmpty) {
      return EmptyState(
        icon: Icons.search_off,
        title: '全网暂无结果',
        description: '已查询所有启用书源，没有匹配「$_query」的结果。',
        actions: [
          OutlinedButton.icon(
            onPressed: () => _switchMode(false),
            icon: const Icon(Icons.home_outlined, size: 17),
            label: const Text('查看本地结果'),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final message in shownErrors) ...[
          _errorBanner(message),
          const SizedBox(height: 6),
        ],
        if (shownErrors.isNotEmpty) const SizedBox(height: 4),
        if (items.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              '找到 ${items.length} 条结果'
              '${errors.isEmpty ? '' : '（部分源暂不可用，见上方提示）'}',
              style: const TextStyle(fontSize: 11, color: AppColors.muted),
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.only(bottom: 32),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) =>
                  _buildAggregateTile(context, state, items[index]),
            ),
          ),
        ] else ...[
          const SizedBox(height: 12),
          const Center(
            child: Text(
              '可用书源暂无匹配结果',
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ),
        ],
      ],
    );
  }

  Widget _errorBanner(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, size: 16, color: AppColors.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(fontSize: 11.5, color: AppColors.accent),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAggregateTile(
    BuildContext context,
    AppState state,
    SearchResultItem item,
  ) {
    final shelfBook = state.bookByTitle(item.title);
    return SurfaceCard(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _resultCover(item),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  [
                    item.author,
                    if (item.publishYear != null) '${item.publishYear}',
                  ].join(' · '),
                  style: const TextStyle(fontSize: 11, color: AppColors.muted),
                ),
                if (item.intro != null && item.intro!.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    item.intro!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.muted,
                      height: 1.5,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final name in item.sourceNames)
                      MetaTag(label: name, color: AppColors.moss),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _buildActionButton(context, item, shelfBook),
        ],
      ),
    );
  }

  Widget _buildActionButton(
    BuildContext context,
    SearchResultItem item,
    Book? shelfBook,
  ) {
    if (shelfBook != null) {
      return FilledButton.icon(
        onPressed: () => openReader(context, shelfBook.id),
        icon: const Icon(Icons.menu_book, size: 16),
        label: const Text('阅读'),
      );
    }
    if (item.hasContent || item.detailUrl != null) {
      return FilledButton.icon(
        onPressed: () => _addAndRead(item),
        icon: const Icon(Icons.add, size: 16),
        label: const Text('加入书架'),
      );
    }
    return OutlinedButton.icon(
      onPressed: () => _findFullText(item),
      icon: const Icon(Icons.search, size: 15),
      label: const Text('去查找正文'),
    );
  }

  Widget _resultCover(SearchResultItem item) {
    final url = _coverUrls[item.dedupKey] ?? item.coverUrl;
    if (url != null && url.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.network(
          url,
          width: 54,
          height: 74,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _placeholderCover(item),
        ),
      );
    }
    return _placeholderCover(item);
  }

  Widget _placeholderCover(SearchResultItem item) {
    final text = item.title.length > 2
        ? item.title.substring(0, 2)
        : (item.title.isEmpty ? '书' : item.title);
    return Container(
      width: 54,
      height: 74,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        gradient: const LinearGradient(
          colors: [Color(0xFF3E6B58), Color(0xFF24463A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
