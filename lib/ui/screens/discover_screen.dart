import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/book.dart';
import '../../data/services/recommendation_service.dart';
import '../../data/services/sample_library.dart';
import '../../state/app_state.dart';
import '../actions/book_actions.dart';
import '../widgets/book_cover.dart';
import '../widgets/common.dart';
import 'search_screen.dart';
import 'source_management_screen.dart';

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key});

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  String? _selectedCategory;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final meta = recommendedMeta;
    final shelfTitles = state.books.map((book) => book.title).toSet();
    final profile = profileFromShelf(
      state.books.map((book) => book.title).toList(),
      meta,
    );
    final categories = allCategories(meta);

    List<BookMeta> filter(List<BookMeta> list) => _selectedCategory == null
        ? list
        : list.where((m) => m.category == _selectedCategory).toList();

    final guess = profile.isEmpty
        ? filter(hotRanking(meta)).take(6).toList()
        : filter(guessYouLike(profile, meta, excludeTitles: shelfTitles));
    final hot = filter(hotRanking(meta));
    final arrivals = filter(newArrivals(meta));
    final picks = filter(editorsPick(meta));

    return SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
            children: [
              const Text(
                '发现',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 5),
              const Text(
                '为你推荐 · 热门榜单 · 全网书源',
                style: TextStyle(fontSize: 11.5, color: AppColors.muted),
              ),
              const SizedBox(height: 20),
              _buildCloudCard(context, state),
              const SizedBox(height: 16),
              _buildSourceCard(state),
              const SizedBox(height: 20),
              _buildCategoryNav(categories),
              const SizedBox(height: 20),
              _buildGuessSection(guess, profile),
              _buildHorizontalSection('热门榜单', Icons.local_fire_department_outlined, hot),
              _buildHorizontalSection('编辑精选', Icons.stars_rounded, picks),
              _buildHorizontalSection('新书速递', Icons.auto_awesome_outlined, arrivals),
              const SectionHeader(
                title: '内置样章',
                subtitle: '静阁原创样章，点击即可加入书架并开始阅读',
              ),
              for (final sample in sampleBooks) _SampleBookRow(sample: sample),
              const SizedBox(height: 18),
              Text(
                '推荐与榜单基于本地元数据与你的阅读行为生成，无真实后端；全网结果来自已启用书源。',
                style: TextStyle(
                  fontSize: 10.5,
                  color: AppColors.muted.withValues(alpha: 0.9),
                  height: 1.7,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryNav(List<String> categories) {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: categories.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final label = index == 0 ? '全部' : categories[index - 1];
          final selected = index == 0
              ? _selectedCategory == null
              : _selectedCategory == categories[index - 1];
          return ChoiceChip(
            label: Text(label),
            selected: selected,
            onSelected: (_) {
              setState(() {
                _selectedCategory = index == 0 ? null : categories[index - 1];
              });
            },
          );
        },
      ),
    );
  }

  Widget _buildGuessSection(List<BookMeta> guess, ReadingProfile profile) {
    if (guess.isEmpty) return const SizedBox.shrink();
    final subtitle = profile.isEmpty
        ? '还没有阅读记录，先为你推荐热门好书'
        : '根据你的书架与阅读偏好推荐';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(title: '猜你喜欢', subtitle: subtitle),
        _horizontalList(guess),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildHorizontalSection(String title, IconData icon, List<BookMeta> list) {
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(title: title, icon: icon),
        _horizontalList(list),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _horizontalList(List<BookMeta> list) {
    return SizedBox(
      height: 210,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: list.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) => _MetaBookCard(meta: list[index]),
      ),
    );
  }

  Widget _buildCloudCard(BuildContext context, AppState state) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.mossDark, AppColors.moss],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: AppColors.mossDark.withValues(alpha: 0.22),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.cloud_done_outlined,
                  color: Colors.white,
                  size: 21,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '云端书库',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      '阅读进度 · 书签 · 阅读设置 · 书源',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
              if (state.syncing)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              else
                const MetaTag(
                  label: '本地模拟',
                  color: Colors.white,
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            state.lastSyncedAt == null
                ? '还没有同步记录。点击「立即同步」，体验进度、书签与设置的云端备份流程。'
                : '上次同步：${formatRelativeTime(state.lastSyncedAt)} · '
                    '已同步 ${state.books.length} 本书的阅读进度',
            style: const TextStyle(
              fontSize: 11.5,
              color: Colors.white70,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: state.syncing
                    ? null
                    : () => _runSync(context, state),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: AppColors.mossDark,
                  disabledBackgroundColor: Colors.white54,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  minimumSize: const Size(0, 36),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                icon: const Icon(Icons.sync, size: 16),
                label: Text(state.syncing ? '同步中…' : '立即同步'),
              ),
              TextButton.icon(
                onPressed: state.syncing
                    ? null
                    : () => _restoreFromCloud(context, state),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  textStyle: const TextStyle(fontSize: 11.5),
                ),
                icon: const Icon(Icons.devices_outlined, size: 16),
                label: const Text('模拟换设备恢复'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSourceCard(AppState state) {
    return SurfaceCard(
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
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.hub_outlined,
              color: AppColors.accent,
              size: 21,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '书源管理',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '已启用 ${state.enabledSourceCount} 个 · '
                  '验证可用 ${state.availableSourceCount} 个 · '
                  '支持 JSON 导入',
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
          const Icon(
            Icons.chevron_right,
            size: 20,
            color: AppColors.muted,
          ),
        ],
      ),
    );
  }

  Future<void> _runSync(BuildContext context, AppState state) async {
    try {
      final result = await state.syncNow();
      if (!context.mounted) return;
      showAppSnack(
        context,
        '同步完成：上传 ${result.uploadedCount} 项，拉取 ${result.downloadedCount} 项（本地模拟云端）',
      );
    } catch (error) {
      if (!context.mounted) return;
      showAppSnack(context, '同步失败：$error');
    }
  }

  Future<void> _restoreFromCloud(BuildContext context, AppState state) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('模拟换设备恢复'),
        content: const Text(
          '将用云端备份覆盖本机的阅读进度、书签、阅读设置与书源，用于演示跨设备恢复流程。\n\n'
          '书籍正文不会重复下载；云端没有备份时需要先执行一次「立即同步」。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('开始恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      final result = await state.restoreFromCloud();
      if (!context.mounted) return;
      showAppSnack(
        context,
        '已从云端恢复 ${result.books.length} 本书的进度、${result.bookmarks.length} 条书签与 ${result.sources.length} 个书源',
      );
    } catch (error) {
      if (!context.mounted) return;
      showAppSnack(context, '恢复失败：$error');
    }
  }
}

Book _metaToBook(BookMeta meta) => Book(
      id: 'meta-${meta.title.hashCode}',
      title: meta.title,
      author: meta.author,
      format: BookFormat.txt,
      totalChapters: 0,
      charCount: 0,
      addedAt: DateTime.now(),
      origin: 'meta',
      coverSeed: meta.coverSeed,
      progressUpdatedAt: DateTime.now(),
    );

class _MetaBookCard extends StatelessWidget {
  const _MetaBookCard({required this.meta});

  final BookMeta meta;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final inShelf = state.bookByTitle(meta.title) != null;
    return SizedBox(
      width: 116,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _onTap(context, state),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BookCover(book: _metaToBook(meta), width: 116, height: 156),
            const SizedBox(height: 7),
            Text(
              meta.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                const Icon(Icons.star, size: 11, color: AppColors.accent),
                const SizedBox(width: 3),
                Text(
                  meta.rating.toStringAsFixed(1),
                  style: const TextStyle(fontSize: 10.5, color: AppColors.muted),
                ),
                const Spacer(),
                if (inShelf)
                  const Icon(Icons.check_circle, size: 12, color: AppColors.moss)
                else if (meta.hasSample)
                  const Text(
                    '可阅读',
                    style: TextStyle(fontSize: 9.5, color: AppColors.moss),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _onTap(BuildContext context, AppState state) {
    if (meta.hasSample) {
      final sample = sampleByTitle(meta.title);
      if (sample == null) return;
      final existing = state.bookByTitle(meta.title);
      if (existing != null) {
        openReader(context, existing.id);
      } else {
        addSampleToShelf(context, sample);
      }
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SearchScreen(initialQuery: meta.title),
        ),
      );
    }
  }
}

class _SampleBookRow extends StatelessWidget {
  const _SampleBookRow({required this.sample});

  final SampleBook sample;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final existing = state.bookByTitle(sample.title);
    final sampleBook = Book(
      id: sample.key,
      title: sample.title,
      author: sample.author,
      format: BookFormat.txt,
      totalChapters: sample.chapters.length,
      charCount: sample.chapters.fold(
        0,
        (sum, chapter) => sum + chapter.content.length,
      ),
      addedAt: DateTime.now(),
      origin: 'sample',
      coverSeed: sample.key.hashCode.abs() % 6,
      progressUpdatedAt: DateTime.now(),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SurfaceCard(
        padding: const EdgeInsets.all(14),
        onTap: () {
          if (existing != null) {
            openReader(context, existing.id);
          } else {
            addSampleToShelf(context, sample);
          }
        },
        child: Row(
          children: [
            BookCover(book: sampleBook, width: 58, height: 80),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          sample.title,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                      ),
                      const MetaTag(label: '内置样章'),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    sample.intro,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.muted,
                      height: 1.55,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${sample.author} · ${sample.chapters.length} 章',
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (existing != null)
              const Icon(
                Icons.check_circle,
                color: AppColors.moss,
                size: 22,
              )
            else
              FilledButton.tonal(
                onPressed: () => addSampleToShelf(context, sample),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.moss.withValues(alpha: 0.12),
                  foregroundColor: AppColors.moss,
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: const TextStyle(fontSize: 11.5),
                ),
                child: const Text('加入书架'),
              ),
          ],
        ),
      ),
    );
  }
}
