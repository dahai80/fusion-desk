import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Android device verification for the platform bridges: secure storage,
/// lifecycle obscuring, and the video bridge texture. Runs only on a real
/// Android device via `flutter test integration_test/android_device_test.dart -d <device>`
/// or `./gradlew connectedDebugAndroidTest`. Every channel failure is
/// visible; nothing falls back to a stub silently.
void main() {
    TestWidgetsFlutterBinding.ensureInitialized();

    if (!Platform.isAndroid) {
        test('android device test requires an Android device', () {
            fail(
                'this integration test must run on a physical Android device; '
                'use flutter test -d <android device>',
            );
        });
        return;
    }

    const secureStore = MethodChannel('fusion.desk/secure_store');
    const lifecycle = MethodChannel('fusion.desk/lifecycle');
    const video = MethodChannel('fusion.desk/video');

    test('secure store round-trips through Keystore-backed storage', () async {
        const key = 'android_device_test_token';
        await secureStore.invokeMethod<void>(
            'write',
            <String, String>{'key': key, 'value': 'device-secret-0001'},
        );
        final read = await secureStore.invokeMethod<String?>('read', <String, String>{'key': key});
        expect(read, 'device-secret-0001');
        await secureStore.invokeMethod<void>('delete', <String, String>{'key': key});
        final cleared = await secureStore.invokeMethod<String?>('read', <String, String>{'key': key});
        expect(cleared, isNull);
    });

    test('lifecycle obscure previews toggles FLAG_SECURE', () async {
        final enabled = await lifecycle.invokeMethod<bool>(
            'setObscurePreviews',
            <String, dynamic>{'enabled': true},
        );
        expect(enabled, isTrue);
        final disabled = await lifecycle.invokeMethod<bool>(
            'setObscurePreviews',
            <String, dynamic>{'enabled': false},
        );
        expect(disabled, isTrue);
    });

    test('video bridge reports a hardware decoder and texture', () async {
        final textureId = await video.invokeMethod<int?>('createTexture');
        expect(textureId, isNotNull, reason: 'the device must expose a render texture');
        final status = await video.invokeMethod<Map<Object?, Object?>>(
            'start',
            <String, dynamic>{'width': 320, 'height': 240},
        );
        expect(status?['hardware'], isTrue, reason: 'hardware H.264 decoding is mandatory');
        expect((status?['decoderName'] as String?)?.isNotEmpty, isTrue);
    });
}
