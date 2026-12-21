import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/session/reconnect_policy.dart';

void main() {
    group('terminal kinds never retry', () {
        const terminal = [
            'codeNotFound', 'rateLimited', 'invalidCode', 'kicked',
            'hostKeyChanged', 'pairingRequired', 'pairingFailed',
            'pairingUnavailable', 'peerIncompatible', 'applicationUnavailable',
            'extensionUnavailable',
        ];
        for (final kind in terminal) {
            test('$kind gives up immediately', () {
                final policy = ReconnectPolicy(random: () => 0.5);
                final decision = policy.onFailure(kind);
                expect(decision.action, ReconnectAction.giveUp);
            });
        }
    });

    test('ordinary kinds retry with 1/2/4/8 second capped delays', () {
        final policy = ReconnectPolicy(random: () => 0.5);
        expect(policy.onFailure('failed').delay, const Duration(seconds: 1));
        expect(policy.onFailure('failed').delay, const Duration(seconds: 2));
        expect(policy.onFailure('failed').delay, const Duration(seconds: 4));
        expect(policy.onFailure('failed').delay, const Duration(seconds: 8));
        expect(policy.onFailure('hostEnded').delay, const Duration(seconds: 8));
    });

    test('jitter is bounded around the base delay', () {
        final low = ReconnectPolicy(random: () => 0.0);
        final high = ReconnectPolicy(random: () => 1.0);
        expect(low.onFailure('failed').delay, const Duration(milliseconds: 750));
        expect(high.onFailure('failed').delay, const Duration(milliseconds: 1250));
    });

    test('ordinary retries stop after 30 attempts', () {
        final policy = ReconnectPolicy(random: () => 0.5);
        for (var i = 0; i < 30; i++) {
            expect(policy.onFailure('failed').action, ReconnectAction.retry);
        }
        expect(policy.onFailure('failed').action, ReconnectAction.giveUp);
    });

    test('no-server kinds retry every 5 seconds without consuming budget', () {
        const kinds = ['notConnected', 'serverLost', 'serverUnreachable', 'consoleLost'];
        for (final kind in kinds) {
            final policy = ReconnectPolicy(random: () => 0.5);
            for (var i = 0; i < 40; i++) {
                final decision = policy.onFailure(kind);
                expect(decision.action, ReconnectAction.retry);
                expect(decision.delay, const Duration(seconds: 5));
            }
        }
    });

    test('no-server retries do not shorten the ordinary budget', () {
        final policy = ReconnectPolicy(random: () => 0.5);
        expect(policy.onFailure('serverLost').action, ReconnectAction.retry);
        expect(policy.onFailure('serverLost').action, ReconnectAction.retry);
        expect(policy.onFailure('failed').delay, const Duration(seconds: 1));
    });

    test('host offline waits for the 60 second check', () {
        final policy = ReconnectPolicy(random: () => 0.5);
        final decision = policy.onHostOffline();
        expect(decision.action, ReconnectAction.waitForHost);
        expect(decision.delay, const Duration(seconds: 60));
    });

    test('wait checks do not consume the ordinary budget', () {
        final policy = ReconnectPolicy(random: () => 0.5);
        policy.onHostOffline();
        for (var i = 0; i < 50; i++) {
            final decision = policy.onWaitCheck();
            expect(decision.action, ReconnectAction.retry);
            expect(decision.delay, const Duration(seconds: 60));
        }
        expect(policy.onFailure('failed').delay, const Duration(seconds: 1));
    });

    test('host online retries immediately', () {
        final policy = ReconnectPolicy(random: () => 0.5);
        policy.onHostOffline();
        final decision = policy.onHostOnline();
        expect(decision.action, ReconnectAction.retry);
        expect(decision.delay, Duration.zero);
        expect(policy.onFailure('failed').delay, const Duration(seconds: 1));
    });

    test('reset clears the attempt budget', () {
        final policy = ReconnectPolicy(random: () => 0.5);
        for (var i = 0; i < 30; i++) {
            policy.onFailure('failed');
        }
        expect(policy.onFailure('failed').action, ReconnectAction.giveUp);
        policy.reset();
        expect(policy.onFailure('failed').delay, const Duration(seconds: 1));
    });
}
