import 'dart:async';

import 'package:flutter/material.dart';

import '../session/session_coordinator.dart';
import '../session/session_models.dart';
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
    _messages.addAll(widget.coordinator.linkHistory);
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
    final target = widget.coordinator.streamQuality;
    final status = switch (stats.status) {
      DecoderStatus.idle => 'idle',
      DecoderStatus.hardware => 'hardware',
      DecoderStatus.software => 'software',
      DecoderStatus.failed => 'failed',
    };
    final safety = switch (widget.coordinator.currentState) {
      SessionConnected(:final info) => info.safety,
      _ => '',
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
          padding: const EdgeInsets.symmetric(vertical: 16),
          children: [
            GroupedCard(
              title: strings.statusLabel,
              children: [
                if (safety.isNotEmpty)
                  StatRow(
                    key: const Key('diagnostics.safety'),
                    label: strings.safetyCodeLabel,
                    value: safety,
                  ),
                StatRow(label: strings.statusLabel, value: status),
                if (widget.coordinator.monitoringLink) ...[
                  StatRow(
                    label: strings.consoleRoundTrip,
                    value: switch (widget.coordinator.roundTripMs) {
                      final int ms => '$ms ms',
                      null => '—',
                    },
                  ),
                  StatRow(
                    label: strings.videoTarget,
                    value:
                        '${target.maxShort == 0 ? 'Native' : '${target.maxShort}p'} · '
                        '${target.fps} fps · ${target.bitrateKbps} kbps',
                  ),
                ],
                StatRow(label: strings.framesLabel, value: '${stats.decoded}'),
                StatRow(label: strings.failuresLabel, value: '${stats.decodeFailures}'),
                StatRow(label: strings.keyframeRequestsLabel, value: '${stats.keyframeRequests}'),
                StatRow(label: strings.droppedLabel, value: '${stats.droppedByQueue}'),
              ],
            ),
            const SizedBox(height: 24),
            GroupedCard(
              title: strings.diagnosticsLog,
              children: [
                if (_messages.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(strings.statusLabel, style: Theme.of(context).textTheme.bodySmall),
                  )
                else
                  for (final message in _messages.reversed)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      child: Text(message, style: Theme.of(context).textTheme.bodySmall),
                    ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
