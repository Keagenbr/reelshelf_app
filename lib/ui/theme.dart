// Colours and theme taken from the approved design.

import 'package:flutter/material.dart';

class Palette {
  static const bg = Color(0xFF0F1115);
  static const surface = Color(0xFF181B22);
  static const border = Color(0xFF2A2F3A);
  static const text = Color(0xFFF2F0EA);
  static const muted = Color(0xFFA3A8B3);
  static const amber = Color(0xFFF2A93B); // main accent
  static const teal = Color(0xFF4CC2B0); // "matched / ready"
  static const sky = Color(0xFF8FD3F4); // "downloading"
  static const sand = Color(0xFFE7D9A8); // "wanted"
}

ThemeData buildTheme() {
  final base = ThemeData(brightness: Brightness.dark, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: Palette.bg,
    colorScheme: const ColorScheme.dark(
      primary: Palette.amber,
      onPrimary: Palette.bg,
      surface: Palette.surface,
      onSurface: Palette.text,
    ),
    textTheme: base.textTheme.apply(
      bodyColor: Palette.text,
      displayColor: Palette.text,
    ),
    appBarTheme: const AppBarTheme(backgroundColor: Palette.bg, elevation: 0),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: const StadiumBorder()),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: Palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Palette.border),
      ),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: Palette.bg,
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: Color(0xFF14171D),
    ),
  );
}

/// A stable dark tint for titles that have no poster yet.
Color tintFor(String title) {
  const tints = [
    Color(0xFF5A4A1F),
    Color(0xFF1F4D4A),
    Color(0xFF2B3A67),
    Color(0xFF5B2A3A),
    Color(0xFF3D2B5E),
    Color(0xFF4A2F1F),
  ];
  return tints[title.hashCode.abs() % tints.length];
}
