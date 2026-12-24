import 'dart:async';

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'src/auth/native_auth_client.dart';
import 'src/auth/native_auth_models.dart';
import 'src/input/coordinates.dart';
import 'src/input/ime_bridge.dart';
import 'src/input/input_controller.dart';
import 'src/platform/deep_link_client.dart';
import 'src/platform/method_secure_store.dart';
import 'src/platform/secure_store.dart';
import 'src/protocol/media_parser.dart';
import 'src/platform/method_video_channel.dart';
import 'src/session/connection_settings.dart';
import 'src/session/reconnect_policy.dart';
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
import 'src/session/pinned_tls.dart';
import 'src/ui/settings_page.dart';
import 'src/ui/theme.dart';
import 'src/video/native_video_controller.dart';

void main() async {
    WidgetsFlutterBinding.ensureInitialized();
    final settingsStore = ConnectionSettingsStore(MethodSecureStore());
    ConnectionSettings settings;
    try {
        settings = await settingsStore.load();
    } catch (error) {
        // A corrupt or unavailable store must not crash first launch. Fall
        // back to defaults so the operator can reconfigure from Settings.
        debugPrint('startup: settings load failed: $error');
        settings = const ConnectionSettings(
            endpoint: null,
            certSha256: '',
            defaultCode: '',
            defaultPairing: '',
        );
    }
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
        HttpOverrides.global = pinnedTlsOverrides(
            digest: certSha256,
            derB64: settings.certDerB64,
        );
    }
    runApp(FusionDeskController(
        endpoint: settings.endpoint ?? fallback,
        settingsStore: settingsStore,
        initialSettings: settings,
    ));
}

typedef AuthFactory = AuthClient Function(Uri endpoint, SecureStore store);
typedef SessionLinkFactory = Future<ConsoleLink> Function(AuthSession session);

final class FusionDeskController extends StatefulWidget {
    const FusionDeskController({
        required this.endpoint,
        required this.settingsStore,
        this.initialSettings,
        this.secureStore,
        this.authFactory,
        this.linkFactory,
        this.timerFactory,
        this.reconnectPolicy,
        this.codecGate,
        super.key,
    });

    final Uri endpoint;
    final ConnectionSettingsStore settingsStore;
    final ConnectionSettings? initialSettings;
    final SecureStore? secureStore;
    final AuthFactory? authFactory;
    final SessionLinkFactory? linkFactory;
    final bool Function(VideoCodec codec)? codecGate;
    final SessionTimerFactory? timerFactory;
    final ReconnectPolicy? reconnectPolicy;

    @override
    State<FusionDeskController> createState() => _FusionDeskControllerState();
}

final class _FusionDeskControllerState extends State<FusionDeskController>
    with WidgetsBindingObserver {
    late ConnectionSettings _settings = widget.initialSettings ??
        const ConnectionSettings(
            endpoint: null,
            certSha256: '',
            defaultCode: '',
            defaultPairing: '',
        );
    late final SecureStore _secureStore = widget.secureStore ?? MethodSecureStore();
    late final AuthClient _auth = widget.authFactory != null
        ? widget.authFactory!(widget.endpoint, _secureStore)
        : NativeAuthClient(
            endpoint: widget.endpoint,
            httpClient: http.Client(),
            secureStore: _secureStore,
            allowInsecureLoopback: true,
        );
    late final HostIdentityStore _identity = HostIdentityStore(MethodSecureStore());
    AuthSession? _session;
    late final SessionCoordinator _coordinator = SessionCoordinator(
        linkFactory: () async {
            final factory = widget.linkFactory;
            final session = _session;
            if (factory != null) {
                if (session == null) {
                    throw StateError('no live session for link factory');
                }
                return factory(session);
            }
            final client = ConsoleClient();
            final live = session;
            if (live == null) {
                throw StateError('connect before login');
            }
            await client.connect(_auth.endpoint, live.token);
            return ConsoleClientLink(client);
        },
        identity: _identity,
        timerFactory: widget.timerFactory ?? wallTimer,
        policy: widget.reconnectPolicy,
    );
    late final ImeBridge _ime = ImeBridge();
    late final InputController _input = InputController(
        mapper: ViewportMapper(videoWidth: 1920, videoHeight: 1080),
        ime: _ime,
    )..onViewportChanged = _onViewportChanged;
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
    final ValueNotifier<int?> _textureId = ValueNotifier<int?>(null);
    Size? _decodedSize;
    StreamSubscription<Uint8List>? _mediaSub;
    StreamSubscription<RemoteDisplays?>? _displaysSub;
final DeepLinkClient _deepLinks = DeepLinkClient();
StreamSubscription<Uri>? _deepLinkSub;
    Future<void> _mediaChain = Future<void>.value();
    int _mediaEpoch = 0;
    int? _sessionGeneration;
    int? _pendingDisplay;
    int? _confirmedDisplay;
    Timer? _displayConfirmationTimer;
    bool _restartDecoder = false;
    bool _resumeKeyframeRequired = false;
    int _mediaPackets = 0;
    bool _fullscreen = false;
    bool _landscape = false;

    @override
    void initState() {
        super.initState();
        WidgetsBinding.instance.addObserver(this);
        _mediaSub = _coordinator.media.listen(_onMedia);
        _displaysSub = _coordinator.displays.listen(_onDisplays);
        _deepLinkSub = _deepLinks.links.listen(_onDeepLink);
        unawaited(_consumeInitialDeepLink());
        unawaited(_setSwitcherMasking(true));
    }

    // Privacy default: remote-control content must not appear in app-switcher
    // previews or screenshots (iOS masking view, Android FLAG_SECURE). The
    // platform layers implement setObscurePreviews; absence is not an error.
    Future<void> _setSwitcherMasking(bool enabled) async {
        try {
            await const MethodChannel('fusion.desk/lifecycle')
                .invokeMethod<bool>('setObscurePreviews', <String, Object>{'enabled': enabled});
        } on PlatformException catch (error) {
            debugPrint('lifecycle: masking toggle failed: ${error.code}');
        } on MissingPluginException {
            debugPrint('lifecycle: masking bridge absent');
        }
    }

    Future<void> _consumeInitialDeepLink() async {
        final url = await _deepLinks.initialUrl();
        if (url != null) {
            await _onDeepLink(url);
        }
    }

    Future<void> _onDeepLink(Uri url) async {
        // A deep link is an import: apply the same payload path as QR/paste,
        // which tears down the previous session and token first. Invalid
        // links never mutate stored settings.
        try {
            await _importText(url.toString());
        } on FormatException catch (error) {
            debugPrint('deeplink: rejected import link: ${error.message}');
        }
    }

    @override
    void didChangeAppLifecycleState(AppLifecycleState state) {
        if (state == AppLifecycleState.inactive ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused) {
            debugPrint('session: app backgrounded, releasing remote input');
            _coordinator.onAppBackground();
            unawaited(_coordinator.sendInput(_input.onAppBackground()));
        } else if (state == AppLifecycleState.resumed) {
            _coordinator.onAppForeground();
        }
    }

    @override
    void dispose() {
        WidgetsBinding.instance.removeObserver(this);
        unawaited(_mediaSub?.cancel());
        _mediaSub = null;
        unawaited(_displaysSub?.cancel());
        _displaysSub = null;
        unawaited(_deepLinkSub?.cancel());
        _deepLinkSub = null;
        unawaited(_deepLinks.dispose());
        _displayConfirmationTimer?.cancel();
        _restoreSessionOrientation();
        unawaited(_coordinator.dispose());
        unawaited(_video.dispose());
        _textureId.dispose();
        super.dispose();
    }

    void _restoreSessionOrientation() {
        if (!_landscape) {
            return;
        }
        _landscape = false;
        debugPrint('session: restoring portrait presentation');
        unawaited(SystemChrome.setPreferredOrientations(const [
            DeviceOrientation.portraitUp,
            DeviceOrientation.portraitDown,
        ]));
    }

    void _toggleLandscape() {
        _landscape = !_landscape;
        debugPrint('session: landscape presentation=${_landscape ? 'on' : 'off'}');
        unawaited(SystemChrome.setPreferredOrientations(_landscape
            ? const [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
            ]
            : const [
                DeviceOrientation.portraitUp,
                DeviceOrientation.portraitDown,
            ]));
    }

    Future<void> _selectDisplay(int index) async {
        final displays = _coordinator.currentDisplays;
        if (displays == null ||
            !displays.displays.any((display) => display.index == index) ||
            (displays.current == index && displays.shown.length == 1 && displays.shown.single == index)) {
            return;
        }
        _displayConfirmationTimer?.cancel();
        _pendingDisplay = index;
        _resumeKeyframeRequired = true;
        _video.reset();
        debugPrint('video: display switch requested display=$index');
        _displayConfirmationTimer = Timer(const Duration(seconds: 3), () {
            if (_pendingDisplay != index) {
                return;
            }
            _pendingDisplay = null;
            debugPrint('video: display confirmation timed out display=$index; resuming current stream');
        });
        final accepted = await _coordinator.selectDisplay(index, input: _input);
        if (_pendingDisplay != index) {
            return;
        }
        if (accepted) {
            return;
        }
        _displayConfirmationTimer?.cancel();
        _pendingDisplay = null;
        _video.reset();
        debugPrint('video: display switch not accepted; retaining current decoder');
    }

    void _onDisplays(RemoteDisplays? displays) {
        final generation = _coordinator.generation;
        if (_sessionGeneration != generation) {
            _sessionGeneration = generation;
            _displayConfirmationTimer?.cancel();
            _mediaEpoch++;
            _pendingDisplay = null;
            _confirmedDisplay = null;
            _restartDecoder = _decodedSize != null;
            _video.reset();
        }
        if (displays == null) {
            return;
        }
        final pending = _pendingDisplay;
        if (pending == null || displays.current != pending || !displays.shown.contains(pending)) {
            if (pending == null) {
                // Late confirmation after the timeout cleared pending, or a
                // host-initiated switch: advance the epoch and restart at the
                // next keyframe so stale frames cannot resurrect the old view.
                if (_confirmedDisplay != null && displays.current != _confirmedDisplay) {
                    _displayConfirmationTimer?.cancel();
                    _mediaEpoch++;
                    _restartDecoder = _decodedSize != null;
                    _video.reset();
                    debugPrint('video: display changed without pending request current=${displays.current} epoch=$_mediaEpoch');
                }
                _confirmedDisplay = displays.current;
            }
            return;
        }
        _displayConfirmationTimer?.cancel();
        _pendingDisplay = null;
        _confirmedDisplay = displays.current;
        _mediaEpoch++;
        _restartDecoder = true;
        _video.reset();
        debugPrint('video: display switch confirmed display=$pending epoch=$_mediaEpoch');
    }

    void _onViewportChanged() {
        if (mounted) {
            setState(() {});
        }
    }

    /// Codec admission for the native decoder. Overridable in tests; the
    /// production default rejects H.265 on iOS, whose VideoPlugin decodes
    /// H.264 only — admitting HEVC there would report readiness over a
    /// black stream.
    bool _acceptCodec(VideoCodec codec) {
        final gate = widget.codecGate;
        if (gate != null) {
            return gate(codec);
        }
        if (codec == VideoCodec.h264) {
            return true;
        }
        if (codec == VideoCodec.h265) {
            return !Platform.isIOS;
        }
        return false;
    }

    Future<void> _sendInput(List<InputEvent> events) async {
        if (_pendingDisplay != null) {
            // Safety releases must pass: dropping a releaseAll would leave
            // keys pressed on the remote host across a display switch.
            if (!events.any((event) => event is ReleaseAllInput)) {
                debugPrint('input: remote events dropped while display confirmation is pending');
                return;
            }
        }
        await _coordinator.sendInput(events);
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
        final epoch = _mediaEpoch;
        if (!_acceptCodec(header.codec)) {
            debugPrint('video: dropping ${header.codec.name} packet (unsupported codec gate)');
            return;
        }
        _video.generation = _coordinator.generation;
        _mediaPackets++;
        if (_mediaPackets == 1 || _mediaPackets % 300 == 0) {
            debugPrint('video: media packets=$_mediaPackets generation=${_coordinator.generation}');
        }
        _mediaChain = _mediaChain.then((_) => _submitMedia(packet, epoch));
        unawaited(_mediaChain);
    }

    Future<void> _submitMedia(VideoMediaPacket packet, int epoch) async {
        final header = packet.header!;
        if (epoch != _mediaEpoch) {
            debugPrint('video: stale display frame dropped epoch=$epoch active=$_mediaEpoch');
            return;
        }
        if (_pendingDisplay != null) {
            debugPrint('video: display frame dropped while view confirmation is pending');
            return;
        }
        try {
            if (_resumeKeyframeRequired && annexBHasKeyframe(header.payload, codec: header.codec)) {
                _resumeKeyframeRequired = false;
                _video.reset();
            }
            await _ensureDecoder(header);
            if (!mounted || epoch != _mediaEpoch || _pendingDisplay != null) {
                return;
            }
            if (_restartDecoder) {
                debugPrint('video: non-keyframe dropped while display decoder restarts');
                return;
            }
            final admission = await _video.submit(
                sequence: packet.sequence,
                captureUs: header.captureTimestampMicros,
                annexB: header.payload,
                generation: _coordinator.generation,
                stream: packet.stream,
            );
            if (!admission.accepted) {
                debugPrint('video: frame rejected reason=${admission.reason}');
            }
        } on Object catch (error, stackTrace) {
            debugPrint('video: media processing failed: $error');
            debugPrintStack(stackTrace: stackTrace);
        }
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
            if (_restartDecoder && !annexBHasKeyframe(header.payload, codec: header.codec)) {
                return;
            }
            _decodedSize = size;
            await _video.prepare(size);
            if (!mounted) {
                debugPrint('video: texture readiness discarded after dispose');
                return;
            }
            final textureId = _video.statistics.textureId;
            _textureId.value = textureId;
            debugPrint('video: texture readiness changed ready=${textureId != null}');
            await _video.start(config);
            _restartDecoder = false;
            return;
        }
        if (_restartDecoder) {
            if (!annexBHasKeyframe(header.payload, codec: header.codec)) {
                return;
            }
            _decodedSize = size;
            if (known == size) {
                await _video.restart(codec: header.codec);
            } else {
                await _video.resize(size, codec: header.codec);
            }
            _restartDecoder = false;
            debugPrint('video: display decoder restarted ${header.width}x${header.height}');
        } else if (known != size) {
            _decodedSize = size;
            await _video.resize(size, codec: header.codec);
        }
    }

    Future<AuthSession> _onLogin(String password) async {
        // Apply a saved endpoint/cert change at login time so an edited
        // fingerprint takes effect immediately, not only on next launch.
        _settings = await widget.settingsStore.load();
        _auth.endpoint = _settings.endpoint ?? widget.endpoint;
        final cert = _settings.certSha256;
        HttpOverrides.global = cert.isNotEmpty
            ? pinnedTlsOverrides(digest: cert, derB64: _settings.certDerB64)
            : null;
        final session = await _auth.login(password);
        _session = session;
        return session;
    }

    Future<CertProbe?> _verifyFingerprint(Uri endpoint) async {
        // Read the peer certificate from an independent TLS handshake that
        // never bypasses the global pin. The endpoint is the one currently
        // edited in Settings, which may not be persisted yet.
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
            return CertProbe(
                digest: sha256.convert(cert.der).toString(),
                derB64: base64Encode(cert.der),
            );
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
        _pushSessionPage(context);
    }

    void _pushSessionPage(BuildContext pageHostContext) {
        Navigator.of(pageHostContext).push(
            MaterialPageRoute<void>(
                builder: (pageContext) => SessionPage(
                    strings: UiStrings(_locale),
                    coordinator: _coordinator,
                    input: _input,
                    ime: _ime,
                    textureId: _textureId,
                    readStatistics: () => _video.statistics,
                    onInputEvents: _sendInput,
                    onSelectDisplay: (index) {
                        unawaited(_selectDisplay(index));
                    },
                    onToggleLandscape: _toggleLandscape,
                    onDisconnect: () {
                        _restoreSessionOrientation();
                        unawaited(_coordinator.disconnect());
                        Navigator.of(pageContext).maybePop();
                    },
                    onLogout: () {
                        _restoreSessionOrientation();
                        unawaited(_uiLogout());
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
        ).whenComplete(_restoreSessionOrientation);
    }

    Future<void> _applyImport(ImportPayload payload) async {
        // Importing a new gateway invalidates the previous session: tear down
        // the live link, drop the held session, and remove the stored token so
        // a stale bearer is never sent to the new endpoint.
        final previous = _session;
        _session = null;
        if (previous != null) {
            try {
                await _auth.logout(previous);
            } catch (error) {
                debugPrint('import: logout of previous session failed: $error');
            }
        }
        await _coordinator.logout();
        final merged = ConnectionSettings(
            endpoint: payload.endpoint,
            certSha256: payload.certSha256,
            defaultCode: payload.code,
            defaultPairing: _settings.defaultPairing,
        );
        await widget.settingsStore.save(merged);
        // Import payloads carry only the digest: this pins in digest-only
        // fallback mode until the operator re-verifies in Settings to enroll
        // the DER and switch to strict enforcement.
        HttpOverrides.global = pinnedTlsOverrides(digest: payload.certSha256);
        _auth.endpoint = payload.endpoint;
        if (mounted) {
            setState(() => _settings = merged);
        }
        debugPrint('import: applied endpoint ${payload.endpoint.host}');
    }

    Future<void> _uiLogout() async {
        // A UI logout must revoke the server session and delete the native
        // token, not just drop coordinator state: the Keychain bearer must
        // not survive logout, and the held session must not linger.
        final previous = _session;
        _session = null;
        if (previous != null) {
            try {
                await _auth.logout(previous);
            } catch (error) {
                debugPrint('logout: revocation failed: $error');
            }
        }
        await _coordinator.logout();
    }

    Future<void> _importText(String text) async {
        // Throws FormatException for the page to surface; only a valid payload
        // mutates stored settings or the certificate pin.
        final payload = parseImportPayload(text);
        await _applyImport(payload);
    }

    @visibleForTesting
    Future<void> debugImportText(String text) => _importText(text);

    Future<void> _scanQr(BuildContext context) async {
        final imported = await Navigator.of(context).push<bool>(
            MaterialPageRoute<bool>(
                builder: (pageContext) => ScanPage(
                    strings: UiStrings(_locale),
                    onPayload: (payload) async {
                        try {
                            await _applyImport(payload);
                            if (pageContext.mounted) {
                                Navigator.of(pageContext).pop(true);
                            }
                        } catch (error) {
                            debugPrint('import: QR apply failed: $error');
                        }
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
                    // Keying by the active endpoint resets page-local session
                    // state after an import, so a stale session on the old
                    // gateway never survives the switch.
                    key: ValueKey(_settings.endpoint ?? widget.endpoint),
                    strings: UiStrings(_locale),
                    coordinator: _coordinator,
                    endpoint: _settings.endpoint ?? widget.endpoint,
                    settings: _settings,
                    session: _session,
                    onLogin: _onLogin,
                    onHostKeyRecovery: () {
                        unawaited(_coordinator.logout());
                    },
                    onConnected: (state) => _onConnected(state, context),
                    onReopenSession: () => _pushSessionPage(context),
                    onOpenSettings: () => _openSettings(context),
                    onScanQr: () => _scanQr(context),
                    onImportText: _importText,
                ),
            ),
        );
    }
}
