import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/protocol/models.dart';

void main() {
  test('connect preserves pairing identity and disables audio', () {
    const options = ConnectOptions(
      id: 7,
      code: '123456',
      channel: 3,
      clipboard: true,
      resume: [1, 2, 3, 4],
      hostKey: 'ab',
      pairing: '482913',
    );
    expect(options.toJson(), {
      'id': 7,
      'cmd': 'connect',
      'code': '123456',
      'ch': 3,
      'clipboard': true,
      'resume': [1, 2, 3, 4],
      'hostKey': 'ab',
      'pairing': '482913',
      'audio': false,
      'settings': {
        'fps': 60,
        'bitrateKbps': 8000,
        'maxShort': 1080,
        'adaptive': true,
        'codec': 'h264',
      },
    });
  });

  test('connect settings carry every field the host requires', () {
    // The vendored QualitySettings has no serde defaults: fps, bitrateKbps,
    // maxShort, adaptive, and codec are all mandatory in the connect JSON.
    // Omitting any makes the relay reject the command with
    // "data did not match any variant of untagged enum Call".
    const options = ConnectOptions(id: 1, code: '123456', channel: 0, clipboard: true);
    final settings = options.toJson()['settings']! as Map<String, Object?>;
    expect(settings['fps'], isA<int>());
    expect(settings['fps'], inInclusiveRange(1, 120));
    expect(settings['bitrateKbps'], greaterThan(0));
    expect(settings['maxShort'], greaterThan(0));
    expect(settings['adaptive'], isA<bool>());
    expect(settings['codec'], 'h264');
  });

  test('optional reconnect credentials are omitted only when absent', () {
    const options = ConnectOptions(id: 1, code: '123456', channel: 0, clipboard: false);
    expect(options.toJson().containsKey('resume'), isFalse);
    expect(options.toJson().containsKey('hostKey'), isFalse);
    expect(options.toJson().containsKey('pairing'), isFalse);
    expect(options.toJson()['audio'], isFalse);
  });
}
