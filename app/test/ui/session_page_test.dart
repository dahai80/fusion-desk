import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/input/coordinates.dart';
import 'package:fusion_desk/src/input/ime_bridge.dart';
import 'package:fusion_desk/src/input/input_controller.dart';
import 'package:fusion_desk/src/session/host_identity_store.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';
import 'package:fusion_desk/src/ui/localization.dart';
import 'package:fusion_desk/src/ui/session_page.dart';
import 'package:fusion_desk/src/ui/theme.dart';
import 'package:fusion_desk/src/video/video_statistics.dart';

import '../support/session_fakes.dart';

// testWidgets bodies run in FakeAsync: plain Future.delayed never elapses
// there, so the connect flow is drained with tester.pump() microtask runs.
Future<SessionCoordinator> buildConnectedCoordinator(
    WidgetTester tester,
    FakeLink link,
) async {
    final identity = HostIdentityStore(FakeStore());
    final coordinator = SessionCoordinator(
        linkFactory: () async => link,
        identity: identity,
        timerFactory: (delay, action) => FakeTimer(delay, action),
    );
    unawaited(coordinator.connect('123456'));
    await tester.pump();
    link.succeed();
    await tester.pump();
    await tester.pump();
    return coordinator;
}

final class MockClipboard {
    String? text = 'pasted-text';
}

MockClipboard mockClipboard() {
    final state = MockClipboard();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
                state.text = (call.arguments as Map<Object, Object?>)['text'] as String?;
                return null;
            }
            if (call.method == 'Clipboard.getData') {
                return {'text': state.text};
            }
            return null;
        });
    return state;
}

void main() {
    late FakeLink link;
    late SessionCoordinator coordinator;
    late ImeBridge ime;
    late InputController input;
    final sent = <Map<String, Object>>[];
    var statistics = VideoStatistics(status: DecoderStatus.hardware);

    Future<void> pumpPage(
        WidgetTester tester, {
            void Function()? onDisconnect,
            void Function()? onLogout,
            void Function()? onOpenDiagnostics,
        }) async {
        await tester.pumpWidget(
            MaterialApp(
                theme: fusionTheme(Brightness.light),
                home: SessionPage(
                    strings: UiStrings(UiLocale.en),
                    coordinator: coordinator,
                    input: input,
                    ime: ime,
                    textureId: 3,
                    readStatistics: () => statistics,
                    onInputEvents: (events) {
                        for (final event in events) {
                            sent.add(event.toJson());
                        }
                    },
                    onDisconnect: onDisconnect ?? () {},
                    onLogout: onLogout ?? () {},
                    onOpenDiagnostics: onOpenDiagnostics ?? () {},
                ),
            ),
        );
        await tester.pump();
    }

    setUp(() {
        link = FakeLink();
        ime = ImeBridge();
        sent.clear();
        statistics = VideoStatistics(status: DecoderStatus.hardware);
        input = InputController(
            mapper: ViewportMapper(videoWidth: 1920, videoHeight: 1080),
            ime: ime,
        );
    });

    testWidgets('safety code is displayed once connected', (tester) async {
        coordinator = await buildConnectedCoordinator(tester, link);
        await pumpPage(tester);
        expect(find.textContaining('482'), findsOneWidget);
    });

    testWidgets('reconnect status is announced', (tester) async {
        coordinator = await buildConnectedCoordinator(tester, link);
        await pumpPage(tester);
        link.drop();
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const Key('session.reconnecting')), findsOneWidget);
    });

    testWidgets('clipboard copy exposes the cached remote text', (tester) async {
        final clipboard = mockClipboard();
        clipboard.text = null;
        coordinator = await buildConnectedCoordinator(tester, link);
        await pumpPage(tester);
        link.emit(<String, dynamic>{
            'type': 'clipboard',
            'text': 'remote secret',
        });
        await tester.pump();
        await tester.pump();
        await tester.tap(find.byKey(const Key('clipboard.copy')));
        await tester.pump();
        final data = await Clipboard.getData('text/plain');
        expect(data?.text, 'remote secret');
    });

    testWidgets('clipboard paste sends the local text to the session', (tester) async {
        mockClipboard();
        coordinator = await buildConnectedCoordinator(tester, link);
        await pumpPage(tester);
        await tester.tap(find.byKey(const Key('clipboard.paste')));
        await tester.pump();
        await tester.pump();
        final clipboards = link.commands
            .where((command) => command['cmd'] == 'clipboard')
            .toList();
        expect(clipboards, isNotEmpty);
        expect(clipboards.last['text'], 'pasted-text');
    });

    testWidgets('reconnect banner does not overlap the toolbar', (tester) async {
        coordinator = await buildConnectedCoordinator(tester, link);
        await pumpPage(tester);
        link.drop();
        await tester.pump();
        await tester.pump();
        final banner = tester.getRect(find.byKey(const Key('session.reconnecting')));
        final logout = tester.getRect(find.byKey(const Key('session.logout')));
        // The banner must sit below the toolbar, not underneath it.
        expect(
            banner.top >= logout.bottom,
            isTrue,
            reason: 'banner $banner overlaps toolbar button $logout',
        );
    });

    testWidgets('decoder failure surfaces an actionable banner', (tester) async {
        coordinator = await buildConnectedCoordinator(tester, link);
        statistics = VideoStatistics(
            status: DecoderStatus.failed,
            terminal: true,
            closeReason: 'decodeFailed',
        );
        await pumpPage(tester);
        expect(find.byKey(const Key('session.decoderFailed')), findsOneWidget);
    });

    testWidgets('IME composition stays local and commit sends text once', (tester) async {
        coordinator = await buildConnectedCoordinator(tester, link);
        await pumpPage(tester);
        await tester.enterText(find.byKey(const Key('session.ime')), 'ni');
        await tester.pump();
        expect(ime.composing, isTrue);
        expect(ime.composition, 'ni');
        expect(sent.where((event) => event['type'] == 'text'), isEmpty);
        await tester.enterText(find.byKey(const Key('session.ime')), 'nihao');
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.imeCommit')));
        await tester.pump();
        final texts = sent
            .where((event) => event['type'] == 'text')
            .map((event) => event['text'])
            .toList();
        expect(texts, <Object>['nihao']);
        expect(ime.composing, isFalse);
    });

    testWidgets('session chrome auto-hides after 3s idle', (tester) async {
        coordinator = await buildConnectedCoordinator(tester, link);
        await pumpPage(tester);
        expect(find.byKey(const Key('session.chrome')), findsOneWidget);
        await tester.pump(const Duration(seconds: 4));
        expect(find.byKey(const Key('session.chrome')), findsNothing);
    });

    testWidgets('tap on session toggles chrome back on', (tester) async {
        coordinator = await buildConnectedCoordinator(tester, link);
        await pumpPage(tester);
        await tester.pump(const Duration(seconds: 4));
        expect(find.byKey(const Key('session.chrome')), findsNothing);
        await tester.tap(find.byKey(const Key('session.videoTap')));
        await tester.pump();
        expect(find.byKey(const Key('session.chrome')), findsOneWidget);
    });

    testWidgets('stats micro-pill shows decoder status', (tester) async {
        coordinator = await buildConnectedCoordinator(tester, link);
        statistics = VideoStatistics(status: DecoderStatus.hardware, decoded: 42);
        await pumpPage(tester);
        expect(find.byKey(const Key('session.stats')), findsOneWidget);
    });

    testWidgets('keyboard glass button toggles IME row', (tester) async {
        coordinator = await buildConnectedCoordinator(tester, link);
        await pumpPage(tester);
        expect(find.byKey(const Key('session.keyboard')), findsOneWidget);
        await tester.tap(find.byKey(const Key('session.keyboard')));
        await tester.pump();
        expect(find.byKey(const Key('session.ime')), findsNothing);
        await tester.tap(find.byKey(const Key('session.keyboard')));
        await tester.pump();
        expect(find.byKey(const Key('session.ime')), findsOneWidget);
    });

    testWidgets('fullscreen glass button invokes callback', (tester) async {
        coordinator = await buildConnectedCoordinator(tester, link);
        var toggled = 0;
        await tester.pumpWidget(
            MaterialApp(
                theme: fusionTheme(Brightness.light),
                home: SessionPage(
                    strings: UiStrings(UiLocale.en),
                    coordinator: coordinator,
                    input: input,
                    ime: ime,
                    textureId: 3,
                    readStatistics: () => statistics,
                    onInputEvents: (events) {},
                    onDisconnect: () {},
                    onLogout: () {},
                    onOpenDiagnostics: () {},
                    onToggleFullscreen: () => toggled++,
                ),
            ),
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.fullscreen')));
        await tester.pump();
        expect(toggled, 1);
    });

    testWidgets('disconnect and diagnostics buttons are wired', (tester) async {
        coordinator = await buildConnectedCoordinator(tester, link);
        var disconnected = 0;
        var opened = 0;
        await pumpPage(
            tester,
            onDisconnect: () => disconnected++,
            onOpenDiagnostics: () => opened++,
        );
        await tester.tap(find.byKey(const Key('session.disconnect')));
        await tester.pump();
        expect(disconnected, 1);
        await tester.tap(find.byKey(const Key('session.diagnostics')));
        await tester.pump();
        expect(opened, 1);
    });
}
