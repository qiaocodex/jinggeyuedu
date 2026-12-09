import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';

import 'core/app_theme.dart';
import 'ui/screens/root_shell.dart';

class JinggeApp extends StatelessWidget {
  const JinggeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '静阁阅读',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      scrollBehavior: const AppScrollBehavior(),
      home: const RootShell(),
    );
  }
}

class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        ...super.dragDevices,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
      };
}
