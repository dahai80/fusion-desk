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

### Android — UNAVAILABLE

- Executable gates passed: shared suite, JVM unit tests (Annex-B parser),
  unsigned development build through `scripts/build-mobile-android.sh`.
- Blocked gates: physical scenario matrix (no device attached), signed
  release build (no keystore inputs supplied), instrumented decoder tests,
  reconnect sampling, external-observer latency, memory/CPU/battery
  baselines, 72-hour soak.
- Rollout/rollback plan for the eventual release: signed APK/AAB installed
  by the operator from a recorded release artifact; rollback is reinstall
  of the previous signed artifact; identity and enrollment survive
  upgrades under the platform secure store.

### iOS — UNAVAILABLE

- Executable gates passed: simulator Annex-B parser and VideoToolbox
  format/sample tests, unsigned device build through
  `scripts/build-mobile-ios.sh`.
- Blocked gates: physical scenario matrix (no iPhone/iPad attached), signed
  IPA/TestFlight distribution (no signing inputs supplied), device Keychain/
  texture/decoder evidence, reconnect sampling, external-observer latency,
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
