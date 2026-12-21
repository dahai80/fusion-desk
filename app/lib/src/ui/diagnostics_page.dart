import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../session/session_coordinator.dart';
import '../video/video_statistics.dart';
import 'components.dart';
import 'localization.dart';

/// Sanitized diagnostics: decoder counters and the coordinator's diagnostic
/// stream. Never shows frame content, typed text, or credentials.
final class DiagnosticsPage extends StatefulWidget {
    const DiagnosticsPage({
        required this.strings,
        required this.coordinator,
        required this.readStatistics,
        super.key,
    });

    final UiStrings strings;
    final SessionCoordinator coordinator;
    final VideoStatistics Function() readStatistics;

    @override
    State<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

final class _DiagnosticsPageState extends State<DiagnosticsPage> {
    final List<String> _messages = <String>[];
    StreamSubscription<String>? _subscription;

    @override
    void initState() {
        super.initState();
        _subscription = widget.coordinator.diagnostics.listen((message) {
            if (!mounted) {
                return;
            }
            setState(() {
                _messages.add(message);
                if (_messages.length > 50) {
                    _messages.removeRange(0, _messages.length - 50);
                }
            });
        });
    }

    @override
    void dispose() {
        unawaited(_subscription?.cancel());
        super.dispose();
    }

    @override
    Widget build(BuildContext context) {
        final strings = widget.strings;
        final stats = widget.readStatistics();
        final status = switch (stats.status) {
            DecoderStatus.idle => 'idle',
            DecoderStatus.hardware => 'hardware',
            DecoderStatus.software => 'software',
            DecoderStatus.failed => 'failed',
        };
        return Scaffold(
            appBar: AppBar(
                title: Text(strings.diagnostics),
                actions: [
                    IconButton(
                        key: const Key('diagnostics.close'),
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.close),
                    ),
                ],
            ),
            body: SafeArea(
                child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                        InfoCard(
                            title: strings.statusLabel,
                            children: [
                                Text('${strings.statusLabel}: $status'),
                                Text('${strings.framesLabel}: ${stats.decoded}'),
                                Text('${strings.failuresLabel}: ${stats.decodeFailures}'),
                                Text('${strings.keyframeRequestsLabel}: ${stats.keyframeRequests}'),
                                Text('${strings.droppedLabel}: ${stats.droppedByQueue}'),
                            ],
                        ),
                        const SizedBox(height: 12),
                        InfoCard(
                            title: strings.diagnostics,
                            children: [
                                if (_messages.isEmpty) Text(strings.statusLabel),
                                for (final message in _messages)
                                    Text(message, style: Theme.of(context).textTheme.bodySmall),
                            ],
                        ),
                    ],
                ),
            ),
        );
    }
}
