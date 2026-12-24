import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../session/import_payload.dart';
import '../platform/system_scan_client.dart';
import 'components.dart';
import 'localization.dart';
import 'theme.dart';

/// One-tap QR import. The camera starts only after the platform permission
/// grant; a denied grant shows a manual-entry fallback. Detections are parsed
/// with [parseImportPayload]; the first valid payload wins and is delivered
/// through [onPayload]. Tests inject [permissionGranted] and [barcodeStream]
/// so no real camera is required.
final class ScanPage extends StatefulWidget {
    const ScanPage({
        required this.strings,
        required this.onPayload,
        this.permissionGranted,
        this.barcodeStream,
        this.initialScannerError,
        this.cameraSupported,
        this.systemScanner,
        super.key,
    });

    final UiStrings strings;
    final void Function(ImportPayload payload) onPayload;
    final Future<bool> Function()? permissionGranted;
    final Stream<String>? barcodeStream;
    // Test seam: seeds the production scanner-error path so denial rendering
    // is exercised without a real camera. Production leaves this null.
    final MobileScannerErrorCode? initialScannerError;
    // Test seam: forces the no-camera fallback. Production derives it from
    // the platform (the mobile_scanner plugin has no OHOS implementation).
    final bool? cameraSupported;
    // Test seam and OHOS production path: launches the platform's system
    // scanner (Scan Kit on OHOS) and resolves with the scanned string, or
    // null when the user cancels. Null in production on camera platforms.
    final Future<String?> Function()? systemScanner;

    @override
    State<ScanPage> createState() => _ScanPageState();
}

final class _ScanPageState extends State<ScanPage> {
    MobileScannerController? _controller;
    StreamSubscription<String>? _sub;
    bool _granted = false;
    bool _denied = false;
    bool _unsupported = false;
    bool _systemScan = false;
    bool _scanning = false;
    // Resolved scan entry: injected seam in tests, the Scan Kit bridge in
    // production on OHOS, and null where no system scanner exists.
    late final Future<String?> Function()? _scanOnce;
    bool _resolved = false;
    String? _error;

    bool get _injected => widget.barcodeStream != null;

    @override
    void initState() {
        super.initState();
        if (widget.initialScannerError != null) {
            _denied = true;
            _granted = true;
            _resolved = false;
            return;
        }
        final supported = widget.cameraSupported ??
            Platform.operatingSystem != 'ohos';
        _scanOnce = widget.systemScanner ??
            (Platform.operatingSystem == 'ohos'
                ? SystemScanClient().scanOnce
                : null);
        if (!supported) {
            if (_scanOnce != null) {
                // OHOS path: the plugin has no OHOS build, but the platform
                // ships a system scanner (Scan Kit) reachable over a
                // platform channel. Launch it immediately - entering the
                // scan page IS the intent to scan. Cancel lands back here
                // with the retry button.
                debugPrint('scan: launching the system scanner on this platform');
                _granted = true;
                _systemScan = true;
                _scanning = true;
                unawaited(_runSystemScan());
                return;
            }
            // No system scanner either: go straight to the manual fallback
            // (same view as a denied camera grant).
            debugPrint('scan: camera scanning unsupported on this platform, '
                'using manual import fallback');
            _denied = true;
            _granted = true;
            _unsupported = true;
            return;
        }
        unawaited(_requestPermission());
    }

    void _onScannerError(MobileScannerException error) {
        // A denied camera grant surfaces here on the real device. Show the
        // same manual-entry fallback as the explicit permission probe.
        debugPrint('scan: scanner error ${error.errorCode}');
        if (!mounted) {
            return;
        }
        setState(() => _denied = true);
    }

    Future<void> _requestPermission() async {
        final probe = widget.permissionGranted;
        var granted = true;
        if (probe != null) {
            try {
                granted = await probe();
            } on Exception catch (error) {
                debugPrint('scan: permission probe failed $error');
                granted = false;
            }
        }
        if (!mounted) {
            return;
        }
        if (!granted) {
            setState(() => _denied = true);
            return;
        }
        setState(() => _granted = true);
        if (_injected) {
            _sub = widget.barcodeStream!.listen(_onRaw);
        }
    }

    void _onRaw(String raw) {
        if (_resolved) {
            return;
        }
        try {
            final payload = parseImportPayload(raw);
            _resolved = true;
            widget.onPayload(payload);
        } on FormatException {
            if (!mounted) {
                return;
            }
            setState(() => _error = widget.strings.importInvalid);
        }
    }

    void _onCapture(BarcodeCapture capture) {
        for (final barcode in capture.barcodes) {
            final raw = barcode.rawValue;
            if (raw != null) {
                _onRaw(raw);
                return;
            }
        }
    }

    @override
    void dispose() {
        unawaited(_sub?.cancel());
        _sub = null;
        _controller?.dispose();
        _controller = null;
        super.dispose();
    }

    @override
    Widget build(BuildContext context) {
        final strings = widget.strings;
        final brightness = Theme.of(context).brightness;
        return Scaffold(
            backgroundColor: FusionColors.background(brightness),
            appBar: AppBar(title: Text(strings.scanTitle)),
            body: SafeArea(
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: _denied
                        ? _deniedView()
                        : (_systemScan ? _systemScanView() : _scannerView()),
                ),
            ),
        );
    }

    Widget _deniedView() {
        final strings = widget.strings;
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
                StatusBanner(
                    text: _unsupported
                        ? strings.scanUnsupported
                        : strings.scanPermissionDenied,
                    semanticsLabel: _unsupported
                        ? strings.scanUnsupported
                        : strings.scanPermissionDenied,
                    error: true,
                ),
                const SizedBox(height: 24),
                PrimaryButton(
                    buttonKey: const Key('scan.manual'),
                    label: strings.scanManual,
                    onPressed: () => Navigator.of(context).maybePop(),
                ),
            ],
        );
    }

    Future<void> _startSystemScan() async {
        final scan = _scanOnce;
        if (scan == null || _scanning) {
            return;
        }
        setState(() => _scanning = true);
        await _runSystemScan();
    }

    /// Shared body for the auto-launch (initState, no initial setState)
    /// and the retry button. Assumes _scanning is already true.
    Future<void> _runSystemScan() async {
        final scan = _scanOnce;
        if (scan == null) {
            return;
        }
        try {
            final raw = await scan();
            if (!mounted) {
                return;
            }
            if (raw != null) {
                _onRaw(raw);
                return;
            }
            // Cancel: leave the page instead of stranding the user on a
            // retry screen. If there is nothing to pop back to, stay
            // usable with the retry button.
            if (mounted) {
                setState(() => _scanning = false);
                unawaited(Navigator.of(context).maybePop());
            }
        } catch (error) {
            debugPrint('scan: system scanner failed $error');
            if (!mounted) {
                return;
            }
            setState(() {
                _scanning = false;
                _systemScan = false;
                _denied = true;
            });
            return;
        }
        if (mounted) {
            setState(() => _scanning = false);
        }
    }

    Widget _systemScanView() {
        final strings = widget.strings;
        if (_scanning) {
            // Clean waiting state: the system scanner window is opening.
            // No banner, no button - nothing to flash before it covers us.
            return Center(
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 16),
                        Text(strings.scanWaiting),
                    ],
                ),
            );
        }
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
                StatusBanner(
                    text: strings.scanUnsupported,
                    semanticsLabel: strings.scanUnsupported,
                    error: false,
                ),
                const SizedBox(height: 24),
                PrimaryButton(
                    buttonKey: const Key('scan.system'),
                    label: strings.scanSystemButton,
                    onPressed: _startSystemScan,
                ),
            ],
        );
    }

    Widget _scannerView() {
        final strings = widget.strings;
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
                if (!_granted)
                    const Expanded(
                        child: Center(child: CircularProgressIndicator()),
                    )
                else if (_injected)
                    const Expanded(child: SizedBox.shrink())
                else
                    Expanded(
                        child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: MobileScanner(
                                controller: _controller ??= MobileScannerController(),
                                onDetect: _onCapture,
                                onDetectError: (error, stack) {
                                    if (error is MobileScannerException) {
                                        _onScannerError(error);
                                    } else {
                                        debugPrint('scan: detect error $error');
                                    }
                                },
                                errorBuilder: (context, error, child) {
                                    // Defer the state flip until after this
                                    // build completes.
                                    WidgetsBinding.instance.addPostFrameCallback(
                                        (_) => _onScannerError(error),
                                    );
                                    return Center(
                                        child: Text(strings.scanPermissionDenied),
                                    );
                                },
                            ),
                        ),
                    ),
                if (_error != null)
                    Padding(
                        key: const Key('scan.error'),
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                            _error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                            ),
                        ),
                    ),
                const SizedBox(height: 12),
                Text(
                    strings.scanTitle,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium,
                ),
            ],
        );
    }
}
