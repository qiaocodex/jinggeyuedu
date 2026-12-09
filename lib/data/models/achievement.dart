import 'reading_stats.dart';

enum AchievementTier {
  common,
  rare,
  epic;

  String get label {
    switch (this) {
      case AchievementTier.common:
        return '普通';
      case AchievementTier.rare:
        return '稀有';
      case AchievementTier.epic:
        return '史诗';
    }
  }
}

/// 成就评估所需的全部上下文，纯数据，便于单元测试构造。
class AchievementContext {
  const AchievementContext({
    required this.stats,
    required this.bookCount,
    required this.finishedBookCount,
    required this.bookmarkCount,
    required this.highlightCount,
    required this.sourceCount,
    required this.searchCount,
    required this.vocabCount,
  });

  final ReadingStats stats;
  final int bookCount;
  final int finishedBookCount;
  final int bookmarkCount;
  final int highlightCount;
  final int sourceCount;
  final int searchCount;
  final int vocabCount;

  int get readingMinutes => stats.totalSeconds ~/ 60;
}

/// 成就定义：icon 为语义名，由 UI 层映射到具体图标，保持本文件可纯 Dart 测试。
class AchievementDef {
  const AchievementDef({
    required this.id,
    required this.title,
    required this.desc,
    required this.icon,
    required this.tier,
    required this.evaluate,
  });

  final String id;
  final String title;
  final String desc;
  final String icon;
  final AchievementTier tier;
  final bool Function(AchievementContext) evaluate;
}

/// 解锁记录，持久化到 meta box。
class AchievementUnlock {
  const AchievementUnlock({required this.id, required this.unlockedAt});

  final String id;
  final DateTime unlockedAt;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'unlockedAt': unlockedAt.toIso8601String(),
    };
  }

  factory AchievementUnlock.fromJson(Map<String, dynamic> json) {
    return AchievementUnlock(
      id: json['id'] as String? ?? '',
      unlockedAt: _date(json['unlockedAt']),
    );
  }

  static DateTime _date(dynamic value) {
    if (value is String) {
      return DateTime.tryParse(value) ?? DateTime.now();
    }
    return DateTime.now();
  }
}

/// 全部成就定义（>= 8 项）。评估为纯函数，可在单元测试中驱动。
const List<AchievementDef> kAchievements = [
  AchievementDef(
    id: 'first-step',
    title: '初入静阁',
    desc: '把第一本书加入书架',
    icon: 'menu_book',
    tier: AchievementTier.common,
    evaluate: _hasBook,
  ),
  AchievementDef(
    id: 'reader-30min',
    title: '阅读半小时',
    desc: '累计阅读满 30 分钟',
    icon: 'timer',
    tier: AchievementTier.common,
    evaluate: _min30,
  ),
  AchievementDef(
    id: 'reader-2h',
    title: '沉浸两小时',
    desc: '累计阅读满 2 小时',
    icon: 'hourglass_bottom',
    tier: AchievementTier.rare,
    evaluate: _h2,
  ),
  AchievementDef(
    id: 'streak-3days',
    title: '三日不辍',
    desc: '累计阅读天数达到 3 天',
    icon: 'calendar_month',
    tier: AchievementTier.common,
    evaluate: _days3,
  ),
  AchievementDef(
    id: 'first-finish',
    title: '初完一卷',
    desc: '读完第一本书',
    icon: 'task_alt',
    tier: AchievementTier.rare,
    evaluate: _finish1,
  ),
  AchievementDef(
    id: 'bookmark-5',
    title: '书签达人',
    desc: '添加 5 个书签',
    icon: 'bookmark',
    tier: AchievementTier.common,
    evaluate: _mark5,
  ),
  AchievementDef(
    id: 'highlight-5',
    title: '圈点批注',
    desc: '添加 5 处高亮',
    icon: 'border_color',
    tier: AchievementTier.rare,
    evaluate: _hl5,
  ),
  AchievementDef(
    id: 'search-explorer',
    title: '探索者',
    desc: '进行 3 次搜索',
    icon: 'travel_explore',
    tier: AchievementTier.common,
    evaluate: _search3,
  ),
  AchievementDef(
    id: 'source-collector',
    title: '书源收藏家',
    desc: '拥有 3 个书源',
    icon: 'hub',
    tier: AchievementTier.common,
    evaluate: _source3,
  ),
  AchievementDef(
    id: 'vocab-10',
    title: '字词积累',
    desc: '生词本收录 10 个词条',
    icon: 'translate',
    tier: AchievementTier.rare,
    evaluate: _vocab10,
  ),
];

bool _hasBook(AchievementContext c) => c.bookCount >= 1;
bool _min30(AchievementContext c) => c.readingMinutes >= 30;
bool _h2(AchievementContext c) => c.stats.totalSeconds >= 2 * 3600;
bool _days3(AchievementContext c) => c.stats.readingDays >= 3;
bool _finish1(AchievementContext c) => c.finishedBookCount >= 1;
bool _mark5(AchievementContext c) => c.bookmarkCount >= 5;
bool _hl5(AchievementContext c) => c.highlightCount >= 5;
bool _search3(AchievementContext c) => c.searchCount >= 3;
bool _source3(AchievementContext c) => c.sourceCount >= 3;
bool _vocab10(AchievementContext c) => c.vocabCount >= 10;

/// 评估所有未解锁成就，返回本次新解锁的成就定义（不含已解锁）。
List<AchievementDef> evaluateAchievements(
  AchievementContext context,
  Set<String> alreadyUnlocked,
) {
  final result = <AchievementDef>[];
  for (final def in kAchievements) {
    if (alreadyUnlocked.contains(def.id)) continue;
    if (def.evaluate(context)) {
      result.add(def);
    }
  }
  return result;
}

AchievementDef? achievementById(String id) {
  for (final def in kAchievements) {
    if (def.id == id) return def;
  }
  return null;
}
