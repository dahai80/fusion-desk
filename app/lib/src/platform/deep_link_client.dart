import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Receives fusiondesk:// deep links from the native side over the
/// 'fusion.desk/deep_link' method channel. The native layers (iOS
/// AppDelegate/SceneDelegate, Android MainActivity) deliver warm links as
/// 'onLink' calls and answer the Dart 'initialUrl' probe with the cold-start
/// link, if any. No link content is logged.
final class DeepLinkClient {
    static const MethodChannel _channel = MethodChannel('fusion.desk/deep_link');

    DeepLinkClient() {
        _channel.setMethodCallHandler(_onCall);
    }

    final StreamController<Uri> _links = StreamController<Uri>.broadcast();

    Stream<Uri> get links => _links.stream;

    /// Returns the cold-start link, or null when the app was not launched by
    /// one (including when the platform layer is absent, e.g. tests).
    Future<Uri?> initialUrl() async {
        try {
            final url = await _channel.invokeMethod<String>('initialUrl');
            if (url == null || url.isEmpty) {
                return null;
            }
            return Uri.tryParse(url);
        } on PlatformException catch (error) {
            debugPrint('deeplink: initial url probe failed: ${error.code}');
            return null;
        } on MissingPluginException {
            return null;
        }
    }

    Future<dynamic> _onCall(MethodCall call) async {
        if (call.method != 'onLink') {
            return null;
        }
        final url = (call.arguments as Map<Object?, Object?>?)?['url'] as String?;
        if (url == null || url.isEmpty) {
            debugPrint('deeplink: onLink without a url');
            return null;
        }
        final parsed = Uri.tryParse(url);
        if (parsed == null) {
            debugPrint('deeplink: onLink url unparseable');
            return null;
        }
        _links.add(parsed);
        return null;
    }

    Future<void> dispose() async {
        _channel.setMethodCallHandler(null);
        await _links.close();
    }
}
