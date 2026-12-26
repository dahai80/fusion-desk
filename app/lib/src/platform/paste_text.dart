import 'dart:io';

import 'package:flutter/services.dart';

/// HarmonyOS grants temporary access when the user taps the native PasteButton.
Future<ClipboardData?> readPasteText() async {
  if (Platform.operatingSystem != 'ohos') return Clipboard.getData('text/plain');
  final text = await const MethodChannel('fusion.desk/paste').invokeMethod<String>('readText');
  return text == null ? null : ClipboardData(text: text);
}
