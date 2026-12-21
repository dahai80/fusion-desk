# Flutter native controllers

## Development status

The shared controller is under implementation. It is not enabled for production use and has not passed physical-device or release acceptance.

## Toolchain

The SDK pin is Flutter `3.50.3` with Dart `3.14.3` for macOS arm64, SHA-256 `2a6c9fef5472d4edf8ca56ac32ba9b09220146c10e07ca219cd4b7d65cb981ae`, from the official Flutter stable release archive. Dependency versions are locked in `app/pubspec.lock`.

Android build environment used for development: JDK 17 (Homebrew `openjdk@17`), Gradle wrapper `9.5.0`, Android Gradle Plugin `9.3.1`, Kotlin `2.4.20`, Android SDK platform `android-36` with build-tools `36.0.0`. The application floor is `minSdk 26` (Keystore-backed encrypted storage and the MediaCodec surface path used here are verified from that level; lower floors have no device evidence) and the release ABI set is `arm64-v8a`. Physical-device acceptance must re-record the device matrix per the design spec.

iOS build environment used for development: Xcode 27.3 with the iOS 27.2 simulator runtime; the project is the Flutter-generated `app/ios/Runner.xcodeproj` with the native Swift sources added to the Runner and RunnerTests targets directly (no CocoaPods; the app uses no plugins, so no dependency manager is required). The deployment floor is iOS 15.0 as generated. Simulator tests (`xcodebuild test -scheme Runner -destination 'platform=iOS Simulator,name=iPhone 17'`) cover the Annex-B parser and the VideoToolbox format/sample conversion; real-decoder, texture, and Keychain behavior needs the physical run (`flutter test integration_test/ios_device_test.dart -d <device>`), which is the only decoder acceptance evidence. Keychain items are stored with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` and never in UserDefaults. App-switcher masking uses an opaque layer while inactive; no operator root-trust prerequisite is required beyond the enrolled CA already documented in `docs/certificate-enrollment.md`.

Dart files use four-space indentation. `analysis_options.yaml` configures page width and lints; the Dart formatter does not expose an indentation-width setting.

The native authentication client uses pinned `http` `1.6.0` and `web_socket_channel` `3.0.3`. The latter's `IOWebSocketChannel.connect` forwards `Map<String, dynamic> headers` to `dart:io` `WebSocket.connect` on Android and iOS, so bearer authentication uses an Authorization header rather than a URL credential. Task 5 exercises this behavior against the gateway. HarmonyOS transport support remains blocked on the platform engine/toolchain spike.

`SecureStore` is the protected-storage boundary. iOS uses the Keychain through the `fusion.desk/secure_store` channel; Android uses Keystore-backed `EncryptedSharedPreferences` on the same channel. HarmonyOS is blocked pending the gate conditions in `docs/verification/harmonyos-flutter-spike.md` (matching engine revision, DevEco/SDK build machine, and a physical HarmonyOS NEXT device); no WebView or software-decoder substitution is planned. An in-memory test store is not a production credential store.

Android builds run through `scripts/build-mobile-android.sh` (analyze, shared tests, Android unit tests, APK/AAB). iOS builds run through `scripts/build-mobile-ios.sh` (analyze, shared tests, then either a signed `flutter build ipa` with externally supplied `FUSION_DESK_IOS_TEAM_ID`/`FUSION_DESK_IOS_EXPORT_METHOD`/optional `FUSION_DESK_IOS_PROFILE_SPECIFIER`, or an unsigned device build labeled as development output). Unsigned output is development evidence only; signing inputs are supplied externally through environment variables and are never downloaded or stored in the repository.

## Protocol

`app/lib/src/protocol` parses the existing console JSON and media protocol. Media acknowledgement is receipt-time behavior: a structurally valid video packet is acknowledged even when its codec is unsupported, without waiting for native decoder admission, decoding, or painting. A session identifier is required before acknowledgement can be sent; only the latest sequence per stream is retained beforehand.

The fixture is copied byte-for-byte from `crates/fusion-desk-web/tests/fixtures/native-console-protocol.json`. It is a test contract, not evidence of device support.

## Verification

Run with the pinned Flutter SDK:

```sh
cd app
flutter test test/protocol
```

No mobile package, hardware decoder, physical-device run, 72-hour workload soak, or production cutover is claimed here.
