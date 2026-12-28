import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../input/input_controller.dart';
import '../protocol/ack_coalescer.dart';
import '../protocol/keyframe_gate.dart';
import '../protocol/media_parser.dart';
import 'console_client.dart';
import 'first_picture.dart';
import 'host_identity_store.dart';
import 'link_monitor.dart';
import 'reconnect_policy.dart';
import 'remote_clipboard_cache.dart';
import 'session_models.dart';

/// One live console link: events, close notification, request/reply, teardown.
abstract interface class ConsoleLink {
    bool get open;

    Stream<Map<String, dynamic>> get events;

    /// Binary media frames (console transport payload bytes).
    Stream<Uint8List> get binary;

    Stream<void> get closed;

    Future<Object?> sendCommand(Map<String, Object> command, {Duration? timeout});

    void sendNotification(Map<String, Object> message);

    void sendBinary(Uint8List bytes);

    Future<void> close();
}

abstract interface class SessionTimer {
    void cancel();
}

typedef SessionTimerFactory = SessionTimer Function(Duration delay, void Function() action);

typedef ConsoleLinkFactory = Future<ConsoleLink> Function();

final class WallTimer implements SessionTimer {
    WallTimer(Duration delay, void Function() action) : _timer = Timer(delay, action);

    Timer? _timer;

    @override
    void cancel() {
        _timer?.cancel();
        _timer = null;
    }
}

SessionTimer wallTimer(Duration delay, void Function() action) {
    return WallTimer(delay, action);
}

/// Adapter exposing the Task 5 console client as a coordinator link.
final class ConsoleClientLink implements ConsoleLink {
    ConsoleClientLink(this._client);

    final ConsoleClient _client;

    @override
    bool get open => !_client.isClosed;

    @override
    Stream<Map<String, dynamic>> get events => _client.events;

    @override
    Stream<Uint8List> get binary => _client.binary;

    @override
    Stream<void> get closed => _client.closed;

    @override
    Future<Object?> sendCommand(Map<String, Object> command, {Duration? timeout}) {
        return _client.sendCommand(
            command,
            timeout: timeout ?? const Duration(seconds: 15),
        );
    }

    @override
    void sendNotification(Map<String, Object> message) {
        _client.sendNotification(message);
    }

    @override
    void sendBinary(Uint8List bytes) {
        _client.sendBinary(bytes);
    }

    @override
    Future<void> close() {
        return _client.dispose();
    }
}

/// Owns one remote session lifecycle: connect/pairing handshakes, generations,
/// reconnect policy, host identity persistence, and the remote clipboard.
/// Every callback carries the generation it belongs to; anything stale is
/// discarded.
final class SessionCoordinator {
    SessionCoordinator({
        required ConsoleLinkFactory linkFactory,
        required HostIdentityStore identity,
        SessionTimerFactory timerFactory = wallTimer,
        ReconnectPolicy? policy,
        QualitySettings? initialQuality,
        bool monitorLink = false,
        bool requireRenderedVideo = false,
        this.now = DateTime.now,
        this.sharedVideoLinkFactory,
        this.saveQuality,
    }) : _picture = FirstPicture(enabled: requireRenderedVideo),
         _policy = policy ?? ReconnectPolicy(),
         _qualityChosen = initialQuality != null,
         _quality = initialQuality ?? const QualitySettings() {
        _linkFactory = linkFactory;
        _identity = identity;
        _timerFactory = timerFactory;
        _acks = AckCoalescer(_sendAck);
        _monitor = monitorLink ? LinkMonitor(_diag) : null;
    }

    static const int connectChannel = 0;

    // Named parameters cannot be private, so initializing formals are not
    // legal here; the dependencies are assigned in the constructor body.
    late final ConsoleLinkFactory _linkFactory;
    // Same authenticated gateway, with media on the ordinary control socket.
    // Only used when the separate lane supplied no usable video packets.
    final ConsoleLinkFactory? sharedVideoLinkFactory;
    late final HostIdentityStore _identity;
    late final SessionTimerFactory _timerFactory;
    final ReconnectPolicy _policy;
    final Future<void> Function(QualitySettings)? saveQuality;
    QualitySettings _quality;
    bool _qualityChosen;

    // A slow mobile handshake can fill the relay with the initial 8 Mbps
    // stream before the first receipt reaches the host. Limit only the
    // automatic default for this session. Never overwrite a saved/manual target.
    void _protectControl() {
        if (!_qualityChosen && _picture.enabled && monitoringLink) {
            _quality = saverQuality;
        }
    }

    late final LinkMonitor? _monitor;
    int _manualRevision = 0;

    QualitySettings get quality => _quality;
    List<String> get linkHistory => _monitor?.history ?? const [];
    int? get roundTripMs => _monitor?.rttMs;
    bool get monitoringLink => _monitor != null;

    void _logTarget() {
        _monitor?.target(_quality.maxShort, _quality.fps, _quality.bitrateKbps);
    }

    late final AckCoalescer _acks;
    final _keyframes = KeyframeGate();
    Timer? _videoWatchdog;
    bool _receivedVideo = false;
    final DateTime Function() now;
    DateTime? _backgroundedAt;
    // A frozen app cannot keep up with the host's video ACK deadline.
    static const _suspensionLimit = Duration(seconds: 20);
    final FirstPicture _picture;
    ValueListenable<PictureState> get pictureState => _picture.state;
    int get pictureTicket => _picture.ticket;

    void picturePresented(int ticket) {
        if (_picture.presented(ticket)) _monitor?.firstPicture();
    }

    void retryPicture() {
        if (_picture.state.value == PictureState.noOutput ||
            _picture.state.value == PictureState.noPackets) {
            _replaceVideoLink(manual: true);
        }
    }

    void _replaceVideoLink({bool manual = false}) {
        final code = _code;
        if (!_connected || _paused || _disposed || code == null) return;
        _monitor?.recoverPicture(manual: manual);
        _setState(const SessionReconnecting(attempt: 1, delay: Duration.zero));
        unawaited(_attempt(code, fresh: true, resetPictureRetry: manual,
            sharedVideo: !manual && !_picture.sawPacket));
    }

    void _sendAck(Uint8List bytes) {
        final link = _link;
        if (link == null || !link.open || _disposed) return;
        try {
            link.sendBinary(bytes);
        } on Object {
            _diag('video acknowledgement failed');
            _onLinkClosed(_generation);
        }
    }

    void _resetVideoTransport() {
        _picture.stop();
        _finishTextProbe(null);
        _finishPaste(false);
        _pasteAck = false;
        _monitor?.stop();
        _manualRevision++;
        _acks.reset();
        _keyframes.reset();
        _videoWatchdog?.cancel();
        _videoWatchdog = null;
        _receivedVideo = false;
    }

    void decoderBacklog() {
        if (_monitor == null || !_connected || _paused) return;
        _monitor.decoderBacklog();
    }

    void requestKeyframe(int stream, {bool recovery = false}) {
        final link = _link;
        if (!_connected || _paused || _disposed || link == null || !link.open ||
            !_keyframes.allow(stream, DateTime.now(),
                recoveryRttMs: recovery && monitoringLink ? (roundTripMs ?? 750) : null)) {
            return;
        }
        try {
            link.sendNotification(<String, Object>{
                'cmd': 'keyframe',
                'sid': _sessionId,
                'stream': stream,
            });
        } on Object {
            _diag('keyframe request failed');
        }
    }

    // Request a fresh, independently decodable frame well before the host's
    // 20s ACK deadline. Never fabricate an ACK for a frame we didn't receive.
    void _watchVideo({bool resumed = false}) {
        _videoWatchdog?.cancel();
        final link = _link;
        if (link != null && link.open) {
            _monitor?.start(
                // A split media socket can still deliver frames when the
                // control socket was lost during suspension.
                onFirstTimeout: resumed && _picture.enabled ? _reopenConsole : null,
                // A rendered texture isn't proof that taps still get through.
                // Ignore idle video and let the startup watchdog own first frame.
                onRepeatedTimeout: () {
                    if (!_picture.enabled || !_picture.ready) return;
                    _protectControl();
                    _reopenConsole(stalled: true);
                },
                ping: () => link.sendCommand(
                    const <String, Object>{'cmd': 'ping'},
                    timeout: const Duration(seconds: 3),
                ),
            );
        }
        if (!_media.hasListener) return;
        _picture.watch(
            request: () => requestKeyframe(0, recovery: true),
            reconnect: _replaceVideoLink,
        );
        _receivedVideo = false;
        var missed = 0;
        _videoWatchdog = Timer.periodic(const Duration(seconds: 4), (_) {
            // Startup has its own bounded recovery. A static desktop after
            // the first picture must never be disconnected for being idle.
            if (!_picture.ready) return;
            if (_receivedVideo) {
                missed = 0;
            } else {
                missed++;
                final monitor = _monitor;
                if (monitor != null && missed == 1 && monitor.waitingForFirstFrame) {
                    monitor.firstFrameStalled();
                }
                // Do not add a large intra frame on every tick to a blocked
                // socket. Retry after 8 s, still before the host ACK deadline.
                if (monitor == null || missed.isOdd) requestKeyframe(0);
            }
            _receivedVideo = false;
        });
    }

    Future<void> _selectionQueue = Future<void>.value();
    final RemoteClipboardCache _clipboard = RemoteClipboardCache();
    int _remoteClipboardRevision = 0;
    int get remoteClipboardRevision => _remoteClipboardRevision;
    bool _pasteAck = false;
    int _pasteId = 0;
    Completer<bool>? _pasteReply;
    Timer? _pasteTimeout;
    final StreamController<SessionViewState> _states =
        StreamController<SessionViewState>.broadcast();
    final StreamController<String> _diagnostics =
        StreamController<String>.broadcast(sync: true);
    final StreamController<Uint8List> _media =
        StreamController<Uint8List>.broadcast(sync: true);
    final StreamController<RemoteDisplays?> _displays =
        StreamController<RemoteDisplays?>.broadcast(sync: true);

    int _generation = 0;
    String? _pushedClipboard;
    // Set when the connect push went out: the host's pre-session push is then
    // older than our text and must not auto-write over the phone clipboard.
    bool _suppressNextAutoWrite = false;
    String? _code;
    String? _pairing;
    ConsoleLink? _link;
    StreamSubscription<Map<String, dynamic>>? _eventSub;
    StreamSubscription<Uint8List>? _mediaSub;
    StreamSubscription<void>? _closedSub;
    SessionTimer? _timer;
    int _sessionId = 0;
    bool _connected = false;
    bool _paused = false;
    bool _disposed = false;

    SessionViewState? _latestState;
    RemoteDisplays? _currentDisplays;

    RemoteDisplays? get currentDisplays => _currentDisplays;

    /// Connect code of the active or last session, or null when idle.
    String? get code => _code;

    Stream<RemoteDisplays?> get displays => _displays.stream;

    /// Most recent state, for widgets that need the value synchronously.
    /// Null before the first transition; use [states] to observe changes.
    SessionViewState? get currentState => _latestState;

    Stream<SessionViewState> get states => _states.stream;

    Stream<String> get diagnostics => _diagnostics.stream;

    /// Binary media frames from the active link (stale links are detached).
    Stream<Uint8List> get media => _media.stream;

    /// Current session generation; media frames carry it for staleness checks.
    int get generation => _generation;

    /// Returns the latest remote clipboard text, or null when unavailable.
    String? receiveRemoteText() {
        return _clipboard.hasText ? _clipboard.latest : null;
    }

    Future<void> connect(String code, {String? pairing}) async {
        _monitor?.reset();
        if (!_qualityChosen) _quality = const QualitySettings();
        _code = code;
        _pairing = pairing;
        _sessionId = 0;
        _connected = false;
        _setState(const SessionConnecting());
        await _attempt(code, resetPictureRetry: true);
    }

    Future<void> disconnect() async {
        if (_disposed) {
            return;
        }
        final gen = ++_generation;
        _cancelTimer();
        _resetVideoTransport();
        final sid = _sessionId;
        final link = _link;
        if (sid != 0 && link != null && link.open) {
            unawaited(
                link
                    .sendCommand(<String, Object>{'cmd': 'disconnect', 'sid': sid})
                    .then(
                        (_) {},
                        onError: (Object error) => _diag('disconnect command failed: $error'),
                    ),
            );
        }
        _sessionId = 0;
        _connected = false;
        _clearDisplays();
        _clipboard.clear();
        final code = _code;
        if (code != null) {
            await _identity.clearResumeToken(code);
        }
        // The user ended the session explicitly: clearing the code stops
        // foreground/host-online auto-resume from reviving it.
        _code = null;
        _pairing = null;
        _diag('session $gen disconnected by user');
        _setState(const SessionEnded());
    }

    /// Clears all stored identity for the current host: used on logout.
    Future<void> logout() async {
        if (_disposed) {
            return;
        }
        _generation++;
        _cancelTimer();
        _resetVideoTransport();
        _sessionId = 0;
        _connected = false;
        _clearDisplays();
        _clipboard.clear();
        final oldEvents = _eventSub;
        final oldClosed = _closedSub;
        final oldMedia = _mediaSub;
        _eventSub = null;
        _closedSub = null;
        _mediaSub = null;
        final link = _link;
        _link = null;
        unawaited(oldEvents?.cancel());
        unawaited(oldClosed?.cancel());
        unawaited(oldMedia?.cancel());
        try {
            await link?.close();
        } on Object {
            _diag('console link close failed during logout');
        }
        final code = _code;
        _code = null;
        _monitor?.reset();
        _pairing = null;
        if (code != null) {
            await _identity.forget(code);
        }
        // Logout clears the auto-resume latch too: the host-online and
        // foreground paths must not rebuild a session the user logged out of.
        _diag('identity cleared on logout, link closed');
        _setState(const SessionIdle());
    }

    /// Pushes the phone clipboard to the host so a plain Cmd+V on the Mac
    /// pastes it, matching mainstream remote desktop tools. Skips when no
    /// session is active, the clipboard is empty, or the text is already
    /// what we last exchanged with the host. Never logs the content itself.
    /// [initial] marks the connect-time push: the host's pre-session push is
    /// then older than our text and gets cached instead of auto-written.
    Future<void> pushLocalClipboard({bool initial = false}) async {
        // HarmonyOS prompts for pasteboard access. Request it only on an explicit paste.
        if (Platform.operatingSystem == 'ohos') return;
        final generation = _generation;
        if (!_connected || _disposed) {
            debugPrint('clipboard: local push skipped, session not active');
            return;
        }
        final ClipboardData? data;
        try {
            data = await Clipboard.getData('text/plain');
        } catch (error) {
            debugPrint('clipboard: local push could not read system clipboard: $error');
            return;
        }
        if (generation != _generation || !_connected || _disposed || _paused ||
            _pasteReply != null) {
            return;
        }
        final text = data?.text;
        if (text == null || text.isEmpty) {
            debugPrint('clipboard: local push skipped, clipboard empty');
            return;
        }
        if (text == _pushedClipboard) {
            debugPrint('clipboard: local push skipped, unchanged');
            return;
        }
        debugPrint('clipboard: pushing local clipboard, ${text.length} chars');
        unawaited(sendLocalText(text));
        _pushedClipboard = text;
        if (initial) {
            _suppressNextAutoWrite = true;
        }
    }

    static bool exceedsClipboardLimit(String text) =>
        text.length > RemoteClipboardCache.maxUtf8Bytes ||
        utf8.encode(text).length > RemoteClipboardCache.maxUtf8Bytes;

    /// The controller acknowledges queueing, not the destination pasteboard write.
    Future<bool> sendLocalText(String text) async {
        final sid = _sessionId;
        final link = _link;
        if (sid == 0 || link == null || !link.open || text.isEmpty ||
            exceedsClipboardLimit(text)) {
            return false;
        }
        try {
            await link.sendCommand(
                <String, Object>{'cmd': 'clipboard', 'sid': sid, 'text': text},
                timeout: const Duration(seconds: 4),
            );
            debugPrint('clipboard: send acknowledged');
            return link == _link && sid == _sessionId && link.open;
        } on Object {
            _diag('clipboard send failed');
            return false;
        }
    }

    void _finishPaste(bool written) {
        _pasteTimeout?.cancel();
        _pasteTimeout = null;
        final pending = _pasteReply;
        _pasteReply = null;
        pending?.complete(written);
    }

    // A new touch can move the insertion point before the write completes.
    // Free the slot immediately. Late receipts use a different request id.
    void cancelPaste() => _finishPaste(false);

    // Explicit paste must wait for the host writer, not just the controller's
    // bulk queue. Never retry the shortcut on a late, failed or missing reply.
    Future<bool> preparePaste(String text) async {
        final link = _link;
        final sid = _sessionId;
        final gen = _generation;
        if (_disposed || _paused || !_connected || link == null || !link.open ||
            sid == 0 || text.isEmpty || _pasteReply != null ||
            exceedsClipboardLimit(text)) {
            return false;
        }
        if (!_pasteAck) {
            // Legacy installations only acknowledge queueing.
            if (!await sendLocalText(text)) return false;
            await Future<void>.delayed(const Duration(milliseconds: 200));
            return gen == _generation && _connected && !_paused && !_disposed &&
                link.open && link == _link && sid == _sessionId;
        }
        final id = _pasteId = _pasteId == 0xffffffff ? 1 : _pasteId + 1;
        final pending = _pasteReply = Completer<bool>();
        _pasteTimeout = Timer(const Duration(seconds: 8), () => _finishPaste(false));
        try {
            link.sendNotification(<String, Object>{
                'cmd': 'preparePaste', 'sid': sid, 'pasteId': id, 'text': text,
            });
        } on Object {
            _finishPaste(false);
        }
        final written = await pending.future;
        if (!written || gen != _generation || !_connected || _paused || _disposed ||
            !link.open || link != _link || sid != _sessionId) {
            return false;
        }
        if (Platform.operatingSystem != 'ohos') _pushedClipboard = text;
        return true;
    }

    /// Serializes display selections: each switch completes its releaseAll +
    /// view round trip before the next one starts, so concurrent selections
    /// cannot reach the host in an order other than the user's tap order.
    Future<bool> selectDisplay(int index, {required InputController input}) {
        final task = _selectionQueue.then(
            (_) => _selectDisplayQueued(index, input: input),
        );
        _selectionQueue = task.then<void>((_) {}, onError: (Object error) {});
        return task;
    }

    /// Live quality update for the active session; reports false when no
    /// session is up so the caller can keep its local draft state.
    Future<bool> updateQuality(QualitySettings settings) async {
        final sid = _sessionId;
        final link = _link;
        if (sid == 0 || link == null || !link.open) {
            _diag('quality update dropped: no active session');
            return false;
        }
        _diag(
            'updating quality fps=${settings.fps} kbps=${settings.bitrateKbps} '
            'maxShort=${settings.maxShort} adaptive=${settings.adaptive} codec=${settings.codec}',
        );
        final revision = ++_manualRevision;
        try {
            await link.sendCommand(<String, Object>{
                'cmd': 'settings',
                'sid': sid,
                'settings': settings.toJson(),
            });
            if (revision != _manualRevision || sid != _sessionId ||
                link != _link || !_connected) {
                return false;
            }
            _qualityChosen = true;
            _quality = settings;
            _logTarget();
            try {
                await saveQuality?.call(settings);
            } on Object {
                _diag('quality preference could not be stored');
            }
            if (revision != _manualRevision) return false;
            return true;
        } on Object catch (error) {
            _diag('quality update failed: $error');
            return false;
        }
    }

    Future<bool> _selectDisplayQueued(int index, {required InputController input}) async {
        final sid = _sessionId;
        final link = _link;
        final displays = _currentDisplays;
        if (sid == 0 || link == null || !link.open || displays == null) {
            return false;
        }
        if (!displays.displays.any((display) => display.index == index)) {
            _diag('display switch rejected: unknown display $index');
            return false;
        }
        if (displays.current == index && displays.shown.length == 1 && displays.shown.single == index) {
            return false;
        }
        _finishTextProbe(null);
        _finishPaste(false);
        final events = input.releaseAll();
        _diag('selecting remote display $index on stream 0');
        try {
            if (events.isNotEmpty) {
                await link.sendCommand(<String, Object>{
                    'cmd': 'input',
                    'sid': sid,
                    'events': events.map((event) => event.toJson()).toList(),
                });
            }
            await link.sendCommand(<String, Object>{
                'cmd': 'view',
                'sid': sid,
                'streams': <Object>[
                    <String, Object>{'display': index, 'maxShort': 0},
                ],
            });
            return true;
        } on Object catch (error) {
            _diag('display switch failed: $error');
            return false;
        }
    }

    static bool _isTap(List<InputEvent> events) => switch (events) {
        [MouseMoveInput(), MouseButtonInput(down: true), MouseButtonInput(down: false), ...] => true,
        _ => false,
    };

    void droppedDuringSwitch(List<InputEvent> events, {required bool zoomed}) {
        if (_isTap(events)) _monitor?.dropped(zoomed: zoomed, switching: true);
    }

    Future<void> sendInput(List<InputEvent> events, {bool zoomed = false}) async {
        if (!_picture.ready || (_picture.enabled && _paused)) {
            // Never queue or replay taps, text or passwords over a stale view.
            events = events.whereType<ReleaseAllInput>().toList();
        }
        if (events.isEmpty) return;
        final sid = _sessionId;
        final link = _link;
        final text = events.any((event) => event is TextInput);
        final tracer = text || _isTap(events) ? _monitor : null;
        if (sid == 0 || link == null || !link.open) {
            if (text) {
                _diag('text input dropped while offline');
            } else {
                tracer?.dropped(zoomed: zoomed, switching: false);
            }
            return;
        }
        final batch = <String, Object>{
            'cmd': 'input',
            'sid': sid,
            'events': events.map((event) => event.toJson()).toList(),
        };
        if (tracer != null) {
            tracer.trackInput(
                text: text,
                zoomed: zoomed,
                request: () => link.sendCommand(batch, timeout: const Duration(seconds: 12)),
                oneWay: () => link.sendNotification(batch),
            );
            return;
        }
        // Continuous motion and key events stay ordered and one-way.
        try {
            link.sendNotification(batch);
        } on Object catch (error) {
            _diag('input send failed: $error');
        }
    }

    int _textId = 0;
    Completer<bool?>? _textReply;
    Timer? _textTimeout;

    void _finishTextProbe(bool? editable) {
        _textTimeout?.cancel();
        _textTimeout = null;
        final pending = _textReply;
        _textReply = null;
        pending?.complete(editable);
    }

    /// A point identifies a tapped field. An absent point checks the current
    /// focus and may only be used to dismiss an already open keyboard.
    /// Keep the read-only probe separate so an older host cannot reject the
    /// click itself. No input is replayed on a timeout or an unknown response.
    Future<bool?> probeTextTarget(MouseMoveInput? point) {
        _finishTextProbe(null);
        final link = _link;
        final state = _latestState;
        if (!_picture.ready || _disposed || _paused || !_connected || link == null || !link.open ||
            state is! SessionConnected || !state.info.hostOs.toLowerCase().startsWith('mac')) {
            return Future.value();
        }
        final id = _textId = _textId == 0xffffffff ? 1 : _textId + 1;
        final pending = _textReply = Completer<bool?>();
        _textTimeout = Timer(const Duration(seconds: 2), () => _finishTextProbe(null));
        try {
            link.sendNotification(<String, Object>{
                'cmd': 'input',
                'sid': _sessionId,
                'events': [
                    if (point == null)
                        {'type': 'probeTextFocus', 'id': id}
                    else
                        {'type': 'probeTextTarget', 'id': id, 'stream': 0, 'x': point.x, 'y': point.y},
                ],
            });
        } on Object {
            _finishTextProbe(null);
        }
        return pending.future;
    }

    void onAppBackground() {
        if (_disposed || _paused) return;
        _backgroundedAt = now();
        _finishTextProbe(null);
        _finishPaste(false);
        _paused = true;
        _picture.stop();
        _monitor?.pause();
        _videoWatchdog?.cancel();
        _cancelTimer();
        _diag('app backgrounded, reconnect timers paused');
    }

    void _reopenConsole({bool stalled = false}) {
        final code = _code;
        if (_paused || _disposed || code == null ||
            (!_connected && _latestState is! SessionConnecting && _latestState is! SessionReconnecting)) {
            return;
        }
        _diag(stalled ? 'control probes timed out, reopening console' : 'foreground needs a fresh console');
        _setState(const SessionReconnecting(attempt: 1, delay: Duration.zero));
        unawaited(_attempt(code, fresh: true, resetPictureRetry: true));
    }

    void onAppForeground() {
        if (_disposed) return;
        final wasPaused = _paused;
        final since = _backgroundedAt;
        _backgroundedAt = null;
        _paused = false;
        final code = _code;
        if (wasPaused && code != null) {
            if (_connected || _latestState is SessionConnecting) {
                final expired = since != null && now().difference(since) >= _suspensionLimit;
                if (_picture.enabled && (expired || _link?.open == false)) {
                    _reopenConsole();
                    return;
                }
                _picture.begin(resetRetry: true);
                _keyframes.reset();
                if (_connected) {
                    _watchVideo(resumed: true);
                    requestKeyframe(0);
                }
            } else if (_latestState is SessionReconnecting || _latestState is SessionWaitingForHost) {
                _diag('app foregrounded, resuming reconnect');
                unawaited(_attempt(code, fresh: _picture.enabled, resetPictureRetry: true));
                return;
            }
        }
        // A phone clipboard may have changed while another app was active.
        if (_connected) unawaited(pushLocalClipboard());
    }

    Future<void> dispose() async {
        if (_disposed) {
            return;
        }
        _disposed = true;
        _generation++;
        _cancelTimer();
        _resetVideoTransport();
        _acks.dispose();
        _picture.dispose();
        await _eventSub?.cancel();
        _eventSub = null;
        await _mediaSub?.cancel();
        _mediaSub = null;
        await _closedSub?.cancel();
        _closedSub = null;
        final link = _link;
        _link = null;
        await link?.close();
        await _states.close();
        await _displays.close();
        await _diagnostics.close();
    }

    Future<void> _attempt(String code, {
        bool fresh = false,
        bool resetPictureRetry = false,
        bool sharedVideo = false,
    }) async {
        if (_disposed) {
            return;
        }
        final gen = ++_generation;
        _cancelTimer();
        _resetVideoTransport();
        _picture.begin(resetRetry: resetPictureRetry);
        _sessionId = 0;
        _connected = false;
        _clearDisplays();
        _clipboard.clear();
        ConsoleLink? link = _link;
        // On independent streams, an old binary frame can arrive after
        // a session-ended control event. Never carry that lane into a new SID.
        if (link != null && (fresh || (link is ConsoleClientLink && link._client.hasVideoLane))) {
            _link = null;
            unawaited(link.close());
            link = null;
        }
        if (link == null || !link.open) {
            final startedAt = now();
            try {
                final factory = sharedVideo ? sharedVideoLinkFactory ?? _linkFactory : _linkFactory;
                link = await factory();
            } catch (error) {
                _diag('link factory failed: $error');
                _handleFailure(gen, 'serverUnreachable');
                return;
            }
            if (_generation != gen || _disposed) {
                await link.close();
                return;
            }
            _link = link;
            final elapsed = now().difference(startedAt);
            if (elapsed >= const Duration(milliseconds: 1500)) _protectControl();
            _monitor?.opened(elapsed,
                split: link is ConsoleClientLink && link._client.hasVideoLane);
            _diag('link $gen established');
        }
        // A reused link keeps its old subscription otherwise, which would
        // carry a stale generation and have every event dropped as outdated.
        // Swap synchronously and cancel the old listeners without awaiting:
        // broadcast cancel detaches the listener immediately, and awaiting
        // the cancel future can stall under fake-async test environments.
        final oldEvents = _eventSub;
        final oldClosed = _closedSub;
        final oldMedia = _mediaSub;
        _eventSub = link.events.listen((event) => _onEvent(gen, event));
        _closedSub = link.closed.listen((_) => _onLinkClosed(gen));
        _mediaSub = link.binary.listen((bytes) => _onMedia(gen, bytes));
        unawaited(oldEvents?.cancel());
        unawaited(oldClosed?.cancel());
        unawaited(oldMedia?.cancel());
        final resume = await _identity.resumeToken(code);
        final hostKey = await _identity.hostKey(code);
        if (_generation != gen || _disposed) {
            return;
        }
        _logTarget();
        final options = ConnectOptions(
            id: gen,
            code: code,
            channel: connectChannel,
            clipboard: true,
            resume: resume,
            hostKey: hostKey,
            pairing: _pairing,
            settings: _quality.toJson(),
        );
        // The console client owns the wire reply id; a second id would break
        // reply correlation, so it is stripped from the encoded options.
        final command = Map<String, Object>.from(options.toJson())..remove('id');
        Object? ok;
        try {
            ok = await link.sendCommand(command);
        } on ConsoleReplyError catch (error) {
            _handleFailure(gen, error.kind);
            return;
        } catch (error) {
            _diag('connect command failed: $error');
            _handleFailure(gen, 'failed');
            return;
        }
        if (_generation != gen || _disposed) {
            return;
        }
        await _onSessionInfo(gen, code, ok);
    }

    Future<void> _onSessionInfo(int gen, String code, Object? ok) async {
        if (ok is! Map) {
            _handleFailure(gen, 'failed');
            return;
        }
        final sid = ok['sid'];
        if (sid is! int) {
            _diag('connect reply without numeric sid');
            _handleFailure(gen, 'failed');
            return;
        }
        // Bind buffered media to this attempt before awaiting Keychain I/O.
        // On reconnect the next socket can reuse the previous numeric SID.
        _acks.setSessionId(sid);
        if (_generation != gen || _disposed) return;
        final hostKey = ok['hostKey'];
        final resume = ok['resume'];
        if (hostKey is String && hostKey.isNotEmpty) {
            await _identity.saveHostKey(code, hostKey);
            // The identity writes await platform channels; the session may
            // have been disconnected or superseded meanwhile.
            if (_generation != gen || _disposed) {
                _diag('connect reply for session $gen arrived after generation change; discarded');
                return;
            }
        }
        if (resume is List) {
            await _identity.saveResumeToken(code, resume.whereType<int>().toList());
            if (_generation != gen || _disposed) {
                _diag('connect reply for session $gen arrived after generation change; discarded');
                return;
            }
        }
        _pairing = null;
        _sessionId = sid;
        _connected = true;
        _pushedClipboard = null;
        if (!_paused) _watchVideo();
        // Bidirectional clipboard parity: hand the Mac our clipboard right
        // away so the user can Cmd+V without touching any button.
        unawaited(pushLocalClipboard(initial: true));
        _policy.reset();
        _diag('session $gen connected, sid $sid');
        _setState(SessionConnected(info: RemoteSessionInfo.fromMap(code, ok)));
    }

    void _handleFailure(int gen, String kind) {
        if (_generation != gen || _disposed) {
            return;
        }
        _resetVideoTransport();
        _sessionId = 0;
        _connected = false;
        // Explicit user-decision states: never retried, the user must act.
        switch (kind) {
            case 'pairingRequired':
                _setState(const SessionPairingRequired());
                return;
            case 'pairingFailed':
                _setState(const SessionPairingFailed());
                return;
            case 'pairingUnavailable':
                _setState(const SessionPairingUnavailable());
                return;
            case 'hostKeyChanged':
                _setState(const SessionHostKeyChanged());
                return;
        }
        final decision = kind == 'hostOffline'
            ? _policy.onHostOffline()
            : _policy.onFailure(kind);
        _diag('failure kind $kind, action ${decision.action.name}');
        switch (decision.action) {
            case ReconnectAction.giveUp:
                _sessionId = 0;
                _connected = false;
                _clearDisplays();
                _setState(SessionFailed(kind: kind));
            case ReconnectAction.waitForHost:
                _connected = false;
                _setState(const SessionWaitingForHost());
                _schedule(decision.delay, () => _recheckWait(gen));
            case ReconnectAction.retry:
                _monitor?.interrupted();
                _connected = false;
                _setState(
                    SessionReconnecting(attempt: _policy.attempts, delay: decision.delay),
                );
                _schedule(decision.delay, () => _retry(gen));
        }
    }

    Future<void> _retry(int gen) async {
        if (_generation != gen || _disposed || _paused || _code == null) {
            return;
        }
        await _attempt(_code!);
    }

    Future<void> _recheckWait(int gen) async {
        if (_generation != gen || _disposed || _paused || _code == null) {
            return;
        }
        _diag('waiting recheck for host availability');
        await _attempt(_code!);
    }

    void _onLinkClosed(int gen) {
        if (_generation != gen || _disposed) {
            return;
        }
        // Closing an already-ended transport must not revive a host-ended
        // session or bypass a pairing / identity decision.
        if (!_connected && _latestState is! SessionConnecting &&
            _latestState is! SessionReconnecting && _latestState is! SessionWaitingForHost) {
            _link = null;
            return;
        }
        // Bump the generation so events still flowing from the dead link are
        // rejected, then reconnect as consoleLost per the browser policy.
        final stale = _link;
        _link = null;
        _generation++;
        unawaited(stale?.close());
        _clearDisplays();
        _handleFailure(_generation, 'consoleLost');
    }

    void _onMedia(int gen, Uint8List bytes) {
        if (_generation != gen || _disposed) {
            return;
        }
        // Transport acknowledgement means the console received the frame,
        // regardless of decoder admission or whether it can be painted.
        if (parseConsoleBinary(bytes) case VideoMediaPacket(:final sequence, :final stream, :final header)) {
            _receivedVideo = true;
            _acks.receive(sequence: sequence, stream: stream);
            if (monitoringLink && header?.isKeyframe == true) _keyframes.received(stream);
            if (stream == 0 && header != null) {
                _monitor?.frame(header.captureTimestampMicros);
                if (header.payload.isNotEmpty) _picture.packet();
            }
        }
        _media.add(bytes);
    }

    void _onEvent(int gen, Map<String, dynamic> event) {
        if (_generation != gen || _disposed) {
            return;
        }
        final type = event['type'];
        if (type == 'event') {
            final inner = event['event'];
            if (inner is Map && event['ch'] == connectChannel && inner['type'] == 'hello') {
                _pasteAck = inner['pasteAck'] == true;
            }
            if (inner is Map && inner['type'] == 'pasteReady') {
                if (_connected && !_paused && event['ch'] == connectChannel &&
                    inner['id'] is int && inner['id'] == _pasteId && inner['ok'] is bool) {
                    _finishPaste(inner['ok'] as bool);
                }
                return;
            }
            if (inner is Map && inner['type'] == 'textTarget') {
                if (_connected && !_paused && event['ch'] == connectChannel &&
                    inner['id'] is int && inner['id'] == _textId && inner['editable'] is bool) {
                    _finishTextProbe(inner['editable'] as bool);
                }
                return;
            }
            if (inner is Map) {
                _onSessionEvent(gen, Map<String, dynamic>.from(inner));
            }
            return;
        }
        if (type == 'clipboard') {
            _onRemoteText(gen, event['text']);
            return;
        }
        if (type == 'hostOnline') {
            final code = event['code']?.toString();
            if (!_paused && !_connected && _latestState is SessionWaitingForHost &&
                _timer != null && code != null && code == _code) {
                _diag('host back online, reconnecting now');
                _cancelTimer();
                unawaited(_attempt(_code!));
            }
            return;
        }
        if (type == 'closed') {
            _onSessionClosed(gen, event);
        }
    }

    void _onSessionEvent(int gen, Map<String, dynamic> event) {
        if (_generation != gen || _disposed) {
            return;
        }
        if (event['type'] == 'hello' || event['type'] == 'displays') {
            _updateDisplays(event);
            return;
        }
        if (event['type'] == 'clipboard') {
            _onRemoteText(gen, event['text']);
        }
    }

    void _clearDisplays() {
        _currentDisplays = null;
        _displays.add(null);
    }

    void _updateDisplays(Map<String, dynamic> event) {
        final rawDisplays = event['displays'];
        final current = event['current'];
        final rawShown = event['shown'];
        if (rawDisplays is! List || current is! int || rawShown is! List) {
            _diag('display metadata rejected: missing displays, current, or shown');
            return;
        }
        final displays = rawDisplays.map(RemoteDisplayInfo.fromMap).whereType<RemoteDisplayInfo>().toList();
        if (displays.length != rawDisplays.length || displays.isEmpty) {
            _diag('display metadata rejected: invalid display entry');
            return;
        }
        final shown = rawShown.whereType<int>().toList();
        if (shown.length != rawShown.length) {
            _diag('display metadata rejected: invalid shown entry');
            return;
        }
        if (_currentDisplays?.current != current) _finishTextProbe(null);
        _currentDisplays = RemoteDisplays(displays: displays, current: current, shown: shown);
        _displays.add(_currentDisplays);
        _diag('remote displays updated: count=${displays.length}, current=$current, shown=$shown');
    }

    void _onRemoteText(int gen, Object? text) {
        if (_generation != gen || _disposed || text is! String) {
            debugPrint(
                'clipboard: remote text dropped, gen=${_generation == gen}, '
                'disposed=$_disposed, isString=${text is String}',
            );
            return;
        }
        debugPrint('clipboard: remote text received, ${text.length} chars');
        if (!_clipboard.store(text)) return;
        _remoteClipboardRevision++;
        if (Platform.operatingSystem == 'ohos') return;
        if (_suppressNextAutoWrite) {
            // Our connect push is newer than this pre-session host push; only
            // refresh the cache so Paste local and Copy remote stay correct.
            debugPrint('clipboard: stale connect push cached without auto-write');
            _suppressNextAutoWrite = false;
            return;
        }
        // Remember the text as already known so a foreground push does not
        // echo it straight back to the host. Never log the content itself.
        _pushedClipboard = text;
        // Mirror the pushed host clipboard into the system clipboard so the
        // text is directly pasteable in other apps without tapping Copy.
        // Never log the content itself.
        unawaited(
            Clipboard.setData(ClipboardData(text: text)).catchError((Object error) {
                debugPrint('clipboard: auto-write failed: $error');
            }),
        );
    }

    void _onSessionClosed(int gen, Map<String, dynamic> event) {
        final reason = event['reason'];
        final kind = reason is Map ? reason['kind'] : null;
        if (kind is! String) {
            return;
        }
        if (kind == 'kicked' || kind == 'codeChanged') {
            final code = _code;
            if (code != null) {
                unawaited(_identity.clearResumeToken(code));
            }
        }
        if (kind == 'hostEnded' || kind == 'sessionEnded' || kind == 'codeChanged') {
            _resetVideoTransport();
            _sessionId = 0;
            _connected = false;
            _clearDisplays();
            _cancelTimer();
            _diag('session closed by host: $kind');
            _setState(SessionEnded(kind: kind));
            return;
        }
        _handleFailure(gen, kind);
    }

    void _schedule(Duration delay, void Function() action) {
        _cancelTimer();
        if (_disposed || _paused) {
            return;
        }
        _timer = _timerFactory(delay, () {
            _timer = null;
            action();
        });
    }

    void _cancelTimer() {
        _timer?.cancel();
        _timer = null;
    }

    void _setState(SessionViewState state) {
        _latestState = state;
        if (!_disposed && !_states.isClosed) {
            _states.add(state);
        }
    }

    void _diag(String message) {
        if (!_diagnostics.isClosed) {
            _diagnostics.add(message);
        }
    }
}
