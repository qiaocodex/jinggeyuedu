import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/text_decoder.dart';
import '../../data/models/book_source.dart';
import '../../state/app_state.dart';
import '../actions/book_actions.dart';
import '../widgets/common.dart';

class SourceManagementScreen extends StatelessWidget {
  const SourceManagementScreen({super.key});

  static const String _jsonExample = '''[
  {
    "name": "我的示例书源",
    "url": "https://example.com/search?q={keyword}",
    "type": "http",
    "rating": 4.5
  }
]''';

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final disabledCount = state.sources.where((s) => !s.enabled).length;
    final networkCount = state.sources
        .where(
          (s) =>
              s.type != BookSourceType.local && s.id != builtinCuratedSourceId,
        )
        .length;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        backgroundColor: AppColors.paper,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          '书源管理',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: '验证全部书源',
            onPressed: state.sources.isEmpty
                ? null
                : () => _validateAll(context, state),
            icon: const Icon(Icons.verified_outlined, size: 20),
          ),
          IconButton(
            tooltip: '添加书源',
            onPressed: () => _showAddSheet(context),
            icon: const Icon(Icons.add, size: 22),
          ),
          PopupMenuButton<String>(
            tooltip: '批量管理',
            icon: const Icon(Icons.more_vert, size: 21),
            onSelected: (value) {
              switch (value) {
                case 'restore':
                  _restoreBuiltins(context, state);
                case 'cleanup':
                  _deleteDisabled(context, state);
                case 'deleteAll':
                  _deleteAllNetwork(context, state);
              }
            },
            itemBuilder: (menuContext) => [
              const PopupMenuItem<String>(
                value: 'restore',
                child: Text('恢复内置书源'),
              ),
              PopupMenuItem<String>(
                value: 'cleanup',
                enabled: disabledCount > 0,
                child: Text('清理已停用书源（$disabledCount）'),
              ),
              PopupMenuItem<String>(
                value: 'deleteAll',
                enabled: networkCount > 0,
                child: Text('删除全部网络书源（$networkCount）'),
              ),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              const _SourceIntroCard(),
              const SizedBox(height: 18),
              if (disabledCount > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: SurfaceCard(
                    padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.filter_alt_off_outlined,
                          size: 17,
                          color: AppColors.muted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '$disabledCount 个书源已停用（含 JS 规则或验证失败）',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.muted,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => _deleteDisabled(context, state),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.red,
                            visualDensity: VisualDensity.compact,
                          ),
                          child: const Text('一键清理'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (state.sources.isEmpty)
                EmptyState(
                  icon: Icons.hub_outlined,
                  title: '还没有书源',
                  description: '可以手动添加、粘贴 JSON，或从文件导入书源。\n支持书源验证、启停与规则解析。',
                  actions: [
                    FilledButton.icon(
                      onPressed: () => _showAddSheet(context),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.moss,
                      ),
                      icon: const Icon(Icons.add, size: 17),
                      label: const Text('添加书源'),
                    ),
                  ],
                )
              else
                for (final source in state.sources)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _SourceCard(
                      source: source,
                      validating: state.isValidatingSource(source.id),
                      onToggle: (value) => state.toggleSource(source.id, value),
                      onValidate: () => _validateOne(context, state, source),
                      onShare: () => _shareSource(context, source),
                      onDelete: () => _deleteSource(context, state, source),
                    ),
                  ),
              const SizedBox(height: 18),
              SurfaceCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(
                          Icons.code,
                          size: 17,
                          color: AppColors.muted,
                        ),
                        SizedBox(width: 8),
                        Text(
                          '书源 JSON 格式',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _jsonExample,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: AppColors.muted,
                        height: 1.55,
                        fontFamily: 'monospace',
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'url 中的 {keyword} 会在搜索或验证时替换为关键词；'
                      'type 可填 http 或 local。\n'
                      '也可直接粘贴开源阅读（Legado）导出的书源 JSON：'
                      '含 ruleSearch / ruleToc / ruleContent 的非 JS 规则源会被原样保存并解析。',
                      style: TextStyle(
                        fontSize: 10,
                        color: AppColors.muted,
                        height: 1.6,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _validateAll(BuildContext context, AppState state) async {
    showAppSnack(context, '正在依次验证 ${state.sources.length} 个书源…');
    final results = await state.validateAllSources();
    if (!context.mounted) return;
    final ok = results.where((result) => result.ok).length;
    showAppSnack(
      context,
      '验证完成：$ok 个可用，${results.length - ok} 个不可用',
    );
  }

  Future<void> _validateOne(
    BuildContext context,
    AppState state,
    BookSource source,
  ) async {
    final result = await state.validateSource(source.id);
    if (!context.mounted) return;
    final latency = result.latencyMs == null ? '' : ' · ${result.latencyMs} ms';
    showAppSnack(
      context,
      result.ok
          ? '「${source.name}」可用$latency'
          : '「${source.name}」验证失败：${result.message}',
    );
  }

  Future<void> _shareSource(BuildContext context, BookSource source) async {
    final text = const JsonEncoder.withIndent('  ')
        .convert(source.toShareJson());
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    showAppSnack(context, '已复制「${source.name}」的书源 JSON');
  }

  Future<void> _deleteSource(
    BuildContext context,
    AppState state,
    BookSource source,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除书源？'),
        content: Text('将删除书源「${source.name}」。此操作不可撤销。'),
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
    await state.deleteSource(source.id);
    if (!context.mounted) return;
    showAppSnack(context, '已删除书源「${source.name}」');
  }

  Future<void> _restoreBuiltins(
    BuildContext context,
    AppState state,
  ) async {
    final added = await state.restoreBuiltinSources();
    if (!context.mounted) return;
    showAppSnack(
      context,
      added > 0 ? '已恢复 $added 个内置书源' : '内置书源已存在，无需恢复',
    );
  }

  Future<void> _deleteDisabled(BuildContext context, AppState state) async {
    final targets = state.sources.where((source) => !source.enabled).toList();
    if (targets.isEmpty) {
      showAppSnack(context, '没有已停用的书源');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清理已停用书源？'),
        content: Text(
          '将删除 ${targets.length} 个已停用的书源（含 JS 规则或验证失败），此操作不可撤销。',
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
    final removed = await state.deleteSources(targets.map((s) => s.id));
    if (!context.mounted) return;
    showAppSnack(context, '已删除 $removed 个已停用书源');
  }

  Future<void> _deleteAllNetwork(
    BuildContext context,
    AppState state,
  ) async {
    final targets = state.sources
        .where(
          (s) =>
              s.type != BookSourceType.local && s.id != builtinCuratedSourceId,
        )
        .toList();
    if (targets.isEmpty) {
      showAppSnack(context, '没有可删除的网络书源');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除全部网络书源？'),
        content: Text(
          '将删除 ${targets.length} 个网络书源，内置示例源和内置可读源会保留。'
          '此操作不可撤销，建议先「验证全部」再清理。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('全部删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final removed = await state.deleteSources(targets.map((s) => s.id));
    if (!context.mounted) return;
    showAppSnack(context, '已删除 $removed 个网络书源');
  }

  void _showAddSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 18, 20, 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '添加书源',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined, color: AppColors.moss),
                title: const Text('手动填写'),
                subtitle: const Text('输入名称、搜索地址与评分'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _showManualDialog(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.content_paste, color: AppColors.moss),
                title: const Text('粘贴 JSON'),
                subtitle: const Text('支持单个对象或数组，兼容常见书源字段'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _showPasteDialog(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.file_open_outlined, color: AppColors.moss),
                title: const Text('从文件导入'),
                subtitle: const Text('选择 .json 或 .txt 书源文件'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _importFromFile(context);
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showManualDialog(BuildContext context) async {
    final state = context.read<AppState>();
    final nameController = TextEditingController();
    final urlController = TextEditingController();
    var type = BookSourceType.http;
    var rating = 4.0;
    String? error;

    final created = await showDialog<BookSource>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setLocalState) {
            return AlertDialog(
              title: const Text('手动添加书源'),
              content: SizedBox(
                width: 460,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: nameController,
                        decoration: const InputDecoration(
                          labelText: '书源名称',
                          border: OutlineInputBorder(),
                          hintText: '例如：我的公共书源',
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: urlController,
                        decoration: const InputDecoration(
                          labelText: '搜索地址',
                          border: OutlineInputBorder(),
                          hintText: 'https://example.com/search?q={keyword}',
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        '书源类型',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: BookSourceType.values.map((value) {
                          final selected = type == value;
                          return ChoiceChip(
                            label: Text(value.label),
                            selected: selected,
                            showCheckmark: false,
                            selectedColor:
                                AppColors.moss.withValues(alpha: 0.14),
                            labelStyle: TextStyle(
                              fontSize: 11.5,
                              color: selected
                                  ? AppColors.moss
                                  : AppColors.muted,
                            ),
                            onSelected: (_) =>
                                setLocalState(() => type = value),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Text(
                            '评分',
                            style: TextStyle(fontSize: 12),
                          ),
                          Expanded(
                            child: Slider(
                              min: 0,
                              max: 5,
                              divisions: 10,
                              value: rating,
                              onChanged: (value) =>
                                  setLocalState(() => rating = value),
                            ),
                          ),
                          Text(
                            rating.toStringAsFixed(1),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                      if (error != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          error!,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.red,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () async {
                    final name = nameController.text.trim();
                    final url = urlController.text.trim();
                    if (name.isEmpty) {
                      setLocalState(() => error = '请填写书源名称');
                      return;
                    }
                    if (url.isEmpty) {
                      setLocalState(() => error = '请填写搜索地址');
                      return;
                    }
                    final validUrl = url.startsWith('local://') ||
                        url.startsWith('http://') ||
                        url.startsWith('https://');
                    if (!validUrl) {
                      setLocalState(
                        () => error = '地址需以 http(s):// 或 local:// 开头',
                      );
                      return;
                    }
                    try {
                      final source = await state.addManualSource(
                        name: name,
                        url: url,
                        type: type,
                        rating: rating,
                      );
                      if (!dialogContext.mounted) return;
                      Navigator.of(dialogContext).pop(source);
                    } catch (importError) {
                      setLocalState(() => error = '添加失败：$importError');
                    }
                  },
                  child: const Text('添加并验证'),
                ),
              ],
            );
          },
        );
      },
    );

    nameController.dispose();
    urlController.dispose();
    if (created == null || !context.mounted) return;

    showAppSnack(context, '已添加「${created.name}」，正在验证…');
    final result = await state.validateSource(created.id);
    if (!context.mounted) return;
    final latency = result.latencyMs == null ? '' : '（${result.latencyMs} ms）';
    showAppSnack(
      context,
      result.ok
          ? '「${created.name}」验证通过$latency'
          : '已添加，但验证失败：${result.message}',
    );
  }

  Future<void> _showPasteDialog(BuildContext context) async {
    final state = context.read<AppState>();
    final controller = TextEditingController();
    SourceImportSummary? summary;
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setLocalState) {
            return AlertDialog(
              title: const Text('粘贴 JSON 导入'),
              content: SizedBox(
                width: 520,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: controller,
                        maxLines: 8,
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                          height: 1.5,
                        ),
                        decoration: const InputDecoration(
                          hintText: '在此粘贴书源 JSON（单个对象或数组）',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      if (error != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          error!,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.red,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    controller.text = _jsonExample;
                    setLocalState(() {});
                  },
                  child: const Text('填入示例'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () async {
                    final text = controller.text.trim();
                    if (text.isEmpty) {
                      setLocalState(() => error = '请先粘贴书源 JSON');
                      return;
                    }
                    try {
                      final imported = await state.importSources(text);
                      summary = imported;
                      if (!dialogContext.mounted) return;
                      Navigator.of(dialogContext).pop();
                    } catch (importError) {
                      setLocalState(
                        () => error = importError.toString(),
                      );
                    }
                  },
                  child: const Text('导入'),
                ),
              ],
            );
          },
        );
      },
    );

    controller.dispose();
    if (summary == null || !context.mounted) return;
    _reportImport(context, summary!);
  }

  Future<void> _importFromFile(BuildContext context) async {
    final state = context.read<AppState>();
    List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json', 'txt'],
      );
    } catch (error) {
      if (context.mounted) {
        showAppSnack(context, '无法打开文件选择器：$error');
      }
      return;
    }
    if (files.isEmpty) return;
    final file = files.first;
    String text;
    try {
      text = decodeTextBytes(await file.readAsBytes());
    } catch (error) {
      if (context.mounted) showAppSnack(context, '无法读取文件内容：$error');
      return;
    }
    try {
      final summary = await state.importSources(text);
      if (!context.mounted) return;
      _reportImport(context, summary);
    } catch (error) {
      if (!context.mounted) return;
      showAppSnack(context, '导入失败：$error');
    }
  }

  void _reportImport(BuildContext context, SourceImportSummary summary) {
    final errors = summary.errors.isEmpty
        ? ''
        : '；${summary.errors.first}${summary.errors.length > 1 ? ' 等 ${summary.errors.length} 项' : ''}';
    showAppSnack(
      context,
      '导入完成：新增 ${summary.added} 个，跳过重复 ${summary.skipped} 个$errors',
    );
  }
}

class _SourceIntroCard extends StatelessWidget {
  const _SourceIntroCard();

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.all(16),
      color: AppColors.moss.withValues(alpha: 0.05),
      borderColor: AppColors.moss.withValues(alpha: 0.2),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: AppColors.moss),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              '支持书源导入（含阅读 Legado 非 JS 规则源）、真实可用性验证、启停与分享。'
              '验证会向书源发起一次真实搜索请求；规则源可解析搜索、目录与正文，'
              '加入书架时抓取章节。Web 端可能受浏览器跨域限制。',
              style: TextStyle(
                fontSize: 11,
                color: AppColors.muted,
                height: 1.65,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.source,
    required this.validating,
    required this.onToggle,
    required this.onValidate,
    required this.onShare,
    required this.onDelete,
  });

  final BookSource source;
  final bool validating;
  final ValueChanged<bool> onToggle;
  final VoidCallback onValidate;
  final VoidCallback onShare;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.moss.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  source.type == BookSourceType.local
                      ? Icons.storage_outlined
                      : source.type == BookSourceType.legado
                          ? Icons.rule_outlined
                          : Icons.cloud_outlined,
                  size: 19,
                  color: AppColors.moss,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      source.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      source.url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 9.5,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (validating)
                const Padding(
                  padding: EdgeInsets.only(top: 8, left: 4, right: 4),
                  child: SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              Transform.scale(
                scale: 0.8,
                child: Switch(
                  value: source.enabled,
                  onChanged: onToggle,
                ),
              ),
              PopupMenuButton<String>(
                tooltip: '更多操作',
                padding: EdgeInsets.zero,
                icon: const Icon(
                  Icons.more_vert,
                  size: 18,
                  color: AppColors.muted,
                ),
                onSelected: (value) {
                  switch (value) {
                    case 'validate':
                      onValidate();
                    case 'share':
                      onShare();
                    case 'delete':
                      onDelete();
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(
                    value: 'validate',
                    child: Text('验证书源'),
                  ),
                  PopupMenuItem(
                    value: 'share',
                    child: Text('复制分享 JSON'),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(
                      '删除书源',
                      style: TextStyle(color: Colors.red),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _StatusChip(status: source.status),
              if (source.latencyMs != null)
                Text(
                  '${source.latencyMs} ms',
                  style: const TextStyle(
                    fontSize: 9.5,
                    color: AppColors.muted,
                  ),
                ),
              if (source.checkedAt != null)
                Text(
                  '检查于 ${formatRelativeTime(source.checkedAt)}',
                  style: const TextStyle(
                    fontSize: 9.5,
                    color: AppColors.muted,
                  ),
                ),
              _RatingStars(rating: source.rating),
            ],
          ),
          if (source.message != null && source.message!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              source.message!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 9.5,
                color: AppColors.muted,
                height: 1.5,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final SourceStatus status;

  Color get _color {
    switch (status) {
      case SourceStatus.available:
        return const Color(0xFF3D6B57);
      case SourceStatus.failed:
        return const Color(0xFFB3261E);
      case SourceStatus.unverified:
        return const Color(0xFF946A1E);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: _color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: _color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            status.label,
            style: TextStyle(
              fontSize: 9.5,
              color: _color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _RatingStars extends StatelessWidget {
  const _RatingStars({required this.rating});

  final double rating;

  @override
  Widget build(BuildContext context) {
    final filled = rating.round().clamp(0, 5);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 5; i++)
          Icon(
            i < filled ? Icons.star_rounded : Icons.star_outline_rounded,
            size: 11,
            color: const Color(0xFFC79A3B),
          ),
        const SizedBox(width: 3),
        Text(
          rating.toStringAsFixed(1),
          style: const TextStyle(fontSize: 9.5, color: AppColors.muted),
        ),
      ],
    );
  }
}
