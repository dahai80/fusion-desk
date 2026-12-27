import 'package:flutter/material.dart';

import 'localization.dart';

// This must be a sibling of the remote pointer listener. Menu touches must
// never move the Mac caret or collapse its selection.
class SessionEditMenu extends StatelessWidget {
  const SessionEditMenu({
    required this.anchor,
    required this.insets,
    required this.strings,
    required this.onSelectWord,
    required this.onCopy,
    required this.onPaste,
    super.key,
  });

  final Offset anchor;
  final EdgeInsets insets;
  final UiStrings strings;
  final VoidCallback onSelectWord;
  final VoidCallback? onCopy;
  final VoidCallback onPaste;

  @override
  Widget build(BuildContext context) {
    Widget action(String id, String label, VoidCallback onTap) {
      return Flexible(
        child: Semantics(
          button: true,
          child: InkWell(
            key: Key('selection.$id'),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 76, minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Center(
                  widthFactor: 1,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        )),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: insets,
      child: LayoutBuilder(builder: (context, constraints) {
        final p = anchor - insets.topLeft;
        const height = 44.0;
        if (constraints.maxHeight < height || constraints.maxWidth < 76) {
          return const SizedBox.shrink();
        }
        final below = (p.dy + 18).clamp(0.0, constraints.maxHeight - height);
        return CustomSingleChildLayout(
          delegate: TextSelectionToolbarLayoutDelegate(
            anchorAbove: Offset(p.dx, (p.dy - 18).clamp(0.0, constraints.maxHeight)),
            anchorBelow: Offset(p.dx, below),
          ),
          child: Material(
            color: const Color(0xf226262a),
            borderRadius: BorderRadius.circular(13),
            clipBehavior: Clip.antiAlias,
            elevation: 6,
            child: SizedBox(
              height: height,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (onCopy != null)
                  action('copy', strings.selectionCopy, onCopy!)
                else
                  action('word', strings.selectWord, onSelectWord),
                const VerticalDivider(width: 1, indent: 10, endIndent: 10, color: Colors.white24),
                action('paste', strings.selectionPaste, onPaste),
              ]),
            ),
          ),
        );
      }),
    );
  }
}
