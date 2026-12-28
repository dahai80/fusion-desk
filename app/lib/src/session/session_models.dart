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

final class RemoteDisplayInfo {
    const RemoteDisplayInfo({
        required this.index,
        required this.name,
        required this.x,
        required this.y,
        required this.width,
        required this.height,
        required this.primary,
    });

    final int index;
    final String name;
    final int x;
    final int y;
    final int width;
    final int height;
    final bool primary;

    static RemoteDisplayInfo? fromMap(Object? value) {
        if (value is! Map) {
            return null;
        }
        final index = value['index'];
        final name = value['name'];
        final width = value['width'];
        final height = value['height'];
        if (index is! int || name is! String || width is! int || height is! int) {
            return null;
        }
        return RemoteDisplayInfo(
            index: index,
            name: name,
            x: value['x'] is int ? value['x'] as int : 0,
            y: value['y'] is int ? value['y'] as int : 0,
            width: width,
            height: height,
            primary: value['primary'] == true,
        );
    }
}

final class RemoteDisplays {
    const RemoteDisplays({
        required this.displays,
        required this.current,
        required this.shown,
    });

    final List<RemoteDisplayInfo> displays;
    final int current;
    final List<int> shown;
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

/// Encoder quality for the active stream; mirrors the vendored
/// QualitySettings (fps 1..=120, bitrate kbps, short-side cap where 0
/// means native, adaptive rate control, preferred codec).
final class QualitySettings {
    const QualitySettings({
        this.fps = 60,
        this.bitrateKbps = 8000,
        this.maxShort = 1080,
        this.adaptive = true,
        this.codec = 'h264',
    });

    final int fps;
    final int bitrateKbps;
    final int maxShort;
    final bool adaptive;
    final String codec;

    QualitySettings copyWith({int? fps, int? bitrateKbps, int? maxShort, bool? adaptive, String? codec}) {
        return QualitySettings(
            fps: fps ?? this.fps,
            bitrateKbps: bitrateKbps ?? this.bitrateKbps,
            maxShort: maxShort ?? this.maxShort,
            adaptive: adaptive ?? this.adaptive,
            codec: codec ?? this.codec,
        );
    }

    Map<String, Object> toJson() {
        return <String, Object>{
            'fps': fps,
            'bitrateKbps': bitrateKbps,
            'maxShort': maxShort,
            'adaptive': adaptive,
            'codec': codec,
        };
    }
}

/// Named quality presets matching the browser client's preset table.
final class QualityPreset {
    const QualityPreset(this.id, this.settings);

    final String id;
    final QualitySettings settings;
}

const saverQuality = QualitySettings(fps: 24, bitrateKbps: 1200, maxShort: 720);
const balancedQuality = QualitySettings(fps: 30, bitrateKbps: 4000, maxShort: 1080);

// iOS sends the exact selected settings. Host bitrate adaptation is opt-in.
const iosInitialQuality = QualitySettings(
    fps: 30, bitrateKbps: 4000, maxShort: 1080, adaptive: false,
);

const List<QualityPreset> qualityPresets = <QualityPreset>[
    QualityPreset('saver', saverQuality),
    QualityPreset('balanced', balancedQuality),
    QualityPreset('smooth', QualitySettings(fps: 60, bitrateKbps: 8000, maxShort: 1080)),
    QualityPreset('hd', QualitySettings(fps: 60, bitrateKbps: 16000, maxShort: 1440)),
    QualityPreset('native', QualitySettings(fps: 60, bitrateKbps: 30000, maxShort: 0)),
];
