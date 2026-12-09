import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../state/app_state.dart';
import '../actions/book_actions.dart';

/// 选词查词 / 翻译的结果底部面板（AC-19）。
///
/// - 释义来自本地词典（离线必可用），未收录给出提示。
/// - 译文按需在线翻译，失败时显示友好降级提示，不崩溃。
/// - 可加入生词本；已加入则显示「已加入」禁用态。
class DictionaryPanel extends StatefulWidget {
  const DictionaryPanel({
    super.key,
    required this.word,
    this.definition,
    this.autoTranslate = false,
  });

  final String word;
  final String? definition;
  final bool autoTranslate;

  @override
  State<DictionaryPanel> createState() => _DictionaryPanelState();
}

class _DictionaryPanelState extends State<DictionaryPanel> {
  bool _loading = false;
  String? _translation;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.autoTranslate) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _doTranslate());
    }
  }

  Future<void> _doTranslate() async {
    if (_loading || !mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final result = await context.read<AppState>().translate(widget.word);
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (result == null) {
        _error = '翻译失败，请检查网络后重试';
      } else {
        _translation = result;
      }
    });
  }

  Future<void> _addToVocab() async {
    final app = context.read<AppState>();
    final translation = _translation ?? widget.definition ?? '';
    final source = _translation != null ? 'translate' : 'dict';
    await app.addVocab(
      word: widget.word,
      translation: translation,
      source: source,
    );
    if (mounted) showAppSnack(context, '已加入生词本');
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final inVocab = app.isWordInVocab(widget.word);
    final hasDef =
        widget.definition != null && widget.definition!.trim().isNotEmpty;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.word,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close,
                      size: 20, color: AppColors.muted),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _Section(
              label: '释义',
              child: hasDef
                  ? Text(
                      widget.definition!,
                      style: const TextStyle(
                        fontSize: 13.5,
                        height: 1.7,
                        color: AppColors.ink,
                      ),
                    )
                  : const Text(
                      '本地词典未收录该词，可尝试在线翻译。',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.muted,
                        height: 1.6,
                      ),
                    ),
            ),
            const SizedBox(height: 14),
            _Section(
              label: '译文',
              trailing: TextButton.icon(
                onPressed: _loading ? null : _doTranslate,
                icon: _loading
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.translate, size: 15),
                label: Text(
                  _loading ? '翻译中' : (_translation == null ? '翻译' : '重新翻译'),
                ),
              ),
              child: _buildTranslationBody(),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: inVocab ? null : _addToVocab,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.moss,
                ),
                icon: Icon(
                  inVocab ? Icons.check : Icons.bookmark_add_outlined,
                  size: 18,
                ),
                label: Text(inVocab ? '已加入生词本' : '加入生词本'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTranslationBody() {
    if (_loading) {
      return const Text(
        '正在请求在线翻译…',
        style: TextStyle(fontSize: 12.5, color: AppColors.muted),
      );
    }
    if (_error != null) {
      return Text(
        _error!,
        style: const TextStyle(
          fontSize: 12.5,
          color: Color(0xFFB26A00),
          height: 1.6,
        ),
      );
    }
    if (_translation != null) {
      return Text(
        _translation!,
        style: const TextStyle(
          fontSize: 13.5,
          height: 1.7,
          color: AppColors.ink,
        ),
      );
    }
    return const Text(
      '点击「翻译」获取在线译文（失败会自动降级）。',
      style: TextStyle(fontSize: 12.5, color: AppColors.muted, height: 1.6),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.label, required this.child, this.trailing});

  final String label;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.muted,
              ),
            ),
            const Spacer(),
            ?trailing,
          ],
        ),
        const SizedBox(height: 6),
        child,
      ],
    );
  }
}
