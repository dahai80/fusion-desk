sealed class SessionViewState {
    const SessionViewState();
}

final class SessionIdle extends SessionViewState {
    const SessionIdle();
}

final class SessionConnecting extends SessionViewState {
    const SessionConnecting();
}

final class SessionConnected extends SessionViewState {
    const SessionConnected({required this.info});

    final RemoteSessionInfo info;
}

final class SessionReconnecting extends SessionViewState {
    const SessionReconnecting({required this.attempt, required this.delay});

    final int attempt;
    final Duration delay;
}

final class SessionWaitingForHost extends SessionViewState {
    const SessionWaitingForHost();
}

final class SessionPairingRequired extends SessionViewState {
    const SessionPairingRequired();
}

final class SessionPairingFailed extends SessionViewState {
    const SessionPairingFailed();
}

final class SessionPairingUnavailable extends SessionViewState {
    const SessionPairingUnavailable();
}

final class SessionHostKeyChanged extends SessionViewState {
    const SessionHostKeyChanged();
}

final class SessionFailed extends SessionViewState {
    const SessionFailed({required this.kind});

    final String kind;
}

final class SessionEnded extends SessionViewState {
    const SessionEnded({this.kind});

    final String? kind;
}

final class RemoteSessionInfo {
    const RemoteSessionInfo({
        required this.sessionId,
        required this.code,
        required this.hostName,
        required this.hostOs,
        required this.safety,
        required this.hostKey,
    });

    final int sessionId;
    final String code;
    final String hostName;
    final String hostOs;
    final String safety;
    final String hostKey;

    static RemoteSessionInfo fromMap(String fallbackCode, Map<Object?, Object?> map) {
        return RemoteSessionInfo(
            sessionId: map['sid'] is int ? map['sid'] as int : 0,
            code: map['code'] is String ? map['code'] as String : fallbackCode,
            hostName: map['hostName'] is String ? map['hostName'] as String : '',
            hostOs: map['hostOs'] is String ? map['hostOs'] as String : '',
            safety: map['safety'] is String ? map['safety'] as String : '',
            hostKey: map['hostKey'] is String ? map['hostKey'] as String : '',
        );
    }
}
