import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/protocol/ack_coalescer.dart';
import 'package:fusion_desk/src/protocol/keyframe_gate.dart';

void main() {
  final fixture = jsonDecode(
    File('test/fixtures/native-console-protocol.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  test('ACK coalescing interval is eight milliseconds', () {
    expect(AckCoalescer.flushAfter, const Duration(milliseconds: 8));
  });

  test('ACK encoding is ten bytes with little endian fields', () {
    final ack = fixture['ack'] as Map<String, dynamic>;
    final encoded = encodeAck(ack['sid'] as int, ack['sequence'] as int, ack['stream'] as int);
    final hex = ack['hex'] as String;
    final expected = [
      for (var offset = 0; offset < hex.length; offset += 2)
        int.parse(hex.substring(offset, offset + 2), radix: 16),
    ];
    expect(encoded, expected);
  });

  test('ACK retains latest sequence per stream and flushes after sid arrives', () async {
    final sent = <List<int>>[];
    final coalescer = AckCoalescer((bytes) => sent.add(bytes));
    coalescer.receive(sequence: 1, stream: 0);
    coalescer.receive(sequence: 42, stream: 0);
    coalescer.receive(sequence: 7, stream: 1);
    await Future<void>.delayed(const Duration(milliseconds: 12));
    expect(sent, isEmpty);
    coalescer.setSessionId(305419896);
    await Future<void>.delayed(const Duration(milliseconds: 12));
    expect(sent, hasLength(2));
    expect(sent[0], encodeAck(305419896, 42, 0));
    expect(sent[1], encodeAck(305419896, 7, 1));
    coalescer.dispose();
  });

  test('changing SID discards buffered ACK sequences from the old session', () async {
    final sent = <List<int>>[];
    final coalescer = AckCoalescer((bytes) => sent.add(bytes));
    coalescer.setSessionId(3);
    coalescer.receive(sequence: 41, stream: 0);
    expect(sent.removeLast(), encodeAck(3, 41, 0));
    coalescer.receive(sequence: 42, stream: 0);
    coalescer.setSessionId(4);
    await Future<void>.delayed(const Duration(milliseconds: 12));
    expect(sent, isEmpty);
    coalescer.receive(sequence: 1, stream: 0);
    await Future<void>.delayed(const Duration(milliseconds: 12));
    expect(sent.single, encodeAck(4, 1, 0));
    coalescer.dispose();
  });

  test('coalesces to eight milliseconds and never sends after dispose', () async {
    final sent = <List<int>>[];
    final coalescer = AckCoalescer((bytes) => sent.add(bytes));
    coalescer.setSessionId(3);
    coalescer.receive(sequence: 1, stream: 0);
    expect(sent.single, encodeAck(3, 1, 0));
    coalescer.receive(sequence: 2, stream: 0);
    coalescer.receive(sequence: 3, stream: 0);
    expect(sent, hasLength(1));
    await Future<void>.delayed(const Duration(milliseconds: 12));
    expect(sent, [encodeAck(3, 1, 0), encodeAck(3, 3, 0)]);
    coalescer.receive(sequence: 4, stream: 0);
    final beforeDispose = sent.length;
    coalescer.dispose();
    coalescer.receive(sequence: 5, stream: 0);
    await Future<void>.delayed(const Duration(milliseconds: 12));
    expect(sent, hasLength(beforeDispose));
  });

  test('keyframe requests are independent per stream and resettable', () {
    final gate = KeyframeGate();
    final now = DateTime.utc(2026, 12, 21);
    expect(gate.allow(0, now), isTrue);
    expect(gate.allow(1, now), isTrue);
    expect(gate.allow(0, now.add(const Duration(milliseconds: 499))), isFalse);
    expect(gate.allow(0, now.add(const Duration(milliseconds: 500))), isTrue);
    gate.reset();
    expect(gate.allow(0, now), isTrue);
    expect(fixture['keyframeIntervalMilliseconds'], 500);
  });

  test('recovery waits for the requested IDR and resets on actual delivery', () {
    final gate = KeyframeGate();
    final start = DateTime.utc(2026);
    DateTime atMs(int ms) => start.add(Duration(milliseconds: ms));
    expect(gate.allow(0, start, recoveryRttMs: 1400), isTrue);
    expect(gate.allow(0, atMs(500), recoveryRttMs: 100), isFalse);
    expect(gate.allow(1, atMs(500), recoveryRttMs: 100), isTrue);
    expect(gate.allow(1, atMs(1749)), isFalse);
    expect(gate.allow(1, atMs(1750)), isTrue);
    expect(gate.allow(0, atMs(2799)), isFalse);
    expect(gate.allow(0, atMs(2800), recoveryRttMs: 9000), isTrue);
    expect(gate.allow(0, atMs(6799)), isFalse);
    expect(gate.allow(0, atMs(6800), recoveryRttMs: 9000), isTrue);
    gate.received(0);
    expect(gate.allow(0, atMs(6900)), isTrue);
  });
}
