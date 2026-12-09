import 'package:material_ui/material_ui.dart';

class AppColors {
  static const Color ink = Color(0xFF2F3A33);
  static const Color moss = Color(0xFF3D6B57);
  static const Color mossDark = Color(0xFF2A4E3F);
  static const Color paper = Color(0xFFF6F2E8);
  static const Color card = Color(0xFFFFFCF5);
  static const Color line = Color(0xFFE7DFD0);
  static const Color muted = Color(0xFF7C8179);
  static const Color accent = Color(0xFFB1774A);
}

ThemeData buildAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.moss,
    brightness: Brightness.light,
  ).copyWith(
    primary: AppColors.moss,
    onPrimary: Colors.white,
    secondary: AppColors.accent,
    surface: AppColors.card,
    onSurface: AppColors.ink,
    outline: AppColors.line,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.paper,
    dividerColor: AppColors.line,
    splashFactory: InkRipple.splashFactory,
  );
}
