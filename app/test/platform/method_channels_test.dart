import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/platform/method_secure_store.dart';
import 'package:fusion_desk/src/platform/method_video_channel.dart';
import 'package:fusion_desk/src/protocol/models.dart';
import 'package:fusion_desk/src/video/frame_queue.dart';
import 'package:fusion_desk/src/video/native_video_controller.dart';
import 'package:fusion_desk/src/video/video_statistics.dart';

void main() {
    TestWidgetsFlutterBinding.ensureInitialized();

    group('MethodSecureStore', () {
        late MethodSecureStore store;
        final calls = <MethodCall>[];

        setUp(() {
            calls.clear();
            store = MethodSecureStore(const MethodChannel('fusion.desk/secure_store'));
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(const MethodChannel('fusion.desk/secure_store'), (call) async {
                calls.add(call);
                switch (call.method) {
                    case 'read':
                        return call.arguments['key'] == 'host' ? 'stored-value' : null;
                    case 'write':
                    case 'delete':
                        return null;
                }
                throw MissingPluginException();
            });
        });

        tearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(const MethodChannel('fusion.desk/secure_store'), null);
        });

        test('read passes the key and returns the stored value', () async {
            expect(await store.read('host'), 'stored-value');
            expect(await store.read('missing'), isNull);
            expect(calls.map((c) => c.method), <String>['read', 'read']);
            expect(calls[0].arguments['key'], 'host');
        });

        test('write and delete pass key and value', () async {
            await store.write('host', 'v');
            await store.delete('host');
            expect(calls[0].method, 'write');
            expect(calls[0].arguments['key'], 'host');
            expect(calls[0].arguments['value'], 'v');
            expect(calls[1].method, 'delete');
        });

        test('platform errors surface as exceptions, not silent nulls', () async {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(const MethodChannel('fusion.desk/secure_store'), (call) async {
                throw PlatformException(code: 'secureStore', message: 'secure store operation failed');
            });
            await expectLater(store.read('host'), throwsA(isA<PlatformException>()));
        });
    });

    group('MethodVideoChannel', () {
        late MethodVideoChannel channel;
        final calls = <MethodCall>[];

        setUp(() {
            calls.clear();
            channel = MethodVideoChannel(channel: const MethodChannel('fusion.desk/video'));
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(const MethodChannel('fusion.desk/video'), (call) async {
                calls.add(call);
                switch (call.method) {
                    case 'createTexture':
                        return 42;
                    case 'start':
                        return {'hardware': true, 'decoderName': 'OMX.qcom'};
                    case 'decode':
                        return call.arguments['bytes'].length > 4;
                    case 'destroyTexture':
                    case 'dispose':
                        return null;
                }
                throw MissingPluginException();
            });
        });

        tearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(const MethodChannel('fusion.desk/video'), null);
        });

        test('createTexture returns the native texture id', () async {
            expect(await channel.createTexture(), 42);
        });

        test('start maps the hardware report to DecoderStatus.hardware', () async {
            final status = await channel.start(const H264Config(width: 1920, height: 1080));
            expect(status, DecoderStatus.hardware);
            expect(calls.single.arguments['width'], 1920);
            expect(calls.single.arguments['height'], 1080);
        });

        test('start carries the codec to the platform side', () async {
            await channel.start(const H264Config(width: 640, height: 480, codec: VideoCodec.h265));
            expect(calls.single.arguments['codec'], 'h265');
        });

        test('decode forwards frame bytes and returns the acceptance', () async {
            final ok = await channel.decode(VideoFrame(
                sequence: 1,
                captureUs: 1,
                keyframe: true,
                bytes: Uint8List.fromList(List<int>.filled(8, 1)),
                stream: 0,
            ));
            final rejected = await channel.decode(VideoFrame(
                sequence: 2,
                captureUs: 2,
                keyframe: false,
                bytes: Uint8List.fromList(<int>[1, 2]),
                stream: 0,
            ));
            expect(ok, isTrue);
            expect(rejected, isFalse);
        });

        test('a decoder format change report fires onFormatChange', () async {
            Size? reported;
            final channel = MethodVideoChannel(
                channel: const MethodChannel('fusion.desk/video'),
                onFormatChange: (size) => reported = size,
            );
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(const MethodChannel('fusion.desk/video'), (call) async {
                return <String, Object>{'accepted': true, 'width': 2560, 'height': 1440};
            });
            final ok = await channel.decode(VideoFrame(
                sequence: 1,
                captureUs: 1,
                keyframe: true,
                bytes: Uint8List.fromList(List<int>.filled(8, 1)),
                stream: 0,
            ));
            expect(ok, isTrue);
            expect(reported, const Size(2560, 1440));
        });

        test('a platform decode error reports false instead of throwing', () async {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(const MethodChannel('fusion.desk/video'), (call) async {
                throw PlatformException(code: 'video', message: 'decoder operation failed');
            });
            expect(
                await channel.decode(VideoFrame(
                    sequence: 1,
                    captureUs: 1,
                    keyframe: true,
                    bytes: Uint8List.fromList(const <int>[1]),
                    stream: 0,
                )),
                isFalse,
            );
        });

        test('destroyTexture and dispose forward without results', () async {
            await channel.destroyTexture(42);
            unawaited(channel.dispose());
            await Future<void>.delayed(Duration.zero);
            expect(calls.map((c) => c.method), <String>['destroyTexture', 'dispose']);
        });
    });
}
