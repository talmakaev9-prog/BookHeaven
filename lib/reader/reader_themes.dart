import 'package:flutter/painting.dart';

/// Reader colour themes. Pure Dart/Flutter (no dart:io), so the Android app
/// and the web reader share one definition.
class ReaderTheme {
  const ReaderTheme(this.id, this.label, this.bg, this.fg, {this.dark = false});
  final String id;
  final String label;
  final Color bg;
  final Color fg;

  /// Dark themes invert PDF pages so text reads light-on-dark.
  final bool dark;
}

const readerThemes = [
  ReaderTheme('light', 'Light', Color(0xFFFFFFFF), Color(0xFF1D1B20)),
  ReaderTheme('sepia', 'Sepia', Color(0xFFF4ECD8), Color(0xFF433422)),
  ReaderTheme('dark', 'Dark', Color(0xFF1E1E22), Color(0xFFDEDBE2), dark: true),
  // True #000000: OLED pixels switch off. Text is a warm off-white rather than
  // pure white, which cuts glare and halation at night.
  ReaderTheme('black', 'Pitch Black (OLED)', Color(0xFF000000), Color(0xFFD6D2CA), dark: true),
];

ReaderTheme readerThemeById(String? id) =>
    readerThemes.firstWhere((t) => t.id == id, orElse: () => readerThemes.first);
