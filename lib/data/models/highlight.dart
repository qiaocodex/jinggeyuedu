/// 阅读器中的高亮与笔记。
/// start/end 为选中文字在章节全文（`_content`）中的字符偏移，
/// 用于回溯定位与正文背景色渲染。
class Highlight {
  const Highlight({
    required this.id,
    required this.bookId,
    required this.chapterIndex,
    required this.start,
    required this.end,
    required this.text,
    required this.note,
    required this.color,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String bookId;
  final int chapterIndex;
  final int start;
  final int end;
  final String text;
  final String note;
  final String color;
  final DateTime createdAt;
  final DateTime updatedAt;

  Highlight copyWith({
    int? start,
    int? end,
    String? text,
    String? note,
    String? color,
    DateTime? updatedAt,
  }) {
    return Highlight(
      id: id,
      bookId: bookId,
      chapterIndex: chapterIndex,
      start: start ?? this.start,
      end: end ?? this.end,
      text: text ?? this.text,
      note: note ?? this.note,
      color: color ?? this.color,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// 在章节全文中的位置占比（0~1），用于估算滚动位置。
  double fractionOf(int chapterLength) {
    if (chapterLength <= 0) return 0;
    return (start / chapterLength).clamp(0.0, 1.0).toDouble();
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'bookId': bookId,
      'chapterIndex': chapterIndex,
      'start': start,
      'end': end,
      'text': text,
      'note': note,
      'color': color,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  factory Highlight.fromJson(Map<String, dynamic> json) {
    return Highlight(
      id: json['id'] as String? ?? '',
      bookId: json['bookId'] as String? ?? '',
      chapterIndex: (json['chapterIndex'] as num?)?.toInt() ?? 0,
      start: (json['start'] as num?)?.toInt() ?? 0,
      end: (json['end'] as num?)?.toInt() ?? 0,
      text: json['text'] as String? ?? '',
      note: json['note'] as String? ?? '',
      color: json['color'] as String? ?? HighlightColors.yellow,
      createdAt: _date(json['createdAt']),
      updatedAt: _date(json['updatedAt']),
    );
  }

  static DateTime _date(dynamic value) {
    if (value is String) {
      return DateTime.tryParse(value) ?? DateTime.now();
    }
    return DateTime.now();
  }
}

/// 可用的高亮颜色键，UI 层将其映射为具体色值。
class HighlightColors {
  static const String yellow = 'yellow';
  static const String green = 'green';
  static const String blue = 'blue';
  static const String pink = 'pink';

  static const List<String> all = [yellow, green, blue, pink];
}
