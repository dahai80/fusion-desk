import 'package:material_ui/material_ui.dart';

const Color _indigoSeed = Color(0xFF4F46E5);
const Color _indigoLight = Color(0xFF818CF8);
const Color _slateBackground = Color(0xFFF8FAFC);
const Color _slateDarkBackground = Color(0xFF0F172A);

/// Neutral slate/zinc surfaces with an indigo accent, light and dark.
ThemeData fusionTheme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
        seedColor: brightness == Brightness.dark ? _indigoLight : _indigoSeed,
        brightness: brightness,
    );
    final background = brightness == Brightness.dark
        ? _slateDarkBackground
        : _slateBackground;
    return ThemeData(
        brightness: brightness,
        colorScheme: scheme,
        scaffoldBackgroundColor: background,
        cardTheme: CardThemeData(
            elevation: 1,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
            ),
        ),
        filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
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
