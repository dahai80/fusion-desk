import 'dart:io';

import 'package:flutter/foundation.dart';

/// Optional per-install LAN hint. Only the transport changes: HTTPS and WSS
/// still use the enrolled origin, its certificate and the original session.
final class LanRoute {
  LanRoute({required this.address, required this.controller, required this.name});

  static final current = LanRoute(
    address: const String.fromEnvironment('FUSION_LAN_IP'),
    controller: const String.fromEnvironment('FUSION_CONTROLLER_IP'),
    name: const String.fromEnvironment('FUSION_CONTROLLER_NAME'),
  );

  final String address;
  final String controller;
  final String name;
  bool _available = false;
  int _attempt = 0;

  bool matches(Uri uri) {
    if (uri.scheme != 'https' || uri.port != 18443 || uri.host.isEmpty ||
        (uri.host != controller && uri.host != name)) return false;
    final ip = InternetAddress.tryParse(address);
    if (ip == null || ip.type != InternetAddressType.IPv4) return false;
    final v = ip.rawAddress;
    return v[0] == 10 || v[0] == 172 && v[1] >= 16 && v[1] <= 31 ||
        v[0] == 192 && v[1] == 168;
  }

  Future<void> refresh(Uri uri, {Future<bool> Function()? probe}) async {
    final attempt = ++_attempt;
    _available = false;
    if (!matches(uri)) return;
    try {
      final reachable = await (probe ?? _connect)();
      if (attempt == _attempt) _available = reachable;
    } on IOException {
      // A missing LAN ingress must not prevent use of the normal Mesh path.
    }
    debugPrint('fusion-route: LAN candidate available=$_available');
  }

  Future<bool> _connect() async {
    final socket = await Socket.connect(address, 18443,
        timeout: const Duration(milliseconds: 600));
    socket.destroy();
    return true;
  }

  String proxyFor(Uri uri) => _available && matches(uri)
      ? 'PROXY $address:18443; DIRECT'
      : HttpClient.findProxyFromEnvironment(uri);

  HttpClient configure(HttpClient client) {
    if (address.isNotEmpty) client.findProxy = proxyFor;
    return client;
  }
}
