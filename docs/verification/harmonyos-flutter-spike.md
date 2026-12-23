# HarmonyOS Flutter feasibility spike

Status: BLOCKED — and harder than first recorded. The only
ohos-patched Flutter fork is `3.7.12-ohos-1.0.4` (Flutter 3.7.12 /
Dart 2.19). The `3.22.1-ohos-0.1.0` branch on the SIG repo is an empty
stub: its tip is the unmodified upstream 3.22.0 cherry-picks commit and
it carries no `flutter_tools/lib/src/ohos` tooling. The shared `app/`
code uses Dart 3.0+ language features (record destructuring, object
patterns in switch, `final class`), so it cannot compile on Dart 2.19
without rewriting core input/IME paths. Tasks 15-16 (HarmonyOS
implementation) remain stopped per the plan's gate rule. No WebView or
software-decoder substitution is proposed inside the Flutter app.

## Engine provenance and maintenance

- The only maintained Flutter/OpenHarmony combination is the
  OpenHarmony-SIG fork `flutter_flutter` on Gitee
  (https://gitee.com/openharmony-sig/flutter_flutter), released on
  `3.7.12-ohos-1.0.x` (Flutter 3.7.12 / Dart 2.19, tooling under
  `flutter_tools/lib/src/ohos`: hvigor, hdc, ohos device/doctor/plugin
  managers). Community-SIG maintained, not a Google release channel.
- The SIG repo also publishes `3.22.1-ohos-0.1.0`, verified empty: the
  remote tip equals upstream `[flutter_releases] Flutter stable 3.22.0
  Framework Cherrypicks`, with no ohos directories or engine. It is a
  placeholder, not a buildable ohos SDK.
- The shared controller pins Flutter `3.50.3` / Dart `3.14.3`
  (see `docs/mobile-controller.md`). No HarmonyOS engine matches that
  pin or even Dart 3.x. Closing the gap needs a SIG release at the
  3.22.1 level (Dart 3.4) or newer; a port to Dart 2.19 is not
  planned (see gate decision).

## Gate 1 result: 3.22 API-surface readiness (2026-12-23)

Verified in a scratch sandbox against a stock Flutter 3.22.1 / Dart
3.4.0 toolchain (the SIG repo checkout of the stub branch, which is
bit-identical to upstream at that commit):

- `flutter pub get` resolves with: `material_ui` removed (it is a
  re-export shell of Material requiring Dart >= 3.12; shared imports use
  `package:flutter/material.dart`), `mobile_scanner ^6.0.11` (7.x needs
  Flutter >= 3.50; the 6.x `errorBuilder` is a 3-arg signature), and
  `flutter_lints ^4.0.0` (5+ needs Dart >= 3.5).
- Source-level compatibility fixes (same source compiles on both pins):
  private constructor parameters made public (`native_auth_client.dart`,
  `system_ime_client.dart`), `Color.withValues` -> `withOpacity`,
  `CardThemeData` dropped from `ThemeData` (3.27+ type; card chrome is now
  applied inline to the single `Card` consumer in `components.dart`),
  `enableInlinePrediction` removed from `TextInputConfiguration` (3.24+),
  `@override` removed from `onFocusReceived` (3.22 lacks the interface
  method; still overrides on 3.50 by virtual dispatch), and the
  `FieldRow` semantics test asserts `SemanticsData` flags directly
  (`matchesSemantics` defaults differ; `isFocusable` on text fields is
  3.24+).
- Evidence: `flutter analyze` reports 0 errors / 0 warnings in `lib/`
  and `test/` (6 style infos); `flutter test` passes 348/348 on the
  3.22.1 toolchain. The same suite passes 348/348 on Flutter 3.50.3.
- Meaning: the shared source is one SDK release away from any future
  SIG fork at the 3.22 level. This does NOT unblock HarmonyOS today.
- Known functional limitation if an ohos fork ever ships: `mobile_scanner`
  ships no OHOS native implementation, so camera QR capture could not
  work on HarmonyOS; paste import stays the path there.

## What the gate requires that is not available

1. Toolchain: DevEco Studio and the HarmonyOS SDK are not installed on the
   development machine; the spike could not generate, build, or launch an
   `app/ohos/` proof project, so no build commands or project layout were
   recorded from execution.
2. Physical device: Steps 2-3 of the task mandate a physical HarmonyOS NEXT
   device for hardware decode through the selected texture registry,
   reset/dispose survival, strict private-CA HTTPS/WSS with Authorization
   headers, secure storage round-trip, external signing, install/launch/
   uninstall, and background/foreground behavior. No such device is
   attached; none of this evidence exists.
3. Native vertical path: hardware H.264 decode on HarmonyOS would use the
   AVPlayer/CodecClient (OH_AVCodec) surface bound to a Flutter external
   texture. The fork's external-texture support for OH_NativeXComponent
   pixel upload exists in the SIG tree but its zero-copy status and
   per-frame cost were not measured here; zero-copy is explicitly not
   assumed.
4. Secure storage and private CA: HarmonyOS asset-store and network-stack
   behavior with a private CA chain, hostname/validity/key-usage checks,
   and Authorization headers were not executed and remain unverified.

## Gate decision

HarmonyOS (native Flutter controller) is BLOCKED for implementation. The
block lifts only when all of the following are true:

- an ohos-patched `flutter_flutter` revision at Dart 3.4 level or newer —
  NOT available: the only ohos-patched fork is 3.7.12 / Dart 2.19, and the
  3.22.1 branch is an empty stub (verified 2026-12-23). An upstream
  inquiry has been filed with the SIG.
- DevEco Studio plus the HarmonyOS SDK on a build machine — installer
  downloaded; only needed if the fork gate above opens (or for the
  CrossDesk web controller as a PWA, which does not depend on Flutter).
- a physical HarmonyOS NEXT device for the decode/texture/TLS/storage/
  signing/installation proof — pending (Mate 80 Pro Max).

The 3.22 API-surface readiness work (gate 1) is kept: if the SIG ships a
Dart 3.4 ohos fork, the shared source already compiles and passes its
suite on that level, and this spike can resume from there. A Dart 2.19
port is rejected: it would rewrite the record/pattern-based IME and
gesture input paths that device debugging just stabilized, for a fork
generation the SIG itself has moved past. Until the fork gate opens, the
controller story on HarmonyOS is the CrossDesk web controller in the
device browser; a native ArkTS client is a separate product decision, not
this spike.

Re-run this spike when the fork gate opens; do not resume Tasks 15-16
from this document.
