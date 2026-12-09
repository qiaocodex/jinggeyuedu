import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../data/models/vocab_entry.dart';
import '../../state/app_state.dart';
import '../actions/book_actions.dart';
import '../widgets/common.dart';

/// 生词本：词条列表、标记已掌握、删除（AC-20）。
class VocabScreen extends StatelessWidget {
  const VocabScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final vocab = app.vocab;
    final masteredCount = vocab.where((v) => v.mastered).length;

    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: const Text('生词本'),
        backgroundColor: AppColors.card,
        foregroundColor: AppColors.ink,
        elevation: 0,
      ),
      body: vocab.isEmpty
          ? const EmptyState(
              icon: Icons.menu_book_outlined,
              title: '还没有生词',
              description: '在阅读器中选中文字，点击「查词」或「翻译」，即可加入生词本。',
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 4, vertical: 6),
                  child: Text(
                    '共 ${vocab.length} 个 · 已掌握 $masteredCount 个',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.muted,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                for (final entry in vocab)
                  _VocabTile(
                    entry: entry,
                    onToggle: () => app.toggleVocabMastered(entry.id),
                    onDelete: () => _confirmDelete(context, app, entry),
                  ),
              ],
            ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    AppState app,
    VocabEntry entry,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除生词'),
        content: Text('确定将「${entry.word}」从生词本移除吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFC0392B),
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await app.removeVocab(entry.id);
    if (context.mounted) showAppSnack(context, '已删除「${entry.word}」');
  }
}

class _VocabTile extends StatelessWidget {
  const _VocabTile({
    required this.entry,
    required this.onToggle,
    required this.onDelete,
  });

  final VocabEntry entry;
  final VoidCallback onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SurfaceCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        onTap: onToggle,
        child: Row(
          children: [
            Icon(
              entry.mastered
                  ? Icons.check_circle
                  : Icons.radio_button_unchecked,
              size: 22,
              color: entry.mastered ? AppColors.moss : AppColors.muted,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.word,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: entry.mastered ? AppColors.muted : AppColors.ink,
                      decoration: entry.mastered
                          ? TextDecoration.lineThrough
                          : TextDecoration.none,
                    ),
                  ),
                  if (entry.translation.trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        entry.translation,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: AppColors.muted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: '删除',
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline,
                  size: 19, color: AppColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}
