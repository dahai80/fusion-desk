import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/ui/components.dart';
import 'package:fusion_desk/src/ui/theme.dart';

Widget wrap(Widget child, {Brightness brightness = Brightness.light}) {
    return MaterialApp(
        theme: fusionTheme(brightness),
        home: Scaffold(body: Center(child: child)),
    );
}

void main() {
    testWidgets('GroupedCard renders caps title, footer, and children', (tester) async {
        await tester.pumpWidget(wrap(
            GroupedCard(
                title: 'Server',
                footer: 'Footer hint',
                children: const [Text('row one'), Text('row two')],
            ),
        ));
        expect(find.text('SERVER'), findsOneWidget);
        expect(find.text('Footer hint'), findsOneWidget);
        expect(find.text('row one'), findsOneWidget);
        expect(find.text('row two'), findsOneWidget);
    });

    testWidgets('SettingsRow fires onTap and keeps a 44pt target', (tester) async {
        var taps = 0;
        await tester.pumpWidget(wrap(
            SettingsRow(
                label: 'Gateway',
                trailing: const Text('100.64.0.2'),
                onTap: () => taps++,
            ),
        ));
        expect(find.text('Gateway'), findsOneWidget);
        final size = tester.getSize(find.byType(SettingsRow));
        expect(size.height, greaterThanOrEqualTo(44));
        await tester.tap(find.text('Gateway'));
        expect(taps, 1);
    });

    testWidgets('SettingsRow without onTap is not tappable', (tester) async {
        await tester.pumpWidget(wrap(
            const SettingsRow(label: 'Static', trailing: Text('v')),
        ));
        expect(find.text('Static'), findsOneWidget);
        await tester.tap(find.text('Static'), warnIfMissed: false);
    });

    testWidgets('FieldRow obscures text and carries semantics', (tester) async {
        final handle = tester.binding.ensureSemantics();
        final controller = TextEditingController(text: 'secret');
        addTearDown(controller.dispose);
        await tester.pumpWidget(wrap(
            FieldRow(
                controller: controller,
                label: 'Password',
                semanticsLabel: 'Access password',
                obscure: true,
            ),
        ));
        final field = tester.widget<EditableText>(find.byType(EditableText));
        expect(field.obscureText, isTrue);
        // matchesSemantics defaults differ across the Flutter versions we
        // target (hasFocusAction is 3.24+), so assert the node directly.
        final node = tester.getSemantics(find.byType(FieldRow)).getSemanticsData();
        expect(node.label, 'Access password');
        expect(node.hasAction(SemanticsAction.tap), isTrue);
        expect(node.hasFlag(SemanticsFlag.isTextField), isTrue);
        expect(node.hasFlag(SemanticsFlag.isObscured), isTrue);
        expect(node.hasFlag(SemanticsFlag.hasEnabledState), isTrue);
        expect(node.hasFlag(SemanticsFlag.isEnabled), isTrue);
        handle.dispose();
    });

    testWidgets('FieldRow submits typed values', (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        String? submitted;
        await tester.pumpWidget(wrap(
            FieldRow(
                controller: controller,
                label: 'Code',
                semanticsLabel: 'Session code',
                keyboardType: TextInputType.number,
                onSubmitted: (value) => submitted = value,
            ),
        ));
        await tester.enterText(find.byType(TextField), '342666');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        expect(submitted, '342666');
    });

    testWidgets('PrimaryButton disables when onPressed is null', (tester) async {
        await tester.pumpWidget(wrap(
            const PrimaryButton(label: 'Connect', onPressed: null),
        ));
        final button = tester.widget<FilledButton>(find.byType(FilledButton));
        expect(button.onPressed, isNull);
    });

    testWidgets('PrimaryButton fires when enabled', (tester) async {
        var pressed = 0;
        await tester.pumpWidget(wrap(
            PrimaryButton(label: 'Connect', onPressed: () => pressed++),
        ));
        await tester.tap(find.text('Connect'));
        expect(pressed, 1);
    });

    testWidgets('StatusPill shows ok and error variants', (tester) async {
        final handle = tester.binding.ensureSemantics();
        await tester.pumpWidget(wrap(
            const StatusPill(text: 'Connected', semanticsLabel: 'Connected', ok: true),
        ));
        expect(find.text('Connected'), findsOneWidget);
        expect(
            tester.getSemantics(find.byType(StatusPill)),
            matchesSemantics(label: 'Connected', isLiveRegion: true),
        );
        await tester.pumpWidget(wrap(
            const StatusPill(text: 'Failed', semanticsLabel: 'Failed', ok: false),
        ));
        expect(find.text('Failed'), findsOneWidget);
        expect(
            tester.getSemantics(find.byType(StatusPill)),
            matchesSemantics(label: 'Failed', isLiveRegion: true),
        );
        handle.dispose();
    });

    testWidgets('GlassButton exposes its accessibility label', (tester) async {
        final handle = tester.binding.ensureSemantics();
        await tester.pumpWidget(wrap(
            GlassButton(
                semanticsLabel: 'Keyboard',
                onPressed: () {},
                child: const Icon(Icons.keyboard),
            ),
        ));
        expect(find.bySemanticsLabel('Keyboard'), findsOneWidget);
        handle.dispose();
    });

    testWidgets('GlassButton uses translucent fill and fires', (tester) async {
        var pressed = 0;
        await tester.pumpWidget(wrap(
            GlassButton(
                onPressed: () => pressed++,
                child: const Icon(Icons.keyboard, color: Colors.white),
            ),
            brightness: Brightness.dark,
        ));
        final container = tester.widget<Container>(
            find.descendant(
                of: find.byType(GlassButton),
                matching: find.byType(Container),
            ).first,
        );
        final decoration = container.decoration! as BoxDecoration;
        expect(decoration.color, const Color(0xB81C1C1E));
        expect(decoration.borderRadius, BorderRadius.circular(20));
        await tester.tap(find.byType(GlassButton));
        expect(pressed, 1);
    });

    testWidgets('GlassButton shows ink feedback on touch', (tester) async {
        await tester.pumpWidget(wrap(
            GlassButton(
                onPressed: () {},
                child: const Icon(Icons.keyboard),
            ),
        ));
        expect(
            find.descendant(
                of: find.byType(GlassButton),
                matching: find.byType(InkWell),
            ),
            findsOneWidget,
            reason: 'touch must ripple; a bare GestureDetector gives no feedback',
        );
    });

    testWidgets('StatRow renders tabular figures', (tester) async {
        await tester.pumpWidget(wrap(
            const StatRow(label: 'Submitted', value: '1204'),
        ));
        expect(find.text('Submitted'), findsOneWidget);
        final value = tester.widget<Text>(find.text('1204'));
        expect(value.style?.fontFeatures, isNotNull);
        expect(value.style!.fontFeatures!.any((f) => f.feature == 'tnum'), isTrue);
    });
}
