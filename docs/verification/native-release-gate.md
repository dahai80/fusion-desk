# Native controller release gate

Status: all native platforms remain UNAVAILABLE. This document records the
per-platform gate decision at the recorded revision and the blockers that
keep each platform off. Browser and CrossDesk remain the production paths.

Revision: task 17 of the shared Flutter controller plan.

## Host-side regression at this revision

Recorded in `docs/mobile-verification.md` and the task-17 ledger entry:
workspace check/test/clippy/fmt, source-boundary, spike-config, and
web-security contracts, web-ui build/tests, and the shared Flutter suite.

## Per-platform gate decisions

### Android — UNAVAILABLE (signed release pipeline in place)

- Executable gates passed: shared suite (348 Flutter tests), JVM unit
  tests (Annex-B parser), development builds, signed release APK
  (64.4 MB) and AAB (57.9 MB) signed with the external release key
  (`CN=Fusion Desk Controller`, SHA-256 `43a5f6b5…`; keystore and
  credentials live outside the repo under `~/.fusion-desk-signing/`).
- Device evidence against the macOS 0.3.0 host: first frame with correct
  letterbox, dual-display switch (host capture screen 0↔1, decoder
  restart, no stale frames), remote input after Accessibility grant,
  system-IME text commit, key bar, and quality presets verified on one
  physical Huawei device.
- Blocked gates: full physical scenario matrix (single device only),
  instrumented decoder tests, reconnect sampling, external-observer
  latency, memory/CPU/battery baselines, 72-hour soak.
- Rollout/rollback plan for the eventual release: signed APK/AAB installed
  by the operator from a recorded release artifact; rollback is reinstall
  of the previous signed artifact; identity and enrollment survive
  upgrades under the platform secure store.

### iOS — UNAVAILABLE (device install path verified)

- Executable gates passed: simulator Annex-B parser and VideoToolbox
  format/sample tests; simulator build reaches the sign-in UI; device
  debug and profile builds codesign with a personal development team and
  install via `devicectl` on one physical iPhone (iOS 27.2.1, Developer
  Mode + developer-profile trust).
- Known device finding: debug-mode launches white-screen because LLDB
  does not attach on this machine (JIT waits for the debugger); the
  profile (AOT) build renders normally, so the finding is a debugger
  attach limitation, not an app defect.
- Blocked gates: session/connect evidence on device, physical scenario
  matrix, signed TestFlight distribution, device Keychain/texture/
  decoder evidence, reconnect sampling, external-observer latency,
  72-hour soak.
- Rollout/rollback plan for the eventual release: signed IPA distributed to
  the operator's enrolled devices; rollback is reinstall of the previous
  signed IPA; Keychain identities persist across upgrades.

### HarmonyOS — BLOCKED (spike gate)

- Blocked at the Task 14 spike gate: no engine revision matching the
  controller's Flutter pin, no DevEco/SDK build machine, no physical
  HarmonyOS NEXT device. See `docs/verification/harmonyos-flutter-spike.md`.
- No WebView or software-decoder substitution is planned.

## Thresholds

Numeric limits for frame cadence, input-to-visible median/p95, reconnect
time, memory growth, and crash-free session behavior are NOT RECORDED:
they require owner approval before physical baselines exist, and inventing
them after measurement is prohibited by the plan. Unavailable measurements
stay blocked; none are estimated.

## 72-hour soak

NOT RUN on any native platform. The soak requires a candidate platform
running real control sessions beside an identifiable training process for
72 monotonic hours with outage/recovery injection; no native platform has
passed its physical gate, so no soak candidate exists.

## Cutover

CrossDesk stays the production remote-desktop path. Native platforms are
enabled only after every gate above passes and the owner records cutover
approval; a later revision of this document will carry that decision.
