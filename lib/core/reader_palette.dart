import 'package:material_ui/material_ui.dart';

import '../data/models/reader_settings.dart';

class ReaderPalette {
  const ReaderPalette({
    required this.background,
    required this.panel,
    required this.text,
    required this.secondary,
    required this.accent,
    required this.divider,
  });

  final Color background;
  final Color panel;
  final Color text;
  final Color secondary;
  final Color accent;
  final Color divider;
}

ReaderPalette paletteFor(ReaderTheme theme) {
  switch (theme) {
    case ReaderTheme.day:
      return const ReaderPalette(
        background: Color(0xFFF7F2E7),
        panel: Color(0xFFFCF8EF),
        text: Color(0xFF2E2A23),
        secondary: Color(0xFF8B8375),
        accent: Color(0xFF4C6B58),
        divider: Color(0xFFE3DBCC),
      );
    case ReaderTheme.night:
      return const ReaderPalette(
        background: Color(0xFF14171B),
        panel: Color(0xFF1C2127),
        text: Color(0xFFB6BCC5),
        secondary: Color(0xFF7C838D),
        accent: Color(0xFF8FB59D),
        divider: Color(0xFF2A3038),
      );
    case ReaderTheme.eyeCare:
      return const ReaderPalette(
        background: Color(0xFFDCE7D2),
        panel: Color(0xFFE8F0DF),
        text: Color(0xFF2F392A),
        secondary: Color(0xFF6C7863),
        accent: Color(0xFF4F6B4A),
        divider: Color(0xFFC9D7BE),
      );
    case ReaderTheme.parchment:
      return const ReaderPalette(
        background: Color(0xFFEFE3C8),
        panel: Color(0xFFF6ECD8),
        text: Color(0xFF4A3A26),
        secondary: Color(0xFF8D7B60),
        accent: Color(0xFF8A5A32),
        divider: Color(0xFFDDCBA9),
      );
  }
}

List<String>? fontFallbackFor(ReaderFont font) {
  switch (font) {
    case ReaderFont.system:
      return null;
    case ReaderFont.serif:
      return const [
        'Songti SC',
        'SimSun',
        'STSong',
        'Noto Serif CJK SC',
        'Source Han Serif SC',
        'serif',
      ];
    case ReaderFont.sans:
      return const [
        'PingFang SC',
        'Microsoft YaHei',
        'Noto Sans CJK SC',
        'Source Han Sans SC',
        'sans-serif',
      ];
  }
}
