import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/book.dart';
import '../../data/services/sample_library.dart';
import '../../state/app_state.dart';
import '../actions/book_actions.dart';
import '../widgets/book_cover.dart';
import '../widgets/book_list_tile.dart';
import '../widgets/common.dart';
import 'cloud_library_screen.dart';

enum _ShelfSort { recent, added, title }

enum _ShelfView { grid, list }

class BookshelfScreen extends StatefulWidget {
  const BookshelfScreen({super.key});

  @override
  State<BookshelfScreen> createState() => _BookshelfScreenState();
}

class _BookshelfScreenState extends State<BookshelfScreen> {
  _ShelfSort _sort = _ShelfSort.recent;
  _ShelfView _view = _ShelfView.grid;

  List<Book> _sorted(List<Book> source) {
    final list = [...source];
    switch (_sort) {
      case _ShelfSort.recent:
        list.sort((a, b) {
          final aTime = a.lastReadAt ?? a.addedAt;
          final bTime = b.lastReadAt ?? b.addedAt;
          return bTime.compareTo(aTime);
        });
      case _ShelfSort.added:
        list.sort((a, b) => b.addedAt.compareTo(a.addedAt));
      case _ShelfSort.title:
        list.sort((a, b) => a.title.compareTo(b.title));
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final books = _sorted(state.books);

    return SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '书架',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                              letterSpacing: 0.5,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '共 ${books.length} 本 · ${state.startedBookCount} 本在读 · '
                            '书签 ${state.bookmarkCount} 条',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    PopupMenuButton<_ShelfSort>(
                      tooltip: '排序',
                      icon: const Icon(
                        Icons.sort,
                        size: 19,
                        color: AppColors.muted,
                      ),
                      onSelected: (value) => setState(() => _sort = value),
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: _ShelfSort.recent,
                          child: Text('最近阅读'),
                        ),
                        PopupMenuItem(
                          value: _ShelfSort.added,
                          child: Text('最近添加'),
                        ),
                        PopupMenuItem(
                          value: _ShelfSort.title,
                          child: Text('按书名'),
                        ),
                      ],
                    ),
                    IconButton(
                      tooltip: _view == _ShelfView.grid ? '切换列表' : '切换网格',
                      onPressed: () => setState(() {
                        _view = _view == _ShelfView.grid
                            ? _ShelfView.list
                            : _ShelfView.grid;
                      }),
                      icon: Icon(
                        _view == _ShelfView.grid
                            ? Icons.view_list_outlined
                            : Icons.grid_view_outlined,
                        size: 20,
                        color: AppColors.muted,
                      ),
                    ),
                    IconButton(
                      tooltip: '云盘书库',
                      onPressed: () => _openCloudLibrary(context),
                      icon: const Icon(
                        Icons.cloud_outlined,
                        size: 21,
                        color: AppColors.moss,
                      ),
                    ),
                    IconButton(
                      tooltip: '导入本地书籍',
                      onPressed: () => pickAndImportBook(context),
                      icon: const Icon(
                        Icons.add_circle_outline,
                        size: 21,
                        color: AppColors.moss,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: books.isEmpty
                    ? EmptyState(
                        icon: Icons.menu_book_outlined,
                        title: '书架空空如也',
                        description: '导入一本 TXT / EPUB，或者先载入内置样章，\n体验一次完整的流式分章阅读。',
                        actions: [
                          FilledButton.icon(
                            onPressed: () => pickAndImportBook(context),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.moss,
                            ),
                            icon: const Icon(
                              Icons.upload_file_outlined,
                              size: 17,
                            ),
                            label: const Text('导入本地书籍'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _openCloudLibrary(context),
                            icon: const Icon(Icons.cloud_outlined, size: 17),
                            label: const Text('从云盘导入'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () =>
                                addSampleToShelf(context, sampleBooks.first),
                            icon: const Icon(Icons.auto_stories, size: 17),
                            label: const Text('载入示例书籍'),
                          ),
                        ],
                      )
                    : _view == _ShelfView.grid
                        ? _buildGrid(context, books)
                        : _buildList(context, books),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGrid(BuildContext context, List<Book> books) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
      itemCount: books.length,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 170,
        mainAxisSpacing: 22,
        crossAxisSpacing: 18,
        childAspectRatio: 0.58,
      ),
      itemBuilder: (context, index) {
        final book = books[index];
        return InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => openReader(context, book.id),
          onLongPress: () => _showBookMenu(context, book),
          onSecondaryTap: () => _showBookMenu(context, book),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    return BookCover(
                      book: book,
                      width: constraints.maxWidth,
                      height: constraints.maxHeight,
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      book.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                  if (book.isSample)
                    const Padding(
                      padding: EdgeInsets.only(left: 4),
                      child: MetaTag(label: '示例', color: AppColors.accent),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                book.progress > 0
                    ? '第 ${book.chapterIndex + 1}/${book.totalChapters} 章 · ${book.readPercent}%'
                    : '未开始 · ${book.format.label}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 9.5,
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildList(BuildContext context, List<Book> books) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
      itemCount: books.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final book = books[index];
        return BookListTile(
          book: book,
          onTap: () => openReader(context, book.id),
          onLongPress: () => _showBookMenu(context, book),
          trailing: IconButton(
            icon: const Icon(
              Icons.more_horiz,
              size: 18,
              color: AppColors.muted,
            ),
            tooltip: '更多',
            onPressed: () => _showBookMenu(context, book),
          ),
        );
      },
    );
  }

  void _openCloudLibrary(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const CloudLibraryScreen(),
      ),
    );
  }

  void _showBookMenu(BuildContext context, Book book) {
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      backgroundColor: AppColors.card,
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
                child: Row(
                  children: [
                    BookCover(book: book, width: 42, height: 56),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            book.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${book.author} · 已读 ${book.readPercent}%',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.menu_book, color: AppColors.moss),
                title: Text(book.progress > 0 ? '继续阅读' : '开始阅读'),
                subtitle: Text('第 ${book.chapterIndex + 1} 章 · ${formatRelativeTime(book.lastReadAt)}'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  openReader(context, book.id);
                },
              ),
              ListTile(
                leading: const Icon(Icons.info_outline, color: AppColors.muted),
                title: const Text('书籍信息'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _showBookInfo(context, book);
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.red),
                title: const Text(
                  '从书架删除',
                  style: TextStyle(color: Colors.red),
                ),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _confirmDelete(context, book);
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  void _showBookInfo(BuildContext context, Book book) {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(book.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _InfoRow('作者', book.author),
            _InfoRow('格式', book.format.label),
            _InfoRow('章节', '${book.totalChapters} 章'),
            _InfoRow('字数', formatCharCount(book.charCount)),
            _InfoRow('来源', book.originLabel),
            _InfoRow('加入时间', formatRelativeTime(book.addedAt)),
            _InfoRow('阅读进度', '${book.readPercent}%'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, Book book) async {
    final state = context.read<AppState>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('从书架删除？'),
        content: Text(
          '将删除《${book.title}》及其本地章节、阅读进度和书签。此操作不可撤销。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await state.deleteBook(book.id);
    if (!context.mounted) return;
    showAppSnack(context, '已从书架删除《${book.title}》');
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 68,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12, color: AppColors.ink),
            ),
          ),
        ],
      ),
    );
  }
}
