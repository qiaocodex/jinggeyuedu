class ReadingStats {
  const ReadingStats({
    required this.totalSeconds,
    required this.days,
  });

  final int totalSeconds;
  final List<String> days;

  factory ReadingStats.empty() {
    return const ReadingStats(totalSeconds: 0, days: []);
  }

  int get readingDays => days.length;

  String get durationLabel {
    if (totalSeconds < 60) {
      return '$totalSeconds 秒';
    }
    final minutes = totalSeconds ~/ 60;
    if (minutes < 60) {
      return '$minutes 分钟';
    }
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    return rest == 0 ? '$hours 小时' : '$hours 小时 $rest 分';
  }

  ReadingStats addSeconds(int seconds) {
    return ReadingStats(
      totalSeconds: totalSeconds + seconds,
      days: days,
    );
  }

  ReadingStats markDay(String day) {
    if (days.contains(day)) return this;
    final next = [...days, day]..sort();
    return ReadingStats(totalSeconds: totalSeconds, days: next);
  }

  Map<String, dynamic> toJson() {
    return {
      'totalSeconds': totalSeconds,
      'days': days,
    };
  }

  factory ReadingStats.fromJson(Map<String, dynamic> json) {
    final rawDays = json['days'];
    return ReadingStats(
      totalSeconds: (json['totalSeconds'] as num?)?.toInt() ?? 0,
      days: rawDays is List
          ? rawDays.whereType<String>().toList()
          : const <String>[],
    );
  }
}
