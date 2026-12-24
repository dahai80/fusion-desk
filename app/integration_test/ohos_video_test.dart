import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

// One 320x240 baseline AVC solid-blue Annex B IDR generated with libx264.
// This is a synthetic image, independent of a session, network, or credentials.
const _idr =
    'AAAAAWdCwA3cFB+wEQAAAwABAAADADyPFCuAAAAAAWjODyyAAAABZYiEBLxGKAAI78cAASjI4AAk9ycnJycnJycnJycnJycnJycnJyddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddeA';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const video = MethodChannel('fusion.desk/video');

  testWidgets('HarmonyOS presents an AVC IDR on a reusable Flutter texture',
      (tester) async {
    final id = await video.invokeMethod<int>('createTexture');
    expect(id, isNotNull);
    addTearDown(() => video.invokeMethod<void>('dispose'));
    await tester.pumpWidget(Texture(textureId: id!));

    for (var attempt = 0; attempt < 2; attempt++) {
      final status = await video.invokeMapMethod<String, dynamic>(
        'start',
        <String, Object>{'width': 320, 'height': 240, 'codec': 'h264'},
      );
      expect(status?['hardware'], isTrue);
      expect(await video.invokeMethod<int>('renderedFrames'), 0);
      // A successful submit alone does not prove surface output.
      for (var i = 0; i < 3; i++) {
        expect(
          await video.invokeMethod<bool>('decode', <String, Object>{
            'bytes': base64Decode(_idr),
            'keyframe': true,
          }),
          isTrue,
        );
        await tester.pump(const Duration(milliseconds: 35));
      }
      var rendered = 0;
      for (var i = 0; i < 60 && rendered == 0; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        rendered = await video.invokeMethod<int>('renderedFrames') ?? 0;
      }
      expect(rendered, greaterThan(0));
      expect(await video.invokeMethod<int>('createTexture'), id);
    }

    await tester.pumpWidget(const SizedBox.shrink());
    await video.invokeMethod<void>('destroyTexture', {'textureId': id});
    expect(await video.invokeMethod<int>('renderedFrames'), 0);
    expect(await video.invokeMethod<int>('createTexture'), isNotNull);
  }, skip: Platform.operatingSystem != 'ohos');
}
