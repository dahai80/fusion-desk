import 'dart:async';

import 'package:flutter/foundation.dart';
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

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  debugPrint('simulator: standalone local SessionPage harness; no remote session');
  final link = LocalLink();
  final ime = ImeBridge();
  final viewportScale = ValueNotifier<double>(1);
  var lastScale = 1.0;
  final input = InputController(
    mapper: ViewportMapper(videoWidth: 1920, videoHeight: 1080),
    ime: ime,
    onViewportTransform: (scaleDelta, panDelta) {
      lastScale *= scaleDelta;
      viewportScale.value = lastScale;
      debugPrint('simulator: local viewport scale=${lastScale.toStringAsFixed(4)}');
    },
  );
  final coordinator = SessionCoordinator(
    linkFactory: () async => link,
    identity: HostIdentityStore(MemoryStore()),
  );
  final textureId = ValueNotifier<int?>(null);
  final emittedEventCount = ValueNotifier<int>(0);
  await coordinator.connect('123456');
  runApp(
    MaterialApp(
      theme: fusionTheme(Brightness.light),
      home: Stack(
        children: [
          const Positioned(
            top: 160,
            left: 12,
            right: 12,
            child: IgnorePointer(
              child: Text(
                'Local input harness — no remote video',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFFE5E7EB), fontSize: 16),
              ),
            ),
          ),
          SessionPage(
            strings: UiStrings(UiLocale.en),
            coordinator: coordinator,
            input: input,
            ime: ime,
            textureId: textureId,
            readStatistics: () => VideoStatistics(),
            onInputEvents: (inputEvents) {
              emittedEventCount.value += inputEvents.length;
              debugPrint('simulator: emitted ${inputEvents.length} input events');
            },
            onDisconnect: () {},
            onLogout: () {},
            onOpenDiagnostics: () {},
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: IgnorePointer(
              child: Column(
                children: [
                  ValueListenableBuilder<double>(
                    valueListenable: viewportScale,
                    builder: (context, scale, child) => Text(
                      'Local viewport scale: ${scale.toStringAsFixed(4)}',
                      key: const Key('simulator.viewportScale'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFFFFFFFF),
                        backgroundColor: Color(0xAA000000),
                      ),
                    ),
                  ),
                  ValueListenableBuilder<int>(
                    valueListenable: emittedEventCount,
                    builder: (context, count, child) => Text(
                      'Local input events: $count',
                      key: const Key('simulator.inputEventCount'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFFFFFFFF),
                        backgroundColor: Color(0xAA000000),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
