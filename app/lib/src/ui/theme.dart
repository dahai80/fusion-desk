import 'package:material_ui/material_ui.dart';

final class FusionColors {
    const FusionColors._();

    static Color background(Brightness brightness) => brightness == Brightness.dark
        ? const Color(0xFF000000)
        : const Color(0xFFF2F2F7);

    static Color card(Brightness brightness) => brightness == Brightness.dark
        ? const Color(0xFF1C1C1E)
        : const Color(0xFFFFFFFF);

    static Color separator(Brightness brightness) => brightness == Brightness.dark
        ? const Color(0xA6545458)
        : const Color(0x1F3C3C43);

    static Color accent(Brightness brightness) => const Color(0xFF0A84FF);

    static Color destructive(Brightness brightness) => brightness == Brightness.dark
        ? const Color(0xFFFF453A)
        : const Color(0xFFFF3B30);

    static Color success(Brightness brightness) => brightness == Brightness.dark
        ? const Color(0xFF30D158)
        : const Color(0xFF34C759);

    static Color warning(Brightness brightness) => brightness == Brightness.dark
        ? const Color(0xFFFF9F0A)
        : const Color(0xFFFF9500);

    static Color label(Brightness brightness) => brightness == Brightness.dark
        ? const Color(0xFFFFFFFF)
        : const Color(0xFF000000);

    static Color secondaryLabel(Brightness brightness) => brightness == Brightness.dark
        ? const Color(0x99EBEBF5)
        : const Color(0x993C3C43);

    static Color glassFill(Brightness brightness) => brightness == Brightness.dark
        ? const Color(0xB81C1C1E)
        : const Color(0xD9FFFFFF);
}

TextTheme fusionTextTheme(Brightness brightness) {
    final label = FusionColors.label(brightness);
    final secondary = FusionColors.secondaryLabel(brightness);
    return TextTheme(
        displayLarge: TextStyle(fontSize: 34, fontWeight: FontWeight.w700, color: label),
        titleLarge: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: label),
        headlineSmall: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: label),
        bodyLarge: TextStyle(fontSize: 17, fontWeight: FontWeight.w400, color: label),
        bodyMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w400, color: label),
        bodySmall: TextStyle(fontSize: 13, fontWeight: FontWeight.w400, color: secondary),
        labelSmall: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: secondary),
    );
}

ThemeData fusionTheme(Brightness brightness) {
    final accent = FusionColors.accent(brightness);
    final destructive = FusionColors.destructive(brightness);
    final background = FusionColors.background(brightness);
    final card = FusionColors.card(brightness);
    final scheme = ColorScheme(
        brightness: brightness,
        primary: accent,
        onPrimary: const Color(0xFFFFFFFF),
        secondary: accent,
        onSecondary: const Color(0xFFFFFFFF),
        error: destructive,
        onError: const Color(0xFFFFFFFF),
        surface: card,
        onSurface: FusionColors.label(brightness),
        surfaceContainerHighest: card,
        outline: FusionColors.separator(brightness),
    );
    return ThemeData(
        brightness: brightness,
        colorScheme: scheme,
        textTheme: fusionTextTheme(brightness),
        scaffoldBackgroundColor: background,
        cardColor: card,
        dividerColor: FusionColors.separator(brightness),
        cardTheme: CardThemeData(
            elevation: 0,
            color: card,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
            ),
        ),
        filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
                minimumSize: const Size(64, 50),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                ),
            ),
        ),
        inputDecorationTheme: InputDecorationTheme(
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
            ),
        ),
    );
}
