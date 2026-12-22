import 'dart:async';
import 'dart:typed_data';

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

import 'src/auth/native_auth_client.dart';
import 'src/input/coordinates.dart';
import 'src/input/ime_bridge.dart';
import 'src/input/input_controller.dart';
import 'src/platform/method_secure_store.dart';
import 'src/protocol/media_parser.dart';
import 'src/platform/method_video_channel.dart';
import 'src/session/console_client.dart';
import 'src/session/host_identity_store.dart';
import 'src/session/session_coordinator.dart';
import 'src/session/session_models.dart';
import 'src/ui/connection_page.dart';
import 'src/ui/diagnostics_page.dart';
import 'src/ui/localization.dart';
import 'src/ui/session_page.dart';
import 'src/ui/theme.dart';
import 'src/video/native_video_controller.dart';

void main() {
    final endpoint = Uri.parse(
        const String.fromEnvironment(
            'FUSION_DESK_WEB',
            defaultValue: 'https://127.0.0.1:11433',
        ),
    );
    // Acceptance builds pin the gateway certificate by SHA-256 through a
    // build-time define; operator enrollment stays an explicit input and is
    // never shipped inside the application.
    const certSha256 = String.fromEnvironment('FUSION_DESK_CERT_SHA256');
    if (certSha256.isNotEmpty) {
        HttpOverrides.global = _PinnedOverrides(certSha256.toLowerCase());
    }
    runApp(FusionDeskController(endpoint: endpoint));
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
    const FusionDeskController({required this.endpoint, super.key});

    final Uri endpoint;

    @override
    State<FusionDeskController> createState() => _FusionDeskControllerState();
}

final class _FusionDeskControllerState extends State<FusionDeskController> {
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
                ),
            ),
        );
    }

    @override
    Widget build(BuildContext context) {
        return MaterialApp(
            title: 'Fusion Desk',
            theme: fusionTheme(Brightness.light),
            darkTheme: fusionTheme(Brightness.dark),
            themeMode: ThemeMode.system,
            locale: _locale == UiLocale.zh ? const Locale('zh') : const Locale('en'),
            home: ConnectionPage(
                strings: UiStrings(_locale),
                coordinator: _coordinator,
                endpoint: widget.endpoint,
                onLogin: (password) => _auth.login(password),
                onHostKeyRecovery: () {
                    unawaited(_coordinator.logout());
                },
                onConnected: (state) => _onConnected(state, context),
            ),
        );
    }
}
