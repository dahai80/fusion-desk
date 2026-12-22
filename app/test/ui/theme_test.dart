import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/ui/theme.dart';

void main() {
    test('iOS tokens: backgrounds, accent, radii', () {
        final light = fusionTheme(Brightness.light);
        final dark = fusionTheme(Brightness.dark);
        expect(light.scaffoldBackgroundColor, const Color(0xFFF2F2F7));
        expect(dark.scaffoldBackgroundColor, const Color(0xFF000000));
        expect(light.colorScheme.primary, const Color(0xFF0A84FF));
        expect(light.cardTheme.shape, isA<RoundedRectangleBorder>());
        expect(light.filledButtonTheme.style?.minimumSize?.resolve({}),
            const Size(64, 50));
    });

    test('FusionColors tokens follow the spec palette', () {
        expect(FusionColors.card(Brightness.light), const Color(0xFFFFFFFF));
        expect(FusionColors.card(Brightness.dark), const Color(0xFF1C1C1E));
        expect(FusionColors.destructive(Brightness.light), const Color(0xFFFF3B30));
        expect(FusionColors.destructive(Brightness.dark), const Color(0xFFFF453A));
        expect(FusionColors.success(Brightness.light), const Color(0xFF34C759));
        expect(FusionColors.success(Brightness.dark), const Color(0xFF30D158));
        expect(FusionColors.warning(Brightness.light), const Color(0xFFFF9500));
        expect(FusionColors.warning(Brightness.dark), const Color(0xFFFF9F0A));
        expect(FusionColors.label(Brightness.light), const Color(0xFF000000));
        expect(FusionColors.label(Brightness.dark), const Color(0xFFFFFFFF));
        expect(FusionColors.accent(Brightness.light), const Color(0xFF0A84FF));
        expect(FusionColors.accent(Brightness.dark), const Color(0xFF0A84FF));
    });

    test('fusionTextTheme uses the SF scale', () {
        final text = fusionTextTheme(Brightness.light);
        expect(text.displayLarge?.fontSize, 34);
        expect(text.displayLarge?.fontWeight, FontWeight.w700);
        expect(text.titleLarge?.fontSize, 22);
        expect(text.headlineSmall?.fontSize, 17);
        expect(text.headlineSmall?.fontWeight, FontWeight.w600);
        expect(text.bodyLarge?.fontSize, 17);
        expect(text.bodySmall?.fontSize, 13);
        expect(text.labelSmall?.fontSize, 12);
    });
}
