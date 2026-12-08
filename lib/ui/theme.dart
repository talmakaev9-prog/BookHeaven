import 'package:flutter/material.dart';

const kSeed = Color(0xFF6B4FA0);

ThemeData _base(ColorScheme scheme, {bool oled = false}) {
  final outline = scheme.outlineVariant;
  // OLED: no grey slabs. Surfaces stay #000 and edges carry the structure.
  final edge = oled ? BorderSide(color: outline) : BorderSide.none;
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    canvasColor: scheme.surface,
    materialTapTargetSize: MaterialTapTargetSize.padded, // 48dp minimum, phones and tablets
    visualDensity: VisualDensity.standard,
    cardTheme: CardThemeData(
      elevation: oled ? 0 : null,
      color: oled ? Colors.black : null,
      shape: RoundedRectangleBorder(borderRadius: const BorderRadius.all(Radius.circular(16)), side: edge),
      clipBehavior: Clip.antiAlias,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: oled ? Colors.transparent : null,
      scrolledUnderElevation: oled ? 0 : null,
      shape: oled ? Border(bottom: BorderSide(color: outline.withValues(alpha: 0.6))) : null,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: oled ? Colors.black : null,
      surfaceTintColor: oled ? Colors.transparent : null,
      elevation: oled ? 0 : null,
      height: 72,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: oled ? Colors.black : null,
      minWidth: 80,
      minExtendedWidth: 220,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: oled ? Colors.black : null,
      surfaceTintColor: oled ? Colors.transparent : null,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        side: edge,
      ),
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640), // tablets: no edge-to-edge sheets
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: oled ? Colors.black : null,
      surfaceTintColor: oled ? Colors.transparent : null,
      shape: RoundedRectangleBorder(borderRadius: const BorderRadius.all(Radius.circular(24)), side: edge),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: oled ? Colors.black : null,
      surfaceTintColor: oled ? Colors.transparent : null,
      shape: oled ? RoundedRectangleBorder(borderRadius: const BorderRadius.all(Radius.circular(12)), side: edge) : null,
    ),
    dividerTheme: DividerThemeData(color: outline.withValues(alpha: oled ? 0.7 : 1)),
    chipTheme: const ChipThemeData(shape: StadiumBorder()),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
    }),
  );
}

ThemeData lightTheme() => _base(ColorScheme.fromSeed(seedColor: kSeed));

ThemeData darkTheme() => _base(ColorScheme.fromSeed(seedColor: kSeed, brightness: Brightness.dark));

ThemeData sepiaTheme() => _base(ColorScheme.fromSeed(seedColor: const Color(0xFF8A6A3A)).copyWith(
      surface: const Color(0xFFF4ECD8),
      onSurface: const Color(0xFF433422),
      surfaceContainerLowest: const Color(0xFFFAF4E6),
      surfaceContainerLow: const Color(0xFFF1E7D0),
      surfaceContainer: const Color(0xFFECE1C8),
      surfaceContainerHigh: const Color(0xFFE6DABF),
      surfaceContainerHighest: const Color(0xFFE0D3B6),
    ));

/// "Pitch Black (OLED)": every surface is #000000 so the panel's pixels are
/// off. Text is a warm off-white (#E6E2DA, about 16:1 on black) instead of
/// #FFFFFF, which keeps contrast high while cutting glare and the halo that
/// pure white text produces on OLED at low brightness. Structure comes from
/// 1px outlines, not from grey container fills.
ThemeData blackTheme() {
  final s = ColorScheme.fromSeed(seedColor: kSeed, brightness: Brightness.dark);
  return _base(
    s.copyWith(
      surface: Colors.black,
      onSurface: const Color(0xFFE6E2DA),
      onSurfaceVariant: const Color(0xFFB9B4AC),
      surfaceDim: Colors.black,
      surfaceBright: const Color(0xFF161616),
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: Colors.black,
      surfaceContainer: Colors.black,
      surfaceContainerHigh: const Color(0xFF0B0B0B),
      surfaceContainerHighest: const Color(0xFF141414),
      outline: const Color(0xFF5E5A55),
      outlineVariant: const Color(0xFF2E2C29),
      secondaryContainer: const Color(0xFF1C1A20),
      onSecondaryContainer: const Color(0xFFE6E2DA),
      surfaceTint: Colors.transparent,
      shadow: Colors.transparent,
    ),
    oled: true,
  );
}

/// (light theme, dark theme, mode) for MaterialApp from the app theme setting.
(ThemeData, ThemeData, ThemeMode) themesFor(String setting) => switch (setting) {
      'light' => (lightTheme(), darkTheme(), ThemeMode.light),
      'sepia' => (sepiaTheme(), darkTheme(), ThemeMode.light),
      'dark' => (lightTheme(), darkTheme(), ThemeMode.dark),
      'black' => (lightTheme(), blackTheme(), ThemeMode.dark),
      _ => (lightTheme(), darkTheme(), ThemeMode.system),
    };

/// Window-size classes used across the app (Material 3 breakpoints).
enum WindowClass {
  compact, // phones: bottom navigation bar
  medium, // >= 600dp: small tablets, foldables, phones in landscape: rail
  expanded; // >= 900dp: tablets: extended rail, two-pane layouts

  static WindowClass of(double width) => width >= 900
      ? WindowClass.expanded
      : width >= 600
          ? WindowClass.medium
          : WindowClass.compact;
}
