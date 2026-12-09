import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/book.dart';
import '../../data/services/sample_library.dart';
import '../../state/app_state.dart';
import '../actions/book_actions.dart';
import '../widgets/book_cover.dart';
import '../widgets/common.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.onOpenSearch,
    required this.onOpenShelf,
  });

  final VoidCallback onOpenSearch;
  final VoidCallback onOpenShelf;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final now = DateTime.now();
    final continueBook = state.continueReading;
    final recent = state.recentBooks.take(8).toList();
    final samples = sampleBooks
        .where((sample) => state.bookByTitle(sample.title) == null)
        .toList();

    return SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${greetingFor(now)}，${state.profile.nickname}',
                          style: const TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                            letterSpacing: 0.3,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '${formatDateHeader(now)} · 让阅读慢一点',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.moss.withValues(alpha: 0.09),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.auto_awesome,
                          size: 13,
                          color: AppColors.moss,
                        ),
                        SizedBox(width: 5),
                        Text(
                          '第三阶段 · 云盘书库',
                          style: TextStyle(
                            fontSize: 10,
                            color: AppColors.moss,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              _SearchEntry(onTap: onOpenSearch),
              const SizedBox(height: 26),
              if (continueBook != null) ...[
                SectionHeader(
                  title: '继续阅读',
                  subtitle: continueBook.progress > 0
                      ? '上次读到 ${formatRelativeTime(continueBook.lastReadAt)}'
                      : '选一本，开始你的第一次阅读',
                ),
                _ContinueCard(book: continueBook),
              ] else
                _WelcomeCard(
                  onImport: () => pickAndImportBook(context),
                  onLoadSample: () => addSampleToShelf(context, sampleBooks.first),
                ),
              if (recent.isNotEmpty) ...[
                const SizedBox(height: 28),
                SectionHeader(
                  title: '最近在读',
                  action: TextButton(
                    onPressed: onOpenShelf,
                    child: const Text('全部书架', style: TextStyle(fontSize: 12)),
                  ),
                ),
                SizedBox(
                  height: 196,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: recent.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, index) =>
                        _RecentBookCard(book: recent[index]),
                  ),
                ),
              ],
              const SizedBox(height: 28),
              SectionHeader(
                title: '发现好书',
                subtitle: '内置公测样章，无需联网即可体验完整阅读流程',
              ),
              if (samples.isEmpty)
                const _AllSamplesAddedCard()
              else
                for (final sample in samples) _SampleTile(sample: sample),
              const SizedBox(height: 16),
              _ImportCard(onImport: () => pickAndImportBook(context)),
              const SizedBox(height: 30),
              const _RoadmapNote(),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchEntry extends StatelessWidget {
  const _SearchEntry({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      onTap: onTap,
      child: Row(
        children: [
          const Icon(Icons.search, size: 19, color: AppColors.muted),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              '搜索书名、作者或关键词',
              style: TextStyle(fontSize: 13, color: AppColors.muted),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: AppColors.moss,
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Text(
              '搜索',
              style: TextStyle(
                fontSize: 11.5,
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.book});

  final Book book;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.all(18),
      onTap: () => openReader(context, book.id),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BookCover(book: book, width: 78, height: 108),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        book.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                    if (book.isSample)
                      const MetaTag(label: '示例', color: AppColors.accent),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${book.author} · ${book.format.label} · ${book.totalChapters} 章',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  book.progress > 0
                      ? '读到第 ${book.chapterIndex + 1} 章 · ${book.readPercent}%'
                      : '尚未开始 · 约 ${formatCharCount(book.charCount)}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(height: 7),
                ProgressLine(value: book.progress),
                const SizedBox(height: 12),
                SizedBox(
                  height: 30,
                  child: FilledButton.icon(
                    onPressed: () => openReader(context, book.id),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.moss,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 16),
                    label: Text(book.progress > 0 ? '继续阅读' : '开始阅读'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecentBookCard extends StatelessWidget {
  const _RecentBookCard({required this.book});

  final Book book;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 106,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => openReader(context, book.id),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BookCover(book: book, width: 106, height: 142),
            const SizedBox(height: 8),
            Text(
              book.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              book.progress > 0 ? '已读 ${book.readPercent}%' : '未开始',
              style: const TextStyle(
                fontSize: 10,
                color: AppColors.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SampleTile extends StatelessWidget {
  const _SampleTile({required this.sample});

  final SampleBook sample;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final added = state.bookByTitle(sample.title) != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SurfaceCard(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BookCover(
              book: Book(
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
              ),
              width: 56,
              height: 78,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          sample.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                      ),
                      const MetaTag(label: '内置样章'),
                    ],
                  ),
                  const SizedBox(height: 4),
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
                  const SizedBox(height: 5),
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
            const SizedBox(width: 8),
            if (added)
              const Padding(
                padding: EdgeInsets.only(top: 20),
                child: MetaTag(label: '已在书架', icon: Icons.check),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: FilledButton.tonal(
                  onPressed: () => addSampleToShelf(context, sample),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.moss.withValues(alpha: 0.12),
                    foregroundColor: AppColors.moss,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 32),
                    textStyle: const TextStyle(fontSize: 11.5),
                  ),
                  child: const Text('加入书架'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ImportCard extends StatelessWidget {
  const _ImportCard({required this.onImport});

  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.all(18),
      color: AppColors.moss.withValues(alpha: 0.055),
      borderColor: AppColors.moss.withValues(alpha: 0.22),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.moss.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.upload_file_outlined,
              color: AppColors.moss,
              size: 22,
            ),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '导入本地书籍',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  '支持 TXT / EPUB，自动识别章节并写入本地书库。文件不会上传，进度与书签保存在本机。',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.muted,
                    height: 1.55,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: OutlinedButton(
              onPressed: onImport,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.moss,
                side: BorderSide(color: AppColors.moss.withValues(alpha: 0.4)),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                minimumSize: const Size(0, 34),
                textStyle: const TextStyle(fontSize: 11.5),
              ),
              child: const Text('选择文件'),
            ),
          ),
        ],
      ),
    );
  }
}

class _WelcomeCard extends StatelessWidget {
  const _WelcomeCard({required this.onImport, required this.onLoadSample});

  final VoidCallback onImport;
  final VoidCallback onLoadSample;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '书架还是空的',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '导入你的 TXT / EPUB 文件，或先载入一本内置样章，体验流式分章阅读。',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.muted,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: onLoadSample,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.moss,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.auto_stories, size: 17),
                label: const Text('载入示例书籍'),
              ),
              OutlinedButton.icon(
                onPressed: onImport,
                icon: const Icon(Icons.upload_file_outlined, size: 17),
                label: const Text('导入本地书籍'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AllSamplesAddedCard extends StatelessWidget {
  const _AllSamplesAddedCard();

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          const Icon(Icons.check_circle_outline, color: AppColors.moss),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              '内置样章都已加入书架，可以从书架上继续阅读。',
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoadmapNote extends StatelessWidget {
  const _RoadmapNote();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '第三阶段已实现',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: AppColors.muted,
            letterSpacing: 1,
          ),
        ),
        SizedBox(height: 6),
        Text(
          '云盘 WebDAV 流式阅读 · 本地导入 · 全网书源聚合搜索 · 规则书源抓取 · '
          '笔记高亮 · 生词本 · 语音朗读',
          style: TextStyle(
            fontSize: 10.5,
            color: AppColors.muted,
            height: 1.7,
          ),
        ),
      ],
    );
  }
}
