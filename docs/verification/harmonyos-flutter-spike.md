# HarmonyOS Flutter feasibility spike

Status: self-fork track in progress (owner decision 2026-12-23: fork
Flutter at the Dart 3.4 level ourselves and add HarmonyOS support,
rather than waiting for the SIG or falling back to a web controller).
Phase A (toolchain reconnaissance on the SIG 3.7.12 fork) completed its
build-side proof on 2026-12-23: a generated ohos project builds to an
unsigned hap with DevEco 26.0.1 tooling — see "Phase A record" below.
The constraint that started this spike still holds: the only
ohos-patched Flutter fork is `3.7.12-ohos-1.0.4` (Flutter 3.7.12 /
Dart 2.19). The `3.22.1-ohos-0.1.0` branch on the SIG repo is an empty
stub: its tip is the unmodified upstream 3.22.0 cherry-picks commit and
it carries no `flutter_tools/lib/src/ohos` tooling. The shared `app/`
code uses Dart 3.0+ language features (record destructuring, object
patterns in switch, `final class`), so it cannot compile on Dart 2.19
without rewriting core input/IME paths.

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

## Phase A record: toolchain bring-up and hap build (2026-12-23)

Goal: prove the SIG 3.7.12 fork can generate and build an ohos app with
the installed DevEco Studio 26.0.1, and record every wall crossed so
Phase B (our own Dart 3.4 fork) inherits the working recipe instead of
rediscovering it.

Environment as brought up:

- DevEco Studio 26.0.1 at `/Applications/DevEco-Studio.app` (11 GB,
  installed via hdiutil + ditto; codesign verify clean). Its bundled
  SDK at `Contents/sdk/default/{hms,openharmony}/{ets,js,native,
  previewer,toolchains}` (SDK 26.0.1.130, apiVersion 26) is what hvigor
  consumes; the separately downloaded OpenHarmony SDK 26.0.0 at
  `~/Library/OpenHarmony/Sdk` is kept only for `hdc` (device install).
- DevEco's bundled `jbr` supplies Java 25 for the signing/packaging
  tools (hap-sign-tool runs from `JAVA_HOME`).
- The SIG fork at `.tooling/flutter-ohos-37` (3.7.12-ohos-1.0.4,
  Dart 2.19.6), bootstrapped, ohos engine artifacts downloaded from the
  SIG mirror; `flutter config --enable-ohos --ohos-sdk ~/Library/OpenHarmony/Sdk`.
- Shell env (persisted in `~/.zshrc`): `JAVA_HOME`,
  `DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk`,
  PATH adds jbr, ohpm, hvigor, node, SDK toolchains.

Walls crossed, root causes recorded:

1. `flutter doctor` "HarmonyOS Sdk not found" — the fork's SDK probe
   reads `sdk-pkg.json` (`data.apiVersion`) from each child directory
   of the configured SDK path; the downloaded SDK 26.0.0 ships only
   `oh-uni-package.json` per component. Fix: wrote data-wrapped
   `sdk-pkg.json` files derived from each component's real
   `oh-uni-package.json` (no SDK bytes changed).
2. hvigor 26 "Invalid value of DEVECO_SDK_HOME" — hvigor ignores
   `local.properties` for HarmonyOS projects (`runtimeOS: HarmonyOS`
   template) and requires the `DEVECO_SDK_HOME` environment variable.
3. hvigor 26 "Cannot find the corresponding SDK version" / "Missing
   SDK components" — hvigor 26's SDK scan expects the layout
   `<DEVECO_SDK_HOME>/default/{hms,openharmony}/<component>` with a
   version-declaring `sdk-pkg.json` at the version-directory root, and
   hard-requires `platformVersion` to equal its bundled latest
   (26.0.1). The bundled DevEco SDK already satisfies this; pointing
   `DEVECO_SDK_HOME` at it is the whole fix. (The downloaded 26.0.0
   SDK cannot satisfy hvigor 26 without metadata shims; it stays only
   as the `hdc` provider.)
4. PackageHap "Unable to locate a Java Runtime" — packaging/signing
   tools are jars; `JAVA_HOME` must point at DevEco's `jbr`.

Result: `flutter build hap --debug` exits 0 and produces
`entry-default-unsigned.hap` (114 MB, debug; includes engine `.so`)
in `/tmp/fd_ohos_app` — a `flutter create --platforms ohos` scaffold
app generated by the fork (template: `runtimeOS: HarmonyOS`,
`compatibleSdkVersion: "5.0.0(12)"`, hvigor modelVersion 5.0.0). Logs:
`/tmp/fd-f37-buildhap*.log` (attempt 8 = success).

Not yet proven (Phase A remainder):

- Signing: the hap is unsigned; on-device install requires a debug
  signing chain (Huawei account automatic signing in DevEco Studio —
  an owner GUI step — or a manually generated debug cert/profile).
- Physical device: Mate 80 Pro Max was attached and `hdc` visible
  earlier today; it dropped off the bus before the install step. The
  device-side proof (install, launch, render, input, TLS to relay)
  remains open and is the actual gate for Phase A closure.
- The downloaded SDK metadata shims are local-machine state, not repo
  artifacts; if the SDK is re-downloaded they must be re-applied.

## Gate decision (updated 2026-12-23: self-fork track)

Owner decision: we fork Flutter ourselves at the Dart 3.4 baseline
(stock 3.22.1) and port the SIG's ohos tooling onto it, in three
phases, instead of waiting for the SIG or shipping a web-controller
fallback as the HarmonyOS answer.

- Phase A (reconnaissance — this document): drive the SIG 3.7.12 fork
  end-to-end against DevEco 26.0.1 to prove the build chain and collect
  the recipe. Build side is proven (see Phase A record); device side
  (signing, install, launch, render/input/TLS behavior) still needs the
  physical device.
- Phase B (framework fork, days): fork stock Flutter 3.22.1, port the
  12 ohos Dart tool files from `flutter_tools/lib/src/ohos` plus the
  ohos app templates, and adapt them to the 3.22 tool internals. The
  shared source already passes 348/348 on stock 3.22.1 (gate 1 above),
  so apps compile against it immediately.
- Phase C (engine port, weeks-months, gated on Phase A device data):
  the SIG ohos engine shell is ~35k lines of C++/ArkTS (83 C++ files
  /14.7k lines + 200 ArkTS files /20.7k lines, measured on the SIG dev
  branch); it must be adapted from the 3.7 engine generation to the
  3.22 engine (Skia moved 2022-12 to 2024-05 across that gap). This
  phase is a separate owner decision taken with Phase A device data in
  hand.

Unchanged from the original spike: a Dart 2.19 port of the shared
controller source is rejected — it would rewrite the record/
pattern-based IME and gesture input paths that device debugging just
stabilized, for a fork generation the SIG itself has moved past. The
upstream SIG inquiry remains filed; if the SIG ships a Dart 3.4 fork
first, Phase B/C collapse into adopting it, keeping this work as
leverage either way.
