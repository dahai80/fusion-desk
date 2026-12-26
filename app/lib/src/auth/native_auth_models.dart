const nativeTokenStorageKey = 'native-auth-token';

final class AuthSession {
  const AuthSession({
    required this.endpoint,
    required this.token,
    required this.idleExpiresAt,
    required this.absoluteExpiresAt,
    required this.protocolVersion,
    this.splitVideo = false,
  });

  final Uri endpoint;
  final String token;
  final DateTime idleExpiresAt;
  final DateTime absoluteExpiresAt;
  final int protocolVersion;
  final bool splitVideo;

  bool isExpired(DateTime now) {
    final utcNow = now.toUtc();
    return !utcNow.isBefore(idleExpiresAt) || !utcNow.isBefore(absoluteExpiresAt);
  }

  String redactedDescription() {
    return 'Native controller session, protocol $protocolVersion, '
        'absolute expiry ${absoluteExpiresAt.toIso8601String()}';
  }
}

enum AuthFailureCategory {
  tls,
  network,
  credentials,
  storage,
  protocolVersion,
  protocol,
  expired,
}

final class AuthFailure implements Exception {
  const AuthFailure(this.category);

  final AuthFailureCategory category;

  @override
  String toString() => 'Native authentication failed: ${category.name}';
}
