import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/achievement.dart';
import '../../state/app_state.dart';
import '../actions/book_actions.dart';
import '../widgets/common.dart';
import '../widgets/reader_settings_sheet.dart';
import 'cloud_library_screen.dart';
import 'source_management_screen.dart';
import 'vocab_screen.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    return SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
            children: [
              const Text(
                '我的',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 18),
              SurfaceCard(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [AppColors.moss, AppColors.mossDark],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        state.profile.avatar,
                        style: const TextStyle(
                          fontSize: 26,
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  state.profile.nickname,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.ink,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                tooltip: '修改昵称',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(
                                  Icons.edit_outlined,
                                  size: 15,
                                  color: AppColors.muted,
                                ),
                                onPressed: () =>
                                    _editNickname(context, state),
                              ),
                            ],
                          ),
                          Text(
                            state.profile.slogan,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.muted,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const MetaTag(
                            label: '本地账户 · 第三阶段',
                            color: AppColors.accent,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SurfaceCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 16,
                ),
                child: Row(
                  children: [
                    _StatItem(
                      value: state.stats.durationLabel,
                      label: '阅读时长',
                    ),
                    _divider(),
                    _StatItem(
                      value: '${state.stats.readingDays}',
                      label: '阅读天数',
                    ),
                    _divider(),
                    _StatItem(
                      value: '${state.startedBookCount}',
                      label: '在读书籍',
                    ),
                    _divider(),
                    _StatItem(
                      value: '${state.bookmarkCount}',
                      label: '书签',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              const SectionHeader(
                title: '成就徽章',
                subtitle: '阅读路上的每一步都值得纪念',
              ),
              _AchievementWall(state: state),
              const SizedBox(height: 28),
              const SectionHeader(title: '设置与数据'),
              SurfaceCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    _MenuTile(
                      icon: Icons.translate,
                      title: '生词本',
                      subtitle:
                          '${state.vocabCount} 个生词 · 阅读中查词加入',
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const VocabScreen(),
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1, indent: 54),
                    _MenuTile(
                      icon: Icons.text_fields,
                      title: '阅读设置',
                      subtitle:
                          '${state.settings.theme.label} · '
                          '字号 ${state.settings.fontSize.toStringAsFixed(0)} · '
                          '${state.settings.font.label}',
                      onTap: () => showReaderSettingsSheet(
                        context,
                        settings: state.settings,
                        onChange: state.updateSettings,
                      ),
                    ),
                    const Divider(height: 1, indent: 54),
                    _MenuTile(
                      icon: Icons.hub_outlined,
                      title: '书源管理',
                      subtitle:
                          '${state.sources.length} 个书源 · '
                          '${state.availableSourceCount} 个可用',
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const SourceManagementScreen(),
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1, indent: 54),
                    _MenuTile(
                      icon: Icons.cloud_outlined,
                      title: '云盘书库',
                      subtitle: state.hasWebDavAccount
                          ? '${state.webDavAccount.host} · 已连接'
                          : '连接坚果云 / WebDAV，从云端流式阅读',
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const CloudLibraryScreen(),
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1, indent: 54),
                    _MenuTile(
                      icon: Icons.cloud_sync_outlined,
                      title: '云端同步',
                      subtitle: state.lastSyncedAt == null
                          ? '尚未同步 · 本地模拟云端'
                          : '上次同步 ${formatRelativeTime(state.lastSyncedAt)}',
                      onTap: () => _showCloudSheet(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              const SectionHeader(title: '关于'),
              SurfaceCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    _MenuTile(
                      icon: Icons.info_outline,
                      title: '关于静阁阅读',
                      subtitle: '第三阶段 v1.3.0',
                      onTap: () => _showAbout(context),
                    ),
                    const Divider(height: 1, indent: 54),
                    _MenuTile(
                      icon: Icons.privacy_tip_outlined,
                      title: '数据与隐私',
                      subtitle: '数据保存在本机，支持清空说明',
                      onTap: () => _showPrivacy(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 30),
              const Center(
                child: Text(
                  '静阁阅读 · 静心阅读，智慧随行\n第三阶段 · 2026',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10,
                    color: AppColors.muted,
                    height: 1.7,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _divider() {
    return Container(
      width: 1,
      height: 30,
      color: AppColors.line,
    );
  }

  Future<void> _editNickname(BuildContext context, AppState state) async {
    final controller = TextEditingController(text: state.profile.nickname);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('修改昵称'),
        content: TextField(
          controller: controller,
          maxLength: 16,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '输入新的昵称',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              await state.updateProfile(nickname: controller.text);
              if (!dialogContext.mounted) return;
              Navigator.of(dialogContext).pop();
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (context.mounted) {
      showAppSnack(context, '昵称已更新');
    }
  }

  void _showAbout(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('关于静阁阅读'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '静阁阅读 · 第三阶段 v1.3.0',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            SizedBox(height: 10),
            Text(
              '一款以云盘流式阅读为主、全网书源为辅的轻量阅读应用。',
              style: TextStyle(fontSize: 12, height: 1.6),
            ),
            SizedBox(height: 10),
            Text(
              '当前已实现：本地书籍导入、TXT/EPUB 自动分章、云端书库（坚果云 / WebDAV，'
              'TXT 按章 Range 读取）、阅读设置、进度自动保存、书签、笔记与高亮、'
              '全网书源聚合搜索、Legado 非 JS 规则书源、生词本与朗读。',
              style: TextStyle(fontSize: 12, height: 1.6),
            ),
            SizedBox(height: 10),
            Text(
              '说明：规则书源不执行 JavaScript；云盘账号仅保存在本机。',
              style: TextStyle(fontSize: 12, height: 1.6),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  void _showPrivacy(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('数据与隐私'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '· 书籍正文、阅读进度、书签与设置保存在本机：'
              '桌面端为应用数据目录，Web 端为浏览器 IndexedDB。',
              style: TextStyle(fontSize: 12, height: 1.7),
            ),
            SizedBox(height: 6),
            Text(
              '· 云盘账号与密码（应用密码）仅保存在本机，用于向你自己填写的 '
              'WebDAV 地址发起 Basic Auth 请求；云盘 TXT 正文不落本地，'
              'EPUB 下载后在本机解析。',
              style: TextStyle(fontSize: 12, height: 1.7),
            ),
            SizedBox(height: 6),
            Text(
              '· 「云端同步」仍使用独立本地快照模拟，用于演示进度合并与恢复流程。',
              style: TextStyle(fontSize: 12, height: 1.7),
            ),
            SizedBox(height: 6),
            Text(
              '· 验证或搜索网络书源时会向对应地址发起真实请求，'
              '仅用于获取搜索结果与正文。',
              style: TextStyle(fontSize: 12, height: 1.7),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _showCloudSheet(BuildContext context) async {
    final state = context.read<AppState>();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: AnimatedBuilder(
            animation: state,
            builder: (context, _) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          '云端同步',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const MetaTag(label: '本地模拟'),
                        const Spacer(),
                        if (state.syncing)
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      '当前版本使用一个独立的本地快照扮演云端，按时间戳合并阅读进度、'
                      '书签、设置与书源。可以立即同步，也可以模拟换设备从云端恢复。',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.muted,
                        height: 1.65,
                      ),
                    ),
                    const SizedBox(height: 16),
                    _CloudInfoRow(
                      label: '上次同步',
                      value: formatRelativeTime(state.lastSyncedAt),
                    ),
                    _CloudInfoRow(
                      label: '同步范围',
                      value: '${state.books.length} 本书 · '
                          '${state.bookmarkCount} 条书签 · '
                          '${state.sources.length} 个书源',
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: state.syncing
                                ? null
                                : () async {
                                    try {
                                      final result = await state.syncNow();
                                      if (!sheetContext.mounted) return;
                                      Navigator.of(sheetContext).pop();
                                      if (context.mounted) {
                                        showAppSnack(
                                          context,
                                          '同步完成：上传 ${result.uploadedCount} 项，'
                                          '拉取 ${result.downloadedCount} 项',
                                        );
                                      }
                                    } catch (error) {
                                      if (context.mounted) {
                                        showAppSnack(context, '同步失败：$error');
                                      }
                                    }
                                  },
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.moss,
                            ),
                            icon: const Icon(Icons.sync, size: 17),
                            label: Text(state.syncing ? '同步中…' : '立即同步'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: state.syncing
                                ? null
                                : () => _restoreFromSheet(
                                      context,
                                      sheetContext,
                                      state,
                                    ),
                            icon: const Icon(Icons.devices_outlined, size: 17),
                            label: const Text('换设备恢复'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '说明：书籍正文不会跨设备同步，仅恢复已有书籍的阅读位置与相关数据。',
                      style: TextStyle(
                        fontSize: 10,
                        color: AppColors.muted,
                        height: 1.6,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _restoreFromSheet(
    BuildContext pageContext,
    BuildContext sheetContext,
    AppState state,
  ) async {
    final confirmed = await showDialog<bool>(
      context: sheetContext,
      builder: (dialogContext) => AlertDialog(
        title: const Text('模拟换设备恢复？'),
        content: const Text(
          '将用云端备份覆盖本机的阅读进度、书签、阅读设置与书源。'
          '此操作仅用于演示同步恢复流程。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final result = await state.restoreFromCloud();
      if (!sheetContext.mounted) return;
      Navigator.of(sheetContext).pop();
      if (pageContext.mounted) {
        showAppSnack(
          pageContext,
          '已从云端恢复 ${result.books.length} 本书进度与 ${result.bookmarks.length} 条书签',
        );
      }
    } catch (error) {
      if (pageContext.mounted) {
        showAppSnack(pageContext, '恢复失败：$error');
      }
    }
  }
}

class _StatItem extends StatelessWidget {
  const _StatItem({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: const TextStyle(fontSize: 10, color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}

class _MenuTile extends StatelessWidget {
  const _MenuTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: Icon(icon, size: 20, color: AppColors.moss),
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          color: AppColors.ink,
        ),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 10.5, color: AppColors.muted),
      ),
      trailing: const Icon(
        Icons.chevron_right,
        size: 19,
        color: AppColors.muted,
      ),
    );
  }
}

class _CloudInfoRow extends StatelessWidget {
  const _CloudInfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 70,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 11.5, color: AppColors.ink),
            ),
          ),
        ],
      ),
    );
  }
}

class _AchievementWall extends StatelessWidget {
  const _AchievementWall({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final unlocked = state.unlockedAchievementIds;
    final total = state.totalAchievementCount;
    final progress = total == 0 ? 0.0 : unlocked.length / total;
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '${unlocked.length} / $total',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(width: 6),
              const Text(
                '已解锁',
                style: TextStyle(fontSize: 11, color: AppColors.muted),
              ),
              const Spacer(),
              Text(
                '${(progress * 100).toStringAsFixed(0)}%',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ProgressLine(value: progress),
          const SizedBox(height: 18),
          Wrap(
            spacing: 12,
            runSpacing: 14,
            children: [
              for (final def in kAchievements)
                _AchievementBadge(
                  def: def,
                  unlocked: unlocked.contains(def.id),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AchievementBadge extends StatelessWidget {
  const _AchievementBadge({required this.def, required this.unlocked});

  final AchievementDef def;
  final bool unlocked;

  Color get _tint {
    if (!unlocked) return AppColors.line;
    switch (def.tier) {
      case AchievementTier.common:
        return AppColors.moss;
      case AchievementTier.rare:
        return AppColors.accent;
      case AchievementTier.epic:
        return const Color(0xFFC8941F);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tint = _tint;
    return Tooltip(
      message: '${def.title} · ${def.tier.label}',
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _showDetail(context),
        child: SizedBox(
          width: 60,
          child: Column(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: unlocked ? null : AppColors.line,
                  gradient: unlocked
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [tint, tint.withValues(alpha: 0.72)],
                        )
                      : null,
                ),
                child: Icon(
                  achievementIconData(def.icon),
                  color: unlocked ? Colors.white : AppColors.muted,
                  size: 23,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                def.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10.5,
                  color: unlocked ? AppColors.ink : AppColors.muted,
                  fontWeight:
                      unlocked ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showDetail(BuildContext context) {
    final tint = _tint;
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Row(
          children: [
            Icon(achievementIconData(def.icon), color: tint, size: 22),
            const SizedBox(width: 8),
            Expanded(child: Text(def.title)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MetaTag(label: def.tier.label, color: tint),
            const SizedBox(height: 10),
            Text(
              def.desc,
              style: const TextStyle(fontSize: 13, height: 1.6),
            ),
            const SizedBox(height: 8),
            Text(
              unlocked ? '已解锁' : '尚未解锁',
              style: TextStyle(
                fontSize: 11,
                color: unlocked ? AppColors.moss : AppColors.muted,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }
}
