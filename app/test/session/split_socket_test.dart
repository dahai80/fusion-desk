import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/protocol/ack_coalescer.dart';
import 'package:fusion_desk/src/session/console_client.dart';

void main() {
  test('all three mobile controllers support negotiated video lanes', () {
    expect(ConsoleClient.supportsVideoLane('ohos'), isTrue);
    expect(ConsoleClient.supportsVideoLane('ios'), isTrue);
    expect(ConsoleClient.supportsVideoLane('android'), isTrue);
    expect(ConsoleClient.supportsVideoLane('linux'), isFalse);
  });

  test('a stalled video lane leaves control usable and receives no client input', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = ConsoleClient();
    final pairs = <String>{};
    final sockets = <WebSocket>[];
    final video = Completer<WebSocket>();
    final receivedAck = Completer<List<int>>();
    final controls = <String>[];
    var videoInput = 0;
    final serving = http.listen((request) async {
      expect(request.uri.path, '/ws');
      expect(request.headers.value('authorization'), 'Bearer fixture');
      final nonce = request.headers.value('x-fusion-pair')!;
      expect(nonce, matches(RegExp(r'^[a-f0-9]{32}$')));
      pairs.add(nonce);
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: (offered) => offered.single,
      );
      sockets.add(socket);
      if (socket.protocol == 'fusion.video.v1') {
        socket.listen((_) => videoInput++);
        video.complete(socket);
        return;
      }
      expect(socket.protocol, 'fusion.control.v1');
      socket.listen((dynamic msg) {
        if (msg is List<int>) {
          receivedAck.complete(msg);
          return;
        }
        final command = jsonDecode(msg as String) as Map;
        controls.add(command['cmd'] as String);
        socket.add(jsonEncode({'type': 'reply', 'id': command['id'], 'ok': null}));
      });
    });
    try {
      await client.connect(Uri.parse('http://127.0.0.1:${http.port}'), 'fixture', splitVideo: true);
      expect(client.hasVideoLane, isTrue);
      expect(pairs, hasLength(1));
      final output = await video.future;
      // Hold back all video until the entire control round trip is complete.
      await client
          .sendCommand({'cmd': 'input', 'sid': 5, 'events': <Object>[]})
          .timeout(const Duration(seconds: 2));
      await client.sendCommand({'cmd': 'ping'}).timeout(const Duration(seconds: 2));
      expect(controls, ['input', 'ping']);
      final packet = Uint8List(512 * 1024)
        ..[4] = 1
        ..[7] = 24
        ..[8] = 11;
      final incoming = client.binary.first;
      output.add(packet);
      final received = await incoming.timeout(const Duration(seconds: 2));
      expect(received.length, packet.length);
      expect(received[8], 11);
      expect(() => received[4] = 0, throwsUnsupportedError);
      final ack = encodeAck(5, 11, 0);
      client.sendBinary(ack);
      expect(await receivedAck.future.timeout(const Duration(seconds: 2)), ack);
      expect(videoInput, 0);
      final closed = client.closed.first;
      unawaited(output.close());
      await closed.timeout(const Duration(seconds: 2));
      expect(client.isClosed, isTrue);
    } finally {
      await client.dispose();
      for (final socket in sockets) {
        unawaited(socket.close());
      }
      await serving.cancel();
      await http.close(force: true);
    }
  }, timeout: const Timeout(Duration(seconds: 10)));
}
