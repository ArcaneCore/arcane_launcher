import 'package:material_ui/material_ui.dart';

/// Shared desktop layout, theme, and typography.
abstract final class Arcane {
  // Radii
  static const double radiusControl = 8;
  static const double radiusCard = 14;
  static const double radiusTag = 24; // pill tags

  // Layout
  static const double sidebarWidth = 220;
  static const double railWidth = 68;

  // Spacing scale
  static const double space2 = 2;
  static const double space4 = 4;
  static const double space8 = 8;
  static const double space12 = 12;
  static const double space16 = 16;
  static const double space24 = 24;

  // Shadows
  static List<BoxShadow> shadow(ColorScheme cs) => [
    BoxShadow(
      blurRadius: 16,
      offset: const Offset(0, 2),
      color: cs.shadow.withValues(alpha: 0.125),
    ),
  ];

  // Control border
  static Color border(ColorScheme cs) => cs.outlineVariant;

  static const panelRadius = BorderRadius.all(Radius.circular(radiusCard));
  static const controlRadius = BorderRadius.all(Radius.circular(radiusControl));
  static const eyebrow = TextStyle(
    fontSize: 11,
    letterSpacing: 1.6,
    fontWeight: FontWeight.w700,
  );
  static const heroGradient = LinearGradient(
    colors: [Color(0xf210172a), Color(0x99111930), Color(0x00111930)],
    stops: [0, .38, .78],
  );
  static double gutter(double width) => width < 640
      ? 14
      : width < 950
      ? 22
      : 32;
  static Color positive(ColorScheme colors) =>
      colors.brightness == Brightness.dark
      ? const Color(0xff61d9ad)
      : const Color(0xff007553);
  static Color caution(ColorScheme colors) =>
      colors.brightness == Brightness.dark
      ? const Color(0xffffce85)
      : const Color(0xff8d5304);

  static ThemeData theme(Color accent, {required bool dark}) {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: dark ? Brightness.dark : Brightness.light,
        ).copyWith(
          surface: Color(dark ? 0xff181f2d : 0xffffffff),
          surfaceContainerLow: Color(dark ? 0xff131a27 : 0xfffafbfe),
          surfaceContainerLowest: Color(dark ? 0xff0e1421 : 0xfff2f5fa),
          surfaceContainerHigh: Color(dark ? 0xff222c3e : 0xffeef1f8),
          onSurface: Color(dark ? 0xfff1f4fc : 0xff192234),
          onSurfaceVariant: Color(dark ? 0xffa8b5cd : 0xff506079),
          outlineVariant: Color(dark ? 0xff2b3548 : 0xffdce2ec),
        );
    final shape = RoundedRectangleBorder(borderRadius: controlRadius);
    final buttons = ButtonStyle(
      shape: WidgetStatePropertyAll(shape),
      minimumSize: const WidgetStatePropertyAll(Size(48, 42)),
      mouseCursor: const WidgetStatePropertyAll(SystemMouseCursors.click),
    );
    final outline = OutlineInputBorder(
      borderRadius: controlRadius,
      borderSide: BorderSide(color: scheme.outlineVariant),
    );
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surfaceContainerLowest,
      fontFamily: 'Segoe UI',
      fontFamilyFallback: const ['Microsoft YaHei UI'],
      focusColor: scheme.primary.withValues(alpha: .24),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
      filledButtonTheme: FilledButtonThemeData(style: buttons),
      outlinedButtonTheme: OutlinedButtonThemeData(style: buttons),
      elevatedButtonTheme: ElevatedButtonThemeData(style: buttons),
      textButtonTheme: TextButtonThemeData(style: buttons),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        enabledBorder: outline,
        border: outline,
        focusedBorder: outline.copyWith(
          borderSide: BorderSide(width: 2, color: scheme.primary),
        ),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
      ),
    );
  }
}
