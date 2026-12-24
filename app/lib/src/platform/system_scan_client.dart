import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Dart side of the OHOS system scanner bridge (Scan Kit on the native
/// side, channel `fusion.desk/scan`). 'scanOnce' opens the system scan
/// page and resolves with the scanned string, or null when the user
/// cancels or the scan fails - the native side folds both into null.
final class SystemScanClient {
    static const MethodChannel _channel = MethodChannel('fusion.desk/scan');

    Future<String?> scanOnce() async {
        try {
            final raw = await _channel.invokeMethod<String>('scanOnce');
            debugPrint('scan: system scanner returned '
                '${raw == null ? 'null' : 'a payload'}');
            return raw;
        } on PlatformException catch (error) {
            // Unexpected on OHOS (the native side maps cancel/failure to
            // null), but never let a channel error crash the scan page.
            debugPrint('scan: system scanner channel error $error');
            return null;
        }
    }
}
