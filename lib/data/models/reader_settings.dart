enum ReaderTheme {
  day,
  night,
  eyeCare,
  parchment;

  String get label {
    switch (this) {
      case ReaderTheme.day:
        return '日间';
      case ReaderTheme.night:
        return '夜间';
      case ReaderTheme.eyeCare:
        return '护眼';
      case ReaderTheme.parchment:
        return '羊皮纸';
    }
  }

  static ReaderTheme fromName(String? name) {
    return ReaderTheme.values.firstWhere(
      (value) => value.name == name,
      orElse: () => ReaderTheme.day,
    );
  }
}

enum ReaderFont {
  system,
  serif,
  sans;

  String get label {
    switch (this) {
      case ReaderFont.system:
        return '系统';
      case ReaderFont.serif:
        return '宋体';
      case ReaderFont.sans:
        return '黑体';
    }
  }

  static ReaderFont fromName(String? name) {
    return ReaderFont.values.firstWhere(
      (value) => value.name == name,
      orElse: () => ReaderFont.system,
    );
  }
}

enum ReaderLayout {
  page,
  scroll;

  String get label => this == ReaderLayout.page ? '翻页' : '滚动';

  String get hint =>
      this == ReaderLayout.page ? '左右翻页，点击两侧翻页' : '上下连续滚动';

  static ReaderLayout fromName(String? name) {
    return ReaderLayout.values.firstWhere(
      (value) => value.name == name,
      orElse: () => ReaderLayout.page,
    );
  }
}

class ReaderSettings {
  const ReaderSettings({
    required this.fontSize,
    required this.lineHeight,
    required this.theme,
    required this.font,
    required this.indentFirstLine,
    required this.updatedAt,
    this.layout = ReaderLayout.page,
  });

  final double fontSize;
  final double lineHeight;
  final ReaderTheme theme;
  final ReaderFont font;
  final bool indentFirstLine;
  final DateTime updatedAt;
  final ReaderLayout layout;

  factory ReaderSettings.defaults() {
    return ReaderSettings(
      fontSize: 19,
      lineHeight: 1.9,
      theme: ReaderTheme.day,
      font: ReaderFont.system,
      indentFirstLine: true,
      layout: ReaderLayout.page,
      updatedAt: DateTime.now(),
    );
  }

  ReaderSettings copyWith({
    double? fontSize,
    double? lineHeight,
    ReaderTheme? theme,
    ReaderFont? font,
    bool? indentFirstLine,
    ReaderLayout? layout,
    DateTime? updatedAt,
  }) {
    return ReaderSettings(
      fontSize: fontSize ?? this.fontSize,
      lineHeight: lineHeight ?? this.lineHeight,
      theme: theme ?? this.theme,
      font: font ?? this.font,
      indentFirstLine: indentFirstLine ?? this.indentFirstLine,
      layout: layout ?? this.layout,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'fontSize': fontSize,
      'lineHeight': lineHeight,
      'theme': theme.name,
      'font': font.name,
      'indentFirstLine': indentFirstLine,
      'layout': layout.name,
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  factory ReaderSettings.fromJson(Map<String, dynamic> json) {
    return ReaderSettings(
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 19,
      lineHeight: (json['lineHeight'] as num?)?.toDouble() ?? 1.9,
      theme: ReaderTheme.fromName(json['theme'] as String?),
      font: ReaderFont.fromName(json['font'] as String?),
      indentFirstLine: json['indentFirstLine'] as bool? ?? true,
      layout: ReaderLayout.fromName(json['layout'] as String?),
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
