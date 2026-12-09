import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../data/models/webdav_account.dart';
import '../../data/services/webdav_service.dart';
import '../../state/app_state.dart';
import '../actions/book_actions.dart';
import '../widgets/common.dart';

/// 云盘书库：配置 WebDAV（坚果云）账号，浏览目录并把 TXT / EPUB 加入书架。
class CloudLibraryScreen extends StatefulWidget {
  const CloudLibraryScreen({super.key});

  @override
  State<CloudLibraryScreen> createState() => _CloudLibraryScreenState();
}

class _CloudLibraryScreenState extends State<CloudLibraryScreen> {
  late final AppState _app;
  final TextEditingController _baseUrlController = TextEditingController();
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _rootPathController = TextEditingController();

  bool _configuring = true;
  bool _connecting = false;
  bool _loading = false;
  String? _formError;
  String? _browseError;
  String _currentPath = '';
  List<WebDavEntry> _entries = const <WebDavEntry>[];

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    final account = _app.webDavAccount;
    _baseUrlController.text = account.baseUrl.isEmpty
        ? 'https://dav.jianguoyun.com/dav/'
        : account.baseUrl;
    _usernameController.text = account.username;
    _passwordController.text = account.password;
    _rootPathController.text = account.rootPath;
    if (_app.hasWebDavAccount) {
      _configuring = false;
      _currentPath = account.rootPath.trim();
      unawaited(_load(_currentPath));
    }
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _rootPathController.dispose();
    super.dispose();
  }

  Future<void> _load(String path) async {
    setState(() {
      _loading = true;
      _browseError = null;
    });
    try {
      final entries = await _app.listCloudDirectory(path);
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _currentPath = path;
        _loading = false;
      });
    } on WebDavException catch (error) {
      if (!mounted) return;
      setState(() {
        _browseError = error.message;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _browseError = '$error';
        _loading = false;
      });
    }
  }

  Future<void> _connectAndSave() async {
    final account = WebDavAccount(
      baseUrl: _baseUrlController.text.trim(),
      username: _usernameController.text.trim(),
      password: _passwordController.text,
      rootPath: _rootPathController.text.trim(),
    );
    if (account.baseUrl.isEmpty ||
        account.username.isEmpty ||
        account.password.isEmpty) {
      setState(() => _formError = '请填写云盘地址、账号与应用密码');
      return;
    }
    final uri = Uri.tryParse(account.normalizedBaseUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      setState(() => _formError = '云盘地址需要以 http(s):// 开头');
      return;
    }
    setState(() {
      _connecting = true;
      _formError = null;
    });
    final probe = await _app.probeWebDav(account);
    if (!mounted) return;
    if (!probe.ok) {
      setState(() {
        _connecting = false;
        _formError = probe.message;
      });
      return;
    }
    await _app.saveWebDavAccount(account);
    if (!mounted) return;
    setState(() {
      _connecting = false;
      _configuring = false;
    });
    await _load(account.rootPath.trim());
  }

  Future<void> _importFile(WebDavEntry entry) async {
    final progress = ValueNotifier<double>(0);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                entry.extension == 'epub'
                    ? '正在下载并解析《${entry.name}》…'
                    : '正在读取云端目录与分章…',
                style: const TextStyle(fontSize: 13.5),
              ),
              const SizedBox(height: 14),
              ValueListenableBuilder<double>(
                valueListenable: progress,
                builder: (_, value, _) => LinearProgressIndicator(
                  value: value <= 0 ? null : value.clamp(0.0, 1.0),
                  minHeight: 4,
                ),
              ),
              const SizedBox(height: 8),
              ValueListenableBuilder<double>(
                valueListenable: progress,
                builder: (_, value, _) => Text(
                  '${(value.clamp(0.0, 1.0) * 100).round()}%',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    try {
      final book = await _app.importCloudBook(
        path: entry.path,
        name: entry.name,
        size: entry.size ?? 0,
        onProgress: (value) => progress.value = value,
      );
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      showAppSnack(
        context,
        '《${book.title}》已加入书架，共 ${book.totalChapters} 章',
        action: SnackBarAction(
          label: '开始阅读',
          onPressed: () => openReader(context, book.id),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      showAppSnack(
        context,
        '导入失败：${error is FormatException ? error.message : error}',
      );
    } finally {
      progress.dispose();
    }
  }

  void _goUp() {
    if (_currentPath.isEmpty) return;
    final parentIndex = _currentPath.lastIndexOf('/');
    final parent =
        parentIndex > 0 ? _currentPath.substring(0, parentIndex) : '';
    unawaited(_load(parent));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        backgroundColor: AppColors.paper,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          '云盘书库',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (!_configuring) ...[
            IconButton(
              tooltip: '刷新目录',
              onPressed: _loading ? null : () => _load(_currentPath),
              icon: const Icon(Icons.refresh, size: 20),
            ),
            IconButton(
              tooltip: '云盘设置',
              onPressed: () => setState(() => _configuring = true),
              icon: const Icon(Icons.settings_outlined, size: 20),
            ),
          ],
          const SizedBox(width: 4),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: _configuring ? _buildConfigForm() : _buildBrowser(),
        ),
      ),
    );
  }

  Widget _buildConfigForm() {
    final hasAccount = _app.hasWebDavAccount;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(16),
          color: AppColors.moss.withValues(alpha: 0.05),
          borderColor: AppColors.moss.withValues(alpha: 0.2),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.cloud_outlined, size: 18, color: AppColors.moss),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  '连接坚果云 / 任意 WebDAV 网盘，直接从云端按章读取 TXT，'
                  '或下载 EPUB 解析后阅读。书籍正文保留在云端，不占用本机空间。',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.muted,
                    height: 1.65,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SurfaceCard(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '账号配置',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _baseUrlController,
                decoration: const InputDecoration(
                  labelText: '云盘地址',
                  border: OutlineInputBorder(),
                  hintText: 'https://dav.jianguoyun.com/dav/',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _usernameController,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: '账号（邮箱）',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _passwordController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: '应用密码',
                  border: OutlineInputBorder(),
                  helperText: '坚果云：账户信息 → 安全选项 → 添加应用密码',
                  helperMaxLines: 2,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _rootPathController,
                decoration: const InputDecoration(
                  labelText: '默认目录（可选）',
                  border: OutlineInputBorder(),
                  hintText: '例如 /我的书籍；留空为根目录',
                ),
              ),
              if (_formError != null) ...[
                const SizedBox(height: 10),
                Text(
                  _formError!,
                  style: const TextStyle(fontSize: 11.5, color: Colors.red),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  if (hasAccount) ...[
                    OutlinedButton(
                      onPressed: _connecting
                          ? null
                          : () => setState(() => _configuring = false),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _connecting ? null : _connectAndSave,
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.moss,
                      ),
                      icon: _connecting
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.link, size: 17),
                      label: Text(_connecting ? '正在连接…' : '保存并连接'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          '提示：密码只在验证与读取时通过 Basic Auth 发送给你填写的云盘地址，'
          '保存在本机应用中，不会上传到任何第三方服务器。',
          style: TextStyle(fontSize: 10.5, color: AppColors.muted, height: 1.6),
        ),
      ],
    );
  }

  Widget _buildBrowser() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_browseError != null) {
      return EmptyState(
        icon: Icons.cloud_off_outlined,
        title: '无法读取云盘目录',
        description: _browseError!,
        actions: [
          FilledButton.icon(
            onPressed: () => _load(_currentPath),
            style: FilledButton.styleFrom(backgroundColor: AppColors.moss),
            icon: const Icon(Icons.refresh, size: 17),
            label: const Text('重试'),
          ),
          OutlinedButton.icon(
            onPressed: () => setState(() => _configuring = true),
            icon: const Icon(Icons.settings_outlined, size: 17),
            label: const Text('修改配置'),
          ),
        ],
      );
    }

    final books = _entries.where((entry) => !entry.isDirectory).toList();
    final readableCount = books.where((entry) => entry.isReadableBook).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
          child: Row(
            children: [
              IconButton(
                tooltip: '返回上级',
                onPressed: _currentPath.isEmpty ? null : _goUp,
                icon: const Icon(Icons.arrow_upward, size: 18),
              ),
              Expanded(
                child: Text(
                  _currentPath.isEmpty ? '/（根目录）' : _currentPath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.muted,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
              Text(
                '可导入 $readableCount 本',
                style: const TextStyle(
                  fontSize: 10.5,
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _entries.isEmpty
              ? const EmptyState(
                  icon: Icons.folder_open_outlined,
                  title: '这个目录是空的',
                  description: '把 TXT / EPUB 书籍上传到云盘后，回到这里刷新即可看到。',
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 28),
                  itemCount: _entries.length,
                  separatorBuilder: (_, _) => const Divider(
                    height: 1,
                    indent: 54,
                    endIndent: 12,
                  ),
                  itemBuilder: (context, index) {
                    final entry = _entries[index];
                    if (entry.isDirectory) {
                      return ListTile(
                        leading: const Icon(
                          Icons.folder_outlined,
                          color: AppColors.accent,
                        ),
                        title: Text(
                          entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right,
                          size: 19,
                          color: AppColors.muted,
                        ),
                        onTap: () => _load(entry.path),
                      );
                    }
                    return ListTile(
                      enabled: entry.isReadableBook,
                      leading: Icon(
                        entry.extension == 'epub'
                            ? Icons.auto_stories_outlined
                            : Icons.description_outlined,
                        color: entry.isReadableBook
                            ? AppColors.moss
                            : AppColors.muted,
                      ),
                      title: Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          color: AppColors.ink,
                        ),
                      ),
                      subtitle: Text(
                        entry.isReadableBook
                            ? '${entry.extension.toUpperCase()} · ${entry.sizeLabel}'
                            : '不支持的文件类型',
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: AppColors.muted,
                        ),
                      ),
                      trailing: entry.isReadableBook
                          ? const Icon(
                              Icons.download_for_offline_outlined,
                              size: 19,
                              color: AppColors.moss,
                            )
                          : null,
                      onTap: entry.isReadableBook
                          ? () => _importFile(entry)
                          : null,
                    );
                  },
                ),
        ),
      ],
    );
  }
}
