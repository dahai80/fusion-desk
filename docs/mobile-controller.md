# Flutter native controllers

## Development status

The shared controller is under implementation. It is not enabled for production use and has not passed physical-device or release acceptance.

## Toolchain

The SDK pin is Flutter `3.50.3` with Dart `3.14.3` for macOS arm64, SHA-256 `2a6c9fef5472d4edf8ca56ac32ba9b09220146c10e07ca219cd4b7d65cb981ae`, from the official Flutter stable release archive. Dependency versions are locked in `app/pubspec.lock`.

Android build environment used for development: JDK 17 (Homebrew `openjdk@17`), Gradle wrapper `9.5.0`, Android Gradle Plugin `9.3.1`, Kotlin `2.4.20`, Android SDK platform `android-36` with build-tools `36.0.0`. The application floor is `minSdk 26` (Keystore-backed encrypted storage and the MediaCodec surface path used here are verified from that level; lower floors have no device evidence) and the release ABI set is `arm64-v8a`. Physical-device acceptance must re-record the device matrix per the design spec.

iOS build environment used for development: Xcode 27.3 with the iOS 27.2 simulator runtime; the project is the Flutter-generated `app/ios/Runner.xcodeproj` with native Swift sources in Runner and RunnerTests. Install CocoaPods and open `app/ios/Runner.xcworkspace` after running `flutter pub get` in `app/` and `pod install` in `app/ios`. The locked mobile_scanner 6 plugin uses ML Kit and requires iOS 15.5 or later. Simulator tests (`xcodebuild test -scheme Runner -destination 'platform=iOS Simulator,name=iPhone 17'`) cover the Annex-B parser and the VideoToolbox format/sample conversion; real-decoder, texture, and Keychain behavior needs the physical run (`flutter test integration_test/ios_device_test.dart -d <device>`), which is the only decoder acceptance evidence. Keychain items are stored with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` and never in UserDefaults. App-switcher masking uses an opaque layer while inactive; no operator root-trust prerequisite is required beyond the enrolled CA already documented in `docs/certificate-enrollment.md`.

Dart files use four-space indentation. `analysis_options.yaml` configures page width and lints; the Dart formatter does not expose an indentation-width setting.

The native authentication client uses pinned `http` `1.6.0` and `web_socket_channel` `3.0.3`. The latter's `IOWebSocketChannel.connect` forwards `Map<String, dynamic> headers` to `dart:io` `WebSocket.connect` on Android and iOS, so bearer authentication uses an Authorization header rather than a URL credential. Task 5 exercises this behavior against the gateway. HarmonyOS transport support remains blocked on the platform engine/toolchain spike.

`SecureStore` is the protected-storage boundary. iOS uses the Keychain through the `fusion.desk/secure_store` channel; Android uses Keystore-backed `EncryptedSharedPreferences` on the same channel. HarmonyOS is blocked pending the gate conditions in `docs/verification/harmonyos-flutter-spike.md` (matching engine revision, DevEco/SDK build machine, and a physical HarmonyOS NEXT device); no WebView or software-decoder substitution is planned. An in-memory test store is not a production credential store.

Android builds run through `scripts/build-mobile-android.sh` (analyze, shared tests, Android unit tests, APK/AAB). iOS builds run through `scripts/build-mobile-ios.sh` (analyze, shared tests, then either a signed `flutter build ipa` with externally supplied `FUSION_DESK_IOS_TEAM_ID`/`FUSION_DESK_IOS_EXPORT_METHOD`/optional `FUSION_DESK_IOS_PROFILE_SPECIFIER`, or an unsigned device build labeled as development output). Unsigned output is development evidence only; signing inputs are supplied externally through environment variables and are never downloaded or stored in the repository.

## Signing in and controlling the desktop

**Remember password** is off by default. Turn it on before a successful HTTPS sign-in to save one password in the device's secure store. The controller fills the masked field only for the same origin and enrolled certificate fingerprint. Sign-in still requires a tap. Signing out revokes the session. Turn the switch off on the sign-in screen or reset connection settings to forget the saved password.

| Touch | Result |
| --- | --- |
| Tap the desktop | Click at the touched position, including while zoomed |
| Pinch | Zoom around the fingers, up to 8×. Lift to keep the view or pinch inward to return to fit |
| Drag one finger | Pan the enlarged image. At fit, move the remote pointer |
| Tap a field confirmed by macOS Accessibility | Select a word or paste at the caret. iOS can open the keyboard automatically |
| Hold for half a second and release | Select a word in editors that support double-click, then use Copy or Paste in the bottom toolbar |
| Hold for half a second, then drag | Extend the selection with the left button held. Lift to finish and keep the selection visible |
| Tap or scroll with two fingers | Right-click or scroll on the remote Mac |

Use Backspace on the system keyboard. The shortcut row keeps Copy, Paste, the arrow keys and Hide keyboard within reach. Backspace edits uncommitted Chinese composition locally. After a paste, the keyboard retains only a short local editing context so that holding Backspace continues to produce delete events. A brief ring marks where the app mapped the tap.

Clipboard actions require an interactive session and an editor that supports the corresponding shortcuts. Text is limited to 1 MiB in UTF-8. On HarmonyOS, approve the system paste action when prompted. The client never extracts text from pixels.

iOS starts with Balanced quality (30 fps, 4 Mbps, 1080p short-side cap). You can switch to Smooth for 60 fps. A reconnect preserves the selected quality. The client acknowledges video on receipt independently of decoding. If decoding falls behind, it discards queued dependent frames and requests a fresh keyframe. Input goes out in ordered batches without consuming pending request slots.

A replacement keyframe supersedes unsent video on the same channel and screen. The gateway keeps control messages in order and holds the byte budget for the current write. Without a safe replacement, the existing hard limits still apply. The gateway never acknowledges video on behalf of a phone.

Both app and browser compare capture intervals with arrival intervals. When delay grows by 500 ms, they discard the dependent pictures and request a new keyframe. The local queue also expires after 180 ms of waiting, measured from the intended playback time when browser audio sync is active. A static desktop or a steady high round trip does not by itself indicate backlog. If a group of mobile decoder submissions fails together, it counts as one failure. The decoder can restart at the next keyframe without replaying input.

## Protocol

A desktop hello with `pasteAck: true` enables `preparePaste`. The console request uses `sid` and `pasteId`, leaving the outer reply ID independent. Text travels on the bulk lane. A matching `pasteReady` event on the session channel confirms the host clipboard write. Only then does the controller send the paste shortcut, release its modifier, and replay queued keyboard events. A failed write, changed target, disconnected session or eight-second timeout discards the pending edit. This receipt cannot confirm what a third-party editor did with the shortcut. Older hosts use the existing clipboard command with a short settling delay.

`app/lib/src/protocol` parses the existing console JSON and media protocol. Media acknowledgement is receipt-time behavior: a structurally valid video packet is acknowledged even when its codec is unsupported, without waiting for native decoder admission, decoding, or painting. A session identifier is required before acknowledgement can be sent; only the latest sequence per stream is retained beforehand.

The fixture is copied byte-for-byte from `crates/fusion-desk-web/tests/fixtures/native-console-protocol.json`. It is a test contract, not evidence of device support.

## Verification

Run with the pinned Flutter SDK:

```sh
cd app
flutter test test/protocol
```

No mobile package, hardware decoder, physical-device run, 72-hour workload soak, or production cutover is claimed here.

## App icon assets

Master app icon sources (light and dark appearance) live in the config
repository at `fusion-remote/deploy/fusion-desk/icons/`
(`fusion-desk-icon-light.png`, `fusion-desk-icon-dark.png`, SHA-256 recorded
in its README). All iOS / Android / HarmonyOS packaging generates platform
icon sets from those masters; do not commit resized variants elsewhere.
