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
      'settings': {'codec': 'h264'},
    });
  });

  test('optional reconnect credentials are omitted only when absent', () {
    const options = ConnectOptions(id: 1, code: '123456', channel: 0, clipboard: false);
    expect(options.toJson().containsKey('resume'), isFalse);
    expect(options.toJson().containsKey('hostKey'), isFalse);
    expect(options.toJson().containsKey('pairing'), isFalse);
    expect(options.toJson()['audio'], isFalse);
  });
}
