import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

import 'src/auth/native_auth_client.dart';
import 'src/input/coordinates.dart';
import 'src/input/ime_bridge.dart';
import 'src/input/input_controller.dart';
import 'src/platform/secure_store.dart';
import 'src/platform/video_channel.dart';
import 'src/session/console_client.dart';
import 'src/session/host_identity_store.dart';
import 'src/session/session_coordinator.dart';
import 'src/session/session_models.dart';
import 'src/ui/connection_page.dart';
import 'src/ui/diagnostics_page.dart';
import 'src/ui/localization.dart';
import 'src/ui/session_page.dart';
import 'src/ui/theme.dart';
import 'src/video/frame_queue.dart';
import 'src/video/native_video_controller.dart';
import 'src/video/video_statistics.dart';

/// In-memory SecureStore fallback used until the platform keystores are
/// wired by the native embedders. Nothing is persisted between runs.
final class EphemeralSecureStore implements SecureStore {
    final _values = <String, String>{};

    @override
    Future<String?> read(String key) async => _values[key];

    @override
    Future<void> write(String key, String value) async {
        _values[key] = value;
    }

    @override
    Future<void> delete(String key) async {
        _values.remove(key);
    }
}

/// Placeholder channel used until the native embedders ship: reports no
/// texture and no decoder, so the session view shows its placeholder
/// instead of pretending video works.
final class StubVideoChannel implements VideoChannel {
    @override
    int? createTexture() {
        return null;
    }

    @override
    DecoderStatus start(H264Config config) {
        return DecoderStatus.idle;
    }

    @override
    bool decode(VideoFrame frame) {
        return false;
    }

    @override
    void destroyTexture(int textureId) {}

    @override
    void dispose() {}
}

void main() {
    final endpoint = Uri.parse(
        const String.fromEnvironment(
            'FUSION_DESK_WEB',
            defaultValue: 'https://127.0.0.1:11433',
        ),
    );
    runApp(FusionDeskController(endpoint: endpoint));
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
        secureStore: EphemeralSecureStore(),
    );
    late final HostIdentityStore _identity = HostIdentityStore(EphemeralSecureStore());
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
        channel: StubVideoChannel(),
        onDiagnostic: (message) {
            debugPrint('video: $message');
        },
    );
    final UiLocale _locale = UiLocale.en;

    @override
    void dispose() {
        _coordinator.dispose();
        _video.dispose();
        super.dispose();
    }

    void _onConnected(SessionConnected state, BuildContext context) {
        _video.prepare(const Size(1280, 720));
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
