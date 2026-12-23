import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:flutter/material.dart';

import 'package:fusion_desk/src/input/coordinates.dart';
import 'package:fusion_desk/src/input/ime_bridge.dart';
import 'package:fusion_desk/src/input/input_controller.dart';
import 'package:fusion_desk/src/platform/secure_store.dart';
import 'package:fusion_desk/src/session/host_identity_store.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';
import 'package:fusion_desk/src/ui/localization.dart';
import 'package:fusion_desk/src/ui/session_page.dart';
import 'package:fusion_desk/src/ui/theme.dart';
import 'package:fusion_desk/src/video/video_statistics.dart';

final class MemoryStore implements SecureStore {
    @override
    Future<void> delete(String key) async {}

    @override
    Future<String?> read(String key) async => null;

    @override
    Future<void> write(String key, String value) async {}
}

final class LocalLink implements ConsoleLink {
    @override
    Stream<Map<String, dynamic>> get events => const Stream.empty();

    @override
    Stream<Uint8List> get binary => const Stream.empty();

    @override
    Stream<void> get closed => const Stream.empty();

    @override
    bool open = true;

    @override
    Future<void> close() async {
        open = false;
    }

    @override
    Future<Object?> sendCommand(Map<String, Object> command, {Duration? timeout}) async {
        return <String, Object>{
            'sid': 7,
            'code': '123456',
            'hostName': 'local-simulator-harness',
            'hostOs': 'simulator',
            'resume': <int>[1, 2, 3, 4],
            'hostKey': 'local-harness-key',
            'safety': '000',
        };
    }

    @override
    void sendNotification(Map<String, Object> message) {}

    @override
    void sendBinary(Uint8List bytes) {}
}

class _LifecycleObserver with WidgetsBindingObserver {
    @override
    void didChangeAppLifecycleState(AppLifecycleState state) {
        debugPrint('simulator: lifecycle $state');
    }
}

void main() {
    final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

    testWidgets('SessionPage attaches a live system IME and keeps video above it', (tester) async {
        debugPrint('simulator: session IME test starting with local link only');
        debugPrint('simulator: initial lifecycle ${binding.lifecycleState}');
        debugPrint('simulator: initial insets ${binding.platformDispatcher.views.map((view) => view.viewInsets.bottom).toList()}');
        final observer = _LifecycleObserver();
        binding.addObserver(observer);
        final events = <InputEvent>[];
        var frame = 0;
        final ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
            frame += 1;
            debugPrint('simulator: tick $frame lifecycle=${binding.lifecycleState} insets=${binding.platformDispatcher.views.map((view) => view.viewInsets.bottom).toList()}');
        });
        final link = LocalLink();
        final ime = ImeBridge();
        final input = InputController(
            mapper: ViewportMapper(videoWidth: 1920, videoHeight: 1080),
            ime: ime,
        );
        final coordinator = SessionCoordinator(
            linkFactory: () async => link,
            identity: HostIdentityStore(MemoryStore()),
        );
        final textureId = ValueNotifier<int?>(3);
        await coordinator.connect('123456');
        await tester.pumpWidget(
            MaterialApp(
                theme: fusionTheme(Brightness.light),
                home: SessionPage(
                    strings: UiStrings(UiLocale.en),
                    coordinator: coordinator,
                    input: input,
                    ime: ime,
                    textureId: textureId,
                    readStatistics: () => VideoStatistics(status: DecoderStatus.hardware),
                    onInputEvents: (inputEvents) {
                        events.addAll(inputEvents);
                        debugPrint('simulator: emitted ${inputEvents.length} input events');
                    },
                    onDisconnect: () {},
                    onLogout: () {},
                    onOpenDiagnostics: () {},
                ),
            ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byKey(const Key('session.keyboard')), findsOneWidget);
        expect(find.byKey(const Key('session.ime')), findsNothing);
        await tester.tap(find.byKey(const Key('session.keyboard')));
        await tester.pump(const Duration(seconds: 2));
        expect(find.byKey(const Key('session.ime')), findsNothing);
        expect(find.byKey(const Key('session.imeCommit')), findsNothing);
        debugPrint('simulator: system keyboard requested from SessionPage');
        expect(find.byKey(const Key('session.hideKeyboard')), findsOneWidget);
        await tester.tap(find.byKey(const Key('session.hideKeyboard')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('session.keybar')), findsNothing);
        expect(tester.view.viewInsets.bottom, 0);
        expect(events.whereType<ReleaseAllInput>(), hasLength(1));
        debugPrint('simulator: session IME test complete; emitted=${events.length}');
        ticker.cancel();
        binding.removeObserver(observer);
        await coordinator.disconnect();
        textureId.dispose();
    }, timeout: const Timeout(Duration(minutes: 1)));
}
