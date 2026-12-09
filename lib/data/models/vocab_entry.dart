/// 生词本词条：查词 / 翻译后可加入，支持标记已掌握。
class VocabEntry {
  const VocabEntry({
    required this.id,
    required this.word,
    required this.translation,
    required this.note,
    required this.source,
    required this.mastered,
    required this.createdAt,
  });

  final String id;
  final String word;
  final String translation;
  final String note;
  final String source; // 'dict' | 'translate'
  final bool mastered;
  final DateTime createdAt;

  VocabEntry copyWith({
    String? translation,
    String? note,
    bool? mastered,
  }) {
    return VocabEntry(
      id: id,
      word: word,
      translation: translation ?? this.translation,
      note: note ?? this.note,
      source: source,
      mastered: mastered ?? this.mastered,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'word': word,
      'translation': translation,
      'note': note,
      'source': source,
      'mastered': mastered,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory VocabEntry.fromJson(Map<String, dynamic> json) {
    return VocabEntry(
      id: json['id'] as String? ?? '',
      word: json['word'] as String? ?? '',
      translation: json['translation'] as String? ?? '',
      note: json['note'] as String? ?? '',
      source: json['source'] as String? ?? 'dict',
      mastered: json['mastered'] as bool? ?? false,
      createdAt: _date(json['createdAt']),
    );
  }

  static DateTime _date(dynamic value) {
    if (value is String) {
      return DateTime.tryParse(value) ?? DateTime.now();
    }
    return DateTime.now();
  }
}
