import 'dart:async';

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'src/auth/native_auth_client.dart';
import 'src/auth/native_auth_models.dart';
import 'src/input/coordinates.dart';
import 'src/input/ime_bridge.dart';
import 'src/input/input_controller.dart';
import 'src/platform/method_secure_store.dart';
import 'src/protocol/media_parser.dart';
import 'src/platform/method_video_channel.dart';
import 'src/session/connection_settings.dart';
import 'src/session/console_client.dart';
import 'src/session/host_identity_store.dart';
import 'src/session/import_payload.dart';
import 'src/session/session_coordinator.dart';
import 'src/session/session_models.dart';
import 'src/ui/connection_page.dart';
import 'src/ui/diagnostics_page.dart';
import 'src/ui/localization.dart';
import 'src/ui/scan_page.dart';
import 'src/ui/session_page.dart';
import 'src/ui/settings_page.dart';
import 'src/ui/theme.dart';
import 'src/video/native_video_controller.dart';

void main() async {
    WidgetsFlutterBinding.ensureInitialized();
    final settingsStore = ConnectionSettingsStore(MethodSecureStore());
    final settings = await settingsStore.load();
    final fallback = Uri.parse(
        const String.fromEnvironment(
            'FUSION_DESK_WEB',
            defaultValue: 'https://127.0.0.1:11433',
        ),
    );
    // The pinned certificate comes from operator enrollment stored on the
    // device; the build-time define is only an acceptance-build fallback.
    const certDefine = String.fromEnvironment('FUSION_DESK_CERT_SHA256');
    final certSha256 = settings.certSha256.isNotEmpty
        ? settings.certSha256
        : certDefine.toLowerCase();
    if (certSha256.isNotEmpty) {
        HttpOverrides.global = _PinnedOverrides(certSha256);
    }
    runApp(FusionDeskController(
        endpoint: settings.endpoint ?? fallback,
        settingsStore: settingsStore,
        initialSettings: settings,
    ));
}

class _PinnedOverrides extends HttpOverrides {
    _PinnedOverrides(this.expected);

    final String expected;

    @override
    HttpClient createHttpClient(SecurityContext? context) {
        final client = super.createHttpClient(context);
        client.badCertificateCallback = (cert, host, port) {
            final digest = sha256.convert(cert.der).toString();
            return digest == expected;
        };
        return client;
    }
}

final class FusionDeskController extends StatefulWidget {
    const FusionDeskController({
        required this.endpoint,
        required this.settingsStore,
        this.initialSettings,
        super.key,
    });

    final Uri endpoint;
    final ConnectionSettingsStore settingsStore;
    final ConnectionSettings? initialSettings;

    @override
    State<FusionDeskController> createState() => _FusionDeskControllerState();
}

final class _FusionDeskControllerState extends State<FusionDeskController> {
    late ConnectionSettings _settings = widget.initialSettings ??
        const ConnectionSettings(
            endpoint: null,
            certSha256: '',
            defaultCode: '',
            defaultPairing: '',
        );
    late final NativeAuthClient _auth = NativeAuthClient(
        endpoint: widget.endpoint,
        httpClient: http.Client(),
        secureStore: MethodSecureStore(),
    );
    late final HostIdentityStore _identity = HostIdentityStore(MethodSecureStore());
    late final SessionCoordinator _coordinator = SessionCoordinator(
        linkFactory: () async => ConsoleClientLink(ConsoleClient()),
        identity: _identity,
    );
    late final ImeBridge _ime = ImeBridge();
    late final InputController _input = InputController(
        mapper: ViewportMapper(videoWidth: 1920, videoHeight: 1080),
        ime: _ime,
    );
    late final NativeVideoController _video = NativeVideoController(
        channel: MethodVideoChannel(
            onFormatChange: (size) {
                _input.updateVideoSize(size.width, size.height);
            },
        ),
        onDiagnostic: (message) {
            debugPrint('video: $message');
        },
    );
    final UiLocale _locale = UiLocale.en;
    Size? _decodedSize;
    StreamSubscription<Uint8List>? _mediaSub;
    bool _fullscreen = false;

    @override
    void initState() {
        super.initState();
        _mediaSub = _coordinator.media.listen(_onMedia);
    }

    @override
    void dispose() {
        unawaited(_mediaSub?.cancel());
        _mediaSub = null;
        unawaited(_coordinator.dispose());
        unawaited(_video.dispose());
        super.dispose();
    }

    void _onMedia(Uint8List bytes) {
        final packet = parseConsoleBinary(bytes);
        if (packet is! VideoMediaPacket) {
            return;
        }
        final header = packet.header;
        if (header == null) {
            return;
        }
        if (header.codec != VideoCodec.h264 && header.codec != VideoCodec.h265) {
            debugPrint('video: unsupported codec ${header.codec.name}');
            return;
        }
        unawaited(_ensureDecoder(header));
        unawaited(
            _video.submit(
                sequence: packet.sequence,
                captureUs: header.captureTimestampMicros,
                annexB: header.payload,
                generation: _coordinator.generation,
                stream: packet.stream,
            ),
        );
    }

    Future<void> _ensureDecoder(VideoHeader header) async {
        final size = Size(header.width.toDouble(), header.height.toDouble());
        final config = H264Config(
            width: header.width,
            height: header.height,
            codec: header.codec,
        );
        final known = _decodedSize;
        if (known == null) {
            _decodedSize = size;
            await _video.prepare(size);
            await _video.start(config);
            return;
        }
        if (known != size) {
            _decodedSize = size;
            await _video.resize(size);
        }
    }

    Future<AuthSession> _onLogin(String password) async {
        // Apply a saved endpoint change at login time; the pin override for
        // a new fingerprint takes effect on the next launch.
        _settings = await widget.settingsStore.load();
        _auth.endpoint = _settings.endpoint ?? widget.endpoint;
        return _auth.login(password);
    }

    Future<String?> _verifyFingerprint() async {
        // Read the peer certificate from an independent TLS handshake that
        // never bypasses the global pin.
        final endpoint = _settings.endpoint ?? widget.endpoint;
        HttpClient? client;
        try {
            client = HttpClient();
            final request = await client.getUrl(endpoint);
            final response = await request.close();
            final cert = response.certificate;
            await response.drain<void>();
            if (cert == null) {
                return null;
            }
            return sha256.convert(cert.der).toString();
        } on Exception catch (error) {
            debugPrint('settings: fingerprint probe failed $error');
            return null;
        } finally {
            client?.close(force: true);
        }
    }

    Future<void> _openSettings(BuildContext context) async {
        await Navigator.of(context).push(
            MaterialPageRoute<void>(
                builder: (pageContext) => SettingsPage(
                    store: widget.settingsStore,
                    strings: UiStrings(_locale),
                    onVerifyFingerprint: _verifyFingerprint,
                ),
            ),
        );
        final settings = await widget.settingsStore.load();
        if (mounted) {
            setState(() {
                _settings = settings;
            });
        }
    }

    void _onConnected(SessionConnected state, BuildContext context) {
        Navigator.of(context).push(
            MaterialPageRoute<void>(
                builder: (pageContext) => SessionPage(
                    strings: UiStrings(_locale),
                    coordinator: _coordinator,
                    input: _input,
                    ime: _ime,
                    textureId: _video.statistics.textureId,
                    readStatistics: () => _video.statistics,
                    onInputEvents: (events) {},
                    onDisconnect: () {
                        unawaited(_coordinator.disconnect());
                        Navigator.of(pageContext).maybePop();
                    },
                    onLogout: () {
                        unawaited(_coordinator.logout());
                        Navigator.of(pageContext).popUntil((route) => route.isFirst);
                    },
                    onOpenDiagnostics: () {
                        Navigator.of(pageContext).push(
                            MaterialPageRoute<void>(
                                builder: (builderContext) => DiagnosticsPage(
                                    strings: UiStrings(_locale),
                                    coordinator: _coordinator,
                                    readStatistics: () => _video.statistics,
                                ),
                            ),
                        );
                    },
                    onToggleFullscreen: () {
                        if (_fullscreen) {
                            SystemChrome.setEnabledSystemUIMode(
                                SystemUiMode.edgeToEdge,
                            );
                        } else {
                            SystemChrome.setEnabledSystemUIMode(
                                SystemUiMode.immersiveSticky,
                            );
                        }
                        _fullscreen = !_fullscreen;
                    },
                ),
            ),
        );
    }

    Future<void> _applyImport(ImportPayload payload) async {
        final merged = ConnectionSettings(
            endpoint: payload.endpoint,
            certSha256: payload.certSha256,
            defaultCode: payload.code,
            defaultPairing: _settings.defaultPairing,
        );
        await widget.settingsStore.save(merged);
        HttpOverrides.global = _PinnedOverrides(payload.certSha256);
        _auth.endpoint = payload.endpoint;
        if (mounted) {
            setState(() => _settings = merged);
        }
        debugPrint('import: applied endpoint ${payload.endpoint.host}');
    }

    Future<void> _importText(String text) async {
        // Throws FormatException for the page to surface; only a valid payload
        // mutates stored settings or the certificate pin.
        final payload = parseImportPayload(text);
        await _applyImport(payload);
    }

    Future<void> _scanQr(BuildContext context) async {
        final imported = await Navigator.of(context).push<bool>(
            MaterialPageRoute<bool>(
                builder: (pageContext) => ScanPage(
                    strings: UiStrings(_locale),
                    onPayload: (payload) {
                        unawaited(_applyImport(payload));
                        Navigator.of(pageContext).pop(true);
                    },
                ),
            ),
        );
        if (imported == true && mounted) {
            setState(() {});
        }
    }

    @override
    Widget build(BuildContext context) {
        return MaterialApp(
            title: 'Fusion Desk',
            theme: fusionTheme(Brightness.light),
            darkTheme: fusionTheme(Brightness.dark),
            themeMode: ThemeMode.system,
            locale: _locale == UiLocale.zh ? const Locale('zh') : const Locale('en'),
            home: Builder(
                builder: (context) => ConnectionPage(
                    strings: UiStrings(_locale),
                    coordinator: _coordinator,
                    endpoint: _settings.endpoint ?? widget.endpoint,
                    settings: _settings,
                    onLogin: _onLogin,
                    onHostKeyRecovery: () {
                        unawaited(_coordinator.logout());
                    },
                    onConnected: (state) => _onConnected(state, context),
                    onOpenSettings: () => _openSettings(context),
                    onScanQr: () => _scanQr(context),
                    onImportText: _importText,
                ),
            ),
        );
    }
}
