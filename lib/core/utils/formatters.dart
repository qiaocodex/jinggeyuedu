import 'package:intl/intl.dart';

const List<String> _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

String greetingFor(DateTime time) {
  final hour = time.hour;
  if (hour < 6) return '夜深了';
  if (hour < 12) return '早上好';
  if (hour < 14) return '中午好';
  if (hour < 18) return '下午好';
  return '晚上好';
}

String formatDateHeader(DateTime time) {
  final weekday = _weekdays[(time.weekday - 1).clamp(0, 6)];
  return '${time.month} 月 ${time.day} 日 · 星期$weekday';
}

String formatClock(DateTime time) {
  return DateFormat('HH:mm').format(time);
}

String formatRelativeTime(DateTime? time) {
  if (time == null) return '尚未阅读';
  final now = DateTime.now();
  final diff = now.difference(time);
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
  if (diff.inHours < 24 && now.day == time.day) {
    return '今天 ${formatClock(time)}';
  }
  if (diff.inDays < 2) return '昨天 ${formatClock(time)}';
  if (diff.inDays < 7) return '${diff.inDays} 天前';
  return '${time.month} 月 ${time.day} 日';
}

String formatDayKey(DateTime time) {
  final month = time.month.toString().padLeft(2, '0');
  final day = time.day.toString().padLeft(2, '0');
  return '${time.year}-$month-$day';
}

String formatCharCount(int count) {
  if (count >= 10000) {
    final wan = count / 10000;
    return '${wan.toStringAsFixed(wan >= 10 ? 0 : 1)} 万字';
  }
  return '$count 字';
}
