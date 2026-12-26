import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/session/lan_route.dart';

void main() {
  final endpoint = Uri.parse('https://host.example:18443');
  LanRoute route() => LanRoute(address: '192.168.1.12', controller: '100.65.1.2', name: 'host.example');

  test('only the configured HTTPS controller uses the LAN and keeps a direct fallback', () async {
    final local = route();
    await local.refresh(endpoint, probe: () async => true);
    expect(local.proxyFor(endpoint), 'PROXY 192.168.1.12:18443; DIRECT');
    expect(local.proxyFor(Uri.parse('https://100.65.1.2:18443/ws')), startsWith('PROXY 192.168.'));
    for (final other in [Uri.parse('http://host.example:18443'), Uri.parse('https://other.example:18443'),
        Uri.parse('https://host.example:443')]) {
      expect(local.proxyFor(other), HttpClient.findProxyFromEnvironment(other));
    }
    await local.refresh(endpoint, probe: () async => throw const SocketException('offline'));
    expect(local.proxyFor(endpoint), HttpClient.findProxyFromEnvironment(endpoint));
  });

  test('rejects a public or loopback address and never probes unrelated controllers', () async {
    for (final ip in ['127.0.0.1', '8.8.8.8', '::1', 'example.com', '172.32.0.1']) {
      expect(LanRoute(address: ip, controller: '', name: 'host.example').matches(endpoint), isFalse);
    }
    await route().refresh(Uri.parse('https://unrelated:18443'), probe: () async => fail('unexpected probe'));
  });
}
