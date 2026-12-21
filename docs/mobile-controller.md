# Flutter native controllers

## Development status

The shared controller is under implementation. It is not enabled for production use and has not passed physical-device or release acceptance.

## Toolchain

The SDK pin is Flutter `3.50.3` with Dart `3.14.3` for macOS arm64, SHA-256 `2a6c9fef5472d4edf8ca56ac32ba9b09220146c10e07ca219cd4b7d65cb981ae`, from the official Flutter stable release archive. Dependency versions are locked in `app/pubspec.lock`.

Android build environment used for development: JDK 17 (Homebrew `openjdk@17`), Gradle wrapper `9.5.0`, Android Gradle Plugin `9.3.1`, Kotlin `2.4.20`, Android SDK platform `android-36` with build-tools `36.0.0`. The application floor is `minSdk 26` (Keystore-backed encrypted storage and the MediaCodec surface path used here are verified from that level; lower floors have no device evidence) and the release ABI set is `arm64-v8a`. Physical-device acceptance must re-record the device matrix per the design spec.

Dart files use four-space indentation. `analysis_options.yaml` configures page width and lints; the Dart formatter does not expose an indentation-width setting.

The native authentication client uses pinned `http` `1.6.0` and `web_socket_channel` `3.0.3`. The latter's `IOWebSocketChannel.connect` forwards `Map<String, dynamic> headers` to `dart:io` `WebSocket.connect` on Android and iOS, so bearer authentication uses an Authorization header rather than a URL credential. Task 5 exercises this behavior against the gateway. HarmonyOS transport support remains blocked on the platform engine/toolchain spike.

`SecureStore` is the protected-storage boundary. Physical Keychain and HarmonyOS secure storage implementations require their corresponding platform tasks; Android uses Keystore-backed `EncryptedSharedPreferences` behind the `fusion.desk/secure_store` channel. An in-memory test store is not a production credential store.

Android builds run through `scripts/build-mobile-android.sh` (analyze, shared tests, Android unit tests, APK/AAB). Unsigned debug output is development evidence only; release signing inputs are supplied externally through `FUSION_DESK_ANDROID_*` environment variables and are never downloaded or stored in the repository.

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
