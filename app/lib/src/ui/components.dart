import 'package:material_ui/material_ui.dart';

/// Prominent status banner used for reconnect, failure, and recovery states.
/// Always carries an explicit semantics label for screen readers.
final class StatusBanner extends StatelessWidget {
    const StatusBanner({
        required this.text,
        required this.semanticsLabel,
        this.error = false,
        this.action,
        this.actionKey,
        super.key,
    });

    final String text;
    final String semanticsLabel;
    final bool error;
    final String? action;
    final Key? actionKey;

    @override
    Widget build(BuildContext context) {
        final scheme = Theme.of(context).colorScheme;
        final background = error ? scheme.errorContainer : scheme.secondaryContainer;
        final foreground = error ? scheme.onErrorContainer : scheme.onSecondaryContainer;
        return Semantics(
            label: semanticsLabel,
            liveRegion: true,
            child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: background,
                    borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                    children: [
                        Expanded(child: Text(text, style: TextStyle(color: foreground))),
                        if (action != null)
                            TextButton(
                                key: actionKey,
                                onPressed: () {},
                                child: Text(action!),
                            ),
                    ],
                ),
            ),
        );
    }
}

/// A labeled text field with an accessibility label.
final class LabeledField extends StatelessWidget {
    const LabeledField({
        required this.controller,
        required this.label,
        required this.semanticsLabel,
        this.obscure = false,
        this.onSubmitted,
        super.key,
    });

    final TextEditingController controller;
    final String label;
    final String semanticsLabel;
    final bool obscure;
    final void Function(String)? onSubmitted;

    @override
    Widget build(BuildContext context) {
        return Semantics(
            label: semanticsLabel,
            child: TextField(
                controller: controller,
                obscureText: obscure,
                decoration: InputDecoration(labelText: label),
                onSubmitted: onSubmitted,
            ),
        );
    }
}

/// Information card used for endpoint/trust and safety-code display.
final class InfoCard extends StatelessWidget {
    const InfoCard({
        required this.title,
        required this.children,
        this.cardKey,
        super.key,
    });

    final String title;
    final List<Widget> children;
    final Key? cardKey;

    @override
    Widget build(BuildContext context) {
        return Card(
            key: cardKey,
            child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                        Text(
                            title,
                            style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        ...children,
                    ],
                ),
            ),
        );
    }
}
