import 'package:flutter/material.dart';

import 'theme.dart';

final class GroupedCard extends StatelessWidget {
    const GroupedCard({
        required this.children,
        this.title,
        this.footer,
        this.cardKey,
        super.key,
    });

    final String? title;
    final String? footer;
    final List<Widget> children;
    final Key? cardKey;

    @override
    Widget build(BuildContext context) {
        final brightness = Theme.of(context).brightness;
        final separated = <Widget>[];
        for (var i = 0; i < children.length; i++) {
            if (i > 0) {
                separated.add(Container(
                    height: 0.5,
                    margin: const EdgeInsets.only(left: 16),
                    color: FusionColors.separator(brightness),
                ));
            }
            separated.add(children[i]);
        }
        return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
                if (title != null)
                    Padding(
                        padding: const EdgeInsets.only(left: 16, bottom: 8),
                        child: Text(
                            title!.toUpperCase(),
                            style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ),
                Container(
                    key: cardKey,
                    margin: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                        color: FusionColors.card(brightness),
                        borderRadius: BorderRadius.circular(10),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: separated,
                    ),
                ),
                if (footer != null)
                    Padding(
                        padding: const EdgeInsets.only(left: 16, top: 8),
                        child: Text(
                            footer!,
                            style: Theme.of(context).textTheme.labelSmall,
                        ),
                    ),
            ],
        );
    }
}

final class SettingsRow extends StatelessWidget {
    const SettingsRow({
        required this.label,
        this.trailing,
        this.leading,
        this.onTap,
        this.rowKey,
        super.key,
    });

    final String label;
    final Widget? trailing;
    final Widget? leading;
    final VoidCallback? onTap;
    final Key? rowKey;

    @override
    Widget build(BuildContext context) {
        final theme = Theme.of(context);
        final content = ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                    children: [
                        if (leading != null) ...[
                            leading!,
                            const SizedBox(width: 12),
                        ],
                        Expanded(
                            child: Text(label, style: theme.textTheme.bodyLarge),
                        ),
                        if (trailing != null)
                            Flexible(
                                child: DefaultTextStyle(
                                    style: theme.textTheme.bodyMedium!.copyWith(
                                        color: FusionColors.secondaryLabel(theme.brightness),
                                    ),
                                    child: trailing!,
                                ),
                            ),
                        if (onTap != null)
                            Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: Icon(
                                    Icons.chevron_right,
                                    size: 20,
                                    color: FusionColors.secondaryLabel(theme.brightness),
                                ),
                            ),
                    ],
                ),
            ),
        );
        if (onTap == null) {
            return KeyedSubtree(key: rowKey, child: content);
        }
        return InkWell(
            key: rowKey,
            onTap: onTap,
            child: content,
        );
    }
}

final class FieldRow extends StatelessWidget {
    const FieldRow({
        required this.controller,
        required this.label,
        required this.semanticsLabel,
        this.obscure = false,
        this.keyboardType,
        this.onSubmitted,
        this.fieldKey,
        this.autofillHints,
        super.key,
    });

    final TextEditingController controller;
    final String label;
    final String semanticsLabel;
    final bool obscure;
    final TextInputType? keyboardType;
    final void Function(String)? onSubmitted;
    final Key? fieldKey;
    final List<String>? autofillHints;

    @override
    Widget build(BuildContext context) {
        final theme = Theme.of(context);
        return Semantics(
            label: semanticsLabel,
            container: true,
            child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                        children: [
                            SizedBox(
                                width: 104,
                                child: ExcludeSemantics(
                                    child: Text(label, style: theme.textTheme.bodyLarge),
                                ),
                            ),
                            Expanded(
                                child: TextField(
                                    key: fieldKey,
                                    controller: controller,
                                    obscureText: obscure,
                                    autocorrect: !obscure,
                                    enableSuggestions: !obscure,
                                    keyboardType: keyboardType,
                                    autofillHints: autofillHints,
                                    onSubmitted: onSubmitted,
                                    style: theme.textTheme.bodyLarge,
                                    decoration: InputDecoration(
                                        border: InputBorder.none,
                                        isDense: true,
                                        hintText: semanticsLabel,
                                        hintStyle: theme.textTheme.bodyLarge?.copyWith(
                                            color: FusionColors.secondaryLabel(
                                                theme.brightness,
                                            ),
                                        ),
                                    ),
                                ),
                            ),
                        ],
                    ),
                ),
            ),
        );
    }
}

final class StatusPill extends StatelessWidget {
    const StatusPill({
        required this.text,
        required this.semanticsLabel,
        this.ok = true,
        super.key,
    });

    final String text;
    final String semanticsLabel;
    final bool ok;

    @override
    Widget build(BuildContext context) {
        final brightness = Theme.of(context).brightness;
        final color = ok
            ? FusionColors.success(brightness)
            : FusionColors.destructive(brightness);
        return Semantics(
            label: semanticsLabel,
            container: true,
            liveRegion: true,
            child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                    color: color.withOpacity( 0.12),
                    borderRadius: BorderRadius.circular(10),
                ),
                child: ExcludeSemantics(
                    child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                            Icon(
                                ok ? Icons.check_circle : Icons.error,
                                size: 16,
                                color: color,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                                child: Text(
                                    text,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(color: color),
                                ),
                            ),
                        ],
                    ),
                ),
            ),
        );
    }
}

final class PrimaryButton extends StatelessWidget {
    const PrimaryButton({
        required this.label,
        required this.onPressed,
        this.buttonKey,
        this.busy = false,
        this.progressKey,
        super.key,
    });

    final String label;
    final VoidCallback? onPressed;
    final Key? buttonKey;
    final bool busy;
    final Key? progressKey;

    @override
    Widget build(BuildContext context) {
        return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: FilledButton(
                key: buttonKey,
                onPressed: busy ? null : onPressed,
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                ),
                child: busy
                    ? SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                              key: progressKey,
                              strokeWidth: 2.4,
                              color: Theme.of(context).colorScheme.onPrimary,
                          ),
                      )
                    : Text(
                          label,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                      ),
            ),
        );
    }
}

final class GlassButton extends StatelessWidget {
    const GlassButton({
        required this.child,
        required this.onPressed,
        this.buttonKey,
        this.semanticsLabel,
        super.key,
    });

    final Widget child;
    final VoidCallback onPressed;
    final Key? buttonKey;
    final String? semanticsLabel;

    @override
    Widget build(BuildContext context) {
        final brightness = Theme.of(context).brightness;
        final radius = BorderRadius.circular(20);
        return Semantics(
            label: semanticsLabel,
            button: true,
            child: Container(
                key: buttonKey,
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                    color: FusionColors.glassFill(brightness),
                    borderRadius: radius,
                    border: Border.all(
                        color: FusionColors.separator(brightness),
                        width: 0.5,
                    ),
                ),
                child: Material(
                    color: Colors.transparent,
                    borderRadius: radius,
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                        borderRadius: radius,
                        onTap: onPressed,
                        child: Center(child: child),
                    ),
                ),
            ),
        );
    }
}

final class StatRow extends StatelessWidget {
    const StatRow({
        required this.label,
        required this.value,
        super.key,
    });

    final String label;
    final String value;

    @override
    Widget build(BuildContext context) {
        final theme = Theme.of(context);
        return ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                    children: [
                        Expanded(
                            child: Text(label, style: theme.textTheme.bodyLarge),
                        ),
                        Text(
                            value,
                            style: theme.textTheme.bodyLarge?.copyWith(
                                fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                        ),
                    ],
                ),
            ),
        );
    }
}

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
        // CardTheme differs across Flutter versions we target (3.22 ohos /
        // 3.50), so card chrome is applied inline to keep one source of truth.
        return Card(
            key: cardKey,
            elevation: 0,
            color: Theme.of(context).cardColor,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
            ),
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
