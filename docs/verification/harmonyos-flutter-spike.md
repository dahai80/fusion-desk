# HarmonyOS Flutter feasibility spike

Status: BLOCKED — DevEco Studio + HarmonyOS SDK and a physical NEXT device
are still missing, so no `app/ohos/` build or device proof exists. The
first gate input is now proven: the shared `app/` code compiles and passes
its full suite on the SIG fork toolchain (LCD strategy, below). Tasks 15-16
(HarmonyOS implementation) remain stopped per the plan's gate rule. No
WebView or software-decoder substitution is proposed.

## Engine provenance and maintenance

- The only maintained Flutter/HarmonyOS combination is the OpenHarmony-SIG
  fork `flutter_flutter` on Gitee
  (https://gitee.com/openharmony-sig/flutter_flutter). Its highest release
  branch is `3.22.1-ohos-0.1.0` (Flutter 3.22.1 / Dart 3.4, engine
  f6344b75dc); the older 3.7.x series does not change that ceiling. It is
  community-SIG maintained, not a Google release channel.
- The shared controller pins Flutter `3.50.3` / Dart `3.14.3`
  (see `docs/mobile-controller.md`). No HarmonyOS engine revision matches
  that pin, and the fork's release cadence lags Google's by multiple
  versions. Adopting HarmonyOS means a second SDK pin and a lowest-common
  API discipline in the shared code (below).
- Engine-level risks recorded by the SIG: Skia has no HarmonyOS port, so
  rendering depends on the Impeller/Vulkan migration path; embedders must
  implement NAPI platform views and a VSync waiter for frame pacing.

## Gate 1 result: shared code on the SIG fork toolchain (2026-12-23)

Verified in a scratch sandbox against the SIG fork
`3.22.1-ohos-0.1.0` (Dart 3.4.0, bootstrapped from
`/Users/dahai/fusion/fusion-desk/.tooling/flutter-ohos`):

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
- Evidence: `flutter analyze` on the fork reports 0 errors / 0 warnings in
  `lib/` and `test/` (6 style infos); `flutter test` passes 348/348 on the
  fork toolchain. The same suite passes 348/348 on Flutter 3.50.3.
- Known functional limitation: `mobile_scanner` ships no OHOS native
  implementation, so camera QR capture cannot work on HarmonyOS; paste
  import remains the working path there.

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

HarmonyOS is BLOCKED for implementation. The block lifts when all of the
following are true and the spike is re-run to a pass:

- ~~a pinned `flutter_flutter` revision whose Dart level can build the
  shared `app/` code~~ — DONE: `3.22.1-ohos-0.1.0` builds the shared code
  via the LCD fixes above (gate 1 passed 2026-12-23).
- DevEco Studio plus the HarmonyOS SDK on a build machine — pending;
  installer download in progress.
- a physical HarmonyOS NEXT device for the decode/texture/TLS/storage/
  signing/installation proof — pending (Mate 80 Pro Max).

Re-run this spike from scratch when the remaining gate inputs exist; do
not resume Tasks 15-16 from this document.
