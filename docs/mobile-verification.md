# Mobile Controller Verification Record

Status: development verification only. This is not device acceptance and not
a production completion claim. Physical iOS/Android/HarmonyOS control, signed
releases, and the 72-hour real-training soak remain open acceptance gates.
Per-platform release decisions live in
`docs/verification/native-release-gate.md`.

Revision: task 17 of the shared Flutter controller plan. Unit counts below
refer to that tree.

## What ran live (real gateway slice)

`app/integration_test/gateway_session_test.dart` runs against a private,
loopback-only stack (own relay, own `fusion-desk-web`, installed host binary,
throwaway password and certificates, temporary home). Nothing in the log or
in this record identifies a production deployment. Steps exercised end to
end on the real `fusion-desk-web` WSS path:

1. Password login through `NativeAuthClient` over HTTPS.
2. Pairing with the six-digit pairing code; identity stored in memory.
3. Direct connect with the fixed host control code.
4. Session bring-up: `SessionConnected`, encoder capability event, display
   geometry event, continuous stats events.
5. Clipboard: real macOS pasteboard changes on the host machine arrive as
   clipboard events and are cached client-side. The test writes a fresh
   unique marker every 500 ms across the wait window because the host only
   reports changes made after its clipboard syncer starts, and encoder init
   delays that start by an unpredictable amount. Four consecutive runs
   passed, each with its own marker observed on the wire.
6. Explicit disconnect and reconnect with the stored identity: no pairing
   challenge the second time.
7. Logout clears the stored identity.

Runs: `flutter test -d flutter-tester integration_test/gateway_session_test.dart`
— passed 4/4. A man-in-the-middle logging proxy on loopback confirmed the
clipboard event frames reached the client (diagnostic only, not part of the
product).

## What is unit-covered, not live

- Pre-`sid` media gating and host-key-change stop: covered by widget/unit
  tests in `app/test/` (Task 1 spike confirmed the WSS-frame contract).
- Remote pointer, keyboard, key bar, and touch gesture dispatch: covered by
  widget tests against fakes (`app/test/ui/`, 190 tests total, all green).
- Not-connected retry policy and pairing-or-direct connect flexibility:
  covered by coordinator unit tests.

## Results at this revision

- `flutter analyze`: no issues.
- `flutter test`: 190/190 passed.
- `cargo check --workspace`: pass (host build-script warnings are upstream
  API deprecations in vendored sources).
- `cargo test --workspace`: all results ok, 0 failed.
- `cargo clippy --workspace --all-targets -- -D warnings`: pass after
  mount-site lint allowances for byte-pinned vendored modules and small
  Fusion-owned fixes (`Config::from_str` renamed to `parse`, explicit
  truncate on the host lock file, redundant cast removed, bool assert in
  the web fixture test rewritten as `assert!`).
- `cargo fmt --check -p fusion-desk-host -p fusion-desk-web
  -p fusion-desk-relay`: pass. The whole-workspace `cargo fmt --all`
  command is not usable here: rustfmt follows `#[path]` mounts and path
  dependencies into the byte-pinned vendored tree and rewrites it, which
  the manifest forbids. Fusion-owned crates are formatted; vendored trees
  are exempt by pinning.
- `bash tests/source_boundary.sh`: pass.
- `bash tests/spike_config.sh`: pass.
- `bash crates/fusion-desk-web/tests/web_security.sh`: 15/15 passed.
- web-ui `npm ci && npm run build && npm test`: pass.
- Gateway slice (recorded at task 9): 4/4 passed (see above).

## Android status at this revision

- `scripts/build-mobile-android.sh` verified end to end: dependency
  resolution, `flutter analyze` (no issues), shared Dart tests (190/190),
  Android JVM unit tests (`AnnexBParserTest` 11/11), and a debug APK build.
  The script prints `UNSIGNED DEVELOPMENT BUILD (not release evidence)` for
  unsigned output; release signing requires externally supplied keystores.
- Physical-device evidence (2026-12-22, Huawei ALT-AL10, Android 12, real
  hardware): `connectedDebugAndroidTest` green (hardware H264Decoder init
  and encoded-bitstream consumption), and
  `app/integration_test/android_device_test.dart` 4/4 (Keystore round-trip,
  FLAG_SECURE obscuring, video bridge hardware identity, gateway slice:
  login, pairing connect, reconnect, logout against the live
  web+relay+host stack over the mesh). The gateway slice used a temporary
  web instance built from this branch on 100.64.0.2:18443 because the
  deployed web binary predates the native login route.
- Device inputs reach the on-device tests through `--dart-define`
  (`FUSION_DESK_TEST_{ENDPOINT,PASSWORD,CERT_SHA256,CODE,PAIRING}`);
  host environment variables never propagate to the instrumentation
  process.
- Remaining Android manual scenarios (lock/sleep, process death, CA
  rotation, Wi-Fi/cellular transitions, packet delay/loss injection) were
  not executed; they stay manual steps for the full physical run.
- Known gap: the production host currently encodes HEVC; the native
  controller decodes H264 only, so a connected native session shows no
  picture until HEVC decoding lands (owner-approved approach).
- Scenarios that Android automation cannot drive (mesh reachability over
  WireGuard vs private DERP, lock/sleep, process death, CA rotation,
  Wi-Fi/cellular transitions, packet delay/loss injection) are recorded as
  manual steps for the physical run; they were not executed.
- Android release availability remains off. Task 17 owns thresholds, signed
  releases, the 72-hour real-training soak, and owner cutover.

## iOS status at this revision

- `scripts/build-mobile-ios.sh` verified end to end: dependency resolution,
  `flutter analyze` (no issues), shared Dart tests (190/190), and a release
  device build without codesigning. The script prints
  `UNSIGNED DEVELOPMENT BUILD (not release evidence)` for unsigned output;
  a signed IPA export requires externally supplied `FUSION_DESK_IOS_TEAM_ID`
  and `FUSION_DESK_IOS_EXPORT_METHOD` inputs and stays an authorized,
  separate operation.
- Simulator unit tests (`xcodebuild test -scheme Runner`, iPhone 17
  destination): Annex-B parser 11/11 and VideoToolbox format/sample
  conversion 4/4, all green. These cover parsing and format-description
  logic only; they are not decoder acceptance.
- Physical-device acceptance has NOT run: no iPhone/iPad was attached to
  the development machine. `app/integration_test/ios_device_test.dart`
  (Keychain round-trip, app-switcher mask toggle, VideoToolbox texture and
  decoder identity, device gateway slice) is written and must pass on the
  selected physical models before any iOS release flag is enabled.
- Scenarios that iOS automation cannot drive (committed Chinese composition
  with the physical keyboard, clipboard Receive, lock/sleep, process
  termination, network transition, host/web restart, pairing revocation,
  certificate rejection, direct WireGuard vs private DERP, loss/delay and
  decoder-stall injection, token expiry, CA replacement, reconnect loops)
  are recorded as manual steps for the physical run; they were not
  executed. iOS offers no system API to reserve global shortcuts or to
  intercept system paste/screenshot behavior; these limits are documented
  as platform constraints, not gaps.
- iOS release availability remains off. Task 17 owns thresholds, signed
  releases, the 72-hour real-training soak, and owner cutover.

## iOS-style GUI revision (2026-12-22)

The Flutter controller gained an iOS-style UI: light/dark token palettes,
grouped-card Connection, Settings, Session, Diagnostics, and QR Scanner
screens, a persisted configuration page (gateway endpoint, certificate
SHA-256, default session and pairing codes), and one-tap first-install
import via `fusiondesk://connect` QR or pasted link. Session chrome
auto-hides after 3 s idle and toggles on tap; keyboard/fullscreen glass
buttons and a stats micro-pill float over the video. A macOS helper
`fusion-desk-qr` (installed as `~/.fusion-desk/bin/fusion-desk-qr`) reads
the live `web.toml` and host runtime config and prints the import link and
an ANSI QR code (via `qrencode` when installed, link-only otherwise). The
access password is never encoded in the link or QR; the controller prompts
for it after import. TLS pinning and the login endpoint are now driven by
the stored settings, with the `FUSION_DESK_CERT_SHA256` define as fallback.

Verification at this revision:

- `flutter analyze`: no issues.
- `flutter test`: 260/260 passed (new settings, scanner, session chrome,
  diagnostics, import payload, connection import tests).
- `bash tests/fusion_desk_qr.sh`: pass (fixture-based link/fingerprint
  contract plus missing-file error path).
- `bash scripts/check-source-boundary.sh`: pass.
- Live `~/.fusion-desk` run of `fusion-desk-qr` prints the link and QR;
  session code matches `state/host/config.toml`.

Physical-device, signed-release, HarmonyOS, and 72-hour soak gates remain
open; this revision does not change the release availability flags.

## Display switching development checkpoint (2026-12-23)

The Flutter controller now exposes the host's existing `view` display
selection in the session toolbar. One remote display remains visible at a
time. Selection releases held input, gates positional input and old media
until matching host `displays` confirmation, drops queued stale frames, and
restarts the native decoder only at the new stream's keyframe. Confirmation
has a three-second recovery timeout. Same-size switches reuse the texture;
different-size switches preserve H264/HEVC codec configuration. Display
metadata is cleared on terminal close, disconnect, and logout.

Verified in `app/` on this working tree:

- `flutter test test/controller_test.dart`: 20/20 passed.
- `flutter test`: 327/327 passed, including bidirectional same-size
  switching, different-size restart, queued stale-frame rejection, missing
  and late confirmation recovery, first-frame-before-switch, HEVC codec
  preservation, and input gating.
- `flutter analyze`: exit 1 with one pre-existing info-level deprecated
  `package:flutter/material.dart` import in
  `integration_test/simulator_textfield_app.dart`; no new analyzer finding.
- `:app:testDebugUnitTest --rerun-tasks` with proxy-free JVM settings:
  17/17 passed (`AnnexBParserTest` 12, `AnnexBParserHevcTest` 5). The full
  multi-module `testDebugUnitTest` remains uncompleted because unrelated
  `mobile_scanner` test dependencies timed out from Maven Central.
- `flutter build apk --debug`: passed. APK:
  `app/build/app/outputs/flutter-apk/app-debug.apk`, 205451067 bytes,
  SHA-256 `067ce1807cf43e5333a4b27719ed3ab9663e0ca3c58c0f0bfdc3efc103c56eba`.
  This is a debug-signed development build, not release evidence.

Physical display-switch acceptance is blocked: `adb devices -l` listed no
attached devices. No target-display first frame, aspect ratio, pointer/drag
coordinates, bidirectional switch, keyboard/clipboard/disconnect regression,
or real HEVC switch was observed on the Huawei device in this checkpoint.
These tests use fakes and must not be presented as physical-device or
production acceptance. Existing physical keyboard and IME findings are not
revalidated by this new APK.

## Known behavior notes

- The host pins its clipboard sequence at session start and does not report
  pasteboard changes made before it. This matches the web controller and is
  upstream vendored behavior, not a Fusion regression.
- The host logs `session failed: the controller stopped acknowledging video`
  near the end of test sessions that do not ack video frames. This does not
  affect clipboard or control traffic in the slice and is expected for a
  client that consumes no video.
