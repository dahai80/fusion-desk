import 'dart:math';

enum ReconnectAction { retry, waitForHost, giveUp }

final class ReconnectDecision {
    const ReconnectDecision(this.action, {this.delay = Duration.zero});

    final ReconnectAction action;
    final Duration delay;
}

/// Mirrors the verified browser reconnect policy in
/// vendor/airhand/client/src/lib/session.ts: terminal server answers never
/// retry, lost console/server links retry on a fixed interval off the budget,
/// and ordinary failures use capped exponential backoff with bounded jitter.
final class ReconnectPolicy {
    ReconnectPolicy({this.maxAttempts = 30, double jitterRatio = 0.25, double Function()? random}) {
        _jitterRatio = jitterRatio;
        _random = random;
    }

    static const Set<String> terminalKinds = <String>{
        'codeNotFound', 'rateLimited', 'invalidCode', 'kicked',
        'hostKeyChanged', 'pairingRequired', 'pairingFailed',
        'pairingUnavailable', 'peerIncompatible', 'applicationUnavailable',
        'extensionUnavailable',
    };

    static const Set<String> noServerKinds = <String>{
        'notConnected', 'serverLost', 'serverUnreachable', 'consoleLost',
    };

    static const Duration noServerDelay = Duration(seconds: 5);
    static const Duration waitCheckDelay = Duration(seconds: 60);

    final int maxAttempts;
    // Named parameters cannot be private, so initializing formals are not
    // legal here; the values are assigned in the constructor body instead.
    late final double _jitterRatio;
    late final double Function()? _random;

    int _attempts = 0;

    int get attempts => _attempts;

    ReconnectDecision onFailure(String kind) {
        if (terminalKinds.contains(kind)) {
            return const ReconnectDecision(ReconnectAction.giveUp);
        }
        if (noServerKinds.contains(kind)) {
            return const ReconnectDecision(ReconnectAction.retry, delay: noServerDelay);
        }
        if (_attempts >= maxAttempts) {
            return const ReconnectDecision(ReconnectAction.giveUp);
        }
        final baseMs = min(1000 << min(_attempts, 3), 8000);
        _attempts++;
        final spread = baseMs * _jitterRatio * 2;
        final jitter = _random?.call() ?? 0.5;
        final ms = (baseMs - spread / 2 + spread * jitter).round();
        return ReconnectDecision(ReconnectAction.retry, delay: Duration(milliseconds: ms));
    }

    ReconnectDecision onHostOffline() {
        return const ReconnectDecision(ReconnectAction.waitForHost, delay: waitCheckDelay);
    }

    ReconnectDecision onWaitCheck() {
        return const ReconnectDecision(ReconnectAction.retry, delay: waitCheckDelay);
    }

    ReconnectDecision onHostOnline() {
        return const ReconnectDecision(ReconnectAction.retry, delay: Duration.zero);
    }

    void reset() {
        _attempts = 0;
    }
}
