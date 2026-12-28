import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fusion_desk/main.dart';
import 'package:fusion_desk/src/auth/native_auth_client.dart';
import 'package:fusion_desk/src/auth/native_auth_models.dart';
import 'package:fusion_desk/src/platform/secure_store.dart';
import 'package:fusion_desk/src/protocol/models.dart';
import 'package:fusion_desk/src/session/connection_settings.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';
import 'package:fusion_desk/src/ui/connection_page.dart';
import 'package:fusion_desk/src/ui/session_page.dart';
import 'package:fusion_desk/src/video/native_video_controller.dart';

import 'support/session_fakes.dart';
import 'support/auth_fakes.dart';

void main() {
    final endpoint = Uri.parse('https://desk.example');
    const testPassword = 'test-only-password';

    ConnectionSettings settings() => ConnectionSettings(
        endpoint: endpoint,
        certSha256: '',
        defaultCode: '',
        defaultPairing: '',
    );

    FakeStore? lastSecure;

    Future<FakeLink> connect(
        WidgetTester tester, {
        bool Function(VideoCodec codec)? codecGate,
        Map<String, String>? identityStorage,
        bool rememberPassword = false,
        ConnectionSettings? savedSettings,
    }) async {
        tester.view.physicalSize = const Size(1200, 2400);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const identityChannel = MethodChannel('fusion.desk/secure_store');
        final identityValues = identityStorage ?? <String, String>{};
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(identityChannel, (call) async {
                final arguments = call.arguments as Map<Object?, Object?>?;
                final key = arguments?['key'] as String?;
                switch (call.method) {
                    case 'read':
                        return identityValues[key];
                    case 'write':
                        identityValues[key!] = arguments!['value'] as String;
                        return null;
                    case 'delete':
                        identityValues.remove(key);
                        return null;
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(identityChannel, null);
        });
        final link = FakeLink();
        final secure = FakeStore();
        lastSecure = secure;
        final store = ConnectionSettingsStore(secure);
        if (savedSettings != null) await store.save(savedSettings);
        await tester.pumpWidget(FusionDeskController(
            endpoint: endpoint,
            settingsStore: store,
            secureStore: secure,
            initialSettings: savedSettings ?? settings(),
            authFactory: (ep, secure) => FakeAuthClient(ep, secure, 'a' * 64),
            linkFactory: (session) async => link,
            codecGate: codecGate,
        ));
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('login.password')), testPassword);
        if (rememberPassword) {
            await tester.tap(find.byKey(const Key('login.rememberPassword')));
            await tester.pump();
        }
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('connect.code')), '123456');
        await tester.pump();
        await tester.tap(find.byKey(const Key('connect.submit')));
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (link.pending.isEmpty && DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.succeed();
        await tester.pumpAndSettle();
        return link;
    }

    testWidgets('mobile session routes the wheel, selection and clipboard through the controller', (tester) async {
        final link = await connect(tester);
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        var clipboard = '';
        messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.getData') return {'text': clipboard};
            if (call.method == 'Clipboard.setData') {
                clipboard = (call.arguments as Map)['text'] as String;
            }
            return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
        final wheel = find.byKey(const Key('session.wheel'));
        if (wheel.evaluate().isEmpty) {
            await tester.tapAt(const Offset(40, 190));
            await tester.pump();
        }
        final inputs = link.commands.where((c) => c['cmd'] == 'input')
            .expand((c) => (c['events'] as List).cast<Map>());
        link.commands.clear();
        await tester.tap(wheel);
        await tester.pump();
        await tester.tap(find.byKey(const Key('wheel.down')));
        await tester.pump();
        expect(inputs.single, {'type': 'wheel', 'dx': 0, 'dy': -144});
        expect(inputs.single['dy'], isA<int>());
        link.commands.clear();
        final touch = await tester.startGesture(tester.getCenter(find.byKey(const Key('session.videoTap'))));
        await tester.pump(const Duration(milliseconds: 550));
        await touch.moveBy(const Offset(36, 2));
        await touch.up();
        await tester.pump();
        expect(inputs.where((e) => e['type'] == 'mouseButton').map((e) => e['down']),
            [true, false, true, false]);
        expect(inputs.where((e) => e['type'] == 'mouseMove').length, greaterThanOrEqualTo(2));
        await tester.tap(find.byKey(const Key('clipboard.copy')));
        await tester.pump();
        expect(inputs.any((e) => e['code'] == 'KeyC' && e['down'] == true), isTrue);
        link.emit({'type': 'clipboard', 'text': 'Mac selection'});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(clipboard, 'Mac selection');
        // Copy feedback must never intercept the next shortcut.
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(SnackBar), findsOneWidget);
        clipboard = '手机剪贴板 123';
        await tester.tap(find.byKey(const Key('clipboard.paste')));
        await tester.pump();
        expect(link.commands.last['cmd'], 'clipboard');
        expect(link.commands.last['text'], clipboard);
        link.pending.removeLast().complete(null);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(inputs.any((e) => e['code'] == 'KeyV' && e['down'] == true), isTrue);
        final keyboard = find.byKey(const Key('session.keyboard'));
        await tester.tap(keyboard);
        await tester.pump();
        expect(tester.testTextInput.isVisible, isTrue);
        await tester.tap(keyboard);
        await tester.pump();
        expect(wheel, findsOneWidget);
        await tester.tap(wheel);
        await tester.pump();
        expect(find.byKey(const Key('wheel.panel')), findsNothing);
    }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS, TargetPlatform.android}));

    testWidgets('zoomed tap survives finger drift and a stalled video decoder', (tester) async {
        final link = await connect(tester);
        const channel = MethodChannel('fusion.desk/video');
        final gate = Completer<void>();
        final decoded = <int>[];
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
                case 'createTexture':
                    return 17;
                case 'start':
                    return {'hardware': true};
                case 'decode':
                    decoded.add((call.arguments['bytes'] as Uint8List).last);
                    if (decoded.length == 1) await gate.future;
                    return true;
                default:
                    return null;
            }
        });
        addTearDown(() {
            if (!gate.isCompleted) gate.complete();
            messenger.setMockMethodCallHandler(channel, null);
        });
        void frame(int sequence, {bool keyframe = false}) {
            final packet = videoPacket(sequence: sequence, width: 1670, keyframe: keyframe);
            packet.last = sequence;
            link.emitBinary(packet);
        }

        frame(1, keyframe: true);
        await tester.pump();
        await tester.pump();
        expect(decoded, [1]);
        for (var i = 2; i <= 90; i++) {
            frame(i);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expect(ByteData.sublistView(link.sentBinary.last).getUint32(5, Endian.little), 90);
        expect(link.commands.where((c) => c['cmd'] == 'keyframe'), hasLength(1));
        final left = await tester.startGesture(const Offset(150, 400));
        final right = await tester.startGesture(const Offset(250, 400));
        await left.moveTo(const Offset(50, 400));
        await right.moveTo(const Offset(350, 400));
        await left.up();
        await right.up();
        await tester.pump();
        await tester.dragFrom(const Offset(140, 402), const Offset(60, -36));
        await tester.pump();
        final rect = tester.getRect(find.byKey(const Key('session.texture')));
        expect(rect.width, closeTo(1200, 0.01));
        const point = Offset(93, 315);
        final tap = await tester.startGesture(point);
        await tap.moveBy(const Offset(13, 5));
        await tap.up();
        await tester.pump();
        final batches = link.commands.where((c) => c['cmd'] == 'input').map((c) => c['events'] as List);
        final events = batches.singleWhere((batch) => batch.first['type'] == 'mouseMove');
        final probe = batches.singleWhere((batch) => batch.first['type'] == 'probeTextTarget').single;
        expect(probe['x'], events.first['x']);
        expect(probe['y'], events.first['y']);
        expect(events[0]['type'], 'mouseMove');
        expect(events[0]['x'], closeTo((point.dx - rect.left) / rect.width, 0.0001));
        expect(events[0]['y'], closeTo((point.dy - rect.top) / rect.height, 0.0001));
        expect(events.skip(1), [
            {'type': 'mouseButton', 'button': 'left', 'down': true},
            {'type': 'mouseButton', 'button': 'left', 'down': false},
        ]);
        final marker = find.byKey(const Key('session.tapTarget'));
        expect(tester.getCenter(marker), point);
        expect(link.pending, isEmpty);
        frame(91, keyframe: true);
        frame(92);
        await tester.pump();
        gate.complete();
        await tester.pumpAndSettle();
        expect(decoded, [1, 91, 92]);
        expect(marker, findsNothing);
        expect(link.commands.where((c) => c['cmd'] == 'connect'), hasLength(1));
    });

    testWidgets('expired queued deltas are discarded even when the wire goes quiet', (tester) async {
        final link = await connect(tester);
        const channel = MethodChannel('fusion.desk/video');
        final gate = Completer<void>();
        final decoded = <int>[];
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'createTexture') return 17;
            if (call.method == 'start') return {'hardware': true};
            if (call.method != 'decode') return null;
            decoded.add((call.arguments['bytes'] as Uint8List).last);
            if (decoded.length == 1) await gate.future;
            return true;
        });
        addTearDown(() {
            if (!gate.isCompleted) gate.complete();
            messenger.setMockMethodCallHandler(channel, null);
        });
        void frame(int seq, {bool key = false}) {
            final bytes = videoPacket(sequence: seq, keyframe: key);
            bytes.last = seq;
            link.emitBinary(bytes);
        }
        frame(1, key: true);
        await tester.pump();
        await tester.pump();
        for (var i = 2; i <= 6; i++) {
            frame(i);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        gate.complete();
        await tester.pump();
        expect(decoded, [1]);
        expect(link.commands.where((c) => c['cmd'] == 'keyframe'), hasLength(1));
        expect(ByteData.sublistView(link.sentBinary.last).getUint32(5, Endian.little), 6);
        frame(7);
        frame(8, key: true);
        frame(9);
        await tester.pumpAndSettle();
        expect(decoded, [1, 8, 9]);
        expect(link.commands.where((c) => c['cmd'] == 'connect'), hasLength(1));
    }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.android, TargetPlatform.iOS}));

    testWidgets('a failed decoder reopens on the queued IDR without replaying stale deltas', (tester) async {
        final link = await connect(tester);
        const channel = MethodChannel('fusion.desk/video');
        final first = Completer<bool>();
        final decoded = <int>[];
        var starts = 0;
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'createTexture') return 17;
            if (call.method == 'start') {
                starts++;
                return {'hardware': true};
            }
            if (call.method != 'decode') return null;
            decoded.add((call.arguments['bytes'] as Uint8List).last);
            if (decoded.length == 1) return first.future;
            return starts > 1;
        });
        addTearDown(() {
            if (!first.isCompleted) first.complete(false);
            messenger.setMockMethodCallHandler(channel, null);
        });
        void frame(int seq, {bool key = false}) {
            final bytes = videoPacket(sequence: seq, keyframe: key);
            bytes.last = seq;
            link.emitBinary(bytes);
        }
        frame(1, key: true);
        await tester.pump();
        await tester.pump();
        expect(decoded, [1]);
        frame(2);
        frame(3);
        frame(4, key: true);
        frame(5);
        await tester.pump();
        first.complete(false);
        await tester.pumpAndSettle();
        expect(starts, 2);
        expect(decoded, [1, 4, 5]);
        expect(link.commands.where((c) => c['cmd'] == 'connect'), hasLength(1));
    }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.android, TargetPlatform.iOS}));

    testWidgets('short compressed bursts preserve every reference without requesting an IDR', (tester) async {
        final link = await connect(tester);
        const channel = MethodChannel('fusion.desk/video');
        final gate = Completer<void>();
        final decoded = <int>[];
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'createTexture') return 17;
            if (call.method == 'start') return {'hardware': true};
            if (call.method != 'decode') return null;
            decoded.add((call.arguments['bytes'] as Uint8List).last);
            if (decoded.length == 1) await gate.future;
            return true;
        });
        addTearDown(() {
            if (!gate.isCompleted) gate.complete();
            messenger.setMockMethodCallHandler(channel, null);
        });
        for (var seq = 1; seq <= 8; seq++) {
            final packet = videoPacket(sequence: seq, width: 1670, keyframe: seq == 1);
            packet.last = seq;
            link.emitBinary(packet);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expect(ByteData.sublistView(link.sentBinary.last).getUint32(5, Endian.little), 8);
        gate.complete();
        await tester.pumpAndSettle();
        expect(decoded, [1, 2, 3, 4, 5, 6, 7, 8]);
        expect(link.commands.where((c) => c['cmd'] == 'keyframe'), isEmpty);
    });

    const ios = TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS});

    Map lastProbe(FakeLink link, {String kind = 'probeTextTarget'}) {
        final command = link.commands.last;
        expect(command['cmd'], 'input');
        expect(command['sid'], 7);
        final probe = (command['events'] as List).single as Map;
        expect(probe['type'], kind);
        return probe;
    }

    Future<void> reportTarget(WidgetTester tester, FakeLink link, int id, bool editable, {int ch = 0}) async {
        link.emit({
            'type': 'event',
            'ch': ch,
            'event': {'type': 'textTarget', 'id': id, 'editable': editable, 'preview': false},
        });
        await tester.pump();
        await tester.pump();
    }

    Future<int> tapForTarget(WidgetTester tester, FakeLink link) async {
        await tester.tap(find.byKey(const Key('session.videoTap')));
        await tester.pump();
        final probe = lastProbe(link);
        final click = link.commands[link.commands.length - 2]['events'] as List;
        expect(click, hasLength(3));
        expect(click.first['type'], 'mouseMove');
        expect(click.first['x'], probe['x']);
        expect(click.first['y'], probe['y']);
        expect(probe['stream'], 0);
        return probe['id'] as int;
    }

    testWidgets('iOS keyboard follows only confirmed editable clicks, including zoomed fields', (tester) async {
        final link = await connect(tester);
        final hide = find.byKey(const Key('session.hideKeyboard'));
        final left = await tester.startGesture(const Offset(150, 400));
        final right = await tester.startGesture(const Offset(250, 400));
        await left.moveTo(const Offset(50, 400));
        await right.moveTo(const Offset(350, 400));
        await left.up();
        await right.up();
        await tester.dragFrom(const Offset(140, 402), const Offset(60, -36));
        await tester.pump();
        expect(link.commands.where((c) => c.toString().contains('probeText')), isEmpty);
        final button = await tapForTarget(tester, link);
        await reportTarget(tester, link, button, false);
        expect(hide, findsNothing);
        final field = await tapForTarget(tester, link);
        expect(hide, findsNothing);
        await reportTarget(tester, link, field, true, ch: 1);
        expect(hide, findsNothing);
        await reportTarget(tester, link, field, true);
        expect(hide, findsOneWidget);
        expect(tester.testTextInput.isVisible, isTrue);
        final another = await tapForTarget(tester, link);
        await reportTarget(tester, link, another, true);
        expect(hide, findsOneWidget);
        final desktop = await tapForTarget(tester, link);
        await reportTarget(tester, link, desktop, false);
        expect(hide, findsNothing);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(link.commands.last['events'], [{'type': 'releaseAll'}]);
    }, variant: ios);

    testWidgets('iOS keyboard ignores stale, missing and manually dismissed field replies', (tester) async {
        final link = await connect(tester);
        final hide = find.byKey(const Key('session.hideKeyboard'));
        final first = await tapForTarget(tester, link);
        final second = await tapForTarget(tester, link);
        await reportTarget(tester, link, first, true);
        expect(hide, findsNothing);
        await reportTarget(tester, link, second, false);
        final stale = await tapForTarget(tester, link);
        await tester.pump(const Duration(seconds: 2));
        await reportTarget(tester, link, stale, true);
        expect(hide, findsNothing);
        final field = await tapForTarget(tester, link);
        await reportTarget(tester, link, field, true);
        final next = await tapForTarget(tester, link);
        await tester.tap(hide);
        await tester.pump();
        await reportTarget(tester, link, next, true);
        expect(hide, findsNothing);
        await tester.longPress(find.byKey(const Key('session.videoTap')));
        await tester.pump();
        expect(link.commands.last.toString(), isNot(contains('probeText')));
    }, variant: ios);

    testWidgets('iOS keyboard dismisses after verified remote focus loss and keeps manual override', (tester) async {
        final link = await connect(tester);
        final hide = find.byKey(const Key('session.hideKeyboard'));
        final field = await tapForTarget(tester, link);
        await reportTarget(tester, link, field, true);
        Future<void> focusAfter(int ms, bool editable) async {
            await tester.pump(Duration(milliseconds: ms));
            final check = lastProbe(link, kind: 'probeTextFocus');
            await reportTarget(tester, link, check['id'] as int, editable);
        }
        await focusAfter(1200, false);
        expect(hide, findsOneWidget);
        await focusAfter(350, true);
        expect(hide, findsOneWidget);
        await focusAfter(1200, false);
        await focusAfter(350, false);
        expect(hide, findsNothing);
        await tester.tap(find.byKey(const Key('session.keyboard')));
        await tester.pump();
        final count = link.commands.length;
        await tester.pump(const Duration(seconds: 3));
        expect(hide, findsOneWidget);
        expect(link.commands.skip(count).where((c) => c['cmd'] == 'input'), isEmpty);
        await tester.tap(hide);
        await tester.pump();
    }, variant: ios);

    testWidgets('iOS keyboard stays dismissed after Escape and a background transition', (tester) async {
        final link = await connect(tester);
        final hide = find.byKey(const Key('session.hideKeyboard'));
        final field = await tapForTarget(tester, link);
        await reportTarget(tester, link, field, true);
        await tester.tap(find.byKey(const Key('session.keybar.escape')));
        await tester.pump();
        expect(hide, findsNothing);
        final pending = await tapForTarget(tester, link);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        await reportTarget(tester, link, pending, true);
        expect(hide, findsNothing);
    }, variant: ios);

    testWidgets('iOS drains a full 32-frame wire burst in bounded FIFO groups', (tester) async {
        final link = await connect(tester);
        const channel = MethodChannel('fusion.desk/video');
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final first = Completer<void>();
        final rest = Completer<void>();
        final calls = <int>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'createTexture') return 17;
            if (call.method == 'start') return {'hardware': true};
            if (call.method != 'decode') return null;
            final seq = (call.arguments['bytes'] as Uint8List).last;
            calls.add(seq);
            await (seq == 1 ? first.future : rest.future);
            return true;
        });
        addTearDown(() {
            if (!first.isCompleted) first.complete();
            if (!rest.isCompleted) rest.complete();
            messenger.setMockMethodCallHandler(channel, null);
        });
        void frame(int seq) {
            final bytes = videoPacket(sequence: seq, width: 1670, keyframe: seq == 1);
            bytes.last = seq;
            link.emitBinary(bytes);
        }
        frame(1);
        await tester.pump();
        await tester.pump();
        expect(calls, [1]);
        for (int seq = 2; seq <= 32; seq++) {
            frame(seq);
        }
        await tester.pump(const Duration(milliseconds: 16));
        expect(link.commands.where((c) => c['cmd'] == 'keyframe'), isEmpty);
        expect(ByteData.sublistView(link.sentBinary.last).getUint32(5, Endian.little), 32);
        first.complete();
        await tester.pump();
        // The native decoder is serial. It can accept the next group without
        // waiting for a Flutter round trip per frame, never the whole backlog.
        expect(calls, List.generate(9, (index) => index + 1));
        rest.complete();
        await tester.pumpAndSettle();
        expect(calls, List.generate(32, (index) => index + 1));
        expect(link.commands.where((c) => c['cmd'] == 'keyframe'), isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a silent session requests a fresh frame without reconnecting', (tester) async {
        final link = await connect(tester);
        await tester.pump(const Duration(seconds: 4));
        expect(link.commands.where((c) => c['cmd'] == 'keyframe'), [
            {'cmd': 'keyframe', 'sid': 7, 'stream': 0},
        ]);
        expect(link.commands.where((c) => c['cmd'] == 'connect'), hasLength(1));
    });

    testWidgets('ui logout deletes the native token and returns to login', (tester) async {
        final link = await connect(tester);
        final secure = lastSecure!;
        expect(await secure.read(nativeTokenStorageKey), isNotNull);

        await tester.tap(find.byKey(const Key('session.logout')));
        await tester.pumpAndSettle();

        expect(await secure.read(nativeTokenStorageKey), isNull);
        final field = tester.widget<TextField>(find.byKey(const Key('login.password')));
        expect(field.controller!.text, isEmpty);
        expect(tester.widget<Switch>(find.byKey(const Key('login.rememberPassword'))).value, isFalse);
        expect(link.open, isFalse);
    });

    testWidgets('popping the session shows a reopen banner and the session stays live', (tester) async {
        final link = await connect(tester);
        expect(find.byKey(const Key('session.videoTap')), findsOneWidget);

        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('session.reopen')), findsOneWidget);
        expect(link.open, isTrue);
        expect(find.byKey(const Key('session.videoTap')), findsNothing);

        await tester.tap(find.byKey(const Key('session.reopen')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('session.videoTap')), findsOneWidget);
    });

    testWidgets('controller enables switcher masking at startup', (tester) async {
        final lifecycleCalls = <MethodCall>[];
        const lifecycleChannel = MethodChannel('fusion.desk/lifecycle');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(lifecycleChannel, (call) async {
                lifecycleCalls.add(call);
                return true;
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(lifecycleChannel, null);
        });
        await tester.pumpWidget(FusionDeskController(
            endpoint: endpoint,
            settingsStore: ConnectionSettingsStore(FakeStore()),
            secureStore: FakeStore(),
            initialSettings: settings(),
            authFactory: (ep, s) => FakeAuthClient(ep, s, 'a' * 64),
            linkFactory: (session) async => FakeLink(),
        ));
        await tester.pump();
        await tester.pump();

        final masking = lifecycleCalls
            .where((call) => call.method == 'setObscurePreviews')
            .toList();
        expect(masking, hasLength(1));
        expect(masking.single.arguments, <String, Object>{'enabled': true});
    });

    testWidgets('warm deep link applies the import payload', (tester) async {
        final secure = FakeStore();
        final settingsStore = ConnectionSettingsStore(FakeStore());
        const dlChannel = MethodChannel('fusion.desk/deep_link');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(dlChannel, (call) async => null);
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(dlChannel, null);
        });
        final token = 'a' * 64;
        await tester.pumpWidget(FusionDeskController(
            endpoint: endpoint,
            settingsStore: settingsStore,
            secureStore: secure,
            initialSettings: settings(),
            authFactory: (ep, s) => FakeAuthClient(ep, s, token),
            linkFactory: (session) async => FakeLink(),
        ));
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('login.password')), 'secret');
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pump();
        await tester.pump();
        expect(secure.values[nativeTokenStorageKey], token);

        final newEndpoint = Uri.parse('https://linked.example');
        final cert = 'c' * 64;
        final link = 'fusiondesk://connect?v=1&endpoint='
            '${Uri.encodeQueryComponent(newEndpoint.toString())}'
            '&code=777&cert=$cert';
        final message = const StandardMethodCodec().encodeMethodCall(
            MethodCall('onLink', <String, Object?>{'url': link}),
        );
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            'fusion.desk/deep_link',
            message,
            (_) {},
        );
        await tester.pump();
        await tester.pump();

        expect(secure.values[nativeTokenStorageKey], isNull);
        expect(find.byKey(const Key('login.password')), findsOneWidget);
        final stored = await settingsStore.load();
        expect(stored.endpoint, newEndpoint);
        expect(stored.defaultCode, '777');
    });

    testWidgets('connected IME commit reaches the live input command', (tester) async {
        final link = await connect(tester);
        await tester.tap(find.byKey(const Key('session.keyboard')));
        await tester.pump();
        final message = const JSONMessageCodec().encodeMessage(<String, Object?>{
            'method': 'TextInputClient.updateEditingStateWithDeltas',
            'args': <Object?>[
                -1,
                <String, Object?>{
                    'deltas': <Object?>[
                        <String, Object?>{
                            'oldText': '',
                            'deltaText': 'hello',
                            'deltaStart': 0,
                            'deltaEnd': 0,
                            'selectionBase': 5,
                            'selectionExtent': 5,
                            'selectionAffinity': 'TextAffinity.downstream',
                            'selectionIsDirectional': false,
                            'composingBase': -1,
                            'composingExtent': -1,
                        },
                    ],
                },
            ],
        });
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
                SystemChannels.textInput.name,
                message,
                (_) {},
            );
        await tester.pump();
        expect(link.commands.where((command) => command['cmd'] == 'input').toList(), [
            <String, Object>{
                'cmd': 'input',
                'sid': 7,
                'events': [
                    <String, Object>{'type': 'text', 'text': 'hello'},
                ],
            },
        ]);
    });

    testWidgets('backgrounding releases held remote input', (tester) async {
        final link = await connect(tester);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        link.commands.clear();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        expect(link.commands.where((command) => command['cmd'] == 'input').toList(), [
            <String, Object>{
                'cmd': 'input',
                'sid': 7,
                'events': [
                    <String, Object>{'type': 'releaseAll'},
                ],
            },
        ]);
    });

    testWidgets('hide keyboard releases held input while a display switch is pending', (tester) async {
        final link = await connect(tester);
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                switch (call.method) {
                    case 'createTexture':
                        return 17;
                    case 'start':
                        return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                    case 'decode':
                        return <String, Object>{'accepted': true, 'width': 1920, 'height': 1080};
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        link.emitBinary(videoPacket());
        await tester.pumpAndSettle();
        emitDisplays(link);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.keyboard')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.display.1')).last);
        await tester.pump();
        int releaseCount() => link.commands
            .where((command) => command['cmd'] == 'input')
            .where((command) {
                final events = command['events'] as List<Object?>;
                return events.length == 1 && events.single.toString().contains('releaseAll');
            })
            .length;
        expect(releaseCount(), 1);
        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.keyboard')));
        await tester.pump();
        expect(releaseCount(), 2);
    });

    testWidgets('display menu shows the host display names', (tester) async {
        final link = await connect(tester);
        emitDisplays(link);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        expect(find.text('Main'), findsOneWidget);
        expect(find.text('Studio'), findsOneWidget);
        expect(find.textContaining('Display '), findsNothing);
    });

    testWidgets('display choice is restored after an app restart', (tester) async {
        // Completing an awaited command: a display switch may send several
        // queued commands (input release + view); release every handshake
        // entry until the view command is recorded and nothing is pending.
        Future<void> settleView(FakeLink link) async {
            await tester.runAsync(() async {
                final deadline = DateTime.now().add(const Duration(seconds: 2));
                while (DateTime.now().isBefore(deadline)) {
                    if (link.pending.isNotEmpty) {
                        link.succeed();
                    } else if (link.commands.any((command) => command['cmd'] == 'view')) {
                        return;
                    }
                    await Future<void>.delayed(const Duration(milliseconds: 1));
                }
            });
        }

        final sharedIdentity = <String, String>{};
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                switch (call.method) {
                    case 'createTexture':
                        return 17;
                    case 'start':
                        return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                    case 'decode':
                        return <String, Object>{'accepted': true, 'width': 1920, 'height': 1080};
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        final first = await connect(tester, identityStorage: sharedIdentity);
        emitDisplays(first);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.display.1')).last);
        await tester.pumpAndSettle();
        await settleView(first);
        await tester.pumpAndSettle();
        expect(
            first.commands
                .where((command) => command['cmd'] == 'view')
                .where((command) => (command['streams'] as List<Object?>).first.toString().contains('display: 1'))
                .length,
            1,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        final second = await connect(tester, identityStorage: sharedIdentity);
        emitDisplays(second, current: 0);
        await settleView(second);
        await tester.pumpAndSettle();
        final views = second.commands.where((command) => command['cmd'] == 'view').toList();
        expect(views, isNotEmpty);
        expect((views.last['streams'] as List<Object?>).first.toString().contains('display: 1'), isTrue);
    });

    testWidgets('landscape control requests landscape then restores device orientations', (tester) async {
        await connect(tester);
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
                calls.add(call);
                return null;
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null);
        });
        await tester.tap(find.byKey(const Key('session.landscape')));
        await tester.pump();
        final rotations = calls.where(
            (call) => call.method == 'SystemChrome.setPreferredOrientations',
        ).toList();
        expect(rotations.single.arguments, ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight']);
        await tester.tap(find.byKey(const Key('session.landscape')));
        await tester.pump();
        expect(calls.last.arguments, ['DeviceOrientation.portraitUp', 'DeviceOrientation.portraitDown']);
    });

    testWidgets('leaving the landscape session restores portrait', (tester) async {
        await connect(tester);
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
                calls.add(call);
                return null;
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null);
        });
        await tester.tap(find.byKey(const Key('session.landscape')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.disconnect')));
        await tester.pumpAndSettle();
        expect(calls.where(
            (call) => call.method == 'SystemChrome.setPreferredOrientations',
        ).map((call) => call.arguments).toList(), [
            ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight'],
            ['DeviceOrientation.portraitUp', 'DeviceOrientation.portraitDown'],
        ]);
    });

    testWidgets('reconnecting after disconnect hands off the session again', (tester) async {
        final link = await connect(tester);
        await tester.tap(find.byKey(const Key('session.disconnect')));
        await tester.pumpAndSettle();
        expect(find.byType(ConnectionPage), findsOneWidget);

        await tester.enterText(find.byKey(const Key('connect.code')), '123456');
        await tester.pump();
        await tester.tap(find.byKey(const Key('connect.submit')));
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (link.commands.where((command) => command['cmd'] == 'connect').length < 2 &&
                DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        while (link.pending.isNotEmpty) {
            link.succeed();
        }
        await tester.pumpAndSettle();
        expect(find.byType(SessionPage), findsOneWidget);
    });

    testWidgets('backgrounding pauses reconnect timers and foregrounding resumes attempts', (tester) async {
        tester.view.physicalSize = const Size(1200, 2400);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const identityChannel = MethodChannel('fusion.desk/secure_store');
        final identityValues = <String, String>{};
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(identityChannel, (call) async {
                final arguments = call.arguments as Map<Object?, Object?>?;
                final key = arguments?['key'] as String?;
                switch (call.method) {
                    case 'read':
                        return identityValues[key];
                    case 'write':
                        identityValues[key!] = arguments!['value'] as String;
                        return null;
                    case 'delete':
                        identityValues.remove(key);
                        return null;
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(identityChannel, null);
        });
        final link = FakeLink();
        final timers = <_TestTimer>[];
        var linkCalls = 0;
        await tester.pumpWidget(FusionDeskController(
            endpoint: endpoint,
            settingsStore: ConnectionSettingsStore(FakeStore()),
            secureStore: FakeStore(),
            initialSettings: settings(),
            authFactory: (ep, secure) => FakeAuthClient(ep, secure, 'a' * 64),
            linkFactory: (session) async {
                linkCalls++;
                return link;
            },
            timerFactory: (delay, action) {
                final timer = _TestTimer(delay, action);
                timers.add(timer);
                return timer;
            },
        ));
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('login.password')), 'secret');
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('connect.code')), '123456');
        await tester.pump();
        await tester.tap(find.byKey(const Key('connect.submit')));
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (link.commands.isEmpty && DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.fail('serverLost');
        await tester.pump();
        await tester.pump();
        expect(timers, isNotEmpty);
        expect(timers.last.cancelled, isFalse);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        expect(timers.last.cancelled, isTrue);
        timers.last.fire();
        await tester.pump();
        expect(linkCalls, 1);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (link.commands.length < 2 && DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        expect(link.commands.where((command) => command['cmd'] == 'connect'), hasLength(2));
        link.succeed();
        await tester.pumpAndSettle();
        expect(find.byType(SessionPage), findsOneWidget);
    });

    testWidgets('startup store failure still renders the connection page', (tester) async {
        await tester.pumpWidget(FusionDeskController(
            endpoint: endpoint,
            settingsStore: ConnectionSettingsStore(_ThrowingStore()),
            secureStore: FakeStore(),
            authFactory: (ep, secure) => NativeAuthClient(
                endpoint: ep,
                httpClient: noopHttpClient(),
                secureStore: secure,
                allowInsecureLoopback: true,
            ),
            linkFactory: (session) async => FakeLink(),
        ));
        await tester.pump();
        await tester.pump();
        expect(find.byType(ConnectionPage), findsOneWidget);
    });

    testWidgets('production link factory connects with the live session token', (tester) async {
        FakeLink? captured;
        AuthSession? usedSession;
        final token = 'a' * 64;
        await tester.pumpWidget(FusionDeskController(
            endpoint: endpoint,
            settingsStore: ConnectionSettingsStore(FakeStore()),
            secureStore: FakeStore(),
            initialSettings: settings(),
            authFactory: (ep, secure) => FakeAuthClient(ep, secure, token),
            linkFactory: (session) async {
                usedSession = session;
                captured = FakeLink();
                return captured!;
            },
        ));
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('login.password')), 'secret');
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('connect.code')), '123456');
        await tester.pump();
        await tester.tap(find.byKey(const Key('connect.submit')));
        await tester.pump();
        await tester.pump();
        expect(captured, isNotNull, reason: 'link factory was not invoked');
        expect(usedSession, isNotNull);
        expect(usedSession!.token, token);
    });

    testWidgets('dispose during delayed texture creation has no asynchronous errors', (tester) async {
        const videoChannel = MethodChannel('fusion.desk/video');
        final creating = Completer<int?>();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                if (call.method == 'createTexture') {
                    return creating.future;
                }
                return null;
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        const identityChannel = MethodChannel('fusion.desk/secure_store');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(identityChannel, (call) async => null);
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(identityChannel, null);
        });
        final link = FakeLink();
        await tester.pumpWidget(FusionDeskController(
            endpoint: endpoint,
            settingsStore: ConnectionSettingsStore(FakeStore()),
            secureStore: FakeStore(),
            initialSettings: settings(),
            authFactory: (ep, secure) => FakeAuthClient(ep, secure, 'a' * 64),
            linkFactory: (session) async => link,
        ));
        await tester.pump();
        await tester.enterText(find.byKey(const Key('login.password')), 'secret');
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('connect.code')), '123456');
        await tester.pump();
        await tester.tap(find.byKey(const Key('connect.submit')));
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (link.pending.isEmpty && DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.succeed();
        await tester.pump();
        link.emitBinary(videoPacket());
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (link.sentBinary.isEmpty && DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        await tester.pumpWidget(const SizedBox.shrink());
        creating.complete(17);
        await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        expect(tester.takeException(), isNull);
    });

    testWidgets('display selector replaces stream zero without reconnecting', (tester) async {
        final link = await connect(tester);
        emitDisplays(link);
        await tester.pump();
        link.commands.clear();

        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.display.1')).last);
        await tester.pump();
        link.succeed();
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (!link.commands.any((command) => command['cmd'] == 'view') &&
                DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.succeed();
        await tester.pumpAndSettle();
        emitDisplays(link, current: 1, type: 'displays');
        await tester.pumpAndSettle();

        expect(link.commands.where((command) => command['cmd'] == 'view'), <Map<String, Object>>[
            <String, Object>{
                'cmd': 'view',
                'sid': 7,
                'streams': <Object>[
                    <String, Object>{'display': 1, 'maxShort': 0},
                ],
            },
        ]);
        expect(find.byType(SessionPage), findsOneWidget);
        expect(find.byKey(const Key('session.disconnect')), findsOneWidget);
        expect(find.byKey(const Key('session.keyboard')), findsOneWidget);
    });

    testWidgets('reselecting the current display does not gate the current frame', (tester) async {
        final link = await connect(tester);
        const videoChannel = MethodChannel('fusion.desk/video');
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call);
                if (call.method == 'createTexture') {
                    return 17;
                }
                if (call.method == 'start') {
                    return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                }
                if (call.method == 'decode') {
                    return <String, Object>{'accepted': true, 'width': 1920, 'height': 1080};
                }
                return null;
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        link.emitBinary(videoPacket());
        await tester.pumpAndSettle();
        emitDisplays(link);
        await tester.pump();

        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.display.0')).last);
        await tester.pumpAndSettle();
        link.emitBinary(videoPacket(sequence: 2, keyframe: false));
        await tester.pumpAndSettle();

        expect(link.commands.where((command) => command['cmd'] == 'view'), isEmpty);
        expect(calls.where((call) => call.method == 'decode'), hasLength(2));
    });

    testWidgets('missing display confirmation restores media and input after timeout', (tester) async {
        final link = await connect(tester);
        const videoChannel = MethodChannel('fusion.desk/video');
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call);
                if (call.method == 'createTexture') {
                    return 17;
                }
                if (call.method == 'start') {
                    return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                }
                if (call.method == 'decode') {
                    return <String, Object>{'accepted': true, 'width': 1920, 'height': 1080};
                }
                return null;
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        link.emitBinary(videoPacket());
        await tester.pumpAndSettle();
        emitDisplays(link);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.display.1')).last);
        await tester.pump();
        link.succeed();
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (!link.commands.any((command) => command['cmd'] == 'view') &&
                DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.succeed();
        await tester.pump();
        link.commands.clear();
        link.emitBinary(videoPacket(sequence: 2));
        await tester.pump(const Duration(milliseconds: 20));
        link.emitBinary(videoPacket(sequence: 3, keyframe: false));

        await tester.pump(const Duration(seconds: 3));
        await tester.tap(find.byKey(const Key('session.texture')));
        await tester.pump();
        expect(link.commands.where((command) => command['cmd'] == 'input'), isNotEmpty);
        link.emitBinary(videoPacket(sequence: 4, keyframe: false));
        link.emitBinary(videoPacket(sequence: 5));
        link.emitBinary(videoPacket(sequence: 6, keyframe: false));
        await tester.pumpAndSettle();

        final decoded = calls.where((call) => call.method == 'decode').toList();
        expect(decoded, hasLength(3));
        expect(annexBHasKeyframe(decoded[1].arguments['bytes'] as Uint8List), isTrue);
        expect(annexBHasKeyframe(decoded[2].arguments['bytes'] as Uint8List), isFalse);
    });

    testWidgets('display switch drops queued old frames and restarts at a keyframe', (tester) async {
        final link = await connect(tester);
        final decoding = Completer<void>();
        final calls = <MethodCall>[];
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call);
                switch (call.method) {
                    case 'createTexture':
                        return 17;
                    case 'start':
                        return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                    case 'decode':
                        if (calls.where((entry) => entry.method == 'decode').length == 1) {
                            await decoding.future;
                        }
                        return <String, Object>{
                            'accepted': true,
                            'width': calls.where((entry) => entry.method == 'start').last.arguments['width'],
                            'height': calls.where((entry) => entry.method == 'start').last.arguments['height'],
                        };
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        link.emitBinary(videoPacket(sequence: 1, keyframe: true));
        await tester.pump();
        emitDisplays(link);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.display.1')).last);
        await tester.pump();
        link.succeed();
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (!link.commands.any((command) => command['cmd'] == 'view') &&
                DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.succeed();
        await tester.pumpAndSettle();
        expect(link.commands.where((command) => command['cmd'] == 'view'), hasLength(1));
        link.emitBinary(videoPacket(sequence: 2, keyframe: true));
        emitDisplays(link, current: 1, type: 'displays');
        await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.pump();
        link.emitBinary(videoPacket(sequence: 3, keyframe: false));
        link.emitBinary(videoPacket(sequence: 4, width: 2560, height: 1440, keyframe: true));
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (!decoding.isCompleted && DateTime.now().isBefore(deadline)) {
                decoding.complete();
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
            while (calls.where((call) => call.method == 'decode').length < 2 &&
                DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        await tester.pumpAndSettle();

        final decoded = calls.where((call) => call.method == 'decode').toList();
        expect(decoded, hasLength(2));
        final newBytes = decoded.last.arguments['bytes'] as Uint8List;
        expect(annexBHasKeyframe(newBytes), isTrue);
        expect(calls.where((call) => call.method == 'start'), hasLength(2));
        final restart = calls.where((call) => call.method == 'start').last;
        expect(restart.arguments, <String, Object>{
            'width': 2560,
            'height': 1440,
            'codec': 'h264',
        });
        expect(find.byType(SessionPage), findsOneWidget);
        final texture = tester.getRect(find.byKey(const Key('session.texture')));
        expect(texture.width / texture.height, closeTo(2560 / 1440, 0.001));
    }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.android, TargetPlatform.iOS}));

    testWidgets('late display confirmation restarts the decoder after timeout', (tester) async {
        final link = await connect(tester);
        final calls = <MethodCall>[];
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call);
                if (call.method == 'createTexture') {
                    return 17;
                }
                if (call.method == 'start') {
                    return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                }
                if (call.method == 'decode') {
                    return <String, Object>{'accepted': true, 'width': 1920, 'height': 1080};
                }
                return null;
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        link.emitBinary(videoPacket());
        await tester.pumpAndSettle();
        emitDisplays(link);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.display.1')).last);
        await tester.pump();
        while (link.pending.isNotEmpty) {
            link.succeed();
        }
        await tester.pump();
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (!link.commands.any((command) => command['cmd'] == 'view') &&
                DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.succeed();
        // Let the 3-second confirmation timer fire before the host confirms.
        await tester.pump(const Duration(seconds: 4));
        // Late confirmation arrives after the timeout already cleared pending.
        emitDisplays(link, current: 1, type: 'displays');
        await tester.pump();
        // Same size, same codec: only a confirmation-driven restart explains
        // a second native start.
        link.emitBinary(videoPacket(sequence: 2));
        await tester.pumpAndSettle();

        expect(calls.where((call) => call.method == 'start'), hasLength(2));
        expect(calls.where((call) => call.method == 'decode'), hasLength(2));
    });

    testWidgets('late display confirmation still restarts at a keyframe', (tester) async {
        final link = await connect(tester);
        final calls = <MethodCall>[];
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call);
                if (call.method == 'createTexture') {
                    return 17;
                }
                if (call.method == 'start') {
                    return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                }
                if (call.method == 'decode') {
                    return <String, Object>{'accepted': true, 'width': 2560, 'height': 1440};
                }
                return null;
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        link.emitBinary(videoPacket());
        await tester.pumpAndSettle();
        emitDisplays(link);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.display.1')).last);
        await tester.pump();
        link.succeed();
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (!link.commands.any((command) => command['cmd'] == 'view') &&
                DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.succeed();
        await tester.pump(const Duration(seconds: 3));
        await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 3100));
        });
        await tester.pump();
        link.emitBinary(videoPacket(sequence: 2));
        await tester.pumpAndSettle();
        expect(calls.where((call) => call.method == 'decode'), hasLength(2));
        link.commands.clear();

        emitDisplays(link, current: 1, type: 'displays');
        await tester.pump();
        link.emitBinary(videoPacket(sequence: 3, width: 2560, height: 1440, keyframe: false));
        link.emitBinary(videoPacket(sequence: 4, width: 2560, height: 1440));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.texture')));
        await tester.pump();

        expect(link.commands.where((command) => command['cmd'] == 'input'), isNotEmpty);
        expect(calls.where((call) => call.method == 'start'), hasLength(2));
        final decoded = calls.where((call) => call.method == 'decode').toList();
        expect(decoded, hasLength(3));
        expect(annexBHasKeyframe(decoded.last.arguments['bytes'] as Uint8List), isTrue);
        final texture = tester.getRect(find.byKey(const Key('session.texture')));
        expect(texture.width / texture.height, closeTo(2560 / 1440, 0.001));
    });

    testWidgets('failed display switch resumes the current decoder at its next keyframe', (
        tester,
    ) async {
        final link = await connect(tester);
        final calls = <MethodCall>[];
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call);
                switch (call.method) {
                    case 'createTexture':
                        return 17;
                    case 'start':
                        return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                    case 'decode':
                        return <String, Object>{'accepted': true, 'width': 1920, 'height': 1080};
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        link.emitBinary(videoPacket());
        await tester.pumpAndSettle();
        emitDisplays(link);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.display.1')).last);
        await tester.pump();
        link.succeed();
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (!link.commands.any((command) => command['cmd'] == 'view') &&
                DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.fail('failed');
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (calls.where((call) => call.method == 'decode').isEmpty &&
                DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        await tester.pumpAndSettle();
        link.emitBinary(videoPacket(sequence: 2, keyframe: false));
        link.emitBinary(videoPacket(sequence: 3));
        await tester.pumpAndSettle();
        final decoded = calls.where((call) => call.method == 'decode').toList();
        expect(decoded, hasLength(2));
        expect(annexBHasKeyframe(decoded.last.arguments['bytes'] as Uint8List), isTrue);
        expect(calls.where((call) => call.method == 'start'), hasLength(1));
        expect(link.commands.where((command) => command['cmd'] == 'connect'), hasLength(1));
    });

    testWidgets('display switch gates positional input until host confirmation', (tester) async {
        final link = await connect(tester);
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                if (call.method == 'createTexture') {
                    return 17;
                }
                if (call.method == 'start') {
                    return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                }
                if (call.method == 'decode') {
                    return <String, Object>{'accepted': true, 'width': 1920, 'height': 1080};
                }
                return null;
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        link.emitBinary(videoPacket());
        await tester.pumpAndSettle();
        emitDisplays(link);
        await tester.pump();
        link.commands.clear();
        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.display.1')).last);
        await tester.pump();
        link.succeed();
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (!link.commands.any((command) => command['cmd'] == 'view') &&
                DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.succeed();
        await tester.pumpAndSettle();
        link.commands.clear();

        await tester.tap(find.byKey(const Key('session.texture')));
        await tester.pump();
        expect(link.commands.where((command) => command['cmd'] == 'input'), isEmpty);

        emitDisplays(link, current: 1, type: 'displays');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.texture')));
        await tester.pump();
        expect(link.commands.where((command) => command['cmd'] == 'input'), isNotEmpty);
    });

    testWidgets('same-size displays switch back without reconnecting or reusing stale frames', (
        tester,
    ) async {
        final link = await connect(tester);
        final calls = <MethodCall>[];
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call);
                switch (call.method) {
                    case 'createTexture':
                        return 17;
                    case 'start':
                        return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                    case 'decode':
                        return <String, Object>{'accepted': true, 'width': 1920, 'height': 1080};
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        link.emitBinary(videoPacket(sequence: 1));
        await tester.pumpAndSettle();
        emitDisplays(link);
        await tester.pump();

        for (final target in <int>[1, 0]) {
            await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
            await tester.pump();
            await tester.tap(find.byKey(const Key('session.displays')));
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(Key('session.display.$target')).last);
            await tester.pump();
            link.succeed();
            await tester.runAsync(() async {
                final deadline = DateTime.now().add(const Duration(seconds: 2));
                final wanted = target == 1 ? 1 : 2;
                while (link.commands.where((command) => command['cmd'] == 'view').length < wanted &&
                    DateTime.now().isBefore(deadline)) {
                    await Future<void>.delayed(const Duration(milliseconds: 1));
                }
            });
            await tester.pump();
            link.succeed();
            await tester.pumpAndSettle();
            link.emitBinary(videoPacket(sequence: target == 1 ? 2 : 4));
            await tester.pumpAndSettle();
            expect(calls.where((call) => call.method == 'decode'), hasLength(target == 1 ? 1 : 2));
            emitDisplays(link, current: target, type: 'displays');
            await tester.pump();
            link.emitBinary(videoPacket(sequence: target == 1 ? 3 : 5, keyframe: false));
            link.emitBinary(videoPacket(sequence: target == 1 ? 4 : 6));
            await tester.pumpAndSettle();
            final decoded = calls.where((call) => call.method == 'decode').toList();
            expect(decoded, hasLength(target == 1 ? 2 : 3));
            expect(annexBHasKeyframe(decoded.last.arguments['bytes'] as Uint8List), isTrue);
            await tester.runAsync(() async {
                final deadline = DateTime.now().add(const Duration(seconds: 2));
                while (link.pending.isNotEmpty && DateTime.now().isBefore(deadline)) {
                    link.succeed();
                    await Future<void>.delayed(const Duration(milliseconds: 1));
                }
            });
        }

        expect(calls.where((call) => call.method == 'start'), hasLength(3));
        expect(calls.where((call) => call.method == 'createTexture'), hasLength(1));
        expect(calls.where((call) => call.method == 'destroyTexture'), isEmpty);
        expect(link.commands.where((command) => command['cmd'] == 'connect'), hasLength(1));
        expect(link.commands.where((command) => command['cmd'] == 'view'), hasLength(2));
        expect(find.byType(SessionPage), findsOneWidget);
    });

    testWidgets('display switch before the first frame still starts decoding at a keyframe', (tester) async {
        final link = await connect(tester);
        final calls = <MethodCall>[];
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call);
                switch (call.method) {
                    case 'createTexture':
                        return 17;
                    case 'start':
                        return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                    case 'decode':
                        return <String, Object>{'accepted': true, 'width': 1920, 'height': 1080};
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        emitDisplays(link);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.display.1')).last);
        await tester.pump();
        link.succeed();
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (!link.commands.any((command) => command['cmd'] == 'view') &&
                DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.succeed();
        await tester.pumpAndSettle();
        emitDisplays(link, current: 1, type: 'displays');
        await tester.pump();
        link.emitBinary(videoPacket(width: 2560, height: 1440));
        await tester.pumpAndSettle();

        expect(calls.map((call) => call.method), ['createTexture', 'start', 'decode']);
        expect(calls.where((call) => call.method == 'start').single.arguments, <String, Object>{
            'width': 2560,
            'height': 1440,
            'codec': 'h264',
        });
        expect(tester.widget<Texture>(find.byKey(const Key('session.texture'))).textureId, 17);
        expect(find.byType(SessionPage), findsOneWidget);
    });

    testWidgets('different-size display restart preserves HEVC codec', (tester) async {
        final link = await connect(tester);
        final calls = <MethodCall>[];
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call);
                switch (call.method) {
                    case 'createTexture':
                        return 17;
                    case 'start':
                        return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                    case 'decode':
                        return <String, Object>{'accepted': true, 'width': 1920, 'height': 1080};
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        link.emitBinary(videoPacket(codec: 1));
        await tester.pumpAndSettle();
        emitDisplays(link);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.display.1')).last);
        await tester.pump();
        // Drain pending replies: the fire-and-forget videoTap input
        // completer and the awaited releaseAll completer both sit in
        // the FIFO, and selectDisplay cannot proceed until both resolve.
        while (link.pending.isNotEmpty) {
            link.succeed();
        }
        await tester.pump();
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (!link.commands.any((command) => command['cmd'] == 'view') &&
                DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.succeed();
        await tester.pumpAndSettle();
        emitDisplays(link, current: 1, type: 'displays');
        await tester.pump();
        link.emitBinary(videoPacket(sequence: 2, width: 2560, height: 1440, codec: 1));
        await tester.pumpAndSettle();

        final started = calls.where((call) => call.method == 'start').toList();
        expect(started, hasLength(2));
        expect(started.last.arguments, <String, Object>{
            'width': 2560,
            'height': 1440,
            'codec': 'h265',
        });
        final decoded = calls.where((call) => call.method == 'decode').toList();
        expect(decoded, hasLength(2));
        expect(annexBHasKeyframe(decoded.last.arguments['bytes'] as Uint8List, codec: VideoCodec.h265), isTrue);
    });

    testWidgets('same-size codec transitions restart with the incoming codec', (tester) async {
        final link = await connect(tester);
        final calls = <MethodCall>[];
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call);
                switch (call.method) {
                    case 'createTexture':
                        return 17;
                    case 'start':
                        return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                    case 'decode':
                        final start = calls.where((call) => call.method == 'start').last;
                        return <String, Object>{
                            'accepted': true,
                            'width': start.arguments['width'],
                            'height': start.arguments['height'],
                        };
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        var sequence = 1;
        for (final codec in <int>[0, 1, 0]) {
            final targetDisplay = codec == 1 ? 1 : 0;
            if (codec == 0 && sequence == 1) {
                link.emitBinary(videoPacket(sequence: sequence++, codec: codec));
                await tester.pumpAndSettle();
                emitDisplays(link);
                await tester.pump();
            } else {
                await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
                await tester.pump();
                await tester.tap(find.byKey(const Key('session.displays')));
                await tester.pumpAndSettle();
                await tester.tap(find.byKey(Key('session.display.$targetDisplay')).last);
                await tester.pump();
                // Drain pending replies: the fire-and-forget videoTap input
                // completer and the awaited releaseAll completer both sit in
                // the FIFO, and selectDisplay cannot proceed until both resolve.
                while (link.pending.isNotEmpty) {
                    link.succeed();
                }
                await tester.pump();
                await tester.runAsync(() async {
                    final deadline = DateTime.now().add(const Duration(seconds: 2));
                    while (!link.commands.any((command) => command['cmd'] == 'view') &&
                        DateTime.now().isBefore(deadline)) {
                        await Future<void>.delayed(const Duration(milliseconds: 1));
                    }
                });
                expect(link.commands.where((command) => command['cmd'] == 'view'), isNotEmpty);
                link.succeed();
                await tester.pumpAndSettle();
                emitDisplays(link, current: targetDisplay, type: 'displays');
                await tester.pump();
                link.emitBinary(videoPacket(sequence: sequence++, codec: codec));
                await tester.pumpAndSettle();
            }
        }

        expect(calls.where((call) => call.method == 'start').map((call) => call.arguments).toList(), [
            <String, Object>{'width': 1920, 'height': 1080, 'codec': 'h264'},
            <String, Object>{'width': 1920, 'height': 1080, 'codec': 'h265'},
            <String, Object>{'width': 1920, 'height': 1080, 'codec': 'h264'},
        ]);
        final decoded = calls.where((call) => call.method == 'decode').toList();
        expect(decoded, hasLength(3));
        expect(annexBHasKeyframe(decoded[1].arguments['bytes'] as Uint8List, codec: VideoCodec.h265), isTrue);
        expect(annexBHasKeyframe(decoded[2].arguments['bytes'] as Uint8List, codec: VideoCodec.h264), isTrue);
    });

    testWidgets('same-size HEVC displays restart without losing codec', (tester) async {
        final link = await connect(tester);
        final calls = <MethodCall>[];
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call);
                switch (call.method) {
                    case 'createTexture':
                        return 17;
                    case 'start':
                        return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                    case 'decode':
                        return <String, Object>{'accepted': true, 'width': 1920, 'height': 1080};
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        link.emitBinary(videoPacket(codec: 1));
        await tester.pumpAndSettle();
        emitDisplays(link);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.videoTap')), warnIfMissed: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('session.displays')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session.display.1')).last);
        await tester.pump();
        // Drain pending replies: the fire-and-forget videoTap input
        // completer and the awaited releaseAll completer both sit in
        // the FIFO, and selectDisplay cannot proceed until both resolve.
        while (link.pending.isNotEmpty) {
            link.succeed();
        }
        await tester.pump();
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (!link.commands.any((command) => command['cmd'] == 'view') &&
                DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.succeed();
        await tester.pumpAndSettle();
        emitDisplays(link, current: 1, type: 'displays');
        await tester.pump();
        link.emitBinary(videoPacket(sequence: 2, codec: 1));
        await tester.pumpAndSettle();

        final started = calls.where((call) => call.method == 'start').toList();
        expect(started, hasLength(2));
        expect(started.last.arguments['codec'], 'h265');
        expect(calls.where((call) => call.method == 'decode'), hasLength(2));
    });

    testWidgets('codec gate drops h265 packets before decoder start', (tester) async {
        final link = await connect(tester, codecGate: (codec) => codec != VideoCodec.h265);
        final calls = <MethodCall>[];
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call);
                switch (call.method) {
                    case 'createTexture':
                        return 17;
                    case 'start':
                        return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                    case 'decode':
                        return <String, Object>{'accepted': true, 'width': 1920, 'height': 1080};
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        link.emitBinary(videoPacket(sequence: 1, codec: 1));
        await tester.pumpAndSettle();
        expect(calls.where((call) => call.method == 'start'), isEmpty);
        expect(calls.where((call) => call.method == 'decode'), isEmpty);
        // An allowed codec still reaches the decoder.
        link.emitBinary(videoPacket(sequence: 2, codec: 0));
        await tester.pumpAndSettle();
        final started = calls.where((call) => call.method == 'start').toList();
        expect(started, hasLength(1));
        expect(started.single.arguments['codec'], 'h264');
    });

    testWidgets('default gate rejects av1 without an injected gate', (tester) async {
        final link = await connect(tester);
        final calls = <MethodCall>[];
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call);
                switch (call.method) {
                    case 'createTexture':
                        return 17;
                    case 'start':
                        return <String, Object>{'hardware': true, 'decoderName': 'fake-hardware'};
                    case 'decode':
                        return <String, Object>{'accepted': true, 'width': 1920, 'height': 1080};
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        link.emitBinary(videoPacket(sequence: 1, codec: 2));
        await tester.pumpAndSettle();
        expect(calls.where((call) => call.method == 'start'), isEmpty);
        expect(calls.where((call) => call.method == 'decode'), isEmpty);
    });

    testWidgets('first frame makes the connected session render its texture', (tester) async {
        final link = FakeLink();
        final calls = <String>[];
        const videoChannel = MethodChannel('fusion.desk/video');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(videoChannel, (call) async {
                calls.add(call.method);
                switch (call.method) {
                    case 'createTexture':
                        return 17;
                    case 'start':
                        return {'hardware': true, 'decoderName': 'fake-hardware'};
                    case 'decode':
                        return true;
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(videoChannel, null);
        });
        const identityChannel = MethodChannel('fusion.desk/secure_store');
        final identityValues = <String, String>{};
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(identityChannel, (call) async {
                final arguments = call.arguments as Map<Object?, Object?>?;
                final key = arguments?['key'] as String?;
                switch (call.method) {
                    case 'read':
                        return identityValues[key];
                    case 'write':
                        identityValues[key!] = arguments!['value'] as String;
                        return null;
                    case 'delete':
                        identityValues.remove(key);
                        return null;
                    default:
                        return null;
                }
            });
        addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(identityChannel, null);
        });
        await tester.pumpWidget(FusionDeskController(
            endpoint: endpoint,
            settingsStore: ConnectionSettingsStore(FakeStore()),
            secureStore: FakeStore(),
            initialSettings: settings(),
            authFactory: (ep, secure) => FakeAuthClient(ep, secure, 'a' * 64),
            linkFactory: (session) async => link,
        ));
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('login.password')), 'secret');
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pump();
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('connect.code')), '123456');
        await tester.pump();
        await tester.tap(find.byKey(const Key('connect.submit')));
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (link.pending.isEmpty && DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        link.succeed();
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(find.byType(SessionPage), findsOneWidget);
        expect(find.byKey(const Key('session.texture'), skipOffstage: false), findsNothing);

        // iOS returns only a boolean decode acknowledgement.
        link.emitBinary(videoPacket(width: 1670, height: 1080));
        await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (link.sentBinary.isEmpty && DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
            }
        });
        await tester.pump();
        await tester.pump();
        await tester.pump();

        final textureFinder = find.byKey(const Key('session.texture'), skipOffstage: false);
        expect(find.byType(SessionPage, skipOffstage: false), findsOneWidget);
        expect(calls.indexOf('start'), lessThan(calls.indexOf('decode')), reason: 'method order: $calls');
        expect(calls, orderedEquals(['createTexture', 'start', 'decode']));
        expect(calls.where((method) => method == 'decode'), hasLength(1));
        expect(textureFinder, findsOneWidget);
        expect(tester.widget<Texture>(textureFinder).textureId, 17);
        expect(tester.getSize(textureFinder).aspectRatio, closeTo(1670 / 1080, 0.001));
        await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('sign out revokes the session and restores the masked password', (tester) async {
        final link = await connect(tester, rememberPassword: true);
        final secure = lastSecure!;
        await tester.tap(find.byKey(const Key('session.logout')));
        await tester.pumpAndSettle();
        expect(link.open, isFalse);
        expect(await secure.read(nativeTokenStorageKey), isNull);
        expect(await ConnectionSettingsStore(secure).readPassword(endpoint, ''), testPassword);
        expect(find.byKey(const Key('connect.submit')), findsNothing);
        final field = tester.widget<TextField>(find.byKey(const Key('login.password')));
        expect(field.obscureText, isTrue);
        expect(field.controller!.text, testPassword);
        expect(tester.widget<Switch>(find.byKey(const Key('login.rememberPassword'))).value, isTrue);
    });

    testWidgets('restart after sign out honors both remember and forget', (tester) async {
        await connect(tester,
            rememberPassword: true,
            savedSettings: settings().copyWith(certSha256: 'ab' * 32),
        );
        final secure = lastSecure!;
        await tester.tap(find.byKey(const Key('session.logout')));
        await tester.pumpAndSettle();

        Future<void> restart() async {
            await tester.pumpWidget(const SizedBox.shrink());
            final store = ConnectionSettingsStore(secure);
            final initial = await store.load();
            await tester.pumpWidget(FusionDeskController(
                endpoint: initial.endpoint!,
                settingsStore: store,
                secureStore: secure,
                initialSettings: initial,
                authFactory: (ep, store) => FakeAuthClient(ep, store, 'a' * 64),
            ));
            await tester.pumpAndSettle();
            expect(await secure.read(nativeTokenStorageKey), isNull);
        }

        final field = find.byKey(const Key('login.password'));
        final toggle = find.byKey(const Key('login.rememberPassword'));
        await restart();
        expect(tester.widget<TextField>(field).obscureText, isTrue);
        expect(tester.widget<TextField>(field).controller!.text, testPassword);
        expect(tester.widget<Switch>(toggle).value, isTrue);

        await tester.tap(toggle);
        await tester.pumpAndSettle();
        await restart();
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        expect(tester.widget<Switch>(toggle).value, isFalse);
    });

    testWidgets('an import with a new pin discards autofill even at the same address', (tester) async {
        final store = ConnectionSettingsStore(FakeStore());
        await store.rememberPassword(endpoint, '', 'previous');
        await tester.pumpWidget(FusionDeskController(
            endpoint: endpoint,
            settingsStore: store,
            initialSettings: settings(),
            secureStore: FakeStore(),
        ));
        await tester.pumpAndSettle();
        final field = find.byKey(const Key('login.password'));
        expect(tester.widget<TextField>(field).controller!.text, 'previous');
        final link = 'fusiondesk://connect?v=1&endpoint='
            '${Uri.encodeQueryComponent(endpoint.toString())}&code=42&cert=${'a' * 64}';
        final state = tester.state(find.byType(FusionDeskController));
        await (state as dynamic).debugImportText(link);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        expect(tester.widget<Switch>(find.byKey(const Key('login.rememberPassword'))).value, isFalse);
    });

    testWidgets('import clears the previous session and stored token', (tester) async {
        final secure = FakeStore();
        final token = 'a' * 64;
        await tester.pumpWidget(FusionDeskController(
            endpoint: endpoint,
            settingsStore: ConnectionSettingsStore(FakeStore()),
            secureStore: secure,
            initialSettings: settings(),
            authFactory: (ep, s) => FakeAuthClient(ep, s, token),
            linkFactory: (session) async => FakeLink(),
        ));
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('login.password')), 'secret');
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pump();
        await tester.pump();
        expect(secure.values[nativeTokenStorageKey], token);

        final newEndpoint = Uri.parse('https://other.example');
        final cert = 'b' * 64;
        final link = 'fusiondesk://connect?v=1&endpoint='
            '${Uri.encodeQueryComponent(newEndpoint.toString())}'
            '&code=999&cert=$cert';
        await tester.runAsync(() async {
            final state = tester.state(find.byType(FusionDeskController));
            await (state as dynamic).debugImportText(link);
        });
        await tester.pump();
        await tester.pump();

        expect(secure.values[nativeTokenStorageKey], isNull);
        expect(find.byKey(const Key('login.password')), findsOneWidget);
    });
}

void emitDisplays(FakeLink link, {int current = 0, String type = 'hello'}) {
    link.emit(<String, dynamic>{
        'type': 'event',
        'event': <String, dynamic>{
            'type': type,
            'displays': <Object>[
                <String, Object>{
                    'index': 0,
                    'name': 'Main',
                    'width': 1920,
                    'height': 1080,
                    'primary': true,
                },
                <String, Object>{
                    'index': 1,
                    'name': 'Studio',
                    'width': 2560,
                    'height': 1440,
                },
            ],
            'current': current,
            'shown': <int>[current],
        },
    });
}

Uint8List videoPacket({
    int sequence = 1,
    int width = 1920,
    int height = 1080,
    bool keyframe = true,
    int codec = 0,
}) {
    final bytes = Uint8List(36);
    final data = ByteData.sublistView(bytes);
    data.setUint32(0, 7, Endian.little);
    bytes[4] = 1;
    bytes[5] = keyframe ? 1 : 0;
    bytes[6] = codec;
    bytes[7] = 24;
    data.setUint32(8, sequence, Endian.little);
    data.setUint16(12, width, Endian.little);
    data.setUint16(14, height, Endian.little);
    bytes[16] = 0;
    bytes.setRange(28, 32, const [0, 0, 0, 1]);
    bytes[32] = keyframe
        ? (codec == 1 ? 0x26 : 0x65)
        : (codec == 1 ? 0x02 : 0x41);
    return bytes;
}

final class _ThrowingStore implements SecureStore {
    @override
    Future<String?> read(String key) async => throw StateError('secure store unavailable');

    @override
    Future<void> write(String key, String value) async {}

    @override
    Future<void> delete(String key) async {}
}

final class _TestTimer implements SessionTimer {
    _TestTimer(this.delay, this.onFire);

    final Duration delay;
    final void Function() onFire;
    bool cancelled = false;

    @override
    void cancel() {
        cancelled = true;
    }

    void fire() {
        if (!cancelled) {
            onFire();
        }
    }
}
