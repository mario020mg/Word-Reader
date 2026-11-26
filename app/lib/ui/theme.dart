import 'package:flutter/material.dart';

/// Same dark palette as the web app.
class C {
  static const bg = Color(0xff0f1115);
  static const panel = Color(0xff181b22);
  static const panel2 = Color(0xff20242d);
  static const text = Color(0xffe6e6e6);
  static const muted = Color(0xff8a90a0);
  static const focus = Color(0xffff4d4d);
  static const accent = Color(0xff4d8dff);
  static const border = Color(0xff2c313c);
  static const pdfBg = Color(0xff2a2e37);
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: C.accent,
    brightness: Brightness.dark,
    primary: C.accent,
    surface: C.panel,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: C.bg,
    useMaterial3: true,
    appBarTheme: const AppBarTheme(
      backgroundColor: C.bg,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    sliderTheme: const SliderThemeData(
      showValueIndicator: ShowValueIndicator.never,
    ),
  );
}

BoxDecoration panelBox({Color color = C.panel}) => BoxDecoration(
  color: color,
  border: Border.all(color: C.border),
  borderRadius: BorderRadius.circular(12),
);
